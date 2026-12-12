extends Node3D
## Loads a map, spawns the drone in it and handles the keyboard.
##
## A map is any scene. The drone gets a collider for each mesh in it and
## starts at the node named "Spawn", see `_add_colliders`. Nodes named
## "Spawn_..." are further places to start from, on the number keys. Pick a
## map with `-- --map=res://maps/citadel.tscn`; the default is the valley.
##
## A gamepad or radio is read directly by the Drone node on its own thread
## (mode 2: left stick = throttle + yaw, right stick = pitch + roll,
## A = arm, B = reset; on a radio, channel 5 arms).
## Keyboard, used when no such device is present: W/S throttle, A/D yaw,
## arrow keys pitch + roll.
## Always: Space = arm / disarm, R = reset, 1-9 = jump to a spawn point, F2 = next flight
## controller, J / K = tilt the camera down / up by 5 degrees, H / L = narrow /
## widen its field of view by 5 degrees, F = fisheye lens on / off, B = the
## look of a small camera on / off (see `camera_look.gdshader`), G = richer
## light on / off (light bouncing between surfaces, and haze that the sun
## shines through; costs frame rate), V = next
## view (on board, chase, from the ground), P = pause, M = sound on / off,
## Esc = quit. On screen: U = flight readout, I = race readout and the pointer
## to the next gate, O = settings and system lines; each key shows or hides.
## On a map with a course, laps are timed (see `race.gd`) and Enter restarts
## the race from the start. In the chase view, drag with the left mouse button to look
## around the quad and use the wheel to move closer or further.
## The field of view is the vertical one of the flat picture, as Godot counts
## it. The fisheye lens keeps what the corners of the screen see and bends
## the rest, see `fisheye.gdshader`.
##
## Flight controllers: the built-in one, real Betaflight in-process, and real
## Betaflight as a separate SITL process. Start with `-- --fc=betaflight` or
## `-- --fc=betaflight-sitl` to pick one from the start. Both need
## scripts/build-betaflight.sh to have been run, see the README.

const Settings := preload("res://settings.gd")
const Daylight := preload("res://maps/daylight.gd")
const FabMap := preload("res://maps/fab_map.gd")
const Tracks := preload("res://maps/tracks.gd")
const DEFAULT_MAP := "res://maps/valley.tscn"
const CAMERA_TILT_DEG := 25.0
const CAMERA_TILT_STEP_DEG := 5.0
const CAMERA_TILT_MAX_DEG := 80.0
const CAMERA_FOV_DEG := 95.0
const CAMERA_FOV_STEP_DEG := 5.0
const CAMERA_FOV_MIN_DEG := 50.0
const CAMERA_FOV_MAX_DEG := 140.0
## With the fisheye lens the picture is rendered this much larger than the
## screen each way, because the lens enlarges its middle (about 1.9x at the
## default field of view). Higher is sharper and costs frame rate.
const FISHEYE_OVERSAMPLE := 1.5
const KEY_THROTTLE_RATE := 0.9
## Keys are all-or-nothing; keep them well inside the rate curve.
const KEY_STICK := 0.5

## Outside views: the lens is an ordinary one.
const OUTSIDE_FOV_DEG := 60.0
const CHASE_DISTANCE := 1.6
const CHASE_DISTANCE_MIN := 0.3
const CHASE_DISTANCE_MAX := 40.0
## How fast the chase camera swings round behind the quad, 1/s.
const CHASE_SWING := 6.0
## Eye height of the pilot standing at the spawn point, m.
const GROUND_EYE_HEIGHT := 1.7

enum { FC_BUILTIN, FC_BETAFLIGHT, FC_BETAFLIGHT_SITL, FC_COUNT }
enum { VIEW_ON_BOARD, VIEW_CHASE, VIEW_GROUND, VIEW_COUNT }
const VIEW_NAMES := ["on board", "chase", "from the ground"]

