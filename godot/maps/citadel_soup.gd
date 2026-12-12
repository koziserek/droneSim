extends RefCounted
## Many small box- and cylinder-shaped things, drawn cheaply.
##
## Every sill, shutter, crate or barrel is one stretched copy of a unit box
## or a unit cylinder. They are sorted into squares of ground (and tiers), one
## MultiMesh for each, so that a whole square is dropped when it is too far
## off to see. Drawn with `shaders/prop.gdshader`; see there for `finish`.

## Side of a square of ground, and how far off its things are still drawn, m.
var cell := 48.0
var reach := 190.0
var shadows := true
## Square -> [box floats, cylinder floats], 20 floats a thing.
var _cells := {}

const NONE := Color(0.0, 0.0, 0.0, 0.0)
## Finishes, see prop.gdshader.
static func bands(count: float) -> Color:
	return Color(1.0, count, 0.0, 0.0)
static func stripes(count: float) -> Color:
	return Color(2.0, count, 0.0, 0.0)
static func lamp(strength := 1.0) -> Color:
	return Color(0.0, 0.0, strength, 0.0)


func _init(cell_size: float, reach_m: float, cast_shadows := true) -> void:
	cell = cell_size
	reach = reach_m
	shadows = cast_shadows


func _put(kind: int, center: Vector3, x: Vector3, y: Vector3, z: Vector3, color: Color, finish: Color) -> void:
	var key := Vector3i(floori(center.x / cell), floori((center.y + 8.0) / 35.56), floori(center.z / cell))
	if not _cells.has(key):
		_cells[key] = [PackedFloat32Array(), PackedFloat32Array()]
	var f: PackedFloat32Array = _cells[key][kind]
	var n := f.size()
	f.resize(n + 20)
	f[n] = x.x; f[n + 1] = y.x; f[n + 2] = z.x; f[n + 3] = center.x
	f[n + 4] = x.y; f[n + 5] = y.y; f[n + 6] = z.y; f[n + 7] = center.y
	f[n + 8] = x.z; f[n + 9] = y.z; f[n + 10] = z.z; f[n + 11] = center.z
	f[n + 12] = color.r; f[n + 13] = color.g; f[n + 14] = color.b; f[n + 15] = 1.0
	f[n + 16] = finish.r; f[n + 17] = finish.g; f[n + 18] = finish.b; f[n + 19] = finish.a
	_cells[key][kind] = f


## A box about `center` whose three edges are the vectors `x`, `y`, `z`.
func box(center: Vector3, x: Vector3, y: Vector3, z: Vector3, color: Color, finish := NONE) -> void:
	_put(0, center, x, y, z, color, finish)


## An eight-sided cylinder about `center`: `y` is its axis and length, `x`
## and `z` its two widths.
func cyl(center: Vector3, x: Vector3, y: Vector3, z: Vector3, color: Color, finish := NONE) -> void:
	_put(1, center, x, y, z, color, finish)


## A box standing in the frame `at` (origin on the ground, Y up): `pos` is the
## middle of its underside and `size` its width, height and depth.
func box_at(at: Transform3D, pos: Vector3, size: Vector3, color: Color, finish := NONE, turn := 0.0) -> void:
	var b := at.basis * Basis(Vector3.UP, turn)
	_put(0, at * (pos + Vector3(0.0, size.y * 0.5, 0.0)), b.x * size.x, b.y * size.y, b.z * size.z, color, finish)


## An upright cylinder in the frame `at`: `pos` is the middle of its foot.
func cyl_at(at: Transform3D, pos: Vector3, width: float, height: float, color: Color, finish := NONE) -> void:
	var b := at.basis
	_put(1, at * (pos + Vector3(0.0, height * 0.5, 0.0)), b.x * width, b.y * height, b.z * width, color, finish)


func count() -> int:
	var total := 0
	for key in _cells:
		total += (_cells[key][0].size() + _cells[key][1].size()) / 20
	return total


## Make the MultiMeshes, under a new node `name` of `parent`. Not solid.
func commit(parent: Node3D, name: String, material: Material) -> Node3D:
	var group := Node3D.new()
	group.name = name
	group.add_to_group("no_collision")
	parent.add_child(group)
	var unit_box := BoxMesh.new()
	unit_box.material = material
	var unit_cyl := CylinderMesh.new()
	unit_cyl.top_radius = 0.5
	unit_cyl.bottom_radius = 0.5
	unit_cyl.height = 1.0
	unit_cyl.radial_segments = 8
	unit_cyl.rings = 0
	unit_cyl.material = material
	for key in _cells:
		for kind in 2:
			var f: PackedFloat32Array = _cells[key][kind]
			if f.is_empty():
				continue
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.use_colors = true
			mm.use_custom_data = true
			mm.mesh = unit_box if kind == 0 else unit_cyl
			mm.instance_count = f.size() / 20
			mm.buffer = f
			var inst := MultiMeshInstance3D.new()
			inst.multimesh = mm
			inst.visibility_range_end = reach
			inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			group.add_child(inst)
	_cells.clear()
	return group
