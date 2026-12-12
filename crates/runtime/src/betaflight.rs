//! Flies the quad with real Betaflight firmware, running as its SITL
//! (software-in-the-loop) build in a child process.
//!
//! Each sim step sends Betaflight the sensor readings over UDP and applies
//! the motor outputs it has sent back, so the firmware's own gyro filtering,
//! PID loop, rates and mixer are in the loop as on a real flight controller.
//!
//! The firmware runs its 1 kHz loop on its own clock, at an arbitrary phase
//! to ours, and answers each sensor packet 0..1 ms later. Rather than stall
//! the sim waiting, a step uses whatever arrived since the previous one: the
//! sensor-to-motor delay is therefore a steady one step (1 ms).
//!
//! Wire format and conventions follow `src/platform/SIMULATOR/sitl.c` and
//! `src/test/sitl/sitl_harness.py` in the Betaflight tree (default build,
//! i.e. the "Gazebo bridge" conventions).

use std::fs::{self, File};
use std::io::{self, ErrorKind};
use std::net::UdpSocket;
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::time::{Duration, Instant};

use dronesim_core::glam::{Mat3, Quat, Vec3};
use dronesim_core::{FcInput, FcLinkStats, FlightController};

const PORT_MOTORS: u16 = 9002; // SITL -> us
const PORT_STATE: u16 = 9003; // us -> SITL
const PORT_RC: u16 = 9004; // us -> SITL

/// RC frames per second sent to the firmware: every other 1 kHz step, the
/// rate of a fast ExpressLRS link.
const RC_EVERY_N_STEPS: u64 = 2;

/// Settings applied on first run, when the firmware has no saved config yet.
/// Afterwards the config lives in `eeprom.bin` in the work directory and can
/// be edited with Betaflight Configurator (TCP 127.0.0.1:5761).
const DEFAULT_CLI: &[&str] = &[
    // Arm on AUX1 high.
    "aux 0 0 0 1700 2100 0 0",
    // The virtual accelerometer is ideal: mark it calibrated so arming isn't blocked.
    "set acc_calibration = 0,0,0,1",
    // Allow arming at any attitude (after a crash, say).
    "set small_angle = 180",
];

pub struct BetaflightConfig {
    /// The SITL executable built from the Betaflight tree (`make TARGET=SITL`).
    pub binary: PathBuf,
    /// Where the firmware keeps `eeprom.bin` and where its log is written.
    pub workdir: PathBuf,
}

pub struct BetaflightSitl {
    child: Child,
    state_tx: UdpSocket,
    rc_tx: UdpSocket,
    motors_rx: UdpSocket,
    /// Last motor signals received, 0..1.
    motors: [f32; 4],
    /// Our own clock for packet timestamps: the firmware rejects time going
    /// backwards, which sim time does on every reset.
    time: f64,
    steps: u64,
    link: FcLinkStats,
}

impl BetaflightSitl {
    pub fn launch(config: &BetaflightConfig) -> io::Result<Self> {
        if !config.binary.is_file() {
            return Err(io::Error::new(
                ErrorKind::NotFound,
                format!(
                    "Betaflight SITL binary not found at {}",
                    config.binary.display()
                ),
            ));
        }
        fs::create_dir_all(&config.workdir)?;
        if !config.workdir.join("eeprom.bin").exists() {
            provision(&config.binary, &config.workdir)?;
        }

        // Bind before starting the firmware so no motor packet is missed, and
        // so a second instance fails here rather than fighting over ports.
        let motors_rx = UdpSocket::bind(("127.0.0.1", PORT_MOTORS))?;
        motors_rx.set_nonblocking(true)?;
        let state_tx = UdpSocket::bind("127.0.0.1:0")?;
        state_tx.connect(("127.0.0.1", PORT_STATE))?;
        let rc_tx = UdpSocket::bind("127.0.0.1:0")?;
        rc_tx.connect(("127.0.0.1", PORT_RC))?;

        let log = File::create(config.workdir.join("sitl.log"))?;
        let mut command = Command::new(&config.binary);
        command
            .current_dir(&config.workdir)
            .stdin(Stdio::null())
            .stdout(log.try_clone()?)
            .stderr(log);
        die_with_parent(&mut command);
        let mut child = command.spawn()?;
        wait_until_booted(&mut child, &config.workdir.join("sitl.log"))?;

        Ok(Self {
            child,
            state_tx,
            rc_tx,
            motors_rx,
            motors: [0.0; 4],
            time: 0.0,
            steps: 0,
            link: FcLinkStats::default(),
        })
    }

