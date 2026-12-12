extends RefCounted
## The citadel's ground and its water works, added when the map loads.
##
## The ground is the shaped land of `citadel_land.gd`. The water works are
## this plan's answer to how a city of 16,000 on a rock drinks and eats:
##
## - a waterfall down the mountain's east flank to a basin at the head of
##   the saddle;
## - two open channels along the top of the saddle, either side of the tombs:
##   the canal on the sunny south edge and a narrower leat on the north edge;
## - aqueducts: a channel on top of tier 5's wall round the south of the
##   city (the canal's own level), and arcades standing on tier 3's wall,
##   south round to the keel and north as far as the race lap allows, each
##   fed by a chute down the saddle's face, with a water tower (castellum)
##   above each fountain it feeds;
## - on the saddle's south face, farm terraces outside the city wall and
##   planted ledges inside it; on its shaded north face, four glasshouses
##   stepped up over mushroom vaults.
##
## Stonework is solid for the drone exactly as drawn; water and plants are not.

const STEP := 35.56
## Top of the saddle and half its width, m.
const SADDLE := 152.0
const SADDLE_HALF := 60.0
## Where the mountain's face meets the saddle top.
const FACE_X := -760.0
## Water stands this far above the bed of a channel, and banks this far.
const WATER_DEPTH := 0.6
const BANK_HEIGHT := 0.9
## Where the two arcades on tier 3's wall and their chutes leave the saddle.
const CHUTE_X := -327.0
const MOUNTAIN_CENTRE_X := -2300.0
const MOUNTAIN_RADIUS := 1750.0
const MOUNTAIN_HEIGHT := 2300.0

var map: Node3D
var land: RefCounted
var root: Node3D

var _stone: SurfaceTool
var _rough: SurfaceTool
var _water: SurfaceTool
var _falls: SurfaceTool
var _glass: SurfaceTool
var _dark: SurfaceTool
var _beds: Array[SurfaceTool] = []
var _trees: Array[Transform3D] = []
var _tree_tints: Array[Color] = []
var _rng := RandomNumberGenerator.new()


func build(to: Node3D) -> void:
	map = to
	land = map.call("_shaped_land")
	_rng.seed = 11
	root = Node3D.new()
	root.name = "Waterworks"
	map.add_child(root)
	_build_ground()

	_stone = _begin()
	_rough = _begin()
	_water = _begin()
	_falls = _begin()
	_glass = _begin()
	_dark = _begin()
	for k in 3:
		_beds.append(_begin())
	_build_waterfall()
	_build_header_tank()
	_build_court_fountain()
	_build_canals()
	_build_rampart_channel()
	_build_arcade(-169.45, -2.4, [-155.0, -118.0, -72.0, -35.0], "south")
	_build_arcade(169.45, 120.0, [155.0], "north")
	_build_terraces()
	_build_ledges()
	_build_glasshouses()
	_finish()


# --- Ground and water on the plain -------------------------------------------

## The shaped land takes the place of the greybox's flat sheet of ground,
## and the river and streams, now with banks, get water that runs.
func _build_ground() -> void:
	var model := map.get_node("Model")
	var flat := model.find_child("ground", true, false) as MeshInstance3D
	if flat:
		flat.visible = false
		flat.add_to_group("no_collision")
	var ground := Node3D.new()
	ground.name = "Ground"
	root.add_child(ground)
	land.build_ground(ground, map.call("_field_mat", Color(0.17, 0.20, 0.085), 0.0, 0.0))
	var river := model.find_child("water", true, false) as MeshInstance3D
	if river:
		var mat := (river.material_override as ShaderMaterial).duplicate() as ShaderMaterial
		mat.set_shader_parameter("flow", Vector2(-0.25, 0.5))
		river.material_override = mat
	var rills := model.find_child("flat_rills", true, false) as MeshInstance3D
	if rills:
		var mat := (rills.material_override as ShaderMaterial).duplicate() as ShaderMaterial
		mat.set_shader_parameter("flow", Vector2(0.9, 0.0))
		mat.set_shader_parameter("shallow", Color(0.10, 0.24, 0.24))
		rills.material_override = mat


# --- Helpers -----------------------------------------------------------------

func _begin() -> SurfaceTool:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	return st


## A point on a ring round the city: `bearing` in degrees from east,
## positive to the north, as in the design brief.
static func _on_ring(bearing: float, radius: float, y: float) -> Vector3:
	var b := deg_to_rad(bearing)
	return Vector3(radius * cos(b), y, -radius * sin(b))


## A four-cornered face, seen from the side `out` points to.
func _quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, out: Vector3) -> void:
	var n := (c - a).cross(b - a)
	if n.dot(out) < 0.0:
		var swap := b
		b = d
		d = swap
		n = -n
	st.set_normal(n.normalized())
	for v: Vector3 in [a, b, c, a, c, d]:
		st.add_vertex(v)


## The same with UVs in metres: `along` and `up` are the face's own axes.
func _quad_uv(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, out: Vector3, along: Vector3, up: Vector3) -> void:
	var n := (c - a).cross(b - a)
	if n.dot(out) < 0.0:
		var swap := b
		b = d
		d = swap
		n = -n
	st.set_normal(n.normalized())
	for v: Vector3 in [a, b, c, a, c, d]:
		st.set_uv(Vector2(v.dot(along), v.dot(up)))
		st.add_vertex(v)


