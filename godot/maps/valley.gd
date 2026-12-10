extends Node3D
## A lake valley late in the afternoon, with a race course around the flying
## field: through the edge of the forest, out over the water, up a dive tower
## and back. Everything is generated here, there are no asset files.
##
## Like any map it is a plain scene: main.gd walks it and gives the drone a
## collider for every mesh (see `_register_colliders` there), and starts the
## drone at the node named "Spawn".

const WATER_LEVEL := -2.0
const HALF_SIZE := 3000.0
## Terrain squares per side. They are about 1.5 m near the field and grow
## toward the mountains.
const GRID := 400
const FIELD_RADIUS := 75.0
const LAKE := Vector2(190.0, -210.0)
const TREE_RANGE := 800.0
## Trees and rocks farther from the field than this are scenery only.
const SOLID_RANGE := 450.0
const CORRIDOR_CELL := 6.0

## Direction to the sun: low, ahead and to the right, over the lake.
const SUN_AZIMUTH := Vector2(0.67, -0.74)
const SUN_ELEVATION_DEG := 15.0

## The course, as points on the ground the racing line passes over. The
## spawn pad is at the origin, facing -Z.
const COURSE := [
	["arch", Vector2(0, -14)],
	["gate", Vector2(-4, -52)],
	["gate", Vector2(-34, -88)],
	["high", Vector2(-26, -132)],
	["gate", Vector2(22, -158)],
	["flag", Vector2(72, -150)],
	["gate", Vector2(112, -176)],
	["gate", Vector2(160, -204)],
	["high", Vector2(214, -196)],
	["gate", Vector2(236, -148)],
	["gate", Vector2(204, -98)],
	["flag", Vector2(176, -52)],
	["gate", Vector2(140, -8)],
	["dive", Vector2(104, 34)],
	["gate", Vector2(62, 58)],
	["flag", Vector2(18, 74)],
	["gate", Vector2(-22, 52)],
]

var _hills := FastNoiseLite.new()
var _ridges := FastNoiseLite.new()
var _bumps := FastNoiseLite.new()
var _woods := FastNoiseLite.new()
var _rng := RandomNumberGenerator.new()
var _noise_tex: NoiseTexture2D
var _corridor := {}
var _solid_faces := PackedVector3Array()
var _dark_mat: StandardMaterial3D


func _init() -> void:
	_hills.seed = 11
	_hills.noise_type = FastNoiseLite.TYPE_SIMPLEX
	_hills.fractal_octaves = 4
	_hills.frequency = 1.0 / 650.0
	_ridges.seed = 5
	_ridges.noise_type = FastNoiseLite.TYPE_SIMPLEX
	_ridges.fractal_type = FastNoiseLite.FRACTAL_RIDGED
	_ridges.fractal_octaves = 3
	_ridges.frequency = 1.0 / 2600.0
	_bumps.seed = 3
	_bumps.noise_type = FastNoiseLite.TYPE_SIMPLEX
	_bumps.fractal_octaves = 3
	_bumps.frequency = 1.0 / 55.0
	_woods.seed = 23
	_woods.noise_type = FastNoiseLite.TYPE_SIMPLEX
	_woods.fractal_octaves = 3
	_woods.frequency = 1.0 / 240.0
	_rng.seed = 7


func _ready() -> void:
	_noise_tex = _noise_texture(0.012, false)
	_dark_mat = StandardMaterial3D.new()
	_dark_mat.albedo_color = Color(0.045, 0.047, 0.055)
	_dark_mat.roughness = 0.6

	_build_sky_and_light()
	_build_terrain()
	_build_water()
	var line := _build_course()
	_build_pit()
	_build_jetty()
	_build_trees()
	_build_rocks()

	# Trees and rocks are drawn as instances, so their solid shapes are
	# collected separately and handed over as one mesh.
	var solids := Node3D.new()
	solids.name = "SceneryColliders"
	solids.set_meta("collision_faces", _solid_faces)
	add_child(solids)

	var spawn := Marker3D.new()
	spawn.name = "Spawn"
	spawn.position = Vector3(0.0, height(0.0, 0.0) + 0.16, 0.0)
	add_child(spawn)
	_build_course_lights(line)


## Height of the ground at a point, m.
func height(x: float, z: float) -> float:
	var low := _hills.get_noise_2d(x * 0.35 + 900.0, z * 0.35 - 400.0)
	# Distance from the field, bent so the valley is not a circle.
	var r := sqrt(x * x + z * z) * (1.0 + 0.3 * low)
	var away := smoothstep(FIELD_RADIUS + 15.0, 700.0, r)
	var h := _hills.get_noise_2d(x, z) * 55.0 * away + 26.0 * away * away
	h += _bumps.get_noise_2d(x, z) * 1.6 * smoothstep(FIELD_RADIUS - 15.0, 220.0, r)
	var far := smoothstep(420.0, 1700.0, r)
	var ridge := (_ridges.get_noise_2d(x, z) + 1.0) * 0.5
	h += far * (60.0 + 640.0 * ridge ** 1.7 + 45.0 * _hills.get_noise_2d(x * 1.7, z * 1.7))
	# The lake basin.
	var d := Vector2(x - LAKE.x, z - LAKE.y).length() + _hills.get_noise_2d(x * 4.0, z * 4.0) * 45.0
	var basin := 1.0 - smoothstep(55.0, 175.0, d)
	return lerpf(h, -10.0, basin)