var drone: Drone
## On-screen readouts: flight (top left), race (top middle), settings and
## system (bottom left). U, I and O show and hide them.
var hud: Label
var hud_race: Label
var hud_info: Label
## Lap timing, or null on a map without a course.
var race: Node
var key_throttle := 0.0
var fc_error := ""
var current_fc := FC_BUILTIN
## Places to start from: the map's "Spawn" first, then its "Spawn_..." nodes by name.
var spawns: Array[Node3D] = []
var current_spawn := 0
## What to call the track laid over the map, if one was.
var track_name := ""
var muted := false
var camera: Camera3D
var model: Node3D
var view := VIEW_ON_BOARD
## Camera for the outside views.
var outside: Camera3D
## Where the chase camera sits relative to the quad's heading (radians), and how far.
var chase_yaw := 0.0
var chase_pitch := 0.3
var chase_distance := CHASE_DISTANCE
## Heading the chase camera has swung to so far.
var chase_heading := 0.0
var fisheye := false
## Where the world is drawn while the fisheye lens is on, and its camera.
var fisheye_view: SubViewport
var fisheye_camera: Camera3D
var fisheye_layer: CanvasLayer
var fisheye_lens: ShaderMaterial
## The small-camera look: blur from turning, fringes, dark corners, noise,
## and exposure that follows the scene. On the on-board view only.
var camera_look := false
## How dark cloud shadows are here and now, and how far they have drifted.
var cloud_shade := 0.0
var cloud_drift := Vector2.ZERO
## Bounced light and sunlit haze, see `_set_rich_light`.
var rich_light := false
var look_layer: CanvasLayer
var look_material: ShaderMaterial
var look_exposure := CameraAttributesPractical.new()
var _camera_was := Basis.IDENTITY


