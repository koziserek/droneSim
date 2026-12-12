extends RefCounted
## Race tracks for any map: ten variants, laid out by rule over whatever the
## map is made of, so every map and every converted scenery pack gets them.
##
## What the rules are after (from what track builders and race organisers
## say makes a track good to fly):
##   - Flow. A lap is one line that can be flown without stopping: turns
##     follow from each other, their sharpness goes with the gap before
##     them, and nothing sharp comes straight after a long fast leg.
##   - Rhythm. Gaps vary: a fast leg, then two or three gates close
##     together, then room to breathe.
##   - Balance. Left and right turns both; shapes that cross themselves do
##     so at different heights.
##   - Height is part of the line: climbs, drops and one gate to dive
##     through, not a flat circuit at head height.
##   - Gates can be seen from the gate before: the straight line between
##     two gates is kept clear of the scenery, by lifting the line over what
##     is in the way or moving the gate aside.
##   - Difficulty comes from gap, turn, height and how near the scenery
##     the line runs, not from making gates hard to see.
##
## A track starts and ends at an arch a few metres in front of one of the
## map's spawn points. `build` needs the drone before its sim has started:
## it asks it where there is free space.

const Kit := preload("res://maps/course_kit.gd")

## Openings, width by height in metres.
const GATE_SIZES := {
	"training": ["Training, 4.0 x 3.2 m", Vector2(4.0, 3.2)],
	"championship": ["Championship, 2.1 x 1.8 m (7 x 6 ft)", Vector2(2.1, 1.8)],
	"standard": ["Standard, 1.5 x 1.5 m (5 x 5 ft)", Vector2(1.5, 1.5)],
}
## Realistic gates are frames on legs and can be hit; virtual ones are
## outlines of light with nothing to hit.
const GATE_STYLES := {"realistic": "Realistic (solid frames)", "virtual": "Virtual (light, not solid)"}