## How wooded a spot is, 0..1.
func woods(x: float, z: float) -> float:
	var r := sqrt(x * x + z * z)
	var edge := smoothstep(FIELD_RADIUS + 6.0, FIELD_RADIUS + 55.0, r)
	var n := _woods.get_noise_2d(x, z)
	return maxf(smoothstep(-0.2, 0.3, n) * edge, 0.04 * edge)


func _noise_texture(frequency: float, normal_map: bool) -> NoiseTexture2D:
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX
	noise.fractal_octaves = 5
	noise.frequency = frequency
	var tex := NoiseTexture2D.new()
	tex.width = 512
	tex.height = 512
	tex.seamless = true
	tex.generate_mipmaps = true
	tex.as_normal_map = normal_map
	tex.bump_strength = 6.0
	tex.noise = noise
	return tex


func _build_sky_and_light() -> void:
	var el := deg_to_rad(SUN_ELEVATION_DEG)
	var az := SUN_AZIMUTH.normalized()
	var to_sun := Vector3(az.x * cos(el), sin(el), az.y * cos(el))

	var sun := DirectionalLight3D.new()
	sun.name = "Sun"
	sun.basis = Basis.looking_at(-to_sun)
	sun.light_color = Color(1.0, 0.80, 0.60)
	sun.light_energy = 2.4
	sun.light_angular_distance = 1.0
	sun.shadow_enabled = true
	sun.shadow_blur = 1.5
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_max_distance = 320.0
	sun.directional_shadow_blend_splits = true
	add_child(sun)

	var sky_mat := ShaderMaterial.new()
	sky_mat.shader = preload("res://maps/shaders/sky.gdshader")
	sky_mat.set_shader_parameter("cloud_noise", _noise_texture(0.007, false))
	var sky := Sky.new()
	sky.sky_material = sky_mat
	sky.radiance_size = Sky.RADIANCE_SIZE_256

	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 1.15
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = 1.05
	env.tonemap_white = 6.0
	# Haze: distance fades into the colour of the sky behind it.
	env.fog_enabled = true
	env.fog_light_color = Color(0.78, 0.66, 0.56)
	env.fog_density = 0.00028
	env.fog_aerial_perspective = 0.75
	env.fog_sun_scatter = 0.16
	env.fog_sky_affect = 0.0
	env.glow_enabled = true
	env.glow_intensity = 0.55
	env.glow_bloom = 0.04
	env.glow_hdr_threshold = 1.1
	env.ssao_enabled = true
	env.ssao_radius = 1.5
	env.ssao_intensity = 1.6
	env.adjustment_enabled = true
	env.adjustment_contrast = 1.06
	env.adjustment_saturation = 1.1
	var world_env := WorldEnvironment.new()
	world_env.name = "Environment"
	world_env.environment = env
	add_child(world_env)


func _build_terrain() -> void:
	var n := GRID + 1
	# Grid lines bunch up toward the middle, where the flying happens.
	var lines := PackedFloat32Array()
	lines.resize(n)
	for i in n:
		var u := 2.0 * i / GRID - 1.0
		lines[i] = HALF_SIZE * signf(u) * (0.1 * absf(u) + 0.9 * absf(u) ** 3.0)

	var heights := PackedFloat32Array()
	heights.resize(n * n)
	for j in n:
		for i in n:
			heights[j * n + i] = height(lines[i], lines[j])

	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	vertices.resize(n * n)
	normals.resize(n * n)
	colors.resize(n * n)
	for j in n:
		var j0 := maxi(j - 1, 0)
		var j1 := mini(j + 1, GRID)
		for i in n:
			var i0 := maxi(i - 1, 0)
			var i1 := mini(i + 1, GRID)
			var k := j * n + i
			var h := heights[k]
			var dx := (heights[j * n + i1] - heights[j * n + i0]) / (lines[i1] - lines[i0])
			var dz := (heights[j1 * n + i] - heights[j0 * n + i]) / (lines[j1] - lines[j0])
			var normal := Vector3(-dx, 1.0, -dz).normalized()
			vertices[k] = Vector3(lines[i], h, lines[j])
			normals[k] = normal
			# Wooded ground is darker, also where it is too far to draw the trees.
			var wooded := woods(lines[i], lines[j])
			wooded *= smoothstep(WATER_LEVEL + 0.5, WATER_LEVEL + 3.0, h)
			wooded *= 1.0 - smoothstep(230.0, 300.0, h)
			wooded *= 1.0 - smoothstep(0.25, 0.45, 1.0 - normal.y)
			colors[k] = Color(wooded, 0.0, 0.0)

	var indices := PackedInt32Array()
	indices.resize(GRID * GRID * 6)
	var at := 0
	for j in GRID:
		for i in GRID:
			var a := j * n + i
			indices[at] = a
			indices[at + 1] = a + 1
			indices[at + 2] = a + n
			indices[at + 3] = a + 1
			indices[at + 4] = a + n + 1
			indices[at + 5] = a + n
			at += 6

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)

	var mat := ShaderMaterial.new()
	mat.shader = preload("res://maps/shaders/terrain.gdshader")
	mat.set_shader_parameter("noise_tex", _noise_tex)
	mat.set_shader_parameter("detail_normal", _noise_texture(0.03, true))
	mat.set_shader_parameter("water_level", WATER_LEVEL)
	mat.set_shader_parameter("field_radius", FIELD_RADIUS)
	var terrain := MeshInstance3D.new()
	terrain.name = "Terrain"
	terrain.mesh = mesh
	terrain.material_override = mat
	# A floor far below, so a quad that somehow gets under the terrain stops.
	terrain.set_meta("ground_plane", -40.0)
	add_child(terrain)