## A solid with four corners below (`low`, in order round it) and four above.
func _solid(st: SurfaceTool, low: Array, high: Array) -> void:
	var middle := Vector3.ZERO
	for p: Vector3 in low + high:
		middle += p / 8.0
	_quad(st, low[0], low[1], low[2], low[3], Vector3.DOWN)
	_quad(st, high[0], high[1], high[2], high[3], Vector3.UP)
	for k in 4:
		var j := (k + 1) % 4
		_quad(st, low[k], low[j], high[j], high[k], (low[k] + low[j] + high[j] + high[k]) * 0.25 - middle)


## A box with its sides along the axes.
func _box(st: SurfaceTool, lo: Vector3, hi: Vector3) -> void:
	_solid(st, [Vector3(lo.x, lo.y, lo.z), Vector3(hi.x, lo.y, lo.z), Vector3(hi.x, lo.y, hi.z), Vector3(lo.x, lo.y, hi.z)],
			[Vector3(lo.x, hi.y, lo.z), Vector3(hi.x, hi.y, lo.z), Vector3(hi.x, hi.y, hi.z), Vector3(lo.x, hi.y, hi.z)])


## A box standing on `foot` (the middle of its base), `along` its length.
func _block(st: SurfaceTool, foot: Vector3, along: Vector3, half_long: float, half_wide: float, height: float) -> void:
	var a := along * half_long
	var b := Vector3(-along.z, 0.0, along.x) * half_wide
	var up := Vector3(0.0, height, 0.0)
	var low := [foot - a - b, foot + a - b, foot + a + b, foot - a + b]
	_solid(st, low, [low[0] + up, low[1] + up, low[2] + up, low[3] + up])


## A bar bent round the city's centre: radii r0..r1, heights y0..y1, from
## bearing b0 to b1.
func _ring_bar(st: SurfaceTool, r0: float, r1: float, y0: float, y1: float, b0: float, b1: float) -> void:
	var pieces := maxi(1, ceili(absf(b1 - b0) / 1.5))
	for k in pieces:
		var a := lerpf(b0, b1, float(k) / pieces)
		var b := lerpf(b0, b1, float(k + 1) / pieces)
		_solid(st, [_on_ring(a, r0, y0), _on_ring(a, r1, y0), _on_ring(b, r1, y0), _on_ring(b, r0, y0)],
				[_on_ring(a, r0, y1), _on_ring(a, r1, y1), _on_ring(b, r1, y1), _on_ring(b, r0, y1)])


## A level strip of water between two radii.
func _ring_water(r0: float, r1: float, y: float, b0: float, b1: float) -> void:
	var pieces := maxi(1, ceili(absf(b1 - b0) / 1.5))
	for k in pieces:
		var a := lerpf(b0, b1, float(k) / pieces)
		var b := lerpf(b0, b1, float(k + 1) / pieces)
		_quad(_water, _on_ring(a, r0, y), _on_ring(a, r1, y), _on_ring(b, r1, y), _on_ring(b, r0, y), Vector3.UP)


## Falling water along `path` (downstream), `width` wide, `across` being the
## level direction across it. `turn_down` > 0 turns its edges under by that
## much, for water lying on rough ground.
func _fall(path: PackedVector3Array, widths: PackedFloat32Array, across: Vector3, turn_down := 0.0, facing := Vector3.UP) -> void:
	var run := 0.0
	for k in path.size() - 1:
		var a := path[k]
		var b := path[k + 1]
		var length := a.distance_to(b)
		var wa := across * widths[k] * 0.5
		var wb := across * widths[k + 1] * 0.5
		var out := (b - a).cross(across)
		if out.dot(facing) < 0.0:
			out = -out
		var strips := [[-1.0, 1.0, 0.0, 1.0, 0.0, 0.0]]
		if turn_down > 0.0:
			strips = [[-1.0, 1.0, 0.0, 1.0, 0.0, 0.0], [-1.25, -1.0, 0.0, 0.0, turn_down, 0.0], [1.0, 1.25, 1.0, 1.0, 0.0, turn_down]]
		for s: Array in strips:
			var down0 := Vector3(0.0, -s[4], 0.0)
			var down1 := Vector3(0.0, -s[5], 0.0)
			var corners: Array[Vector3] = [a + wa * s[0] + down0, a + wa * s[1] + down1, b + wb * s[1] + down1, b + wb * s[0] + down0]
			var uvs: Array[Vector2] = [Vector2(s[2], run), Vector2(s[3], run), Vector2(s[3], run + length), Vector2(s[2], run + length)]
			var n := (corners[2] - corners[0]).cross(corners[1] - corners[0])
			var order := [0, 1, 2, 0, 2, 3] if n.dot(out) >= 0.0 else [0, 2, 1, 0, 3, 2]
			_falls.set_normal(out.normalized())
			for i: int in order:
				_falls.set_uv(uvs[i])
				_falls.add_vertex(corners[i])
		run += length


## Height of the mountain's surface on its east flank, above the saddle:
## the part `_mountain_point` in citadel.gd keeps as the greybox shaped it.
static func _mountain_y(x: float, z: float) -> float:
	var a := atan2(-z, x - MOUNTAIN_CENTRE_X)
	var back := (1.0 - cos(a)) * 0.5
	var edge := MOUNTAIN_RADIUS * (1.0 + back * (0.25 + 0.08 * sin(4.0 * a)))
	var t := Vector2(x - MOUNTAIN_CENTRE_X, z).length() / edge
	if t >= 1.0:
		return -1.3
	var ring := t * 26.0
	return MOUNTAIN_HEIGHT * pow(1.0 - t, 1.3) * (1.0 + 0.10 * sin(7.0 * a + ring * 0.9) + 0.05 * sin(13.0 * a - ring * 1.7)) - 1.3


