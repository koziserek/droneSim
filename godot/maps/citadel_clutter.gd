extends Node3D
## Street life for the citadel: the human-sized things that stand about.
##
## Benches, barrels, crates, sacks, baskets, potted plants, woodpiles and
## carts against the house walls; market stalls, lamp posts and benches in
## the squares and by the public fountains; washing lines across the alleys;
## wells, troughs and haystacks in the villages and farms. All of it is made
## of stretched boxes and cylinders (citadel_soup.gd) and is dropped beyond
## about 330 m.
##
## Things are put only where there is open level ground beside a wall or in
## a square, never in the way of the race lap, on the keel or under a roof of
## rock, and not on a road. Carts, stalls, wells and lamp posts are solid
## (plain boxes); the rest is decoration the drone flies through.
##
## This node also tells the house and prop shaders when the lamps are lit.

const Soup := preload("res://maps/citadel_soup.gd")
const Houses := preload("res://maps/citadel_houses.gd")

const WOOD := Color(0.20, 0.13, 0.075)
const DARK_WOOD := Color(0.10, 0.07, 0.045)
const IRON := Color(0.03, 0.03, 0.035)
const STONE := Color(0.46, 0.45, 0.42)
const LEAF := Color(0.05, 0.11, 0.035)
const STRAW := Color(0.42, 0.33, 0.12)
const SACK := Color(0.42, 0.36, 0.26)
const CLAY := Color(0.36, 0.16, 0.08)
const CLOTHS := [Color(0.75, 0.74, 0.70), Color(0.75, 0.74, 0.70), Color(0.70, 0.65, 0.52), Color(0.16, 0.26, 0.42),
		Color(0.45, 0.10, 0.08), Color(0.50, 0.36, 0.10), Color(0.25, 0.33, 0.22)]
const WARES := [Color(0.50, 0.08, 0.04), Color(0.55, 0.28, 0.04), Color(0.16, 0.30, 0.06), Color(0.50, 0.42, 0.22),
		Color(0.40, 0.12, 0.30), Color(0.60, 0.55, 0.40)]

var map: Node3D
var houses: Houses
var soup: Soup
var rng := RandomNumberGenerator.new()
## Triangles of the plain boxes that are solid.
var solid := PackedVector3Array()
var _roads := {}
var _sun: DirectionalLight3D
var _lamp := -1.0


func build(the_map: Node3D, the_houses: Houses) -> void:
	map = the_map
	houses = the_houses
	name = "Street_life"
	rng.seed = 23
	soup = Soup.new(96.0, 330.0)
	var model: Node3D = map.get("model")
	var roads := model.find_child("roads", true, false) as MeshInstance3D
	if roads:
		_index_roads(roads)
	for h: Dictionary in houses.houses:
		_by_walls(h)
		_washing(h)
	for node: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		var n := String(node.name)
		if n.contains("-FTN-"):
			_by_fountain(node)
		elif (n.contains("MARKET") or n.contains("SQUARE")) and n.begins_with("T"):
			_in_square(node, n.contains("MARKET"))
	soup.commit(self, "Things", houses.prop_mat)
	set_meta("collision_faces", solid)
	_roads.clear()


func _process(_delta: float) -> void:
	# Lamps come on as the sun goes down.
	if _sun == null:
		_sun = map.find_child("Sun", true, false) as DirectionalLight3D
		if _sun == null:
			return
	var lamp := 1.0 - smoothstep(3.0, 14.0, rad_to_deg(asin(clampf(_sun.global_basis.z.y, -1.0, 1.0))))
	if is_equal_approx(lamp, _lamp):
		return
	_lamp = lamp
	houses.prop_mat.set_shader_parameter("lamp", lamp)
	var mats: Dictionary = map.get("_wall_mats")
	for kind in mats:
		(mats[kind] as ShaderMaterial).set_shader_parameter("lamp", lamp)


# --- Where not to put things ---------------------------------------------------

