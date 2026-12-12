extends RefCounted
## Race course pieces shared by the maps: gates, the start arch, flags.
##
## Each piece is built under a Node3D placed on the ground where the piece
## stands, turned so that its local Z axis is the direction of flight. Frames
## are boxes, so the drone collides with them; lights and cloth are not solid.

static var _dark: StandardMaterial3D

## Pieces to fly through are in this group, each with the metadata
## `course_number` (0 = the start and finish, else the gate's number) and
## `course_opening`: [centre, size] of the hole in the piece's own space,
## plus `course_level` = true where the hole lies flat and is flown down
## through. `race.gd` times laps from these.
const GROUP := "course_gates"


static func mark(piece: Node3D, number: int, center: Vector3, size: Vector2, level := false) -> void:
	piece.add_to_group(GROUP)
	piece.set_meta("course_number", number)
	piece.set_meta("course_opening", [center, size])
	piece.set_meta("course_level", level)


## Dark frame material for feet and legs.
static func dark() -> StandardMaterial3D:
	if _dark == null:
		_dark = StandardMaterial3D.new()
		_dark.albedo_color = Color(0.045, 0.047, 0.055)
		_dark.roughness = 0.6
	return _dark


static func glow(color: Color, energy := 4.0) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.emission_enabled = true
	mat.emission = color
	mat.emission_energy_multiplier = energy
	return mat


