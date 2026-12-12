//! Godot 4 bindings: a `Drone` node that shows a quad simulated on its own
//! real-time thread.

use std::sync::Arc;
use std::time::Instant;

use dronesim_core::glam::{Quat, Vec3};
use dronesim_core::{DroneParams, FlightController, Sim, World};
use dronesim_runtime::{
    spawn_device_reader, BetaflightConfig, BetaflightInProcess, BetaflightInProcessConfig,
    BetaflightSitl, InputHub, PropSound, Runtime, Snapshot,
};
use godot::classes::{
    AudioServer, AudioStreamGenerator, AudioStreamGeneratorPlayback, AudioStreamPlayer, INode3D,
    Node3D,
};
use godot::prelude::*;

struct DroneSimExtension;

#[gdextension]
unsafe impl ExtensionLibrary for DroneSimExtension {}

/// A simulated quadcopter.
///
/// Physics and the flight controller run at 1 kHz on a dedicated thread,
/// independent of the frame rate. A gamepad or radio is read directly from
/// the OS on another thread; the node only draws the newest state each frame.
/// Without such a device, feed it from script with `set_sticks()`.
#[derive(GodotClass)]
#[class(base=Node3D)]
struct Drone {
    hub: Arc<InputHub>,
    runtime: Option<Runtime>,
    last: Option<Snapshot>,
    spawn: (Vec3, f32),
    /// Collision geometry being assembled, until the node enters the tree.
    building: Option<World>,
    world: Arc<World>,
    sound: Option<Sound>,
    paused: bool,
    wind: Vec3,
    base: Base<Node3D>,
}

/// Prop sound: synthesised here each frame and queued on a Godot player.
struct Sound {
    synth: PropSound,
    player: Gd<AudioStreamPlayer>,
    playback: Gd<AudioStreamGeneratorPlayback>,
    samples: Vec<(f32, f32)>,
    /// Frames the player's queue holds when empty.
    capacity: usize,
    /// Frames to keep queued. Fewer reacts sooner to the sticks; too few and
    /// the queue runs dry between frames, which is heard as crackle.
    queue: usize,
    /// Times the queue ran dry, as last counted by the player.
    skips: i32,
}

/// Sound queued at the start, s. Grows by this much each time the queue
/// runs dry, up to `SOUND_QUEUE_MAX`.
const SOUND_QUEUE_STEP: f32 = 0.02;
const SOUND_QUEUE_MAX: f32 = 0.25;

#[godot_api]
impl INode3D for Drone {
    fn init(base: Base<Node3D>) -> Self {
        Self {
            hub: Arc::new(InputHub::default()),
            runtime: None,
            last: None,
            spawn: (Vec3::ZERO, 0.0),
            building: Some(World::default()),
            world: Arc::new(World::default()),
            sound: None,
            paused: false,
            wind: Vec3::ZERO,
            base,
        }
    }

    fn ready(&mut self) {
        let (p, yaw) = {
            let node = self.base();
            (node.get_global_position(), node.get_global_rotation().y)
        };
        self.spawn = (Vec3::new(p.x, p.y, p.z), yaw);
        self.world = Arc::new(self.building.take().unwrap_or_default());
        spawn_device_reader(&self.hub);
        self.start(None);
        self.sound = self.start_sound();
    }

    fn exit_tree(&mut self) {
        self.runtime = None;
    }

    fn process(&mut self, _delta: f64) {
        let Some(runtime) = &self.runtime else { return };
        // Take the newest state at the last moment before drawing.
        let snapshot = runtime.snapshot();
        let s = snapshot.state_at(Instant::now());
        self.last = Some(snapshot);

        let q = s.rotation;
        let transform = Transform3D::new(
            Basis::from_quaternion(Quaternion::new(q.x, q.y, q.z, q.w)),
            Vector3::new(s.position.x, s.position.y, s.position.z),
        );
        self.base_mut().set_global_transform(transform);

        if let Some(sound) = &mut self.sound {
            // Top up the queue with sound for the rotor speeds of this moment.
            let available = sound.playback.get_frames_available().max(0) as usize;
            let skips = sound.playback.get_skips();
            if skips != sound.skips {
                sound.skips = skips;
                let step = sound.capacity as f32 * SOUND_QUEUE_STEP / SOUND_QUEUE_MAX;
                sound.queue = (sound.queue + step as usize).min(sound.capacity);
            }
            let queued = sound.capacity.saturating_sub(available);
            let frames = sound.queue.saturating_sub(queued).min(available);
            sound.samples.resize(frames, (0.0, 0.0));
            // Paused: the props fall silent.
            let speeds = if snapshot.paused {
                [0.0; 4]
            } else {
                snapshot.state.rotor_speed
            };
            sound.synth.render(speeds, &mut sound.samples);
            let buffer: PackedVector2Array = sound
                .samples
                .iter()
                .map(|&(left, right)| Vector2::new(left, right))
                .collect();
            sound.playback.push_buffer(&buffer);
        }
    }
}