func _build_water() -> void:
	var plane := PlaneMesh.new()
	plane.size = Vector2(2.0 * HALF_SIZE, 2.0 * HALF_SIZE)
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://maps/shaders/water.gdshader")
	mat.set_shader_parameter("ripples", _noise_texture(0.02, true))
	var water := MeshInstance3D.new()
	water.name = "Water"
	water.mesh = plane
	water.material_override = mat
	water.position.y = WATER_LEVEL
	water.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	water.add_to_group("no_collision")
	add_child(water)


# --- Course -----------------------------------------------------------------

func _course_color(t: float) -> Color:
	# Cyan at the start, through blue and magenta to orange at the end of the lap.
	return Color.from_hsv(fposmod(0.52 + 0.56 * t, 1.0), 0.9, 1.0)


func _glow_mat(color: Color, energy := 4.0) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.emission_enabled = true
	mat.emission = color
	mat.emission_energy_multiplier = energy
	return mat


## Bright paint that keeps its colour in shadow, as lit race gates do.
func _paint_mat(color: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color.darkened(0.25)
	mat.roughness = 0.55
	mat.emission_enabled = true
	mat.emission = color
	mat.emission_energy_multiplier = 0.55
	return mat


func _box(parent: Node3D, center: Vector3, size: Vector3, mat: Material, solid := true) -> MeshInstance3D:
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


## The racing line as points every few metres, and where each course element
## sits on it: [[kind, position, heading], ...].
func _build_course() -> PackedVector3Array:
	var count := COURSE.size()
	var line := PackedVector3Array()
	var course := Node3D.new()
	course.name = "Course"
	add_child(course)
	var gate_number := 0
	for i in count:
		var p0: Vector2 = COURSE[(i - 1 + count) % count][1]
		var p1: Vector2 = COURSE[i][1]
		var p2: Vector2 = COURSE[(i + 1) % count][1]
		var p3: Vector2 = COURSE[(i + 2) % count][1]
		var steps := maxi(int(p1.distance_to(p2) / 4.0), 1)
		for s in steps:
			var p := p1.cubic_interpolate(p2, p0, p3, float(s) / steps)
			line.append(Vector3(p.x, maxf(height(p.x, p.y), WATER_LEVEL), p.y))
			var cell := Vector2i((p / CORRIDOR_CELL).floor())
			for cz in range(-1, 2):
				for cx in range(-1, 2):
					_corridor[cell + Vector2i(cx, cz)] = true

		var along := (p2 - p0).normalized()
		var kind: String = COURSE[i][0]
		var ground := height(p1.x, p1.y)
		var piece := Node3D.new()
		piece.position = Vector3(p1.x, maxf(ground, WATER_LEVEL + 0.25), p1.y)
		piece.rotation.y = atan2(along.x, along.y)
		course.add_child(piece)
		var color := _course_color(float(i) / count)
		if ground < WATER_LEVEL + 0.25 and kind != "flag":
			_add_pontoon(piece)
		match kind:
			"arch":
				_add_arch(piece)
			"gate":
				gate_number += 1
				_add_gate(piece, color, 0.0, gate_number)
			"high":
				gate_number += 1
				_add_gate(piece, color, 3.2, gate_number)
			"dive":
				gate_number += 1
				_add_dive_tower(piece, color, gate_number)
			"flag":
				# Flags stand outside the turn.
				var turn := (p2 - p1).normalized() - (p1 - p0).normalized()
				var out := -turn.normalized() * 5.0
				piece.position = Vector3(p1.x + out.x, 0.0, p1.y + out.y)
				piece.position.y = maxf(height(piece.position.x, piece.position.z), WATER_LEVEL)
				_add_flag(piece, color)
	return line


## A gate with a 3 m by 2.4 m opening, `lift` metres off the ground.
func _add_gate(piece: Node3D, color: Color, lift: float, number: int) -> void:
	const W := 3.0
	const H := 2.4
	const T := 0.3
	var paint := _paint_mat(color)
	var led := _glow_mat(color.lerp(Color.WHITE, 0.3), 3.2)
	for side in [-1.0, 1.0]:
		var x: float = side * (W + T) * 0.5
		_box(piece, Vector3(x, lift + (H + T) * 0.5, 0.0), Vector3(T, H + T, T), paint)
		_box(piece, Vector3(x, lift + H * 0.5, 0.0), Vector3(0.05, H, T + 0.02), led, false)
		if lift > 0.0:
			_box(piece, Vector3(x, lift * 0.5, 0.0), Vector3(0.14, lift, 0.14), _dark_mat)
		# A foot, so the gate does not look like it would fall over.
		_box(piece, Vector3(x, 0.04, 0.0), Vector3(T + 0.1, 0.08, 1.5), _dark_mat)
	_box(piece, Vector3(0.0, lift + H + T * 0.5, 0.0), Vector3(W, T, T), paint)
	_box(piece, Vector3(0.0, lift + H + T * 0.5, 0.0), Vector3(W, 0.05, T + 0.02), led, false)
	if lift > 0.0:
		_box(piece, Vector3(0.0, lift - T * 0.5, 0.0), Vector3(W + 2.0 * T, T, T), paint)
		_box(piece, Vector3(0.0, lift - T * 0.5, 0.0), Vector3(W, 0.05, T + 0.02), led, false)
	_add_number(piece, number, Vector3(0.0, lift + H + T + 0.7, 0.0), color)
	_add_lamp(piece, Vector3(0.0, lift + H * 0.5, 0.0), color)


func _add_number(piece: Node3D, number: int, at: Vector3, color: Color) -> void:
	var label := Label3D.new()
	label.text = str(number)
	label.font_size = 160
	label.pixel_size = 0.0065
	label.outline_size = 30
	label.modulate = color.lightened(0.5)
	label.outline_modulate = Color(0.02, 0.02, 0.03)
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.position = at
	piece.add_child(label)


func _add_lamp(piece: Node3D, at: Vector3, color: Color) -> void:
	var lamp := OmniLight3D.new()
	lamp.position = at
	lamp.light_color = color
	lamp.light_energy = 3.0
	lamp.omni_range = 9.0
	lamp.omni_attenuation = 1.4
	piece.add_child(lamp)


func _add_pontoon(piece: Node3D) -> void:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.85, 0.42, 0.08)
	mat.roughness = 0.6
	_box(piece, Vector3(0.0, -0.22, 0.0), Vector3(5.2, 0.5, 2.4), mat)
	_box(piece, Vector3(0.0, 0.035, 0.0), Vector3(4.8, 0.03, 2.0), _dark_mat)


