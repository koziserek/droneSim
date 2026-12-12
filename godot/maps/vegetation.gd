extends Node3D
## Plants for a map: trees in several levels of detail, hedges, and ground
## cover (grass, flowers, reeds, bushes) that exists only near the camera.
##
## A map adds one of these as its child, tells it where things grow, and
## calls `commit()`:
##   - `height_at` (x, z -> y) is the open ground; `cover_at` (x, z -> the
##     number `add_cover` returned, or -1) says what covers it.
##   - `plant()` stands a tree somewhere, `add_line()` runs a hedge or a
##     bed of reeds along a line, `add_cover_triangle()` and `add_bush()`
##     put ground cover and bushes on ground that `height_at` does not
##     describe (a garden on a terrace, say).
##
## How it stays cheap. Every tree is drawn four ways: leaf by leaf, as a
## few cards per bough, as a lump, and as ten triangles. All four are
## instanced at the same place and the shaders choose by each tree's own
## distance from the camera, swapping pixel by pixel over a stretch so
## nothing jumps (see shaders/veg_lod.gdshaderinc). Each level is batched
## in square cells sized to its range, and a cell wholly out of its level's
## range is not drawn at all. Ground cover is scattered cell by cell on
## worker threads as the camera comes near and thrown away behind it.
##
## Leaves and bark are not solid. `plant(..., true)` gives a tree a solid
## trunk: a three-sided post, merged per cell and handed to the simulator
## through the `collision_faces` metadata that main.gd reads.

const LEAVES: Texture2D = preload("res://maps/vegetation/leaves.png")
const COVER: Texture2D = preload("res://maps/vegetation/cover.png")
const LEAF_SHADER: Shader = preload("res://maps/shaders/veg_leaf.gdshader")
const FAR_SHADER: Shader = preload("res://maps/shaders/veg_far.gdshader")
const COVER_SHADER: Shader = preload("res://maps/shaders/veg_cover.gdshader")

## The tiles of leaves.png (four across, two down), see make_textures.gd.
enum Leaf { SPRAY, BOUGH, FRUIT, CYPRESS, PINE, BARK, HEDGE, CYPRESS_FULL }
## The tiles of cover.png.
enum Cover { GRASS, SEED_GRASS, GRAIN, DAISY, POPPY, REED, WEED, CROP }
## What `add_line` can run along a line.
enum Line { HEDGE, REEDS }

## Distance (m) at which each level of detail of a tree ends, the stretch
## before it over which it swaps with the next, and the size of the cells
## it is batched in.
const LOD_END := [110.0, 480.0, 1500.0, 6500.0]
const LOD_BAND := [25.0, 90.0, 250.0, 1200.0]
const LOD_CELL := [128.0, 256.0, 512.0, 1024.0]
## Different trees of each kind.
const VARIANTS := 2

## Ground cover: cells this size (m) exist within this distance of the camera.
const FINE_CELL := 24.0
const FINE_REACH := 76.0
## The same for bushes, hedges and reeds.
const COARSE_CELL := 48.0
const COARSE_REACH := 200.0
## Past this a hedge is one plain strip instead of bushes.
const HEDGE_SWAP := Vector2(150.0, 195.0)
const HEDGE_END := 7000.0
## Cells of solid trunks.
const SOLID_CELL := 512.0

## Kinds of tree. A tree is built one unit wide and `aspect` tall, then
## squeezed to one unit tall; `plant()` scales it to size.
##   bole: how far up the trunk is bare, as a fraction of the height
##   trunk: radius of the trunk; centre: height of the crown's middle
##   reach: how far (sideways, up) boughs stand from that middle
##   lobe: radius of one bough's ball of leaves
##   rings: boughs as [elevation in degrees, how many, size] ...
##   column: or this many boughs stacked up the trunk
##   cards, card: sprays of leaves per bough and their size
##   tiles: pictures for the sprays, one per variant; full: for a whole bough
##   lay: how sprays lie ("ball" all round, "up" standing, "flat" spread)
##   span: a usual width in metres, for the grain of the bark
const KINDS := {
	&"oak": {"aspect": 1.0, "bole": 0.22, "trunk": 0.040, "centre": 0.60, "reach": Vector2(0.30, 0.22), "lobe": 0.20,
		"rings": [[90.0, 1, 1.0], [30.0, 5, 1.0], [-16.0, 4, 0.85]], "cards": 24, "card": 0.15,
		"tiles": [Leaf.SPRAY, Leaf.SPRAY], "full": Leaf.BOUGH, "lay": "ball", "span": 10.0},
	&"ash": {"aspect": 1.5, "bole": 0.26, "trunk": 0.038, "centre": 0.63, "reach": Vector2(0.30, 0.40), "lobe": 0.20,
		"rings": [[90.0, 1, 1.0], [42.0, 4, 1.0], [2.0, 5, 1.0], [-38.0, 3, 0.85]], "cards": 18, "card": 0.16,
		"tiles": [Leaf.SPRAY, Leaf.SPRAY], "full": Leaf.BOUGH, "lay": "ball", "span": 8.0},
	&"orchard": {"aspect": 0.85, "bole": 0.26, "trunk": 0.030, "centre": 0.63, "reach": Vector2(0.30, 0.15), "lobe": 0.20,
		"rings": [[90.0, 1, 1.0], [14.0, 5, 1.0], [-30.0, 3, 0.8]], "cards": 20, "card": 0.19,
		"tiles": [Leaf.FRUIT, Leaf.SPRAY], "full": Leaf.BOUGH, "lay": "ball", "span": 5.5},
	&"cypress": {"aspect": 5.0, "bole": 0.03, "trunk": 0.07, "centre": 0.5, "reach": Vector2(0.0, 0.0), "lobe": 0.44,
		"column": 9, "cards": 12, "card": 0.85,
		"tiles": [Leaf.CYPRESS, Leaf.CYPRESS], "full": Leaf.CYPRESS_FULL, "lay": "up", "span": 1.8},
	&"poplar": {"aspect": 3.4, "bole": 0.10, "trunk": 0.06, "centre": 0.55, "reach": Vector2(0.0, 0.0), "lobe": 0.46,
		"column": 8, "cards": 16, "card": 0.42,
		"tiles": [Leaf.SPRAY, Leaf.SPRAY], "full": Leaf.BOUGH, "lay": "up", "span": 4.0},
	&"pine": {"aspect": 1.15, "bole": 0.60, "trunk": 0.035, "centre": 0.83, "reach": Vector2(0.31, 0.06), "lobe": 0.19,
		"rings": [[90.0, 1, 1.0], [0.0, 6, 1.0], [50.0, 3, 0.9]], "cards": 20, "card": 0.24,
		"tiles": [Leaf.PINE, Leaf.PINE], "full": Leaf.BOUGH, "lay": "flat", "span": 8.0},
}

## For looking at one level of detail: set (or start with the environment
## variable VEG_LEVEL) to 0-3 before `commit()` and every tree is drawn at
## that level whatever its distance.
var only_level := -1

## Height of the open ground: (x, z) -> y.
var height_at: Callable = func(_x: float, _z: float) -> float: return 0.0
## What covers the open ground at (x, z): a number from `add_cover`, or -1
## for nothing. Called from worker threads: it must only read.
var cover_at: Callable = func(_x: float, _z: float) -> int: return -1

