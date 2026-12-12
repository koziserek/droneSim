extends RefCounted
## Houses for the citadel: walls, roofs and everything that stands proud of
## them.
##
## `build` turns the blocks of one greybox mesh into houses: walls for
## `shaders/wall.gdshader` (which draws the stone and sets the windows, doors
## and shop fronts back into the wall), thick roofs that overhang, a stone
## band under the eaves, chimneys with pots. `finish`, called once every
## house is known, hangs the small real things on the walls where they can be
## seen: sills, lintels, shutters, doorsteps, flower boxes, lanterns, shop
## awnings and signs, and a strip of dirt on the ground along each wall.
##
## The wall shader and this script must agree on where the windows are. Both
## get the storeys, bays and door of a wall from the same numbers (the mesh
## carries them) and pick what is in each bay with the same `ihash`.

const Soup := preload("res://maps/citadel_soup.gd")

## Roofs overhang the walls by this much and are this thick, m.
const OVER := 0.5
const ROOF_THICK := 0.16
## Outside this radius the ground is the open land (`land_height`).
const CITY_EDGE := 620.0
const WOOD := Color(0.15, 0.10, 0.065)

## Things keep clear of the race lap. Its gates come from `course_layout` in
## citadel.gd; these are the ways between them that are not simply along a
## street, as [bearing from east in degrees, radius, tier]: out over the
## walls from the start to the first gate, and round the white tower either
## way and back to the keel.
const LAP_EXTRAS := [
	[[0.0, 360.0, 6.0], [0.0, 425.0, 6.0], [0.0, 488.0, 0.0]],
	[[0.0, 46.0, 6.0], [90.0, 62.0, 6.0], [180.0, 77.0, 6.0], [270.0, 62.0, 6.0], [360.0, 46.0, 6.0]],
	[[180.0, 77.0, 6.0], [90.0, 70.0, 6.0], [20.0, 110.0, 6.0], [0.0, 360.0, 6.0]],
	[[180.0, 77.0, 6.0], [270.0, 70.0, 6.0], [340.0, 110.0, 6.0], [360.0, 360.0, 6.0]],
]

const STEP := 35.56
const LAP_CELL := 24.0
var _lap := {}

var map: Node3D
var rng := RandomNumberGenerator.new()
## One entry per house: {c (middle of the foot), a, b (unit vectors along and
## across), ha, hb, eave, top (height of the ridge above the foot), kind,
## style, sid, walls: [{n, along, half, run, floors, cols, door}]}.
var houses: Array = []
## Other blocks things must not be put inside: the same, without walls.
var blocks: Array = []
## Small things on the houses, near and further off.
var near: Soup
var mid: Soup
var prop_mat: ShaderMaterial

var _grid := {}
var _tops := {}
const GRID := 32.0
const TOP_CELL := 20.0


func _init(the_map: Node3D) -> void:
	map = the_map
	rng.seed = 11
	near = Soup.new(48.0, 190.0)
	mid = Soup.new(96.0, 430.0)
	prop_mat = ShaderMaterial.new()
	prop_mat.shader = preload("res://maps/shaders/prop.gdshader")
	prop_mat.set_shader_parameter("noise_tex", map.get("_noise_tex"))


## A number 0..1 from whole numbers, exactly the same as `ihash` in
## wall.gdshader.
static func ihash(x: int, y: int, salt: int) -> float:
	var h := (x * 374761393 + y * 668265263 + salt * 1274126177) & 0xFFFFFFFF
	h = ((h ^ (h >> 13)) * 1103515245) & 0xFFFFFFFF
	h ^= h >> 16
	return float(h & 0xFFFFFF) / 16777216.0


## The paints of wall.gdshader's `paint`.
static func paint(h: float) -> Color:
	if h < 0.25:
		return Color(0.07, 0.16, 0.25)
	if h < 0.5:
		return Color(0.10, 0.20, 0.11)
	if h < 0.75:
		return Color(0.30, 0.08, 0.06)
	return Color(0.33, 0.22, 0.07)


static func _quad(st: SurfaceTool, p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3, normal: Vector3, both := false) -> void:
	st.set_normal(normal)
	for v: Vector3 in [p0, p1, p2, p0, p2, p3]:
		st.add_vertex(v)
	if both:
		st.set_normal(-normal)
		for v: Vector3 in [p0, p2, p1, p0, p3, p2]:
			st.add_vertex(v)