func _ready() -> void:
	# The sim never waits on a frame, so frames should never wait on anything
	# either: don't batch input events up to once per frame.
	Input.use_accumulated_input = false
	# From the start screen: what was chosen there. Started directly: the
	# map's own defaults, and the command line (`--map=`, `--time=`,
	# `--wind=<km/h>,<from, degrees>`, `--fc=`).
	var args := OS.get_cmdline_user_args()
	var map_path := DEFAULT_MAP
	var time := "default"
	var wind := Vector3.ZERO
	var controller := "builtin"
	# The race track: null leaves the map as it is built, "" is none,
	# "classic" the map's own course, else a variant of maps/tracks.gd.
	var track: Variant = null
	var gate_size := "training"
	var gate_style := "realistic"
	if Settings.from_menu:
		track = Settings.track
		gate_size = Settings.gate_size
		gate_style = Settings.gate_style
		map_path = Settings.map
		time = Settings.time
		wind = Settings.wind_velocity()
		controller = Settings.controller
	else:
		for arg in args:
			if arg.begins_with("--map="):
				map_path = arg.trim_prefix("--map=")
			elif arg.begins_with("--time="):
				time = arg.trim_prefix("--time=")
			elif arg.begins_with("--wind="):
				var parts := arg.trim_prefix("--wind=").split(",")
				Settings.wind_kmh = float(parts[0])
				Settings.wind_from = float(parts[1]) if parts.size() > 1 else 270.0
				wind = Settings.wind_velocity()
			elif arg.begins_with("--fc="):
				controller = arg.trim_prefix("--fc=")
			elif arg.begins_with("--track="):
				track = arg.trim_prefix("--track=")
			elif arg.begins_with("--gates="):
				var parts := arg.trim_prefix("--gates=").split(",")
				gate_size = parts[0]
				gate_style = parts[1] if parts.size() > 1 else gate_style
	var map: Node
	if map_path.begins_with(FabMap.PACKS_DIR):
		# The demo level of a converted scenery pack, see maps/fab_map.gd.
		map = FabMap.new()
		map.name = "FabMap"
		map.level = map_path
	else:
		map = load(map_path).instantiate()
	if track != null and "race_course" in map:
		map.set("race_course", track == "classic")
	add_child(map)
	Daylight.apply(map, time)
	cloud_shade = Daylight.cloud_shadows(map, time)
	RenderingServer.global_shader_parameter_set("cloud_shade", cloud_shade)

	# The drone simulates on its own thread, so it needs its own copy of
	# everything solid, handed over before it enters the tree.
	drone = Drone.new()
	_add_colliders(map)
	var extra := map.find_children("Spawn_*", "Node3D", true, false)
	extra.sort_custom(func(a: Node, b: Node) -> bool: return String(a.name) < String(b.name))
	var spawn := map.find_child("Spawn", true, false) as Node3D
	if spawn:
		spawns.append(spawn)
	for node in extra:
		spawns.append(node as Node3D)
	# A track laid out by rule, while the drone can still say where there
	# is free space; its gates are then solid too.
	var record_key := map_path
	var variant := Tracks.find(track) if track is String else -1
	if variant >= 0 and not spawns.is_empty():
		var course := Tracks.build(map, drone, variant, gate_size, gate_style, spawns)
		if course:
			_add_colliders(course)
			track_name = "%s (%s): %d gates, %d m" % [Tracks.VARIANTS[variant]["name"], Tracks.VARIANTS[variant]["level"],
					course.get_meta("track_gates"), roundi(course.get_meta("track_length"))]
			record_key = "%s#%s/%s/%s" % [map_path, track, gate_size, gate_style]
			current_spawn = course.get_meta("track_spawn")
		else:
			track_name = "no room here for the track '%s'" % Tracks.VARIANTS[variant]["name"]
	if not spawns.is_empty():
		drone.transform = spawns[current_spawn].global_transform.orthonormalized()
	drone.set_wind(wind)
	add_child(drone)
	# Run after the drone each frame, so cameras here see where it is now.
	process_priority = 1

	model = preload("res://drone_model.gd").new()
	drone.add_child(model)
	model.setup(drone.get_rotor_layout(), drone.get_prop_radius())
	outside = Camera3D.new()
	outside.fov = OUTSIDE_FOV_DEG
	outside.near = 0.05
	outside.far = map.get_meta("view_distance", 8000.0)
	add_child(outside)

	camera = Camera3D.new()
	camera.position = Vector3(0.0, 0.03, -0.04)
	camera.rotation_degrees.x = CAMERA_TILT_DEG
	camera.fov = CAMERA_FOV_DEG
	camera.near = 0.02
	camera.far = map.get_meta("view_distance", 8000.0)
	drone.add_child(camera)
	_set_view(VIEW_ON_BOARD)

	var layer := CanvasLayer.new()
	add_child(layer)
	hud = _readout(layer, Control.PRESET_TOP_LEFT, HORIZONTAL_ALIGNMENT_LEFT)
	hud_race = _readout(layer, Control.PRESET_CENTER_TOP, HORIZONTAL_ALIGNMENT_CENTER)
	hud_race.add_theme_font_size_override("font_size", 22)
	hud_info = _readout(layer, Control.PRESET_BOTTOM_LEFT, HORIZONTAL_ALIGNMENT_LEFT)

	race = preload("res://race.gd").new()
	add_child(race)
	if not race.setup(map, record_key):
		race.queue_free()
		race = null

	if controller == "betaflight":
		_use_fc(FC_BETAFLIGHT)
	elif controller == "betaflight-sitl":
		_use_fc(FC_BETAFLIGHT_SITL)


