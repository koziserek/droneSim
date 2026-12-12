extends Node3D
## The seven-tier citadel, dressed.
##
## The model is the greybox written by `citadel/tools/build_citadel.py`:
## plain blocks at their real positions, described in
## `citadel/design/DESIGN_BRIEF.md`. Nothing in it is edited. At load this
## script gives every block walls with windows and a tiled roof, gives the
## walls, cliffs and streets stone, and adds sky, light and water. Regenerate
## the model and the dressing follows it.
##
## For the drone, the blocks themselves stay the colliders (hidden), and the
## roofs added on top of them are solid too.

const Kit := preload("res://maps/course_kit.gd")
const Land := preload("res://maps/citadel_land.gd")
const Waterworks := preload("res://maps/citadel_water.gd")

const STEP := 35.56
const TIER_RADIUS := [470.0, 400.0, 335.0, 272.0, 210.0, 150.0, 88.0]

## Direction to the sun: a morning sun, low in the east-south-east, so the
## face of the city is lit.
const TO_SUN := Vector3(0.80, 0.36, 0.47)

## How each kind of block is finished: wall stone, roof tiles, and the wall
## shader's switches. Roof `null` leaves the block as plain stone.
const SLATE := Color(0.13, 0.155, 0.20)
const BLUE_SLATE := Color(0.10, 0.15, 0.24)
const TERRACOTTA := Color(0.36, 0.155, 0.08)
const BROWN_TILE := Color(0.23, 0.14, 0.085)
const THATCH := Color(0.15, 0.115, 0.06)
const COPPER := Color(0.16, 0.36, 0.31)
const LEAD := Color(0.36, 0.40, 0.45)
const WHITE_STONE := Color(0.88, 0.87, 0.83)
const STYLES := {
	"dwelling": {"stone": WHITE_STONE, "roof": SLATE},
	"townhouse": {"stone": Color(0.84, 0.82, 0.75), "roof": BLUE_SLATE},
	"official": {"stone": Color(0.82, 0.83, 0.82), "roof": BLUE_SLATE},
	"shop": {"stone": Color(0.80, 0.74, 0.62), "roof": TERRACOTTA, "shopfront": 1.0},
	"workshop": {"stone": Color(0.62, 0.56, 0.48), "roof": BROWN_TILE, "shutters": 0.0},
	"rural": {"stone": Color(0.78, 0.74, 0.64), "roof": THATCH},
	"farms": {"stone": Color(0.62, 0.54, 0.42), "roof": THATCH, "shutters": 0.0},
	"storage": {"stone": Color(0.66, 0.60, 0.50), "roof": BROWN_TILE, "shutters": 0.0,
			"storey": 4.6, "bay": 5.0, "window": Vector3(0.4, 2.6, 3.5)},
	"civic": {"stone": Color(0.84, 0.83, 0.79), "roof": COPPER, "shutters": 0.0,
			"storey": 5.0, "bay": 3.6, "window": Vector3(0.6, 1.3, 3.9), "arched": 1.0},
	"healing": {"stone": Color(0.84, 0.84, 0.78), "roof": Color(0.20, 0.27, 0.22)},
	"hospitality": {"stone": Color(0.78, 0.70, 0.58), "roof": TERRACOTTA},
	"citadel": {"stone": Color(0.93, 0.93, 0.91), "roof": LEAD, "shutters": 0.0,
			"storey": 7.0, "bay": 4.6, "window": Vector3(0.7, 1.8, 5.6), "arched": 1.0},
	"military": {"stone": Color(0.58, 0.57, 0.55), "roof": null},
	"tombs": {"stone": Color(0.86, 0.86, 0.85), "roof": null},
	"water": {"stone": Color(0.74, 0.73, 0.69), "roof": null},
}
## The greybox's colour for each kind (from the generator), to tell named
## facilities apart.
const KIND_COLORS := {
	"dwelling": Color(0.87, 0.85, 0.79), "townhouse": Color(0.93, 0.90, 0.80), "shop": Color(0.86, 0.66, 0.36),
	"workshop": Color(0.62, 0.50, 0.40), "official": Color(0.74, 0.79, 0.86), "square": Color(0.80, 0.74, 0.60),
	"storage": Color(0.55, 0.42, 0.24), "civic": Color(0.52, 0.64, 0.80), "military": Color(0.42, 0.46, 0.54),
	"water": Color(0.20, 0.50, 0.78), "healing": Color(0.62, 0.80, 0.66), "hospitality": Color(0.82, 0.52, 0.40),
	"citadel": Color(0.97, 0.97, 0.95), "gardens": Color(0.33, 0.55, 0.30), "farms": Color(0.66, 0.58, 0.44),
	"tombs": Color(0.84, 0.84, 0.87), "rural": Color(0.80, 0.72, 0.60), "ramps": Color(0.70, 0.64, 0.52),
}

## Add the race lap (start arch and gates). On in `citadel_race.tscn`.
@export var race_course := false
## Photographed sky and surfaces instead of drawn ones. On in
## `citadel_fancy.tscn`. The pictures are in `citadel/fancy/`, all from
## polyhaven.com (CC0).
@export var fancy := false