func _add(st: SurfaceTool, name: String, material: Material, solid: bool, shadows := true) -> MeshInstance3D:
	var mesh := st.commit()
	if mesh == null or mesh.get_surface_count() == 0:
		return null
	var node := MeshInstance3D.new()
	node.name = name
	node.mesh = mesh
	node.material_override = material
	if not solid:
		node.add_to_group("no_collision")
	if not shadows:
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(node)
	return node


func _finish() -> void:
	var white := Color(0.90, 0.89, 0.85)
	_add(_stone, "Stonework", map.call("_stone_mat", white, Color(0.66, 0.65, 0.62), Vector2(1.6, 0.8), 1.2), true)
	_add(_rough, "Terrace_walls", map.call("_stone_mat", Color(0.72, 0.69, 0.62), Color(0.50, 0.47, 0.40), Vector2(1.2, 0.6), 1.0, 0.12), true)

	var water := ShaderMaterial.new()
	water.shader = preload("res://maps/shaders/water.gdshader")
	water.set_shader_parameter("ripples", map.call("_noise_texture", 0.05, true))
	water.set_shader_parameter("shoreline", false)
	water.set_shader_parameter("shallow", Color(0.10, 0.22, 0.20))
	water.set_shader_parameter("deep", Color(0.03, 0.09, 0.09))
	water.set_shader_parameter("flow", Vector2(0.8, 0.0))
	_add(_water, "Channel_water", water, false, false)

	var falls := ShaderMaterial.new()
	falls.shader = preload("res://maps/shaders/cascade.gdshader")
	falls.set_shader_parameter("noise_tex", map.get("_noise_tex"))
	_add(_falls, "Falling_water", falls, false, false)

	var glass := ShaderMaterial.new()
	glass.shader = preload("res://maps/shaders/glass.gdshader")
	glass.set_shader_parameter("noise_tex", map.get("_noise_tex"))
	_add(_glass, "Glasshouses", glass, true)

	var dark := StandardMaterial3D.new()
	dark.albedo_color = Color(0.05, 0.045, 0.04)
	dark.roughness = 1.0
	_add(_dark, "Vault_doors", dark, false, false)

	# Terrace beds: vegetables in rows, salad greens, and grass under fruit trees.
	var crops := [[Color(0.10, 0.27, 0.06), 1.2, 0.55], [Color(0.20, 0.33, 0.08), 0.7, 0.35], [Color(0.10, 0.18, 0.05), 0.0, 0.0]]
	for k in 3:
		_add(_beds[k], "Terrace_beds_%d" % k, map.call("_field_mat", crops[k][0], crops[k][1], crops[k][2]), false, false)

	if not _trees.is_empty():
		var crown := SphereMesh.new()
		crown.radius = 0.5
		crown.height = 0.9
		crown.radial_segments = 7
		crown.rings = 4
		var leaf := StandardMaterial3D.new()
		leaf.vertex_color_use_as_albedo = true
		leaf.roughness = 1.0
		crown.material = leaf
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.mesh = crown
		mm.instance_count = _trees.size()
		for i in _trees.size():
			mm.set_instance_transform(i, _trees[i])
			mm.set_instance_color(i, _tree_tints[i])
		var inst := MultiMeshInstance3D.new()
		inst.name = "Terrace_trees"
		inst.multimesh = mm
		inst.visibility_range_end = 2500.0
		inst.add_to_group("no_collision")
		root.add_child(inst)


# --- Waterfall ---------------------------------------------------------------

## A stream from high on the mountain: down the steep upper face, across a
## shelf where it pools, and down the last 150 m to the basin on the saddle.
func _build_waterfall() -> void:
	var path := PackedVector3Array()
	var widths := PackedFloat32Array()
	var x := -1128.0
	while x < FACE_X:
		var sway := 7.0 * sin((x + 760.0) / 41.0) * clampf((FACE_X - x) / 80.0, 0.0, 1.0)
		path.append(Vector3(x, _mountain_y(x, sway) + 0.45, sway))
		# Narrow at the spring, wide where it pools on the shelf.
		widths.append(lerpf(4.0, 13.0, smoothstep(-1128.0, -900.0, x)) + 10.0 * exp(-pow((x + 938.0) / 16.0, 2.0)))
		x += 2.5
	path.append(Vector3(FACE_X + 0.6, SADDLE + WATER_DEPTH + 0.05, 0.0))
	widths.append(13.0)
	_fall(path, widths, Vector3(0.0, 0.0, 1.0), 1.6)


