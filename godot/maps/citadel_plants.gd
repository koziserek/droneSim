extends "res://maps/vegetation.gd"
## Where plants grow on the citadel map: orchards in rows, trees along the
## streams, by the farms and in the hedgerows, hedges between fields, reeds
## by the water, cypresses and pines in the city's gardens, and grass,
## flowers and crops on the open land. `vegetation.gd` does the drawing.

const Land := preload("res://maps/citadel_land.gd")
const Waterworks := preload("res://maps/citadel_water.gd")
## Tint of the white tree's leaves: far over white, to bleach the green.
const WHITE_LEAVES := Color(4.2, 2.5, 10.0)

## Nothing is planted on the open land nearer the city than this, to keep
## the gate and the walls clear.
const CITY_EDGE := 600.0
## Roads and streams are indexed this far from the city each way.
const INDEXED := 9000.0
const INDEX_CELL := 128.0
## Hedges and their trees reach this far out.
const HEDGES_TO := 9000.0
const TREES_TO := 7000.0
## The mountain's foot, see citadel.gd.
const MOUNTAIN_CENTRE := Vector2(-2300.0, 0.0)
const MOUNTAIN_FOOT := 1700.0
## The middle of each tier's street, as a distance from the city's centre:
## the race runs along these, so nothing stands within `LANE` of them.
const STREETS := [429.0, 364.0, 301.0, 239.0, 179.0, 117.0]
const LANE := 8.0

var _map: Node3D
## Every house and other block of the map, see citadel_houses.gd.
var _houses: RefCounted
var _land: Land
## Triangles of road and stream: cell -> [[a, b, c (x, z)], ...].
var _ways := {}
## What grows on each plot of the farmland (see `Land.plot_at`): an index
## into `Land.PLOT_USES`, 0 for none.
var _uses := PackedByteArray()
## Ground cover for each of those uses, and for land that is no plot.
var _use_cover := PackedInt32Array()
var _rough := -1
## Land lower than this is under the river.
var _shore := -INF


