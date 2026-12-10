use glam::{Quat, Vec3};

use crate::control::Controls;
use crate::dynamics::{State, Surroundings};
use crate::fc::{BuiltinFc, FcInput, FlightController};
use crate::params::DroneParams;
use crate::sensors::{Disturbances, SensorNoise};
use crate::world::{Hit, World};
use std::sync::Arc;

/// The whole simulated aircraft: airframe plus a flight controller, advanced
/// in fixed steps. Feed it stick positions, read back [`State`].
pub struct Sim {
    pub params: DroneParams,
    pub fc: Box<dyn FlightController>,
    pub state: State,
    /// What there is to crash into. Level ground unless replaced.
    pub world: Arc<World>,
    /// Steady wind, world frame, m/s.
    pub wind: Vec3,
    pub sensor_noise: SensorNoise,
    /// ESC signals from the most recent step, 0..1.
    pub motor_commands: [f32; 4],
    pub on_ground: bool,
    /// Simulated time since the last reset, s.
    pub time: f64,
    dt: f32,
    hits: Vec<Hit>,
    disturbances: Disturbances,
}

impl Default for Sim {
    fn default() -> Self {
        Self::new(DroneParams::default())
    }
}

impl Sim {
    /// Physics and control loop rate, Hz.
    pub const RATE_HZ: f32 = 1000.0;
    /// Length of one step, s.
    pub const DT: f32 = 1.0 / Self::RATE_HZ;

    /// A quad flown by the built-in rate controller.
    pub fn new(params: DroneParams) -> Self {
        let fc = Box::new(BuiltinFc::new(params.clone()));
        Self::with_fc(params, fc)
    }

    pub fn with_fc(params: DroneParams, fc: Box<dyn FlightController>) -> Self {
        Self {
            params,
            fc,
            state: State::default(),
            world: Arc::new(World::flat_ground()),
            wind: Vec3::ZERO,
            sensor_noise: SensorNoise::default(),
            motor_commands: [0.0; 4],
            on_ground: false,
            time: 0.0,
            dt: Self::DT,
            hits: Vec::new(),
            disturbances: Disturbances::default(),
        }
    }

    /// Put the quad at rest at `position`, level, with the given heading and
    /// a fresh battery.
    pub fn reset(&mut self, position: Vec3, yaw: f32) {
        self.state = State {
            position,
            rotation: Quat::from_rotation_y(yaw),
            battery_voltage: self.params.open_circuit_voltage(0.0),
            ..State::default()
        };
        self.fc.reset();
        self.disturbances = Disturbances::default();
        self.motor_commands = [0.0; 4];
        self.on_ground = false;
        self.time = 0.0;
    }

    /// Run exactly one fixed step of flight controller + physics.
    pub fn step(&mut self, controls: &Controls) {
        let dt = self.dt;
        let imu = self
            .disturbances
            .sample(&self.state, &self.sensor_noise, dt);
        self.motor_commands = self.fc.step(&FcInput {
            controls,
            imu,
            state: &self.state,
            on_ground: self.on_ground,
            time: self.time,
            dt,
        });

        let around = self.surroundings(dt);
        self.state
            .integrate(&self.params, self.motor_commands, &around, dt);
        self.collide(dt);
        self.time += dt as f64;
    }

    fn surroundings(&mut self, dt: f32) -> Surroundings {
        // Ground effect fades out within a couple of prop diameters.
        let reach = 4.0 * self.params.prop_radius;
        let s = &self.state;
        let clearance = self.params.motors.map(|m| {
            let hub = s.position + s.rotation * m.position;
            self.world
                .clearance_below(hub, reach)
                .unwrap_or(f32::INFINITY)
        });
        Surroundings {
            wind: self.wind,
            clearance,
            turbulence: self.disturbances.turbulence(dt),
        }
    }