## The header tank for tiers 6 and 7, on the mountain north of the stream,
## and the leat that fills it from higher up the stream. The greybox has it
## as a bare block that the mountain's real surface leaves partly in the air.
func _build_header_tank() -> void:
	const AT := Vector2(-840.0, -50.0)
	const HALF := Vector2(8.0, 6.0)
	for block: MeshInstance3D in map.get_node("Model").find_children("W-HEADER*", "MeshInstance3D", true, false):
		block.visible = false
		block.add_to_group("no_collision")
	var low := INF
	var high := -INF
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			var y := _mountain_y(AT.x + sx * HALF.x, AT.y + sz * HALF.y)
			low = minf(low, y)
			high = maxf(high, y)
	var top := high + 3.0
	_castellum(Vector3(AT.x, low - 2.0, AT.y), Vector3(1.0, 0.0, 0.0), HALF.x, HALF.y, top - low + 2.0)
	# The leat: a walled trough from the stream to the tank's uphill end,
	# falling gently, on a wall where the ground drops away under it.
	var from_x := AT.x - 8.0
	var from := Vector3.ZERO
	while from_x > -1100.0:
		var sway := 7.0 * sin((from_x + 760.0) / 41.0)
		from = Vector3(from_x, _mountain_y(from_x, sway) + 0.2, sway - 4.0)
		if from.y > top + 3.0:
			break
		from_x -= 2.0
	var to := Vector3(AT.x - HALF.x + 1.0, top - 0.6, AT.y + HALF.y)
	var pieces := maxi(1, ceili(from.distance_to(to) / 4.0))
	var dir := (to - from).normalized()
	var side := Vector3(-dir.z, 0.0, dir.x).normalized()
	var path := PackedVector3Array()
	var widths := PackedFloat32Array()
	for k in pieces:
		var a := from.lerp(to, float(k) / pieces)
		var b := from.lerp(to, float(k + 1) / pieces)
		var foot := minf(_mountain_y(a.x, a.z), _mountain_y(b.x, b.z)) - 1.5
		for s: float in [-1.0, 1.0]:
			var a0: Vector3 = a + side * s * 0.6
			var a1: Vector3 = a + side * s * 1.1
			var b0: Vector3 = b + side * s * 0.6
			var b1: Vector3 = b + side * s * 1.1
			_solid(_stone, [Vector3(a0.x, foot, a0.z), Vector3(a1.x, foot, a1.z), Vector3(b1.x, foot, b1.z), Vector3(b0.x, foot, b0.z)],
					[a0 + Vector3(0.0, 0.45, 0.0), a1 + Vector3(0.0, 0.45, 0.0), b1 + Vector3(0.0, 0.45, 0.0), b0 + Vector3(0.0, 0.45, 0.0)])
		var l: Vector3 = a - side * 0.6
		var r: Vector3 = a + side * 0.6
		var l2: Vector3 = b - side * 0.6
		var r2: Vector3 = b + side * 0.6
		_solid(_stone, [Vector3(l.x, foot, l.z), Vector3(r.x, foot, r.z), Vector3(r2.x, foot, r2.z), Vector3(l2.x, foot, l2.z)],
				[l - Vector3(0.0, 0.3, 0.0), r - Vector3(0.0, 0.3, 0.0), r2 - Vector3(0.0, 0.3, 0.0), l2 - Vector3(0.0, 0.3, 0.0)])
		path.append(a + Vector3(0.0, 0.1, 0.0))
		widths.append(1.2)
	path.append(to + Vector3(0.0, 0.1, 0.0))
	widths.append(1.2)
	_fall(path, widths, side)


## The fountain of the citadel's court, and the bed the white tree stands in
## (the tree itself is planted by citadel_plants.gd, at WHITE_TREE). The
## greybox has both as a post with a ball on it.
const COURT_FOUNTAIN := Vector3(32.0, STEP * 6.0, 0.0)
const WHITE_TREE := Vector3(23.0, STEP * 6.0, 0.0)

func _build_court_fountain() -> void:
	for block: MeshInstance3D in map.get_node("Model").find_children("T7-FOUNTAIN*", "MeshInstance3D", true, false):
		block.visible = false
		block.add_to_group("no_collision")
	# An eight-sided basin with a pillar and a bowl; a round kerb for the tree.
	for ring: Array in [[COURT_FOUNTAIN, 3.2, 3.7, 0.75], [WHITE_TREE, 2.2, 2.6, 0.45]]:
		var c: Vector3 = ring[0]
		for k in 8:
			var a0 := TAU * (k - 0.5) / 8.0
			var a1 := TAU * (k + 0.5) / 8.0
			var d0 := Vector3(cos(a0), 0.0, sin(a0))
			var d1 := Vector3(cos(a1), 0.0, sin(a1))
			var up := Vector3(0.0, ring[3], 0.0)
			_solid(_stone, [c + d0 * ring[1], c + d0 * ring[2], c + d1 * ring[2], c + d1 * ring[1]],
					[c + d0 * ring[1] + up, c + d0 * ring[2] + up, c + d1 * ring[2] + up, c + d1 * ring[1] + up])
			if c == COURT_FOUNTAIN:
				_quad(_water, c + up * 0.8, c + d0 * ring[1] + up * 0.8, c + d1 * ring[1] + up * 0.8, c + up * 0.8, Vector3.UP)
			else:
				_beds[2].set_color(Color(0.5, 0.5, 0.0))
				_quad(_beds[2], c + up * 0.9, c + d0 * ring[1] + up * 0.9, c + d1 * ring[1] + up * 0.9, c + up * 0.9, Vector3.UP)
	_block(_stone, COURT_FOUNTAIN, Vector3(1.0, 0.0, 0.0), 0.35, 0.35, 2.3)
	_block(_stone, COURT_FOUNTAIN + Vector3(0.0, 2.3, 0.0), Vector3(1.0, 0.0, 0.0), 0.9, 0.9, 0.25)
	# Water spilling from the bowl on four sides.
	for k in 4:
		var d := Vector3(1.0, 0.0, 0.0).rotated(Vector3.UP, k * PI * 0.5)
		var lip := COURT_FOUNTAIN + d * 0.92 + Vector3(0.0, 2.5, 0.0)
		_fall(PackedVector3Array([lip, lip + d * 0.12 - Vector3(0.0, 0.9, 0.0), lip + d * 0.18 - Vector3(0.0, 1.9, 0.0)]),
				PackedFloat32Array([0.22, 0.2, 0.18]), Vector3(-d.z, 0.0, d.x), 0.0, d)