func grow(map: Node3D) -> void:
	_map = map
	_land = map._shaped_land()
	_houses = map.get("_houses")
	height_at = _land.height
	cover_at = _cover
	_shore = _land.river_level + 1.0
	var model: Node3D = map.model
	_rng.seed = 3
	_uses.resize(Land.PLOT_COLUMNS * Land.PLOT_RINGS)
	for ring in Land.PLOT_RINGS:
		for column in Land.PLOT_COLUMNS:
			_uses[ring * Land.PLOT_COLUMNS + column] = _land.plot_use(column, ring)

	# What covers the ground. Grass and grain are given the colour of the
	# ground they stand on, which field.gdshader draws in these colours.
	var crops := {"": Color(0.17, 0.20, 0.085).srgb_to_linear()}
	for use in Land.PLOT_USES.size():
		if use > 0:
			crops[Land.PLOT_USES[use]] = _land.crop_colour(use)
	var flowers := Color(0.6, 0.6, 0.6)
	var daisies := {"tile": Cover.DAISY, "share": 1.6, "tall": [0.28, 0.45], "wide": 1.1, "patchy": true, "tint": flowers}
	var poppies := {"tile": Cover.POPPY, "share": 1.2, "tall": [0.35, 0.6], "wide": 1.0, "patchy": true, "reach": 95.0, "tint": flowers}
	var grass := func(ground: Color, share: float) -> Dictionary:
		return {"tile": Cover.GRASS, "share": share, "tall": [0.18, 0.42], "wide": 1.7, "tint": tint_for(Cover.GRASS, ground, 1.25)}
	var seed_grass := func(ground: Color, share: float) -> Dictionary:
		return {"tile": Cover.SEED_GRASS, "share": share, "tall": [0.45, 0.8], "wide": 0.9, "reach": 110.0, "tint": tint_for(Cover.SEED_GRASS, ground, 1.5)}
	var weeds := func(ground: Color, share: float) -> Dictionary:
		return {"tile": Cover.WEED, "share": share, "tall": [0.2, 0.45], "wide": 1.4, "tint": tint_for(Cover.WEED, ground, 1.1)}
	var pasture: Color = crops["flat_pasture"]
	var orchard: Color = crops["flat_orchard"]
	var plain: Color = crops[""]
	var covers := {
		"flat_pasture": add_cover(4.5, [grass.call(pasture, 10.0), seed_grass.call(pasture, 2.0), daisies, poppies], 0.0003),
		"flat_orchard": add_cover(4.5, [grass.call(orchard, 10.0), seed_grass.call(orchard, 2.5), daisies, weeds.call(orchard, 1.0)], 0.0),
		"flat_grain": add_cover(4.0, [
			{"tile": Cover.GRAIN, "share": 12.0, "tall": [0.7, 1.0], "wide": 0.9, "reach": 120.0, "tint": tint_for(Cover.GRAIN, crops["flat_grain"], 1.2)},
			{"tile": Cover.POPPY, "share": 0.8, "tall": [0.6, 0.85], "wide": 0.7, "patchy": true, "reach": 100.0, "tint": flowers}]),
		"flat_spring": add_cover(1.8, [
			{"tile": Cover.CROP, "share": 8.0, "tall": [0.25, 0.5], "wide": 1.2, "tint": Color(0.5, 0.6, 0.5)},
			{"tile": Cover.WEED, "share": 1.0, "tall": [0.15, 0.3], "wide": 1.4, "tint": Color(0.5, 0.55, 0.5)}]),
		"flat_fallow": add_cover(0.8, [
			{"tile": Cover.WEED, "share": 3.0, "tall": [0.15, 0.4], "wide": 1.4, "tint": Color(0.5, 0.5, 0.45)},
			{"tile": Cover.GRASS, "share": 3.0, "tall": [0.15, 0.35], "wide": 1.5, "tint": Color(0.7, 0.6, 0.45)},
			{"tile": Cover.SEED_GRASS, "share": 1.0, "tall": [0.4, 0.7], "wide": 0.9, "tint": Color(0.7, 0.6, 0.45)}], 0.0002),
		"flat_garden": add_cover(1.6, [
			{"tile": Cover.CROP, "share": 6.0, "tall": [0.3, 0.6], "wide": 1.2, "tint": Color(0.45, 0.6, 0.45)},
			{"tile": Cover.WEED, "share": 2.0, "tall": [0.2, 0.4], "wide": 1.4, "tint": Color(0.5, 0.55, 0.5)}]),
	}
	_rough = add_cover(4.0, [grass.call(plain, 8.0), seed_grass.call(plain, 5.0), daisies, poppies, weeds.call(plain, 1.0)], 0.0012)
	var turf := Color(0.10, 0.19, 0.05).srgb_to_linear()
	var lawn := add_cover(4.5, [{"tile": Cover.GRASS, "share": 10.0, "tall": [0.10, 0.24], "wide": 2.2, "tint": tint_for(Cover.GRASS, turf, 1.25)},
			{"tile": Cover.DAISY, "share": 1.0, "tall": [0.2, 0.3], "wide": 1.1, "patchy": true, "tint": flowers}])
	for use in Land.PLOT_USES:
		_use_cover.append(covers.get(use, _rough))

	for layer in ["roads", "flat_rills"]:
		var node := model.find_child(layer, true, false) as MeshInstance3D
		if node:
			_index(node)

	_plant_plots()
	_plant_streams(model)
	_plant_farms(model)
	_plant_gardens(map._gardens, lawn)
	# The white tree in the court of the fountain: old, broad and pale.
	plant(&"oak", Waterworks.WHITE_TREE + Vector3(0.0, 0.4, 0.0), 8.5, 9.5, WHITE_LEAVES)
	commit()