func _use_fc(which: int) -> void:
	var build := OS.get_environment("DRONESIM_BETAFLIGHT_DIR")
	if build.is_empty():
		build = ProjectSettings.globalize_path("res://").path_join("../third_party/build").simplify_path()
	var sitl := build.path_join("betaflight_SITL.elf")
	var workdir := ProjectSettings.globalize_path("user://betaflight")
	key_throttle = 0.0
	fc_error = ""
	match which:
		FC_BETAFLIGHT:
			fc_error = drone.use_betaflight(build.path_join("libbetaflight_inprocess.so"), sitl, workdir)
		FC_BETAFLIGHT_SITL:
			fc_error = drone.use_betaflight_sitl(sitl, workdir)
		_:
			drone.use_builtin_fc()
	current_fc = which if fc_error.is_empty() else FC_BUILTIN
	if not fc_error.is_empty():
		push_warning(fc_error)


func _process(delta: float) -> void:
	if not drone.has_stick_device():
		var climb := float(Input.is_key_pressed(KEY_W)) - float(Input.is_key_pressed(KEY_S))
		key_throttle = clampf(key_throttle + climb * KEY_THROTTLE_RATE * delta, 0.0, 1.0)
		drone.set_sticks(
			key_throttle,
			KEY_STICK * (float(Input.is_key_pressed(KEY_RIGHT)) - float(Input.is_key_pressed(KEY_LEFT))),
			KEY_STICK * (float(Input.is_key_pressed(KEY_UP)) - float(Input.is_key_pressed(KEY_DOWN))),
			KEY_STICK * (float(Input.is_key_pressed(KEY_D)) - float(Input.is_key_pressed(KEY_A))),
		)
	model.update(drone.get_rotor_speeds(), 0.0 if drone.is_paused() else delta)
	if race:
		race.advance(drone.global_position, 0.0 if drone.is_paused() else delta, get_viewport().get_camera_3d().global_position if get_viewport().get_camera_3d() else drone.global_position)
	_update_outside(delta)
	_update_fisheye()
	_update_camera_look(delta)
	_update_clouds(delta)
	_update_hud()


func _readout(layer: CanvasLayer, corner: Control.LayoutPreset, align: HorizontalAlignment) -> Label:
	var label := Label.new()
	label.horizontal_alignment = align
	label.add_theme_color_override("font_outline_color", Color.BLACK)
	label.add_theme_constant_override("outline_size", 6)
	layer.add_child(label)
	label.set_anchors_and_offsets_preset(corner, Control.PRESET_MODE_MINSIZE, 14)
	label.grow_horizontal = Control.GROW_DIRECTION_BOTH if align == HORIZONTAL_ALIGNMENT_CENTER else Control.GROW_DIRECTION_END
	label.grow_vertical = Control.GROW_DIRECTION_BEGIN if corner == Control.PRESET_BOTTOM_LEFT else Control.GROW_DIRECTION_END
	return label


## Put the quad at spawn point `which` and forget the lap in progress.
func _go_to_spawn(which: int) -> void:
	current_spawn = which
	key_throttle = 0.0
	if not spawns.is_empty():
		var at := spawns[which].global_transform.orthonormalized()
		drone.respawn_at(at.origin, at.basis.get_euler().y)
	else:
		drone.reset()
	if race:
		race.restart()


func _set_view(which: int) -> void:
	view = which
	if view == VIEW_ON_BOARD:
		camera.make_current()
	else:
		chase_heading = _heading()
		outside.make_current()
	model.set_shadow_only(view == VIEW_ON_BOARD)
	_apply_lens()


## Which way the quad points over the ground (radians about +Y), or the
## last answer while it points straight up or down.
func _heading() -> float:
	var forward := -drone.global_basis.z
	if Vector2(forward.x, forward.z).length() < 0.2:
		return chase_heading
	return atan2(-forward.x, -forward.z)