func _add_arch(piece: Node3D) -> void:
	const W := 6.0
	const H := 3.2
	const T := 0.3
	var white := _glow_mat(Color(1.0, 0.95, 0.85), 3.0)
	for side in [-1.0, 1.0]:
		var x: float = side * (W + T) * 0.5
		_box(piece, Vector3(x, (H + 0.9) * 0.5, 0.0), Vector3(T, H + 0.9, T), _dark_mat)
		_box(piece, Vector3(x, H * 0.5, 0.0), Vector3(0.08, H, T + 0.02), white, false)
		_box(piece, Vector3(x, 0.05, 0.0), Vector3(T + 0.15, 0.1, 1.8), _dark_mat)
	# Chequered banner across the top.
	var checks := Image.create(48, 4, false, Image.FORMAT_RGB8)
	for y in 4:
		for x in 48:
			checks.set_pixel(x, y, Color(0.95, 0.95, 0.95) if (x + y) % 2 == 0 else Color(0.03, 0.03, 0.03))
	var banner_mat := StandardMaterial3D.new()
	banner_mat.albedo_texture = ImageTexture.create_from_image(checks)
	banner_mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	banner_mat.roughness = 0.7
	_box(piece, Vector3(0.0, H + 0.45, 0.0), Vector3(W, 0.9, T * 0.6), banner_mat)
	_box(piece, Vector3(0.0, H - 0.04, 0.0), Vector3(W, 0.07, T + 0.02), white, false)
	_add_lamp(piece, Vector3(0.0, H * 0.5, 0.0), Color(1.0, 0.9, 0.75))


