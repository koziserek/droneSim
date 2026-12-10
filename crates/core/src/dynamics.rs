use glam::{Quat, Vec3};

use crate::params::DroneParams;

/// Full rigid-body, motor and battery state of the quad.
#[derive(Clone, Copy, Debug)]
pub struct State {
    /// World position of the centre of mass, m.
    pub position: Vec3,
    /// World velocity, m/s.
    pub velocity: Vec3,
    /// Body-to-world rotation.
    pub rotation: Quat,
    /// Angular velocity in the body frame, rad/s.
    pub angular_velocity: Vec3,
    /// Speed of each rotor, rad/s.
    pub rotor_speed: [f32; 4],
    /// Specific force in the body frame, m/s²: what an ideal accelerometer
    /// reads. Zero in free fall, +g along body Y in a level hover.
    pub accel_body: Vec3,
    /// Charge drawn from the battery so far, amp-hours.
    pub battery_used_ah: f32,
    /// Battery terminal voltage under the present load, V.
    pub battery_voltage: f32,
    /// Current being drawn from the battery, A.
    pub battery_current: f32,
}

impl Default for State {
    fn default() -> Self {
        Self {
            position: Vec3::ZERO,
            velocity: Vec3::ZERO,
            rotation: Quat::IDENTITY,
            angular_velocity: Vec3::ZERO,
            rotor_speed: [0.0; 4],
            accel_body: Vec3::ZERO,
            battery_used_ah: 0.0,
            battery_voltage: 0.0,
            battery_current: 0.0,
        }
    }
}

/// The surroundings of the quad for one step, supplied by the sim.
#[derive(Clone, Copy, Debug)]
pub struct Surroundings {
    /// Velocity of the air mass, world frame, m/s.
    pub wind: Vec3,
    /// Height of each rotor above whatever is beneath it, m (infinite if nothing near).
    pub clearance: [f32; 4],
    /// Per-rotor wake turbulence signal, roughly unit variance.
    pub turbulence: [f32; 4],
}

impl Default for Surroundings {
    fn default() -> Self {
        Self {
            wind: Vec3::ZERO,
            clearance: [f32::INFINITY; 4],
            turbulence: [0.0; 4],
        }
    }
}

fn smoothstep(lo: f32, hi: f32, x: f32) -> f32 {
    let t = ((x - lo) / (hi - lo)).clamp(0.0, 1.0);
    t * t * (3.0 - 2.0 * t)
}

impl State {
    /// Heading in radians about +Y (positive = nose to the left).
    pub fn yaw(&self) -> f32 {
        let mut f = self.rotation * Vec3::NEG_Z;
        if f.x.abs() + f.z.abs() < 1e-4 {
            // Nose pointing straight up or down: fall back to the belly/top axis.
            f = self.rotation * Vec3::Y;
        }
        (-f.x).atan2(-f.z)
    }

    /// The state `dt` seconds on, assuming it keeps coasting at its current
    /// linear and angular velocity. For display between simulation steps.
    pub fn extrapolated(&self, dt: f32) -> State {
        State {
            position: self.position + self.velocity * dt,
            rotation: (self.rotation * Quat::from_scaled_axis(self.angular_velocity * dt))
                .normalize(),
            ..*self
        }
    }