## An upright box from `foot` (middle of its underside) for `st`: sides and top.
static func _box(st: SurfaceTool, foot: Vector3, a: Vector3, b: Vector3, half_a: float, half_b: float, tall: float) -> void:
	var up := Vector3(0.0, tall, 0.0)
	for side in [[a, half_a, half_b], [-a, half_a, half_b], [b, half_b, half_a], [-b, half_b, half_a]]:
		var n: Vector3 = side[0]
		var along := Vector3.UP.cross(n)
		var bl: Vector3 = foot + n * side[1] - along * side[2]
		var br: Vector3 = foot + n * side[1] + along * side[2]
		_quad(st, bl, bl + up, br + up, br, n)
	var top := foot + up
	_quad(st, top - a * half_a - b * half_b, top - a * half_a + b * half_b, top + a * half_a + b * half_b, top + a * half_a - b * half_b, Vector3.UP)


## Houses from the blocks of `source` (see `_boxes` in citadel.gd), finished
## as `kind` (a key of STYLES there).
func build(source: MeshInstance3D, boxes: Array, kind: String) -> void:
	var style: Dictionary = map.STYLES[kind]
	var tiles: Color = style["roof"]
	var storey: float = style.get("storey", 3.3)
	var bay: float = style.get("bay", 2.8)
	var band: Color = (style["stone"] as Color).srgb_to_linear() * 1.04
	band.a = 0.5
	var map_rng: RandomNumberGenerator = map.get("_rng")
	var walls := SurfaceTool.new()
	walls.begin(Mesh.PRIMITIVE_TRIANGLES)
	walls.set_custom_format(0, SurfaceTool.CUSTOM_RGBA_FLOAT)
	var roofs := SurfaceTool.new()
	roofs.begin(Mesh.PRIMITIVE_TRIANGLES)
	var trim := SurfaceTool.new()
	trim.begin(Mesh.PRIMITIVE_TRIANGLES)
	trim.set_uv(Vector2.ZERO)
	var solid := PackedVector3Array()
	var rural := false
	# Footings under houses that stand on a slope.
	var footings := SurfaceTool.new()
	footings.begin(Mesh.PRIMITIVE_TRIANGLES)
	var footed := false
	for box in boxes:
		var sid := mini(int(map_rng.randf() * 256.0), 255)
		var c: Vector3 = box["center"]
		var a: Vector3 = box["long"]
		var b: Vector3 = box["short"]
		var ha: float = box["half_long"]
		var hb: float = box["half_short"]
		var eave: float = box["height"]
		if Vector2(c.x, c.z).length() > CITY_EDGE:
			# Out on the land a house stands level with the highest ground
			# under it, on a stone footing that takes up the fall, rather
			# than dug into the slope.
			var low := INF
			var high := -INF
			for corner: Vector2 in [Vector2(1, 1), Vector2(1, -1), Vector2(-1, 1), Vector2(-1, -1)]:
				var p := c + a * ha * corner.x + b * hb * corner.y
				low = minf(low, map.land_height(p.x, p.z))
				high = maxf(high, map.land_height(p.x, p.z))
			if absf(c.y - high) > 0.05:
				c.y = high
				rural = true
			if high - low > 0.05:
				var from := c - Vector3(0.0, high - low + 0.4, 0.0)
				var size := Vector3(ha + 0.15, high - low + 0.4, hb + 0.15)
				_box(footings, from, a, b, size.x, size.z, size.y)
				# The same box for the simulator.
				var up_f := Vector3(0.0, size.y, 0.0)
				for side: Array in [[a, size.x, b, size.z], [-a, size.x, b, size.z], [b, size.z, a, size.x], [-b, size.z, a, size.x]]:
					var n_f: Vector3 = side[0]
					var along_f: Vector3 = side[2]
					var bl_f: Vector3 = from + n_f * side[1] - along_f * side[3]
					var br_f: Vector3 = from + n_f * side[1] + along_f * side[3]
					solid.append_array([bl_f, bl_f + up_f, br_f + up_f, bl_f, br_f + up_f, br_f])
				footed = true
				rural = true
		var big := hb > 8.0
		var gable := not big and map_rng.randf() < 0.55
		var rise := hb * (0.5 if big else map_rng.randf_range(0.62, 0.85))
		var tint := tiles.lerp(tiles * Color(1.25, 1.1, 0.9), map_rng.randf()).darkened(map_rng.randf() * 0.25)
		tint.a = 1.0
		var edge := WOOD if tiles != map.THATCH else tint * 0.7
		edge.a = 0.5
		var ridge := Vector3(0.0, eave + rise, 0.0)
		# Half-length of the ridge: full for a gable, shortened for a hip.
		var hr := ha if gable else maxf(ha - hb, 0.0)
		var thick := Vector3(0.0, ROOF_THICK, 0.0)
		var house := {"c": c, "a": a, "b": b, "ha": ha, "hb": hb, "eave": eave, "top": eave + rise,
				"kind": kind, "style": style, "sid": sid, "walls": []}

		var sides := [[b, hb, ha, true], [-b, hb, ha, true], [a, ha, hb, false], [-a, ha, hb, false]]
		for w in 4:
			var side: Array = sides[w]
			var n: Vector3 = side[0]
			var half: float = side[2]
			var along := Vector3.UP.cross(n)
			var run: float = side[1]
			var base: Vector3 = c + n * run
			var bl: Vector3 = base - along * half
			var br: Vector3 = base + along * half
			var up := Vector3(0.0, eave, 0.0)
			var length := half * 2.0
			var floors := maxi(1, floori(eave / storey))
			var cols := maxi(1, floori((length - 0.6) / bay))
			# A door in every long wall, and in a short one that has room.
			var door := floori(ihash(-1, -1, sid * 64 + w * 8 + 4) * cols) if side[3] or cols >= 2 else -1
			house["walls"].append({"n": n, "along": along, "half": half, "run": run, "floors": floors, "cols": cols, "door": door})
			var quad := [[bl, Vector2(0, 0)], [bl + up, Vector2(0, eave)], [br + up, Vector2(length, eave)],
					[bl, Vector2(0, 0)], [br + up, Vector2(length, eave)], [br, Vector2(length, 0)]]
			if not side[3] and gable:
				quad.append_array([[bl + up, Vector2(0, eave)], [base + ridge, Vector2(half, eave + rise)], [br + up, Vector2(length, eave)]])
			walls.set_normal(n)
			walls.set_color(Color(sid / 255.0, 0.0, 0.0))
			walls.set_uv2(Vector2(length, eave))
			walls.set_custom(0, Color(floors, cols, door, w))
			for v in quad:
				walls.set_uv(v[1])
				walls.add_vertex(v[0])
				solid.append(v[0])

			# The roof slope above this wall, its underside and its edge board.
			roofs.set_color(tint)
			trim.set_color(edge)
			var slope := Vector2(run, rise).length()
			var roof_n: Vector3 = (n * rise + Vector3.UP * run).normalized()
			var e_l: Vector3 = base + up + n * OVER - along * (half + OVER) - Vector3(0.0, OVER * rise / run, 0.0)
			var e_r: Vector3 = e_l + along * (half + OVER) * 2.0
			if side[3]:
				var r_l := c + ridge - along * (hr + (OVER if gable else 0.0))
				var r_r := c + ridge + along * (hr + (OVER if gable else 0.0))
				var inset := half + OVER - hr - (OVER if gable else 0.0)
				roofs.set_normal(roof_n)
				for v in [[e_l, Vector2(0, 0)], [r_l, Vector2(inset, slope)], [r_r, Vector2(inset + 2.0 * hr, slope)],
						[e_l, Vector2(0, 0)], [r_r, Vector2(inset + 2.0 * hr, slope)], [e_r, Vector2(2.0 * (half + OVER), 0)]]:
					roofs.set_uv(v[1])
					roofs.add_vertex(v[0])
				_quad(trim, e_l - thick, e_r - thick, r_r - thick, r_l - thick, -roof_n)
				if gable:
					# The verges, at the gable ends.
					_quad(trim, e_l - thick, e_l, r_l, r_l - thick, -along, true)
					_quad(trim, e_r - thick, e_r, r_r, r_r - thick, along, true)
			elif not gable:
				var apex := c + ridge + n * hr
				roofs.set_normal(roof_n)
				for v in [[e_l, Vector2(0, 0)], [apex, Vector2(half + OVER, slope)], [e_r, Vector2(2.0 * (half + OVER), 0)]]:
					roofs.set_uv(v[1])
					roofs.add_vertex(v[0])
				trim.set_normal(-roof_n)
				for v: Vector3 in [e_l, e_r, apex]:
					trim.add_vertex(v - thick)
			if side[3] or not gable:
				_quad(trim, e_l - thick, e_l, e_r, e_r - thick, n)

			# A band of stone under the eave.
			const PROUD := 0.09
			trim.set_color(band)
			var lo := Vector3(0.0, eave - 0.42, 0.0)
			var hi := Vector3(0.0, eave - 0.14, 0.0)
			var c_l: Vector3 = base - along * (half + PROUD)
			var c_r: Vector3 = base + along * (half + PROUD)
			_quad(trim, c_l + n * PROUD + lo, c_l + n * PROUD + hi, c_r + n * PROUD + hi, c_r + n * PROUD + lo, n)
			_quad(trim, c_l + lo, c_l + n * PROUD + lo, c_r + n * PROUD + lo, c_r + lo, Vector3.DOWN, true)
			if not side[3] and gable:
				_quad(trim, c_l + hi, c_l + n * PROUD + hi, c_r + n * PROUD + hi, c_r + hi, Vector3.UP, true)

		# A chimney on most houses.
		if not big and kind != "farms" and map_rng.randf() < 0.8:
			var at := c + a * map_rng.randf_range(-0.7, 0.7) * hr + b * hb * 0.35 * (1.0 if map_rng.randf() < 0.5 else -1.0)
			_add_chimney(roofs, trim, at + Vector3(0.0, eave + rise * 0.3, 0.0), a, b, rise * 0.7 + 1.1)
		houses.append(house)

	var base_name := String(source.name).validate_node_name()
	for part in [[walls, map._wall_mat(kind), "_walls"], [roofs, map.get("_roof_mat"), "_roofs"], [trim, map.get("_roof_mat"), "_trim"]]:
		var inst := MeshInstance3D.new()
		inst.mesh = part[0].commit()
		inst.material_override = part[1]
		inst.name = base_name + part[2]
		if part[2] == "_trim":
			inst.add_to_group("no_collision")
		elif part[2] == "_walls":
			if rural:
				# Houses that had to be moved onto the land: their walls are
				# the collider, not the greybox blocks left behind.
				inst.set_meta("collision_faces", solid)
			else:
				# The greybox block underneath is the collider for the walls.
				inst.add_to_group("no_collision")
		map.get("_dressing").add_child(inst)
	if footed:
		var inst := MeshInstance3D.new()
		inst.mesh = footings.commit()
		var stone: Color = style["stone"]
		inst.material_override = map._stone_mat(stone * 0.9, stone * 0.75, Vector2(1.2, 0.6), 1.0, 0.2)
		inst.name = base_name + "_footings"
		# The walls' collider includes them.
		inst.add_to_group("no_collision")
		map.get("_dressing").add_child(inst)
	source.visible = false
	if rural:
		source.add_to_group("no_collision")