## Four posts with a level ring on top: climb over it, drop through the ring
## and leave between the posts.
func _add_dive_tower(piece: Node3D, color: Color, number: int) -> void:
	const W := 3.4
	const TOP := 11.0
	const T := 0.3
	var paint := _paint_mat(color)
	var led := _glow_mat(color.lerp(Color.WHITE, 0.3), 3.2)
	var half := (W + T) * 0.5
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			_box(piece, Vector3(sx * half, TOP * 0.5, sz * half), Vector3(0.2, TOP, 0.2), _dark_mat)
			_box(piece, Vector3(sx * half, 0.05, sz * half), Vector3(0.9, 0.1, 0.9), _dark_mat)
			# Bands of colour up the posts.
			for k in 4:
				_box(piece, Vector3(sx * half, 1.5 + k * 2.6, sz * half), Vector3(0.24, 0.6, 0.24), paint)
	for side in [-1.0, 1.0]:
		_box(piece, Vector3(side * half, TOP + T * 0.5, 0.0), Vector3(T, T, W + 2.0 * T), paint)
		_box(piece, Vector3(side * half, TOP + T * 0.5, 0.0), Vector3(0.05, T + 0.02, W), led, false)
		_box(piece, Vector3(0.0, TOP + T * 0.5, side * half), Vector3(W, T, T), paint)
		_box(piece, Vector3(0.0, TOP + T * 0.5, side * half), Vector3(W, T + 0.02, 0.05), led, false)
		# Bracing part of the way up; the way out is below it.
		_box(piece, Vector3(side * half, 6.4, 0.0), Vector3(0.14, 0.14, W + T), _dark_mat)
		_box(piece, Vector3(0.0, 6.4, side * half), Vector3(W + T, 0.14, 0.14), _dark_mat)
	_add_number(piece, number, Vector3(0.0, TOP + 1.3, 0.0), color)
	_add_lamp(piece, Vector3(0.0, TOP - 1.0, 0.0), color)
	_add_lamp(piece, Vector3(0.0, 2.0, 0.0), color)


func _add_flag(piece: Node3D, color: Color) -> void:
	const POLE := 5.0
	_box(piece, Vector3(0.0, POLE * 0.5, 0.0), Vector3(0.06, POLE, 0.06), _dark_mat)
	var cloth := PlaneMesh.new()
	cloth.size = Vector2(0.9, 3.6)
	cloth.subdivide_width = 8
	cloth.subdivide_depth = 16
	cloth.orientation = PlaneMesh.FACE_Z
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://maps/shaders/flag.gdshader")
	mat.set_shader_parameter("tint", color)
	var flag := MeshInstance3D.new()
	flag.mesh = cloth
	flag.material_override = mat
	flag.position = Vector3(0.48, POLE - 1.85, 0.0)
	flag.add_to_group("no_collision")
	piece.add_child(flag)


## A string of small lights on the ground (or floating) along the racing line.
func _build_course_lights(line: PackedVector3Array) -> void:
	var bulb := SphereMesh.new()
	bulb.radius = 0.05
	bulb.height = 0.1
	bulb.radial_segments = 8
	bulb.rings = 4
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.emission_enabled = true
	mat.emission = Color.WHITE
	mat.emission_operator = BaseMaterial3D.EMISSION_OP_MULTIPLY
	mat.emission_energy_multiplier = 5.0
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(1.9, 1.9, 1.9)
	bulb.material = mat
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = bulb
	mm.instance_count = line.size() * 2
	for i in line.size():
		var here := line[i]
		var next := line[(i + 1) % line.size()]
		var side := (next - here).cross(Vector3.UP).normalized() * 2.6
		for s in 2:
			var p := here + side * (1.0 if s == 0 else -1.0)
			p.y = maxf(height(p.x, p.z), WATER_LEVEL) + 0.1
			mm.set_instance_transform(i * 2 + s, Transform3D(Basis.IDENTITY, p))
			mm.set_instance_color(i * 2 + s, _course_color(float(i) / line.size()))
	var lights := MultiMeshInstance3D.new()
	lights.name = "CourseLights"
	lights.multimesh = mm
	lights.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	lights.add_to_group("no_collision")
	add_child(lights)


# --- Things around the field ------------------------------------------------