## A mesh of vertices built up by hand. `aspect` is the height of the tree
## being built in its own units: y is divided by it on the way in, so the
## finished mesh is one unit tall.
class Soup:
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var uv2s := PackedVector2Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	var aspect := 1.0

	func point(p: Vector3, n: Vector3, uv: Vector2, uv2: Vector2, c: Color) -> int:
		vertices.append(Vector3(p.x, p.y / aspect, p.z))
		normals.append(Vector3(n.x, n.y * aspect, n.z).normalized())
		uvs.append(uv)
		uv2s.append(uv2)
		colors.append(c)
		return vertices.size() - 1

	## A triangle, wound so that its front is the side its normals are on.
	func tri(a: int, b: int, c: int) -> void:
		var face := (vertices[c] - vertices[a]).cross(vertices[b] - vertices[a])
		if face.dot(normals[a] + normals[b] + normals[c]) < 0.0:
			indices.append_array([a, c, b])
		else:
			indices.append_array([a, b, c])

	func quad(a: int, b: int, c: int, d: int) -> void:
		tri(a, b, c)
		tri(a, c, d)

	func triangles() -> int:
		return indices.size() / 3

	func mesh(material: Material) -> ArrayMesh:
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = vertices
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_TEX_UV] = uvs
		arrays[Mesh.ARRAY_TEX_UV2] = uv2s
		arrays[Mesh.ARRAY_COLOR] = colors
		arrays[Mesh.ARRAY_INDEX] = indices
		var out := ArrayMesh.new()
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		out.surface_set_material(0, material)
		return out


## Trees waiting for `commit()`: [kind, variant, foot, tall, wide, tint].
var _trees := []
## Meshes of each kind: name -> [variant][level of detail].
var _meshes := {}
## Triangles in each of those, for `report()`.
var _counts := {}
## Far away a tree is one of two lumps, round or cypress-shaped: each at
## the last two levels of detail. And how each kind fits one: [bottom of
## the crown, top (fractions of the tree's height), width (of its width),
## colour, which lump].
var _far_meshes := []
var _far_fit := {}
## One material per level of detail, then bushes, hedges, ground cover.
var _materials: Array[ShaderMaterial] = []
var _bush_mat: ShaderMaterial
var _hedge_mat: ShaderMaterial
var _cover_mat: ShaderMaterial
var _bush_mesh: ArrayMesh
var _tuft_mesh: ArrayMesh
## Average colour of each tile of leaves.png, and of cover.png, linear.
var _tile_mean: Array[Color] = []
var _cover_mean: Array[Color] = []
var _rng := RandomNumberGenerator.new()

## Kinds of ground cover, see `add_cover`.
var _covers := []
var _densest := 0.0
var _bushiest := 0.0
var _patches := FastNoiseLite.new()
## Lines: coarse cell -> [[from, to, what], ...] (x, z as Vector2).
var _lines := {}
## Far hedges: block -> Soup.
var _hedge_soups := {}
## Cover and bushes placed by hand: cell -> floats for a MultiMesh, and
## where each cell's batch stands (its first plant).
var _fixed_tufts := {}
var _fixed_bushes := {}
var _fixed_at := [{}, {}]
## Solid trunks: cell -> triangles.
var _solid := {}

## Streamed cells, fine and coarse: key -> Array of nodes, or null while
## its scatter is still running.
var _cells := [{}, {}]
## Running scatters: task id -> [layer, key].
var _tasks := {}
var _done := {}
var _lock := Mutex.new()
var _cover_root: Node3D
var _committed := false
var _made := Time.get_ticks_msec()
var _took := 0


func _init() -> void:
	_rng.seed = 7
	if OS.has_environment("VEG_LEVEL"):
		only_level = int(OS.get_environment("VEG_LEVEL"))
	_patches.noise_type = FastNoiseLite.TYPE_SIMPLEX
	_patches.frequency = 0.03
	_patches.fractal_octaves = 2


# --- What a map says -----------------------------------------------------------

## Stand a tree of `kind` (a key of `KINDS`) with its foot at `foot`, `tall`
## metres high and `wide` across its crown; `wide` 0 picks the kind's usual
## shape. `tint` multiplies the colour of its leaves. A `solid` tree has a
## trunk the drone can hit.
func plant(kind: StringName, foot: Vector3, tall: float, wide := 0.0, tint := Color.WHITE, solid := true) -> void:
	var spec: Dictionary = KINDS[kind]
	if wide <= 0.0:
		wide = tall / float(spec["aspect"])
	_trees.append([kind, _rng.randi() % VARIANTS, foot, tall, wide, tint])
	if solid:
		_add_trunk(foot, tall, wide, spec)


## A kind of ground cover. `density` is tufts per square metre near the
## camera; `bushes` is bushes per square metre. Each of `items` is
## {tile (a `Cover`), share, tall: [least, most] in metres, wide (times its
## height), tint, reach (m: how far away it can be seen), patchy (true to
## grow in patches rather than evenly)}. Returns the number `cover_at`
## should give for ground covered like this.
func add_cover(density: float, items: Array, bushes := 0.0) -> int:
	var total := 0.0
	for item in items:
		total += float(item["share"])
	_covers.append({"density": density, "items": items, "total": total, "bushes": bushes})
	_densest = maxf(_densest, density)
	_bushiest = maxf(_bushiest, bushes)
	return _covers.size() - 1


## The tint that gives tufts of `tile` the colour of the ground they stand
## on (`ground`, linear), times `lift`: grass the colour of its field reads
## as that field's grass, where grass of its own colour reads as litter.
func tint_for(tile: Cover, ground: Color, lift := 1.0) -> Color:
	_make_materials()
	var mean := _cover_mean[tile]
	return Color(ground.r / mean.r, ground.g / mean.g, ground.b / mean.b) * lift


## Run a hedge or a bed of reeds from `from` to `to` (x, z) on the open
## ground. A hedge also shows from far away.
func add_line(from: Vector2, to: Vector2, what: Line) -> void:
	var length := from.distance_to(to)
	if length < 1.0:
		return
	var last := Vector2i(1 << 30, 0)
	var steps := int(length / 4.0) + 1
	for i in steps + 1:
		var key := Vector2i((from.lerp(to, float(i) / steps) / COARSE_CELL).floor())
		if key != last:
			last = key
			if not _lines.has(key):
				_lines[key] = []
			if _lines[key].is_empty() or _lines[key][-1][0] != from or _lines[key][-1][1] != to:
				_lines[key].append([from, to, what])
	if what == Line.HEDGE:
		_add_far_hedge(from, to)


## Scatter cover of kind `cover` (from `add_cover`) over a triangle that is
## not open ground, a lawn on a terrace for one. It is there from the start
## rather than as the camera comes near, so keep such places small.
func add_cover_triangle(a: Vector3, b: Vector3, c: Vector3, cover: int) -> void:
	var spec: Dictionary = _covers[cover]
	var area := (b - a).cross(c - a).length() * 0.5
	for i in int(area * float(spec["density"]) + _rng.randf()):
		var u := _rng.randf()
		var v := _rng.randf()
		if u + v > 1.0:
			u = 1.0 - u
			v = 1.0 - v
		var p := a + (b - a) * u + (c - a) * v
		# Terraces lie above one another: cells are by height too.
		var key := Vector3i((p / FINE_CELL).floor())
		if not _fixed_tufts.has(key):
			_fixed_tufts[key] = PackedFloat32Array()
			_fixed_at[0][key] = p
		_append_tuft(_fixed_tufts[key], spec, p, _rng, _fixed_at[0][key])