## The plot of farmland at (x, z): [what grows on it (an index into
## `Land.PLOT_USES`), metres inside its edge]. Between plots, where the
## ground is left as grass, the second is below nought. As field.gdshader
## draws them.
func _plot(x: float, z: float) -> Array:
	var cell := Land.plot_at(x, z)
	if cell.x < 0:
		return [0, -1.0]
	var r := sqrt(x * x + z * z)
	var inner := Land.PLOTS_FROM + cell.y * Land.PLOT_DEPTH
	var count := _columns(cell.y)
	var along := (rad_to_deg(atan2(-z, x)) + Land.PLOT_SECTOR) / (2.0 * Land.PLOT_SECTOR) * count
	var edge := minf(minf(r - inner, inner + Land.PLOT_DEPTH - r),
			minf(fposmod(along, 1.0), 1.0 - fposmod(along, 1.0)) * deg_to_rad(2.0 * Land.PLOT_SECTOR) / count * r) - Land.PLOT_GAP
	return [_uses[cell.y * Land.PLOT_COLUMNS + cell.x], edge]


## How many plots there are round ring `ring`.
func _columns(ring: int) -> int:
	return maxi(1, int(deg_to_rad(2.0 * Land.PLOT_SECTOR) * (Land.PLOTS_FROM + (ring + 0.5) * Land.PLOT_DEPTH) / Land.PLOT_LENGTH))


## The place at distance `r` from the city on plot boundary `along` (in
## plots, counted round the ring) of a ring with `count` plots.
func _on_ring(r: float, along: float, count: int) -> Vector2:
	var bearing := deg_to_rad(along / count * 2.0 * Land.PLOT_SECTOR - Land.PLOT_SECTOR)
	return Vector2(r * cos(bearing), -r * sin(bearing))


## What covers open ground at (x, z), for `cover_at`: nothing in the city,
## on the mountain, on roads, in streams, under the river, or inside a
## building or within a metre of its walls. Trees and hedges keep off
## wherever this says nothing grows.
func _cover(x: float, z: float) -> int:
	var d := x * x + z * z
	if d < 480.0 * 480.0 or Vector2(x, z).distance_squared_to(MOUNTAIN_CENTRE) < MOUNTAIN_FOOT * MOUNTAIN_FOOT:
		return -1
	var p := Vector2(x, z)
	for way in _ways.get(Vector2i((p / INDEX_CELL).floor()), []):
		if Geometry2D.point_is_inside_triangle(p, way[0], way[1], way[2]):
			return -1
	var h := _land.height(x, z)
	if h < _shore:
		return -1
	if _houses != null and _houses.inside_block(Vector3(x, h + 1.0, z), {}, 1.0):
		return -1
	var plot := _plot(x, z)
	return _use_cover[plot[0]] if plot[1] > 0.0 else _rough


## True where a tree may not stand: on or beside a road or stream, in the
## river, too near the city, or on a steep bank.
func _barred(x: float, z: float) -> bool:
	if x * x + z * z < CITY_EDGE * CITY_EDGE:
		return true
	var h := _land.height(x, z)
	for offset in [Vector2.ZERO, Vector2(5, 0), Vector2(-5, 0), Vector2(0, 5), Vector2(0, -5)]:
		if _cover(x + offset.x, z + offset.y) < 0 or absf(_land.height(x + offset.x, z + offset.y) - h) > 2.5:
			return true
	return false


## Remember the triangles of a greybox layer that is not ground.
func _index(node: MeshInstance3D) -> void:
	var faces := node.mesh.get_faces()
	var xf := node.global_transform
	for t in faces.size() / 3:
		var corners: Array[Vector2] = []
		for k in 3:
			var v := xf * faces[t * 3 + k]
			corners.append(Vector2(v.x, v.z))
		var lo := corners[0].min(corners[1]).min(corners[2])
		var hi := corners[0].max(corners[1]).max(corners[2])
		if hi.x < -INDEXED or hi.y < -INDEXED or lo.x > INDEXED or lo.y > INDEXED:
			continue
		for cz in range(floori(lo.y / INDEX_CELL), floori(hi.y / INDEX_CELL) + 1):
			for cx in range(floori(lo.x / INDEX_CELL), floori(hi.x / INDEX_CELL) + 1):
				var key := Vector2i(cx, cz)
				if not _ways.has(key):
					_ways[key] = []
				_ways[key].append([corners[0], corners[1], corners[2]])