func _build_pit() -> void:
	var pit := Node3D.new()
	pit.name = "Pit"
	add_child(pit)

	# Launch pad under the spawn point.
	var pad_mesh := CylinderMesh.new()
	pad_mesh.top_radius = 1.1
	pad_mesh.bottom_radius = 1.2
	pad_mesh.height = 0.1
	pad_mesh.radial_segments = 24
	var pad := MeshInstance3D.new()
	pad.mesh = pad_mesh
	pad.material_override = _dark_mat
	pad.position = Vector3(0.0, height(0.0, 0.0) + 0.05, 0.0)
	pit.add_child(pad)
	var ring_mesh := TorusMesh.new()
	ring_mesh.inner_radius = 0.86
	ring_mesh.outer_radius = 0.94
	ring_mesh.rings = 48
	ring_mesh.ring_segments = 6
	var ring := MeshInstance3D.new()
	ring.mesh = ring_mesh
	ring.material_override = _glow_mat(_course_color(0.0), 3.0)
	ring.position = pad.position + Vector3(0.0, 0.03, 0.0)
	ring.add_to_group("no_collision")
	pit.add_child(ring)

	# Pilots' tent behind the pad.
	var tent := Node3D.new()
	tent.position = Vector3(7.0, height(7.0, 13.0), 13.0)
	tent.rotation.y = 0.35
	pit.add_child(tent)
	var cloth := StandardMaterial3D.new()
	cloth.albedo_color = Color(0.86, 0.84, 0.78)
	cloth.roughness = 0.9
	cloth.cull_mode = BaseMaterial3D.CULL_DISABLED
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			_box(tent, Vector3(sx * 1.9, 1.15, sz * 1.9), Vector3(0.06, 2.3, 0.06), _dark_mat)
	var roof_mesh := CylinderMesh.new()
	roof_mesh.top_radius = 0.0
	roof_mesh.bottom_radius = 2.95
	roof_mesh.height = 1.1
	roof_mesh.radial_segments = 4
	roof_mesh.rings = 1
	var roof := MeshInstance3D.new()
	roof.mesh = roof_mesh
	roof.material_override = cloth
	roof.position.y = 2.85
	roof.rotation.y = PI / 4.0
	tent.add_child(roof)
	var wood := StandardMaterial3D.new()
	wood.albedo_color = Color(0.36, 0.24, 0.13)
	wood.roughness = 0.8
	_box(tent, Vector3(0.0, 0.74, 0.0), Vector3(2.0, 0.06, 0.8), wood)
	for sx in [-0.9, 0.9]:
		_box(tent, Vector3(sx, 0.37, 0.0), Vector3(0.06, 0.74, 0.7), wood)

	# Two shipping containers.
	var ribs := Image.create(32, 2, false, Image.FORMAT_RGB8)
	for x in 32:
		var lean := -cos(TAU * x / 32.0) * 0.55
		var normal := Vector3(lean, 0.0, 1.0).normalized()
		for y in 2:
			ribs.set_pixel(x, y, Color(normal.x * 0.5 + 0.5, 0.5, normal.z * 0.5 + 0.5))
	ribs.generate_mipmaps()
	var rib_tex := ImageTexture.create_from_image(ribs)
	var paints := [Color(0.50, 0.14, 0.09), Color(0.07, 0.30, 0.34)]
	var spots := [Vector3(-15.0, 0.0, 15.0), Vector3(-17.5, 0.0, 9.0)]
	var turns := [0.5, 1.2]
	for i in 2:
		var paint := StandardMaterial3D.new()
		paint.albedo_color = paints[i]
		paint.roughness = 0.5
		paint.metallic = 0.3
		paint.normal_enabled = true
		paint.normal_texture = rib_tex
		paint.uv1_triplanar = true
		paint.uv1_scale = Vector3(3.5, 3.5, 3.5)
		var spot: Vector3 = spots[i]
		var box := _box(pit, Vector3(spot.x, height(spot.x, spot.z) + 1.28, spot.z), Vector3(6.06, 2.59, 2.44), paint)
		box.rotation.y = turns[i]


## A wooden jetty from the shore nearest the field out into the lake.
func _build_jetty() -> void:
	var toward := LAKE.normalized()
	var reach := 0.0
	while reach < 400.0 and height(toward.x * reach, toward.y * reach) > WATER_LEVEL + 0.3:
		reach += 1.0
	var wood := StandardMaterial3D.new()
	wood.albedo_color = Color(0.33, 0.23, 0.14)
	wood.roughness = 0.85
	var jetty := Node3D.new()
	jetty.name = "Jetty"
	jetty.position = Vector3(toward.x * reach, WATER_LEVEL, toward.y * reach)
	jetty.rotation.y = atan2(toward.x, toward.y)
	add_child(jetty)
	const LENGTH := 22.0
	_box(jetty, Vector3(0.0, 0.62, LENGTH * 0.5 - 3.0), Vector3(2.2, 0.12, LENGTH), wood)
	for k in 6:
		for sx in [-1.0, 1.0]:
			_box(jetty, Vector3(sx * 1.0, -0.6, -2.0 + k * 4.0), Vector3(0.18, 3.2, 0.18), wood)


# --- Trees and rocks --------------------------------------------------------

