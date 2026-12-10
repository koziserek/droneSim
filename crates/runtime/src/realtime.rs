use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::thread::{self, JoinHandle};
use std::time::{Duration, Instant};

use dronesim_core::glam::Vec3;
use dronesim_core::{Controls, FcLinkStats, Sim, State};

use crate::input::{InputHub, PilotInput};
use crate::sched::{make_responsive, Scheduling};

/// Timing health of the sim loop over the last second.
#[derive(Clone, Copy, Debug, Default)]
pub struct LoopStats {
    /// Steps actually run per second.
    pub rate_hz: f32,
    /// Worst lateness of a step against its deadline, µs.
    pub max_late_us: f32,
    /// Steps that started more than 250 µs late.
    pub late_steps: u32,
    /// Longest a single step took to compute, µs.
    pub max_step_us: f32,
    /// Times the loop fell so far behind it had to drop simulated time.
    pub overruns: u32,
    /// Link health of an out-of-process flight controller, if one is in use.
    pub fc_link: Option<FcLinkStats>,
    /// How the loop's thread is scheduled; `None` until the first report.
    pub scheduling: Option<Scheduling>,
}

/// A consistent copy of the sim, published after every step.
#[derive(Clone, Copy, Debug)]
pub struct Snapshot {
    pub state: State,
    pub motor_commands: [f32; 4],
    pub on_ground: bool,
    pub armed: bool,
    pub input: PilotInput,
    /// Simulated time, s.
    pub sim_time: f64,
    /// Wall-clock instant `state` is valid for.
    pub valid_at: Instant,
    pub stats: LoopStats,
}

impl Snapshot {
    /// Longest gap in sim updates that drawing will bridge, s.
    const MAX_COAST: f32 = 0.025;

    /// The state as it should be drawn at `now`: the snapshot coasted
    /// forward over the fraction of a step since it was taken.
    pub fn state_at(&self, now: Instant) -> State {
        let age = now.saturating_duration_since(self.valid_at).as_secs_f32();
        // Coasting also hides the odd late step on a busy machine. Past a
        // few frames' worth the loop has really stalled: freeze rather than
        // fly off.
        self.state.extrapolated(age.min(Self::MAX_COAST))
    }
}

struct Shared {
    running: AtomicBool,
    snapshot: Mutex<Snapshot>,
}

/// Owns the thread that steps the sim in real time.
pub struct Runtime {
    shared: Arc<Shared>,
    hub: Arc<InputHub>,
    fc_name: String,
    thread: Option<JoinHandle<()>>,
}

impl Runtime {
    /// Take ownership of `sim` and start flying it from `spawn`.
    pub fn start(mut sim: Sim, hub: Arc<InputHub>, spawn: Vec3, spawn_yaw: f32) -> Self {
        sim.reset(spawn, spawn_yaw);
        let fc_name = sim.fc.name().to_owned();
        let shared = Arc::new(Shared {
            running: AtomicBool::new(true),
            snapshot: Mutex::new(Snapshot {
                state: sim.state,
                motor_commands: [0.0; 4],
                on_ground: false,
                armed: false,
                input: PilotInput::default(),
                sim_time: 0.0,
                valid_at: Instant::now(),
                stats: LoopStats::default(),
            }),
        });
        let thread = {
            let (shared, hub) = (shared.clone(), hub.clone());
            thread::Builder::new()
                .name("dronesim-loop".into())
                .spawn(move || run(sim, &shared, &hub, spawn, spawn_yaw))
                .expect("spawn sim thread")
        };
        Self {
            shared,
            hub,
            fc_name,
            thread: Some(thread),
        }
    }

    pub fn hub(&self) -> &Arc<InputHub> {
        &self.hub
    }

    pub fn fc_name(&self) -> &str {
        &self.fc_name
    }

    pub fn snapshot(&self) -> Snapshot {
        *self.shared.snapshot.lock().unwrap()
    }
}

