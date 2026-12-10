//! Acro (rate mode) flight controller: stick rates, rate PID and motor mixer.

use glam::Vec3;

use crate::params::DroneParams;

/// Pilot input. Sticks follow the usual convention: positive roll = right,
/// positive pitch = nose down (stick forward), positive yaw = nose right.
#[derive(Clone, Copy, Debug, Default)]
pub struct Controls {
    /// 0..1
    pub throttle: f32,
    /// -1..1
    pub roll: f32,
    /// -1..1
    pub pitch: f32,
    /// -1..1
    pub yaw: f32,
    pub armed: bool,
}

/// Betaflight "Actual" rates for one axis.
#[derive(Clone, Copy, Debug)]
pub struct AxisRate {
    /// Rotation rate per unit of stick around centre, deg/s.
    pub center: f32,
    /// Rotation rate at full deflection, deg/s.
    pub max: f32,
    /// 0 = linear, 1 = very soft centre.
    pub expo: f32,
}

impl AxisRate {
    /// Commanded rate in rad/s for a stick position in -1..1.
    pub fn apply(&self, stick: f32) -> f32 {
        let s = stick.clamp(-1.0, 1.0);
        let a = s.abs();
        let curve = a * (s.powi(5) * self.expo + s * (1.0 - self.expo));
        let deg = s * self.center + (self.max - self.center).max(0.0) * curve;
        deg.to_radians()
    }
}

#[derive(Clone, Copy, Debug)]
pub struct Rates {
    pub roll: AxisRate,
    pub pitch: AxisRate,
    pub yaw: AxisRate,
}

impl Default for Rates {
    fn default() -> Self {
        let rp = AxisRate {
            center: 150.0,
            max: 720.0,
            expo: 0.4,
        };
        Self {
            roll: rp,
            pitch: rp,
            yaw: AxisRate {
                center: 150.0,
                max: 540.0,
                expo: 0.3,
            },
        }
    }
}

impl Rates {
    /// Desired angular velocity in the body frame (rad/s).
    ///
    /// Body axes are X right, Y up, -Z forward, so by the right-hand rule a
    /// positive rate about X is nose-up, about Y is nose-left and about Z is
    /// roll-left: the opposite of every stick's positive direction.
    pub fn body_setpoint(&self, c: &Controls) -> Vec3 {
        Vec3::new(
            -self.pitch.apply(c.pitch),
            -self.yaw.apply(c.yaw),
            -self.roll.apply(c.roll),
        )
    }
}

#[derive(Clone, Copy, Debug)]
pub struct AxisGains {
    pub p: f32,
    pub i: f32,
    pub d: f32,
    /// Clamp on this axis' total output (fraction of motor range).
    pub limit: f32,
}

const D_TERM_CUTOFF_HZ: f32 = 80.0;

/// Rate PID, one loop per body axis. Output is a normalised torque demand.
#[derive(Clone, Debug)]
pub struct RateController {
    /// Gains for body X (pitch), Y (yaw), Z (roll).
    pub gains: [AxisGains; 3],
    integral: Vec3,
    last_gyro: Vec3,
    /// Low-passed rate of change of the gyro, for the D term.
    gyro_rate: Vec3,
}

impl Default for RateController {
    fn default() -> Self {
        Self {
            gains: [
                AxisGains {
                    p: 0.060,
                    i: 0.30,
                    d: 0.0008,
                    limit: 0.5,
                },
                AxisGains {
                    p: 0.110,
                    i: 0.30,
                    d: 0.0,
                    limit: 0.4,
                },
                AxisGains {
                    p: 0.050,
                    i: 0.25,
                    d: 0.0006,
                    limit: 0.5,
                },
            ],
            integral: Vec3::ZERO,
            last_gyro: Vec3::ZERO,
            gyro_rate: Vec3::ZERO,
        }
    }
}

impl RateController {
    pub fn reset(&mut self) {
        self.integral = Vec3::ZERO;
        self.last_gyro = Vec3::ZERO;
        self.gyro_rate = Vec3::ZERO;
    }

    pub fn reset_integral(&mut self) {
        self.integral = Vec3::ZERO;
    }

    pub fn update(&mut self, setpoint: Vec3, gyro: Vec3, dt: f32) -> Vec3 {
        let error = setpoint - gyro;
        // Derivative on measurement, so stick steps don't kick the motors.
        // Differentiating a noisy gyro amplifies the noise, so smooth it.
        let blend = dt / (dt + 1.0 / (std::f32::consts::TAU * D_TERM_CUTOFF_HZ));
        self.gyro_rate += ((gyro - self.last_gyro) / dt - self.gyro_rate) * blend;
        self.last_gyro = gyro;
        let gyro_rate = self.gyro_rate;

        let mut out = Vec3::ZERO;
        for axis in 0..3 {
            let g = self.gains[axis];
            let pd = g.p * error[axis] - g.d * gyro_rate[axis];
            // Anti-windup: while the output is pinned at its limit, only let
            // the integral move back towards zero.
            let sum = pd + self.integral[axis];
            let saturated = sum.abs() >= g.limit && sum * error[axis] > 0.0;
            if !saturated {
                self.integral[axis] =
                    (self.integral[axis] + g.i * error[axis] * dt).clamp(-g.limit, g.limit);
            }
            out[axis] = (pd + self.integral[axis]).clamp(-g.limit, g.limit);
        }
        out
    }
}

/// Turn a throttle and a body torque demand into four thrust commands in
/// 0..1 (fractions of full thrust).
///
/// Behaves like Betaflight's airmode: the torque demand keeps full authority
/// at any throttle, and throttle is shifted to make room for it.
pub fn mix(p: &DroneParams, throttle: f32, demand: Vec3) -> [f32; 4] {
    let mut m = [0.0f32; 4];
    let (mut lo, mut hi) = (f32::MAX, f32::MIN);
    for (out, mount) in m.iter_mut().zip(&p.motors) {
        // Thrust at this mount pushes the body about X by -z and about Z by +x.
        *out = -mount.position.z.signum() * demand.x
            + mount.reaction * demand.y
            + mount.position.x.signum() * demand.z;
        lo = lo.min(*out);
        hi = hi.max(*out);
    }

    let range = hi - lo;
    let scale = if range > 1.0 { 1.0 / range } else { 1.0 };
    let (lo, hi) = (lo * scale, hi * scale);

    let base = p.idle + (1.0 - p.idle) * throttle.clamp(0.0, 1.0);
    let base = base.max(-lo).min(1.0 - hi);
    m.map(|v| (base + v * scale).clamp(0.0, 1.0))
}