    fn send_rc(&self, input: &FcInput) {
        let mut packet = [0u8; 8 + 16 * 2];
        packet[..8].copy_from_slice(&self.time.to_le_bytes());
        for (chunk, ch) in packet[8..].chunks_exact_mut(2).zip(rc_channels(input)) {
            chunk.copy_from_slice(&ch.to_le_bytes());
        }
        let _ = self.rc_tx.send(&packet);
    }

    fn send_state(&self, input: &FcInput) {
        let mut packet = [0u8; 18 * 8];
        for (chunk, f) in packet
            .chunks_exact_mut(8)
            .zip(state_packet(input, self.time))
        {
            chunk.copy_from_slice(&f.to_le_bytes());
        }
        let _ = self.state_tx.send(&packet);
    }

    /// Take every motor packet that has arrived; true if there was one.
    fn receive_motors(&mut self) -> bool {
        let mut got = false;
        let mut buf = [0u8; 64];
        while let Ok(n) = self.motors_rx.recv(&mut buf) {
            if n >= 16 {
                for (m, chunk) in self.motors.iter_mut().zip(buf[..16].chunks_exact(4)) {
                    *m = f32::from_le_bytes(chunk.try_into().unwrap()).clamp(0.0, 1.0);
                }
                got = true;
            }
        }
        got
    }
}

impl FlightController for BetaflightSitl {
    fn step(&mut self, input: &FcInput) -> [f32; 4] {
        self.time += input.dt as f64;
        self.steps += 1;

        // The firmware answers every state packet with one motor packet, so
        // by now the answer to the previous step's packet should be here.
        self.link.steps += 1;
        if !self.receive_motors() {
            self.link.missed += 1;
        }
        if self.steps.is_multiple_of(RC_EVERY_N_STEPS) {
            self.send_rc(input);
        }
        self.send_state(input);

        self.motors
    }

    fn reset(&mut self) {
        // Firmware state survives a respawn, as it would if you carried the
        // quad back to the start. It is disarmed by the arm switch going low.
    }

    fn name(&self) -> &str {
        "Betaflight SITL"
    }

    fn take_link_stats(&mut self) -> Option<FcLinkStats> {
        Some(std::mem::take(&mut self.link))
    }
}