## A chimney: the stack is solid (`st`), its cap and pots are not (`trim`).
func _add_chimney(st: SurfaceTool, trim: SurfaceTool, foot: Vector3, a: Vector3, b: Vector3, tall: float) -> void:
	const HALF := 0.38
	st.set_color(Color(0.0, 0.0, 0.0, 0.0))
	st.set_uv(Vector2.ZERO)
	_box(st, foot, a, b, HALF, HALF, tall)
	trim.set_color(Color(0.42, 0.40, 0.36, 0.5))
	_box(trim, foot + Vector3(0.0, tall, 0.0), a, b, HALF + 0.07, HALF + 0.07, 0.1)
	trim.set_color(Color(0.40, 0.19, 0.10, 0.5))
	var pots := 1 if rng.randf() < 0.5 else 2
	for i in pots:
		var off := a * (0.0 if pots == 1 else (i - 0.5) * 0.36)
		_box(trim, foot + Vector3(0.0, tall + 0.1, 0.0) + off, a, b, 0.1, 0.1, rng.randf_range(0.28, 0.42))


# --- Where things are --------------------------------------------------------

func _index(entry: Dictionary, list: Array) -> void:
	list.append(entry)
	var c: Vector3 = entry["c"]
	var r: float = Vector2(entry["ha"], entry["hb"]).length()
	for gz in range(floori((c.z - r) / GRID), floori((c.z + r) / GRID) + 1):
		for gx in range(floori((c.x - r) / GRID), floori((c.x + r) / GRID) + 1):
			var key := Vector2i(gx, gz)
			if not _grid.has(key):
				_grid[key] = []
			_grid[key].append(entry)