func _leaf_tint(light: float) -> Color:
	var g := lerpf(0.72, 1.12, light * _rng.randf()) * (1.0 - 0.15 * _rng.randf())
	return Color(g * _rng.randf_range(0.85, 1.2), g, g * _rng.randf_range(0.7, 1.0))


func _foot(x: float, z: float) -> Vector3:
	return Vector3(x, _land.height(x, z), z)


## Plot by plot: orchards in rows, a few trees in the pastures, and round
## some plots hedges with trees standing in them or a row of poplars.
func _plant_plots() -> void:
	const SPACING := 11.0
	for ring in Land.PLOT_RINGS:
		var inner: float = Land.PLOTS_FROM + ring * Land.PLOT_DEPTH
		if inner > HEDGES_TO:
			break
		var count := _columns(ring)
		for column in mini(count, Land.PLOT_COLUMNS):
			var use := _uses[ring * Land.PLOT_COLUMNS + column]
			var plot_rng := RandomNumberGenerator.new()
			plot_rng.seed = hash(Vector2i(column, ring))
			var middle := _on_ring(inner + Land.PLOT_DEPTH * 0.5, column + 0.5, count)
			# Metres along the ring for one plot, at its inner edge.
			var width := deg_to_rad(2.0 * Land.PLOT_SECTOR) / count * inner
			if Land.PLOT_USES[use] == "flat_orchard" and middle.length() < 5000.0:
				# Each orchard its own shade of green.
				var shade := plot_rng.randf_range(0.82, 1.1)
				var warm := plot_rng.randf_range(0.9, 1.15)
				var r := inner + Land.PLOT_GAP + 4.0
				while r < inner + Land.PLOT_DEPTH - Land.PLOT_GAP - 3.0:
					var room := deg_to_rad(2.0 * Land.PLOT_SECTOR) / count * r - 2.0 * Land.PLOT_GAP - 7.0
					var trees := int(room / SPACING)
					for i in trees + 1:
						var along := column + 0.5 + (i - trees * 0.5) * SPACING / (room + 2.0 * Land.PLOT_GAP + 7.0)
						var p := _on_ring(r, along, count) + Vector2(_rng.randf_range(-1.0, 1.0), _rng.randf_range(-1.0, 1.0))
						var roll := _rng.randf()
						var size := _rng.randf_range(4.0, 6.0)
						var g := shade * _rng.randf_range(0.85, 1.1)
						if roll < 0.06 or _barred(p.x, p.y):
							continue
						plant(&"orchard", _foot(p.x, p.y), size, size * 1.15, Color(g * warm, g, g * 0.85))
					r += SPACING
			elif Land.PLOT_USES[use] == "flat_pasture" and middle.length() < TREES_TO:
				for i in plot_rng.randi_range(0, 3):
					var p := _on_ring(inner + plot_rng.randf_range(30.0, Land.PLOT_DEPTH - 30.0), column + plot_rng.randf_range(0.15, 0.85), count)
					var size := plot_rng.randf_range(9.0, 15.0)
					if not _barred(p.x, p.y):
						plant(&"oak", _foot(p.x, p.y), size, size * 1.05, _leaf_tint(0.8))
			# The strips along this plot's inner edge and its first side.
			var inner_use := _uses[(ring - 1) * Land.PLOT_COLUMNS + mini(int((column + 0.5) / count * _columns(ring - 1)), Land.PLOT_COLUMNS - 1)] if ring > 0 else 0
			var side_use := _uses[ring * Land.PLOT_COLUMNS + column - 1] if column > 0 else 0
			if use > 0 or inner_use > 0:
				var pieces := maxi(int(width / 40.0), 1)
				var edge: Array[Vector2] = []
				for i in pieces + 1:
					edge.append(_on_ring(inner, column + float(i) / pieces, count))
				_edge(edge, plot_rng)
			if use > 0 or side_use > 0:
				var edge: Array[Vector2] = []
				for i in 9:
					edge.append(_on_ring(inner + 6.0 + (Land.PLOT_DEPTH - 12.0) * i / 8.0, column, count))
				_edge(edge, plot_rng)