    /// Rigid-body contact with the world. The airframe is five spheres (one
    /// under each motor, one in the middle); each touching sphere gets an impulse at
    /// its contact point, so glancing and off-centre hits spin the quad.
    fn collide(&mut self, dt: f32) {
        let p = &self.params;
        let s = &mut self.state;
        let radius = p.collision_radius;
        let inv_mass = 1.0 / p.mass;
        let rotation = s.rotation;
        // World-space inverse inertia applied to a vector.
        let inv_inertia = |v: Vec3| rotation * ((rotation.inverse() * v) / p.inertia);

        let mut velocity = s.velocity;
        let mut spin = rotation * s.angular_velocity;
        let mut push_out = Vec3::ZERO;
        self.on_ground = false;
        let mut touching = false;

        // A few passes let simultaneous contacts (all feet on the ground)
        // settle against each other.
        for pass in 0..4 {
            for local in p.contact_points {
                let arm = rotation * local;
                self.hits.clear();
                self.world
                    .sphere_hits(s.position + arm, radius, &mut self.hits);
                for hit in &self.hits {
                    let n = hit.normal;
                    touching = true;
                    self.on_ground |= n.y > 0.7;
                    if pass == 0 {
                        // Move out of the obstacle, counting each direction once.
                        let remaining = hit.depth - push_out.dot(n);
                        if remaining > 0.0 {
                            push_out += n * remaining;
                        }
                    }

                    // Contact point relative to the centre of mass.
                    let r = arm - n * radius;
                    let approach = (velocity + spin.cross(r)).dot(n);
                    if approach >= 0.0 {
                        continue;
                    }
                    // Bounce off hard hits, but let gentle contact come to rest.
                    let bounce = if pass == 0 && approach < -1.0 {
                        p.restitution
                    } else {
                        0.0
                    };
                    let k = inv_mass + n.dot(inv_inertia(r.cross(n)).cross(r));
                    let jn = -(1.0 + bounce) * approach / k;
                    velocity += n * (jn * inv_mass);
                    spin += inv_inertia(r.cross(n * jn));

                    // Friction opposes sliding, limited by the normal impulse.
                    let at_contact = velocity + spin.cross(r);
                    let slide = at_contact - n * at_contact.dot(n);
                    let speed = slide.length();
                    if speed > 1e-4 {
                        let t = slide / speed;
                        let kt = inv_mass + t.dot(inv_inertia(r.cross(t)).cross(r));
                        let jt = (speed / kt).min(p.friction * jn);
                        velocity -= t * (jt * inv_mass);
                        spin -= inv_inertia(r.cross(t * jt));
                    }
                }
            }
        }

        if !touching {
            return;
        }
        // Scuffing along a surface bleeds off spin.
        spin *= (-4.0 * dt).exp();
        // The accelerometer feels the hit.
        s.accel_body += rotation.inverse() * ((velocity - s.velocity) / dt);
        s.velocity = velocity;
        s.angular_velocity = rotation.inverse() * spin;
        s.position += push_out;
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::control::mix;
    use crate::sensors::SensorNoise;

    /// High up, with perfect sensors so results are exact.
    fn airborne() -> Sim {
        let mut sim = Sim::default();
        sim.sensor_noise = SensorNoise::none();
        sim.reset(Vec3::new(0.0, 100.0, 0.0), 0.0);
        sim
    }

    fn run(sim: &mut Sim, seconds: f32, controls: &Controls) {
        for _ in 0..(seconds * Sim::RATE_HZ) as u32 {
            sim.step(controls);
        }
    }

    #[test]
    fn disarmed_quad_free_falls() {
        let mut sim = airborne();
        run(&mut sim, 1.0, &Controls::default());
        let vy = sim.state.velocity.y;
        assert!((-9.81..-9.2).contains(&vy), "vy = {vy}");
    }

    #[test]
    fn hover_throttle_holds_altitude() {
        let mut sim = airborne();
        let c = Controls {
            throttle: sim.params.hover_throttle(),
            armed: true,
            ..Default::default()
        };
        run(&mut sim, 3.0, &c);
        // A little sink while the motors spin up, then it should hold.
        let v = sim.state.velocity;
        assert!(v.length() < 0.3, "velocity = {v}");
        assert!(sim.state.position.y > 99.0);
        assert!((sim.state.rotation * Vec3::Y).y > 0.9999);
    }

    #[test]
    fn sticks_command_the_configured_rates() {
        let cases: [(fn(&mut Controls), fn(&Sim) -> f32, f32); 3] = [
            (|c| c.roll = 1.0, |s| -s.state.angular_velocity.z, 720.0),
            (|c| c.pitch = 1.0, |s| -s.state.angular_velocity.x, 720.0),
            (|c| c.yaw = 1.0, |s| -s.state.angular_velocity.y, 540.0),
        ];
        for (i, (set, read, expect)) in cases.into_iter().enumerate() {
            let mut sim = airborne();
            let mut c = Controls {
                throttle: 0.3,
                armed: true,
                ..Default::default()
            };
            run(&mut sim, 0.3, &c);
            set(&mut c);
            run(&mut sim, 0.5, &c);
            let got = read(&sim).to_degrees();
            assert!(
                (got - expect).abs() < expect * 0.05,
                "axis {i}: {got} deg/s, want {expect}"
            );
        }
    }

    #[test]
    fn roll_right_drops_the_right_side() {
        let mut sim = airborne();
        let c = Controls {
            throttle: 0.3,
            roll: 0.3,
            armed: true,
            ..Default::default()
        };
        run(&mut sim, 0.2, &c);
        assert!((sim.state.rotation * Vec3::X).y < -0.05);
    }

    #[test]
    fn takes_off_from_the_ground_and_stays_level() {
        let mut sim = Sim::default();
        sim.sensor_noise = SensorNoise::none();
        sim.reset(Vec3::ZERO, 0.0);
        let mut c = Controls {
            armed: true,
            ..Default::default()
        };
        run(&mut sim, 1.0, &c);
        assert!(sim.on_ground);
        c.throttle = 0.5;
        run(&mut sim, 1.0, &c);
        assert!(sim.state.position.y > 2.0, "y = {}", sim.state.position.y);
        assert!((sim.state.rotation * Vec3::Y).y > 0.999);
    }

    /// Height of the centre of mass when standing on its feet.
    fn rest_height(sim: &Sim) -> f32 {
        sim.params.collision_radius - sim.params.contact_points[0].y
    }

    fn up(sim: &Sim) -> Vec3 {
        sim.state.rotation * Vec3::Y
    }

    #[test]
    fn dropped_quad_comes_to_rest_level_on_the_ground() {
        let mut sim = Sim::default();
        sim.reset(Vec3::new(0.0, 1.0, 0.0), 0.0);
        // Slightly tilted, so it lands on one side first.
        sim.state.rotation = Quat::from_rotation_z(0.3);
        run(&mut sim, 3.0, &Controls::default());
        let s = &sim.state;
        assert!(sim.on_ground);
        assert!(
            (s.position.y - rest_height(&sim)).abs() < 0.005,
            "y = {}",
            s.position.y
        );
        assert!(
            s.velocity.length() < 0.02 && s.angular_velocity.length() < 0.05,
            "{s:?}"
        );
        assert!(up(&sim).y > 0.999, "up = {}", up(&sim));
        // At rest the accelerometer reads 1 g upwards.
        assert!(
            (s.accel_body.y - 9.81).abs() < 0.3,
            "accel = {}",
            s.accel_body
        );
    }

    #[test]
    fn a_wall_stops_the_quad() {
        let mut world = World::flat_ground();
        world.add_box(
            Vec3::new(0.0, 5.0, -10.0),
            Quat::IDENTITY,
            Vec3::new(20.0, 10.0, 0.5),
        );
        let mut sim = Sim::default();
        sim.world = Arc::new(world);
        sim.reset(Vec3::new(0.0, 3.0, 0.0), 0.0);
        sim.state.velocity = Vec3::new(0.0, 0.0, -25.0);
        let mut min_z = f32::MAX;
        for _ in 0..3000 {
            sim.step(&Controls::default());
            min_z = min_z.min(sim.state.position.z);
        }
        // Wall face is at z = -9.75; the quad's spheres reach 0.128 m ahead of its centre.
        assert!(min_z > -9.75, "went into the wall: z = {min_z}");
        assert!(sim.on_ground && sim.state.velocity.length() < 0.05);
    }

    #[test]
    fn clipping_a_post_spins_the_quad() {
        let mut world = World::flat_ground();
        // A post just right of the flight line: only the right-hand motors hit it.
        world.add_box(
            Vec3::new(0.16, 5.0, -5.0),
            Quat::IDENTITY,
            Vec3::new(0.1, 10.0, 0.1),
        );
        let mut sim = Sim::default();
        sim.world = Arc::new(world);
        sim.reset(Vec3::new(0.0, 3.0, 0.0), 0.0);
        sim.state.velocity = Vec3::new(0.0, 0.0, -10.0);
        let mut yaw_rate = 0.0f32;
        for _ in 0..800 {
            sim.step(&Controls::default());
            if sim.state.angular_velocity.y.abs() > yaw_rate.abs() {
                yaw_rate = sim.state.angular_velocity.y;
            }
        }
        // Right side held back: the nose swings right, which is negative about +Y.
        assert!(yaw_rate < -3.0, "yaw rate = {yaw_rate}");
        assert!(
            sim.state.position.z < -5.5,
            "should glance off and carry on"
        );
    }

    #[test]
    fn triangle_meshes_are_solid() {
        // A 4 m square platform 2 m up, as two triangles.
        let (a, b, c, d) = (
            Vec3::new(-2.0, 2.0, -2.0),
            Vec3::new(2.0, 2.0, -2.0),
            Vec3::new(2.0, 2.0, 2.0),
            Vec3::new(-2.0, 2.0, 2.0),
        );
        let mut world = World::flat_ground();
        assert!(world.add_triangles(vec![a, c, b, a, d, c]));
        let mut sim = Sim::default();
        sim.world = Arc::new(world);
        sim.reset(Vec3::new(0.0, 3.0, 0.0), 0.0);
        run(&mut sim, 2.0, &Controls::default());
        let y = sim.state.position.y;
        assert!((y - 2.0 - rest_height(&sim)).abs() < 0.01, "y = {y}");
    }

    fn armed(throttle: f32) -> Controls {
        Controls {
            throttle,
            armed: true,
            ..Default::default()
        }
    }

    #[test]
    fn punch_out_sags_the_battery_and_it_recovers() {
        let mut sim = airborne();
        let full = sim.params.open_circuit_voltage(0.0);
        run(&mut sim, 0.5, &armed(1.0));
        let s = sim.state;
        assert!(s.battery_current > 100.0, "current = {}", s.battery_current);
        assert!(
            s.battery_voltage < full - 3.0,
            "voltage = {}",
            s.battery_voltage
        );
        assert!(s.battery_used_ah > 0.0);
        run(&mut sim, 0.5, &armed(0.0));
        let v = sim.state.battery_voltage;
        assert!(v > full - 0.5 && v < full, "voltage = {v}");
    }

    #[test]
    fn a_tired_battery_gives_less_thrust() {
        let climb_after = |used_ah: f32| {
            let mut sim = airborne();
            sim.state.battery_used_ah = used_ah;
            run(&mut sim, 1.0, &armed(1.0));
            sim.state.velocity.y
        };
        let (fresh, tired) = (climb_after(0.0), climb_after(1.15));
        assert!(tired < 0.9 * fresh, "fresh {fresh} m/s, tired {tired} m/s");
    }

    #[test]
    fn thrust_rises_close_to_the_ground() {
        let p = DroneParams::default();
        let lift = |clearance: f32| {
            let mut s = State {
                rotor_speed: [1000.0; 4],
                ..State::default()
            };
            let around = Surroundings {
                clearance: [clearance; 4],
                ..Surroundings::default()
            };
            s.integrate(&p, [0.2; 4], &around, 0.001);
            s.accel_body.y
        };
        let (free, near) = (lift(f32::INFINITY), lift(0.04));
        assert!(
            near > 1.1 * free && near < 1.4 * free,
            "free {free}, near {near}"
        );
        assert!(
            (lift(0.25) / free - 1.0).abs() < 0.01,
            "should be gone by two diameters up"
        );
    }

    #[test]
    fn spinning_rotors_drag_when_moving_edge_on() {
        // Coasting level at 20 m/s on hover throttle.
        let mut sim = airborne();
        sim.state.velocity = Vec3::new(0.0, 0.0, -20.0);
        let c = armed(sim.params.hover_throttle());
        run(&mut sim, 0.3, &c);
        let speed = sim.state.velocity.z.abs();
        // Frame drag alone would take off about 0.9 m/s in this time.
        assert!(speed < 17.5 && speed > 14.0, "speed = {speed}");
    }

    /// Largest body rate seen while holding hover throttle for a second.
    fn wobble(vertical_speed: f32) -> f32 {
        let mut sim = airborne();
        let c = armed(sim.params.hover_throttle());
        run(&mut sim, 0.5, &c);
        sim.state.velocity = Vec3::new(0.0, vertical_speed, 0.0);
        let mut worst = 0.0f32;
        for _ in 0..1000 {
            sim.step(&c);
            // Keep the descent going so the whole second is spent in the wake.
            sim.state.velocity.y = vertical_speed;
            worst = worst.max(sim.state.angular_velocity.length());
        }
        worst
    }

    #[test]
    fn descending_through_its_own_wake_shakes_the_quad() {
        let (hover, sinking, climbing) = (wobble(0.0), wobble(-7.0), wobble(7.0));
        assert!(
            hover < 0.01 && climbing < 0.01,
            "hover {hover}, climbing {climbing}"
        );
        assert!(sinking > 0.2, "sinking {sinking} rad/s");
        // Dropping much faster than the downwash leaves the wake behind again.
        assert!(wobble(-25.0) < 0.01);
    }

    #[test]
    fn noisy_sensors_reach_the_controller_and_runs_repeat() {
        let fly = |noise: SensorNoise| {
            let mut sim = airborne();
            sim.sensor_noise = noise;
            let c = armed(sim.params.hover_throttle());
            run(&mut sim, 1.0, &c);
            (sim.motor_commands, sim.state.position)
        };
        let (clean, _) = fly(SensorNoise::none());
        let (noisy, end) = fly(SensorNoise::default());
        assert!(clean.iter().all(|&m| m == clean[0]), "{clean:?}");
        assert!(noisy.iter().any(|&m| m != noisy[0]), "{noisy:?}");
        // Same seed, same inputs: identical flight.
        assert_eq!((noisy, end), fly(SensorNoise::default()));
    }

    #[test]
    fn mixer_output_stays_in_range() {
        let p = DroneParams::default();
        for throttle in [0.0, 0.5, 1.0] {
            for d in [
                Vec3::splat(0.5),
                Vec3::splat(-0.5),
                Vec3::new(0.5, -0.4, 0.5),
            ] {
                for m in mix(&p, throttle, d) {
                    assert!((0.0..=1.0).contains(&m), "{m}");
                }
            }
        }
    }
}