func _update_outside(delta: float) -> void:
	if view == VIEW_ON_BOARD:
		return
	var target := drone.global_position
	if view == VIEW_CHASE:
		# Swing round behind the quad without copying its every twitch.
		chase_heading = lerp_angle(chase_heading, _heading(), 1.0 - exp(-CHASE_SWING * delta))
		var offset := Basis(Vector3.UP, chase_heading + chase_yaw) * Basis(Vector3.RIGHT, -chase_pitch) * Vector3(0.0, 0.0, chase_distance)
		outside.fov = OUTSIDE_FOV_DEG
		outside.global_position = target + offset
	else:
		# The pilot's eyes at the spawn point, zooming in to keep the quad in sight.
		var stand := Vector3.ZERO if spawns.is_empty() else spawns[current_spawn].global_position
		outside.global_position = stand + Vector3(0.0, GROUND_EYE_HEIGHT, 0.0)
		var distance := outside.global_position.distance_to(target)
		outside.fov = clampf(rad_to_deg(2.0 * atan(1.2 / maxf(distance, 0.1))), 6.0, OUTSIDE_FOV_DEG)
	if not outside.global_position.is_equal_approx(target):
		var up := Vector3.UP if absf((target - outside.global_position).normalized().y) < 0.999 else Vector3.FORWARD
		outside.look_at(target, up)


func _unhandled_input(event: InputEvent) -> void:
	if view == VIEW_CHASE:
		if event is InputEventMouseMotion and event.button_mask & MOUSE_BUTTON_MASK_LEFT:
			chase_yaw -= event.relative.x * 0.008
			chase_pitch = clampf(chase_pitch + event.relative.y * 0.008, -1.4, 1.4)
		elif event is InputEventMouseButton and event.pressed:
			if event.button_index == MOUSE_BUTTON_WHEEL_UP:
				chase_distance = maxf(chase_distance / 1.15, CHASE_DISTANCE_MIN)
			elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
				chase_distance = minf(chase_distance * 1.15, CHASE_DISTANCE_MAX)
	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_SPACE:
				drone.toggle_arm()
			KEY_R:
				key_throttle = 0.0
				drone.reset()
				if race:
					race.restart()
			KEY_ENTER, KEY_KP_ENTER:
				if race:
					_go_to_spawn(race.start_spawn(spawns))
			KEY_U:
				hud.visible = not hud.visible
			KEY_I:
				hud_race.visible = not hud_race.visible
				if race:
					race.set_marker_visible(hud_race.visible)
			KEY_O:
				hud_info.visible = not hud_info.visible
			KEY_F2:
				_use_fc((current_fc + 1) % FC_COUNT)
			KEY_J:
				_tilt_camera(-CAMERA_TILT_STEP_DEG)
			KEY_K:
				_tilt_camera(CAMERA_TILT_STEP_DEG)
			KEY_H:
				camera.fov = clampf(camera.fov - CAMERA_FOV_STEP_DEG, CAMERA_FOV_MIN_DEG, CAMERA_FOV_MAX_DEG)
			KEY_L:
				camera.fov = clampf(camera.fov + CAMERA_FOV_STEP_DEG, CAMERA_FOV_MIN_DEG, CAMERA_FOV_MAX_DEG)
			KEY_F:
				_set_fisheye(not fisheye)
			KEY_B:
				camera_look = not camera_look
				_apply_lens()
			KEY_G:
				_set_rich_light(not rich_light)
			KEY_V:
				_set_view((view + 1) % VIEW_COUNT)
			KEY_P:
				drone.set_paused(not drone.is_paused())
			KEY_M:
				muted = not muted
				drone.set_sound_volume(0.0 if muted else 1.0)
			KEY_ESCAPE:
				if Settings.from_menu:
					get_tree().change_scene_to_file("res://menu.tscn")
				else:
					get_tree().quit()
			_:
				var number: int = event.keycode - KEY_1
				if number >= 0 and number < spawns.size() and spawns.size() > 1:
					_go_to_spawn(number)


## The fisheye lens: the world is drawn by a second camera into its own
## viewport, and a full-screen shader bends that picture onto the screen.
func _set_fisheye(on: bool) -> void:
	fisheye = on
	_apply_lens()


## The fisheye lens belongs to the on-board camera: outside views are flat.
func _lens_on() -> bool:
	return fisheye and view == VIEW_ON_BOARD