func _index_roads(node: MeshInstance3D) -> void:
	var faces := node.mesh.get_faces()
	var xf := node.global_transform
	for t in faces.size() / 3:
		var a := xf * faces[t * 3]
		var b := xf * faces[t * 3 + 1]
		var c := xf * faces[t * 3 + 2]
		var tri := [Vector2(a.x, a.z), Vector2(b.x, b.z), Vector2(c.x, c.z)]
		var lo := Vector2(minf(a.x, minf(b.x, c.x)), minf(a.z, minf(b.z, c.z)))
		var hi := Vector2(maxf(a.x, maxf(b.x, c.x)), maxf(a.z, maxf(b.z, c.z)))
		if (hi - lo).length() > 2000.0:
			continue
		for cz in range(floori(lo.y / 64.0), floori(hi.y / 64.0) + 1):
			for cx in range(floori(lo.x / 64.0), floori(hi.x / 64.0) + 1):
				var key := Vector2i(cx, cz)
				if not _roads.has(key):
					_roads[key] = []
				_roads[key].append(tri)


func on_road(p: Vector3) -> bool:
	var q := Vector2(p.x, p.z)
	for tri: Array in _roads.get(Vector2i(floori(p.x / 64.0), floori(p.z / 64.0)), []):
		if Geometry2D.point_is_inside_triangle(q, tri[0], tri[1], tri[2]):
			return true
	return false


## May something stand at `p` (on the ground), with `room` metres clear
## around it and `margin` to the race lap?
func clear_at(p: Vector3, room: float, margin: float, own: Dictionary = {}) -> bool:
	if p.y > 205.0 and p.x > 96.0:
		# The top of the keel is kept bare.
		return false
	if houses.near_lap(p, margin) or on_road(p):
		return false
	var outside := Vector2(p.x, p.z).length() > Houses.CITY_EDGE
	if outside:
		p.y = map.land_height(p.x, p.z)
	if not houses.open_ground(p, own, 0.2, room * 0.5):
		return false
	for k in 4:
		var q := p + Vector3(room, 0.0, 0.0).rotated(Vector3.UP, k * PI * 0.5 + 0.4)
		if outside:
			# Not on a bank.
			q.y = map.land_height(q.x, q.z)
			if absf(q.y - p.y) > 0.25 * room + 0.1:
				return false
		if on_road(q) or not houses.open_ground(q, own, 0.35):
			return false
	return true


## A frame standing on the ground at `p`, turned so that its Z axis is `out`.
func _frame(p: Vector3, out: Vector3) -> Transform3D:
	var z := Vector3(out.x, 0.0, out.z).normalized()
	if Vector2(p.x, p.z).length() > Houses.CITY_EDGE:
		p.y = map.land_height(p.x, p.z)
	return Transform3D(Basis(Vector3.UP.cross(z), Vector3.UP, z), p)


func _solid(at: Transform3D, pos: Vector3, size: Vector3) -> void:
	var h := size * 0.5
	var c := pos + Vector3(0.0, h.y, 0.0)
	var v := []
	for i in 8:
		v.append(at * (c + Vector3(h.x if i & 1 else -h.x, h.y if i & 2 else -h.y, h.z if i & 4 else -h.z)))
	for quad in [[0, 1, 3, 2], [4, 6, 7, 5], [0, 4, 5, 1], [2, 3, 7, 6], [0, 2, 6, 4], [1, 5, 7, 3]]:
		for k in [0, 1, 2, 0, 2, 3]:
			solid.append(v[quad[k]])


func _shade(c: Color, spread := 0.2) -> Color:
	return c * rng.randf_range(1.0 - spread, 1.0 + spread)


# --- The things ------------------------------------------------------------------

func _barrel(at: Transform3D, pos: Vector3, size := 1.0) -> void:
	soup.cyl_at(at, pos, 0.62 * size, 0.92 * size, _shade(WOOD), Soup.bands(3.0))
	soup.cyl_at(at, pos + Vector3(0.0, 0.92 * size, 0.0), 0.52 * size, 0.012, DARK_WOOD)