const FANCY_DIR := "res://maps/citadel/fancy/"
## The photographed skies, by time of day (see `daylight.gd`): the picture,
## and where the sun is in it: degrees round from the middle of the picture,
## and degrees above the horizon. Midday is the one the map starts with.
const FANCY_SKIES := {
	"morning": [FANCY_DIR + "sky_morning.hdr", 38.3, 8.1],
	"noon": [FANCY_DIR + "sky_noon.hdr", 34.3, 48.0],
	# The golden-hour sun is really 1 degree up and the dusk one has set:
	# the light is held a little higher so shadows are not endless.
	"golden": [FANCY_DIR + "sky_golden.hdr", 35.9, 5.0],
	"dusk": [FANCY_DIR + "sky_dusk.hdr", 32.9, 2.5],
}
const FANCY_SUN_BEARING := 34.3
const FANCY_SUN_ELEVATION := 48.0

@onready var model: Node3D = $Model

var _noise_tex: NoiseTexture2D
var _dressing: Node3D
var _wall_mats := {}
var _roof_mat: ShaderMaterial
var _rng := RandomNumberGenerator.new()
var _gardens: Array[MeshInstance3D] = []
var _means := {}
const Houses := preload("res://maps/citadel_houses.gd")
const Clutter := preload("res://maps/citadel_clutter.gd")
var _houses: Houses
var _land: Land


func _ready() -> void:
	_rng.seed = 3
	_noise_tex = _noise_texture(0.012, false)
	_roof_mat = ShaderMaterial.new()
	_roof_mat.shader = preload("res://maps/shaders/roof.gdshader")
	_roof_mat.set_shader_parameter("noise_tex", _noise_tex)
	_photograph(_roof_mat, "tile", "roof", 2.5)
	_dressing = Node3D.new()
	_dressing.name = "Dressing"
	add_child(_dressing)
	# The drone can see farther here than a map usually needs.
	set_meta("view_distance", 60000.0)

	_build_sky_and_light()
	# Before anything is dressed: the plain's roads, villages and walls are
	# moved onto the shaped land.
	_shaped_land().shape(model)
	if race_course:
		# The lap runs down the middle of tier 1's street, and the market at
		# bearing 14 has its fountain there: it moves to the square's inner side.
		for node: Node3D in model.find_children("T1-FTN-1 *", "MeshInstance3D", true, false):
			node.global_position += _on_ring(14.0, -11.0, 0.0)
	for node in model.find_children("*", "MeshInstance3D", true, false):
		_dress(node as MeshInstance3D)
	_build_mountain()
	_build_range()
	# The ground itself, the waterfall, canals, aqueducts and saddle farms.
	Waterworks.new().build(self)
	_build_battlements()
	_build_tower_top()
	_build_street_life()

	_build_trees()
	if race_course:
		_build_course()
	# The model's own "Spawn_..." nodes are the places to start from.


## Height of the open land outside the city at (x, z), m. Anything placed
## out there (trees, houses, props) stands on this: it is exactly the ground
## that is drawn and collided with. Within 680 m of the centre it is the
## greybox's level, -0.3. The shape comes from `citadel/land/land.bin`, see
## `citadel_land.gd`.
func land_height(x: float, z: float) -> float:
	return _shaped_land().height(x, z)


func _shaped_land() -> Land:
	if _land == null:
		_land = Land.new()
	return _land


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


## In fancy mode, give `mat` the photographed surface `picture` (a name in
## `citadel/fancy/`) for its set of uniforms `slot`. One repeat covers `size` m.
func _photograph(mat: ShaderMaterial, slot: String, picture: String, size: float) -> void:
	if not fancy:
		return
	var albedo: Texture2D = load(FANCY_DIR + picture + "_albedo.jpg")
	mat.set_shader_parameter("fancy", true)
	mat.set_shader_parameter(slot + "_albedo", albedo)
	mat.set_shader_parameter(slot + "_normal", load(FANCY_DIR + picture + "_normal.jpg"))
	mat.set_shader_parameter(slot + "_arm", load(FANCY_DIR + picture + "_arm.jpg"))
	mat.set_shader_parameter(slot + "_size", size)
	if not _means.has(picture):
		# The picture's average colour, by halving it down to one pixel.
		var image := albedo.get_image()
		if image.is_compressed():
			image.decompress()
		image.clear_mipmaps()
		while image.get_width() > 1 or image.get_height() > 1:
			image.resize(maxi(image.get_width() / 2, 1), maxi(image.get_height() / 2, 1), Image.INTERPOLATE_BILINEAR)
		var mean := image.get_pixel(0, 0).srgb_to_linear()
		_means[picture] = Vector3(mean.r, mean.g, mean.b)
	mat.set_shader_parameter(slot + "_mean", _means[picture])


