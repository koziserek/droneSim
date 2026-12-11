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
## widen its field of view by 5 degrees, F = fisheye lens on / off, M = sound
## on / off, Esc = quit.
## The field of view is the vertical one of the flat picture, as Godot counts
## it. The fisheye lens keeps what the corners of the screen see and bends
## the rest, see `fisheye.gdshader`.
##
## Flight controllers: the built-in one, real Betaflight in-process, and real
## Betaflight as a separate SITL process. Start with `-- --fc=betaflight` or
## `-- --fc=betaflight-sitl` to pick one from the start. Both need
## scripts/build-betaflight.sh to have been run, see the README.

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

enum { FC_BUILTIN, FC_BETAFLIGHT, FC_BETAFLIGHT_SITL, FC_COUNT }

var drone: Drone
var hud: Label
var key_throttle := 0.0
var fc_error := ""
var current_fc := FC_BUILTIN
## Places to start from: the map's "Spawn" first, then its "Spawn_..." nodes by name.
var spawns: Array[Node3D] = []
var current_spawn := 0
var muted := false
var camera: Camera3D
var fisheye := false
## Where the world is drawn while the fisheye lens is on, and its camera.
var fisheye_view: SubViewport
var fisheye_camera: Camera3D
var fisheye_layer: CanvasLayer
var fisheye_lens: ShaderMaterial


func _ready() -> void:
	# The sim never waits on a frame, so frames should never wait on anything
	# either: don't batch input events up to once per frame.
	Input.use_accumulated_input = false
	var args := OS.get_cmdline_user_args()
	var map_path := DEFAULT_MAP
	for arg in args:
		if arg.begins_with("--map="):
			map_path = arg.trim_prefix("--map=")
	var map: Node = load(map_path).instantiate()
	add_child(map)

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
	if not spawns.is_empty():
		drone.transform = spawns[0].global_transform.orthonormalized()
	add_child(drone)

	camera = Camera3D.new()
	camera.position = Vector3(0.0, 0.03, -0.04)
	camera.rotation_degrees.x = CAMERA_TILT_DEG
	camera.fov = CAMERA_FOV_DEG
	camera.near = 0.02
	camera.far = map.get_meta("view_distance", 8000.0)
	drone.add_child(camera)
	camera.make_current()

	var layer := CanvasLayer.new()
	add_child(layer)
	hud = Label.new()
	hud.position = Vector2(16, 12)
	hud.add_theme_color_override("font_outline_color", Color.BLACK)
	hud.add_theme_constant_override("outline_size", 6)
	layer.add_child(hud)

	if "--fc=betaflight" in args:
		_use_fc(FC_BETAFLIGHT)
	elif "--fc=betaflight-sitl" in args:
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
	_update_fisheye()
	_update_hud()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_SPACE:
				drone.toggle_arm()
			KEY_R:
				key_throttle = 0.0
				drone.reset()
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
			KEY_M:
				muted = not muted
				drone.set_sound_volume(0.0 if muted else 1.0)
			KEY_ESCAPE:
				get_tree().quit()
			_:
				var number: int = event.keycode - KEY_1
				if number >= 0 and number < spawns.size() and spawns.size() > 1:
					current_spawn = number
					key_throttle = 0.0
					var at := spawns[number].global_transform.orthonormalized()
					drone.respawn_at(at.origin, at.basis.get_euler().y)


## The fisheye lens: the world is drawn by a second camera into its own
## viewport, and a full-screen shader bends that picture onto the screen.
func _set_fisheye(on: bool) -> void:
	fisheye = on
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
		fisheye_layer.layer = 0
		fisheye_layer.add_child(screen)
		add_child(fisheye_layer)
	if fisheye_view:
		fisheye_view.render_target_update_mode = SubViewport.UPDATE_ALWAYS if on else SubViewport.UPDATE_DISABLED
		fisheye_layer.visible = on
		# The screen shows the bent picture: don't draw the world twice.
		get_viewport().disable_3d = on
	_update_fisheye()


## Keep the fisheye camera and lens in step with the camera and the window.
func _update_fisheye() -> void:
	if not fisheye:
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
	hud.text = "%s\nthrottle %3d%%\nspeed %5.1f km/h\naltitude %5.1f m\nbattery %4.1f V  %3.0f A  %4.0f mAh used\ncamera tilt %d deg (J / K), field of view %d deg (H / L), %s (F)\n\n%s  |  FC: %s\nsim %4.0f Hz (%s), worst wake-up %3.0f us, %.1f%% late  |  %d fps" % [
		state,
		roundi(drone.get_sticks().x * 100.0),
		drone.get_velocity().length() * 3.6,
		drone.position.y,
		battery.x,
		battery.y,
		battery.z,
		roundi(camera.rotation_degrees.x),
		roundi(camera.fov),
		"fisheye lens" if fisheye else "flat lens",
		device,
		fc,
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