func _apply_lens() -> void:
	_apply_camera_look()
	var on := _lens_on()
	if on and fisheye_view == null:
		var root := get_viewport()
		fisheye_view = SubViewport.new()
		fisheye_view.msaa_3d = root.msaa_3d
		fisheye_view.screen_space_aa = root.screen_space_aa
		fisheye_view.use_taa = root.use_taa
		fisheye_view.use_debanding = root.use_debanding
		fisheye_view.positional_shadow_atlas_size = root.positional_shadow_atlas_size
		add_child(fisheye_view)
		fisheye_camera = Camera3D.new()
		fisheye_camera.attributes = camera.attributes
		fisheye_view.add_child(fisheye_camera)
		fisheye_camera.make_current()
		# Moves the second camera with the first the moment the drone moves.
		var follow := RemoteTransform3D.new()
		camera.add_child(follow)
		follow.remote_path = follow.get_path_to(fisheye_camera)
		fisheye_lens = ShaderMaterial.new()
		fisheye_lens.shader = preload("res://fisheye.gdshader")
		fisheye_lens.set_shader_parameter("source", fisheye_view.get_texture())
		fisheye_lens.set_shader_parameter("oversample", FISHEYE_OVERSAMPLE)
		var screen := ColorRect.new()
		screen.material = fisheye_lens
		screen.set_anchors_preset(Control.PRESET_FULL_RECT)
		screen.mouse_filter = Control.MOUSE_FILTER_IGNORE
		fisheye_layer = CanvasLayer.new()
		# Under the camera look, which works on the finished picture.
		fisheye_layer.layer = -1
		fisheye_layer.add_child(screen)
		add_child(fisheye_layer)
	if fisheye_view:
		fisheye_view.render_target_update_mode = SubViewport.UPDATE_ALWAYS if on else SubViewport.UPDATE_DISABLED
		fisheye_layer.visible = on
		# The screen shows the bent picture: don't draw the world twice.
		get_viewport().disable_3d = on
	_update_fisheye()


## Light that bounces between surfaces (shaded streets pick up colour from
## sunlit walls) and haze the sun shines through. Works on any map that has
## a WorldEnvironment named "Environment"; costs a good part of the frame
## rate, so it is off until asked for.
func _set_rich_light(on: bool) -> void:
	rich_light = on
	var holder := find_child("Environment", true, false) as WorldEnvironment
	if holder == null or holder.environment == null:
		rich_light = false
		return
	var env := holder.environment
	# Bounced light is worked out from a map's own meshes and materials. A
	# map whose environment says it has none fit for that (converted scenery: shade goes
	# black) keeps the sky's light and gets light bounced between what is on
	# screen instead.
	var bounce: bool = holder.get_meta("bounced_light", true)
	env.sdfgi_enabled = on and bounce
	env.ssil_enabled = on and not bounce
	env.ssil_radius = 8.0
	env.ssil_intensity = 1.2
	env.sdfgi_cascades = 6
	env.sdfgi_min_cell_size = 0.8
	env.sdfgi_use_occlusion = true
	env.sdfgi_y_scale = Environment.SDFGI_Y_SCALE_75_PERCENT
	env.sdfgi_energy = 1.0
	env.volumetric_fog_enabled = on
	env.volumetric_fog_density = 0.0015
	env.volumetric_fog_albedo = Color(0.9, 0.93, 1.0)
	env.volumetric_fog_length = 400.0
	env.volumetric_fog_anisotropy = 0.6
	env.volumetric_fog_sky_affect = 0.0
	var sun := find_child("Sun", true, false) as DirectionalLight3D
	if sun:
		sun.light_volumetric_fog_energy = 1.0 if on else 0.0


