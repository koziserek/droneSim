//! Flies the quad with real Betaflight firmware loaded into this process.
//!
//! The firmware is built as a shared library (`scripts/build-betaflight.sh`)
//! whose clock only advances when we say so. Every sim step hands it the
//! sensor readings, lets it run for exactly one step of its own time, and
//! takes the motor outputs it produced: sensors in, motors out, within the
//! same step, with no sockets, no scheduling jitter and identical results on
//! every run.
//!
//! Compared with [`crate::BetaflightSitl`] (the firmware as a separate
//! process) this removes a step of delay. The price is the small patch to
//! Betaflight's simulator platform file kept in `patches/`.

use std::ffi::{c_char, c_int, CString};
use std::fs;
use std::io::{self, ErrorKind};
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, AtomicU32, Ordering};

use dronesim_core::{FcInput, FlightController};
use libloading::Library;

use crate::betaflight::{provision, rc_channels, state_packet};

const BFSIM_OK: c_int = 0;
const BFSIM_REBOOT: c_int = 1;

/// New RC frame every other 1 kHz step, the rate of a fast ExpressLRS link.
const RC_EVERY_N_STEPS: u64 = 2;

/// The firmware keeps its state in globals, so one copy of the library can
/// only be one flight controller. We allow a single one at a time (it also
/// owns the configurator's TCP port).
static IN_USE: AtomicBool = AtomicBool::new(false);
static BOOT_COUNT: AtomicU32 = AtomicU32::new(0);

pub struct BetaflightInProcessConfig {
    /// `libbetaflight_inprocess.so` from `scripts/build-betaflight.sh`.
    pub library: PathBuf,
    /// The stock SITL executable; only used on first run, to turn our default
    /// settings into the firmware's saved configuration.
    pub sitl_binary: PathBuf,
    /// Where the firmware keeps `eeprom.bin`. Shared with [`crate::BetaflightSitl`].
    pub workdir: PathBuf,
}

type InitFn = unsafe extern "C" fn(*const c_char) -> c_int;
type StepFn = unsafe extern "C" fn(*const f64, *const u16, u32, *mut f32) -> c_int;
type ShutdownFn = unsafe extern "C" fn();

/// One booted copy of the firmware.
struct Firmware {
    step: StepFn,
    shutdown: ShutdownFn,
    /// Keeps the code mapped for as long as the function pointers are used.
    _library: Library,
}

impl Firmware {
    fn boot(config: &BetaflightInProcessConfig) -> io::Result<Self> {
        // Loading the same file twice gives the same, already-used globals.
        // A reboot needs pristine ones, so every boot loads its own copy.
        let n = BOOT_COUNT.fetch_add(1, Ordering::Relaxed);
        let copy = config
            .workdir
            .join(format!(".firmware-{}-{n}.so", std::process::id()));
        fs::copy(&config.library, &copy)?;
        // SAFETY: the library is our own build of Betaflight; its only load-time
        // code is ordinary C static initialisation.
        let library = unsafe { Library::new(&copy) };
        // Once mapped, the file itself is no longer needed.
        let _ = fs::remove_file(&copy);
        let library = library.map_err(io::Error::other)?;

        // SAFETY: the symbol types match the definitions in the patch
        // (`bfsimInit`, `bfsimStep`, `bfsimShutdown` in sitl.c).
        let (init, step, shutdown) = unsafe {
            (
                *library
                    .get::<InitFn>(b"bfsimInit\0")
                    .map_err(io::Error::other)?,
                *library
                    .get::<StepFn>(b"bfsimStep\0")
                    .map_err(io::Error::other)?,
                *library
                    .get::<ShutdownFn>(b"bfsimShutdown\0")
                    .map_err(io::Error::other)?,
            )
        };

        let eeprom = config.workdir.join("eeprom.bin");
        let eeprom = CString::new(eeprom.to_string_lossy().as_bytes()).map_err(|_| {
            io::Error::new(ErrorKind::InvalidInput, "work directory path contains NUL")
        })?;
        // SAFETY: `eeprom` is a valid NUL-terminated string for the call.
        let status = unsafe { init(eeprom.as_ptr()) };
        if status != BFSIM_OK {
            return Err(io::Error::other(format!(
                "Betaflight failed to boot (status {status})"
            )));
        }
        Ok(Self {
            step,
            shutdown,
            _library: library,
        })
    }
}

