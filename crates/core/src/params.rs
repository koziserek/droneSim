use glam::Vec3;

/// One motor/propeller on the airframe.
#[derive(Clone, Copy, Debug)]
pub struct MotorMount {
    /// Position of the rotor hub relative to the centre of mass, body frame, metres.
    pub position: Vec3,
    /// Sign of the reaction torque the spinning prop puts on the body about +Y.
    /// A prop turning clockwise seen from above gives `+1.0`.
    pub reaction: f32,
}

/// Physical description of the quad. Defaults model a typical 5" build on a
/// 6S battery. The numbers are estimates, not measurements of a real quad.
#[derive(Clone, Debug)]
pub struct DroneParams {
    // --- Airframe ---
    /// All-up weight, kg.
    pub mass: f32,
    /// Principal moments of inertia about body X (pitch), Y (yaw), Z (roll), kg·m².
    pub inertia: Vec3,
    /// Betaflight motor order: rear-right, front-right, rear-left, front-left.
    pub motors: [MotorMount; 4],
    /// Drag area (Cd·A) of the frame seen along each body axis, m².
    pub drag_area: Vec3,
    /// Rotational drag, N·m per rad/s.
    pub angular_drag: f32,

    // --- Propeller ---
    /// Prop radius, m.
    pub prop_radius: f32,
    /// Static thrust per (rad/s)², N·s².
    pub thrust_coeff: f32,
    /// Prop drag torque per newton of static thrust, m.
    pub torque_coeff: f32,
    /// How far the prop advances through still air per radian of rotation
    /// before it stops making thrust, m. Sets how thrust fades with airspeed
    /// along the thrust axis.
    pub pitch_per_radian: f32,
    /// Sideways drag of a spinning rotor moving edge-on through the air,
    /// N per (m/s) per (rad/s). The main drag on a quad at modest tilt.
    pub rotor_drag_coeff: f32,
    /// Moment of inertia of one prop plus motor bell, kg·m².
    pub rotor_inertia: f32,

    // --- Motor and ESC ---
    /// Motor velocity constant, rad/s per volt.
    pub motor_kv: f32,
    /// Winding plus ESC resistance, ohms.
    pub motor_resistance: f32,
    /// ESC current limit when driving, A.
    pub max_current: f32,
    /// ESC current limit when braking (slowing the prop actively), A.
    pub brake_current: f32,
    /// Bearing and windage loss, N·m per rad/s.
    pub rotor_friction: f32,

    // --- Battery ---
    /// Cells in series.
    pub cells: u32,
    /// Capacity, amp-hours.
    pub capacity_ah: f32,
    /// Internal resistance of the whole pack plus wiring, ohms.
    pub battery_resistance: f32,

    // --- Rotor wake effects ---
    /// Mean thrust lost at the worst of descending through one's own wake, 0..1.
    pub wash_thrust_loss: f32,
    /// Size of the random thrust fluctuation there, as a fraction of thrust.
    pub wash_turbulence: f32,

    // --- Built-in flight controller ---
    /// Thrust fraction commanded while armed at zero throttle, 0..1.
    pub idle: f32,

    // --- Environment ---
    /// Air density, kg/m³.
    pub air_density: f32,
    /// Gravitational acceleration, m/s².
    pub gravity: f32,

    // --- Contact ---
    /// The airframe as the world sees it: spheres of `collision_radius`
    /// centred on these body-frame points. The first four sit under the
    /// motors and are what it stands on; the last covers the body and battery.
    pub contact_points: [Vec3; 5],
    /// Radius of each contact sphere, m.
    pub collision_radius: f32,
    /// Fraction of impact speed kept after bouncing off something.
    pub restitution: f32,
    /// Sliding friction coefficient against the world.
    pub friction: f32,
}

