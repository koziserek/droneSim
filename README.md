# droneSim

FPV drone simulator with a Rust core and a Godot 4 front end, built around a
low-latency control loop and real Betaflight firmware.

## How the loop works

```text
radio / gamepad ──evdev thread──▶ InputHub ──▶ sim thread, 1 kHz ──▶ Snapshot ──▶ Godot frame
                                               (flight controller + physics)
```

- **Sticks** are read straight from the kernel (Linux evdev) on their own
  thread, woken by each USB report. They never wait for a rendered frame.
- **The sim** runs at a fixed 1 kHz on a dedicated thread against the wall
  clock, sampling the newest stick values right before each step.
- **Rendering** only draws: each frame takes the newest state and coasts it
  forward over the fraction of a millisecond since it was computed. V-sync is
  off and the swapchain is kept short.

## Flight model

All in `crates/core/src/dynamics.rs`, with parameters in `params.rs`.

- **Battery:** open-circuit voltage falls as charge is used, and terminal
  voltage sags with current through the pack's internal resistance.
- **Motors and ESCs:** an ESC signal is a fraction of battery voltage. Current
  follows from back-EMF and winding resistance, within drive and braking
  limits; rotor speed follows from motor torque against prop load.
- **Rotors:** thrust fades with airflow down through the disc and rises a
  little with airflow across it; a spinning rotor moving edge-on drags;
  reaction, spin-up and gyroscopic torques act on the frame.
- **Own wake:** sinking at about the speed of the downwash costs thrust and
  makes it fluctuate independently per rotor (propwash wobble). This part is
  an empirical approximation, not derived from fluid dynamics.
- **Ground effect:** thrust rises within about two prop diameters of a surface.
- **Sensors:** the gyro and accelerometer the flight controller sees carry
  broadband noise and vibration at each rotor's turning frequency.
- **Wind:** a steady wind, chosen on the start screen.

The prop sound is synthesised from the same rotor speeds
(`crates/runtime/src/sound.rs`): each rotor hums at its own blade-pass
frequency, so you hear the motors work. It is a plausible sound, not an
acoustic model.

Random effects use a fixed seed, so flights are repeatable.

The default parameters describe a generic 5" quad on 6S and are estimates, not
fitted to a real aircraft. To see what they add up to:

```sh
cargo run --release -p dronesim-core --example characterize
```

## Loop timing and real-time priority

The sim loop sleeps most of each millisecond and has to wake on time. The HUD
shows how it is scheduled and how many steps started late.

- **real-time**: the loop preempts ordinary programs and stays on time even
  with every core busy. Used automatically when your user is allowed
  real-time priority, which most desktops do not allow by default.
- **short-slice**: the fallback without privileges (Linux 6.12+). On an idle or
  moderately busy machine the loop is on time; with every core busy a few
  percent of steps start 1-4 ms late.

A late step only delays that step: the sim catches up to the wall clock, and
drawing coasts across the gap. To get real-time priority, raise your `rtprio`
limit and log in again. On NixOS:

```nix
security.pam.loginLimits = [
  { domain = "yourname"; type = "-"; item = "rtprio"; value = "20"; }
];
```

Elsewhere add `yourname - rtprio 20` to `/etc/security/limits.conf`.

## Collisions