## The variants. `gates`: how many besides the start; `gap`: least and most
## metres between gates; `shape`: the lap's outline (see `_outline`);
## `height`: least and most metres of clear air under a gate; `wave`: how
## many times the height rises and falls in a lap; `weave`: sideways slalom,
## metres; `dive`: a gate to dive through; `room`: clear air kept round the
## line, m; `spawn`: which of the map's spawn points it starts from.
const VARIANTS := [
	{"id": "first_laps", "name": "First laps", "level": "Beginner",
		"about": "A wide, level oval of seven gates with long gaps. For learning the map and the gates.",
		"gates": 6, "gap": [28.0, 38.0], "shape": "oval", "height": [0.0, 0.0], "wave": 0, "weave": 0.0, "dive": false, "room": 2.0, "spawn": 0},
	{"id": "sprint", "name": "Sprint", "level": "Easy",
		"about": "Short and fast: two long legs and two sweeping ends. About a quarter of a kilometre.",
		"gates": 7, "gap": [30.0, 46.0], "shape": "stadium", "height": [0.0, 1.5], "wave": 1, "weave": 0.0, "dive": false, "room": 1.6, "spawn": 0},
	{"id": "flow", "name": "Flow", "level": "Easy",
		"about": "A bean-shaped lap of linked curves, left and right, with a gentle rise and fall.",
		"gates": 9, "gap": [22.0, 32.0], "shape": "bean", "height": [0.0, 3.0], "wave": 2, "weave": 0.0, "dive": false, "room": 1.6, "spawn": 1},
	{"id": "figure_eight", "name": "Figure eight", "level": "Medium",
		"about": "Two loops that cross in the middle, one pass above the other: as many left turns as right.",
		"gates": 10, "gap": [20.0, 30.0], "shape": "eight", "height": [0.0, 6.0], "wave": 1, "weave": 0.0, "dive": false, "room": 1.4, "spawn": 0},
	{"id": "slalom", "name": "Slalom", "level": "Medium",
		"about": "An oval whose long sides are slaloms: gates 12 to 18 m apart, set left and right of the line.",
		"gates": 12, "gap": [12.0, 18.0], "shape": "stadium", "height": [0.0, 1.0], "wave": 0, "weave": 5.0, "dive": false, "room": 1.2, "spawn": 2},
	{"id": "rollercoaster", "name": "Rollercoaster", "level": "Medium",
		"about": "Big climbs and drops round a three-cornered lap, and a gate to dive through from above.",
		"gates": 10, "gap": [22.0, 34.0], "shape": "trefoil", "height": [0.0, 12.0], "wave": 3, "weave": 0.0, "dive": true, "room": 1.4, "spawn": 1},
	{"id": "low_level", "name": "Low level", "level": "Hard",
		"about": "Everything at ground height and close to the scenery, with a slalom in the middle.",
		"gates": 12, "gap": [14.0, 26.0], "shape": "bean", "height": [0.0, 0.0], "wave": 0, "weave": 3.0, "dive": false, "room": 0.9, "spawn": 3},
	{"id": "technical", "name": "Technical", "level": "Hard",
		"about": "Fourteen gates in a small space: a four-leaf lap of tight turns, short gaps and quick changes of height.",
		"gates": 14, "gap": [10.0, 18.0], "shape": "clover", "height": [0.0, 5.0], "wave": 4, "weave": 0.0, "dive": false, "room": 1.0, "spawn": 2},
	{"id": "grand_tour", "name": "Grand tour", "level": "Hard",
		"about": "The long one: eighteen gates round the whole neighbourhood, every kind of leg, and a dive.",
		"gates": 18, "gap": [22.0, 44.0], "shape": "wander", "height": [0.0, 9.0], "wave": 3, "weave": 2.5, "dive": true, "room": 1.2, "spawn": 4},
	{"id": "gauntlet", "name": "Gauntlet", "level": "Expert",
		"about": "A crossing lap with slaloms, steep height changes, a dive and little room for error.",
		"gates": 16, "gap": [10.0, 24.0], "shape": "eight", "height": [0.0, 10.0], "wave": 4, "weave": 4.0, "dive": true, "room": 0.8, "spawn": 5},
]


## Index of the variant called `id`, or -1.
static func find(id: String) -> int:
	for i in VARIANTS.size():
		if VARIANTS[i]["id"] == id:
			return i
	return -1


## A point of a lap's outline, `t` (0..1) of the way round, in no particular
## place or direction: about two units across. `_lap_points` moves it so the
## lap starts at the origin, setting off along -Y.
static func _outline(shape: String, t: float) -> Vector2:
	var a := TAU * t
	match shape:
		"stadium":
			# Two long legs and two round ends.
			return Vector2(0.6 * cos(a), 1.7 * sin(a))
		"bean":
			var r := 1.0 + 0.32 * cos(2.0 * a + 0.6) + 0.18 * sin(3.0 * a)
			return Vector2(0.8 * r * cos(a), 1.1 * r * sin(a))
		"eight":
			# Starts at the tip of one loop; crosses itself at t = 0.25 and 0.75.
			return Vector2(1.15 * cos(a), 0.8 * sin(2.0 * a))
		"trefoil":
			var r := 0.75 + 0.45 * cos(3.0 * a)
			return Vector2(r * cos(a), r * sin(a))
		"clover":
			var r := 0.7 + 0.42 * cos(4.0 * a)
			return Vector2(r * cos(a), r * sin(a))
		"wander":
			var r := 1.0 + 0.25 * cos(2.0 * a + 1.0) + 0.2 * sin(3.0 * a + 0.4) + 0.12 * cos(5.0 * a)
			return Vector2(1.25 * r * cos(a), r * sin(a))
	return Vector2(0.8 * cos(a), 1.15 * sin(a))


