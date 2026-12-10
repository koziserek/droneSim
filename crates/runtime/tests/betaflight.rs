//! Closed-loop flight with real Betaflight firmware, both as a separate SITL
//! process and loaded in-process. Needs `scripts/build-betaflight.sh` to have
//! been run, so these are opt-in:
//! `cargo test -p dronesim-runtime --test betaflight -- --ignored --nocapture`

use std::io::{Read, Write};
use std::net::TcpStream;
use std::path::PathBuf;
use std::sync::{Arc, Mutex, MutexGuard};
use std::thread::sleep;
use std::time::{Duration, Instant};

use dronesim_core::glam::{Quat, Vec3};
use dronesim_core::{Controls, DroneParams, FcInput, FlightController, Reading, Sim, State};
use dronesim_runtime::{
    BetaflightConfig, BetaflightInProcess, BetaflightInProcessConfig, BetaflightSitl, InputHub,
    Runtime, Snapshot,
};

/// Both variants use the firmware's fixed TCP/UDP ports: one at a time.
static ONE_AT_A_TIME: Mutex<()> = Mutex::new(());

fn exclusive() -> MutexGuard<'static, ()> {
    ONE_AT_A_TIME.lock().unwrap_or_else(|e| e.into_inner())
}

fn build_dir() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../third_party/build")
}

struct Workdir(PathBuf);

impl Workdir {
    fn new(tag: &str) -> Self {
        Self(std::env::temp_dir().join(format!("dronesim-bf-{tag}-{}", std::process::id())))
    }
}