impl Drone {
    /// Add a player for the prop sound. None if Godot gives no audio stream.
    fn start_sound(&mut self) -> Option<Sound> {
        let rate = AudioServer::singleton().get_mix_rate();
        let mut stream = AudioStreamGenerator::new_gd();
        stream.set_mix_rate(rate);
        stream.set_buffer_length(SOUND_QUEUE_MAX);
        let mut player = AudioStreamPlayer::new_alloc();
        player.set_name("PropSound");
        player.set_stream(&stream);
        self.base_mut().add_child(&player);
        player.play();
        let playback = player
            .get_stream_playback()?
            .try_cast::<AudioStreamGeneratorPlayback>()
            .ok()?;
        let params = DroneParams::default();
        let top_speed = params.steady_rotor_speed(1.0, params.open_circuit_voltage(0.0));
        let capacity = playback.get_frames_available().max(0) as usize;
        Some(Sound {
            synth: PropSound::new(rate, top_speed),
            player,
            skips: playback.get_skips(),
            playback,
            samples: Vec::new(),
            capacity,
            queue: (rate * SOUND_QUEUE_STEP) as usize,
        })
    }
}

impl Drone {
    /// (Re)start the sim at the spawn point, flown by `fc` or the built-in controller.
    fn start(&mut self, fc: Option<Box<dyn FlightController>>) {
        // Stop the old loop first: an external controller must release its
        // ports before a new one can claim them.
        self.runtime = None;
        self.hub.request_reset();
        let params = DroneParams::default();
        let mut sim = match fc {
            Some(fc) => Sim::with_fc(params, fc),
            None => Sim::new(params),
        };
        sim.world = self.world.clone();
        let runtime = Runtime::start(sim, self.hub.clone(), self.spawn.0, self.spawn.1);
        runtime.set_paused(self.paused);
        runtime.set_wind(self.wind);
        self.runtime = Some(runtime);
    }
}

impl Drone {
    fn start_or_fall_back<F: FlightController + 'static>(
        &mut self,
        fc: std::io::Result<F>,
    ) -> GString {
        match fc {
            Ok(fc) => {
                self.start(Some(Box::new(fc)));
                GString::new()
            }
            Err(e) => {
                self.start(None);
                GString::from(e.to_string().as_str())
            }
        }
    }
}

#[godot_api]
impl Drone {
    /// Collision geometry. The sim runs on its own thread and cannot use
    /// Godot's physics, so everything the quad can hit has to be registered
    /// here, in world coordinates, before the node enters the scene tree.
    /// Each call returns false (and does nothing) if made too late.
    ///
    /// Infinite level ground at the given height.
    #[func]
    fn add_ground_collider(&mut self, height: f32) -> bool {
        self.building
            .as_mut()
            .map(|w| w.add_ground(height))
            .is_some()
    }

    /// A solid box of the given full size. The transform's scale is ignored.
    #[func]
    fn add_box_collider(&mut self, transform: Transform3D, size: Vector3) -> bool {
        let q = transform.basis.get_quaternion();
        let o = transform.origin;
        self.building
            .as_mut()
            .map(|w| {
                w.add_box(
                    Vec3::new(o.x, o.y, o.z),
                    Quat::from_xyzw(q.x, q.y, q.z, q.w),
                    Vec3::new(size.x, size.y, size.z),
                )
            })
            .is_some()
    }

    /// A triangle mesh: `faces` holds three vertices per triangle in the
    /// mesh's local space (what `Mesh.get_faces()` returns), placed in the
    /// world by `transform`.
    #[func]
    fn add_mesh_collider(&mut self, faces: PackedVector3Array, transform: Transform3D) -> bool {
        let vertices = faces
            .as_slice()
            .iter()
            .map(|&v| {
                let v = transform * v;
                Vec3::new(v.x, v.y, v.z)
            })
            .collect();
        self.building
            .as_mut()
            .is_some_and(|w| w.add_triangles(vertices))
    }