## The outline as `count` + 1 points spaced as the variant's rhythm wants
## them (the first is the start), scaled so gaps average `gap`.
static func _lap_points(spec: Dictionary, rng: RandomNumberGenerator) -> Array[Vector2]:
	var shape: String = spec["shape"]
	# Walk the outline finely and measure it.
	const FINE := 720
	var along := PackedFloat32Array([0.0])
	var last := _outline(shape, 0.0)
	for i in range(1, FINE + 1):
		var p := _outline(shape, float(i) / FINE)
		along.append(along[i - 1] + p.distance_to(last))
		last = p
	var total := along[FINE]
	var count: int = spec["gates"] + 1
	# Gaps: a repeating long, short, short, middling beat, a little uneven.
	var beat := [1.35, 0.8, 0.75, 1.1]
	var gaps := PackedFloat32Array()
	var sum := 0.0
	for i in count:
		var g: float = beat[i % beat.size()] * rng.randf_range(0.9, 1.1)
		gaps.append(g)
		sum += g
	var least: float = spec["gap"][0]
	var most: float = spec["gap"][1]
	var mean := (least + most) * 0.5
	var scale := mean * count / total
	var out: Array[Vector2] = []
	var at := 0.0
	var k := 0
	for i in count:
		while k < FINE and along[k + 1] < at:
			k += 1
		var f := (at - along[k]) / maxf(along[k + 1] - along[k], 1e-6)
		out.append(_outline(shape, (k + f) / FINE) * scale)
		at += gaps[i] / sum * total
	# Start at the origin, heading along -Y.
	var heading := _outline(shape, 0.004) - _outline(shape, 0.0)
	var turn := Vector2(0.0, -1.0).angle() - heading.angle()
	var origin := out[0]
	for i in out.size():
		out[i] = (out[i] - origin).rotated(turn)
	return out


## Lay out variant `variant` on `map` and return the node holding it (already
## added to the map, its solid parts not yet handed to the drone), or null if
## no flyable lap could be found. `spawns` are the map's spawn points.
static func build(map: Node3D, drone: Node, variant: int, size_id: String, style_id: String, spawns: Array[Node3D]) -> Node3D:
	var spec: Dictionary = VARIANTS[variant]
	var size: Vector2 = GATE_SIZES.get(size_id, GATE_SIZES["training"])[1]
	var virtual := style_id == "virtual"
	var wanted: int = int(spec["gates"]) + 1

	# Look for the best place and direction for the lap: from the variant's
	# own spawn point first, straight ahead of it first, and from other
	# spawn points only if nothing good is found there. The same search on
	# the same map always ends at the same lap.
	var best: Array = []
	var best_score := -INF
	var best_spawn := 0
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(spec["id"])
	var flat := _lap_points(spec, rng)
	for nth in mini(spawns.size(), 4):
		var which := (int(spec["spawn"]) + nth) % spawns.size()
		var home := spawns[which]
		var ahead := -home.global_basis.z
		ahead = Vector3(ahead.x, 0.0, ahead.z).normalized()
		for swing: float in [0.0, 30.0, -30.0, 60.0, -60.0, 90.0, -90.0, 135.0, -135.0, 180.0]:
			var forward := ahead.rotated(Vector3.UP, deg_to_rad(swing))
			var right := Vector3(-forward.z, 0.0, forward.x)
			for distance: float in [14.0, 9.0, 22.0]:
				var start := home.global_position + forward * distance
				for mirror: float in [1.0, -1.0]:
					for grow: float in [1.0, 0.85, 0.7]:
						var placed := _place(drone, spec, size, flat, start, forward, right * mirror, grow, rng)
						# Prefer what is straight ahead of the spawn point.
						var score: float = placed[1] - 0.004 * absf(swing) - 0.3 * nth
						if score > best_score:
							best_score = score
							best = placed[0]
							best_spawn = which
			if best_score > wanted - 0.6:
				break
		if best.size() >= ceili(wanted * 0.85):
			break
	# A lap needs the start and most of its gates.
	if best.size() < maxi(4, ceili(wanted * 0.7)):
		return null

	var course := Node3D.new()
	course.name = "Course"
	map.add_child(course)
	var count := best.size()
	var number := 0
	var length := 0.0
	for i in count:
		var gate: Dictionary = best[i]
		var before: Vector3 = best[(i - 1 + count) % count]["at"]
		var after: Vector3 = best[(i + 1) % count]["at"]
		length += (gate["at"] as Vector3).distance_to(after)
		var heading := after - before
		heading = Vector3(heading.x, 0.0, heading.z)
		heading = heading.normalized() if heading.length() > 0.5 else Vector3.FORWARD
		var piece := Node3D.new()
		course.add_child(piece)
		piece.global_position = Vector3(gate["at"].x, gate["ground"], gate["at"].z)
		piece.rotation.y = atan2(heading.x, heading.z)
		var lift: float = gate["at"].y - size.y * 0.5 - gate["ground"]
		var color := Kit.lap_color(float(i) / count)
		if i == 0:
			_start_gate(piece, virtual, maxf(size.x * 1.5, 4.5), maxf(size.y * 1.2, 3.0))
		elif gate.get("dive", false):
			number += 1
			_dive_gate(piece, color, number, size, lift + size.y * 0.5, virtual)
		else:
			number += 1
			_gate(piece, color, lift, number, size, virtual)
	course.set_meta("track_spawn", best_spawn)
	course.set_meta("track_length", length)
	course.set_meta("track_gates", number)
	return course