    /// Advance the state by `dt` seconds. `signals` are the ESC inputs, 0..1:
    /// the fraction of battery voltage each motor is driven with.
    /// Semi-implicit Euler; intended for dt around 1 ms.
    pub fn integrate(
        &mut self,
        p: &DroneParams,
        signals: [f32; 4],
        around: &Surroundings,
        dt: f32,
    ) {
        let to_body = self.rotation.inverse();
        let air_velocity = to_body * (self.velocity - around.wind);
        let spin = self.angular_velocity;
        let disc_area = std::f32::consts::PI * p.prop_radius * p.prop_radius;
        // How level the rotor discs are; ground effect needs them facing down.
        let levelness = (self.rotation * Vec3::Y).y.max(0.0);

        let signals = signals.map(|s| s.clamp(0.0, 1.0));
        let volts = self.battery_voltage_for(p, signals);
        let kt = p.motor_kt();

        let mut force = Vec3::ZERO;
        let mut torque = Vec3::ZERO;
        let mut rotor_momentum = 0.0;
        let mut battery_current = 0.0;
        for (i, mount) in p.motors.iter().enumerate() {
            let w = self.rotor_speed[i];

            // --- Motor: current from the voltage left over after back-EMF.
            let current = if signals[i] > 0.0 {
                ((signals[i] * volts - w / p.motor_kv) / p.motor_resistance)
                    .clamp(-p.brake_current, p.max_current)
            } else {
                0.0 // ESC off: the rotor coasts
            };
            battery_current += signals[i] * current;

            // --- Rotor aerodynamics, from the air's velocity at this hub.
            let hub = air_velocity + spin.cross(mount.position);
            let axial = hub.y; // positive: climbing along the thrust axis
            let edge_on = Vec3::new(hub.x, 0.0, hub.z);
            let static_thrust = p.thrust_coeff * w * w;

            // Thrust fades as the air comes down through the disc (climbing),
            // and grows somewhat when it comes up through it.
            let inflow = (1.0 - axial / (p.pitch_per_radian * w.max(50.0))).clamp(0.0, 1.25);
            // Air crossing the disc edge-on adds lift ("translational lift").
            let advance = (edge_on.length() / (w * p.prop_radius).max(1.0)).min(0.5);
            let translational = 1.0 + 1.5 * advance * advance;

            // Descending into its own wake, a rotor recirculates dirty air:
            // thrust drops and fluctuates. Worst when sinking at about the
            // speed the rotor blows air down; sideways motion leaves the wake behind.
            let downwash = (static_thrust / (2.0 * p.air_density * disc_area))
                .sqrt()
                .max(0.5);
            let sink = -axial / downwash;
            let in_wake = smoothstep(0.2, 0.8, sink)
                * (1.0 - smoothstep(1.4, 2.2, sink))
                * (1.0 - edge_on.length() / (2.5 * downwash)).max(0.0);
            let wake =
                1.0 - in_wake * (p.wash_thrust_loss + p.wash_turbulence * around.turbulence[i]);

            // Close to a surface the downwash is cushioned and thrust rises.
            let ratio = p.prop_radius / (4.0 * around.clearance[i].max(0.5 * p.prop_radius));
            let ground_effect = 1.0 + (1.0 / (1.0 - ratio * ratio) - 1.0) * levelness * levelness;

            let thrust = static_thrust * inflow * translational * wake.max(0.0) * ground_effect;
            // A prop moving into its own airflow is easier to turn.
            let load_torque = p.torque_coeff * static_thrust * (0.4 + 0.6 * inflow.min(1.0));
            // A spinning rotor dragged edge-on through the air resists it.
            let rotor_drag = -p.rotor_drag_coeff * w * edge_on;

            let rotor_force = Vec3::new(0.0, thrust, 0.0) + rotor_drag;
            force += rotor_force;
            torque += mount.position.cross(rotor_force);

            // --- Rotor speed, and what turning the rotor does to the frame.
            let shaft_torque = kt * current - p.rotor_friction * w;
            let new_w = (w + (shaft_torque - load_torque) / p.rotor_inertia * dt).max(0.0);
            // The frame feels the opposite of what the motor does to the rotor:
            // holding it against prop drag, and spinning it up or down.
            torque.y += mount.reaction * (load_torque + p.rotor_inertia * (new_w - w) / dt);
            self.rotor_speed[i] = new_w;
            // Clockwise props (reaction +1) spin about -Y.
            rotor_momentum -= mount.reaction * p.rotor_inertia * new_w;
        }

        self.battery_current = battery_current;
        self.battery_voltage =
            p.open_circuit_voltage(self.battery_used_ah) - battery_current * p.battery_resistance;
        self.battery_used_ah = (self.battery_used_ah + battery_current * dt / 3600.0).max(0.0);

        // Airframe drag.
        force -= 0.5 * p.air_density * p.drag_area * air_velocity.length() * air_velocity;
        torque -= p.angular_drag * spin;
        // Gyroscopic reaction of the spinning rotors to the frame turning.
        torque -= spin.cross(Vec3::new(0.0, rotor_momentum, 0.0));

        self.accel_body = force / p.mass;
        let accel = self.rotation * self.accel_body - Vec3::Y * p.gravity;
        let ang_accel = (torque - spin.cross(p.inertia * spin)) / p.inertia;

        self.velocity += accel * dt;
        self.position += self.velocity * dt;
        self.angular_velocity += ang_accel * dt;
        self.rotation =
            (self.rotation * Quat::from_scaled_axis(self.angular_velocity * dt)).normalize();
    }

    /// Battery voltage with the motors drawing what these signals ask for.
    /// Voltage and current depend on each other; ignoring the ESC current
    /// limits there is an exact solution, used here.
    fn battery_voltage_for(&self, p: &DroneParams, signals: [f32; 4]) -> f32 {
        let open = p.open_circuit_voltage(self.battery_used_ah);
        // I = sum u (u V - e) / R  and  V = open - I Rb
        let (mut uu, mut ue) = (0.0, 0.0);
        for (u, w) in signals.iter().zip(self.rotor_speed) {
            uu += u * u;
            ue += u * w / p.motor_kv;
        }
        let k = p.battery_resistance / p.motor_resistance;
        ((open + k * ue) / (1.0 + k * uu)).clamp(0.5 * open, 1.1 * open)
    }
}