func _barrels(at: Transform3D) -> void:
	var count := rng.randi_range(1, 3)
	for i in count:
		_barrel(at, Vector3((i - (count - 1) * 0.5) * 0.7 + rng.randf_range(-0.04, 0.04), 0.0, rng.randf_range(-0.08, 0.08)), rng.randf_range(0.85, 1.05))
	if count == 3 and rng.randf() < 0.4:
		_barrel(at, Vector3(0.35, 0.92, 0.0), 0.8)


func _crates(at: Transform3D) -> void:
	var x := -0.5
	for i in rng.randi_range(1, 3):
		var size := rng.randf_range(0.5, 0.8)
		var turn := rng.randf_range(-0.25, 0.25)
		soup.box_at(at, Vector3(x + size * 0.5, 0.0, 0.0), Vector3(size, size * 0.75, size), _shade(WOOD * 1.5), Soup.bands(4.0), turn)
		if rng.randf() < 0.35:
			var small := size * 0.7
			soup.box_at(at, Vector3(x + size * 0.5, size * 0.75, 0.0), Vector3(small, small * 0.75, small), _shade(WOOD * 1.5), Soup.bands(3.0), turn + 0.4)
		x += size + 0.08


func _sacks(at: Transform3D) -> void:
	var count := rng.randi_range(2, 4)
	for i in count:
		soup.box_at(at, Vector3((i % 2 - 0.5) * 0.6, (i / 2) * 0.3, rng.randf_range(-0.05, 0.05)), Vector3(0.62, 0.3, 0.42), _shade(SACK), Soup.NONE, rng.randf_range(-0.3, 0.3))


func _baskets(at: Transform3D) -> void:
	var count := rng.randi_range(2, 4)
	for i in count:
		var pos := Vector3((i - (count - 1) * 0.5) * 0.6, 0.0, rng.randf_range(-0.1, 0.25))
		soup.cyl_at(at, pos, 0.52, 0.3, _shade(Color(0.36, 0.26, 0.12)), Soup.bands(5.0))
		soup.cyl_at(at, pos + Vector3(0.0, 0.3, 0.0), 0.44, 0.07, _shade(WARES[rng.randi() % WARES.size()], 0.1))


func _bench(at: Transform3D, pos := Vector3.ZERO) -> void:
	var wood := _shade(WOOD * 1.2)
	soup.box_at(at, pos + Vector3(0.0, 0.42, 0.0), Vector3(1.6, 0.06, 0.42), wood)
	soup.box_at(at, pos + Vector3(0.0, 0.62, -0.2), Vector3(1.6, 0.3, 0.05), wood)
	for x: float in [-0.68, 0.68]:
		soup.box_at(at, pos + Vector3(x, 0.0, 0.0), Vector3(0.07, 0.42, 0.4), DARK_WOOD)
		soup.box_at(at, pos + Vector3(x, 0.42, -0.2), Vector3(0.07, 0.52, 0.05), DARK_WOOD)


func _planter(at: Transform3D, pos := Vector3.ZERO) -> void:
	if rng.randf() < 0.5:
		soup.cyl_at(at, pos, 0.7, 0.5, _shade(STONE, 0.1))
		soup.cyl_at(at, pos + Vector3(0.0, 0.45, 0.0), 0.75, 0.5, _shade(LEAF))
		soup.cyl_at(at, pos + Vector3(0.0, 0.9, 0.0), 0.5, 0.3, _shade(LEAF * 1.2))
	else:
		# A clipped bay tree in a tub.
		soup.box_at(at, pos, Vector3(0.6, 0.5, 0.6), _shade(WOOD), Soup.bands(3.0))
		soup.cyl_at(at, pos + Vector3(0.0, 0.5, 0.0), 0.07, 0.6, DARK_WOOD)
		soup.cyl_at(at, pos + Vector3(0.0, 1.05, 0.0), 0.62, 0.75, _shade(LEAF))
		soup.cyl_at(at, pos + Vector3(0.0, 1.8, 0.0), 0.36, 0.2, _shade(LEAF * 1.15))


