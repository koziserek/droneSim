//! Runs a [`dronesim_core::Sim`] against the wall clock on its own thread and
//! feeds it stick input that never waits for a rendered frame.
//!
//! ```text
//! radio / pad --evdev thread--> InputHub --> sim thread (1 kHz) --> Snapshot --> renderer
//! ```

pub mod betaflight;
pub mod betaflight_inprocess;
pub mod input;
pub mod realtime;
pub mod sched;
pub mod sound;

#[cfg(target_os = "linux")]
mod evdev_input;

pub use betaflight::{BetaflightConfig, BetaflightSitl};
pub use betaflight_inprocess::{BetaflightInProcess, BetaflightInProcessConfig};
pub use input::{InputHub, PilotInput};
pub use realtime::{LoopStats, Runtime, Snapshot};
pub use sched::Scheduling;
pub use sound::PropSound;

use std::sync::Arc;

/// Start reading sticks straight from the OS, bypassing the game engine.
/// Returns false where no direct backend exists; the host should then feed
/// the hub itself.
pub fn spawn_device_reader(hub: &Arc<InputHub>) -> bool {
    #[cfg(target_os = "linux")]
    {
        evdev_input::spawn(hub);
        true
    }
    #[cfg(not(target_os = "linux"))]
    {
        let _ = hub;
        false
    }
}