Because the sim runs off Godot's thread it cannot use Godot's physics, so the
core does its own with [Parry](https://parry.rs). The airframe is five spheres
(one per motor, one in the middle) and every touching sphere gets an impulse at
its contact point, so the quad rests on the ground on its own, bounces off hard
hits and spins when it clips something off-centre.

Whatever should be solid must be registered with the `Drone` node before it
enters the scene tree: `add_ground_collider(height)`,
`add_box_collider(transform, size)` or, for arbitrary geometry,
`add_mesh_collider(mesh.get_faces(), transform)`. `godot/main.gd` does this for
every mesh in the map, see below. Geometry is static: it cannot be changed once
the sim is running. Water is not solid; a quad that goes in sinks to the bottom.

## Maps

A map is an ordinary Godot scene, made in the editor or by a script.
`main.gd` loads one, walks its nodes and starts the drone at the node named
`Spawn` (position and heading). Nodes named `Spawn_...` are further places to
start from, on the number keys.

- every `MeshInstance3D` becomes a collider: a box for a `BoxMesh`, otherwise
  the mesh's triangles;
- a node with the metadata `collision_faces` (a `PackedVector3Array` of
  triangles) uses those instead, for simplified shapes or for things drawn
  with a `MultiMesh`;
- the metadata `ground_plane` adds endless level ground at that height;
- nodes in the group `no_collision` are skipped, with their children.

| Map | |
| --- | --- |
| `maps/valley.tscn` (default) | A lake valley late in the afternoon with a 14-gate course: forest edge, gates floating on the lake, a dive tower. Generated by `maps/valley.gd`, no asset files. |
| `maps/citadel.tscn` | A seven-tier white city on a mountain spur, a kilometre across and 300 m tall, with farmland out to a river. Eight spawn points. See below. |
| `maps/citadel_race.tscn` | The same city with a 12-gate race lap through it. |
| `maps/citadel_fancy.tscn` | The same city under a photographed sky, with photographed stone, plaster, roof tiles, rock and grass laid over it. |
| `maps/flat.tscn` | Level checkered ground, a slalom and a few towers. For tuning. |

The sim opens on a start screen (`godot/menu.gd`) to pick the map, the time
of day, the wind, the drone and the flight controller; the choices are
remembered. Any scene put in `godot/maps/` shows up in the list, with the
picture `maps/thumbs/<name>.jpg` if there is one. Esc in flight comes back to
the start screen.

To skip it, name the map on the command line:
`godot --path godot -- --map=res://maps/citadel.tscn`, with `--time=morning`
(or `noon`, `golden`, `dusk`), `--wind=20,270` (km/h, and the compass bearing
it blows from) and `--fc=betaflight` as wanted.

Times of day are in `maps/daylight.gd`: it moves the map's sun and recolours
its light, sky and haze, so a new map gets them without doing anything. A map
with a photographed sky lists a photograph per time instead (the fancy
citadel has four). The wind is steady, with no gusts yet.

### The citadel

`maps/citadel/citadel_greybox.glb` is a blockout: every house, wall and tower
is a plain block at its real size and place. It is written by
`maps/citadel/tools/build_citadel.py`, and `maps/citadel/design/` holds the
plan of the city that comes with it (start with `DESIGN_BRIEF.md`).

`maps/citadel.gd` dresses that model when the map loads and does not change
it: blocks become houses with stone walls, windows, doors and tiled roofs,
finished by what kind of building they are; walls, cliffs and streets get
masonry and paving; the ring walls get battlements; the mountain, fields,
streams and trees are filled in. To change the layout, edit and rerun the
generator; the dressing follows whatever the model contains. To replace a
block with a real building, see "How to find and replace things" in the brief.

Two things are not in the model at all. The plain is flat there; the map lays
shaped land under it (`maps/citadel_land.gd`, from the height map
`maps/citadel/land/land.bin` written by `maps/citadel/tools/build_land.py`)
and moves the roads, streams, villages and out-wall onto it. Within 680 m of
the city nothing moves. `land_height(x, z)` in `citadel.gd` is that ground.
And the city's water works are built at load by `maps/citadel_water.gd`: a
waterfall on the mountain, a canal along the saddle, aqueducts on the walls
of tiers 3 and 5, and inside the walls only, planted ledges on the saddle's
south face and glasshouses on ledges of its north face. The hill's cliffs are
natural rock, with masonry only in patches and in the last few metres under
each tier's wall.
The brief's "Water and the saddle" says how it is meant to work.

The dressing is split by subject: `maps/citadel_houses.gd` builds the houses
(windows, doors and shop fronts are set back into the walls by the wall
shader, with sills, shutters, awnings and roof overhangs as real shapes near
by), `maps/citadel_clutter.gd` puts stalls, barrels, carts, lamps and washing
lines in the streets, and `maps/citadel_plants.gd` with `maps/vegetation.gd`
grows the trees, hedges and ground cover: four levels of detail per tree,
chosen tree by tree in the shaders, and grass and flowers only near the
camera. Tree trunks are solid; leaves, hedges and street clutter mostly are
not.

Shadows of clouds drift over the land of every map, with the wind: darker
patches drawn by the ground, stone, roof and plant shaders
(`maps/shaders/clouds.gdshaderinc`), not cast by anything. How dark they are
goes with the time of day (`maps/daylight.gd`); a map with a clear sky turns
them off in its metadata `cloud_shadows`.

`maps/citadel_race.tscn` is the same map with `race_course` switched on: one
lap of about 2.5 km, a start arch and 12 numbered gates, laid out in
`_build_course()`: along the keel and off its tip, down to the
road and in at the main gate, round tier 1, up a tier at a time to tier 6,
through the keel tunnel, up the sloping tunnel into the citadel court, round
the white tower and back onto the keel. Spawn point 2 is just before the
start arch.

`maps/citadel_fancy.tscn` is the same map with `fancy` switched on. The sky
is a panorama photograph, which also lights the scene, and each drawn surface
keeps its colour and layout but takes its stones, stains, bumps and roughness
from a photographed one (`maps/shaders/surface.gdshaderinc`). The pictures
are in `maps/citadel/fancy/`, about 100 MB, all from
[Poly Haven](https://polyhaven.com) under CC0. Their `.import` files are kept
in the repository because the compression and mipmap settings in them matter.

Gates, arches and flags for any map are in `maps/course_kit.gd`.

### Racing

On a map with a course (the valley, `citadel_race`) laps are timed by
`godot/race.gd`. The clock starts when you first fly through the start arch;
a lap is the arch, every gate in order, and the arch again, and each lap runs
straight into the next. A gate counts only in its turn (either direction), so
a missed one has to be gone back for; a pointer shows the next gate and how
far it is, through walls. The readout shows the lap time, gates done, the
last and best lap, and the best lap ever flown on that map, which is kept in
`best_laps.cfg` in Godot's user data folder. Enter restarts the race from the
spawn point nearest the start. The clock stops while the sim is paused.

A course piece of your own joins in by calling `Kit.mark()` with the place
and size of its opening.

### Scenery packs

Every scenery pack converted from Fab with the GodotFab addon (its demo level,
`godot/fab_assets/<pack>/L_*.tscn`) shows on the start screen as a map,
"Pack: ...". The packs are licensed assets and are not in this repository.
`maps/fab_map.gd` wraps a level: it replaces the level's own sky and
environment (tuned for another renderer) with this sim's, keeps its sun and
lamps, and gives the drone something to hit. The packs collide with their
full meshes, millions of triangles; each collision shape is coarsened to
suit its size (`Drone.simplify_faces`), grass and flowers are left out,
trees keep a post for a trunk, and small things become boxes. The result is
saved beside the level as `dronesim_colliders.bin`. Spawn points are found
on open, level ground near the middle of the scenery. Start one directly
with `--map=res://fab_assets/<pack>/L_<level>.tscn`.

### Tracks

The start screen asks for a map, then a track, then the gates. A track is
"No track", the map's own course where it has one ("Classic course": the
valley, the citadel, the flat field), or one of ten laid out by rule over
whatever the map is made of (`maps/tracks.gd`):

| Track | Level | Gates | What it is |
|---|---|---|---|
| First laps | Beginner | 6 | A wide, level oval with long gaps |
| Sprint | Easy | 7 | Two long legs and two sweeping ends |
| Flow | Easy | 9 | Linked curves, left and right, gently rising and falling |
| Figure eight | Medium | 10 | Two loops crossing at different heights |
| Slalom | Medium | 12 | An oval whose long sides are slaloms |
| Rollercoaster | Medium | 10 | Big climbs and drops, and a gate to dive through |
| Low level | Hard | 12 | At ground height, close to the scenery |
| Technical | Hard | 14 | Tight turns and short gaps in a small space |
| Grand tour | Hard | 18 | The long one, with every kind of leg |
| Gauntlet | Expert | 16 | Crossing lap, slaloms, steep height changes, a dive |

The rules follow what track builders say makes a lap good to fly: one line
that flows, gaps that vary (a fast leg, then gates close together), turns
both ways, height as part of the line, and each gate in sight of the one
before. A lap starts at an arch in front of a spawn point. The outline is
tried there in several directions and sizes, and at other spawn points if
need be; every gate must stand in free space with the straight line from the
gate before clear of the scenery, and is lifted over or moved round what is
in the way. The same map and track always give the same lap. Where the
scenery leaves no room a lap can come out a gate or two short.

Gates come in three sizes (4.0 x 3.2 m for training, 2.1 x 1.8 m, the
7 x 6 ft championship gate, and 1.5 x 1.5 m, the standard 5 x 5 ft gate) and
two styles: realistic (solid frames on legs) and virtual (outlines of light
with nothing to hit). Records are kept per map, track and gate choice.
Directly: `--track=<id>` (`first_laps`, `sprint`, `flow`, `figure_eight`,
`slalom`, `rollercoaster`, `low_level`, `technical`, `grand_tour`,
`gauntlet`, `classic`, or empty for none) and `--gates=<size>,<style>`
(`training`, `championship` or `standard`; `realistic` or `virtual`).

## Flight controllers

Choose one on the start screen, press F2 in flight to cycle, or start with
`-- --map=... --fc=betaflight` / `--fc=betaflight-sitl`.

| | What it is | Sensor → motor delay |
| --- | --- | --- |
| Built-in | Simple acro rate PID in `crates/core`. No setup. | none |
| Betaflight (in-process) | Real Betaflight, built as a library and stepped in lockstep with the physics. Deterministic. | none |
| Betaflight SITL | Real, unmodified Betaflight as a separate process over UDP. | 1 ms |

Both Betaflight options need a one-off build (git, make, gcc, python3, openssl;
on NixOS the script fetches them itself):

```sh
scripts/build-betaflight.sh
```

It checks out a pinned Betaflight revision into `third_party/`, applies
`patches/betaflight-inprocess.patch` and builds both variants. The patch only
takes effect in the in-process build.

Betaflight keeps its settings in `eeprom.bin` under Godot's user data folder
(`betaflight/`). While either Betaflight option is running, Betaflight
Configurator can connect to `tcp://127.0.0.1:5761` to change rates, PIDs and
modes. On first run dronesim sets up arming on AUX1 and nothing else, so you
fly Betaflight's defaults.

Betaflight needs about six seconds after starting before it will arm.

## Layout

| Path | What |
| --- | --- |
| `crates/core` | Flight model (rigid body, motors, drag), collision world and contact response, the `FlightController` trait and the built-in controller. Depends only on `glam` and `parry3d`. |
| `crates/runtime` | Real-time loop, direct stick input, and the two Betaflight bridges. |
| `crates/godot` | GDExtension exposing a `Drone` node. |
| `godot/` | Godot project: map loading, FPV camera, HUD. Maps are in `godot/maps/`. |
| `patches/`, `scripts/` | Betaflight patch and build script. |

Coordinates follow Godot everywhere: X right, Y up, -Z forward.

## Build and run

You need git, Rust (any recent stable, via [rustup](https://rustup.rs)) and
Godot 4.6 or newer, the standard build (not .NET). Checked with Rust 1.99 and
Godot 4.7.2 on Linux.

```sh
git clone https://github.com/koziserek/droneSim.git
cd droneSim

# Build the flight core and the Godot extension
cargo build

# One-off: let Godot import the citadel model
godot --headless --path godot --import

# Fly
godot --path godot                                        # start screen
godot --path godot -- --map=res://maps/valley.tscn        # valley
godot --path godot -- --map=res://maps/citadel.tscn       # citadel
godot --path godot -- --map=res://maps/citadel_race.tscn  # citadel with its own race lap
godot --path godot -- --map=res://maps/flat.tscn --track=slalom --gates=standard,virtual
godot --path godot -- --map=res://maps/citadel_fancy.tscn # citadel, photographed surfaces
godot --path godot -- --map=res://maps/flat.tscn          # flat test field
```

On NixOS without Godot installed, prefix the `godot` commands with
`nix shell nixpkgs#godot -c`.

### Real Betaflight (optional)

Needs make, gcc, python3 and openssl; on NixOS the script fetches them itself.
The first build takes a few minutes.

```sh
scripts/build-betaflight.sh
godot --path godot -- --map=res://maps/valley.tscn --fc=betaflight
```

Without this the sim flies with the built-in controller. See "Flight
controllers" above.

### Stick input

On Linux the sim reads a gamepad or USB radio directly, which needs read
access to `/dev/input`. If the HUD says "keyboard" with a stick plugged in, add
yourself to the `input` group and log in again:

```sh
sudo usermod -aG input $USER
```

On NixOS, add `"input"` to your user's `extraGroups` instead. On other systems
only the keyboard works for now.

## Controls

| | Gamepad (mode 2) | Radio over USB | Keyboard (no stick device) |
| --- | --- | --- | --- |
| Throttle | left stick Y, bottom = 0 | channel 3 | W / S |
| Yaw | left stick X | channel 4 | A / D |
| Pitch / roll | right stick | channels 2 / 1 | arrow keys |
| Arm | A toggles | channel 5 high, or the radio's first button | Space toggles |
| Reset | B | R key | R |

The quad arms once the arm switch is on and throttle is below 10 %. Space
arms and disarms with a stick device too.
F2 switches flight controller, J and K tilt the camera down and up by 5
degrees (it starts at 25), H and L narrow and widen its field of view by 5
degrees (vertical, starts at 95), F switches a fisheye lens on and off, B the look
of a small camera (blur while turning and while flying fast and low, colour
fringes, dark corners, noise, exposure that follows the scene), G richer light (light bouncing between
surfaces and haze the sun shines through, at a cost in frame rate), V changes
the view (on board, chase, from the ground at the spawn point; in the chase
view drag with the left mouse button to look around the quad and use the
wheel for distance), P pauses, Enter restarts the race, U, I and O show and
hide the flight readout, the race readout and the settings lines, M turns the sound on and off, Esc quits. On maps with several spawn points
(the citadel) the number keys jump between them.

## Test

```sh
cargo test                                            # flight model
cargo test -p dronesim-runtime -- --ignored           # everything below
cargo test -p dronesim-runtime --test virtual_pad -- --ignored   # stick input, needs /dev/uinput
cargo test -p dronesim-runtime --test betaflight -- --ignored    # needs scripts/build-betaflight.sh
cargo run --release -p dronesim-runtime --example monitor        # loop timing and stick readout
```

## Licensing note

Betaflight is GPL-3.0. `patches/betaflight-inprocess.patch` is a modification
of Betaflight and is under the same licence. Loading the in-process library
makes Betaflight part of the running program, so a build of dronesim
distributed together with it has to be GPL-3.0 compatible.
