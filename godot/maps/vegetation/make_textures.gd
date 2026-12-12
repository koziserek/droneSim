extends SceneTree
## Draws the two pictures `vegetation.gd` uses: `leaves.png` (sprays of
## leaves and bark, for trees and bushes) and `cover.png` (grass, flowers,
## reeds and crops, for the ground). Nothing here is photographed or taken
## from anywhere: every leaf is a shape filled in by this script.
##
## Run after changing it, then import:
##   godot --headless --path godot -s res://maps/vegetation/make_textures.gd
##   godot --headless --path godot --import
##
## Each picture is a grid of square tiles; `vegetation.gd` knows which tile
## is which (`LEAF_TILES`, `COVER_TILES` there must match the order here).

var _w := 0
var _h := 0
## Four floats per pixel: colour (sRGB, not multiplied by alpha) and alpha.
var _px := PackedFloat32Array()
var _rng := RandomNumberGenerator.new()
## The tile being drawn into: nothing is drawn outside it.
var _clip := Rect2i()


func _initialize() -> void:
	_rng.seed = 11
	_leaves()
	_cover()
	quit()


func _begin(w: int, h: int) -> void:
	_w = w
	_h = h
	_px = PackedFloat32Array()
	_px.resize(w * h * 4)


## Save, giving see-through pixels the colour of the nearest leaf so that
## smaller copies of the picture have no dark fringe.
func _save(path: String, fill: Color) -> void:
	var image := Image.create(_w, _h, false, Image.FORMAT_RGBA8)
	for y in _h:
		for x in _w:
			var i := (y * _w + x) * 4
			var a := _px[i + 3]
			var c := Color(_px[i], _px[i + 1], _px[i + 2], a)
			if a < 0.004:
				c = Color(fill.r, fill.g, fill.b, 0.0)
			image.set_pixel(x, y, c)
	image.save_png(path)
	print("wrote ", path)


func _tile(col: int, row: int, size: int) -> Vector2:
	_clip = Rect2i(col * size, row * size, size, size)
	return Vector2(col * size, row * size)


func _blend(x: int, y: int, c: Color, a: float) -> void:
	if a <= 0.0 or not _clip.has_point(Vector2i(x, y)):
		return
	var i := (y * _w + x) * 4
	var under := _px[i + 3]
	var out := a + under * (1.0 - a)
	_px[i] = (c.r * a + _px[i] * under * (1.0 - a)) / out
	_px[i + 1] = (c.g * a + _px[i + 1] * under * (1.0 - a)) / out
	_px[i + 2] = (c.b * a + _px[i + 2] * under * (1.0 - a)) / out
	_px[i + 3] = out


## A leaf or blade from `from`, `length` long along `angle` (radians, 0 is
## up the picture), `width` across at its widest. `point` moves the widest
## place: below 1 toward the stalk, above toward the tip. `curl` bends it
## sideways by that fraction of its length at the tip. A paler rib runs
## down the middle if `rib` is set.
func _leaf(from: Vector2, angle: float, length: float, width: float, colour: Color, point := 0.8, curl := 0.0, rib := true) -> void:
	var along := Vector2(sin(angle), -cos(angle))
	var across := Vector2(along.y, -along.x)
	var reach := length + width + absf(curl) * length
	var lo := (from - Vector2(reach, reach)).floor()
	var hi := (from + Vector2(reach, reach)).ceil()
	var tip_dark := colour.darkened(0.12)
	var pale := colour.lightened(0.18)
	for y in range(int(lo.y), int(hi.y) + 1):
		for x in range(int(lo.x), int(hi.x) + 1):
			var p := Vector2(x + 0.5, y + 0.5) - from
			var u := p.dot(along) / length
			if u < 0.0 or u > 1.0:
				continue
			var v := p.dot(across) - curl * length * u * u
			var half := 0.5 * width * pow(sin(PI * pow(u, point)), 0.75)
			var d := half - absf(v)
			if d < -0.5:
				continue
			var c := colour.lerp(tip_dark, u)
			# One half a little darker, as a leaf folded along its rib is.
			if v < 0.0:
				c = c.darkened(0.10)
			if rib and absf(v) < maxf(width * 0.035, 0.6):
				c = pale
			_blend(x, y, c, clampf(d + 0.5, 0.0, 1.0))