## The house or other block (grown by `margin`) that `p` is inside, other
## than `own`; empty if none.
func block_at(p: Vector3, own: Dictionary = {}, margin := 0.0) -> Dictionary:
	for e: Dictionary in _grid.get(Vector2i(floori(p.x / GRID), floori(p.z / GRID)), []):
		if is_same(e, own):
			continue
		var c: Vector3 = e["c"]
		if p.y < c.y - 1.0 or p.y > c.y + e["top"]:
			continue
		var d := p - c
		if absf(d.dot(e["a"])) < e["ha"] + margin and absf(d.dot(e["b"])) < e["hb"] + margin:
			return e
	return {}


func inside_block(p: Vector3, own: Dictionary = {}, margin := 0.0) -> bool:
	return not block_at(p, own, margin).is_empty()


func _index_tops(node: MeshInstance3D) -> void:
	var faces := node.mesh.get_faces()
	var xf := node.global_transform
	for t in faces.size() / 3:
		var a := xf * faces[t * 3]
		var b := xf * faces[t * 3 + 1]
		var c := xf * faces[t * 3 + 2]
		var normal := (b - a).cross(c - a)
		if normal.length_squared() < 1e-8 or absf(normal.normalized().y) < 0.5:
			continue
		var lo := Vector2(minf(a.x, minf(b.x, c.x)), minf(a.z, minf(b.z, c.z)))
		var hi := Vector2(maxf(a.x, maxf(b.x, c.x)), maxf(a.z, maxf(b.z, c.z)))
		if (hi - lo).length() > 3000.0:
			continue
		var tri := [a, b, c]
		for cz in range(floori(lo.y / TOP_CELL), floori(hi.y / TOP_CELL) + 1):
			for cx in range(floori(lo.x / TOP_CELL), floori(hi.x / TOP_CELL) + 1):
				var key := Vector2i(cx, cz)
				if not _tops.has(key):
					_tops[key] = []
				_tops[key].append(tri)


