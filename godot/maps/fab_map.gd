extends Node3D
## A map made from the demo level of a scenery pack converted from Fab by the
## GodotFab addon (`res://fab_assets/<pack>/L_*.tscn`). The packs are not part
## of this repository: the start screen offers one map for every pack it
## finds there, and main.gd wraps the level in this.
##
## What it does to a level:
##   - Light and sky. The level's own environment is tuned for another
##     renderer and comes out fogged and overexposed; it is replaced by this
##     sim's sky and a plain environment. The level's sun is kept (as "Sun",
##     so the times of day work) and its lamps stay.
##   - Colliders. The packs collide with their full meshes: millions of
##     triangles, far more than the simulator can take. Each collision
##     shape is coarsened to suit its size (`Drone.simplify_faces`), grass
##     and flowers are left out, trees keep a post for a trunk, and what is
##     small becomes a box. The result is saved beside the level
##     (`dronesim_colliders.bin`) so the work is done once.
##   - Spawn points: open, level ground near the middle of the scenery.

## Where converted packs live, one folder each.
const PACKS_DIR := "res://fab_assets/"


## The demo level of every pack there is: [[name to show, scene path], ...].
static func levels() -> Array:
	var out := []
	for pack in DirAccess.get_directories_at(PACKS_DIR):
		var files := DirAccess.get_files_at(PACKS_DIR + pack)
		files.sort()
		for file in files:
			var scene := file.trim_suffix(".remap")
			if scene.begins_with("L_") and scene.ends_with(".tscn"):
				out.append([pack.capitalize(), PACKS_DIR + pack + "/" + scene])
	return out


## The level to wrap, a scene path.
@export_file("*.tscn") var level := ""

## Collision shapes whose node names contain one of these are not solid.
const SOFT := ["grass", "flower", "bush", "plant", "ivy", "fern", "leaf", "leaves", "petal", "moss", "small_rock", "reed", "decal", "cloud", "fog", "smoke", "sky"]
## And these are trees: only a post where the trunk is.
const TREES := ["tree", "palm", "pine", "sakura", "cherry", "birch", "willow"]
## Things smaller than this (m) collide as a box.
const BOX_BELOW := 1.5
## Colliders are merged in squares of this size, m.
const CELL := 48.0
## Water is solid too (there is nothing to see under it), but no place to start.
const WATER := ["water", "ocean", "sea_", "lake", "river", "pond"]
const CACHE_VERSION := 7

var _solids: Array[PackedVector3Array] = []
## The space each of them takes up.
var _boxes: Array[AABB] = []
## Whether each of them is water.
var _wet: Array[bool] = []
var _spawns: Array = []


func _ready() -> void:
	set_meta("view_distance", 12000.0)
	if level == "" or not ResourceLoader.exists(level):
		push_error("fab_map: no level at '%s'" % level)
		_add_environment(null)
		var spawn := Marker3D.new()
		spawn.name = "Spawn"
		add_child(spawn)
		set_meta("ground_plane", 0.0)
		return
	var scene: Node3D = (load(level) as PackedScene).instantiate()
	scene.name = "Level"
	# Its meshes are not what the drone collides with, see _load_colliders.
	scene.add_to_group("no_collision")
	add_child(scene)

	var sun: DirectionalLight3D = null
	for light: DirectionalLight3D in scene.find_children("*", "DirectionalLight3D", true, false):
		if sun == null:
			sun = light
		else:
			light.visible = false
	for old: WorldEnvironment in scene.find_children("*", "WorldEnvironment", true, false):
		old.get_parent().remove_child(old)
		old.queue_free()
	for mesh: MeshInstance3D in scene.find_children("*", "MeshInstance3D", true, false):
		# Sky domes and cloud sheets, kilometres across.
		var size := (mesh.global_transform * mesh.get_aabb()).size
		if maxf(size.x, maxf(size.y, size.z)) > 5000.0:
			mesh.visible = false
	# Lamps and decals by the hundred, each drawn from any distance: let
	# them fade out, and leave shadows to the sun.
	for lamp: Light3D in scene.find_children("*", "Light3D", true, false):
		if lamp is DirectionalLight3D:
			continue
		lamp.shadow_enabled = false
		lamp.distance_fade_enabled = true
		lamp.distance_fade_begin = 70.0
		lamp.distance_fade_length = 30.0
	var stilled := {}
	for mesh: MeshInstance3D in scene.find_children("*", "MeshInstance3D", true, false):
		if mesh.mesh == null:
			continue
		for surface in mesh.mesh.get_surface_count():
			_still_wind(mesh.get_active_material(surface), stilled)
	var masks := {}
	for decal: Decal in scene.find_children("*", "Decal", true, false):
		decal.distance_fade_enabled = true
		decal.distance_fade_begin = 60.0
		decal.distance_fade_length = 25.0
		_fix_decal(decal, masks)
	_add_environment(sun)

	_load_colliders(scene)
	var holder := Node3D.new()
	holder.name = "Colliders"
	add_child(holder)
	for faces in _solids:
		var solid := Node3D.new()
		solid.set_meta("collision_faces", faces)
		holder.add_child(solid)
	for i in _spawns.size():
		var spawn := Marker3D.new()
		spawn.name = "Spawn_%d" % (i + 1)
		add_child(spawn)
		spawn.global_position = _spawns[i][0]
		spawn.rotation.y = _spawns[i][1]
	if _spawns.is_empty():
		var spawn := Marker3D.new()
		spawn.name = "Spawn"
		add_child(spawn)


