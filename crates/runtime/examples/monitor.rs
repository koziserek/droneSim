//! Headless check of the real-time loop and direct input:
//! `cargo run --release -p dronesim-runtime --example monitor`

use std::sync::Arc;
use std::time::Duration;

use dronesim_core::glam::Vec3;
use dronesim_core::Sim;
use dronesim_runtime::{spawn_device_reader, InputHub, Runtime};

fn main() {
    let hub = Arc::new(InputHub::default());
    spawn_device_reader(&hub);
    let rt = Runtime::start(Sim::default(), hub.clone(), Vec3::ZERO, 0.0);
    let seconds = std::env::args()
        .nth(1)
        .and_then(|s| s.parse().ok())
        .unwrap_or(u32::MAX);
    for _ in 0..seconds {
        std::thread::sleep(Duration::from_secs(1));
        let s = rt.snapshot();
        println!(
            "{:7.1} Hz  worst late {:6.0} us  late steps {:3}  step {:4.0} us  overruns {}  [{}] | {} | T {:.2} R {:+.2} P {:+.2} Y {:+.2} {} | alt {:.1} m",
            s.stats.rate_hz, s.stats.max_late_us, s.stats.late_steps, s.stats.max_step_us, s.stats.overruns,
            s.stats.scheduling.map_or("-", |m| m.label()),
            hub.device().as_deref().unwrap_or("no stick device"),
            s.input.throttle, s.input.roll, s.input.pitch, s.input.yaw,
            if s.armed { "ARMED" } else { "disarmed" },
            s.state.position.y,
        );
    }
}