# --- Channels on the saddle --------------------------------------------------

## Open channels on top of the saddle, cut as rectangles [x0, x1, z0, z1] of
## water: the basin under the waterfall, a channel across the head of the
## saddle behind the House of the Kings, the canal along the south edge to
## a basin by the city, the leat along the north edge, and sluices out to the
## edge wherever water leaves: to the aqueducts, the terraces, the glasshouses.
func _build_canals() -> void:
	var edge := SADDLE_HALF + 0.3
	var pools: Array[Rect2] = []
	var cuts := [
		[FACE_X + 0.5, -744.0, -13.0, 13.0],
		[-752.0, -748.0, 13.0, 50.0], [-752.0, -748.0, -51.5, -13.0],
		[-748.0, -214.0, 42.0, 50.0],
		[-214.0, -196.0, 40.0, 54.0],
		[-199.4, -197.4, 54.0, edge],
		[CHUTE_X - 1.5, CHUTE_X + 1.5, 50.0, edge],
		[-748.0, CHUTE_X + 1.5, -51.5, -48.5],
		[CHUTE_X - 1.5, CHUTE_X + 1.5, -edge, -51.5],
	]
	for x: float in TERRACE_CHUTES:
		cuts.append([x - 0.8, x + 0.8, 50.0, edge])
	cuts.append([GLASS_CHUTE - 0.8, GLASS_CHUTE + 0.8, -edge, -51.5])
	for c: Array in cuts:
		pools.append(Rect2(c[0], c[2], c[1] - c[0], c[3] - c[2]))
	var top := SADDLE + BANK_HEIGHT
	var level := SADDLE + WATER_DEPTH
	const BANK := 0.9
	for pool in pools:
		_quad(_water, Vector3(pool.position.x, level, pool.position.y), Vector3(pool.end.x, level, pool.position.y),
				Vector3(pool.end.x, level, pool.end.y), Vector3(pool.position.x, level, pool.end.y), Vector3.UP)
		# A bank along each side, except where another stretch of water joins.
		for side in 4:
			var along_x := side < 2
			var at: float = [pool.position.y, pool.end.y, pool.position.x, pool.end.x][side]
			var outward: float = [-1.0, 1.0, -1.0, 1.0][side]
			var from := pool.position.x if along_x else pool.position.y
			var to := pool.end.x if along_x else pool.end.y
			if along_x and absf(at) > SADDLE_HALF:
				# Open at the saddle's edge, where the water goes over.
				continue
			var open: Array[Vector2] = []
			for other in pools:
				if other == pool:
					continue
				var o_near: float = [other.end.y, other.position.y, other.end.x, other.position.x][side]
				if absf(o_near - at) > 0.01:
					continue
				var o_from := other.position.x if along_x else other.position.y
				var o_to := other.end.x if along_x else other.end.y
				if o_to > from and o_from < to:
					open.append(Vector2(maxf(o_from, from), minf(o_to, to)))
			open.sort_custom(func(p: Vector2, q: Vector2) -> bool: return p.x < q.x)
			# Banks run on round an outer corner, but not into other water
			# or out over the saddle's edge.
			var ends: Array[float] = [from, to]
			for e in 2:
				var beyond: float = ends[e] + (BANK * 0.5 if e == 1 else -BANK * 0.5)
				var beside := at + outward * BANK * 0.5
				var spot := Vector2(beyond, beside) if along_x else Vector2(beside, beyond)
				var free := absf(spot.y) < SADDLE_HALF
				for other in pools:
					if other.has_point(spot):
						free = false
				if free:
					ends[e] += BANK if e == 1 else -BANK
			var start: float = ends[0]
			open.append(Vector2(ends[1], ends[1]))
			for gap in open:
				var stop := gap.x
				if stop - start > 0.05:
					var lo := Vector2(start, at + (0.0 if outward > 0.0 else -BANK))
					var hi := Vector2(stop, at + (BANK if outward > 0.0 else 0.0))
					if along_x:
						_box(_stone, Vector3(lo.x, SADDLE - 0.2, lo.y), Vector3(hi.x, top, hi.y))
					else:
						_box(_stone, Vector3(lo.y, SADDLE - 0.2, lo.x), Vector3(hi.y, top, hi.x))
				start = gap.y
	# Slab bridges over the canal and the leat, on the way to the edge.
	for x: float in [-700.0, -592.0, -484.0, -376.0, -268.0]:
		_box(_stone, Vector3(x - 1.5, top - 0.05, 41.0), Vector3(x + 1.5, top + 0.3, 51.0))
		_box(_stone, Vector3(x - 1.5, top - 0.05, -52.5), Vector3(x + 1.5, top + 0.3, -47.5))
	# The greybox's cased pipe lay where the leat now runs.
	for pipe: MeshInstance3D in map.get_node("Model").find_children("W-SIPHON*", "MeshInstance3D", true, false):
		pipe.visible = false
		pipe.add_to_group("no_collision")


# --- Aqueducts ---------------------------------------------------------------