func _pots(at: Transform3D) -> void:
	for i in rng.randi_range(2, 5):
		var size := rng.randf_range(0.22, 0.42)
		var pos := Vector3(i * 0.42 - 0.8 + rng.randf_range(-0.05, 0.05), 0.0, rng.randf_range(-0.12, 0.15))
		soup.cyl_at(at, pos, size, size * 0.9, _shade(CLAY))
		var bloom: Color = WARES[rng.randi() % WARES.size()] if rng.randf() < 0.4 else LEAF * 1.3
		soup.cyl_at(at, pos + Vector3(0.0, size * 0.85, 0.0), size * 1.2, size * rng.randf_range(0.7, 1.4), _shade(LEAF.lerp(bloom, 0.5)))


func _woodpile(at: Transform3D) -> void:
	var length := rng.randf_range(1.4, 2.6)
	soup.box_at(at, Vector3.ZERO, Vector3(length, rng.randf_range(0.7, 1.2), 0.45), _shade(WOOD * 1.6), Soup.bands(5.0))


func _trough(at: Transform3D) -> void:
	soup.box_at(at, Vector3.ZERO, Vector3(1.9, 0.5, 0.6), _shade(STONE, 0.1))
	soup.box_at(at, Vector3(0.0, 0.5, 0.0), Vector3(1.7, 0.012, 0.44), Color(0.03, 0.06, 0.07))


func _haystack(at: Transform3D) -> void:
	var size := rng.randf_range(0.85, 1.2)
	soup.cyl_at(at, Vector3.ZERO, 2.6 * size, 1.3 * size, _shade(STRAW, 0.12))
	soup.cyl_at(at, Vector3(0.0, 1.3 * size, 0.0), 1.9 * size, 0.6 * size, _shade(STRAW, 0.12))
	soup.cyl_at(at, Vector3(0.0, 1.9 * size, 0.0), 1.0 * size, 0.4 * size, _shade(STRAW, 0.12))
	_solid(at, Vector3.ZERO, Vector3(1.9, 1.7, 1.9) * size)


## A two-wheeled cart, its shafts resting on the ground. Solid.
func _cart(at: Transform3D) -> void:
	var wood := _shade(WOOD * 1.1)
	soup.box_at(at, Vector3(0.0, 0.72, 0.0), Vector3(2.1, 0.1, 1.15), wood)
	for z: float in [-0.55, 0.55]:
		soup.box_at(at, Vector3(0.0, 0.82, z), Vector3(2.1, 0.38, 0.05), wood, Soup.bands(2.0))
		# Wheels: cylinders on their sides.
		var hub := at * Vector3(0.1, 0.6, z * 1.2)
		soup.cyl(hub, at.basis.x * 1.2, at.basis.z * 0.09, at.basis.y * 1.2, DARK_WOOD)
		soup.cyl(hub, at.basis.x * 0.25, at.basis.z * 0.16, at.basis.y * 0.25, IRON)
		# Shafts, sloping down to the ground in front.
		var from := at * Vector3(1.05, 0.72, z * 0.8)
		var to := at * Vector3(2.9, 0.06, z * 0.8)
		soup.box((from + to) * 0.5, to - from, at.basis.y * 0.07, at.basis.z * 0.07, wood)
	soup.box_at(at, Vector3(-1.02, 0.82, 0.0), Vector3(0.05, 0.38, 1.1), wood)
	var cargo := rng.randf()
	if cargo < 0.35:
		soup.box_at(at, Vector3(0.0, 0.82, 0.0), Vector3(1.9, 0.75, 1.0), _shade(STRAW, 0.12))
	elif cargo < 0.6:
		for x: float in [-0.6, 0.1]:
			_barrel(at, Vector3(x, 0.82, rng.randf_range(-0.15, 0.15)), 0.9)
	elif cargo < 0.8:
		for i in 3:
			soup.box_at(at, Vector3(i * 0.6 - 0.6, 0.82, 0.0), Vector3(0.62, 0.3, 0.42), _shade(SACK), Soup.NONE, rng.randf_range(-0.3, 0.3))
	_solid(at, Vector3(0.0, 0.0, 0.0), Vector3(2.1, 1.35, 1.5))


