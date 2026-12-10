//! What the flight controller's gyro and accelerometer report, and the
//! random disturbances of the rotor wake. Everything random here comes from
//! a fixed-seed generator, so runs are repeatable.

use glam::Vec3;

use crate::dynamics::State;

/// Rotor speed at which vibration reaches its nominal amplitude, rad/s.
const VIBRATION_REFERENCE_SPEED: f32 = 3400.0;
/// Time constant of wake turbulence, s (about 12 Hz).
const TURBULENCE_TAU: f32 = 0.013;

/// How imperfect the sensors are.
#[derive(Clone, Copy, Debug)]
pub struct SensorNoise {
    /// Broadband gyro noise, rad/s RMS per sample.
    pub gyro_noise: f32,
    /// Gyro vibration from one rotor at full speed, rad/s. Grows with rotor
    /// speed squared, at the rotor's turning frequency.
    pub gyro_vibration: f32,
    /// Broadband accelerometer noise, m/s² RMS per sample.
    pub accel_noise: f32,
    /// Accelerometer vibration from one rotor at full speed, m/s².
    pub accel_vibration: f32,
}

impl Default for SensorNoise {
    fn default() -> Self {
        Self {
            gyro_noise: 0.3f32.to_radians(),
            gyro_vibration: 4.0f32.to_radians(),
            accel_noise: 0.3,
            accel_vibration: 3.0,
        }
    }
}

impl SensorNoise {
    /// Perfect sensors.
    pub fn none() -> Self {
        Self {
            gyro_noise: 0.0,
            gyro_vibration: 0.0,
            accel_noise: 0.0,
            accel_vibration: 0.0,
        }
    }
}

/// One sample from the inertial sensors, body frame.
#[derive(Clone, Copy, Debug, Default)]
pub struct Reading {
    /// Angular velocity, rad/s.
    pub gyro: Vec3,
    /// Specific force, m/s².
    pub accel: Vec3,
}

/// Small, fast, repeatable random numbers (xorshift64*).
#[derive(Clone, Debug)]
struct Rng(u64);

impl Rng {
    fn uniform(&mut self) -> f32 {
        self.0 ^= self.0 >> 12;
        self.0 ^= self.0 << 25;
        self.0 ^= self.0 >> 27;
        ((self.0.wrapping_mul(0x2545_F491_4F6C_DD1D) >> 40) as f32) / (1u64 << 24) as f32
    }

    /// Approximately normal, zero mean, unit variance.
    fn normal(&mut self) -> f32 {
        // Sum of 12 uniforms has variance 1.
        (0..12).map(|_| self.uniform()).sum::<f32>() - 6.0
    }

    fn normal3(&mut self) -> Vec3 {
        Vec3::new(self.normal(), self.normal(), self.normal())
    }
}

/// Generates sensor readings and wake turbulence for one quad.
#[derive(Clone, Debug)]
pub struct Disturbances {
    rng: Rng,
    /// Rotation angle of each rotor, rad: the phase of its vibration.
    rotor_angle: [f32; 4],
    turbulence: [f32; 4],
}

impl Default for Disturbances {
    fn default() -> Self {
        Self {
            rng: Rng(0x9E37_79B9_7F4A_7C15),
            rotor_angle: [0.0; 4],
            turbulence: [0.0; 4],
        }
    }
}

impl Disturbances {
    /// Advance by one step; returns what the sensors read for `state`.
    pub fn sample(&mut self, state: &State, noise: &SensorNoise, dt: f32) -> Reading {
        // An out-of-balance rotor shakes the frame once per turn, in the
        // plane of the disc, harder the faster it spins.
        let mut shake = Vec3::ZERO;
        for (angle, w) in self.rotor_angle.iter_mut().zip(state.rotor_speed) {
            *angle = (*angle + w * dt) % std::f32::consts::TAU;
            let strength = (w / VIBRATION_REFERENCE_SPEED).powi(2);
            shake += strength * Vec3::new(angle.cos(), 0.0, angle.sin());
        }
        Reading {
            // Sideways shaking of the arms rocks the frame about the same axes.
            gyro: state.angular_velocity
                + noise.gyro_vibration * Vec3::new(shake.z, 0.3 * shake.x, shake.x)
                + noise.gyro_noise * self.rng.normal3(),
            accel: state.accel_body
                + noise.accel_vibration * shake
                + noise.accel_noise * self.rng.normal3(),
        }
    }

    /// Advance the per-rotor wake turbulence: smooth random signals of
    /// roughly unit variance.
    pub fn turbulence(&mut self, dt: f32) -> [f32; 4] {
        let keep = (-dt / TURBULENCE_TAU).exp();
        let kick = (1.0 - keep * keep).sqrt();
        for t in &mut self.turbulence {
            *t = *t * keep + kick * self.rng.normal();
        }
        self.turbulence
    }
}