## Put the flat lap `flat` on the map. Returns [gates, score]: each gate is
## {at (middle of its opening), ground, dive}; the score counts gates that
## found a place, less a little for every one that had to be lifted or moved.
static func _place(drone: Node, spec: Dictionary, size: Vector2, flat: Array[Vector2], start: Vector3, forward: Vector3, right: Vector3, grow: float, rng: RandomNumberGenerator) -> Array:
	var count := flat.size()
	var room: float = spec["room"]
	var low: float = spec["height"][0]
	var high: float = spec["height"][1]
	var waves: int = spec["wave"]
	var weave: float = spec["weave"]
	var gates: Array = []
	var score := 0.0
	var dive_at := count * 2 / 3 if spec["dive"] else -1
	var previous := Vector3.ZERO
	var previous_under := 0.0
	var first_under := 0.0
	for i in count:
		var t := float(i) / count
		var spot := start + right * flat[i].x * grow + forward * -flat[i].y * grow
		# Slalom: every other gate set to the side of the line, except near
		# the start and round the ends.
		if weave > 0.0 and i > 1 and i < count - 1:
			var before := flat[i - 1]
			var after := flat[(i + 1) % count]
			var turn := absf((flat[i] - before).angle_to(after - flat[i]))
			if turn < 0.6:
				var side := (after - before).orthogonal().normalized()
				spot += (right * side.x + forward * -side.y) * weave * (1.0 if i % 2 == 0 else -1.0)
		# Height: level at the start, then rising and falling as the variant says.
		var wanted := low
		if waves > 0 and i > 0:
			wanted = lerpf(low, high, 0.5 - 0.5 * cos(TAU * waves * t))
		if spec["shape"] == "eight" and absf(t - 0.75) < 0.6 / count + 0.02:
			# The second pass through the middle goes over the first.
			wanted = maxf(wanted, low + size.y + 3.5)
		var found := false
		var penalty := 0.0
		# Try the spot itself, then higher, then to the sides.
		for shift: Vector3 in [Vector3.ZERO, Vector3(0, 3, 0), Vector3(0, 6, 0), Vector3(6, 0, 0), Vector3(-6, 0, 0), Vector3(0, 0, 6), Vector3(0, 0, -6),
				Vector3(0, 10, 0), Vector3(10, 3, 0), Vector3(-10, 3, 0), Vector3(0, 3, 10), Vector3(0, 3, -10), Vector3(0, 16, 0), Vector3(0, 24, 0)]:
			if i == 0 and shift != Vector3.ZERO:
				break
			var x := spot.x + shift.x
			var z := spot.z + shift.z
			var ground := _ground(drone, Vector3(x, start.y + 150.0, z))
			if is_nan(ground):
				continue
			# Not up a cliff or down a hole from where the lap starts, and
			# not on top of the gate before.
			if i > 0 and absf(ground - gates[0]["ground"]) > 10.0 + high:
				continue
			if i > 0 and Vector2(x - previous.x, z - previous.z).length() < 0.6 * float(spec["gap"][0]):
				continue
			# Never under the start's own level by much: no gates down holes.
			var at := Vector3(x, ground + wanted + shift.y + size.y * 0.5 + (0.0 if wanted + shift.y > 0.0 else 0.05), z)
			# The opening itself must be empty, and the line to it clear by
			# `room`, or by what there is between the line and the ground.
			if not drone.space_is_free(at, minf(size.x, size.y) * 0.5 - 0.05):
				continue
			var under := at.y - ground - 0.15
			if i > 0 and not _clear(drone, previous, at, minf(room, minf(under, previous_under))):
				continue
			if i == count - 1 and not _clear(drone, at, gates[0]["at"], minf(room, minf(under, first_under))):
				continue
			if i == 0:
				first_under = under
			previous_under = under
			gates.append({"at": at, "ground": ground, "dive": i == dive_at})
			previous = at
			found = true
			# Dearer the further it had to move, and the further the ground
			# there is from the start's level (a lap should not climb a
			# cliff because a gate landed on top of one).
			penalty = 0.04 * shift.length() + 0.015 * absf(ground - gates[0]["ground"])
			break
		if found:
			score += 1.0 - minf(penalty, 0.6)
		elif i == 0:
			return [[], -1.0]
	# A dive gate needs height to dive from: lift it, and lower what follows.
	for i in gates.size():
		if gates[i]["dive"]:
			var top: Vector3 = gates[i]["at"]
			var lifted := Vector3(top.x, gates[i]["ground"] + maxf(8.0, top.y - gates[i]["ground"] + 5.0), top.z)
			var next: Vector3 = gates[(i + 1) % gates.size()]["at"]
			if i > 0 and drone.space_is_free(lifted, size.x * 0.5 + 0.6) and _clear(drone, gates[i - 1]["at"], lifted, 0.6) and _clear(drone, lifted, next, 0.6):
				gates[i]["at"] = lifted
			else:
				gates[i]["dive"] = false
	# A lap that lost gates may have been left with a turn back on itself.
	for i in gates.size():
		var a: Vector3 = gates[i]["at"]
		var b: Vector3 = gates[(i + 1) % gates.size()]["at"]
		var c: Vector3 = gates[(i + 2) % gates.size()]["at"]
		if absf(Vector2(b.x - a.x, b.z - a.z).angle_to(Vector2(c.x - b.x, c.z - b.z))) > deg_to_rad(135.0):
			score -= 1.0
	return [gates, score]