## The ground under (x, z) for something standing near height `y`: the
## highest street, court or rock top not above `y` + 0.6, or -INF if there is
## none, or if something else (a cliff, a wall, a tunnel roof, a ramp) is
## above it. Outside the city it is the open land.
func ground_at(x: float, z: float, y: float) -> float:
	if Vector2(x, z).length() > CITY_EDGE:
		return map.land_height(x, z)
	var best := -INF
	var p := Vector2(x, z)
	for tri: Array in _tops.get(Vector2i(floori(x / TOP_CELL), floori(z / TOP_CELL)), []):
		var a: Vector3 = tri[0]
		var b: Vector3 = tri[1]
		var c: Vector3 = tri[2]
		var a2 := Vector2(a.x, a.z)
		var b2 := Vector2(b.x, b.z)
		var c2 := Vector2(c.x, c.z)
		if not Geometry2D.point_is_inside_triangle(p, a2, b2, c2):
			continue
		var w := Geometry3D.get_triangle_barycentric_coords(Vector3(p.x, 0.0, p.y), Vector3(a.x, 0.0, a.z), Vector3(b.x, 0.0, b.z), Vector3(c.x, 0.0, c.z))
		var h := a.y * w.x + b.y * w.y + c.y * w.z
		if h > y + 0.6:
			return -INF
		best = maxf(best, h)
	return best


## Is there open, level ground at `p` (within `slack` of its height), outside
## every block?
func open_ground(p: Vector3, own: Dictionary = {}, slack := 0.15, margin := 0.0) -> bool:
	if inside_block(p + Vector3(0.0, 0.5, 0.0), own, margin):
		return false
	return absf(ground_at(p.x, p.z, p.y) - p.y) <= slack