func _lamp_post(at: Transform3D) -> void:
	soup.cyl_at(at, Vector3.ZERO, 0.26, 0.35, IRON)
	soup.cyl_at(at, Vector3(0.0, 0.35, 0.0), 0.09, 2.7, IRON)
	soup.box_at(at, Vector3(0.0, 3.05, 0.0), Vector3(0.24, 0.34, 0.24), Color(1.0, 0.66, 0.30), Soup.lamp())
	soup.box_at(at, Vector3(0.0, 3.39, 0.0), Vector3(0.34, 0.06, 0.34), IRON)
	soup.box_at(at, Vector3(0.0, 2.98, 0.0), Vector3(0.3, 0.07, 0.3), IRON)
	_solid(at, Vector3.ZERO, Vector3(0.2, 3.4, 0.2))


## A well under a little roof. Solid.
func _well(at: Transform3D) -> void:
	soup.cyl_at(at, Vector3.ZERO, 1.8, 0.85, _shade(STONE, 0.1))
	soup.cyl_at(at, Vector3(0.0, 0.85, 0.0), 1.4, 0.012, Color(0.015, 0.02, 0.025))
	for x: float in [-0.95, 0.95]:
		soup.box_at(at, Vector3(x, 0.0, 0.0), Vector3(0.14, 2.2, 0.14), DARK_WOOD)
	soup.cyl(at * Vector3(0.0, 1.75, 0.0), at.basis.y * 0.14, at.basis.x * 1.9, at.basis.z * 0.14, WOOD)
	for z: float in [-1.0, 1.0]:
		var fall := (at.basis.z * z * 0.9 - at.basis.y * 0.5)
		soup.box(at * Vector3(0.0, 2.45, 0.0) + fall * 0.5, at.basis.x * 2.4, fall.cross(at.basis.x).normalized() * 0.06, fall, _shade(Color(0.23, 0.14, 0.085)))
	soup.cyl_at(at, Vector3(0.45, 0.85, 0.75), 0.28, 0.3, WOOD, Soup.bands(2.0))
	_solid(at, Vector3.ZERO, Vector3(1.7, 0.9, 1.7))
	_solid(at, Vector3(0.0, 1.9, 0.0), Vector3(2.3, 0.6, 1.7))