## A stone water tower: a block with a low pyramid roof.
func _castellum(foot: Vector3, along: Vector3, half_long: float, half_wide: float, height: float) -> void:
	_block(_stone, foot, along, half_long, half_wide, height)
	var a := along * (half_long + 0.3)
	var b := Vector3(-along.z, 0.0, along.x) * (half_wide + 0.3)
	var eave := foot + Vector3(0.0, height, 0.0)
	var tip := eave + Vector3(0.0, minf(half_long, half_wide) * 0.8, 0.0)
	var corners := [eave - a - b, eave + a - b, eave + a + b, eave - a + b]
	for k in 4:
		var p: Vector3 = corners[k]
		var q: Vector3 = corners[(k + 1) % 4]
		var n := (tip - p).cross(q - p)
		if n.y < 0.0:
			n = -n
			var swap := p
			p = q
			q = swap
		_stone.set_normal(n.normalized())
		for v: Vector3 in [p, tip, q]:
			_stone.add_vertex(v)
	_quad(_stone, corners[0], corners[1], corners[2], corners[3], Vector3.DOWN)


## The channel on top of tier 5's wall, at the canal's own level: from the
## basin at the saddle's east end round the south of the city to the keel.
## A sluice house stands above each fountain it feeds.
func _build_rampart_channel() -> void:
	var wall_top := STEP * 4.0 + 10.0
	const INNER := 206.5
	const OUTER := 208.3
	var from := -180.0 + rad_to_deg(asin((SADDLE_HALF + 0.3) / 207.4))
	var to := -8.0
	_ring_bar(_stone, INNER - 0.4, INNER, wall_top - 0.1, wall_top + 0.85, from, to)
	_ring_bar(_stone, OUTER, OUTER + 0.4, wall_top - 0.1, wall_top + 0.85, from, to)
	_ring_water(INNER, OUTER, wall_top + 0.55, from, to)
	for bearing: float in [-140.0, -95.0, -82.0, -40.0, to + 1.0]:
		var b := deg_to_rad(bearing)
		_castellum(_on_ring(bearing, 207.4, wall_top), Vector3(sin(b), 0.0, cos(b)), 2.2, 1.7, 3.4)


## An arcade standing on tier 3's wall, carrying a channel 8 m above it from
## the saddle (bearing `from`) to bearing `to`, with a water tower at each of
## `towers`. The water comes down the saddle's face in a chute.
func _build_arcade(from: float, to: float, towers: Array, side: String) -> void:
	var wall_top := STEP * 2.0 + 10.0
	const RADIUS := 332.7
	const HALF := 1.1
	const SPAN := 7.0
	const PIER := 1.8
	const SPRING := 4.0
	const DECK := 7.2
	const KERB := 8.6
	var level := wall_top + 8.3
	var count := maxi(1, roundi(absf(to - from) * PI / 180.0 * RADIUS / SPAN))
	var arch := (RADIUS * deg_to_rad(absf(to - from)) / count - PIER) * 0.5
	for k in count + 1:
		var bearing := lerpf(from, to, float(k) / count)
		var b := deg_to_rad(bearing)
		var tangent := Vector3(-sin(b), 0.0, -cos(b)) * signf(to - from)
		var radial := Vector3(cos(b), 0.0, -sin(b))
		var p := _on_ring(bearing, RADIUS, wall_top)
		_block(_stone, p - Vector3(0.0, 0.1, 0.0), tangent, PIER * 0.5, HALF, DECK + 0.1)
		if k == count:
			break
		var q := _on_ring(lerpf(from, to, float(k + 1) / count), RADIUS, wall_top)
		var along := (q - p).normalized()
		var length := p.distance_to(q)
		var mid := (p + q) * 0.5
		# The wall above the arch, each face a fan from the arch up to the deck.
		const STEPS := 8
		for i in STEPS:
			var f0 := PI * i / STEPS
			var f1 := PI * (i + 1) / STEPS
			var a0 := mid - along * arch * cos(f0) + Vector3(0.0, SPRING + arch * sin(f0), 0.0)
			var a1 := mid - along * arch * cos(f1) + Vector3(0.0, SPRING + arch * sin(f1), 0.0)
			var t0 := Vector3(a0.x, wall_top + DECK, a0.z)
			var t1 := Vector3(a1.x, wall_top + DECK, a1.z)
			for face: float in [-1.0, 1.0]:
				var off := radial * HALF * face
				_quad(_stone, a0 + off, a1 + off, t1 + off, t0 + off, radial * face)
			# The underside of the arch.
			_quad(_stone, a0 - radial * HALF, a1 - radial * HALF, a1 + radial * HALF, a0 + radial * HALF, mid + Vector3(0.0, SPRING, 0.0) - (a0 + a1) * 0.5)
		# The deck: a slab, two kerbs and the water between them.
		var deck := mid + Vector3(0.0, DECK, 0.0)
		_block(_stone, deck, along, length * 0.5 + 0.02, HALF + 0.25, 0.5)
		for face: float in [-1.0, 1.0]:
			_block(_stone, deck + radial * face * (HALF - 0.05) + Vector3(0.0, 0.5, 0.0), along, length * 0.5 + 0.02, 0.2, KERB - DECK - 0.5)
	_ring_water(RADIUS - HALF + 0.1, RADIUS + HALF - 0.1, level, from, to)
	for bearing: float in towers + [to]:
		var b := deg_to_rad(bearing)
		_castellum(_on_ring(bearing, RADIUS, wall_top), Vector3(-sin(b), 0.0, -cos(b)), 2.6, 1.9, KERB + 2.6)
	# The chute: a stone rib on the saddle's face, water running down its
	# front into a tank at the head of the arcade.
	var s := 1.0 if side == "south" else -1.0
	var face_z := s * SADDLE_HALF
	_box(_stone, Vector3(CHUTE_X - 2.3, wall_top, minf(face_z, face_z + s * 1.4)), Vector3(CHUTE_X + 2.3, SADDLE + BANK_HEIGHT, maxf(face_z, face_z + s * 1.4)))
	_box(_stone, Vector3(CHUTE_X - 3.2, wall_top - 0.1, minf(face_z, face_z + s * 3.6)), Vector3(CHUTE_X + 3.2, level - 0.4, maxf(face_z, face_z + s * 3.6)))
	for rim: Array in [[-3.2, -2.8, 0.0, 3.6], [2.8, 3.2, 0.0, 3.6], [-3.2, 3.2, 3.2, 3.6]]:
		_box(_stone, Vector3(CHUTE_X + rim[0], level - 0.4, minf(face_z + s * rim[2], face_z + s * rim[3])),
				Vector3(CHUTE_X + rim[1], level + 0.3, maxf(face_z + s * rim[2], face_z + s * rim[3])))
	_quad(_water, Vector3(CHUTE_X - 2.8, level, face_z + s * 1.4), Vector3(CHUTE_X + 2.8, level, face_z + s * 1.4),
			Vector3(CHUTE_X + 2.8, level, face_z + s * 3.2), Vector3(CHUTE_X - 2.8, level, face_z + s * 3.2), Vector3.UP)
	_fall(PackedVector3Array([Vector3(CHUTE_X, SADDLE + WATER_DEPTH, face_z - s * 0.5), Vector3(CHUTE_X, SADDLE + WATER_DEPTH, face_z + s * 1.5),
			Vector3(CHUTE_X, level, face_z + s * 1.5)]), PackedFloat32Array([3.0, 3.0, 3.0]), Vector3(1.0, 0.0, 0.0), 0.0, Vector3(0.0, 0.3, s))