func _disc(at: Vector2, radius: float, colour: Color) -> void:
	for y in range(int(at.y - radius - 1), int(at.y + radius + 2)):
		for x in range(int(at.x - radius - 1), int(at.x + radius + 2)):
			var d := radius - Vector2(x + 0.5, y + 0.5).distance_to(at)
			# Lit from the upper left.
			var shade := clampf(0.5 + 0.5 * (Vector2(x + 0.5, y + 0.5) - at).dot(Vector2(-0.6, -0.8)) / radius, 0.0, 1.0)
			_blend(x, y, colour.darkened(0.35 * (1.0 - shade)), clampf(d + 0.5, 0.0, 1.0))


## A straight stem.
func _stem(a: Vector2, b: Vector2, width: float, colour: Color) -> void:
	var d := b - a
	_leaf(a, atan2(d.x, -d.y), d.length(), width * 1.6, colour, 0.35, 0.0, false)


func _green(base: Color, spread: float) -> Color:
	var c := base
	c = c.lightened(_rng.randf() * spread) if _rng.randf() < 0.5 else c.darkened(_rng.randf() * spread)
	# Some leaves yellower.
	c.r += _rng.randf() * 0.05
	return c


## A twig with leaves either side, drawn from the back to the front.
func _spray(origin: Vector2, size: float, leaf_length: float, leaf_width: float, base: Color, fruit := Color(0, 0, 0, 0)) -> void:
	var wood := Color(0.30, 0.24, 0.17)
	# Twigs: [start, angle, length].
	var twigs := [[origin + Vector2(size * 0.5, size * 0.98), 0.0, size * 0.62]]
	for k in 9:
		var t := 0.12 + 0.095 * k
		var side := -1.0 if k % 2 == 0 else 1.0
		var start: Vector2 = twigs[0][0] + Vector2(0.0, -twigs[0][2] * t)
		twigs.append([start, side * _rng.randf_range(0.6, 1.05), size * _rng.randf_range(0.24, 0.40) * (1.15 - t * 0.6)])
	var leaves := []
	for twig in twigs:
		var start: Vector2 = twig[0]
		var angle: float = twig[1]
		var dir := Vector2(sin(angle), -cos(angle))
		var reach: float = twig[2]
		_stem(start, start + dir * reach, size * 0.012, wood)
		var count := int(reach / (leaf_length * 0.30)) + 1
		for i in count:
			var at := start + dir * reach * (float(i) + 0.6) / count
			var side := -1.0 if i % 2 == 0 else 1.0
			leaves.append([at, angle + side * _rng.randf_range(0.5, 1.2)])
		leaves.append([start + dir * reach, angle + _rng.randf_range(-0.2, 0.2)])
	# Deeper leaves first and darker.
	leaves.shuffle()
	for i in leaves.size():
		var depth := float(i) / leaves.size()
		var colour := _green(base, 0.16).darkened(0.30 * (1.0 - depth))
		var length := leaf_length * _rng.randf_range(0.75, 1.15)
		_leaf(leaves[i][0], leaves[i][1], length, leaf_width * length / leaf_length, colour, 0.75, _rng.randf_range(-0.08, 0.08))
		if fruit.a > 0.0 and _rng.randf() < 0.16:
			_disc(leaves[i][0] + Vector2(_rng.randf_range(-6, 6), _rng.randf_range(2, 10)), size * _rng.randf_range(0.022, 0.03), fruit)