## A conifer one unit tall, to be scaled per tree: a trunk and tiers of
## branches, each tier a cone.
func _tree_mesh(sides: int, tiers: int, detailed: bool) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	if detailed:
		st.set_color(Color(0.045, 0.034, 0.028))
		for s in 5:
			var d0 := Vector3(cos(TAU * s / 5.0), 0.0, sin(TAU * s / 5.0))
			var d1 := Vector3(cos(TAU * (s + 1) / 5.0), 0.0, sin(TAU * (s + 1) / 5.0))
			for v in [[d0, 0.0], [d0, 0.3], [d1, 0.3], [d0, 0.0], [d1, 0.3], [d1, 0.0]]:
				st.set_normal(v[0])
				st.add_vertex(v[0] * 0.02 + Vector3(0.0, v[1], 0.0))
	for t in tiers:
		var f := float(t) / maxi(tiers - 1, 1)
		var base := lerpf(0.13, 0.70, f)
		var tip := minf(base + lerpf(0.40, 0.30, f), 1.0)
		var radius := lerpf(0.20, 0.075, f ** 0.85)
		var turn := t * 0.9
		var low := Color(0.022, 0.058, 0.026).lerp(Color(0.04, 0.10, 0.035), f)
		var high := low.lerp(Color(0.10, 0.19, 0.05), 0.6)
		for s in sides:
			var a0 := TAU * s / sides + turn
			var a1 := TAU * (s + 1) / sides + turn
			# Alternate sides stick out more, for a ragged outline.
			var r0 := radius * (1.0 if s % 2 == 0 else 0.8)
			var r1 := radius * (1.0 if (s + 1) % 2 == 0 else 0.8)
			var p0 := Vector3(cos(a0) * r0, base, sin(a0) * r0)
			var p1 := Vector3(cos(a1) * r1, base, sin(a1) * r1)
			var n0 := Vector3(cos(a0), 0.5, sin(a0)).normalized()
			var n1 := Vector3(cos(a1), 0.5, sin(a1)).normalized()
			st.set_color(low)
			st.set_normal(n0)
			st.add_vertex(p0)
			st.set_color(high)
			st.set_normal((n0 + n1).normalized())
			st.add_vertex(Vector3(0.0, tip, 0.0))
			st.set_color(low)
			st.set_normal(n1)
			st.add_vertex(p1)
			if detailed:
				# Underside, seen when flying below the branches.
				st.set_color(low * 0.75)
				st.set_normal(Vector3(n0.x, -0.6, n0.z).normalized())
				st.add_vertex(p0)
				st.set_normal(Vector3(n1.x, -0.6, n1.z).normalized())
				st.add_vertex(p1)
				st.set_normal(Vector3.DOWN)
				st.add_vertex(Vector3(0.0, base + 0.05, 0.0))
	return st.commit()


func _build_trees() -> void:
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://maps/shaders/tree.gdshader")
	var near_mesh := _tree_mesh(8, 6, true)
	near_mesh.surface_set_material(0, mat)
	# Past LOD_RANGE a tree is two plain cones that cast no shadow.
	var far_mesh := _tree_mesh(5, 2, false)
	far_mesh.surface_set_material(0, mat)
	const LOD_RANGE := 330.0

	const CELL := 6.5
	const CHUNK := 200.0
	var chunks := {}
	var n := int(TREE_RANGE / CELL)
	for iz in range(-n, n):
		for ix in range(-n, n):
			var x := (ix + _rng.randf()) * CELL
			var z := (iz + _rng.randf()) * CELL
			var roll := _rng.randf()
			var size := _rng.randf()
			var tint := _rng.randf()
			var turn := _rng.randf() * TAU
			if roll > woods(x, z):
				continue
			if _corridor.has(Vector2i((Vector2(x, z) / CORRIDOR_CELL).floor())):
				continue
			var h := height(x, z)
			if h < WATER_LEVEL + 1.0 or h > 290.0:
				continue
			if absf(height(x + 2.0, z) - h) > 1.3 or absf(height(x, z + 2.0) - h) > 1.3:
				continue
			# Near the field keep clear of the pit.
			if Vector2(x, z).length() < FIELD_RADIUS + 4.0:
				continue
			var tall := lerpf(8.0, 19.0, size * size)
			var wide := tall * lerpf(0.85, 1.25, tint)
			var basis := Basis(Vector3.UP, turn) * Basis.from_scale(Vector3(wide, tall, wide))
			var color := Color(1.0, 1.0, 1.0).lerp(Color(1.35, 1.2, 0.75), tint * tint)
			color = color.darkened(0.25 * _rng.randf())
			var key := Vector2i((Vector2(x, z) / CHUNK).floor())
			if not chunks.has(key):
				chunks[key] = []
			chunks[key].append([Transform3D(basis, Vector3(x, h - 0.3, z)), color])
			if Vector2(x, z).length() < SOLID_RANGE:
				_add_solid_tree(Vector3(x, h, z), tall, wide * 0.19)

	var forest := Node3D.new()
	forest.name = "Forest"
	forest.add_to_group("no_collision")
	add_child(forest)
	for key in chunks:
		var trees: Array = chunks[key]
		for far in [false, true]:
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.use_colors = true
			mm.mesh = far_mesh if far else near_mesh
			mm.instance_count = trees.size()
			for i in trees.size():
				mm.set_instance_transform(i, trees[i][0])
				mm.set_instance_color(i, trees[i][1])
			var inst := MultiMeshInstance3D.new()
			inst.multimesh = mm
			if far:
				inst.visibility_range_begin = LOD_RANGE
				inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			else:
				inst.visibility_range_end = LOD_RANGE
			forest.add_child(inst)