func _build_sky_and_light() -> void:
	var to_sun := TO_SUN.normalized()
	if fancy:
		# The photographed sky's sun is higher; keep its compass bearing.
		var level := Vector3(to_sun.x, 0.0, to_sun.z).normalized()
		var up := deg_to_rad(FANCY_SUN_ELEVATION)
		to_sun = level * cos(up) + Vector3.UP * sin(up)
	var sun := DirectionalLight3D.new()
	sun.name = "Sun"
	sun.basis = Basis.looking_at(-to_sun)
	sun.light_color = Color(1.0, 0.91, 0.80)
	sun.light_energy = 2.6
	sun.light_angular_distance = 0.8
	sun.shadow_enabled = true
	sun.shadow_blur = 1.2
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_max_distance = 1300.0
	sun.shadow_normal_bias = 4.0
	sun.shadow_bias = 0.2
	sun.directional_shadow_split_1 = 0.04
	sun.directional_shadow_split_2 = 0.13
	sun.directional_shadow_split_3 = 0.4
	sun.directional_shadow_blend_splits = true
	if fancy:
		sun.light_color = Color(1.0, 0.96, 0.90)
		sun.light_energy = 3.2
		sun.light_angular_distance = 0.5
	add_child(sun)

	var sky_mat := ShaderMaterial.new()
	sky_mat.shader = preload("res://maps/shaders/sky.gdshader")
	sky_mat.set_shader_parameter("cloud_noise", _noise_texture(0.007, false))
	sky_mat.set_shader_parameter("zenith", Color(0.10, 0.27, 0.62))
	sky_mat.set_shader_parameter("horizon", Color(0.80, 0.72, 0.62))
	sky_mat.set_shader_parameter("sun_glow", Color(1.0, 0.66, 0.36))
	sky_mat.set_shader_parameter("ground", Color(0.36, 0.38, 0.33))
	sky_mat.set_shader_parameter("cover", 0.58)
	var sky := Sky.new()
	sky.sky_material = sky_mat
	if fancy:
		var panorama := PanoramaSkyMaterial.new()
		panorama.panorama = load(FANCY_DIR + "sky_noon.hdr")
		set_meta("skies", FANCY_SKIES)
		# The golden-hour and dusk photographs are of clear skies.
		set_meta("cloud_shadows", {"default": 0.45, "morning": 0.3, "noon": 0.45, "golden": 0.0, "dusk": 0.0})
		sky.sky_material = panorama
	sky.radiance_size = Sky.RADIANCE_SIZE_256

	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 1.1
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = 1.12
	env.tonemap_white = 6.0
	env.fog_enabled = true
	env.fog_light_color = Color(0.68, 0.74, 0.84)
	env.fog_density = 0.00006
	env.fog_aerial_perspective = 0.8
	env.fog_sun_scatter = 0.15
	env.fog_sky_affect = 0.0
	env.glow_enabled = true
	env.glow_intensity = 0.5
	env.glow_bloom = 0.03
	env.glow_hdr_threshold = 1.2
	env.ssao_enabled = true
	env.ssao_radius = 2.5
	env.ssao_intensity = 2.0
	env.adjustment_enabled = true
	env.adjustment_contrast = 1.05
	env.adjustment_saturation = 1.08
	if fancy:
		# Turn the picture so its sun stands where the light comes from.
		var bearing := atan2(to_sun.x, -to_sun.z)
		env.sky_rotation = Vector3(0.0, bearing - deg_to_rad(FANCY_SUN_BEARING), 0.0)
		env.ambient_light_energy = 0.8
		env.tonemap_exposure = 0.82
		env.fog_light_color = Color(0.50, 0.62, 0.80)
		env.fog_density = 0.000028
		env.fog_sun_scatter = 0.05
		env.adjustment_saturation = 1.0
	var world_env := WorldEnvironment.new()
	world_env.name = "Environment"
	world_env.environment = env
	add_child(world_env)


# --- Materials ---------------------------------------------------------------

## Sizes passed to `_stone_mat` are relative: the plain wall block (1.6 x 0.8)
## comes out 0.64 x 0.32 m and a 1.5 slab 0.6 m, about what hand-laid stone
## is. Drawn larger, the stone makes everything flying past it look big.
const MASONRY_SCALE := 0.4
const PAVING_SCALE := 0.4


func _stone_mat(stone: Color, top: Color, block := Vector2(1.6, 0.8), slab := 1.5, rock := 0.0, foot := -1000.0, arcade := 0.0, band_every := 0.0, capped := 0.0) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://maps/shaders/stone.gdshader")
	mat.set_shader_parameter("noise_tex", _noise_tex)
	mat.set_shader_parameter("stone", stone)
	mat.set_shader_parameter("top", top)
	mat.set_shader_parameter("block", block * MASONRY_SCALE)
	mat.set_shader_parameter("slab", slab * PAVING_SCALE)
	mat.set_shader_parameter("rock", rock)
	mat.set_shader_parameter("foot", foot)
	mat.set_shader_parameter("storey", STEP)
	mat.set_shader_parameter("arcade", arcade)
	mat.set_shader_parameter("band_every", band_every)
	mat.set_shader_parameter("capped", capped)
	# Dark stone gets the slate wall, pale stone the limestone one.
	_photograph(mat, "side", "wall2" if stone.get_luminance() < 0.3 else "wall", 4.0 if stone.get_luminance() < 0.3 else 3.0)
	_photograph(mat, "top", "paving", 2.0)
	_photograph(mat, "rock", "cliff", 2.7 * 3.0)
	return mat


func _wall_mat(kind: String) -> ShaderMaterial:
	if not _wall_mats.has(kind):
		var style: Dictionary = STYLES[kind]
		var mat := ShaderMaterial.new()
		mat.shader = preload("res://maps/shaders/wall.gdshader")
		mat.set_shader_parameter("noise_tex", _noise_tex)
		mat.set_shader_parameter("stone", style["stone"])
		mat.set_shader_parameter("shopfront", style.get("shopfront", 0.0))
		mat.set_shader_parameter("shutters", style.get("shutters", 1.0))
		for key in ["storey", "bay", "window", "arched"]:
			if style.has(key):
				mat.set_shader_parameter(key, style[key])
		_photograph(mat, "face", "plaster", 2.0)
		_wall_mats[kind] = mat
	return _wall_mats[kind]