impl Drop for Runtime {
    fn drop(&mut self) {
        self.shared.running.store(false, Ordering::Relaxed);
        if let Some(t) = self.thread.take() {
            let _ = t.join();
        }
    }
}

fn run(mut sim: Sim, shared: &Shared, hub: &InputHub, mut spawn: Vec3, mut spawn_yaw: f32) {
    let period = Duration::from_secs_f64(Sim::DT as f64);
    let scheduling = make_responsive();

    let mut armed = false;
    let mut stats = LoopStats::default();
    let mut window = Window::new();
    let mut deadline = Instant::now() + period;

    while shared.running.load(Ordering::Relaxed) {
        wait_until(deadline);
        let started = Instant::now();
        let late = started - deadline;
        if late > period * 20 {
            // Hopelessly behind (suspend, debugger...): drop the backlog.
            deadline = started;
            window.overruns += 1;
        }

        let (reset, moved) = hub.take_reset();
        if let Some(to) = moved {
            (spawn, spawn_yaw) = to;
        }
        if reset {
            sim.reset(spawn, spawn_yaw);
            armed = false;
        }
        // Sample the sticks as late as possible, right before they are used.
        let (input, _) = hub.latest();
        // Like a real FC: the switch arms only once throttle is low, and
        // disarms immediately.
        armed = input.arm_switch && (armed || input.throttle < 0.1);

        sim.step(&Controls {
            throttle: input.throttle,
            roll: input.roll,
            pitch: input.pitch,
            yaw: input.yaw,
            armed,
        });

        if let Some(s) = window.record(late, started.elapsed()) {
            stats = LoopStats {
                fc_link: sim.fc.take_link_stats(),
                scheduling: Some(scheduling),
                ..s
            };
        }
        *shared.snapshot.lock().unwrap() = Snapshot {
            state: sim.state,
            motor_commands: sim.motor_commands,
            on_ground: sim.on_ground,
            armed,
            input,
            sim_time: sim.time,
            // Stamp with the schedule, not the jittery wake-up, so display
            // extrapolation stays smooth.
            valid_at: deadline,
            stats,
        };
        deadline += period;
    }
}

/// Accumulates one second of loop timing.
struct Window {
    since: Instant,
    steps: u32,
    max_late: Duration,
    max_step: Duration,
    late_steps: u32,
    overruns: u32,
}

impl Window {
    fn new() -> Self {
        Self {
            since: Instant::now(),
            steps: 0,
            max_late: Duration::ZERO,
            max_step: Duration::ZERO,
            late_steps: 0,
            overruns: 0,
        }
    }

    fn record(&mut self, late: Duration, step: Duration) -> Option<LoopStats> {
        self.steps += 1;
        self.max_late = self.max_late.max(late);
        self.late_steps += (late > Duration::from_micros(250)) as u32;
        self.max_step = self.max_step.max(step);
        let elapsed = self.since.elapsed();
        if elapsed < Duration::from_secs(1) {
            return None;
        }
        let stats = LoopStats {
            rate_hz: self.steps as f32 / elapsed.as_secs_f32(),
            max_late_us: self.max_late.as_secs_f32() * 1e6,
            max_step_us: self.max_step.as_secs_f32() * 1e6,
            late_steps: self.late_steps,
            overruns: self.overruns,
            fc_link: None,
            scheduling: None,
        };
        *self = Self::new();
        Some(stats)
    }
}

/// Sleep for most of the wait, then spin the last stretch: the OS wakes
/// sleepers tens of microseconds late, which is too coarse for a 1 ms period.
fn wait_until(deadline: Instant) {
    const SPIN: Duration = Duration::from_micros(80);
    let now = Instant::now();
    if deadline > now + SPIN {
        thread::sleep(deadline - now - SPIN);
    }
    while Instant::now() < deadline {
        std::hint::spin_loop();
    }
}
