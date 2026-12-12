extends RefCounted
## The shape of the open land around the citadel.
##
## The greybox models the plain flat. `citadel/tools/build_land.py` gives it
## a shape (a fall to the river, stream valleys, rolling ground, hills on the
## horizon) and writes it to `citadel/land/land.bin` as three square grids of
## heights, each wider and coarser than the one before. This script reads
## them, answers `height(x, z)`, draws the ground from them, and moves what
## the greybox put on the flat plain (roads, streams, villages, farmsteads,
## the out-wall, the river) onto the new ground before the map dresses it.
##
## Within 680 m of the city's centre the land is the greybox's, untouched.

const FILE := "res://maps/citadel/land/land.bin"
## The greybox's ground level: what `height` returns where nothing changed.
const GROUND := -0.3
## Flat things on the ground are cut into pieces no longer than this before
## they are laid on it, m.
const DRAPE_PIECE := 12.0
## The farmland's rings of plots, as the generator lays them out: the first
## ring's inner radius, a ring's depth, a plot's length along the ring, the
## bare strip round each plot, and the sector they fill (degrees either side
## of east).
const PLOTS_FROM := 550.0
const PLOT_DEPTH := 320.0
const PLOT_LENGTH := 340.0
const PLOT_GAP := 7.0
const PLOT_SECTOR := 112.0
const PLOT_RINGS := 64
const PLOT_COLUMNS := 256
const PLOT_USES := ["", "flat_grain", "flat_spring", "flat_fallow", "flat_pasture", "flat_garden", "flat_orchard"]

## Water level of the great river, m.
var river_level := -38.0

var _sizes: Array[int] = []
var _halves: Array[float] = []
var _grids: Array[PackedFloat32Array] = []
var _plot_map: Image
var _plot_crop := PackedVector3Array()
var _plot_rows := PackedFloat32Array()
var _plot_bare := PackedFloat32Array()


func _init() -> void:
	_plot_map = Image.create(PLOT_COLUMNS, PLOT_RINGS, false, Image.FORMAT_RGBA8)
	_plot_map.fill(Color(0, 0, 0, 0))
	_plot_crop.resize(PLOT_USES.size())
	_plot_rows.resize(PLOT_USES.size())
	_plot_bare.resize(PLOT_USES.size())
	var file := FileAccess.open(FILE, FileAccess.READ)
	if file == null or file.get_buffer(4).get_string_from_ascii() != "LAND":
		push_error("citadel: no land shape at %s (run citadel/tools/build_land.py); the plain stays flat" % FILE)
		return
	var levels := file.get_32()
	river_level = file.get_float()
	for k in levels:
		var n := file.get_32()
		_sizes.append(n)
		_halves.append(file.get_float())
		_grids.append(file.get_buffer(n * n * 4).to_float32_array())


## Height of the ground at (x, z), m. Exactly what is drawn and what the
## drone collides with.
func height(x: float, z: float) -> float:
	var last := _grids.size() - 1
	if last < 0:
		return GROUND
	for k in _grids.size():
		var half := _halves[k]
		if k < last and (absf(x) >= half or absf(z) >= half):
			continue
		var n := _sizes[k]
		var u := clampf((x + half) / (2.0 * half), 0.0, 1.0) * (n - 1)
		var v := clampf((z + half) / (2.0 * half), 0.0, 1.0) * (n - 1)
		var i := mini(int(u), n - 2)
		var j := mini(int(v), n - 2)
		var fx := u - i
		var fz := v - j
		var grid := _grids[k]
		var a := j * n + i
		# Each cell is two triangles split from its (i, j) corner to the
		# opposite one, as `build_ground` draws it.
		if fx >= fz:
			return grid[a] + (grid[a + 1] - grid[a]) * fx + (grid[a + n + 1] - grid[a + 1]) * fz
		return grid[a] + (grid[a + n + 1] - grid[a + n]) * fx + (grid[a + n] - grid[a]) * fz
	return GROUND


## How far the land at (x, z) has moved from the greybox's level.
func lift(x: float, z: float) -> float:
	return height(x, z) - GROUND