func _walk_lap() -> void:
	# From gate to gate, as the streets curve.
	var lap := []
	for piece: Array in map.course_layout().slice(1):
		var at: Vector3 = piece[1]
		lap.append([rad_to_deg(atan2(-at.z, at.x)), Vector2(at.x, at.z).length(), at.y / STEP])
	for route: Array in [lap] + LAP_EXTRAS:
		for i in route.size() - 1:
			var from: Array = route[i]
			var to: Array = route[i + 1]
			var turn: float = fposmod(to[0] - from[0] + 180.0, 360.0) - 180.0
			var length := maxf(absf(to[1] - from[1]), deg_to_rad(absf(turn)) * maxf(from[1], to[1]))
			var steps := maxi(1, ceili(length / 4.0))
			for k in steps + 1:
				var t := float(k) / steps
				var bearing := deg_to_rad(from[0] + turn * t)
				var radius: float = lerpf(from[1], to[1], t)
				var p := Vector3(radius * cos(bearing), lerpf(from[2], to[2], t) * STEP + 2.0, -radius * sin(bearing))
				var key := Vector2i(floori(p.x / LAP_CELL), floori(p.z / LAP_CELL))
				if not _lap.has(key):
					_lap[key] = []
				_lap[key].append(p)


## Is `p` within `margin` metres (at most 24) of the race lap?
func near_lap(p: Vector3, margin: float) -> bool:
	var gx := floori(p.x / LAP_CELL)
	var gz := floori(p.z / LAP_CELL)
	for dz in [-1, 0, 1]:
		for dx in [-1, 0, 1]:
			for q: Vector3 in _lap.get(Vector2i(gx + dx, gz + dz), []):
				if Vector2(q.x - p.x, q.z - p.z).length() < margin and absf(q.y - p.y) < 14.0:
					return true
	return false


# --- Small things on the walls -----------------------------------------------

## Call once, after every `build`: hangs the small things on the walls.
func finish() -> void:
	_walk_lap()
	var all := houses
	houses = []
	for h: Dictionary in all:
		_index(h, houses)
	var model: Node3D = map.get("model")
	for node: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		var n := String(node.name)
		if n in ["rock", "paving", "walls", "wall_outer", "ramps", "tombs"]:
			_index_tops(node)
		elif node.visible and not n.begins_with("flat_") and not n in ["ground", "water", "roads"]:
			# Towers, fountains, gatehouses: blocks without a roof.
			var aabb := node.global_transform * node.get_aabb()
			if aabb.size.y < 0.6 or aabb.size.x > 200.0 or aabb.size.z > 200.0:
				continue
			var boxes: Array = map._boxes(node)
			for box: Dictionary in boxes:
				_index({"c": box["center"], "a": box["long"], "b": box["short"], "ha": box["half_long"],
						"hb": box["half_short"], "top": box["height"]}, blocks)
			if boxes.is_empty() and aabb.size.x < 60.0 and aabb.size.z < 60.0:
				# Some other shape: keep out of the whole of it.
				_index({"c": Vector3(aabb.get_center().x, aabb.position.y, aabb.get_center().z), "a": Vector3.RIGHT,
						"b": Vector3.BACK, "ha": aabb.size.x * 0.5, "hb": aabb.size.z * 0.5, "top": aabb.size.y}, blocks)

	var skirts := {}
	for h: Dictionary in houses:
		_dress_house(h, skirts)

	var dressing: Node3D = map.get("_dressing")
	near.commit(dressing, "House_details", prop_mat)
	mid.commit(dressing, "House_awnings", prop_mat)

	var dirt := StandardMaterial3D.new()
	dirt.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	dirt.vertex_color_use_as_albedo = true
	dirt.roughness = 1.0
	dirt.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	var group := Node3D.new()
	group.name = "House_dirt"
	group.add_to_group("no_collision")
	dressing.add_child(group)
	for key in skirts:
		var inst := MeshInstance3D.new()
		inst.mesh = (skirts[key] as SurfaceTool).commit()
		inst.material_override = dirt
		inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		inst.visibility_range_end = 330.0
		group.add_child(inst)