## Which kind of thing a greybox mesh is, from its name or its colour.
func _kind_of(node: MeshInstance3D) -> String:
	var n := String(node.name)
	for pair in [["_Dwellings", "dwelling"], ["_Townhouses", "townhouse"], ["_Official", "official"],
			["_Shops", "shop"], ["_Workshops", "workshop"], ["village_houses", "rural"], ["farmsteads", "farms"]]:
		if n.contains(pair[0]):
			return pair[1]
	var mat := node.mesh.surface_get_material(0) as BaseMaterial3D
	if mat == null:
		return ""
	var c := mat.albedo_color.srgb_to_linear()
	var best := ""
	var best_d := 0.02
	for kind in KIND_COLORS:
		var k: Color = KIND_COLORS[kind]
		var d := (c.r - k.r) ** 2 + (c.g - k.g) ** 2 + (c.b - k.b) ** 2
		if d < best_d:
			best_d = d
			best = kind
	return best


func _dress(node: MeshInstance3D) -> void:
	var n := String(node.name)
	if n == "water" or n == "roads" or n.begins_with("flat_"):
		node.add_to_group("no_collision")
	var white := Color(0.92, 0.91, 0.88)
	var paving := Color(0.60, 0.60, 0.58)
	match n:
		"rock":
			# The hill itself: natural rock, with masonry only where the
			# builders patched it and levelled it up under each tier's wall.
			node.material_override = _stone_mat(Color(0.84, 0.83, 0.80), paving, Vector2(2.6, 1.3), 1.4, 0.72, -1000.0, 0.0, 0.0, 3.0)
		"paving":
			node.material_override = _stone_mat(white, Color(0.58, 0.57, 0.54), Vector2(1.6, 0.8), 1.8)
		"walls":
			node.material_override = _stone_mat(white, Color(0.70, 0.69, 0.66), Vector2(1.9, 0.95), 1.2, 0.0, 0.0, 0.0, STEP)
		"wall_outer":
			node.material_override = _stone_mat(Color(0.15, 0.15, 0.17), Color(0.20, 0.20, 0.21), Vector2(3.4, 1.7), 2.0, 0.0, 0.0, 0.0, 15.0)
		"ramps":
			node.material_override = _stone_mat(white, Color(0.52, 0.50, 0.46), Vector2(1.6, 0.8), 1.0)
		"roads":
			node.material_override = _stone_mat(white, Color(0.36, 0.32, 0.25), Vector2(1.6, 0.8), 2.2)
		"tombs":
			node.material_override = _stone_mat(Color(0.86, 0.86, 0.85), Color(0.70, 0.70, 0.69), Vector2(1.4, 0.7), 1.2)
		"out_wall", "ruins":
			node.material_override = _stone_mat(Color(0.52, 0.50, 0.45), Color(0.42, 0.40, 0.36), Vector2(2.0, 1.0), 1.5, 0.25 if n == "ruins" else 0.0, 0.0)
		"ground":
			node.material_override = _field_mat(Color(0.17, 0.20, 0.085), 0.0, 0.0)
		"mountain", "snow":
			# Replaced by _build_mountain().
			node.visible = false
			node.add_to_group("no_collision")
		"water", "flat_rills":
			var water := ShaderMaterial.new()
			water.shader = preload("res://maps/shaders/water.gdshader")
			water.set_shader_parameter("ripples", _noise_texture(0.02, true))
			water.set_shader_parameter("shoreline", false)
			water.set_shader_parameter("shallow", Color(0.10, 0.30, 0.34))
			node.material_override = water
			node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		"orchard_trees":
			# Placeholders: _build_trees() plants the orchards.
			node.visible = false
			node.add_to_group("no_collision")
		"flat_grain":
			_dress_field(node, Color(0.40, 0.36, 0.19), 0.45, 0.10)
		"flat_spring":
			_dress_field(node, Color(0.15, 0.24, 0.07), 0.75, 0.30)
		"flat_fallow":
			_dress_field(node, Color(0.20, 0.17, 0.10), 0.9, 0.45)
		"flat_pasture":
			_dress_field(node, Color(0.12, 0.185, 0.06), 0.0, 0.0)
		"flat_garden":
			_dress_field(node, Color(0.09, 0.22, 0.06), 1.2, 0.5)
		"flat_orchard":
			_dress_field(node, Color(0.11, 0.17, 0.06), 0.0, 0.0)
		_:
			var kind := _kind_of(node)
			var style: Dictionary = STYLES.get(kind, {})
			var boxes := _boxes(node)
			if style.get("roof") != null and not boxes.is_empty():
				_build_houses(node, boxes, kind)
			elif kind == "square" or kind == "ramps":
				node.material_override = _stone_mat(white, Color(0.60, 0.56, 0.48), Vector2(1.6, 0.8), 0.9)
			elif kind == "gardens":
				node.material_override = _field_mat(Color(0.10, 0.19, 0.05), 0.0, 0.0)
				_gardens.append(node)
			else:
				var stone: Color = style.get("stone", white)
				node.material_override = _stone_mat(stone, stone * 0.8, Vector2(1.2, 0.6), 1.0)