# --- Moving the greybox onto the land ----------------------------------------

## Lay everything the greybox put on the plain onto the shaped land. Call
## before the model is dressed: houses are then built where they now stand.
func shape(model: Node3D) -> void:
	if _grids.is_empty():
		return
	for node: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		var n := String(node.name)
		var group := String(node.get_parent().name)
		if n == "water":
			_level(node, river_level + 0.45)
		elif n == "roads" or n == "flat_rills":
			_settle_ribbons(node)
		elif n == "out_wall":
			_settle_walls(node)
		elif n.begins_with("flat_") or n == "orchard_trees":
			# Fields are drawn on the ground itself, see `add_fields`.
			pass
		elif group == "Townlands" or group == "Outworks":
			_settle(node)
	for spawn: Node3D in model.find_children("Spawn_*", "Node3D", true, false):
		var at := spawn.global_position
		if Vector2(at.x, at.z).length() > 620.0:
			spawn.global_position.y = at.y + lift(at.x, at.z)


## Put a mesh at one height throughout (the river).
func _level(node: MeshInstance3D, y: float) -> void:
	var xf := node.global_transform
	var faces := node.mesh.get_faces()
	for i in faces.size():
		var p := xf * faces[i]
		faces[i] = xf.affine_inverse() * Vector3(p.x, y, p.z)
	_replace_mesh(node, faces)


## Lay a mesh of ribbons (roads, streams) on the land. The generator makes a
## ribbon of four-cornered pieces, a-b being one end and c-e the other; they
## arrive here as two triangles each, (a, e, b) and (a, c, e). Each piece is
## cut across into short lengths. Anything else in the mesh is draped the
## general way.
func _settle_ribbons(node: MeshInstance3D) -> void:
	var xf := node.global_transform
	var faces := node.mesh.get_faces()
	for i in faces.size():
		faces[i] = xf * faces[i]
	var out := PackedVector3Array()
	var t := 0
	while t < faces.size():
		if t + 5 < faces.size() and faces[t].is_equal_approx(faces[t + 3]) and faces[t + 1].is_equal_approx(faces[t + 5]):
			var a := faces[t]
			var e := faces[t + 1]
			var b := faces[t + 2]
			var c := faces[t + 4]
			var pieces := maxi(1, ceili(maxf(a.distance_to(c), b.distance_to(e)) / DRAPE_PIECE))
			for k in pieces:
				var f0 := float(k) / pieces
				var f1 := float(k + 1) / pieces
				for p: Vector3 in [a.lerp(c, f0), b.lerp(e, f1), b.lerp(e, f0), a.lerp(c, f0), a.lerp(c, f1), b.lerp(e, f1)]:
					out.append(Vector3(p.x, p.y + lift(p.x, p.z), p.z))
			t += 6
		else:
			_drape(faces, t, t + 3, out)
			t += 3
	var inverse := xf.affine_inverse()
	for i in out.size():
		out[i] = inverse * out[i]
	_replace_mesh(node, out)