## Unreal sways plants by turning them about their own foot. Converted, the
## foot is lost and they turn about the middle of the map instead, so a tree
## far from it drifts metres through the air. Stop the wind: plants stand
## still, where they were put.
func _still_wind(material: Material, done: Dictionary) -> void:
	while material != null and not done.has(material):
		done[material] = true
		var shaded := material as ShaderMaterial
		if shaded != null and shaded.shader != null:
			for uniform: Dictionary in shaded.shader.get_shader_uniform_list():
				var named: String = uniform.name
				if uniform.type == TYPE_FLOAT and named.to_lower().contains("wind"):
					shaded.set_shader_parameter(named, 0.0)
		material = material.next_pass


## Grime on the ground and paint on it, for decals that came as masks.
const GRIME := Color(0.05, 0.045, 0.04)
const PAINT := Color(0.8, 0.78, 0.72)
const CAUTION := Color(0.85, 0.6, 0.08)
const GRIME_NAMES := ["color", "crack", "grunge", "dirt", "water", "stain", "leak", "puddle"]


## Unreal decals take their colour from the material and their shape from a
## grey picture; converted, the grey picture is all that is left and is
## painted on as it is, an opaque grey square. Use it as the shape again.
## Which colour each one had is lost: grime is dark, lettering pale.
func _fix_decal(decal: Decal, masks: Dictionary) -> void:
	var texture := decal.texture_albedo
	if texture == null:
		return
	var named := (decal.get_parent().name as String).to_lower()
	var color := PAINT
	if named.contains("caution") or named.contains("warning"):
		color = CAUTION
	else:
		for word: String in GRIME_NAMES:
			if named.contains(word):
				color = GRIME
				break
	var key := [texture, color]
	if not masks.has(key):
		masks[key] = _mask_texture(texture, color)
	var made: Variant = masks[key]
	if made is bool:
		# Nothing to draw (one flat colour all over), or fine as it is.
		decal.visible = made
	else:
		decal.texture_albedo = made


## The texture to use for a grey, opaque decal picture; false to hide a
## decal that has no shape at all, true to leave a proper one alone.
func _mask_texture(texture: Texture2D, color: Color) -> Variant:
	var image := texture.get_image()
	if image == null:
		return true
	if image.is_compressed():
		image.decompress()
	var small: Image = image.duplicate()
	small.convert(Image.FORMAT_RGBA8)
	small.resize(32, 32, Image.INTERPOLATE_BILINEAR)
	var low := 1.0
	var high := 0.0
	for y in 32:
		for x in 32:
			var c := small.get_pixel(x, y)
			if c.a < 0.98 or absf(c.r - c.g) > 0.03 or absf(c.g - c.b) > 0.03:
				return true
			low = minf(low, c.r)
			high = maxf(high, c.r)
	if high - low < 0.02:
		return false
	if image.get_width() > 1024:
		image.resize(1024, 1024 * image.get_height() / image.get_width(), Image.INTERPOLATE_BILINEAR)
	image.clear_mipmaps()
	image.convert(Image.FORMAT_L8)
	var out := Image.create_from_data(image.get_width(), image.get_height(), false, Image.FORMAT_RGBA8, Drone.mask_to_alpha(image.get_data(), color))
	out.generate_mipmaps()
	return ImageTexture.create_from_image(out)