# --- Terraces, ledges, glasshouses -------------------------------------------

## Farm terraces on the saddle's south face, outside the city wall: each
## TERRACE_RISE lower and TERRACE_TREAD farther out than the one above, from
## the city wall west until the mountain's slope swallows them.
const TERRACE_EAST := -478.0
const TERRACE_WEST := -776.0
const TERRACE_RISE := 6.0
const TERRACE_TREAD := 7.0
const TERRACE_COUNT := 25
## Where water steps down the terraces from the canal.
const TERRACE_CHUTES := [-500.0, -590.0, -670.0]
## Where a chute drops from the leat to the glasshouses.
const GLASS_CHUTE := -492.0


func _build_terraces() -> void:
	for k in range(1, TERRACE_COUNT + 1):
		var top := SADDLE - TERRACE_RISE * k
		var z0 := SADDLE_HALF + TERRACE_TREAD * (k - 1)
		var z1 := z0 + TERRACE_TREAD
		# The wall holding the terrace up, with a low coping along its edge.
		_box(_rough, Vector3(TERRACE_WEST, -0.3, SADDLE_HALF - 0.1), Vector3(TERRACE_EAST, top, z1))
		_box(_rough, Vector3(TERRACE_WEST, top, z1 - 0.5), Vector3(TERRACE_EAST, top + 0.45, z1))
		# Beds along it, a different crop every so often.
		var x := TERRACE_EAST - 1.0
		while x > TERRACE_WEST + 12.0:
			var length := _rng.randf_range(16.0, 34.0)
			var x1 := maxf(x - length, TERRACE_WEST + 1.0)
			var crop := _rng.randi() % 3
			var mid := (x + x1) * 0.5
			var near_chute := false
			for c: float in TERRACE_CHUTES:
				if c > x1 - 1.5 and c < x + 1.5:
					near_chute = true
			if _mountain_y(mid, (z0 + z1) * 0.5) < top + 1.0 and not near_chute:
				var bed := _beds[crop]
				bed.set_color(Color(_rng.randf(), 0.5, 0.0))
				_quad(bed, Vector3(x1, top + 0.05, z0 + 0.5), Vector3(x, top + 0.05, z0 + 0.5), Vector3(x, top + 0.05, z1 - 0.8), Vector3(x1, top + 0.05, z1 - 0.8), Vector3.UP)
				if _rng.randf() < 0.6:
					# Squash, beans and vines hanging over the wall below.
					var hang := _rng.randf_range(1.0, 2.6)
					var green := _beds[1]
					green.set_color(Color(_rng.randf(), 0.5, 0.0))
					_quad(green, Vector3(x1, top + 0.3, z1 + 0.06), Vector3(x, top + 0.3, z1 + 0.06), Vector3(x, top + 0.3 - hang, z1 + 0.06), Vector3(x1, top + 0.3 - hang, z1 + 0.06), Vector3(0.0, 0.0, 1.0))
				if crop == 2:
					# Fruit trees, trained low.
					var tx := x - 2.0
					while tx > x1 + 2.0:
						var size := _rng.randf_range(2.6, 3.6)
						_trees.append(Transform3D(Basis.from_scale(Vector3(size, size * 0.9, size)), Vector3(tx, top + size * 0.55, (z0 + z1) * 0.5 - 0.2 + _rng.randf_range(-0.5, 0.5))))
						_tree_tints.append(Color(0.05, 0.12, 0.03).lerp(Color(0.12, 0.20, 0.05), _rng.randf()))
						tx -= _rng.randf_range(3.6, 4.6)
			x = x1 - 1.2
	# Water steps down from the canal: over each wall and across each terrace.
	for x: float in TERRACE_CHUTES:
		var path := PackedVector3Array([Vector3(x, SADDLE + WATER_DEPTH, SADDLE_HALF - 0.5)])
		for k in TERRACE_COUNT + 1:
			var z := SADDLE_HALF + TERRACE_TREAD * k + 0.12
			var below := maxf(SADDLE - TERRACE_RISE * (k + 1), -0.3) + 0.08
			path.append(Vector3(x, path[path.size() - 1].y, z))
			if _mountain_y(x, z) > below + TERRACE_RISE:
				break
			path.append(Vector3(x, below, z))
		var widths := PackedFloat32Array()
		widths.resize(path.size())
		widths.fill(1.3)
		_fall(path, widths, Vector3(1.0, 0.0, 0.0), 0.0, Vector3(0.0, 0.3, 1.0))