## A market stall: a table of wares under a striped awning. Solid.
func _stall(at: Transform3D) -> void:
	var wood := _shade(WOOD)
	var cloth: Color = Houses.paint(rng.randf()) * 1.6
	for x: float in [-1.15, 1.15]:
		soup.box_at(at, Vector3(x, 0.0, -0.6), Vector3(0.08, 2.5, 0.08), wood)
		soup.box_at(at, Vector3(x, 0.0, 0.6), Vector3(0.08, 2.05, 0.08), wood)
	soup.box_at(at, Vector3(0.0, 0.82, 0.0), Vector3(2.3, 0.07, 1.05), wood)
	soup.box_at(at, Vector3(0.0, 0.25, 0.5), Vector3(2.3, 0.57, 0.03), _shade(SACK * 1.2, 0.1))
	# Wares in trays.
	for i in 4:
		for j in 2:
			if rng.randf() < 0.85:
				soup.box_at(at, Vector3(i * 0.55 - 0.82, 0.89, j * 0.46 - 0.23), Vector3(0.46, rng.randf_range(0.08, 0.22), 0.38), _shade(WARES[rng.randi() % WARES.size()], 0.15))
	var from := at * Vector3(0.0, 2.55, -0.85)
	var fall := at.basis.z * 1.9 - at.basis.y * 0.52
	soup.box(from + fall * 0.5, at.basis.x * 2.7, fall.cross(at.basis.x).normalized() * 0.035, fall, cloth, Soup.stripes(5.0))
	soup.box(from + fall - at.basis.y * 0.1, at.basis.x * 2.7, at.basis.y * 0.2, at.basis.z * 0.03, cloth, Soup.stripes(5.0))
	if rng.randf() < 0.5:
		_barrel(at, Vector3(rng.randf_range(1.5, 1.8) * (1.0 if rng.randf() < 0.5 else -1.0), 0.0, rng.randf_range(-0.3, 0.3)))
	if rng.randf() < 0.5:
		var side := 1.0 if rng.randf() < 0.5 else -1.0
		soup.box_at(at, Vector3(side * 1.65, 0.0, -0.5), Vector3(0.6, 0.5, 0.6), _shade(WOOD * 1.5), Soup.bands(4.0), rng.randf_range(-0.3, 0.3))
	_solid(at, Vector3.ZERO, Vector3(2.3, 0.9, 1.05))
	_solid(at, Vector3(0.0, 2.1, 0.1), Vector3(2.7, 0.45, 1.9))


# --- Where they go ---------------------------------------------------------------

## Things standing against the walls of one house.
func _by_walls(h: Dictionary) -> void:
	var kind: String = h["kind"]
	var c: Vector3 = h["c"]
	var outside := Vector2(c.x, c.z).length() > Houses.CITY_EDGE
	if outside and c.length() > 9000.0:
		return
	# [what, how likely] for each kind of house.
	var menu: Array
	match kind:
		"dwelling":
			menu = [["bench", 0.22], ["planter", 0.15], ["pots", 0.28], ["barrels", 0.15], ["crates", 0.1], ["woodpile", 0.1]]
		"townhouse", "official", "healing":
			menu = [["planter", 0.5], ["bench", 0.22], ["pots", 0.28]]
		"shop":
			menu = [["crates", 0.3], ["baskets", 0.3], ["barrels", 0.2], ["sacks", 0.2]]
		"workshop", "storage":
			menu = [["barrels", 0.32], ["crates", 0.28], ["sacks", 0.15], ["woodpile", 0.13], ["cart", 0.12]]
		"hospitality":
			menu = [["bench", 0.3], ["barrels", 0.4], ["cart", 0.15], ["planter", 0.15]]
		"rural":
			menu = [["woodpile", 0.22], ["barrels", 0.18], ["bench", 0.2], ["cart", 0.1], ["trough", 0.08], ["pots", 0.17], ["well", 0.05]]
		"farms":
			menu = [["woodpile", 0.25], ["cart", 0.18], ["haystack", 0.2], ["trough", 0.15], ["barrels", 0.22]]
		_:
			menu = [["planter", 1.0]]
	var chance := 0.34 if kind in ["shop", "workshop", "hospitality", "rural"] else (0.12 if kind in ["civic", "citadel", "storage"] else 0.24)
	for wall: Dictionary in h["walls"]:
		var n: Vector3 = wall["n"]
		var along: Vector3 = wall["along"]
		var half: float = wall["half"]
		var foot: Vector3 = c + n * wall["run"]
		var cw: float = half * 2.0 / wall["cols"]
		var door_x: float = (wall["door"] + 0.5) * cw - half if wall["door"] >= 0 else 1e9
		for attempt in maxi(1, int(half * 2.0 / 5.0)):
			if rng.randf() > chance:
				continue
			var x := rng.randf_range(-half + 1.0, half - 1.0) if half > 1.2 else 0.0
			if absf(x - door_x) < 1.7:
				continue
			var pick := rng.randf()
			var what := ""
			for item: Array in menu:
				pick -= item[1]
				if pick <= 0.0:
					what = item[0]
					break
			if what.is_empty():
				continue
			var big := what in ["cart", "haystack", "well"]
			var out := 0.55
			if what == "cart":
				out = 1.5
			elif what == "haystack":
				out = 4.0
			elif what == "well":
				out = 6.0
			var p := foot + along * x + n * out
			# Room to stand, and the street beyond left open.
			if not clear_at(p, 2.2 if big else 0.5, 9.0 if big else 4.5, h):
				continue
			if houses.inside_block(p + n * 2.8 + Vector3(0.0, 0.5, 0.0), h, 0.3):
				continue
			var at := _frame(p, n)
			match what:
				"bench":
					_bench(at, Vector3(0.0, 0.0, -0.2))
				"planter":
					_planter(at)
					if absf(door_x) < 1e8 and rng.randf() < 0.5:
						# One either side of the door.
						var q := foot + along * (door_x + (1.1 if x < door_x else -1.1)) + n * out
						if clear_at(q, 0.5, 4.5, h):
							_planter(_frame(q, n))
				"pots":
					_pots(at)
				"barrels":
					_barrels(at)
				"crates":
					_crates(at)
				"sacks":
					_sacks(at)
				"baskets":
					_baskets(at)
				"woodpile":
					_woodpile(_frame(foot + along * x + n * 0.28, n))
				"trough":
					_trough(at)
				"cart":
					_cart(_frame(p, n).rotated_local(Vector3.UP, rng.randf_range(-0.2, 0.2) + (PI if rng.randf() < 0.5 else 0.0)))
				"haystack":
					_haystack(at)
				"well":
					_well(at)