func _add_environment(sun: DirectionalLight3D) -> void:
	if sun == null:
		sun = DirectionalLight3D.new()
		sun.rotation_degrees = Vector3(-45.0, -35.0, 0.0)
		add_child(sun)
	else:
		# Converted lights carry a scale; the sun's direction is all that counts.
		sun.global_basis = sun.global_basis.orthonormalized()
	sun.name = "Sun"
	sun.visible = true
	sun.light_energy = 2.6
	sun.light_color = Color(1.0, 0.96, 0.90)
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	# Shadows a long way out (a tower's shadow is seen from high above it),
	# finest close by, each range melting into the next. No widening of the
	# soft edge with distance from what casts it: that is worked out apart
	# for each range and jumps where two meet.
	sun.directional_shadow_max_distance = 1200.0
	sun.directional_shadow_split_1 = 0.04
	sun.directional_shadow_split_2 = 0.13
	sun.directional_shadow_split_3 = 0.4
	sun.directional_shadow_blend_splits = true
	sun.directional_shadow_fade_start = 0.9
	sun.light_angular_distance = 0.0
	sun.shadow_blur = 1.0
	sun.shadow_bias = 0.1
	sun.shadow_normal_bias = 2.0

	var noise := FastNoiseLite.new()
	noise.frequency = 0.007
	noise.fractal_octaves = 4
	var clouds := NoiseTexture2D.new()
	clouds.width = 512
	clouds.height = 512
	clouds.seamless = true
	clouds.noise = noise
	var sky_mat := ShaderMaterial.new()
	sky_mat.shader = preload("res://maps/shaders/sky.gdshader")
	sky_mat.set_shader_parameter("cloud_noise", clouds)
	var sky := Sky.new()
	sky.sky_material = sky_mat
	sky.radiance_size = Sky.RADIANCE_SIZE_256
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 1.0
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = 1.0
	env.ssao_enabled = true
	env.fog_enabled = true
	env.fog_density = 0.0004
	env.fog_light_color = Color(0.62, 0.72, 0.86)
	env.fog_sun_scatter = 0.1
	env.fog_aerial_perspective = 0.5
	var holder := WorldEnvironment.new()
	holder.name = "Environment"
	holder.environment = env
	# Converted materials give bounced light nothing to work with.
	holder.set_meta("bounced_light", false)
	add_child(holder)


# --- Colliders ---------------------------------------------------------------

func _cache_path() -> String:
	return level.get_base_dir().path_join("dronesim_colliders.bin")


## Fill `_solids` and `_spawns`, from the saved file if it is still good.
func _load_colliders(scene: Node3D) -> void:
	var stamp := FileAccess.get_modified_time(level)
	var saved := FileAccess.open(_cache_path(), FileAccess.READ)
	if saved:
		var data: Variant = saved.get_var()
		if data is Dictionary and data.get("version") == CACHE_VERSION and data.get("stamp") == stamp:
			_solids.assign(data["solids"])
			_spawns = data["spawns"]
			return
	var began := Time.get_ticks_msec()
	_bake(scene)
	_find_spawns()
	print("fab_map: %s: %d solids, %d triangles, %d spawn points, worked out in %.1f s" % [
			level.get_file(), _solids.size(), _solids.reduce(func(n: int, f: PackedVector3Array) -> int: return n + f.size() / 3, 0),
			_spawns.size(), (Time.get_ticks_msec() - began) / 1000.0])
	var out := FileAccess.open(_cache_path(), FileAccess.WRITE)
	if out:
		out.store_var({"version": CACHE_VERSION, "stamp": stamp, "solids": _solids, "spawns": _spawns})


static func _named(text: String, words: Array) -> bool:
	for word: String in words:
		if text.contains(word):
			return true
	return false