func _apply_camera_look() -> void:
	var on := camera_look and view == VIEW_ON_BOARD
	if on and look_layer == null:
		look_exposure.auto_exposure_enabled = true
		look_exposure.auto_exposure_scale = 0.35
		look_exposure.auto_exposure_speed = 1.2
		look_exposure.auto_exposure_min_sensitivity = 40.0
		look_exposure.auto_exposure_max_sensitivity = 500.0
		look_material = ShaderMaterial.new()
		look_material.shader = preload("res://camera_look.gdshader")
		var screen := ColorRect.new()
		screen.material = look_material
		screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		screen.mouse_filter = Control.MOUSE_FILTER_IGNORE
		look_layer = CanvasLayer.new()
		look_layer.layer = 0
		look_layer.add_child(screen)
		add_child(look_layer)
	if look_layer:
		look_layer.visible = on
	# A map may set its own camera attributes through its environment; ours
	# take over only while the look is on.
	camera.attributes = look_exposure if on else null
	if fisheye_camera:
		fisheye_camera.attributes = camera.attributes
	_camera_was = camera.global_basis


## Cloud shadows drift with the wind, and a little even in a calm.
func _update_clouds(delta: float) -> void:
	if cloud_shade <= 0.0 or drone.is_paused():
		return
	var air := drone.get_wind()
	var drift := Vector2(air.x, air.z) * 1.5 + Vector2(4.0, 2.5)
	# The shader moves its pattern against this; 5000 m is one repeat of it.
	cloud_drift -= drift * delta / 5000.0
	cloud_drift = Vector2(fposmod(cloud_drift.x, 1.0), fposmod(cloud_drift.y, 1.0))
	RenderingServer.global_shader_parameter_set("cloud_drift", cloud_drift)


## Tell the camera look how fast the camera is turning and moving.
func _update_camera_look(delta: float) -> void:
	if look_layer == null or not look_layer.visible or delta <= 0.0:
		return
	# The turn since the last frame, seen from the camera itself.
	var now := camera.global_basis.orthonormalized()
	var turn := (_camera_was.inverse() * now).get_rotation_quaternion()
	_camera_was = now
	var angle := turn.get_angle()
	var turning := Vector3.ZERO
	if angle > 1e-6 and not drone.is_paused():
		turning = turn.get_axis() * angle / delta
	var window := get_viewport().get_visible_rect().size
	look_material.set_shader_parameter("turning", turning)
	var moving := Vector3.ZERO if drone.is_paused() else drone.get_velocity()
	look_material.set_shader_parameter("moving", now.inverse() * moving)
	look_material.set_shader_parameter("down", now.inverse() * Vector3.DOWN)
	look_material.set_shader_parameter("height", drone.get_height())
	# The fisheye lens enlarges the middle: the same turn smears it further.
	look_material.set_shader_parameter("half_tan", tan(deg_to_rad(camera.fov) * 0.5) * (0.55 if fisheye else 1.0))
	look_material.set_shader_parameter("aspect", window.x / window.y)


## Keep the fisheye camera and lens in step with the camera and the window.
func _update_fisheye() -> void:
	if not _lens_on():
		return
	var window := get_viewport().get_visible_rect().size
	var size := Vector2i(window * FISHEYE_OVERSAMPLE)
	if fisheye_view.size != size:
		fisheye_view.size = size
	fisheye_camera.fov = camera.fov
	fisheye_camera.near = camera.near
	fisheye_camera.far = camera.far
	fisheye_lens.set_shader_parameter("half_tan", tan(deg_to_rad(camera.fov) * 0.5))
	fisheye_lens.set_shader_parameter("aspect", window.x / window.y)
	fisheye_lens.set_shader_parameter("screen_height", window.y)


func _tilt_camera(by_deg: float) -> void:
	camera.rotation_degrees.x = clampf(camera.rotation_degrees.x + by_deg, 0.0, CAMERA_TILT_MAX_DEG)