# --- Houses ------------------------------------------------------------------

## The boxes a mesh is made of, if it is made of nothing else. Each is
## {center (at its foot), long, short (unit vectors), half_long, half_short,
## height}.
func _boxes(node: MeshInstance3D) -> Array:
	var faces := node.mesh.get_faces()
	var xf := node.global_transform
	var out := []
	if faces.is_empty() or faces.size() % 36 != 0:
		return out
	for b in faces.size() / 36:
		var seen := {}
		for k in 36:
			seen[(xf * faces[b * 36 + k]).snappedf(0.01)] = true
		if seen.size() != 8:
			return []
		var corners: Array = seen.keys()
		corners.sort_custom(func(p: Vector3, q: Vector3) -> bool: return p.y < q.y)
		var c0: Vector3 = corners[0]
		var foot: Array = corners.slice(1, 4)
		foot.sort_custom(func(p: Vector3, q: Vector3) -> bool: return p.distance_squared_to(c0) < q.distance_squared_to(c0))
		var short: Vector3 = foot[0] - c0
		var long: Vector3 = foot[1] - c0
		var height: float = corners[7].y - c0.y
		if height < 1.5 or short.length() < 1.0 or absf(short.normalized().dot(long.normalized())) > 0.09:
			return []
		out.append({
			"center": (c0 + foot[2]) * 0.5,
			"long": long.normalized(), "short": short.normalized(),
			"half_long": long.length() * 0.5, "half_short": short.length() * 0.5,
			"height": height,
		})
	return out


## Houses from the blocks of one greybox mesh: see citadel_houses.gd, which
## also builds the chimneys.
func _build_houses(source: MeshInstance3D, boxes: Array, kind: String) -> void:
	if _houses == null:
		_houses = Houses.new(self)
	_houses.build(source, boxes, kind)


## Once every house stands: the small things on the walls and in the streets.
func _build_street_life() -> void:
	if _houses == null:
		return
	_houses.finish()
	var life := Clutter.new()
	_dressing.add_child(life)
	life.build(self, _houses)


# --- Land --------------------------------------------------------------------

func _field_mat(crop: Color, rows: float, bare: float) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://maps/shaders/field.gdshader")
	mat.set_shader_parameter("noise_tex", _noise_tex)
	mat.set_shader_parameter("crop", crop)
	mat.set_shader_parameter("rows", rows)
	mat.set_shader_parameter("bare", bare)
	_photograph(mat, "ground", "grass", 2.0)
	return mat


## Fields come as one flat mesh per crop. They are not drawn as meshes: the
## ground draws each plot itself, wherever the land has taken it (see
## `citadel_land.gd` and `field.gdshader`). The meshes stay, hidden, for
## whoever needs to know where the orchards are.
func _dress_field(node: MeshInstance3D, crop: Color, rows: float, bare: float) -> void:
	_shaped_land().add_fields(node, crop, rows, bare)


const MOUNTAIN_CENTRE := Vector2(-2300.0, 0.0)
const MOUNTAIN_RADIUS := 1750.0
const MOUNTAIN_HEIGHT := 2300.0


## The mountain behind the city. The greybox has a rough cone; this keeps
## that cone's shape where the saddle and the water supply stand on it, and
## breaks the rest into ridges and gullies.
func _mountain_point(t: float, a: float, crags: FastNoiseLite) -> Vector3:
	var back := (1.0 - cos(a)) * 0.5
	var edge := MOUNTAIN_RADIUS * (1.0 + back * (0.25 + 0.08 * sin(4.0 * a)))
	var x := MOUNTAIN_CENTRE.x + edge * t * cos(a)
	var z := -(MOUNTAIN_CENTRE.y + edge * t * sin(a))
	var cone := MOUNTAIN_HEIGHT * pow(1.0 - t, 1.3)
	# The greybox's shape, ripples and all: what the saddle was fitted to.
	var ring := t * 26.0
	var greybox := cone * (1.0 + 0.10 * sin(7.0 * a + ring * 0.9) + 0.05 * sin(13.0 * a - ring * 1.7))
	var keep := smoothstep(0.80, 0.97, cos(a)) * smoothstep(0.45, 0.62, t)
	# Elsewhere, ridges about as wide at the summit as at the foot, so the
	# top is one peak with shoulders and not a bundle of spires.
	var bend := Vector2(crags.get_noise_2d(z * 0.4 + 300.0, x * 0.4), crags.get_noise_2d(x * 0.4, z * 0.4 - 700.0)) * 260.0
	var ridge := (crags.get_noise_2d(x + bend.x, z + bend.y) + 1.0) * 0.5
	var crag := crags.get_noise_3d(x * 3.5, z * 3.5, 500.0)
	var wild := cone * (0.70 + 0.52 * ridge) + 60.0 * crag * sqrt(t) * (1.0 - t)
	var h := lerpf(wild, greybox, keep) - 1.3
	return Vector3(x, h, z)


func _mountain_mat(snow_line: float) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://maps/shaders/mountain.gdshader")
	mat.set_shader_parameter("noise_tex", _noise_tex)
	mat.set_shader_parameter("snow_line", snow_line)
	_photograph(mat, "rock", "mountain", 55.0)
	return mat