## Height of the highest ground at `from`'s x and z, looking down from it.
static func _ground(drone: Node, from: Vector3) -> float:
	var drop: float = drone.drop_below(from, 600.0)
	return NAN if drop < 0.0 else from.y - drop


## Is the straight line from `a` to `b` clear by `room` metres?
static func _clear(drone: Node, a: Vector3, b: Vector3, room: float) -> bool:
	var steps := maxi(1, ceili(a.distance_to(b) / maxf(room, 0.8)))
	for k in range(1, steps):
		if not drone.space_is_free(a.lerp(b, float(k) / steps), room):
			return false
	return true


# --- Gates -------------------------------------------------------------------

static func _gate(piece: Node3D, color: Color, lift: float, number: int, size: Vector2, virtual: bool) -> void:
	if not virtual:
		Kit.gate(piece, color, maxf(lift, 0.0), number, size.x, size.y)
		return
	var middle := Vector3(0.0, maxf(lift, 0.0) + size.y * 0.5, 0.0)
	Kit.mark(piece, number, middle, size)
	_outline_of_light(piece, middle, size, color, false)
	Kit.add_number(piece, number, middle + Vector3(0.0, size.y * 0.5 + 0.5, 0.0), color, size.x / 3.0)


## A gate lying flat, `up` metres above the ground, to dive down through.
static func _dive_gate(piece: Node3D, color: Color, number: int, size: Vector2, up: float, virtual: bool) -> void:
	var middle := Vector3(0.0, up, 0.0)
	Kit.mark(piece, number, middle, Vector2(size.x, size.x), true)
	if virtual:
		_outline_of_light(piece, middle, Vector2(size.x, size.x), color, true)
	else:
		var t := 0.1 * size.x
		var half := size.x * 0.5
		var paint := Kit.paint(color)
		for side: float in [-1.0, 1.0]:
			Kit.box(piece, middle + Vector3(side * (half + t * 0.5), 0.0, 0.0), Vector3(t, t, size.x + 2.0 * t), paint)
			Kit.box(piece, middle + Vector3(0.0, 0.0, side * (half + t * 0.5)), Vector3(size.x, t, t), paint)
			for end: float in [-1.0, 1.0]:
				# Four legs, well outside the opening.
				Kit.box(piece, Vector3(side * (half + t * 0.5), up * 0.5, end * (half + t * 0.5)), Vector3(0.12, up, 0.12), Kit.dark())
	Kit.add_number(piece, number, middle + Vector3(0.0, 1.2, 0.0), color, size.x / 3.0)
	# An arrow of light pointing down through it.
	var led := Kit.glow(color.lerp(Color.WHITE, 0.3), 3.0)
	for k in 3:
		Kit.box(piece, middle + Vector3(0.0, 1.6 + 0.9 * k, 0.0), Vector3(size.x * (0.5 - 0.12 * k), 0.06, 0.06), led, false)