## A bush at `foot`, there from the start (see `add_cover_triangle`).
func add_bush(foot: Vector3, wide: float, tall: float, tint := Color.WHITE) -> void:
	var key := Vector3i((foot / COARSE_CELL).floor())
	if not _fixed_bushes.has(key):
		_fixed_bushes[key] = PackedFloat32Array()
		_fixed_at[1][key] = foot
	_append_plant(_fixed_bushes[key], foot - _fixed_at[1][key], _rng.randf() * TAU, wide, tall, tint, _rng.randf())


## Build everything said so far. Call once, when the map is ready.
func commit() -> void:
	_make_materials()
	for kind in KINDS:
		_meshes[kind] = []
		_counts[kind] = []
		for variant in VARIANTS:
			var grown := _grow(KINDS[kind], variant)
			_meshes[kind].append(grown[0])
			_counts[kind] = grown[1]
			_far_fit[kind] = grown[2]
	for flame in [false, true]:
		_far_meshes.append([_far_mesh(flame, 6, 4, true, _materials[2]), _far_mesh(flame, 5, 1, false, _materials[3])])
	_counts["far lump"] = [_far_meshes[0][0].get_faces().size() / 3, _far_meshes[0][1].get_faces().size() / 3]
	_bush_mesh = _make_bush()
	_tuft_mesh = _make_tuft()
	_commit_trees()
	_commit_hedges()
	_commit_fixed()
	_commit_solids()
	_cover_root = Node3D.new()
	_cover_root.name = "Cover"
	_cover_root.add_to_group("no_collision")
	add_child(_cover_root)
	_committed = true
	_trees.clear()
	_took = Time.get_ticks_msec() - _made


## What was built, for whoever is measuring.
func report() -> String:
	var lines := PackedStringArray()
	for kind in _counts:
		lines.append("%-8s triangles by level of detail: %s" % [kind, _counts[kind]])
	lines.append("bush %d triangles, tuft %d triangles" % [_bush_mesh.get_faces().size() / 3, _tuft_mesh.get_faces().size() / 3])
	var trees := 0
	var batches := [0, 0, 0, 0]
	for node in find_child("Trees", false, false).get_children():
		batches[int(node.get_meta("level"))] += 1
		if int(node.get_meta("level")) == 0:
			trees += (node as MultiMeshInstance3D).multimesh.instance_count
	lines.append("%d trees, batches by level of detail: %s; placed and built in %d ms" % [trees, batches, _took])
	var solid := 0
	for key in _solid:
		solid += _solid[key].size() / 3
	lines.append("%d solid trunk triangles in %d cells" % [solid, _solid.size()])
	var tufts := 0
	var bushes := 0
	for layer in 2:
		for key in _cells[layer]:
			for node in (_cells[layer][key] if _cells[layer][key] != null else []):
				var count: int = (node as MultiMeshInstance3D).multimesh.instance_count
				if (node as MultiMeshInstance3D).multimesh.mesh == _bush_mesh:
					bushes += count
				else:
					tufts += count
	lines.append("near the camera now: %d fine cells, %d coarse cells, %d tufts, %d bushes" % [_cells[0].size(), _cells[1].size(), tufts, bushes])
	return "\n".join(lines)


# --- Materials -------------------------------------------------------------------

func _make_materials() -> void:
	if not _materials.is_empty():
		return
	for picture in [LEAVES, COVER]:
		var image: Image = picture.get_image()
		if image.is_compressed():
			image.decompress()
		image.clear_mipmaps()
		var tile := image.get_width() / 4
		for i in 8:
			# The tile's average colour, counting only what is not see-through.
			var part := image.get_region(Rect2i((i % 4) * tile, (i / 4) * tile, tile, tile))
			part.resize(48, 48, Image.INTERPOLATE_BILINEAR)
			var sum := Vector3.ZERO
			var weight := 0.0
			for y in 48:
				for x in 48:
					var c := part.get_pixel(x, y)
					var lin := c.srgb_to_linear()
					sum += Vector3(lin.r, lin.g, lin.b) * c.a
					weight += c.a
			sum /= maxf(weight, 0.001)
			(_tile_mean if picture == LEAVES else _cover_mean).append(Color(sum.x, sum.y, sum.z))

	const ALWAYS := Vector2(-2.0, -1.0)
	const NEVER := Vector2(-2.0, -1.0)
	for level in 4:
		var mat := ShaderMaterial.new()
		mat.shader = LEAF_SHADER if level < 2 else FAR_SHADER
		if level < 2:
			mat.set_shader_parameter("leaves", LEAVES)
		var come := ALWAYS if level == 0 else Vector2(LOD_END[level - 1] - LOD_BAND[level - 1], LOD_END[level - 1])
		var go := Vector2(LOD_END[level] - LOD_BAND[level], LOD_END[level])
		if only_level >= 0:
			come = ALWAYS
			go = Vector2(1.0e9, 2.0e9) if level == only_level else NEVER
		mat.set_shader_parameter("fade_in", come)
		mat.set_shader_parameter("fade_out", go)
		# Shadows: as seen, except that the nearest trees' are cast by the
		# second level, which has a tenth of the triangles. They are soft
		# enough that it does not show.
		mat.set_shader_parameter("shadow_in", ALWAYS if level == 1 and only_level < 0 else come)
		mat.set_shader_parameter("shadow_out", go)
		_materials.append(mat)
	_bush_mat = ShaderMaterial.new()
	_bush_mat.shader = LEAF_SHADER
	_bush_mat.set_shader_parameter("leaves", LEAVES)
	_bush_mat.set_shader_parameter("fade_out", HEDGE_SWAP)
	_bush_mat.set_shader_parameter("shadow_out", HEDGE_SWAP)
	_hedge_mat = ShaderMaterial.new()
	_hedge_mat.shader = FAR_SHADER
	_hedge_mat.set_shader_parameter("by_vertex", true)
	_hedge_mat.set_shader_parameter("fade_in", HEDGE_SWAP)
	_hedge_mat.set_shader_parameter("fade_out", Vector2(HEDGE_END * 0.8, HEDGE_END))
	_hedge_mat.set_shader_parameter("shadow_in", HEDGE_SWAP)
	_hedge_mat.set_shader_parameter("shadow_out", Vector2(HEDGE_END * 0.8, HEDGE_END))
	_cover_mat = ShaderMaterial.new()
	_cover_mat.shader = COVER_SHADER
	_cover_mat.set_shader_parameter("cover", COVER)
	_materials.append_array([_bush_mat, _hedge_mat, _cover_mat])


## Corner and size of a tile of leaves.png, in UV, a little inside its edge.
func _tile_rect(tile: int) -> Rect2:
	return Rect2((tile % 4 + 0.012) / 4.0, (tile / 4 + 0.012) / 2.0, 0.976 / 4.0, 0.976 / 2.0)


# --- Building a tree ---------------------------------------------------------------

func _random_unit(rng: RandomNumberGenerator) -> Vector3:
	var y := rng.randf_range(-1.0, 1.0)
	var a := rng.randf() * TAU
	var r := sqrt(1.0 - y * y)
	return Vector3(cos(a) * r, y, sin(a) * r)