## A mass of leaves filling a ragged disc: for whole boughs seen from afar,
## and for hedges.
func _clump(origin: Vector2, size: float, leaf_length: float, leaf_width: float, base: Color, count: int, fill := 0.46) -> void:
	var centre := origin + Vector2(size, size) * 0.5
	for i in count:
		var depth := float(i) / count
		var a := _rng.randf() * TAU
		var r := sqrt(_rng.randf()) * size * fill
		# A ragged edge: some directions reach less far.
		r *= 0.80 + 0.20 * sin(a * 5.0 + 1.0) * sin(a * 3.0)
		var at := centre + Vector2(cos(a), sin(a)) * r
		var out := atan2(cos(a), -sin(a))
		var colour := _green(base, 0.16).darkened(0.42 * (1.0 - depth))
		var length := leaf_length * _rng.randf_range(0.75, 1.15)
		_leaf(at - Vector2(sin(out), -cos(out)) * length * 0.5, out + _rng.randf_range(-1.3, 1.3), length, leaf_width * length / leaf_length, colour, 0.75)


## Cypress: fans of fine scale-leaves pointing up, in a flame shape.
func _cypress(origin: Vector2, size: float, base: Color, dense: bool) -> void:
	var count := 2600 if dense else 1500
	for i in count:
		var depth := float(i) / count
		var t := _rng.randf()
		# Flame: widest a third of the way up.
		var half := size * (0.44 if dense else 0.36) * pow(sin(PI * pow(1.0 - t, 0.62)), 0.8)
		var x := _rng.randf_range(-1.0, 1.0)
		var at := origin + Vector2(size * 0.5 + x * half, size * (0.02 + 0.96 * t))
		var colour := _green(base, 0.2).darkened(0.45 * (1.0 - depth))
		_leaf(at + Vector2(0, size * 0.03), x * 0.5 + _rng.randf_range(-0.35, 0.35), size * _rng.randf_range(0.035, 0.07), size * 0.011, colour, 0.6, 0.0, false)


## Pine: tufts of long needles on a forking twig.
func _pine(origin: Vector2, size: float, base: Color) -> void:
	var wood := Color(0.33, 0.24, 0.17)
	var foot := origin + Vector2(size * 0.5, size * 0.98)
	var tips := []
	for k in 7:
		var angle := lerpf(-1.1, 1.1, k / 6.0) + _rng.randf_range(-0.1, 0.1)
		var length := size * _rng.randf_range(0.40, 0.62) * (1.0 - 0.25 * absf(angle))
		var tip := foot + Vector2(sin(angle), -cos(angle)) * length
		_stem(foot, tip, size * 0.014, wood)
		tips.append([tip, angle])
		tips.append([foot.lerp(tip, 0.6), angle])
	for round in 2:
		for tip in tips:
			for n in 34:
				var colour := _green(base, 0.2).darkened(0.35 * (1.0 - round))
				_leaf(tip[0], tip[1] + _rng.randf_range(-1.5, 1.5), size * _rng.randf_range(0.16, 0.26), size * 0.008, colour, 0.5, _rng.randf_range(-0.1, 0.1), false)


func _bark(origin: Vector2, size: int) -> void:
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX
	noise.fractal_octaves = 4
	noise.frequency = 0.02
	for y in size:
		for x in size:
			# Long furrows running up the trunk; the same at both sides, so it wraps.
			var wrap := sin(TAU * x / size) * 30.0
			var wrap2 := cos(TAU * x / size) * 30.0
			var furrow := noise.get_noise_3d(wrap * 3.2, y * 0.22, wrap2 * 3.2)
			var grain := noise.get_noise_3d(wrap * 9.0 + 50.0, y * 1.5, wrap2 * 9.0)
			var v := clampf(0.5 + 0.9 * furrow + 0.25 * grain, 0.0, 1.0)
			var c := Color(0.16, 0.12, 0.09).lerp(Color(0.46, 0.39, 0.31), v)
			var i := ((int(origin.y) + y) * _w + int(origin.x) + x) * 4
			_px[i] = c.r
			_px[i + 1] = c.g
			_px[i + 2] = c.b
			_px[i + 3] = 1.0