impl Drop for BetaflightSitl {
    fn drop(&mut self) {
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}

/// RC channels in microseconds (1000..2000), in Betaflight's default channel
/// order: roll, pitch, throttle, yaw, then AUX1 (arm) and unused AUX channels.
pub(crate) fn rc_channels(input: &FcInput) -> [u16; 16] {
    let c = input.controls;
    let stick = |v: f32| (1500.0 + 500.0 * v.clamp(-1.0, 1.0)).round() as u16;
    let mut channels = [1500u16; 16];
    channels[0] = stick(c.roll);
    channels[1] = stick(c.pitch);
    channels[2] = (1000.0 + 1000.0 * c.throttle.clamp(0.0, 1.0)).round() as u16;
    channels[3] = stick(c.yaw);
    channels[4] = if c.armed { 2000 } else { 1000 };
    channels
}

/// The firmware's `fdm_packet`: 18 doubles of simulated sensor data.
pub(crate) fn state_packet(input: &FcInput, time: f64) -> [f64; 18] {
    let s = input.state;
    let (w, a) = (input.imu.gyro, input.imu.accel);
    let q = attitude_for_sitl(s.rotation);
    [
        time,
        // Gyro in a forward-right-down frame: roll right, pitch nose-up and
        // yaw clockwise (seen from above) are positive.
        -w.z as f64,
        w.x as f64,
        -w.y as f64,
        // Accelerometer (specific force) as forward, right, down.
        -a.z as f64,
        a.x as f64,
        -a.y as f64,
        q[0],
        q[1],
        q[2],
        q[3],
        // Velocity east, north, up.
        s.velocity.x as f64,
        -s.velocity.z as f64,
        s.velocity.y as f64,
        // Longitude and latitude: out of range tells the virtual GPS it has
        // no fix. Then altitude, which also drives the barometer.
        999.0,
        999.0,
        s.position.y as f64,
        101_325.0,
    ]
}

/// First run: have the firmware turn our default CLI settings into an
/// `eeprom.bin`. `--config` loads the file, saves and exits.
pub(crate) fn provision(binary: &Path, workdir: &Path) -> io::Result<()> {
    let cli = workdir.join("dronesim-defaults.cli");
    fs::write(&cli, DEFAULT_CLI.join("\n") + "\n")?;
    let output = Command::new(binary)
        .arg("--config")
        .arg(&cli)
        .current_dir(&workdir)
        .stdin(Stdio::null())
        .output()?;
    fs::write(
        workdir.join("provision.log"),
        [output.stdout, output.stderr].concat(),
    )?;
    if !output.status.success() || !workdir.join("eeprom.bin").exists() {
        return Err(io::Error::other(format!(
            "Betaflight could not write its initial config; see {}",
            workdir.join("provision.log").display()
        )));
    }
    Ok(())
}

/// Wait for the firmware to finish starting up. Its receive thread takes
/// state packets from the first moment, but hands them to a gyro driver that
/// only exists later in start-up: a packet arriving in between crashes it.
/// Opening the MSP port comes after the sensors, and is announced in the log.
fn wait_until_booted(child: &mut Child, log: &Path) -> io::Result<()> {
    let deadline = Instant::now() + Duration::from_secs(5);
    loop {
        if fs::read(log).is_ok_and(|text| text.windows(9).any(|w| w == b"bind port")) {
            return Ok(());
        }
        if let Some(status) = child.try_wait()? {
            return Err(io::Error::other(format!(
                "Betaflight SITL stopped while starting ({status}); see {}",
                log.display()
            )));
        }
        if Instant::now() > deadline {
            // No announcement: carry on as before rather than refuse to fly.
            return Ok(());
        }
        std::thread::sleep(Duration::from_millis(5));
    }
}

/// Make sure the firmware never outlives us, even if we crash.
fn die_with_parent(command: &mut Command) {
    #[cfg(target_os = "linux")]
    {
        use std::os::unix::process::CommandExt;
        // SAFETY: prctl is async-signal-safe and touches only the child.
        unsafe {
            command.pre_exec(|| {
                libc::prctl(libc::PR_SET_PDEATHSIG, libc::SIGKILL);
                Ok(())
            });
        }
    }
    #[cfg(not(target_os = "linux"))]
    let _ = command;
}

/// Our body-to-world rotation as the (w, x, y, z) quaternion the SITL's
/// default bridge expects.
///
/// That is `Rx(180°) · M · Rx(180°)`, where `M` takes a forward-left-up body
/// frame to an east-north-up world. We treat -Z as north and +X as east.
fn attitude_for_sitl(rotation: Quat) -> [f64; 4] {
    // Columns are the images of the basis vectors.
    // Forward-left-up body axes expressed in our body axes (X right, Y up, -Z forward).
    let flu_to_ours = Mat3::from_cols(Vec3::NEG_Z, Vec3::NEG_X, Vec3::Y);
    // Our world axes expressed in east-north-up.
    let ours_to_enu = Mat3::from_cols(Vec3::X, Vec3::Z, Vec3::NEG_Y);
    let m = Quat::from_mat3(&(ours_to_enu * Mat3::from_quat(rotation) * flu_to_ours));
    // Conjugating by a half turn about X negates the y and z parts.
    [m.w as f64, m.x as f64, -m.y as f64, -m.z as f64]
}