## A round branch along `path` with these radii.
func _tube(soup: Soup, path: PackedVector3Array, radii: PackedFloat32Array, sides: int, girth: float, span: float, top: float) -> void:
	var first := soup.vertices.size()
	var run := 0.0
	for i in path.size():
		var dir := (path[mini(i + 1, path.size() - 1)] - path[maxi(i - 1, 0)]).normalized()
		var side := dir.cross(Vector3(0.31, 0.12, 0.94)).normalized()
		var other := dir.cross(side)
		if i > 0:
			run += path[i].distance_to(path[i - 1])
		for k in sides + 1:
			var a := TAU * k / sides
			var n := side * cos(a) + other * sin(a)
			soup.point(path[i] + n * radii[i], n, Vector2(girth * k / sides, run * span / 2.5),
					Vector2(clampf(path[i].y / top, 0.0, 1.0), 0.0), Color(1.0, 1.0, 1.0, 0.0))
	for i in path.size() - 1:
		for k in sides:
			var a := first + i * (sides + 1) + k
			soup.quad(a, a + 1, a + sides + 2, a + sides + 1)


## A flat card showing `tile`, `size` across, centred on `at`; `up` is the
## way the picture's top points and `face` the way the card looks. It is
## lit as if it faced `lit`, `shade` dark at its foot and its top, and
## lets `through` of the sunlight behind it show.
func _card(soup: Soup, tile: int, at: Vector3, up: Vector3, face: Vector3, size: Vector2, lit: Vector3, shade: Vector2, top: float, random: float, through := 1.0) -> void:
	var right := up.cross(face).normalized()
	up = face.cross(right).normalized()
	var rect := _tile_rect(tile)
	var corners := [[-0.5, -0.5], [0.5, -0.5], [0.5, 0.5], [-0.5, 0.5]]
	var first := soup.vertices.size()
	for corner in corners:
		var p: Vector3 = at + right * (corner[0] * size.x) + up * (corner[1] * size.y)
		var s: float = shade.x if corner[1] < 0.0 else shade.y
		soup.point(p, lit, rect.position + Vector2((corner[0] + 0.5) * rect.size.x, (0.5 - corner[1]) * rect.size.y),
				Vector2(clampf(p.y / top, 0.0, 1.0), random), Color(s, through, s, 1.0))
	# Leaves show from both sides: no need to pick a winding.
	soup.indices.append_array([first, first + 1, first + 2, first, first + 2, first + 3])


## The balls of leaves a tree's crown is made of: [centre, radius, the way
## it stands out from the crown].
func _lobes(spec: Dictionary, rng: RandomNumberGenerator) -> Array:
	var aspect: float = spec["aspect"]
	var lobe: float = spec["lobe"]
	var out := []
	if spec.has("column"):
		var count: int = spec["column"]
		var low: float = float(spec["bole"]) * aspect + lobe * 0.5
		var high := aspect - lobe * 0.55
		for i in count:
			var t := (i + 0.5) / count
			# A flame: soon wide, then narrowing all the way up.
			var r := lobe * minf(1.0, 3.2 * t + 0.4) * pow(1.0 - t * 0.97, 0.55)
			var wander := Vector3(rng.randf_range(-1.0, 1.0), 0.0, rng.randf_range(-1.0, 1.0)) * 0.04
			out.append([Vector3(0.0, lerpf(low, high, t), 0.0) + wander, r, Vector3.UP])
		return out
	var reach: Vector2 = spec["reach"]
	var middle := Vector3(0.0, float(spec["centre"]) * aspect, 0.0)
	for ring in spec["rings"]:
		var elevation := deg_to_rad(float(ring[0]))
		var count: int = ring[1]
		var turn := rng.randf() * TAU
		for k in count:
			var a := turn + TAU * (k + rng.randf_range(-0.2, 0.2)) / count
			var dir := Vector3(cos(a) * cos(elevation), sin(elevation), sin(a) * cos(elevation))
			var c := middle + Vector3(dir.x * reach.x, dir.y * reach.y, dir.z * reach.x) * rng.randf_range(0.88, 1.08)
			out.append([c, lobe * float(ring[2]) * rng.randf_range(0.88, 1.1), dir])
	return out


## How far the crown reaches sideways at height `y` in direction `dir`.
func _crown_reach(lobes: Array, y: float, dir: Vector2) -> float:
	var best := 0.0
	for lobe in lobes:
		var c: Vector3 = lobe[0]
		var r: float = lobe[1]
		var disc := r * r - (y - c.y) * (y - c.y)
		if disc <= 0.0:
			continue
		var flat := Vector2(c.x, c.z)
		var along := flat.dot(dir)
		var inside := disc - (flat.length_squared() - along * along)
		if inside >= 0.0:
			best = maxf(best, along + sqrt(inside))
	return best