func _dress_house(h: Dictionary, skirts: Dictionary) -> void:
	var style: Dictionary = h["style"]
	var kind: String = h["kind"]
	var c: Vector3 = h["c"]
	var eave: float = h["eave"]
	var sid: int = h["sid"]
	var window: Vector3 = style.get("window", Vector3(0.48, 1.0, 2.45))
	var shuttered: bool = style.get("shutters", 1.0) > 0.5
	var shopfront: bool = style.get("shopfront", 0.0) > 0.5
	var arched: bool = style.get("arched", 0.0) > 0.5
	var homely := kind in ["dwelling", "townhouse", "rural", "hospitality", "shop", "healing"]
	var trim := paint(ihash(-1, -1, sid * 64))
	var stone: Color = (style["stone"] as Color).srgb_to_linear()
	stone = stone * Color.WHITE.lerp(Color(1.0, 0.95, 0.86), ihash(-1, -1, sid * 64 + 1) * 0.6)
	var dressed := stone * 0.96
	var up := Vector3.UP
	for w in 4:
		var wall: Dictionary = h["walls"][w]
		var n: Vector3 = wall["n"]
		var along: Vector3 = wall["along"]
		var half: float = wall["half"]
		var floors: int = wall["floors"]
		var cols: int = wall["cols"]
		var door: int = wall["door"]
		var origin: Vector3 = c + n * wall["run"] - along * half
		var fh := eave / floors
		var cw := half * 2.0 / cols
		var salt := sid * 64 + w * 8
		var lo := window.y
		var hi := minf(window.z, fh - 0.5)
		var hw := window.x

		# Dirt on the ground along the wall, where the wall meets a street.
		var pieces := maxi(1, roundi(half * 2.0 / 4.0))
		var step := half * 2.0 / pieces
		for i in pieces:
			var mid_point := origin + along * (i + 0.5) * step + n * 0.4
			if not open_ground(mid_point, h, 0.3):
				continue
			var key := Vector3i(floori(mid_point.x / 96.0), floori((mid_point.y + 8.0) / 35.56), floori(mid_point.z / 96.0))
			if not skirts.has(key):
				var fresh := SurfaceTool.new()
				fresh.begin(Mesh.PRIMITIVE_TRIANGLES)
				fresh.set_normal(Vector3.UP)
				skirts[key] = fresh
			var st: SurfaceTool = skirts[key]
			# Dark against the wall, fading out into the street.
			var strong := 0.6 + 0.3 * ihash(i, w, sid * 64 + 9)
			var rows := []
			for reach: float in [0.0, 0.3, 1.1]:
				var row := []
				for end: float in [0.0, 1.0]:
					var p: Vector3 = origin + along * (i + end) * step + n * reach
					p.y = ground_at(p.x, p.z, c.y + 0.5) + 0.025 if Vector2(p.x, p.z).length() > CITY_EDGE else c.y + 0.025
					row.append(p)
				rows.append(row)
			for r in 2:
				var fade: Array = [strong, strong, 0.0]
				for k: Array in [[r, 0], [r + 1, 1], [r + 1, 0], [r, 0], [r, 1], [r + 1, 1]]:
					st.set_color(Color(0.055, 0.048, 0.04, fade[k[0]]))
					st.add_vertex(rows[k[0]][k[1]])

		for cy in floors:
			for cx in cols:
				var xc := (cx + 0.5) * cw
				var y0 := cy * fh
				# Hidden against the next house?
				if inside_block(origin + along * xc + up * (y0 + 1.5) + n * 0.3, h):
					continue
				var is_door := cy == 0 and cx == door
				# Nothing reaches out over the race lap.
				var racing := cy == 0 and near_lap(origin + along * xc, 7.5)
				var pick := ihash(cx, cy, salt)
				if is_door:
					var foot := origin + along * xc
					near.box(foot + up * 0.07 + n * 0.2, along * 1.6, up * 0.14, n * 0.4, Color(0.42, 0.41, 0.38))
					if homely and not racing and ihash(cx, cy, salt + 6) < 0.3 and fh > 3.1:
						# A little roof over the door.
						var fall := (n * 0.9 - up * 0.42).normalized()
						mid.box(foot + up * 2.62 + n * 0.3, along * 1.75, fall.cross(along) * 0.07, fall * 0.66, trim * 0.6 + WOOD * 0.5)
					var s := 1.0 if ihash(cx, cy, salt + 2) < 0.5 else -1.0
					if ihash(cx, cy, salt + 7) < 0.3 and cw > 2.4:
						# A lantern on a bracket by the door.
						var at := foot + along * s * 0.98 + up * 2.3
						near.box(at + n * 0.13 + up * 0.2, along * 0.03, up * 0.03, n * 0.26, Color(0.03, 0.03, 0.035))
						mid.box(at + n * 0.24, along * 0.17, up * 0.26, n * 0.17, Color(1.0, 0.66, 0.30), Soup.lamp())
						near.box(at + n * 0.24 + up * 0.15, along * 0.23, up * 0.04, n * 0.23, Color(0.03, 0.03, 0.035))
					if kind in ["shop", "hospitality", "workshop"] and not racing and ihash(cx, cy, salt + 5) < 0.6 and fh > 3.2:
						# A sign hung out over the street.
						var at := foot - along * s * 0.95 + up * 3.0
						mid.box(at + n * 0.5 + up * 0.29, along * 0.04, up * 0.04, n * 1.0, Color(0.03, 0.03, 0.035))
						mid.box(at + n * 0.62, along * 0.05, up * 0.5, n * 0.68, paint(ihash(cx, cy, salt + 3)) * 1.5)
				elif cy == 0 and shopfront:
					if not racing and ihash(cx, cy, salt + 6) < 0.75 and fh > 3.1 and not inside_block(origin + along * xc + up * 1.5 + n * 1.2, h):
						# The awning the shader paints flat, let down over the street.
						var width := cw - 0.3
						var cloth := paint(ihash(cx, cy, salt + 3)) * 1.6
						var fall := n * 1.25 - up * 0.52
						mid.box(origin + along * xc + up * 3.0 + fall * 0.5, along * width, fall.cross(along).normalized() * 0.035, fall, cloth, Soup.stripes(width * 2.0))
						mid.box(origin + along * xc + up * 2.38 + n * 1.25, along * width, up * 0.2, n * 0.03, cloth, Soup.stripes(width * 2.0))
				elif pick > 0.1 and cw > 1.6:
					var at := origin + along * xc + up * y0
					near.box(at + up * (lo - 0.06) + n * 0.05, along * (hw * 2.0 + 0.32), up * 0.12, n * 0.1, dressed)
					if not arched:
						near.box(at + up * (hi + 0.07) + n * 0.025, along * (hw * 2.0 + 0.2), up * 0.14, n * 0.05, dressed)
					var tall := hi - lo
					var yc := (lo + hi) * 0.5
					var state := ihash(cx, cy, salt + 1)
					if shuttered:
						var louvres := Soup.bands(tall / 0.12)
						for s: float in [-1.0, 1.0]:
							if state < 0.05:
								near.box(at + up * yc + along * s * hw * 0.5 + n * 0.03, along * (hw - 0.012), up * tall, n * 0.05, trim * 0.85, louvres)
							elif state < 0.2:
								# Ajar: swung out from its hinge.
								var swing := deg_to_rad(rng.randf_range(25.0, 80.0))
								var leaf := along * s * cos(swing) + n * sin(swing)
								near.box(at + up * yc + along * s * (hw + 0.06) + n * 0.03 + leaf * hw * 0.5, leaf * hw, up * tall, leaf.cross(up) * 0.05, trim * 0.85, louvres)
							else:
								near.box(at + up * yc + along * s * (hw * 1.5 + 0.08) + n * 0.045, along * hw, up * tall, n * 0.05, trim * 0.85, louvres)
					if homely and state >= 0.05 and ihash(cx, cy, salt + 5) < 0.13:
						# A window box.
						var bloom: Color = [Color(0.55, 0.06, 0.05), Color(0.60, 0.25, 0.35), Color(0.65, 0.50, 0.08), Color(0.60, 0.58, 0.55)][int(ihash(cx, cy, salt + 3) * 4.0)]
						near.box(at + up * (lo + 0.07) + n * 0.13, along * hw * 1.9, up * 0.16, n * 0.2, Color(0.30, 0.15, 0.08))
						near.box(at + up * (lo + 0.22) + n * 0.14, along * hw * 1.8, up * 0.16, n * 0.24, Color(0.06, 0.13, 0.04))
						near.box(at + up * (lo + 0.32) + n * 0.15, along * hw * 1.6, up * 0.07, n * 0.2, bloom)