impl Drop for Workdir {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

fn sitl(dir: &Workdir) -> Box<dyn FlightController> {
    let config = BetaflightConfig {
        binary: build_dir().join("betaflight_SITL.elf"),
        workdir: dir.0.clone(),
    };
    Box::new(BetaflightSitl::launch(&config).expect("launch SITL"))
}

fn in_process(dir: &Workdir) -> Box<dyn FlightController> {
    Box::new(
        BetaflightInProcess::launch(BetaflightInProcessConfig {
            library: build_dir().join("libbetaflight_inprocess.so"),
            sitl_binary: build_dir().join("betaflight_SITL.elf"),
            workdir: dir.0.clone(),
        })
        .expect("load in-process Betaflight"),
    )
}

fn wait_for(
    what: &str,
    timeout: Duration,
    rt: &Runtime,
    ok: impl Fn(&Snapshot) -> bool,
) -> Snapshot {
    let start = Instant::now();
    loop {
        let s = rt.snapshot();
        if ok(&s) {
            println!("{what}: after {:.2?}", start.elapsed());
            return s;
        }
        assert!(
            start.elapsed() < timeout,
            "timed out waiting for: {what}\n{s:#?}"
        );
        sleep(Duration::from_millis(5));
    }
}

/// Mean body rates (rad/s) over a short window.
fn mean_rates(rt: &Runtime) -> Vec3 {
    let mut sum = Vec3::ZERO;
    for _ in 0..50 {
        sum += rt.snapshot().state.angular_velocity;
        sleep(Duration::from_millis(2));
    }
    sum / 50.0
}

/// Arm, take off, and check every stick turns the quad the right way.
fn fly(fc: Box<dyn FlightController>) {
    let hub = Arc::new(InputHub::default());
    let rt = Runtime::start(
        Sim::with_fc(DroneParams::default(), fc),
        hub.clone(),
        Vec3::ZERO,
        0.0,
    );
    println!("--- {}", rt.fc_name());

    // The firmware refuses to arm while it boots and calibrates its gyro.
    // Like a pilot, cycle the switch until the motors start idling.
    let start = Instant::now();
    loop {
        hub.set_arm_switch(true);
        sleep(Duration::from_millis(700));
        if rt.snapshot().motor_commands.iter().all(|&m| m > 0.0) {
            break;
        }
        assert!(start.elapsed() < Duration::from_secs(40), "never armed");
        hub.set_arm_switch(false);
        sleep(Duration::from_millis(300));
    }
    println!("armed after {:.1?}", start.elapsed());

    hub.set_sticks(0.5, 0.0, 0.0, 0.0);
    let s = wait_for("climb to 5 m", Duration::from_secs(5), &rt, |s| {
        s.state.position.y > 5.0
    });
    let up = s.state.rotation * Vec3::Y;
    assert!(up.y > 0.97, "tipped over during takeoff: up = {up}");

    // Our body axes: +X nose-up, +Y nose-left, +Z roll-left.
    hub.set_sticks(0.4, 0.5, 0.0, 0.0);
    sleep(Duration::from_millis(250));
    let w = mean_rates(&rt);
    println!("roll right 50%: {w}");
    assert!(
        w.z < -0.5 && w.x.abs() < 0.3 && w.y.abs() < 0.3,
        "roll: {w}"
    );

    hub.set_sticks(0.4, 0.0, 0.5, 0.0);
    sleep(Duration::from_millis(250));
    let w = mean_rates(&rt);
    println!("pitch forward 50%: {w}");
    assert!(
        w.x < -0.5 && w.y.abs() < 0.3 && w.z.abs() < 0.3,
        "pitch: {w}"
    );

    hub.set_sticks(0.4, 0.0, 0.0, 0.5);
    sleep(Duration::from_millis(400));
    let w = mean_rates(&rt);
    println!("yaw right 50%: {w}");
    assert!(w.y < -0.5 && w.x.abs() < 0.3 && w.z.abs() < 0.3, "yaw: {w}");

    hub.set_sticks(0.3, 0.0, 0.0, 0.0);
    sleep(Duration::from_millis(400));
    let w = mean_rates(&rt);
    println!("sticks centred: {w}");
    assert!(w.length() < 0.1, "not holding still: {w}");

    sleep(Duration::from_millis(700));
    let s = rt.snapshot();
    println!("loop: {:?}", s.stats);
    assert!(
        s.stats.rate_hz > 990.0,
        "sim loop slowed down: {:?}",
        s.stats
    );
    if let Some(link) = s.stats.fc_link {
        assert!(
            link.missed * 20 < link.steps,
            "firmware misses too many steps: {link:?}"
        );
    }

    hub.set_arm_switch(false);
    wait_for("motors stop", Duration::from_secs(1), &rt, |s| {
        s.motor_commands == [0.0; 4]
    });
}

/// Ask the firmware for its attitude estimate over MSP: (roll, pitch) in
/// degrees, roll right and pitch nose-down positive.
fn msp_attitude() -> (f32, f32) {
    const MSP_ATTITUDE: u8 = 108;
    let mut tcp = TcpStream::connect("127.0.0.1:5761").expect("connect MSP");
    tcp.set_read_timeout(Some(Duration::from_secs(2))).unwrap();
    // MSP v1 request with no payload; the checksum is length ^ command.
    tcp.write_all(&[b'$', b'M', b'<', 0, MSP_ATTITUDE, MSP_ATTITUDE])
        .unwrap();
    let mut reply = [0u8; 5 + 6 + 1];
    tcp.read_exact(&mut reply).expect("MSP reply");
    assert_eq!(&reply[..5], &[b'$', b'M', b'>', 6, MSP_ATTITUDE]);
    let field = |i: usize| i16::from_le_bytes([reply[5 + i], reply[6 + i]]) as f32 / 10.0;
    (field(0), field(2))
}

fn held_at(rotation: Quat) -> State {
    State {
        position: Vec3::new(0.0, 10.0, 0.0),
        rotation,
        // Held still: the accelerometer feels only the support force.
        accel_body: rotation.inverse() * (Vec3::Y * 9.81),
        ..State::default()
    }
}

fn step(fc: &mut dyn FlightController, state: &State, controls: &Controls) -> [f32; 4] {
    let imu = Reading {
        gyro: state.angular_velocity,
        accel: state.accel_body,
    };
    fc.step(&FcInput {
        controls,
        imu,
        state,
        on_ground: false,
        time: 0.0,
        dt: Sim::DT,
    })
}

/// Hold the quad still at a known tilt and check the firmware's own attitude
/// estimate agrees. This pins down the accelerometer axis mapping, which
/// acro flight never exercises but self-levelling modes depend on.
fn attitude_estimate_matches(mut fc: Box<dyn FlightController>) {
    // (rotation, expected roll, expected pitch)
    let cases = [
        (Quat::from_rotation_z(-20f32.to_radians()), 20.0, 0.0), // right side down
        (Quat::from_rotation_x(20f32.to_radians()), 0.0, -20.0), // nose up
    ];
    for (rotation, roll, pitch) in cases {
        let state = held_at(rotation);
        let mut next = Instant::now();
        for _ in 0..4000 {
            step(fc.as_mut(), &state, &Controls::default());
            // Real time, so the firmware's TCP thread can serve MSP below.
            next += Duration::from_millis(1);
            sleep(next.saturating_duration_since(Instant::now()));
        }
        // The in-process firmware only answers while it is being stepped.
        let asker = std::thread::spawn(msp_attitude);
        while !asker.is_finished() {
            step(fc.as_mut(), &state, &Controls::default());
            sleep(Duration::from_millis(1));
        }
        let (got_roll, got_pitch) = asker.join().unwrap();
        println!("{}: held at roll {roll}, pitch {pitch}: firmware says roll {got_roll}, pitch {got_pitch}", fc.name());
        assert!((got_roll - roll).abs() < 2.0 && (got_pitch - pitch).abs() < 2.0);
    }
}

#[test]
#[ignore = "needs scripts/build-betaflight.sh"]
fn sitl_flies_the_quad() {
    let _guard = exclusive();
    let dir = Workdir::new("sitl-fly");
    fly(sitl(&dir));
}

#[test]
#[ignore = "needs scripts/build-betaflight.sh"]
fn sitl_attitude_estimate_matches() {
    let _guard = exclusive();
    let dir = Workdir::new("sitl-att");
    attitude_estimate_matches(sitl(&dir));
}

#[test]
#[ignore = "needs scripts/build-betaflight.sh"]
fn in_process_flies_the_quad() {
    let _guard = exclusive();
    let dir = Workdir::new("inproc-fly");
    fly(in_process(&dir));
}

#[test]
#[ignore = "needs scripts/build-betaflight.sh"]
fn in_process_attitude_estimate_matches() {
    let _guard = exclusive();
    let dir = Workdir::new("inproc-att");
    attitude_estimate_matches(in_process(&dir));
}

/// Saving settings in Betaflight Configurator reboots the firmware. In-process
/// that must restart the firmware, not take the host down with it.
#[test]
#[ignore = "needs scripts/build-betaflight.sh"]
fn in_process_survives_reboot() {
    const MSP_REBOOT: u8 = 68;
    let _guard = exclusive();
    let dir = Workdir::new("inproc-reboot");
    let mut fc = in_process(&dir);
    let state = held_at(Quat::IDENTITY);
    let mut run = |fc: &mut dyn FlightController, ms: u32| {
        for _ in 0..ms {
            step(fc, &state, &Controls::default());
            sleep(Duration::from_millis(1));
        }
    };

    run(fc.as_mut(), 500);
    let mut tcp = TcpStream::connect("127.0.0.1:5761").expect("connect MSP");
    tcp.write_all(&[b'$', b'M', b'<', 0, MSP_REBOOT, MSP_REBOOT])
        .unwrap();
    run(fc.as_mut(), 1500);
    drop(tcp);

    // A fresh firmware is listening again and answers.
    let asker = std::thread::spawn(msp_attitude);
    while !asker.is_finished() {
        run(fc.as_mut(), 1);
    }
    let (roll, pitch) = asker.join().unwrap();
    println!("after reboot the firmware answers: roll {roll}, pitch {pitch}");
}

/// With its clock under our control the firmware must be a pure function of
/// its inputs: two boots fed the same flight produce bit-identical motors.
/// Also reports what one firmware step costs.
#[test]
#[ignore = "needs scripts/build-betaflight.sh"]
fn in_process_is_deterministic() {
    let _guard = exclusive();
    let dir = Workdir::new("inproc-det");

    let run = || {
        let mut sim = Sim::with_fc(DroneParams::default(), in_process(&dir));
        sim.reset(Vec3::ZERO, 0.0);
        let mut trace = Vec::new();
        let started = Instant::now();
        // 12 simulated seconds, as fast as it will go: boot, arm, fly a pattern.
        for i in 0..12_000u32 {
            let t = i as f32 * Sim::DT;
            let controls = Controls {
                armed: t > 8.0,
                throttle: if t > 9.0 { 0.45 } else { 0.0 },
                roll: if t > 10.0 { (t * 7.0).sin() * 0.4 } else { 0.0 },
                pitch: if t > 10.0 { (t * 5.0).cos() * 0.3 } else { 0.0 },
                yaw: if t > 10.5 { 0.3 } else { 0.0 },
            };
            sim.step(&controls);
            trace.push(sim.motor_commands);
        }
        (trace, started.elapsed() / 12_000, sim.state.position)
    };

    let (first, per_step, end) = run();
    let (second, _, _) = run();
    println!("one sim step with in-process Betaflight: {per_step:?}; flight ended at {end}");
    assert!(
        first.iter().any(|m| m.iter().any(|&v| v > 0.05)),
        "never flew"
    );
    assert!(first == second, "two identical runs diverged");
}