## One tree of a kind: its four meshes, nearest first, and how many
## triangles each has.
func _grow(spec: Dictionary, variant: int) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([spec["aspect"], spec["bole"], variant])
	var aspect: float = spec["aspect"]
	var trunk: float = spec["trunk"]
	var span: float = spec["span"]
	var lay: String = spec["lay"]
	var tile: int = spec["tiles"][variant]
	var full: int = spec["full"]
	var bole := float(spec["bole"]) * aspect
	var middle := Vector3(0.0, float(spec["centre"]) * aspect, 0.0)
	var lobes := _lobes(spec, rng)
	var columnar := spec.has("column")
	var crown_low := INF
	var crown_high := -INF
	for lobe in lobes:
		crown_low = minf(crown_low, lobe[0].y - lobe[1])
		crown_high = maxf(crown_high, lobe[0].y + lobe[1])
	var leader_top := crown_high - 0.3 * float(spec["lobe"]) if columnar else middle.y + float(spec["reach"].y) * 0.4
	var lean := Vector3(rng.randf_range(-1.0, 1.0), 0.0, rng.randf_range(-1.0, 1.0)) * 0.03
	# Sunk into the ground a little, for trees on a slope.
	var trunk_path := PackedVector3Array([Vector3(0.0, -0.08, 0.0), Vector3(0.0, 0.03 * aspect, 0.0), Vector3(0.0, bole, 0.0) + lean, Vector3(0.0, leader_top, 0.0) + lean * 2.0])
	var trunk_radii := PackedFloat32Array([trunk * 1.5, trunk * 1.05, trunk * 0.85, trunk * 0.2])

	# Nearest: trunk, boughs, twigs, and every spray of leaves.
	var near := Soup.new()
	near.aspect = aspect
	_tube(near, trunk_path, trunk_radii, 7, 2.0, span, aspect)
	for lobe in lobes:
		var c: Vector3 = lobe[0]
		var r: float = lobe[1]
		var out: Vector3 = lobe[2]
		if not columnar:
			var from := Vector3(0.0, lerpf(bole, minf(c.y, leader_top), rng.randf_range(0.0, 0.55)), 0.0) + lean
			var bend := from.lerp(c, 0.5) + Vector3(0.0, 0.06 * from.distance_to(c), 0.0)
			_tube(near, PackedVector3Array([from, bend, c]), PackedFloat32Array([trunk * 0.5, trunk * 0.34, trunk * 0.18]), 4, 1.0, span, aspect)
			for k in 3:
				var tip := c + (out + _random_unit(rng) * 0.9).normalized() * r * 0.85
				_tube(near, PackedVector3Array([c, tip]), PackedFloat32Array([trunk * 0.16, trunk * 0.05]), 3, 1.0, span, aspect)
		# Two dark cards through its middle, so the far side does not show.
		var turn := rng.randf() * TAU
		for k in 2:
			var face := Vector3(cos(turn + k * PI * 0.5), 0.0, sin(turn + k * PI * 0.5))
			# Facing down, so the sun never lights it.
			_card(near, full, c, Vector3.UP, face, Vector2(r, r) * 1.7, Vector3.DOWN, Vector2(0.45, 0.65), aspect, rng.randf(), 0.0)
		for j in int(spec["cards"]):
			var dir := _random_unit(rng)
			var depth := rng.randf_range(0.6, 1.0)
			var up := Vector3.UP
			var face := dir
			if lay == "up":
				dir = Vector3(dir.x, 0.0, dir.z).normalized()
				up = (Vector3.UP + dir * 0.25 + _random_unit(rng) * 0.15).normalized()
				face = (dir + _random_unit(rng) * 0.5).normalized()
			elif lay == "flat":
				dir.y = absf(dir.y) * 0.6 - 0.15
				dir = dir.normalized()
				up = (Vector3(dir.x, 0.0, dir.z) + _random_unit(rng) * 0.4).normalized()
				face = (Vector3.UP * 0.9 + dir * 0.5 + _random_unit(rng) * 0.3).normalized()
			else:
				if dir.y < -0.55:
					dir.y = -dir.y
				if rng.randf() < 0.6:
					# Lying on the bough's surface like a tile on a roof.
					face = (dir + _random_unit(rng) * 0.6).normalized()
					up = (dir + Vector3.UP * 0.4 + _random_unit(rng) * 0.6).normalized()
				else:
					# Standing out from it.
					up = (dir + _random_unit(rng) * 0.3).normalized()
					face = up.cross(_random_unit(rng)).normalized()
			var at := c + dir * r * depth
			if lay == "up":
				at.y += rng.randf_range(-1.0, 1.0) * r * 0.9
			var lit := ((at - middle).normalized() * 0.5 + dir * 0.5 + face * 0.2).normalized()
			if columnar:
				lit = (Vector3(dir.x, 0.25, dir.z) + face * 0.2).normalized()
			# Darker inside the bough and underneath the crown.
			var shade := smoothstep(0.5, 1.0, depth) * lerpf(0.62, 1.0, clampf(dir.y * 0.6 + 0.6, 0.0, 1.0)) * rng.randf_range(0.85, 1.05)
			if columnar:
				shade = lerpf(0.7, 1.0, depth) * rng.randf_range(0.8, 1.05)
			var size := float(spec["card"]) * rng.randf_range(0.85, 1.2)
			_card(near, tile, at, up, face, Vector2(size, size), lit, Vector2(shade, shade), aspect, rng.randf())

	# Next: a trunk and three cards per bough.
	var mid := Soup.new()
	mid.aspect = aspect
	_tube(mid, PackedVector3Array([trunk_path[0], trunk_path[2], trunk_path[3]]), PackedFloat32Array([trunk * 1.3, trunk * 0.85, trunk * 0.25]), 4, 2.0, span, aspect)
	# A bough's picture is not quite the colour of its sprays.
	var match_tile := Vector3(_tile_mean[tile].r, _tile_mean[tile].g, _tile_mean[tile].b) / Vector3(_tile_mean[full].r, _tile_mean[full].g, _tile_mean[full].b)
	var match_shade := clampf((match_tile.x + match_tile.y + match_tile.z) / 3.0, 0.6, 1.3)
	for lobe in lobes:
		var c: Vector3 = lobe[0]
		var r: float = lobe[1]
		var out: Vector3 = lobe[2]
		var size := Vector2(r, r) * 2.5
		var lit := ((c - middle).normalized() + out).normalized() if not columnar else Vector3.UP
		var turn := rng.randf() * TAU
		var around := Vector3(cos(turn), 0.0, sin(turn))
		if columnar:
			for k in 2:
				var face := Vector3(cos(turn + k * PI * 0.5), 0.0, sin(turn + k * PI * 0.5))
				_card(mid, full, c, Vector3.UP, face, Vector2(r * 2.3, r * 2.9), (face + Vector3.UP * 0.3).normalized(), Vector2(0.25, 0.5) * match_shade, aspect, rng.randf())
				# The other side of the same card is lit from the other side.
				_card(mid, full, c - face * 0.01, Vector3.UP, -face, Vector2(r * 2.3, r * 2.9), (-face + Vector3.UP * 0.3).normalized(), Vector2(0.25, 0.5) * match_shade, aspect, rng.randf())
			continue
		var under := lerpf(0.12, 0.5, clampf(out.y * 0.6 + 0.6, 0.0, 1.0)) * match_shade
		_card(mid, full, c + out * r * 0.25, around.cross(out).normalized() if absf(out.y) < 0.9 else around, out, size, lit, Vector2(under, under), aspect, rng.randf())
		var side := out.cross(Vector3.UP if absf(out.y) < 0.9 else around).normalized()
		_card(mid, full, c, Vector3.UP if absf(out.y) < 0.9 else out, side, size, (lit + Vector3.UP * 0.5).normalized(), Vector2(under * 0.72, under), aspect, rng.randf())
		_card(mid, full, c, out if absf(out.y) < 0.9 else around, Vector3.UP if absf(out.y) < 0.9 else side.cross(out), size, (lit + Vector3.UP).normalized(), Vector2(under, under), aspect, rng.randf())

	# Farther off every tree of a kind is one of two plain lumps, stretched
	# to the crown's size and given the leaves' average colour.
	var reach := 0.0
	for step in 8:
		for k in 8:
			reach = maxf(reach, _crown_reach(lobes, lerpf(crown_low, crown_high, (step + 0.5) / 8.0), Vector2.from_angle(TAU * k / 8.0)))
	var leaf := _tile_mean[tile]
	return [[near.mesh(_materials[0]), mid.mesh(_materials[1])], [near.triangles(), mid.triangles()],
			[crown_low / aspect, crown_high / aspect, reach * 2.0, Color(leaf.r, leaf.g, leaf.b) * 0.56, 1 if columnar else 0]]