## Bright paint that keeps its colour in shadow, as lit race gates do.
static func paint(color: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color.darkened(0.25)
	mat.roughness = 0.55
	mat.emission_enabled = true
	mat.emission = color
	mat.emission_energy_multiplier = 0.55
	return mat


static func box(parent: Node3D, center: Vector3, size: Vector3, mat: Material, solid := true) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	var inst := MeshInstance3D.new()
	inst.mesh = mesh
	inst.position = center
	inst.material_override = mat
	if not solid:
		inst.add_to_group("no_collision")
		inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(inst)
	return inst


## A gate with an opening `width` by `height` metres, `lift` metres off the
## ground. `number` 0 leaves the number off.
static func gate(piece: Node3D, color: Color, lift: float, number: int, width := 3.0, height := 2.4) -> void:
	var scale := width / 3.0
	var t := 0.3 * scale
	var strip := 0.05 * scale
	mark(piece, number, Vector3(0.0, lift + height * 0.5, 0.0), Vector2(width, height))
	var paint_mat := paint(color)
	var led := glow(color.lerp(Color.WHITE, 0.3), 3.2)
	for side in [-1.0, 1.0]:
		var x: float = side * (width + t) * 0.5
		box(piece, Vector3(x, lift + (height + t) * 0.5, 0.0), Vector3(t, height + t, t), paint_mat)
		box(piece, Vector3(x, lift + height * 0.5, 0.0), Vector3(strip, height, t + 0.02), led, false)
		if lift > 0.0:
			box(piece, Vector3(x, lift * 0.5, 0.0), Vector3(0.14 * scale, lift, 0.14 * scale), dark())
		# A foot, so the gate does not look like it would fall over.
		box(piece, Vector3(x, 0.04, 0.0), Vector3(t + 0.1, 0.08, 1.5 * scale), dark())
	box(piece, Vector3(0.0, lift + height + t * 0.5, 0.0), Vector3(width, t, t), paint_mat)
	box(piece, Vector3(0.0, lift + height + t * 0.5, 0.0), Vector3(width, strip, t + 0.02), led, false)
	if lift > 0.0:
		box(piece, Vector3(0.0, lift - t * 0.5, 0.0), Vector3(width + 2.0 * t, t, t), paint_mat)
		box(piece, Vector3(0.0, lift - t * 0.5, 0.0), Vector3(width, strip, t + 0.02), led, false)
	if number > 0:
		add_number(piece, number, Vector3(0.0, lift + height + t + 0.7 * scale, 0.0), color, scale)
	add_lamp(piece, Vector3(0.0, lift + height * 0.5, 0.0), color, scale)


static func add_number(piece: Node3D, number: int, at: Vector3, color: Color, scale := 1.0) -> void:
	var label := Label3D.new()
	label.text = str(number)
	label.font_size = 160
	label.pixel_size = 0.0065 * scale
	label.outline_size = 30
	label.modulate = color.lightened(0.5)
	label.outline_modulate = Color(0.02, 0.02, 0.03)
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.position = at
	piece.add_child(label)


static func add_lamp(piece: Node3D, at: Vector3, color: Color, scale := 1.0) -> void:
	var lamp := OmniLight3D.new()
	lamp.position = at
	lamp.light_color = color
	lamp.light_energy = 3.0
	lamp.omni_range = 9.0 * scale
	lamp.omni_attenuation = 1.4
	piece.add_child(lamp)


## The start and finish: a wide arch under a chequered banner.
static func arch(piece: Node3D, width := 6.0, height := 3.2) -> void:
	var scale := width / 6.0
	var t := 0.3 * scale
	mark(piece, 0, Vector3(0.0, height * 0.5, 0.0), Vector2(width, height))
	var white := glow(Color(1.0, 0.95, 0.85), 3.0)
	for side in [-1.0, 1.0]:
		var x: float = side * (width + t) * 0.5
		box(piece, Vector3(x, (height + 0.9 * scale) * 0.5, 0.0), Vector3(t, height + 0.9 * scale, t), dark())
		box(piece, Vector3(x, height * 0.5, 0.0), Vector3(0.08 * scale, height, t + 0.02), white, false)
		box(piece, Vector3(x, 0.05, 0.0), Vector3(t + 0.15, 0.1, 1.8 * scale), dark())
	var checks := Image.create(48, 4, false, Image.FORMAT_RGB8)
	for y in 4:
		for x in 48:
			checks.set_pixel(x, y, Color(0.95, 0.95, 0.95) if (x + y) % 2 == 0 else Color(0.03, 0.03, 0.03))
	var banner_mat := StandardMaterial3D.new()
	banner_mat.albedo_texture = ImageTexture.create_from_image(checks)
	banner_mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	banner_mat.roughness = 0.7
	box(piece, Vector3(0.0, height + 0.45 * scale, 0.0), Vector3(width, 0.9 * scale, t * 0.6), banner_mat)
	box(piece, Vector3(0.0, height - 0.04, 0.0), Vector3(width, 0.07 * scale, t + 0.02), white, false)
	add_lamp(piece, Vector3(0.0, height * 0.5, 0.0), Color(1.0, 0.9, 0.75), scale)


## A feather flag on a pole.
static func flag(piece: Node3D, color: Color, pole := 5.0) -> void:
	var scale := pole / 5.0
	box(piece, Vector3(0.0, pole * 0.5, 0.0), Vector3(0.06 * scale, pole, 0.06 * scale), dark())
	var cloth := PlaneMesh.new()
	cloth.size = Vector2(0.9, 3.6) * scale
	cloth.subdivide_width = 8
	cloth.subdivide_depth = 16
	cloth.orientation = PlaneMesh.FACE_Z
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://maps/shaders/flag.gdshader")
	mat.set_shader_parameter("tint", color)
	mat.set_shader_parameter("reach", 0.9 * scale)
	var cloth_inst := MeshInstance3D.new()
	cloth_inst.mesh = cloth
	cloth_inst.material_override = mat
	cloth_inst.position = Vector3(0.48 * scale, pole - 1.85 * scale, 0.0)
	cloth_inst.add_to_group("no_collision")
	piece.add_child(cloth_inst)


## Colour of a course element `t` of the way round the lap: cyan at the
## start, through blue and magenta to orange at the end.
static func lap_color(t: float) -> Color:
	return Color.from_hsv(fposmod(0.52 + 0.56 * t, 1.0), 0.9, 1.0)