## Inside the city the saddle's south face rises straight from each tier's
## floor. Planted ledges run along it there, every 8 m up: too narrow to
## reach the houses or shade the streets.
func _build_ledges() -> void:
	# [from x, to x, floor] for the stretch of face above tiers 1 to 4.
	var stretches := [[-455.0, -401.0, 0.0], [-390.5, -336.0, STEP], [-323.0, -273.0, STEP * 2.0], [-260.5, -211.0, STEP * 3.0]]
	for s: Array in stretches:
		var y: float = s[2] + 9.0
		while y < SADDLE - 5.0:
			_box(_rough, Vector3(s[0], y - 1.1, SADDLE_HALF - 0.1), Vector3(s[1], y, SADDLE_HALF + 3.0))
			_box(_rough, Vector3(s[0], y, SADDLE_HALF + 2.6), Vector3(s[1], y + 0.4, SADDLE_HALF + 3.0))
			var bed := _beds[_rng.randi() % 2]
			bed.set_color(Color(_rng.randf(), 0.5, 0.0))
			_quad(bed, Vector3(s[0] + 0.3, y + 0.05, SADDLE_HALF + 0.1), Vector3(s[1] - 0.3, y + 0.05, SADDLE_HALF + 0.1),
					Vector3(s[1] - 0.3, y + 0.05, SADDLE_HALF + 2.6), Vector3(s[0] + 0.3, y + 0.05, SADDLE_HALF + 2.6), Vector3.UP)
			y += 8.0


## On the shaded north face, outside the city wall: four glasshouses, each
## standing on the vault below and leaning on the one above, with mushroom
## cellars in the vaults. A chute from the leat waters them.
func _build_glasshouses() -> void:
	const EAST := -478.0
	const WEST := -612.0
	const DEPTH := 15.0
	const VAULT := 22.0
	const FRONT := 5.0
	const BACK := 19.0
	const HOUSES := 4
	var north := -SADDLE_HALF
	for k in HOUSES:
		var floor := 6.0 + VAULT * k
		var z_front := north - DEPTH * (HOUSES - k)
		# The vault this house stands on, with a row of cellar doors.
		_box(_stone, Vector3(WEST, -0.3, z_front), Vector3(EAST, floor, north + 0.1))
		var x := EAST - 6.0
		while x > WEST + 6.0:
			if k == 0 and _mountain_y(x, z_front) < 0.5:
				var base := 0.0
				_quad(_dark, Vector3(x - 1.5, base, z_front - 0.06), Vector3(x + 1.5, base, z_front - 0.06),
						Vector3(x + 1.5, base + 3.6, z_front - 0.06), Vector3(x - 1.5, base + 3.6, z_front - 0.06), Vector3(0.0, 0.0, -1.0))
			x -= 9.0
		# The house: a low wall, a glass front and a glass roof up to the back wall.
		var z_back := z_front + DEPTH
		_box(_stone, Vector3(WEST, floor, z_front), Vector3(EAST, floor + 0.8, z_front + 0.4))
		var f0 := Vector3(WEST, floor + 0.8, z_front + 0.2)
		var f1 := Vector3(EAST, floor + 0.8, z_front + 0.2)
		var e0 := Vector3(WEST, floor + FRONT, z_front + 0.2)
		var e1 := Vector3(EAST, floor + FRONT, z_front + 0.2)
		var r0 := Vector3(WEST, floor + BACK, z_back)
		var r1 := Vector3(EAST, floor + BACK, z_back)
		_quad_uv(_glass, f0, f1, e1, e0, Vector3(0.0, 0.0, -1.0), Vector3(1.0, 0.0, 0.0), Vector3.UP)
		var slope := (r0 - e0).normalized()
		_quad_uv(_glass, e0, e1, r1, r0, Vector3(0.0, 1.0, -1.0), Vector3(1.0, 0.0, 0.0), slope)
		for end_x: float in [WEST, EAST]:
			var out := Vector3(signf(end_x - (WEST + EAST) * 0.5), 0.0, 0.0)
			var a := Vector3(end_x, floor, z_front + 0.2)
			var b := Vector3(end_x, floor, z_back)
			var c := Vector3(end_x, floor + BACK, z_back)
			var d := Vector3(end_x, floor + FRONT, z_front + 0.2)
			_quad_uv(_glass, a, b, c, d, out, Vector3(0.0, 0.0, 1.0), Vector3.UP)
	_fall(PackedVector3Array([Vector3(GLASS_CHUTE, SADDLE + WATER_DEPTH, north + 0.5), Vector3(GLASS_CHUTE, SADDLE + WATER_DEPTH, north - 0.12),
			Vector3(GLASS_CHUTE, 6.0 + VAULT * (HOUSES - 1) + BACK + 0.3, north - 0.12)]), PackedFloat32Array([1.3, 1.3, 1.3]), Vector3(1.0, 0.0, 0.0), 0.0, Vector3(0.0, 0.3, -1.0))
