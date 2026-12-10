//! Prints the headline performance numbers the current parameters produce:
//! `cargo run --release -p dronesim-core --example characterize`

use dronesim_core::glam::{Quat, Vec3};
use dronesim_core::{Controls, DroneParams, SensorNoise, Sim, State, Surroundings};

fn main() {
    let p = DroneParams::default();
    let weight = p.mass * p.gravity;
    println!(
        "hover: ESC signal {:.3}, thrust-to-weight on a fresh pack (no sag) {:.1}",
        p.hover_signal(),
        4.0 * p.static_thrust(1.0) / weight
    );

    // Bench run: quad clamped down, step the ESC signal.
    let bench = |signal: f32, seconds: f32, start: State| {
        let mut s = start;
        let mut t63 = None;
        let target = p.steady_rotor_speed(signal, p.open_circuit_voltage(0.0));
        for i in 0..(seconds * 1000.0) as u32 {
            s.integrate(&p, [signal; 4], &Surroundings::default(), 0.001);
            (s.velocity, s.position, s.angular_velocity, s.rotation) =
                (Vec3::ZERO, Vec3::ZERO, Vec3::ZERO, Quat::IDENTITY);
            if t63.is_none() && s.rotor_speed[0] > 0.63 * target {
                t63 = Some(i);
            }
        }
        (s, t63)
    };
    let fresh = State {
        battery_voltage: p.open_circuit_voltage(0.0),
        ..State::default()
    };
    let (hover, _) = bench(p.hover_signal(), 1.0, fresh);
    println!(
        "hover: {:.0} rpm, {:.1} A total, {:.2} V, {:.1} min of hover per pack",
        hover.rotor_speed[0] * 9.549,
        hover.battery_current,
        hover.battery_voltage,
        p.capacity_ah / hover.battery_current * 60.0
    );
    let (full, t63) = bench(1.0, 1.0, fresh);
    let thrust = 4.0 * p.thrust_coeff * full.rotor_speed[0].powi(2);
    println!("full throttle (static): {:.0} rpm, {:.0} A total, sags to {:.1} V, {:.1} N = {:.1}x weight, spool-up 63% in {} ms",
        full.rotor_speed[0] * 9.549, full.battery_current, full.battery_voltage, thrust, thrust / weight, t63.unwrap_or(0));

    // Top speed: built-in controller, full throttle, held at a steep nose-down angle.
    let mut best = 0.0f32;
    for tilt_deg in [60.0f32, 70.0, 75.0, 80.0] {
        let mut sim = Sim::default();
        sim.sensor_noise = SensorNoise::none();
        sim.reset(Vec3::new(0.0, 500.0, 0.0), 0.0);
        let c = Controls {
            throttle: 1.0,
            armed: true,
            ..Default::default()
        };
        for _ in 0..12_000 {
            // Hold the attitude; we only want the force balance.
            sim.state.rotation = Quat::from_rotation_x(-tilt_deg.to_radians());
            sim.state.angular_velocity = Vec3::ZERO;
            sim.step(&c);
        }
        let v = sim.state.velocity;
        let level = Vec3::new(v.x, 0.0, v.z).length();
        println!("  tilt {tilt_deg:.0} deg, full throttle: {:.0} km/h forward, {:+.1} m/s vertical, {:.0} A, {:.1} V",
            level * 3.6, v.y, sim.state.battery_current, sim.state.battery_voltage);
        if v.y > -3.0 {
            best = best.max(level);
        }
    }
    println!(
        "top speed in roughly level flight: about {:.0} km/h",
        best * 3.6
    );
}