## Lay a mesh of boxes (the out-wall and its gate towers) on the land: each
## box is cut along its length into short lengths that rise and fall with
## the ground, its foot sunk a little so no gap shows under it.
func _settle_walls(node: MeshInstance3D) -> void:
	const PIECE := 24.0
	const SUNK := 2.0
	var xf := node.global_transform
	var faces := node.mesh.get_faces()
	for i in faces.size():
		faces[i] = xf * faces[i]
	var out := PackedVector3Array()
	for box in faces.size() / 36:
		var seen := {}
		for k in 36:
			seen[faces[box * 36 + k].snappedf(0.01)] = true
		if seen.size() != 8:
			_drape(faces, box * 36, box * 36 + 36, out)
			continue
		var corners: Array = seen.keys()
		corners.sort_custom(func(p: Vector3, q: Vector3) -> bool: return p.y < q.y)
		var c0: Vector3 = corners[0]
		var foot: Array = corners.slice(1, 4)
		foot.sort_custom(func(p: Vector3, q: Vector3) -> bool: return p.distance_squared_to(c0) < q.distance_squared_to(c0))
		var short_end: Vector3 = foot[0]
		var long_end: Vector3 = foot[1]
		var far_end: Vector3 = foot[2]
		var height: float = corners[7].y - c0.y
		var pieces := maxi(1, ceili(c0.distance_to(long_end) / PIECE))
		var middle := (c0 + far_end) * 0.5
		var rows: Array = []
		for k in pieces + 1:
			var f := float(k) / pieces
			var p := c0.lerp(long_end, f)
			var q := short_end.lerp(far_end, f)
			var rise_p := lift(p.x, p.z)
			var rise_q := lift(q.x, q.z)
			rows.append([p + Vector3(0.0, rise_p - SUNK, 0.0), q + Vector3(0.0, rise_q - SUNK, 0.0),
					q + Vector3(0.0, rise_q + height, 0.0), p + Vector3(0.0, rise_p + height, 0.0)])
		var across := (short_end - c0).normalized()
		var along := (long_end - c0).normalized()
		for k in pieces:
			var r0: Array = rows[k]
			var r1: Array = rows[k + 1]
			_face(out, r0[3], r0[2], r1[2], r1[3], Vector3.UP)
			_face(out, r0[0], r0[3], r1[3], r1[0], -across)
			_face(out, r0[1], r0[2], r1[2], r1[1], across)
		_face(out, rows[0][0], rows[0][1], rows[0][2], rows[0][3], -along)
		_face(out, rows[pieces][0], rows[pieces][1], rows[pieces][2], rows[pieces][3], along)
	var inverse := xf.affine_inverse()
	for i in out.size():
		out[i] = inverse * out[i]
	_replace_mesh(node, out)


## Two triangles for the four-cornered face a-b-c-d, wound to be seen from
## the side `outward` points to.
func _face(out: PackedVector3Array, a: Vector3, b: Vector3, c: Vector3, d: Vector3, outward: Vector3) -> void:
	if (c - a).cross(b - a).dot(outward) >= 0.0:
		out.append_array([a, b, c, a, c, d])
	else:
		out.append_array([a, d, c, a, c, b])


## Move a mesh onto the land. Each separate solid in it (a house, a mill, a
## quay) is lowered or raised whole, to where its lowest corner meets the
## ground. Things under 1.8 m high (yards, pens, sheepfolds) follow the ground
## instead, and are split off into a mesh of their own beside this one
## ("..._yards"), which leaves a mesh of houses nothing but whole blocks.
func _settle(node: MeshInstance3D) -> void:
	var xf := node.global_transform
	var faces := node.mesh.get_faces()
	for i in faces.size():
		faces[i] = xf * faces[i]
	var out := PackedVector3Array()
	var yards := PackedVector3Array()
	# Solids: triangles that share corners.
	var solid_of := {}
	var parent: Array[int] = []
	var ids := PackedInt32Array()
	ids.resize(faces.size())
	for i in faces.size():
		var key := faces[i].snappedf(0.02)
		if not solid_of.has(key):
			solid_of[key] = parent.size()
			parent.append(parent.size())
		ids[i] = solid_of[key]
	var find := func(i: int) -> int:
		while parent[i] != i:
			parent[i] = parent[parent[i]]
			i = parent[i]
		return i
	for t in faces.size() / 3:
		var r0: int = find.call(ids[t * 3])
		for k in [1, 2]:
			parent[find.call(ids[t * 3 + k])] = r0
	# Lowest and highest point of each solid, and the least the land
	# rose under it.
	var low := {}
	var high := {}
	var rise := {}
	for i in faces.size():
		var r: int = find.call(ids[i])
		var p := faces[i]
		low[r] = minf(low.get(r, INF), p.y)
		high[r] = maxf(high.get(r, -INF), p.y)
		rise[r] = minf(rise.get(r, INF), lift(p.x, p.z))
	for t in faces.size() / 3:
		var r: int = find.call(ids[t * 3])
		if high[r] - low[r] < 1.8:
			# Low and long (a yard, a pen, a fold's wall): follows the ground.
			_drape(faces, t * 3, t * 3 + 3, yards)
		else:
			for k in 3:
				out.append(faces[t * 3 + k] + Vector3(0.0, rise[r], 0.0))
	var inverse := xf.affine_inverse()
	if out.is_empty():
		out = yards
		yards = PackedVector3Array()
	for i in out.size():
		out[i] = inverse * out[i]
	if not yards.is_empty():
		for i in yards.size():
			yards[i] = inverse * yards[i]
		var low_things := MeshInstance3D.new()
		low_things.name = String(node.name) + "_yards"
		low_things.mesh = node.mesh
		node.get_parent().add_child(low_things)
		low_things.transform = node.transform
		_replace_mesh(low_things, yards)
	_replace_mesh(node, out)


