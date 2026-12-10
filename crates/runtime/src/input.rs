use std::sync::Mutex;
use std::time::Instant;

use dronesim_core::glam::Vec3;

/// What the pilot is asking for right now, whatever it came from.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct PilotInput {
    /// 0..1
    pub throttle: f32,
    /// -1..1, right positive.
    pub roll: f32,
    /// -1..1, nose-down (stick forward) positive.
    pub pitch: f32,
    /// -1..1, right positive.
    pub yaw: f32,
    /// Position of the arm switch. Whether the quad actually arms is decided
    /// by the sim loop (throttle must be low first).
    pub arm_switch: bool,
}

struct HubState {
    input: PilotInput,
    changed: Instant,
    reset_requested: bool,
    /// A new place to respawn at (position, heading), not yet picked up.
    move_spawn: Option<(Vec3, f32)>,
    device: Option<String>,
}

/// The single place every input source writes to and the sim loop reads
/// from. Writers are a device thread or the host's keyboard handling.
pub struct InputHub {
    state: Mutex<HubState>,
}

impl Default for InputHub {
    fn default() -> Self {
        Self {
            state: Mutex::new(HubState {
                input: PilotInput::default(),
                changed: Instant::now(),
                reset_requested: false,
                move_spawn: None,
                device: None,
            }),
        }
    }
}

impl InputHub {
    fn update(&self, f: impl FnOnce(&mut HubState)) {
        let mut s = self.state.lock().unwrap();
        let before = s.input;
        f(&mut s);
        if s.input != before {
            s.changed = Instant::now();
        }
    }

    pub fn set_sticks(&self, throttle: f32, roll: f32, pitch: f32, yaw: f32) {
        self.update(|s| {
            s.input.throttle = throttle.clamp(0.0, 1.0);
            s.input.roll = roll.clamp(-1.0, 1.0);
            s.input.pitch = pitch.clamp(-1.0, 1.0);
            s.input.yaw = yaw.clamp(-1.0, 1.0);
        });
    }

    pub fn set_arm_switch(&self, on: bool) {
        self.update(|s| s.input.arm_switch = on);
    }

    pub fn toggle_arm_switch(&self) {
        self.update(|s| s.input.arm_switch = !s.input.arm_switch);
    }

    /// Ask the sim to respawn. Also flips the arm switch off, so the quad
    /// stays disarmed until the pilot arms again.
    pub fn request_reset(&self) {
        self.update(|s| {
            s.reset_requested = true;
            s.input.arm_switch = false;
        });
    }

    /// Respawn at a new place, which becomes where later resets return to.
    /// `yaw` is the heading in radians about +Y.
    pub fn request_reset_at(&self, position: Vec3, yaw: f32) {
        self.update(|s| {
            s.move_spawn = Some((position, yaw));
            s.reset_requested = true;
            s.input.arm_switch = false;
        });
    }

    /// Latest input, and when it last changed.
    pub fn latest(&self) -> (PilotInput, Instant) {
        let s = self.state.lock().unwrap();
        (s.input, s.changed)
    }

    /// Whether a respawn was asked for, and the new spawn point if it moved.
    pub(crate) fn take_reset(&self) -> (bool, Option<(Vec3, f32)>) {
        let mut s = self.state.lock().unwrap();
        (std::mem::take(&mut s.reset_requested), s.move_spawn.take())
    }

    /// Name of the stick device being read directly, if any.
    pub fn device(&self) -> Option<String> {
        self.state.lock().unwrap().device.clone()
    }

    pub(crate) fn set_device(&self, device: Option<String>) {
        self.update(|s| {
            if device.is_none() {
                // Lost the link: failsafe.
                s.input = PilotInput::default();
            }
            s.device = device;
        });
    }
}