func _smooth_mesh(vertices: PackedVector3Array, indices: PackedInt32Array) -> ArrayMesh:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_INDEX] = indices
	var plain := ArrayMesh.new()
	plain.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var st := SurfaceTool.new()
	st.create_from(plain, 0)
	st.generate_normals()
	return st.commit()


func _build_mountain() -> void:
	var crags := FastNoiseLite.new()
	crags.seed = 9
	crags.noise_type = FastNoiseLite.TYPE_SIMPLEX
	crags.fractal_type = FastNoiseLite.FRACTAL_RIDGED
	crags.fractal_octaves = 4
	crags.frequency = 1.0 / 1500.0
	const RINGS := 200
	const SEGMENTS := 384
	var vertices := PackedVector3Array()
	vertices.append(_mountain_point(0.0, 0.0, crags))
	for i in range(1, RINGS + 1):
		# Rings bunch toward the foot, where the detail is seen from the city.
		var t := pow(float(i) / RINGS, 0.8)
		for j in SEGMENTS:
			vertices.append(_mountain_point(t, TAU * j / SEGMENTS, crags))
	var indices := PackedInt32Array()
	for j in SEGMENTS:
		var j1 := (j + 1) % SEGMENTS
		indices.append_array([0, 1 + j1, 1 + j])
		for i in range(1, RINGS):
			var a := 1 + (i - 1) * SEGMENTS
			var b := a + SEGMENTS
			indices.append_array([a + j, a + j1, b + j1, a + j, b + j1, b + j])
	var mountain := MeshInstance3D.new()
	mountain.name = "Mountain"
	mountain.mesh = _smooth_mesh(vertices, indices)
	mountain.material_override = _mountain_mat(1050.0)
	add_child(mountain)


## More of the range behind and beside the mountain, so it does not stand
## alone on the plain. Scenery: too far off to fly to.
func _build_range() -> void:
	var peaks := FastNoiseLite.new()
	peaks.seed = 21
	peaks.noise_type = FastNoiseLite.TYPE_SIMPLEX
	peaks.fractal_type = FastNoiseLite.FRACTAL_RIDGED
	peaks.fractal_octaves = 3
	peaks.frequency = 1.0 / 9000.0
	const X0 := -30000.0
	const X1 := -2600.0
	const Z0 := -26000.0
	const Z1 := 26000.0
	const NX := 150
	const NZ := 260
	var vertices := PackedVector3Array()
	for j in NZ + 1:
		var z := lerpf(Z0, Z1, float(j) / NZ)
		for i in NX + 1:
			var x := lerpf(X0, X1, float(i) / NX)
			var ridge := (peaks.get_noise_2d(x, z) + 1.0) * 0.5
			# Rises westward from the plain; lower beside the city's own mountain.
			var rise := smoothstep(X1, -9000.0, x)
			# On top of the land's own shape, so the foothills never dip under it.
			var h := rise * (300.0 + 2600.0 * pow(ridge, 1.3)) - 2.0 + _shaped_land().lift(x, z)
			vertices.append(Vector3(x, h, z))
	var indices := PackedInt32Array()
	for j in NZ:
		for i in NX:
			var a := j * (NX + 1) + i
			indices.append_array([a, a + 1, a + NX + 1, a + 1, a + NX + 2, a + NX + 1])
	var range := MeshInstance3D.new()
	range.name = "Range"
	range.mesh = _smooth_mesh(vertices, indices)
	range.material_override = _mountain_mat(1500.0)
	range.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	range.add_to_group("no_collision")
	add_child(range)


# --- Walls and tower ---------------------------------------------------------

var _tops := {}
const TOP_CELL := 16.0


## Remember the level upper faces of a mesh, for `_top_at`.
func _index_tops(node: MeshInstance3D) -> void:
	var faces := node.mesh.get_faces()
	var xf := node.global_transform
	for t in faces.size() / 3:
		var a := xf * faces[t * 3]
		var b := xf * faces[t * 3 + 1]
		var c := xf * faces[t * 3 + 2]
		if absf((b - a).cross(c - a).normalized().y) < 0.95:
			continue
		var lo := Vector2(minf(a.x, minf(b.x, c.x)), minf(a.z, minf(b.z, c.z)))
		var hi := Vector2(maxf(a.x, maxf(b.x, c.x)), maxf(a.z, maxf(b.z, c.z)))
		for cz in range(floori(lo.y / TOP_CELL), floori(hi.y / TOP_CELL) + 1):
			for cx in range(floori(lo.x / TOP_CELL), floori(hi.x / TOP_CELL) + 1):
				var key := Vector2i(cx, cz)
				if not _tops.has(key):
					_tops[key] = []
				_tops[key].append([a, b, c])


## Height of the highest indexed level face over a point, or -INF.
func _top_at(x: float, z: float) -> float:
	var best := -INF
	var p := Vector2(x, z)
	for tri in _tops.get(Vector2i(floori(x / TOP_CELL), floori(z / TOP_CELL)), []):
		var a: Vector3 = tri[0]
		if a.y > best and Geometry2D.point_is_inside_triangle(p, Vector2(a.x, a.z), Vector2(tri[1].x, tri[1].z), Vector2(tri[2].x, tri[2].z)):
			best = a.y
	return best