static func _start_gate(piece: Node3D, virtual: bool, width: float, height: float) -> void:
	if not virtual:
		Kit.arch(piece, width, height)
		return
	var middle := Vector3(0.0, height * 0.5, 0.0)
	Kit.mark(piece, 0, middle, Vector2(width, height))
	_outline_of_light(piece, middle, Vector2(width, height), Color(1.0, 0.95, 0.85), false)
	var label := Label3D.new()
	label.text = "START"
	label.font_size = 120
	label.pixel_size = 0.006 * width / 4.5
	label.outline_size = 24
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.position = middle + Vector3(0.0, height * 0.5 + 0.5, 0.0)
	piece.add_child(label)


## A rectangle of light round an opening, upright or lying flat; not solid.
static func _outline_of_light(piece: Node3D, middle: Vector3, size: Vector2, color: Color, flat: bool) -> void:
	var led := Kit.glow(color.lerp(Color.WHITE, 0.25), 3.5)
	var haze := StandardMaterial3D.new()
	haze.albedo_color = Color(color, 0.10)
	haze.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	haze.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	haze.cull_mode = BaseMaterial3D.CULL_DISABLED
	var t := 0.07
	var up := Vector3(0.0, 0.0, 1.0) if flat else Vector3(0.0, 1.0, 0.0)
	var thick := Vector3(t, t, t)
	for side: float in [-1.0, 1.0]:
		var upright := Vector3(t, t, size.y + t) if flat else Vector3(t, size.y + t, t)
		Kit.box(piece, middle + Vector3(side * size.x * 0.5, 0.0, 0.0), upright, led, false)
		Kit.box(piece, middle + up * side * size.y * 0.5, Vector3(size.x + t, thick.y, thick.z), led, false)
	# A faint sheet in the opening, so its plane can be judged.
	var sheet := Kit.box(piece, middle, Vector3(size.x, 0.01, size.y) if flat else Vector3(size.x, size.y, 0.01), haze, false)
	sheet.sorting_offset = -1.0
	Kit.add_lamp(piece, middle, color, size.x / 3.0)
