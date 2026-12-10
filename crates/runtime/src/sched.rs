//! Getting a thread onto a CPU promptly when it wakes.
//!
//! The sim loop sleeps most of each millisecond and must wake on time. On a
//! busy machine an ordinary thread can be left waiting several milliseconds
//! behind whatever is already running. Two remedies, best first:
//!
//! 1. Real-time priority (`SCHED_FIFO`): always preempts ordinary threads.
//!    Needs privilege (an `rtprio` limit or `CAP_SYS_NICE`), which desktop
//!    users often lack.
//! 2. A short scheduler slice: on Linux 6.12+ a normal thread may ask for
//!    brief turns, and in exchange the scheduler runs it sooner after it
//!    wakes. No privilege needed.

/// What [`make_responsive`] managed to get for the calling thread.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Scheduling {
    RealTime,
    ShortSlice,
    Default,
}

impl Scheduling {
    pub fn label(self) -> &'static str {
        match self {
            Scheduling::RealTime => "real-time",
            Scheduling::ShortSlice => "short-slice",
            Scheduling::Default => "default",
        }
    }
}

/// Tune the calling thread to wake up promptly. Best effort; never fails.
/// Set `DRONESIM_SCHED=default` to skip it (for comparing timings).
pub fn make_responsive() -> Scheduling {
    if std::env::var_os("DRONESIM_SCHED").is_some_and(|v| v == "default") {
        return Scheduling::Default;
    }
    imp::make_responsive()
}

#[cfg(target_os = "linux")]
mod imp {
    use super::Scheduling;

    /// `struct sched_attr` from the kernel's uapi (libc doesn't export it everywhere).
    #[repr(C)]
    #[derive(Default)]
    struct SchedAttr {
        size: u32,
        sched_policy: u32,
        sched_flags: u64,
        sched_nice: i32,
        sched_priority: u32,
        sched_runtime: u64,
        sched_deadline: u64,
        sched_period: u64,
        sched_util_min: u32,
        sched_util_max: u32,
    }

    /// The shortest slice the kernel accepts, ns.
    const SHORTEST_SLICE_NS: u64 = 100_000;

    pub fn make_responsive() -> Scheduling {
        // SAFETY: plain syscalls on the calling thread with valid, fully
        // initialised arguments; every failure is handled by falling through.
        unsafe {
            // Timers for this thread fire within 1 µs instead of the default 50.
            libc::prctl(libc::PR_SET_TIMERSLACK, 1000 as libc::c_ulong);

            let param = libc::sched_param { sched_priority: 10 };
            if libc::sched_setscheduler(0, libc::SCHED_FIFO | libc::SCHED_RESET_ON_FORK, &param)
                == 0
            {
                return Scheduling::RealTime;
            }

            let attr = SchedAttr {
                size: std::mem::size_of::<SchedAttr>() as u32,
                sched_policy: libc::SCHED_OTHER as u32,
                sched_runtime: SHORTEST_SLICE_NS,
                ..SchedAttr::default()
            };
            if libc::syscall(libc::SYS_sched_setattr, 0, &attr as *const SchedAttr, 0) == 0 {
                return Scheduling::ShortSlice;
            }
        }
        Scheduling::Default
    }
}

#[cfg(not(target_os = "linux"))]
mod imp {
    pub fn make_responsive() -> super::Scheduling {
        super::Scheduling::Default
    }
}