## One edge between plots, as a run of points: left bare, hedged with trees
## in the hedge, or a row of poplars.
func _edge(points: Array[Vector2], rng: RandomNumberGenerator) -> void:
	var roll := rng.randf()
	if roll > 0.45:
		return
	var poplars := roll < 0.04
	var tint := _leaf_tint(0.8) * Color(1.05, 1.08, 0.9)
	var next_tree := rng.randf_range(10.0, 60.0)
	for i in points.size() - 1:
		var a := points[i]
		var b := points[i + 1]
		var mid := (a + b) * 0.5
		var length := a.distance_to(b)
		var wooded := mid.length() < TREES_TO
		# Gaps where a road or a stream crosses, and by the city.
		if _cover(mid.x, mid.y) < 0 or _cover(a.x, a.y) < 0 or _cover(b.x, b.y) < 0 or mid.length() < CITY_EDGE + 40.0:
			continue
		if absf(_land.height(a.x, a.y) - _land.height(b.x, b.y)) > length * 0.35:
			continue
		if not poplars:
			add_line(a, b, Line.HEDGE)
		var t := next_tree
		while t < length:
			var p := a.lerp(b, t / length)
			if poplars:
				t += 7.0
				if wooded and not _barred(p.x, p.y):
					plant(&"poplar", _foot(p.x, p.y), rng.randf_range(15.0, 20.0), 0.0, tint * rng.randf_range(0.9, 1.05))
				continue
			t += rng.randf_range(25.0, 110.0)
			var size := rng.randf_range(7.0, 13.0)
			var ash := rng.randf() < 0.3
			if wooded and not _barred(p.x, p.y):
				plant(&"ash" if ash else &"oak", _foot(p.x, p.y), size * (1.25 if ash else 1.0), size * (0.85 if ash else 1.0), _leaf_tint(0.8))
		next_tree = t - length


## Willows, alders and poplars along the streams, and reeds at their edges.
func _plant_streams(model: Node3D) -> void:
	var rills := model.find_child("flat_rills", true, false) as MeshInstance3D
	if rills == null:
		return
	var faces := rills.mesh.get_faces()
	var xf := rills.global_transform
	var edges := {}
	for t in faces.size() / 3:
		var a := xf * faces[t * 3]
		var b := xf * faces[t * 3 + 1]
		var c := xf * faces[t * 3 + 2]
		if ((a + b + c) / 3.0).length() > 7000.0:
			continue
		var corners := [a, b, c]
		for k in 3:
			var p := Vector2(corners[k].x, corners[k].z).snappedf(0.25)
			var q := Vector2(corners[(k + 1) % 3].x, corners[(k + 1) % 3].z).snappedf(0.25)
			var key := [p, q] if p < q else [q, p]
			edges[key] = edges.get(key, 0) + 1
		var longest := maxf((b - a).length(), maxf((c - b).length(), (a - c).length()))
		for k in int(longest / 30.0 + _rng.randf()):
			var u := _rng.randf()
			var v := _rng.randf()
			if u + v > 1.0:
				u = 1.0 - u
				v = 1.0 - v
			var p := a + (b - a) * u + (c - a) * v
			var away := Vector3(_rng.randf_range(-1.0, 1.0), 0.0, _rng.randf_range(-1.0, 1.0)).normalized()
			p += away * _rng.randf_range(7.0, 16.0)
			var size := _rng.randf_range(8.0, 15.0)
			var roll := _rng.randf()
			var tint := _leaf_tint(0.7)
			if _barred(p.x, p.z):
				continue
			if roll < 0.25:
				plant(&"poplar", _foot(p.x, p.z), size * 1.4, 0.0, tint * Color(1.05, 1.08, 0.9))
			elif roll < 0.6:
				plant(&"ash", _foot(p.x, p.z), size * 1.1, size * 0.8, tint)
			else:
				plant(&"oak", _foot(p.x, p.z), size, size * 0.95, tint)
	for key in edges:
		# Along the banks, not across the stream where two pieces of it meet.
		if edges[key] == 1 and key[0].distance_to(key[1]) > 2.0:
			add_line(key[0], key[1], Line.REEDS)