func _leaves() -> void:
	const T := 512
	_begin(T * 4, T * 2)
	var leaf := Color(0.30, 0.42, 0.17)
	# 0: a broadleaf spray.
	_spray(_tile(0, 0, T), T, T * 0.115, T * 0.055, leaf)
	# 1: a bough of broadleaf, seen from far enough not to see the twigs.
	_clump(_tile(1, 0, T), T, T * 0.075, T * 0.04, leaf, 1300)
	# 2: an orchard spray, with fruit.
	_spray(_tile(2, 0, T), T, T * 0.10, T * 0.045, Color(0.29, 0.40, 0.19), Color(0.80, 0.22, 0.10))
	# 3: a cypress frond.
	_cypress(_tile(3, 0, T), T, Color(0.15, 0.27, 0.15), false)
	# 4: a pine twig.
	_pine(_tile(0, 1, T), T, Color(0.20, 0.33, 0.15))
	# 5: bark.
	_bark(_tile(1, 1, T), T)
	# 6: small dense leaves, for hedges and bushes.
	_clump(_tile(2, 1, T), T, T * 0.05, T * 0.03, Color(0.24, 0.36, 0.15), 2600, 0.49)
	# 7: a cypress frond, fuller, for whole trees seen from afar.
	_cypress(_tile(3, 1, T), T, Color(0.15, 0.27, 0.15), true)
	_save("res://maps/vegetation/leaves.png", Color(0.24, 0.34, 0.14))


## Blades fanning out from the middle of the tile's lower edge.
func _tuft(origin: Vector2, size: float, base: Color, blades: int, tall: float, lean: float, width: float) -> void:
	for i in blades:
		var depth := float(i) / blades
		var foot := origin + Vector2(size * (0.5 + _rng.randf_range(-0.3, 0.3)), size * 0.995)
		var angle := _rng.randf_range(-lean, lean)
		var length := size * tall * _rng.randf_range(0.45, 1.0)
		var colour := _green(base, 0.18).darkened(0.30 * (1.0 - depth))
		# Dry blades among the green.
		if _rng.randf() < 0.12:
			colour = colour.lerp(Color(0.62, 0.55, 0.30), 0.6)
		_leaf(foot, angle, length, size * width, colour, 0.45, _rng.randf_range(-0.25, 0.25) + angle * 0.3, false)