## What a tree is to the drone: a thin trunk and a four-sided canopy.
func _add_solid_tree(foot: Vector3, tall: float, radius: float) -> void:
	var low := foot + Vector3(0.0, tall * 0.16, 0.0)
	var top := foot + Vector3(0.0, tall, 0.0)
	var corners: Array[Vector3] = []
	for k in 4:
		var a := TAU * k / 4.0
		corners.append(low + Vector3(cos(a), 0.0, sin(a)) * radius)
	for k in 4:
		_solid_faces.append_array([corners[k], top, corners[(k + 1) % 4]])
	_solid_faces.append_array([corners[0], corners[1], corners[2], corners[0], corners[2], corners[3]])
	var t := 0.022 * tall
	for k in 3:
		var a0 := TAU * k / 3.0
		var a1 := TAU * (k + 1) / 3.0
		var b0 := foot + Vector3(cos(a0), 0.0, sin(a0)) * t
		var b1 := foot + Vector3(cos(a1), 0.0, sin(a1)) * t
		var up := Vector3(0.0, tall * 0.2, 0.0)
		_solid_faces.append_array([b0, b0 + up, b1 + up, b0, b1 + up, b1])


func _rock_mesh() -> ArrayMesh:
	var ball := SphereMesh.new()
	ball.radius = 1.0
	ball.height = 2.0
	ball.radial_segments = 11
	ball.rings = 6
	var lumps := FastNoiseLite.new()
	lumps.noise_type = FastNoiseLite.TYPE_SIMPLEX
	lumps.frequency = 0.55
	lumps.fractal_octaves = 2
	var arrays := ball.get_mesh_arrays()
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	for i in vertices.size():
		var v := vertices[i]
		v *= 1.0 + 0.45 * lumps.get_noise_3dv(v * 1.6)
		v.y *= 0.72
		vertices[i] = v
	var plain := []
	plain.resize(Mesh.ARRAY_MAX)
	plain[Mesh.ARRAY_VERTEX] = vertices
	plain[Mesh.ARRAY_INDEX] = arrays[Mesh.ARRAY_INDEX]
	var smooth := ArrayMesh.new()
	smooth.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, plain)
	# Faceted, like broken stone.
	var st := SurfaceTool.new()
	st.create_from(smooth, 0)
	st.deindex()
	st.generate_normals()
	return st.commit()


func _build_rocks() -> void:
	var mesh := _rock_mesh()
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.50, 0.46, 0.42)
	mat.albedo_texture = _noise_tex
	mat.uv1_triplanar = true
	mat.uv1_scale = Vector3(0.35, 0.35, 0.35)
	mat.roughness = 0.92
	mesh.surface_set_material(0, mat)
	var faces := mesh.get_faces()

	var placed: Array[Transform3D] = []
	var tries := 0
	while placed.size() < 320 and tries < 6000:
		tries += 1
		var r := lerpf(FIELD_RADIUS - 12.0, 650.0, _rng.randf() ** 1.6)
		var a := _rng.randf() * TAU
		var x := cos(a) * r
		var z := sin(a) * r
		var big := _rng.randf() ** 3.0
		var squash := Vector3(_rng.randf_range(0.7, 1.4), _rng.randf_range(0.6, 1.2), _rng.randf_range(0.7, 1.4))
		var spin := Basis.from_euler(Vector3(_rng.randf_range(-0.4, 0.4), _rng.randf() * TAU, _rng.randf_range(-0.4, 0.4)))
		var h := height(x, z)
		if h < WATER_LEVEL - 0.6:
			continue
		if _corridor.has(Vector2i((Vector2(x, z) / CORRIDOR_CELL).floor())):
			continue
		# Mostly on rough ground and along the shore; only pebbles on the field.
		var rough := absf(height(x + 3.0, z) - h) + absf(height(x, z + 3.0) - h)
		var by_water := h < WATER_LEVEL + 1.5
		if r < FIELD_RADIUS + 10.0:
			big *= 0.15
		elif rough < 0.5 and not by_water and _rng.randf() > 0.25:
			continue
		var scale := lerpf(0.35, 4.5, big)
		var xf := Transform3D(spin * Basis.from_scale(squash * scale), Vector3(x, h - 0.15 * scale, z))
		placed.append(xf)
		if r < SOLID_RANGE and scale > 0.5:
			for v in faces:
				_solid_faces.append(xf * v)

	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = placed.size()
	for i in placed.size():
		mm.set_instance_transform(i, placed[i])
	var rocks := MultiMeshInstance3D.new()
	rocks.name = "Rocks"
	rocks.multimesh = mm
	rocks.add_to_group("no_collision")
	add_child(rocks)