impl Drop for Firmware {
    fn drop(&mut self) {
        // SAFETY: stops the firmware's helper thread, after which nothing is
        // executing library code and it may be unloaded.
        unsafe { (self.shutdown)() }
    }
}

pub struct BetaflightInProcess {
    config: BetaflightInProcessConfig,
    /// `None` once the firmware has died and could not be restarted.
    firmware: Option<Firmware>,
    time: f64,
    steps: u64,
}

impl BetaflightInProcess {
    pub fn launch(config: BetaflightInProcessConfig) -> io::Result<Self> {
        if !config.library.is_file() {
            return Err(io::Error::new(
                ErrorKind::NotFound,
                format!(
                    "Betaflight library not found at {}",
                    config.library.display()
                ),
            ));
        }
        if IN_USE.swap(true, Ordering::SeqCst) {
            return Err(io::Error::other(
                "an in-process Betaflight is already running",
            ));
        }
        let boot = || {
            fs::create_dir_all(&config.workdir)?;
            if !config.workdir.join("eeprom.bin").exists() {
                provision(&config.sitl_binary, &config.workdir)?;
            }
            Firmware::boot(&config)
        };
        match boot() {
            Ok(firmware) => Ok(Self {
                config,
                firmware: Some(firmware),
                time: 0.0,
                steps: 0,
            }),
            Err(e) => {
                IN_USE.store(false, Ordering::SeqCst);
                Err(e)
            }
        }
    }
}

impl FlightController for BetaflightInProcess {
    fn step(&mut self, input: &FcInput) -> [f32; 4] {
        let Some(firmware) = &self.firmware else {
            return [0.0; 4];
        };
        self.time += input.dt as f64;
        self.steps += 1;

        let state = state_packet(input, self.time);
        let rc = rc_channels(input);
        let rc_ptr = if self.steps.is_multiple_of(RC_EVERY_N_STEPS) {
            rc.as_ptr()
        } else {
            std::ptr::null()
        };
        let step_us = (input.dt * 1e6).round() as u32;
        let mut motors = [0.0f32; 4];
        // SAFETY: the pointers are to live arrays of the sizes the firmware
        // expects (18 doubles, 16 channels, 4 floats); RC may be null.
        let status =
            unsafe { (firmware.step)(state.as_ptr(), rc_ptr, step_us, motors.as_mut_ptr()) };
        if status == BFSIM_OK {
            return motors.map(|m| m.clamp(0.0, 1.0));
        }

        // The firmware stopped. A reboot is routine (it follows every "save"
        // in the configurator): start a fresh copy, which re-reads its settings.
        self.firmware = None;
        if status == BFSIM_REBOOT {
            match Firmware::boot(&self.config) {
                Ok(firmware) => self.firmware = Some(firmware),
                Err(e) => eprintln!("dronesim: Betaflight did not come back after reboot: {e}"),
            }
        } else {
            eprintln!("dronesim: Betaflight stopped with a fatal error (status {status})");
        }
        [0.0; 4]
    }

    fn reset(&mut self) {
        // Firmware state survives a respawn, as it would if you carried the
        // quad back to the start. It is disarmed by the arm switch going low.
    }

    fn name(&self) -> &str {
        "Betaflight (in-process)"
    }
}

impl Drop for BetaflightInProcess {
    fn drop(&mut self) {
        self.firmware = None;
        IN_USE.store(false, Ordering::SeqCst);
    }
}