func _update_hud() -> void:
	var state := "DISARMED"
	var paused := "PAUSED (P)\n" if drone.is_paused() else ""
	if drone.is_armed():
		state = "ARMED"
		var idle := true
		for m in drone.get_motor_commands():
			idle = idle and m == 0.0
		if idle:
			# Betaflight takes a few seconds after boot before it will arm.
			state = "ARM SWITCH ON, FLIGHT CONTROLLER NOT READY (cycle the switch)"
	elif drone.is_arm_pending():
		state = "LOWER THROTTLE TO ARM"
	var device := drone.get_stick_device()
	if device.is_empty():
		device = "keyboard"
	var loop := drone.get_loop_stats()
	var fc := drone.get_flight_controller()
	if drone.get_fc_missed_fraction() > 0.05:
		fc += " (%d%% steps unanswered)" % roundi(drone.get_fc_missed_fraction() * 100.0)
	if not fc_error.is_empty():
		fc += "  [%s]" % fc_error
	if spawns.size() > 1:
		device += "  |  spawn %d of %d: %s (number keys)" % [current_spawn + 1, spawns.size(), String(spawns[current_spawn].name).trim_prefix("Spawn_").replace("_", " ")]
	var battery := drone.get_battery()
	hud.text = paused + "%s\nthrottle %3d%%\nspeed %5.1f km/h\naltitude %5.1f m\nbattery %4.1f V  %3.0f A  %4.0f mAh used" % [
		state,
		roundi(drone.get_sticks().x * 100.0),
		drone.get_velocity().length() * 3.6,
		drone.position.y,
		battery.x,
		battery.y,
		battery.z,
	]
	hud_race.text = race.readout() if race else ""
	var air := drone.get_wind()
	if track_name != "":
		device += "  |  track: " + track_name
	var wind_text := "calm" if air.length() < 0.05 else "wind %d km/h from %03d" % [roundi(air.length() * 3.6), posmod(roundi(rad_to_deg(atan2(-air.x, air.z))), 360)]
	hud_info.text = "camera tilt %d deg (J / K), field of view %d deg (H / L), %s (F), camera look %s (B), rich light %s (G), view: %s (V)\n%s  |  FC: %s (F2)  |  %s\nsim %4.0f Hz (%s), worst wake-up %3.0f us, %.1f%% late  |  %d fps\nreadouts: U flight, I race, O this  |  P pause, M sound, R reset, Esc quit" % [
		roundi(camera.rotation_degrees.x),
		roundi(camera.fov),
		"fisheye lens" if fisheye else "flat lens",
		"on" if camera_look else "off",
		"on" if rich_light else "off",
		VIEW_NAMES[view],
		device,
		fc,
		wind_text,
		loop.x,
		drone.get_loop_scheduling(),
		loop.y,
		drone.get_late_step_fraction() * 100.0,
		Engine.get_frames_per_second(),
	]


## Give the drone a collider for everything solid under `node`:
## - a mesh becomes a triangle-mesh collider, or a box if it is a BoxMesh;
## - a node with the metadata `collision_faces` (triangles as a
##   PackedVector3Array, in its own space) uses those instead of its mesh;
## - the metadata `ground_plane` adds endless level ground at that height;
## - anything in the group "no_collision" is otherwise skipped, children included.
func _add_colliders(node: Node) -> void:
	if node.has_meta("ground_plane"):
		drone.add_ground_collider(node.get_meta("ground_plane"))
	if node.is_in_group("no_collision"):
		return
	if node is Node3D:
		var xf: Transform3D = node.global_transform
		if node.has_meta("collision_faces"):
			drone.add_mesh_collider(node.get_meta("collision_faces"), xf)
		elif node is MeshInstance3D and node.mesh:
			if node.mesh is BoxMesh:
				drone.add_box_collider(xf.orthonormalized(), node.mesh.size * xf.basis.get_scale())
			else:
				drone.add_mesh_collider(node.mesh.get_faces(), xf)
	for child in node.get_children():
		_add_colliders(child)