## The twelve triangles of a box.
static func _box_faces(box: AABB) -> PackedVector3Array:
	var p := box.position
	var s := box.size
	var c := [p, p + Vector3(s.x, 0, 0), p + Vector3(s.x, 0, s.z), p + Vector3(0, 0, s.z),
			p + Vector3(0, s.y, 0), p + Vector3(s.x, s.y, 0), p + s, p + Vector3(0, s.y, s.z)]
	var out := PackedVector3Array()
	for quad: Array in [[0, 1, 2, 3], [7, 6, 5, 4], [0, 4, 5, 1], [1, 5, 6, 2], [2, 6, 7, 3], [3, 7, 4, 0]]:
		out.append_array([c[quad[0]], c[quad[1]], c[quad[2]], c[quad[0]], c[quad[2]], c[quad[3]]])
	return out


static func _bounds(points: PackedVector3Array) -> AABB:
	if points.is_empty():
		return AABB()
	var box := AABB(points[0], Vector3.ZERO)
	# A sample is enough for a size, and these arrays run to millions.
	var stride := maxi(1, points.size() / 20000)
	for i in range(0, points.size(), stride):
		box = box.expand(points[i])
	return box


func _bake(scene: Node3D) -> void:
	var coarse := {}
	var raw := {}
	var cells := {}
	var centres: Array[Vector3] = []
	for node: CollisionShape3D in scene.find_children("*", "CollisionShape3D", true, false):
		if node.disabled or node.shape == null:
			continue
		var names := ""
		var up: Node = node
		for k in 4:
			if up == null or up == scene:
				break
			names += String(up.name).to_lower() + "/"
			up = up.get_parent()
		if _named(names, SOFT):
			continue
		var xf := node.global_transform
		var scale := xf.basis.get_scale().abs()
		var grown := maxf(scale.x, maxf(scale.y, scale.z))
		var shape := node.shape
		var local: PackedVector3Array
		var box: AABB
		if shape is BoxShape3D:
			box = AABB(-0.5 * shape.size, shape.size)
			local = _box_faces(box)
		elif shape is ConcavePolygonShape3D or shape is ConvexPolygonShape3D:
			if not raw.has(shape):
				var faces: PackedVector3Array = shape.get_faces() if shape is ConcavePolygonShape3D else shape.get_debug_mesh().get_faces()
				raw[shape] = [faces, _bounds(faces)]
			box = raw[shape][1]
			var size := box.size * scale
			var longest := maxf(size.x, maxf(size.y, size.z))
			if _named(names, TREES) and size.y > 2.5:
				# A post up the middle, as thick as a trunk.
				var girth := clampf(size.y * 0.04, 0.25, 0.9) / maxf(grown, 1e-3)
				var mid := box.get_center()
				local = _box_faces(AABB(Vector3(mid.x - girth * 0.5, box.position.y, mid.z - girth * 0.5), Vector3(girth, box.size.y * 0.8, girth)))
			elif longest < BOX_BELOW:
				local = _box_faces(box)
			else:
				# Coarse enough to be cheap, fine enough to fly close to.
				var grain := clampf(longest / 50.0, 0.2, 2.5)
				var key := [shape, snappedf(log(maxf(grown, 1e-3)), 0.2)]
				if not coarse.has(key):
					coarse[key] = Drone.simplify_faces(raw[shape][0], grain / maxf(grown, 1e-3))
				local = coarse[key]
		else:
			continue
		if local.is_empty():
			continue
		var world: PackedVector3Array = xf * local
		var bounds := xf * box
		centres.append(bounds.get_center())
		# The shape's own size was sampled, so allow a little more.
		bounds = bounds.grow(0.02 * bounds.get_longest_axis_size() + 0.1)
		if maxf(bounds.size.x, bounds.size.z) > CELL or _named(names, WATER):
			_solids.append(world)
			_boxes.append(bounds)
			_wet.append(_named(names, WATER))
		else:
			var cell := Vector2i(floori(bounds.get_center().x / CELL), floori(bounds.get_center().z / CELL))
			if not cells.has(cell):
				cells[cell] = [PackedVector3Array(), bounds]
			# Packed arrays are handed out as copies: take it out, add to
			# it, put it back.
			var entry: Array = cells[cell]
			var merged: PackedVector3Array = entry[0]
			entry[0] = null
			merged.append_array(world)
			entry[0] = merged
			entry[1] = (entry[1] as AABB).merge(bounds)
	# Ground that came without a collision shape (some landscapes do).
	for mesh: MeshInstance3D in scene.find_children("*", "MeshInstance3D", true, false):
		var called := String(mesh.name).to_lower() + "/" + String(mesh.get_parent().name).to_lower()
		if mesh.mesh == null or not _named(called, ["landscape", "terrain"]):
			continue
		if not mesh.find_children("*", "CollisionShape3D", true, false).is_empty() or not mesh.get_parent().find_children("*", "CollisionShape3D", true, false).is_empty():
			continue
		var xf := mesh.global_transform
		var grown := xf.basis.get_scale().abs().x
		var extent := (xf * mesh.get_aabb()).size
		var grain := clampf(maxf(extent.x, extent.z) / 300.0, 2.0, 9.0)
		var world: PackedVector3Array = xf * Drone.simplify_faces(mesh.mesh.get_faces(), grain / maxf(grown, 1e-3))
		if world.is_empty():
			continue
		_solids.append(world)
		_boxes.append((xf * mesh.get_aabb()).grow(1.0))
		_wet.append(false)
	for cell in cells:
		_solids.append(cells[cell][0])
		_boxes.append(cells[cell][1])
		_wet.append(false)
	_middle = _median(centres)