## Merlons along the outer edge of every ring wall, found by probing the
## wall tops from outside in.
func _build_battlements() -> void:
	var white := Color(0.92, 0.91, 0.88)
	for wall_name in ["wall_outer", "walls"]:
		var node := model.find_child(wall_name, true, false) as MeshInstance3D
		if node == null:
			continue
		_tops.clear()
		_index_tops(node)
		var placed: Array[Transform3D] = []
		var rings := [[TIER_RADIUS[0], 20.0]] if wall_name == "wall_outer" else []
		if wall_name == "walls":
			for k in range(1, 7):
				rings.append([TIER_RADIUS[k], k * STEP + 3.0])
		for ring in rings:
			var radius: float = ring[0]
			var count := int(TAU * radius / 2.5)
			var last := radius
			for i in count:
				var angle := TAU * i / count
				var dir := Vector2(cos(angle), sin(angle))
				# Usually the edge is where it was a step ago.
				var r := last + 1.0
				if _top_at(dir.x * r, dir.y * r) >= ring[1] or _top_at(dir.x * (r - 1.5), dir.y * (r - 1.5)) < ring[1]:
					r = radius + 16.0
				while r > radius - 8.0 and _top_at(dir.x * r, dir.y * r) < ring[1]:
					r -= 0.5
				if r <= radius - 8.0:
					continue
				last = r
				if i % 2 == 1:
					continue
				var top := _top_at(dir.x * r, dir.y * r)
				var basis := Basis(Vector3.UP, -angle)
				placed.append(Transform3D(basis, Vector3(dir.x * (r - 0.3), top + 0.6, dir.y * (r - 0.3))))
		var merlon := BoxMesh.new()
		merlon.size = Vector3(0.55, 1.2, 1.25)
		merlon.material = _stone_mat(Color(0.15, 0.15, 0.17) if wall_name == "wall_outer" else white, Color(0.5, 0.5, 0.5), Vector2(1.0, 0.5), 1.0)
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = merlon
		mm.instance_count = placed.size()
		for i in placed.size():
			mm.set_instance_transform(i, placed[i])
		var inst := MultiMeshInstance3D.new()
		inst.name = "Battlements_" + wall_name
		inst.multimesh = mm
		inst.add_to_group("no_collision")
		_dressing.add_child(inst)
	_tops.clear()


func _add_banner(at: Vector3, size: Vector2, tint: Color, pole: float) -> void:
	var dark := StandardMaterial3D.new()
	dark.albedo_color = Color(0.05, 0.05, 0.06)
	var staff := MeshInstance3D.new()
	var staff_mesh := BoxMesh.new()
	staff_mesh.size = Vector3(0.12 + pole * 0.01, pole, 0.12 + pole * 0.01)
	staff.mesh = staff_mesh
	staff.material_override = dark
	staff.position = at + Vector3(0.0, pole * 0.5, 0.0)
	_dressing.add_child(staff)
	var cloth := PlaneMesh.new()
	cloth.size = size
	cloth.subdivide_width = 12
	cloth.subdivide_depth = 8
	cloth.orientation = PlaneMesh.FACE_Z
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://maps/shaders/flag.gdshader")
	mat.set_shader_parameter("tint", tint)
	mat.set_shader_parameter("reach", size.x)
	var flag := MeshInstance3D.new()
	flag.mesh = cloth
	flag.material_override = mat
	# Streaming downwind, to the north-west.
	flag.position = at + Vector3(0.0, pole - size.y * 0.5, 0.0)
	flag.rotation.y = 2.4
	flag.position += flag.basis.x * size.x * 0.5
	flag.add_to_group("no_collision")
	_dressing.add_child(flag)


## A crown and spire for the white tower, and banners on it and on the gate.
func _build_tower_top() -> void:
	var towers := model.find_children("T7-TOWER*", "MeshInstance3D", true, false)
	if towers.is_empty():
		return
	var tower := towers[0] as MeshInstance3D
	tower.material_override = _stone_mat(Color(0.95, 0.95, 0.93), Color(0.8, 0.8, 0.78), Vector2(1.6, 0.8), 1.0, 0.0, -1000.0, 0.0, 15.2)
	var box := tower.get_aabb()
	var top := Vector3(box.get_center().x, box.end.y, box.get_center().z)
	var half := 0.0
	for v in tower.mesh.get_faces():
		if v.y > box.end.y - 0.5:
			half = maxf(half, maxf(absf(v.x - top.x), absf(v.z - top.z)))
	if half < 2.5:
		# Already comes to a point: a banner is enough.
		_add_banner(top, Vector2(14.0, 8.0), Color(0.92, 0.92, 0.95), 16.0)
		return
	var marble := _stone_mat(Color(0.95, 0.95, 0.93), Color(0.8, 0.8, 0.78), Vector2(1.4, 0.7), 1.0)
	var lead := StandardMaterial3D.new()
	lead.albedo_color = Color(0.50, 0.55, 0.62)
	lead.metallic = 0.5
	lead.roughness = 0.35
	var spire_mesh := CylinderMesh.new()
	spire_mesh.top_radius = 0.0
	spire_mesh.bottom_radius = half * 0.8
	spire_mesh.height = half * 4.0
	spire_mesh.radial_segments = 8
	spire_mesh.rings = 1
	var spire := MeshInstance3D.new()
	spire.name = "Spire"
	spire.mesh = spire_mesh
	spire.material_override = lead
	spire.position = top + Vector3(0.0, half * 2.0, 0.0)
	_dressing.add_child(spire)
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			var turret_mesh := BoxMesh.new()
			turret_mesh.size = Vector3(half * 0.3, half * 0.7, half * 0.3)
			var turret := MeshInstance3D.new()
			turret.mesh = turret_mesh
			turret.material_override = marble
			turret.position = top + Vector3(sx * half * 0.85, half * 0.35, sz * half * 0.85)
			_dressing.add_child(turret)
			var cap_mesh := CylinderMesh.new()
			cap_mesh.top_radius = 0.0
			cap_mesh.bottom_radius = half * 0.24
			cap_mesh.height = half * 0.8
			cap_mesh.radial_segments = 4
			cap_mesh.rings = 1
			var cap := MeshInstance3D.new()
			cap.mesh = cap_mesh
			cap.material_override = lead
			cap.position = turret.position + Vector3(0.0, half * 0.75, 0.0)
			cap.rotation.y = PI / 4.0
			_dressing.add_child(cap)
	_add_banner(top + Vector3(0.0, half * 4.0 - 2.0, 0.0), Vector2(14.0, 8.0), Color(0.92, 0.92, 0.95), 16.0)
	# Either side of the main gate.
	for z in [-16.0, 16.0]:
		_add_banner(Vector3(TIER_RADIUS[0] + 2.0, 44.0, z), Vector2(9.0, 5.0), Color(0.03, 0.035, 0.06), 12.0)