    /// Fly with the simple built-in rate controller (the default).
    #[func]
    fn use_builtin_fc(&mut self) {
        self.start(None);
    }

    /// Fly with real Betaflight firmware loaded into this process and
    /// stepped in lockstep with the physics: the lowest-latency option.
    /// `library` is `libbetaflight_inprocess.so`, `sitl_binary` the stock SITL
    /// executable (used once, to create the initial settings) and `workdir`
    /// where the firmware keeps its saved configuration.
    /// Returns an empty string on success, otherwise why it could not start
    /// (the built-in controller then takes over).
    #[func]
    fn use_betaflight(
        &mut self,
        library: GString,
        sitl_binary: GString,
        workdir: GString,
    ) -> GString {
        self.runtime = None;
        let fc = BetaflightInProcess::launch(BetaflightInProcessConfig {
            library: library.to_string().into(),
            sitl_binary: sitl_binary.to_string().into(),
            workdir: workdir.to_string().into(),
        });
        self.start_or_fall_back(fc)
    }

    /// Fly with real Betaflight firmware running as a separate, unmodified
    /// SITL process. One sim step (1 ms) slower to react than `use_betaflight`.
    /// Arguments and return value as there.
    #[func]
    fn use_betaflight_sitl(&mut self, sitl_binary: GString, workdir: GString) -> GString {
        self.runtime = None;
        let fc = BetaflightSitl::launch(&BetaflightConfig {
            binary: sitl_binary.to_string().into(),
            workdir: workdir.to_string().into(),
        });
        self.start_or_fall_back(fc)
    }

    /// Script-side input, for keyboards. Throttle is 0..1; roll, pitch and
    /// yaw are -1..1 (right / nose-down / right positive). Ignored by nothing:
    /// don't call it while `has_stick_device()` is true or the two will fight.
    #[func]
    fn set_sticks(&self, throttle: f32, roll: f32, pitch: f32, yaw: f32) {
        self.hub.set_sticks(throttle, roll, pitch, yaw);
    }

    /// Flip the arm switch. The quad arms once throttle is below 10 %.
    #[func]
    fn toggle_arm(&self) {
        self.hub.toggle_arm_switch();
    }

    /// Disarm and return to where the node was when the scene started.
    #[func]
    fn reset(&self) {
        self.hub.request_reset();
    }

    /// Disarm and respawn at `position` facing `yaw` (radians about +Y),
    /// which also becomes where `reset` returns to.
    #[func]
    fn respawn_at(&mut self, position: Vector3, yaw: f32) {
        self.spawn = (Vec3::new(position.x, position.y, position.z), yaw);
        self.hub.request_reset_at(self.spawn.0, yaw);
    }

    /// Freeze the flight where it is, or let it carry on. A reset or a
    /// change of flight controller while paused still happens.
    #[func]
    fn set_paused(&mut self, paused: bool) {
        self.paused = paused;
        if let Some(runtime) = &self.runtime {
            runtime.set_paused(paused);
        }
    }

    /// Steady wind: the velocity of the air in world coordinates, m/s.
    #[func]
    fn set_wind(&mut self, wind: Vector3) {
        self.wind = Vec3::new(wind.x, wind.y, wind.z);
        if let Some(runtime) = &self.runtime {
            runtime.set_wind(self.wind);
        }
    }

    #[func]
    fn get_wind(&self) -> Vector3 {
        Vector3::new(self.wind.x, self.wind.y, self.wind.z)
    }

    #[func]
    fn is_paused(&self) -> bool {
        self.paused
    }

    /// Speed of each rotor, rad/s, in Betaflight order: RR, FR, RL, FL.
    #[func]
    fn get_rotor_speeds(&self) -> PackedFloat32Array {
        let w = self.last.map_or([0.0; 4], |s| s.state.rotor_speed);
        PackedFloat32Array::from(&w[..])
    }

    /// Where the rotors are, for drawing the quad: per rotor (same order)
    /// the hub position relative to the node in x, y, z and, in w, which
    /// way the prop turns: +1 clockwise seen from above, -1 the other way.
    #[func]
    fn get_rotor_layout(&self) -> PackedVector4Array {
        DroneParams::default()
            .motors
            .iter()
            .map(|m| Vector4::new(m.position.x, m.position.y, m.position.z, m.reaction))
            .collect()
    }

    /// Prop radius, m.
    #[func]
    fn get_prop_radius(&self) -> f32 {
        DroneParams::default().prop_radius
    }