var _middle := Vector3.ZERO


static func _median(points: Array[Vector3]) -> Vector3:
	if points.is_empty():
		return Vector3.ZERO
	var xs := []
	var ys := []
	var zs := []
	for p in points:
		xs.append(p.x)
		ys.append(p.y)
		zs.append(p.z)
	xs.sort()
	ys.sort()
	zs.sort()
	var m := points.size() / 2
	return Vector3(xs[m], ys[m], zs[m])


## The highest solid surface at (x, z), or NAN if there is none or it is water.
func _surface(x: float, z: float) -> float:
	var best := NAN
	var wet := false
	for i in _solids.size():
		var b := _boxes[i]
		if x < b.position.x or x > b.end.x or z < b.position.z or z > b.end.z:
			continue
		var y: float = Drone.highest_at(_solids[i], x, z)
		if not is_nan(y) and (is_nan(best) or y > best):
			best = y
			wet = _wet[i]
	return NAN if wet else best


## Up to six places to start from: level ground open to the sky, the first
## as near the middle of the scenery as there is one, the rest spread out.
func _find_spawns() -> void:
	# Rings of candidates, working outwards: first only ground near the
	# height most things stand at, then anywhere not far below it.
	for reach: float in [20.0, 150.0]:
		_ring_search(reach)
		if _spawns.size() >= 3:
			return


func _ring_search(reach: float) -> void:
	for ring in 30:
		var radius := ring * 9.0
		var count := maxi(1, int(TAU * radius / 9.0))
		for k in count:
			var a := TAU * k / count + ring * 0.7
			var x := _middle.x + radius * cos(a)
			var z := _middle.z + radius * sin(a)
			var y := _surface(x, z)
			if is_nan(y) or absf(y - _middle.y) > reach:
				continue
			var level_ground := true
			# Level underfoot, and no wall or drop within a few metres.
			for off: Vector2 in [Vector2(1.5, 0), Vector2(-1.5, 0), Vector2(0, 1.5), Vector2(0, -1.5), Vector2(5, 0), Vector2(-5, 0), Vector2(0, 5), Vector2(0, -5)]:
				var beside := _surface(x + off.x, z + off.y)
				if is_nan(beside) or absf(beside - y) > (0.35 if off.length() < 2.0 else 1.2):
					level_ground = false
					break
			if not level_ground:
				continue
			var at := Vector3(x, y + 0.15, z)
			var crowded := false
			for other: Array in _spawns:
				if (other[0] as Vector3).distance_to(at) < 30.0:
					crowded = true
			if crowded:
				continue
			# Facing the middle of things (Godot looks along -Z).
			var to := _middle - at
			var yaw := atan2(-to.x, -to.z) if Vector2(to.x, to.z).length() > 3.0 else 0.0
			_spawns.append([at, yaw])
			if _spawns.size() >= 6:
				return