## A tree from far away: a closed lump one unit wide and tall, round or
## (`flame`) the shape of a cypress, on a post if there are `rings` enough
## to care. The post is long: `_commit_trees` sinks what is not needed.
func _far_mesh(flame: bool, sides: int, rings: int, post: bool, material: Material) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = 9
	var soup := Soup.new()
	# A crown of cards lets light and dark through; a lump does not, so it is
	# shaded from below to above as the cards average out.
	var colour := func(t: float) -> Color:
		var s := lerpf(0.52, 0.9, t)
		return Color(s, s, s, 1.0)
	soup.point(Vector3.ZERO, Vector3.DOWN, Vector2.ZERO, Vector2.ZERO, colour.call(0.0))
	for ring in rings:
		var t := (ring + 1.0) / (rings + 1.0) if rings > 1 else 0.42
		var r := 0.5 * pow(1.0 - (2.0 * t - 1.0) * (2.0 * t - 1.0), 0.4)
		if flame:
			r = 0.5 * minf(1.0, 3.2 * t + 0.4) * pow(1.0 - t * 0.97, 0.55)
		if rings == 1:
			r = 0.46
		for k in sides:
			var a := TAU * (k + 0.5 * (ring % 2)) / sides
			var bulge := r * (1.0 + (rng.randf_range(-0.2, 0.12) if rings > 1 else 0.0))
			var p := Vector3(cos(a) * bulge, t, sin(a) * bulge)
			soup.point(p, Vector3(p.x, (t - 0.5) * (0.2 if flame else 1.0), p.z).normalized(), Vector2.ZERO, Vector2.ZERO, colour.call(t))
	var top := soup.point(Vector3(0.0, 1.0, 0.0), Vector3.UP, Vector2.ZERO, Vector2.ZERO, colour.call(1.0))
	for k in sides:
		soup.tri(0, 1 + k, 1 + (k + 1) % sides)
		var last_ring := 1 + (rings - 1) * sides
		soup.tri(top, last_ring + k, last_ring + (k + 1) % sides)
	for ring in rings - 1:
		var a := 1 + ring * sides
		var b := a + sides
		for k in sides:
			# Rings are turned half a step from each other.
			var k1 := (k + 1) % sides
			if ring % 2 == 0:
				soup.tri(a + k, a + k1, b + k)
				soup.tri(a + k1, b + k1, b + k)
			else:
				soup.tri(a + k, a + k1, b + k1)
				soup.tri(a + k, b + k1, b + k)
	if post:
		var bark := _tile_mean[Leaf.BARK]
		var first := soup.vertices.size()
		for k in 3:
			var n := Vector3(cos(TAU * k / 3.0), 0.0, sin(TAU * k / 3.0))
			for y in [-1.4, 0.1]:
				soup.point(n * 0.045 + Vector3(0.0, y, 0.0), n, Vector2.ZERO, Vector2.ZERO, Color(bark.r * 0.8, bark.g * 0.8, bark.b * 0.8, 0.0))
		for k in 3:
			soup.quad(first + k * 2, first + k * 2 + 1, first + ((k + 1) % 3) * 2 + 1, first + ((k + 1) % 3) * 2)
	return soup.mesh(material)


## A bush one unit wide and tall: a dome of small leaves.
func _make_bush() -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	var soup := Soup.new()
	var middle := Vector3(0.0, 0.35, 0.0)
	for k in 2:
		var face := Vector3(cos(k * PI * 0.5 + 0.4), 0.0, sin(k * PI * 0.5 + 0.4))
		_card(soup, Leaf.HEDGE, Vector3(0.0, 0.45, 0.0), Vector3.UP, face, Vector2(1.05, 0.95), (face * 0.3 + Vector3.UP).normalized(), Vector2(0.3, 0.75), 1.0, rng.randf(), 0.3)
	for j in 11:
		var a := TAU * (j + rng.randf() * 0.5) / 11.0
		var rise := rng.randf_range(0.1, 1.0)
		var dir := Vector3(cos(a) * cos(rise), sin(rise), sin(a) * cos(rise))
		if j >= 8:
			dir = (Vector3.UP + dir * 0.4).normalized()
		var at := middle + Vector3(dir.x * 0.38, dir.y * 0.48, dir.z * 0.38)
		var face := (dir + _random_unit(rng) * 0.35).normalized()
		var shade := lerpf(0.6, 1.0, clampf(dir.y + 0.3, 0.0, 1.0)) * rng.randf_range(0.9, 1.05)
		_card(soup, Leaf.HEDGE, at, (Vector3.UP + _random_unit(rng) * 0.5).normalized(), face, Vector2(0.62, 0.62), (dir + Vector3.UP * 0.3).normalized(), Vector2(shade * 0.8, shade), 1.0, rng.randf())
	return soup.mesh(_bush_mat)


## A tuft one unit wide and tall: two crossed cards leaning apart, so that
## it also shows from above.
func _make_tuft() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for k in 2:
		var a := PI * k / 2.0 + 0.2
		var along := Vector3(cos(a), 0.0, sin(a))
		var face := Vector3(-along.z, 0.0, along.x)
		# Leaning back by a quarter of its height.
		var lean := face * (0.2 if k % 2 == 0 else -0.2)
		var corners := [[-0.5, 0.0], [0.5, 0.0], [0.5, 1.0], [-0.5, 1.0]]
		for i in [0, 1, 2, 0, 2, 3]:
			var corner: Array = corners[i]
			st.set_normal((face + Vector3.UP * 0.3).normalized())
			st.set_uv(Vector2(corner[0] + 0.5, 1.0 - corner[1]))
			st.add_vertex(along * corner[0] + Vector3.UP * corner[1] + lean * (corner[1] - 0.35))
	var mesh := st.commit()
	mesh.surface_set_material(0, _cover_mat)
	return mesh


# --- Batches -------------------------------------------------------------------------

## Add one instance to the floats of a MultiMesh that has custom data:
## where it stands, turned by `yaw`, `wide` by `tall`, then four numbers.
func _append_plant(buffer: PackedFloat32Array, at: Vector3, yaw: float, wide: float, tall: float, tint: Color, random: float) -> void:
	var c := cos(yaw) * wide
	var s := sin(yaw) * wide
	buffer.append_array([c, 0.0, s, at.x, 0.0, tall, 0.0, at.y, -s, 0.0, c, at.z, tint.r, tint.g, tint.b, random])


## The same for a tuft of ground cover, which also has a colour. `origin`
## is taken off its place (the cell it is in stands there).
func _append_tuft(buffer: PackedFloat32Array, spec: Dictionary, at: Vector3, rng: RandomNumberGenerator, origin: Vector3) -> void:
	var items: Array = spec["items"]
	var pick := rng.randf() * float(spec["total"])
	var item: Dictionary = items[0]
	for candidate in items:
		pick -= float(candidate["share"])
		if pick <= 0.0:
			item = candidate
			break
	if item.get("patchy", false) and _patches.get_noise_2d(at.x + 31.0 * int(item["tile"]), at.z) < 0.25:
		item = items[0]
	var tall := rng.randf_range(item["tall"][0], item["tall"][1])
	var wide := tall * float(item.get("wide", 1.0)) * rng.randf_range(0.85, 1.2)
	var tint: Color = item.get("tint", Color.WHITE)
	var gain := rng.randf_range(0.8, 1.12)
	var yaw := rng.randf() * TAU
	var c := cos(yaw) * wide
	var s := sin(yaw) * wide
	var roll := rng.randf()
	# Most tufts are only there close by; one in a few shows farther off.
	var reach := float(item.get("reach", FINE_REACH)) * lerpf(0.22, 1.0, roll * roll * roll)
	at -= origin
	buffer.append_array([c, 0.0, s, at.x, 0.0, tall, 0.0, at.y - 0.03, -s, 0.0, c, at.z,
			tint.r * gain, tint.g * gain, tint.b * gain, 1.0, float(item["tile"]), rng.randf(), reach, 0.0])


func _batch(mesh: Mesh, buffer: PackedFloat32Array, colours: bool, at: Vector3) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = colours
	mm.use_custom_data = true
	mm.mesh = mesh
	mm.instance_count = buffer.size() / (20 if colours else 16)
	mm.buffer = buffer
	var inst := MultiMeshInstance3D.new()
	inst.multimesh = mm
	inst.position = at
	return inst