    /// Loudness of the prop sound: 1 is the default, 0 is silent.
    #[func]
    fn set_sound_volume(&mut self, volume: f32) {
        if let Some(sound) = &mut self.sound {
            sound.player.set_volume_linear(volume.max(0.0));
        }
    }

    /// How much prop sound is kept queued ahead of the speakers, in
    /// milliseconds: the delay between a rotor changing speed and hearing it.
    #[func]
    fn get_sound_delay_ms(&self) -> f32 {
        self.sound.as_ref().map_or(0.0, |s| {
            1000.0 * s.queue as f32 / AudioServer::singleton().get_mix_rate()
        })
    }

    /// True while a gamepad or radio is being read directly.
    #[func]
    fn has_stick_device(&self) -> bool {
        self.hub.device().is_some()
    }

    #[func]
    fn get_stick_device(&self) -> GString {
        GString::from(self.hub.device().unwrap_or_default().as_str())
    }

    #[func]
    fn get_flight_controller(&self) -> GString {
        GString::from(self.runtime.as_ref().map_or("", |r| r.fc_name()))
    }

    #[func]
    fn is_armed(&self) -> bool {
        self.last.is_some_and(|s| s.armed)
    }

    /// Arm switch is on but the quad is waiting for low throttle.
    #[func]
    fn is_arm_pending(&self) -> bool {
        self.last.is_some_and(|s| s.input.arm_switch && !s.armed)
    }

    #[func]
    fn is_on_ground(&self) -> bool {
        self.last.is_some_and(|s| s.on_ground)
    }

    /// Sticks as the sim last saw them: (throttle, roll, pitch, yaw).
    #[func]
    fn get_sticks(&self) -> Vector4 {
        self.last.map_or(Vector4::ZERO, |s| {
            Vector4::new(s.input.throttle, s.input.roll, s.input.pitch, s.input.yaw)
        })
    }

    /// Height above whatever is straight below, m (at most 400).
    #[func]
    fn get_height(&self) -> f32 {
        self.last.map_or(400.0, |s| s.height)
    }

    /// World velocity, m/s.
    #[func]
    fn get_velocity(&self) -> Vector3 {
        self.last.map_or(Vector3::ZERO, |s| {
            Vector3::new(s.state.velocity.x, s.state.velocity.y, s.state.velocity.z)
        })
    }

    /// Battery: (volts under load, amps being drawn, milliamp-hours used).
    #[func]
    fn get_battery(&self) -> Vector3 {
        self.last.map_or(Vector3::ZERO, |s| {
            let b = s.state;
            Vector3::new(
                b.battery_voltage,
                b.battery_current,
                b.battery_used_ah * 1000.0,
            )
        })
    }

    /// Current ESC signals (0..1) in Betaflight order: RR, FR, RL, FL.
    #[func]
    fn get_motor_commands(&self) -> PackedFloat32Array {
        let m = self.last.map_or([0.0; 4], |s| s.motor_commands);
        PackedFloat32Array::from(&m[..])
    }

    /// For an external flight controller: fraction of sim steps in the last
    /// second that got no fresh motor outputs from it. Zero otherwise.
    #[func]
    fn get_fc_missed_fraction(&self) -> f32 {
        self.last
            .and_then(|s| s.stats.fc_link)
            .map_or(0.0, |l| l.missed as f32 / l.steps.max(1) as f32)
    }

    /// Fraction of sim steps in the last second that started more than
    /// 250 µs late, because the OS did not wake the loop in time.
    #[func]
    fn get_late_step_fraction(&self) -> f32 {
        self.last.map_or(0.0, |s| {
            s.stats.late_steps as f32 / s.stats.rate_hz.max(1.0)
        })
    }

    /// How the OS schedules the sim loop: "real-time" (never kept waiting by
    /// ordinary programs), "short-slice" (best effort without privileges) or
    /// "default".
    #[func]
    fn get_loop_scheduling(&self) -> GString {
        let label = self
            .last
            .and_then(|s| s.stats.scheduling)
            .map_or("", |s| s.label());
        GString::from(label)
    }

    /// Sim loop health over the last second:
    /// (rate in Hz, worst wake-up lateness in µs, worst step time in µs, overruns).
    #[func]
    fn get_loop_stats(&self) -> Vector4 {
        self.last.map_or(Vector4::ZERO, |s| {
            let t = s.stats;
            Vector4::new(t.rate_hz, t.max_late_us, t.max_step_us, t.overruns as f32)
        })
    }
}