## A washing line from this house to the one across the alley.
func _washing(h: Dictionary) -> void:
	if not h["kind"] in ["dwelling", "rural", "workshop"]:
		return
	var c: Vector3 = h["c"]
	for wall: Dictionary in h["walls"]:
		if rng.randf() > 0.1:
			continue
		var n: Vector3 = wall["n"]
		var half: float = wall["half"]
		var from: Vector3 = c + n * wall["run"] + wall["along"] * rng.randf_range(-half, half) * 0.7
		# Walk out until the next house.
		var gap := 0.0
		var other := {}
		for k in range(5, 19):
			other = houses.block_at(from + n * k * 0.5 + Vector3(0.0, 1.5, 0.0), h)
			if not other.is_empty():
				gap = k * 0.5
				break
		if gap < 3.0 or not other.has("eave"):
			continue
		var y := minf(c.y + h["eave"], other["c"].y + other["eave"]) - 0.7
		var middle := from + n * gap * 0.5
		if y - c.y < 4.4 or absf(other["c"].y - c.y) > 1.0 or houses.near_lap(middle, 16.0) or not houses.open_ground(middle, h, 0.5):
			continue
		if middle.y > 205.0 and middle.x > 96.0:
			continue
		from.y = y
		var count := maxi(2, int(gap / 0.75))
		const SAG := 0.22
		soup.box(from + n * gap * 0.25 - Vector3(0.0, SAG * 0.5, 0.0), n * gap * 0.5 - Vector3(0.0, SAG, 0.0), Vector3(0.0, 0.025, 0.0), Vector3.UP.cross(n) * 0.025, Color(0.5, 0.47, 0.4))
		soup.box(from + n * gap * 0.75 - Vector3(0.0, SAG * 0.5, 0.0), n * gap * 0.5 + Vector3(0.0, SAG, 0.0), Vector3(0.0, 0.025, 0.0), Vector3.UP.cross(n) * 0.025, Color(0.5, 0.47, 0.4))
		for i in count:
			if rng.randf() < 0.3:
				continue
			var t := (i + 0.5) / count
			var wide := rng.randf_range(0.35, 0.62)
			var tall := rng.randf_range(0.45, 0.95)
			var drop := SAG * (1.0 - absf(t * 2.0 - 1.0))
			# Blown a little out of true.
			var hang := (Vector3.DOWN + Vector3.UP.cross(n) * rng.randf_range(-0.12, 0.12)).normalized()
			soup.box(from + n * gap * t - Vector3(0.0, drop, 0.0) + hang * tall * 0.5, n * wide, hang * tall, n.cross(hang) * 0.02, _shade(CLOTHS[rng.randi() % CLOTHS.size()], 0.1))