func _commit_trees() -> void:
	var group := Node3D.new()
	group.name = "Trees"
	group.add_to_group("no_collision")
	add_child(group)
	for level in 4:
		var cell: float = LOD_CELL[level]
		# Batch -> [floats, sum of heights].
		var batches := {}
		for tree in _trees:
			var foot: Vector3 = tree[2]
			var fit: Array = _far_fit[tree[0]]
			var tall: float = tree[3]
			var wide: float = tree[4]
			var tint: Color = tree[5]
			# Near, a mesh of its own kind; far, one of the two lumps.
			var key := [Vector2i((Vector2(foot.x, foot.z) / cell).floor()), tree[0], tree[1]]
			if level >= 2:
				key = [key[0], fit[4], 0]
				foot.y += tall * float(fit[0])
				tall *= float(fit[1]) - float(fit[0])
				wide *= float(fit[2])
				tint *= fit[3]
			if not batches.has(key):
				batches[key] = [PackedFloat32Array(), 0.0]
			var centre := Vector3((key[0].x + 0.5) * cell, 0.0, (key[0].y + 0.5) * cell)
			# Turned by where it stands, so every level turns it alike.
			var yaw := fposmod(foot.x * 12.9898 + foot.z * 78.233, TAU)
			_append_plant(batches[key][0], foot - centre, yaw, wide, tall, tint, fposmod(foot.x * 0.37 + foot.z * 0.71, 1.0))
			batches[key][1] += foot.y
		for key in batches:
			var buffer: PackedFloat32Array = batches[key][0]
			var count := buffer.size() / 16
			var lift: float = batches[key][1] / count
			# Heights were written from zero: move them to the cell's own.
			for i in count:
				buffer[i * 16 + 7] -= lift
			var mesh: Mesh = _meshes[key[1]][key[2]][level] if level < 2 else _far_meshes[key[1]][level - 2]
			var inst := _batch(mesh, buffer, false, Vector3((key[0].x + 0.5) * cell, lift, (key[0].y + 0.5) * cell))
			var slack := cell * 0.75 + 30.0
			# The second level is drawn from nought: it casts the nearest
			# trees' shadows.
			if level > 1 and only_level < 0:
				inst.visibility_range_begin = maxf(LOD_END[level - 1] - LOD_BAND[level - 1] - slack, 0.0)
			if level == 0:
				inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			inst.visibility_range_end = LOD_END[level] + slack if only_level < 0 else (2000.0 if level == only_level else 1.0)
			if level == 3:
				inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			inst.set_meta("level", level)
			group.add_child(inst)


# --- Hedges from afar ---------------------------------------------------------------

func _add_far_hedge(from: Vector2, to: Vector2) -> void:
	var key := Vector2i((((from + to) * 0.5) / 1024.0).floor())
	if not _hedge_soups.has(key):
		_hedge_soups[key] = Soup.new()
	var soup: Soup = _hedge_soups[key]
	var leaf := _tile_mean_or(Leaf.HEDGE)
	var length := from.distance_to(to)
	var pieces := int(length / 40.0) + 1
	var across := (to - from).orthogonal().normalized()
	var side := Vector3(across.x, 0.0, across.y)
	var origin := Vector3((key.x + 0.5) * 1024.0, 0.0, (key.y + 0.5) * 1024.0)
	var first := soup.vertices.size()
	for i in pieces + 1:
		var p := from.lerp(to, float(i) / pieces)
		var foot := Vector3(p.x, height_at.call(p.x, p.y), p.y) - origin
		var tall := 1.75
		# Across the hedge: foot, shoulder, shoulder, foot.
		for corner in [[-0.95, -0.3, 0.5], [-0.6, tall, 0.9], [0.6, tall, 0.9], [0.95, -0.3, 0.5]]:
			var n := (side * signf(corner[0]) + Vector3.UP * (0.9 if corner[1] > 0.0 else 0.2)).normalized()
			soup.point(foot + side * corner[0] + Vector3.UP * corner[1], n, Vector2.ZERO, Vector2.ZERO, Color(leaf.r, leaf.g, leaf.b) * (corner[2] * 0.8))
	for i in pieces:
		var a := first + i * 4
		for k in 3:
			soup.quad(a + k, a + k + 4, a + k + 5, a + k + 1)


## The average colour of a tile, also before `commit()` has measured it.
func _tile_mean_or(tile: int) -> Color:
	if _tile_mean.is_empty():
		_make_materials()
	return _tile_mean[tile]


func _commit_hedges() -> void:
	var group := Node3D.new()
	group.name = "Hedges"
	group.add_to_group("no_collision")
	add_child(group)
	for key in _hedge_soups:
		var soup: Soup = _hedge_soups[key]
		var inst := MeshInstance3D.new()
		inst.mesh = soup.mesh(_hedge_mat)
		inst.position = Vector3((key.x + 0.5) * 1024.0, 0.0, (key.y + 0.5) * 1024.0)
		inst.visibility_range_end = HEDGE_END + 800.0
		inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_DOUBLE_SIDED
		group.add_child(inst)
	_hedge_soups.clear()


func _commit_fixed() -> void:
	var group := Node3D.new()
	group.name = "Fixed"
	group.add_to_group("no_collision")
	add_child(group)
	for key in _fixed_tufts:
		var inst := _batch(_tuft_mesh, _fixed_tufts[key], true, _fixed_at[0][key])
		inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		inst.visibility_range_end = FINE_REACH + FINE_CELL * 2.0
		group.add_child(inst)
	for key in _fixed_bushes:
		var inst := _batch(_bush_mesh, _fixed_bushes[key], false, _fixed_at[1][key])
		inst.visibility_range_end = HEDGE_SWAP.y + COARSE_CELL * 1.5
		group.add_child(inst)
	_fixed_tufts.clear()
	_fixed_bushes.clear()


# --- Solid trunks ---------------------------------------------------------------------

func _add_trunk(foot: Vector3, tall: float, wide: float, spec: Dictionary) -> void:
	var key := Vector2i((Vector2(foot.x, foot.z) / SOLID_CELL).floor())
	if not _solid.has(key):
		_solid[key] = PackedVector3Array()
	var faces: PackedVector3Array = _solid[key]
	var radius := maxf(float(spec["trunk"]) * wide * 1.1, 0.08)
	# As high as the trunk shows; a columnar tree is trunk most of the way.
	var top := tall * (0.8 if spec.has("column") else float(spec["centre"]))
	var low := foot - Vector3(0.0, 0.5, 0.0)
	var corners: Array[Vector3] = []
	for k in 3:
		corners.append(Vector3(cos(TAU * k / 3.0), 0.0, sin(TAU * k / 3.0)) * radius)
	var up := Vector3(0.0, top + 0.5, 0.0)
	for k in 3:
		var a := low + corners[k]
		var b := low + corners[(k + 1) % 3]
		faces.append_array([a, a + up, b + up, a, b + up, b])
	faces.append_array([low + corners[0] + up, low + corners[1] + up, low + corners[2] + up])
	_solid[key] = faces


func _commit_solids() -> void:
	var group := Node3D.new()
	group.name = "Trunks"
	add_child(group)
	for key in _solid:
		var cell := Node3D.new()
		cell.set_meta("collision_faces", _solid[key])
		group.add_child(cell)


# --- Ground cover near the camera -------------------------------------------------------

func _process(_delta: float) -> void:
	if not _committed:
		return
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return
	var eye := camera.global_position
	for mat in _materials:
		mat.set_shader_parameter("eye", eye)
	_collect()
	_stream(0, eye, FINE_CELL, FINE_REACH)
	_stream(1, eye, COARSE_CELL, COARSE_REACH)