## Shade trees by farmsteads and village houses.
func _plant_farms(model: Node3D) -> void:
	for mesh_name in ["farmsteads", "village_houses"]:
		var houses := model.find_child(mesh_name, true, false) as MeshInstance3D
		if houses == null:
			continue
		for box in _map._boxes(houses):
			var c: Vector3 = box["center"]
			var roll := _rng.randf()
			var away := Vector3(_rng.randf_range(-1.0, 1.0), 0.0, _rng.randf_range(-1.0, 1.0)).normalized()
			var size := _rng.randf_range(9.0, 16.0)
			var p: Vector3 = c + away * (float(box["half_long"]) + _rng.randf_range(6.0, 14.0))
			var tint := _leaf_tint(0.8)
			if c.length() > 7000.0 or roll > 0.6 or _barred(p.x, p.z):
				continue
			plant(&"ash" if roll < 0.2 else &"oak", _foot(p.x, p.z), size * (1.2 if roll < 0.2 else 1.0), size * (0.85 if roll < 0.2 else 1.0), tint)


## The city's gardens: lawn, cypresses, pines and fruit trees, bushes.
func _plant_gardens(gardens: Array, lawn: int) -> void:
	for garden: MeshInstance3D in gardens:
		var faces := garden.mesh.get_faces()
		var xf := garden.global_transform
		for t in faces.size() / 3:
			var a := xf * faces[t * 3]
			var b := xf * faces[t * 3 + 1]
			var c := xf * faces[t * 3 + 2]
			if absf((b - a).cross(c - a).normalized().y) < 0.9:
				continue
			var area := (b - a).cross(c - a).length() * 0.5
			add_cover_triangle(a, b, c, lawn)
			for k in maxi(int(area / 40.0), 1):
				var p := _point_in(a, b, c)
				var roll := _rng.randf()
				var size := _rng.randf_range(7.0, 11.0)
				var shade := 1.0 - _rng.randf() * 0.3
				if _in_lane(p):
					continue
				if roll < 0.5:
					plant(&"cypress", p, size, size * _rng.randf_range(0.17, 0.23), Color(shade, shade, shade))
				elif roll < 0.7:
					plant(&"pine", p, size, size * 0.85, Color(shade, shade, shade))
				else:
					plant(&"orchard", p, size * 0.55, size * 0.62, _leaf_tint(1.0))
			for k in int(area / 22.0 + _rng.randf()):
				var p := _point_in(a, b, c)
				var wide := _rng.randf_range(1.0, 2.2)
				var tall := wide * _rng.randf_range(0.6, 0.9)
				if not _in_lane(p):
					add_bush(p - Vector3(0.0, 0.1, 0.0), wide, tall, _bush_tint(_rng))


## True on the line the race takes along a tier's street.
func _in_lane(p: Vector3) -> bool:
	var r := Vector2(p.x, p.z).length()
	for street in STREETS:
		if absf(r - street) < LANE:
			return true
	return false


## A random point inside a triangle.
func _point_in(a: Vector3, b: Vector3, c: Vector3) -> Vector3:
	var u := _rng.randf()
	var v := _rng.randf()
	if u + v > 1.0:
		u = 1.0 - u
		v = 1.0 - v
	return a + (b - a) * u + (c - a) * v