## Cut the triangles faces[from..to) into pieces small enough to follow the
## ground and raise each corner by what the land rose there.
func _drape(faces: PackedVector3Array, from: int, to: int, out: PackedVector3Array) -> void:
	var stack: Array[Vector3] = []
	for t in range(from, to, 3):
		stack.append_array([faces[t], faces[t + 1], faces[t + 2]])
		while not stack.is_empty():
			var c: Vector3 = stack.pop_back()
			var b: Vector3 = stack.pop_back()
			var a: Vector3 = stack.pop_back()
			# Always halve the longest edge: neighbours then split the edge
			# they share at the same point and no gap opens.
			var ab := Vector2(b.x - a.x, b.z - a.z).length_squared()
			var bc := Vector2(c.x - b.x, c.z - b.z).length_squared()
			var ca := Vector2(a.x - c.x, a.z - c.z).length_squared()
			var longest := maxf(ab, maxf(bc, ca))
			if longest <= DRAPE_PIECE * DRAPE_PIECE:
				for p: Vector3 in [a, b, c]:
					out.append(Vector3(p.x, p.y + lift(p.x, p.z), p.z))
			elif longest == ab:
				var m := (a + b) * 0.5
				stack.append_array([a, m, c, m, b, c])
			elif longest == bc:
				var m := (b + c) * 0.5
				stack.append_array([a, b, m, a, m, c])
			else:
				var m := (c + a) * 0.5
				stack.append_array([a, b, m, m, b, c])


## Give a node a mesh of these triangles, flat-shaded, keeping its material.
func _replace_mesh(node: MeshInstance3D, faces: PackedVector3Array) -> void:
	var material := node.mesh.surface_get_material(0)
	var normals := PackedVector3Array()
	normals.resize(faces.size())
	for t in faces.size() / 3:
		# Godot's front faces wind clockwise.
		var n := (faces[t * 3 + 2] - faces[t * 3]).cross(faces[t * 3 + 1] - faces[t * 3]).normalized()
		normals[t * 3] = n
		normals[t * 3 + 1] = n
		normals[t * 3 + 2] = n
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = faces
	arrays[Mesh.ARRAY_NORMAL] = normals
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, material)
	node.mesh = mesh


# --- Fields ------------------------------------------------------------------

## Note the plots of one crop (the greybox's flat mesh `node`, two triangles
## a plot) so the ground can draw them, and hide the mesh. The mesh itself is
## left as it is for whoever plants the orchards from it.
func add_fields(node: MeshInstance3D, crop: Color, rows: float, bare: float) -> void:
	var use := PLOT_USES.find(String(node.name))
	node.visible = false
	node.add_to_group("no_collision")
	if use < 1:
		return
	var linear := crop.srgb_to_linear()
	_plot_crop[use] = Vector3(linear.r, linear.g, linear.b)
	_plot_rows[use] = rows
	_plot_bare[use] = bare
	var xf := node.global_transform
	var faces := node.mesh.get_faces()
	for t in faces.size() / 3:
		var c := xf * ((faces[t * 3] + faces[t * 3 + 1] + faces[t * 3 + 2]) / 3.0)
		var cell := plot_at(c.x, c.z)
		if cell.x >= 0:
			var seed := cell.x * 7919 + cell.y * 104729
			_plot_map.set_pixel(cell.x, cell.y, Color8(use, hash(seed) % 256, hash(seed + 1) % 256, 255))