## Start scattering cells that have come near, drop those left behind.
func _stream(layer: int, eye: Vector3, cell: float, reach: float) -> void:
	var cells: Dictionary = _cells[layer]
	var flat := Vector2(eye.x, eye.z)
	var keep := reach + cell * 2.0
	for key in cells.keys():
		if ((Vector2(key) + Vector2(0.5, 0.5)) * cell).distance_to(flat) > keep and cells[key] != null:
			for node in cells[key]:
				node.queue_free()
			cells.erase(key)
	if _tasks.size() >= 6:
		return
	var span := int(ceil((reach + cell) / cell))
	var here := Vector2i((flat / cell).floor())
	var wanted: Array[Vector2i] = []
	for dz in range(-span, span + 1):
		for dx in range(-span, span + 1):
			var key := here + Vector2i(dx, dz)
			if not cells.has(key) and ((Vector2(key) + Vector2(0.5, 0.5)) * cell).distance_to(flat) < reach + cell * 0.8:
				wanted.append(key)
	if wanted.is_empty():
		return
	# Nearest first.
	wanted.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return ((Vector2(a) + Vector2(0.5, 0.5)) * cell).distance_squared_to(flat) < ((Vector2(b) + Vector2(0.5, 0.5)) * cell).distance_squared_to(flat))
	for key in wanted:
		if _tasks.size() >= 6:
			break
		cells[key] = null
		var id := WorkerThreadPool.add_task(_scatter.bind(layer, key))
		_tasks[id] = [layer, key]


## Take finished scatters and put them in the scene.
func _collect() -> void:
	for id in _tasks.keys():
		if not WorkerThreadPool.is_task_completed(id):
			continue
		WorkerThreadPool.wait_for_task_completion(id)
		var layer: int = _tasks[id][0]
		var key: Vector2i = _tasks[id][1]
		_tasks.erase(id)
		_lock.lock()
		var result: Array = _done[[layer, key]]
		_done.erase([layer, key])
		_lock.unlock()
		var nodes := []
		var origin: Vector3 = result[0]
		var tufts: PackedFloat32Array = result[1]
		var bushes: PackedFloat32Array = result[2]
		if not tufts.is_empty():
			var inst := _batch(_tuft_mesh, tufts, true, origin)
			inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			_cover_root.add_child(inst)
			nodes.append(inst)
		if not bushes.is_empty():
			var inst := _batch(_bush_mesh, bushes, false, origin)
			_cover_root.add_child(inst)
			nodes.append(inst)
		_cells[layer][key] = nodes


## Scatter one cell. Runs on a worker thread: reads only.
func _scatter(layer: int, key: Vector2i) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([layer, key])
	var cell := FINE_CELL if layer == 0 else COARSE_CELL
	var corner := Vector2(key) * cell
	var middle := corner + Vector2(cell, cell) * 0.5
	var origin := Vector3(middle.x, height_at.call(middle.x, middle.y), middle.y)
	var tufts := PackedFloat32Array()
	var bushes := PackedFloat32Array()
	if layer == 0:
		for i in int(cell * cell * _densest):
			var x := corner.x + rng.randf() * cell
			var z := corner.y + rng.randf() * cell
			var roll := rng.randf()
			var cover: int = cover_at.call(x, z)
			if cover < 0:
				continue
			var spec: Dictionary = _covers[cover]
			if roll * _densest > float(spec["density"]):
				continue
			_append_tuft(tufts, spec, Vector3(x, height_at.call(x, z), z), rng, origin)
	else:
		for i in int(cell * cell * _bushiest + rng.randf()):
			var x := corner.x + rng.randf() * cell
			var z := corner.y + rng.randf() * cell
			var roll := rng.randf()
			var cover: int = cover_at.call(x, z)
			if cover < 0 or roll * _bushiest > float(_covers[cover]["bushes"]):
				continue
			var wide := rng.randf_range(1.2, 2.8)
			_append_plant(bushes, Vector3(x, height_at.call(x, z) - 0.1, z) - origin, rng.randf() * TAU, wide, wide * rng.randf_range(0.6, 0.95), _bush_tint(rng), rng.randf())
		var box := Rect2(corner, Vector2(cell, cell))
		for line in _lines.get(key, []):
			_scatter_line(line[0], line[1], line[2], box, origin, rng, tufts, bushes)
	_lock.lock()
	_done[[layer, key]] = [origin, tufts, bushes]
	_lock.unlock()


func _bush_tint(rng: RandomNumberGenerator) -> Color:
	var g := rng.randf_range(0.75, 1.1)
	return Color(g * rng.randf_range(0.9, 1.15), g, g * rng.randf_range(0.8, 1.0))


## The part of a line that crosses `box`: bushes along a hedge, tufts of
## reeds either side of a stream's edge.
func _scatter_line(from: Vector2, to: Vector2, what: int, box: Rect2, origin: Vector3, rng: RandomNumberGenerator, tufts: PackedFloat32Array, bushes: PackedFloat32Array) -> void:
	var length := from.distance_to(to)
	var dir := (to - from) / length
	var across := dir.orthogonal()
	# Places along the line are fixed by the line, not by the cell, so the
	# cells it crosses share it out without gaps or doubles.
	var step := 1.15 if what == Line.HEDGE else 0.55
	var line_rng := RandomNumberGenerator.new()
	line_rng.seed = hash([from, to])
	var phase := line_rng.randf() * step
	# Only the stretch inside the box.
	var enter := 0.0
	var leave := length
	for axis in 2:
		var p := from[axis]
		var d := dir[axis]
		var lo := box.position[axis]
		var hi := box.end[axis]
		if absf(d) < 1e-6:
			if p < lo or p >= hi:
				return
		else:
			var t0 := (lo - p) / d
			var t1 := (hi - p) / d
			enter = maxf(enter, minf(t0, t1))
			leave = minf(leave, maxf(t0, t1))
	if leave <= enter:
		return
	var i := int(ceil((enter - phase) / step))
	while phase + i * step < leave:
		var t := phase + i * step
		i += 1
		var at := from + dir * t
		if not box.has_point(at):
			continue
		if what == Line.HEDGE:
			at += across * rng.randf_range(-0.25, 0.25)
			var wide := rng.randf_range(1.7, 2.3)
			_append_plant(bushes, Vector3(at.x, height_at.call(at.x, at.y) - 0.15, at.y) - origin, rng.randf() * TAU, wide, rng.randf_range(1.6, 2.3), _bush_tint(rng), rng.randf())
		else:
			at += across * rng.randf_range(-2.2, 2.2) + dir * rng.randf_range(-0.3, 0.3)
			var tall := rng.randf_range(1.1, 2.1)
			var yaw := rng.randf() * TAU
			var c := cos(yaw) * tall * 0.55
			var s := sin(yaw) * tall * 0.55
			var gain := rng.randf_range(0.8, 1.1)
			var p := Vector3(at.x, height_at.call(at.x, at.y) - 0.05, at.y) - origin
			tufts.append_array([c, 0.0, s, p.x, 0.0, tall, 0.0, p.y, -s, 0.0, c, p.z,
					gain, gain, gain * 0.9, 1.0, float(Cover.REED), rng.randf(), COARSE_REACH * rng.randf_range(0.55, 0.95), 0.0])


func _exit_tree() -> void:
	for id in _tasks:
		WorkerThreadPool.wait_for_task_completion(id)
	_tasks.clear()