func _cover() -> void:
	const T := 256
	_begin(T * 4, T * 2)
	var grass := Color(0.36, 0.46, 0.18)
	# 0: grass.
	_tuft(_tile(0, 0, T), T, grass, 110, 0.86, 0.6, 0.017)
	# 1: longer grass gone to seed.
	var o := _tile(1, 0, T)
	_tuft(o, T, Color(0.40, 0.46, 0.20), 70, 0.70, 0.5, 0.016)
	for i in 9:
		var foot := o + Vector2(T * _rng.randf_range(0.3, 0.7), T * 0.99)
		var angle := _rng.randf_range(-0.35, 0.35)
		var tip := foot + Vector2(sin(angle), -cos(angle)) * T * _rng.randf_range(0.7, 0.93)
		_stem(foot, tip, T * 0.008, Color(0.55, 0.52, 0.28))
		_leaf(tip.lerp(foot, 0.16), angle, T * 0.16, T * 0.035, Color(0.66, 0.58, 0.34), 1.0, 0.0, false)
	# 2: standing grain.
	o = _tile(2, 0, T)
	for i in 26:
		var foot := o + Vector2(T * _rng.randf_range(0.12, 0.88), T * 0.995)
		var angle := _rng.randf_range(-0.16, 0.16)
		var tip := foot + Vector2(sin(angle), -cos(angle)) * T * _rng.randf_range(0.72, 0.95)
		var straw := Color(0.70, 0.60, 0.30).darkened(_rng.randf() * 0.25)
		_stem(foot, tip, T * 0.010, straw)
		_leaf(foot.lerp(tip, 0.3), angle + _rng.randf_range(-0.6, 0.6), T * 0.3, T * 0.022, straw.darkened(0.1), 0.4, _rng.randf_range(-0.3, 0.3), false)
		_leaf(tip.lerp(foot, 0.2), angle, T * 0.2, T * 0.045, Color(0.80, 0.68, 0.34).darkened(_rng.randf() * 0.15), 1.0, 0.0, true)
	# 3: daisies and buttercups in grass.
	o = _tile(3, 0, T)
	_tuft(o, T, grass, 70, 0.6, 0.6, 0.017)
	for i in 11:
		var at := o + Vector2(T * _rng.randf_range(0.12, 0.88), T * _rng.randf_range(0.22, 0.6))
		_stem(Vector2(at.x + _rng.randf_range(-8, 8), o.y + T * 0.99), at, T * 0.008, Color(0.28, 0.42, 0.16))
		if i % 3 == 0:
			_disc(at, T * 0.035, Color(0.95, 0.80, 0.12))
		else:
			for p in 9:
				_leaf(at, TAU * p / 9.0, T * 0.06, T * 0.03, Color(0.96, 0.96, 0.93), 1.0, 0.0, false)
			_disc(at, T * 0.018, Color(0.92, 0.72, 0.10))
	# 4: poppies and cornflowers.
	o = _tile(0, 1, T)
	_tuft(o, T, Color(0.34, 0.44, 0.20), 60, 0.55, 0.6, 0.017)
	for i in 9:
		var at := o + Vector2(T * _rng.randf_range(0.12, 0.88), T * _rng.randf_range(0.15, 0.55))
		_stem(Vector2(at.x + _rng.randf_range(-8, 8), o.y + T * 0.99), at, T * 0.008, Color(0.28, 0.42, 0.16))
		if i % 3 == 0:
			for p in 8:
				_leaf(at, TAU * p / 8.0, T * 0.05, T * 0.02, Color(0.25, 0.33, 0.85), 1.0, 0.0, false)
		else:
			_disc(at, T * 0.045, Color(0.86, 0.12, 0.06))
			_disc(at, T * 0.012, Color(0.08, 0.05, 0.05))
	# 5: reeds.
	o = _tile(1, 1, T)
	for i in 20:
		var foot := o + Vector2(T * _rng.randf_range(0.2, 0.8), T * 0.995)
		var angle := _rng.randf_range(-0.2, 0.2)
		var length := T * _rng.randf_range(0.6, 0.97)
		_leaf(foot, angle, length, T * 0.03, _green(Color(0.38, 0.47, 0.20), 0.15).darkened(0.25 * (1.0 - i / 20.0)), 0.4, _rng.randf_range(-0.12, 0.12), false)
		if i % 4 == 0:
			var tip := foot + Vector2(sin(angle), -cos(angle)) * length * 0.9
			_stem(foot, tip, T * 0.008, Color(0.45, 0.47, 0.22))
			_leaf(tip, angle, T * 0.13, T * 0.04, Color(0.30, 0.18, 0.10), 1.0, 0.0, false)
	# 6: broad-leaved weeds.
	o = _tile(2, 1, T)
	for i in 22:
		var foot := o + Vector2(T * (0.5 + _rng.randf_range(-0.12, 0.12)), T * 0.995)
		var colour := _green(Color(0.27, 0.40, 0.17), 0.16).darkened(0.3 * (1.0 - i / 22.0))
		_leaf(foot, _rng.randf_range(-1.2, 1.2), T * _rng.randf_range(0.35, 0.7), T * 0.14, colour, 0.9, _rng.randf_range(-0.2, 0.2))
	# 7: a young crop plant.
	o = _tile(3, 1, T)
	for i in 16:
		var foot := o + Vector2(T * (0.5 + _rng.randf_range(-0.06, 0.06)), T * 0.995)
		var colour := _green(Color(0.30, 0.47, 0.16), 0.14).darkened(0.3 * (1.0 - i / 16.0))
		_leaf(foot, _rng.randf_range(-1.0, 1.0), T * _rng.randf_range(0.5, 0.9), T * 0.07, colour, 0.6, _rng.randf_range(-0.35, 0.35))
	_save("res://maps/vegetation/cover.png", Color(0.30, 0.40, 0.16))