# --- Trees -------------------------------------------------------------------

## Trees, hedges and ground cover: `citadel_plants.gd` says where they grow
## and `vegetation.gd` draws them. A child of the map itself, since it also
## holds the solid trunks.
func _build_trees() -> void:
	var plants: Node3D = preload("res://maps/citadel_plants.gd").new()
	plants.name = "Vegetation"
	add_child(plants)
	plants.grow(self)


# --- Race course -------------------------------------------------------------

## A point on a tier: `bearing` in degrees from east, positive to the north
## (as in the design brief), `radius` from the city's centre, on floor `y`.
static func _on_ring(bearing: float, radius: float, y: float) -> Vector3:
	var b := deg_to_rad(bearing)
	return Vector3(radius * cos(b), y, -radius * sin(b))


## Direction of travel along a tier's street at `bearing`, going round the
## city from north to west to south.
static func _along_ring(bearing: float) -> Vector2:
	var b := deg_to_rad(bearing)
	return Vector2(-sin(b), -cos(b))


## One lap, from the top of the city to the bottom and back up through it:
## along the keel and off its tip, down to the road and in at the main gate,
## north round tier 1, up over a wall to the next street five times, round the west
## side, into the keel tunnel on tier 6, up the sloping tunnel into the
## citadel court, round the white tower and out along the keel again.
##
## Each entry is [kind, where it stands, direction of flight (x, z)].
## The start is just ahead of spawn point 2.
## The lap, piece by piece: [kind, place, direction flown (x, z)]. The
## street dressing reads this too, to keep the lap clear (citadel_houses.gd).
func course_layout() -> Array:
	var t1 := 0.0
	var t3 := STEP * 2.0
	var t6 := STEP * 5.0
	var t7 := STEP * 6.0
	return [
		["arch", Vector3(360.0, t7, 0.0), Vector2(1, 0)],
		["gate", Vector3(488.0, t1, 0.0), Vector2(-1, 0)],
		["gate", _on_ring(22.0, 429.0, t1), _along_ring(22.0)],
		["gate", _on_ring(48.0, 429.0, t1), _along_ring(48.0)],
		["gate", _on_ring(82.0, 364.0, STEP), _along_ring(82.0)],
		["gate", _on_ring(95.0, 301.0, t3), _along_ring(95.0)],
		["gate", _on_ring(112.0, 239.0, STEP * 3.0), _along_ring(112.0)],
		["gate", _on_ring(135.0, 179.0, STEP * 4.0), _along_ring(135.0)],
		["gate", _on_ring(-140.0, 117.0, t6), _along_ring(-140.0)],
		["gate", _on_ring(-75.0, 117.0, t6), _along_ring(-75.0)],
		# The south mouth of the keel tunnel.
		["gate", Vector3(116.0, t6, 46.0), Vector2(0, -1)],
		# Where the sloping tunnel comes up into the court.
		["high", Vector3(46.0, t7, 0.0), Vector2(-1, 0)],
		# Behind the tower.
		["gate", Vector3(-77.0, t7, 0.0), Vector2(0, 1)],
	]


func _build_course() -> void:
	var layout := course_layout()
	var course := Node3D.new()
	course.name = "Course"
	add_child(course)
	var number := 0
	for i in layout.size():
		var kind: String = layout[i][0]
		var at: Vector3 = layout[i][1]
		var dir: Vector2 = layout[i][2]
		var piece := Node3D.new()
		piece.position = at
		piece.rotation.y = atan2(dir.x, dir.y)
		course.add_child(piece)
		var color := Kit.lap_color(float(i) / layout.size())
		match kind:
			"arch":
				Kit.arch(piece, 7.0, 4.5)
			"gate":
				number += 1
				Kit.gate(piece, color, 0.0, number, 5.0, 4.0)
			"high":
				number += 1
				Kit.gate(piece, color, 4.0, number, 5.0, 4.0)