## Benches against a public fountain, and a lamp.
func _by_fountain(node: MeshInstance3D) -> void:
	var box := node.global_transform * node.get_aabb()
	if box.size.x > 8.0 or box.size.z > 8.0:
		return
	var centre := Vector3(box.get_center().x, box.position.y, box.get_center().z)
	var reach := maxf(box.size.x, box.size.z) * 0.5
	for k in 4:
		var out := Vector3(1.0, 0.0, 0.0).rotated(Vector3.UP, k * PI * 0.5)
		var p := centre + out * (reach + 0.45)
		if rng.randf() < 0.6 and clear_at(p, 0.6, 5.0):
			_bench(_frame(p, out))
	var corner := centre + Vector3(reach + 0.5, 0.0, reach + 0.5)
	if clear_at(corner, 0.6, 8.0):
		_lamp_post(_frame(corner, Vector3.BACK))


## Stalls, lamps and benches in a square. A market is full of stalls; other
## squares have a few.
func _in_square(node: MeshInstance3D, market: bool) -> void:
	# The square's corners, from its mesh.
	var seen := {}
	for vertex in node.mesh.get_faces():
		var p := node.global_transform * vertex
		var flat := Vector3(p.x, 0.0, p.z).snappedf(0.05)
		seen[flat] = maxf(p.y, seen.get(flat, -INF))
	if seen.size() != 4:
		return
	var corners: Array = seen.keys()
	var y: float = seen[corners[0]]
	var c0: Vector3 = corners[0]
	var rest: Array = corners.slice(1)
	rest.sort_custom(func(p: Vector3, q: Vector3) -> bool: return p.distance_squared_to(c0) < q.distance_squared_to(c0))
	var short: Vector3 = rest[0] - c0
	var long: Vector3 = rest[1] - c0
	var centre: Vector3 = (c0 + rest[2]) * 0.5 + Vector3(0.0, y, 0.0)
	var u := long.normalized()
	var v := short.normalized()
	var half_u := long.length() * 0.5
	var half_v := short.length() * 0.5
	# Rows of stalls facing each other across aisles.
	var rows := [-half_v + 3.0, -4.0, 4.0, half_v - 3.0]
	for r in rows.size():
		var facing: Vector3 = v if r % 2 == 0 else -v
		var x := -half_u + 3.5
		while x < half_u - 3.0:
			var p: Vector3 = centre + u * (x + rng.randf_range(-0.3, 0.3)) + v * rows[r]
			x += 4.3
			if rng.randf() > (0.72 if market else 0.25):
				continue
			if Vector2(p.x - centre.x, p.z - centre.z).length() < 8.5:
				continue
			if clear_at(p, 2.0, 11.0):
				_stall(_frame(p, facing).rotated_local(Vector3.UP, rng.randf_range(-0.06, 0.06)))
	for su: float in [-1.0, 1.0]:
		for sv: float in [-1.0, 1.0]:
			var p := centre + u * su * (half_u - 1.5) + v * sv * (half_v - 1.5)
			if clear_at(p, 0.6, 8.0):
				_lamp_post(_frame(p, u))
			var q := centre + u * su * 5.5 + v * sv * 5.5
			if clear_at(q, 1.0, 8.0):
				if market and rng.randf() < 0.5:
					_cart(_frame(q, u).rotated_local(Vector3.UP, rng.randf() * TAU))
				elif market:
					_barrels(_frame(q, u))
				else:
					_bench(_frame(q, (q - centre).normalized()))