## What grows on a plot: an index into PLOT_USES, 0 for nothing.
func plot_use(column: int, ring: int) -> int:
	return _plot_map.get_pixel(column, ring).r8


## The colour (linear) the ground draws a use of land in.
func crop_colour(use: int) -> Color:
	var crop: Vector3 = _plot_crop[use]
	return Color(crop.x, crop.y, crop.z)


## Which plot of the farmland (column along its ring, ring) a point is in,
## or (-1, -1) outside the rings.
static func plot_at(x: float, z: float) -> Vector2i:
	var r := Vector2(x, z).length()
	var ring := floori((r - PLOTS_FROM) / PLOT_DEPTH)
	if ring < 0 or ring >= PLOT_RINGS:
		return Vector2i(-1, -1)
	var count := maxi(1, int(deg_to_rad(2.0 * PLOT_SECTOR) * (PLOTS_FROM + (ring + 0.5) * PLOT_DEPTH) / PLOT_LENGTH))
	var column := floori((rad_to_deg(atan2(-z, x)) + PLOT_SECTOR) / (2.0 * PLOT_SECTOR) * count)
	if column < 0 or column >= count or column >= PLOT_COLUMNS:
		return Vector2i(-1, -1)
	return Vector2i(column, ring)


# --- The ground --------------------------------------------------------------

## Build the ground under `parent` with the field material `mat` (see
## `field.gdshader`): one sheet per grid, the finer ones in tiles so that
## what is out of sight is not drawn. Each sheet has a hole where the next
## finer one lies.
func build_ground(parent: Node3D, mat: ShaderMaterial) -> void:
	mat.set_shader_parameter("plots", true)
	mat.set_shader_parameter("plot_map", ImageTexture.create_from_image(_plot_map))
	mat.set_shader_parameter("plot_crop", _plot_crop)
	mat.set_shader_parameter("plot_rows", _plot_rows)
	mat.set_shader_parameter("plot_bare", _plot_bare)
	for k in _grids.size():
		var n := _sizes[k]
		var half := _halves[k]
		var cell := 2.0 * half / (n - 1)
		var hole := 0.0 if k == 0 else _halves[k - 1]
		var tiles := 4 if k < _grids.size() - 1 else 1
		var per_tile := (n - 1) / tiles
		for tz in tiles:
			for tx in tiles:
				var i0 := tx * per_tile
				var j0 := tz * per_tile
				var vertices := PackedVector3Array()
				var normals := PackedVector3Array()
				for j in range(j0, j0 + per_tile + 1):
					for i in range(i0, i0 + per_tile + 1):
						var x := -half + i * cell
						var z := -half + j * cell
						vertices.append(Vector3(x, _grids[k][j * n + i], z))
						# Slope from the surface itself, so tiles and grids
						# shade alike where they meet.
						var e := cell * 0.5
						normals.append(Vector3(height(x - e, z) - height(x + e, z), 2.0 * e, height(x, z - e) - height(x, z + e)).normalized())
				var indices := PackedInt32Array()
				var w := per_tile + 1
				for j in per_tile:
					for i in per_tile:
						var x := -half + (i0 + i + 0.5) * cell
						var z := -half + (j0 + j + 0.5) * cell
						if absf(x) < hole and absf(z) < hole:
							continue
						var a := j * w + i
						indices.append_array([a, a + 1, a + w + 1, a, a + w + 1, a + w])
				if indices.is_empty():
					continue
				var arrays := []
				arrays.resize(Mesh.ARRAY_MAX)
				arrays[Mesh.ARRAY_VERTEX] = vertices
				arrays[Mesh.ARRAY_NORMAL] = normals
				arrays[Mesh.ARRAY_INDEX] = indices
				var mesh := ArrayMesh.new()
				mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
				var tile := MeshInstance3D.new()
				tile.name = "Ground_%d_%d_%d" % [k, tx, tz]
				tile.mesh = mesh
				tile.material_override = mat
				tile.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				parent.add_child(tile)