impl Default for DroneParams {
    fn default() -> Self {
        // 220 mm wheelbase, true X; rotor discs a little above the centre of mass.
        let (a, h) = (0.078, 0.015);
        Self {
            mass: 0.65,
            inertia: Vec3::new(0.0030, 0.0050, 0.0025),
            motors: [
                MotorMount {
                    position: Vec3::new(a, h, a),
                    reaction: 1.0,
                },
                MotorMount {
                    position: Vec3::new(a, h, -a),
                    reaction: -1.0,
                },
                MotorMount {
                    position: Vec3::new(-a, h, a),
                    reaction: -1.0,
                },
                MotorMount {
                    position: Vec3::new(-a, h, -a),
                    reaction: 1.0,
                },
            ],
            drag_area: Vec3::new(0.010, 0.015, 0.008),
            angular_drag: 0.0005,

            prop_radius: 0.0635,
            thrust_coeff: 1.42e-6,
            torque_coeff: 0.012,
            pitch_per_radian: 0.0174,
            rotor_drag_coeff: 7.7e-5,
            rotor_inertia: 6.5e-6,

            // 1950 KV.
            motor_kv: 1950.0 * std::f32::consts::TAU / 60.0,
            motor_resistance: 0.075,
            max_current: 60.0,
            brake_current: 30.0,
            rotor_friction: 4.0e-6,

            cells: 6,
            capacity_ah: 1.3,
            battery_resistance: 0.030,

            wash_thrust_loss: 0.15,
            wash_turbulence: 0.30,

            idle: 0.01,

            air_density: 1.225,
            gravity: 9.81,

            contact_points: [
                Vec3::new(a, -0.01, a),
                Vec3::new(a, -0.01, -a),
                Vec3::new(-a, -0.01, a),
                Vec3::new(-a, -0.01, -a),
                Vec3::new(0.0, 0.01, 0.0),
            ],
            collision_radius: 0.05,
            restitution: 0.25,
            friction: 0.6,
        }
    }
}

impl DroneParams {
    /// Motor torque per amp, N·m/A (the reciprocal of KV in SI units).
    pub fn motor_kt(&self) -> f32 {
        1.0 / self.motor_kv
    }

    /// Resting voltage of the pack with `used_ah` drawn from it.
    pub fn open_circuit_voltage(&self, used_ah: f32) -> f32 {
        // Typical LiPo cell: (fraction remaining, volts).
        const CURVE: [(f32, f32); 6] = [
            (0.0, 3.20),
            (0.1, 3.50),
            (0.2, 3.65),
            (0.5, 3.80),
            (0.9, 4.05),
            (1.0, 4.20),
        ];
        let left = (1.0 - used_ah / self.capacity_ah).clamp(0.0, 1.0);
        let i = CURVE
            .iter()
            .rposition(|&(f, _)| f <= left)
            .unwrap_or(0)
            .min(CURVE.len() - 2);
        let ((f0, v0), (f1, v1)) = (CURVE[i], CURVE[i + 1]);
        self.cells as f32 * (v0 + (v1 - v0) * (left - f0) / (f1 - f0))
    }

    /// Rotor speed (rad/s) a motor settles at in still air for an ESC signal
    /// (0..1) and battery voltage.
    pub fn steady_rotor_speed(&self, signal: f32, volts: f32) -> f32 {
        // Motor torque = load torque:  kt (u V - w / kv) / R = kq w² + f w
        let kt = self.motor_kt();
        let a = self.torque_coeff * self.thrust_coeff;
        let b = kt / (self.motor_kv * self.motor_resistance) + self.rotor_friction;
        let c = kt * signal * volts / self.motor_resistance;
        (-b + (b * b + 4.0 * a * c).sqrt()) / (2.0 * a)
    }

    /// Static thrust of one motor (N) for an ESC signal on a full, unloaded battery.
    pub fn static_thrust(&self, signal: f32) -> f32 {
        let w = self.steady_rotor_speed(signal, self.open_circuit_voltage(0.0));
        self.thrust_coeff * w * w
    }

    /// Throttle stick position (0..1) at which the built-in controller hovers.
    pub fn hover_throttle(&self) -> f32 {
        // It commands thrust fractions and sends their square root to the ESCs.
        let fraction = self.hover_signal().powi(2);
        ((fraction - self.idle) / (1.0 - self.idle)).clamp(0.0, 1.0)
    }

    /// ESC signal (0..1) that hovers on a full battery, ignoring voltage sag.
    pub fn hover_signal(&self) -> f32 {
        let need = self.mass * self.gravity / 4.0;
        let (mut lo, mut hi) = (0.0f32, 1.0f32);
        for _ in 0..30 {
            let mid = 0.5 * (lo + hi);
            if self.static_thrust(mid) < need {
                lo = mid;
            } else {
                hi = mid;
            }
        }
        0.5 * (lo + hi)
    }
}
