extends Node
## Lap timing for maps with a course (pieces from `maps/course_kit.gd`).
##
## A lap is the start arch, then every gate in order, then the arch again;
## on a course without an arch it is gate 1 round to gate 1. The clock starts
## when the quad first flies through the start, and each lap flows straight
## into the next. Gates count only in order and may be flown through either
## way; a missed gate has to be gone back for.
##
## The clock runs on flown time: it stops while the sim is paused.

const Kit := preload("res://maps/course_kit.gd")
const BEST_FILE := "user://best_laps.cfg"
## The quad counts as through an opening this far outside its edge, m: about
## its own half width, since the frame stops the rest of it anyway.
const MARGIN := 0.15

enum { WAITING, RUNNING }

## The lap's pieces in order: element 0 is the start and finish.
var gates: Array[Node3D] = []
var state := WAITING
## Index into `gates` of the piece to fly through next.
var next := 0
var lap := 0
var lap_time := 0.0
var last_lap := 0.0
var best_lap := 0.0
## Best lap of earlier sessions on this map, 0 if none.
var record := 0.0
## Time of the lap at the last gate passed, and how long ago that was.
var split := 0.0
var since_gate := 1000.0
var gates_passed := 0
## Gates of the present lap flown through so far.
var gates_in_lap := 0

var _map_key := ""
var _last := Vector3.ZERO
var _has_last := false
var _marker: Label3D
var _blip: AudioStreamPlayer
var _fanfare: AudioStreamPlayer


## Collect the course under `map`. Returns false if it has none.
func setup(map: Node, map_key: String) -> bool:
	_map_key = map_key
	var pieces: Array[Node3D] = []
	for node in map.get_tree().get_nodes_in_group(Kit.GROUP):
		if map.is_ancestor_of(node):
			pieces.append(node as Node3D)
	if pieces.size() < 2:
		return false
	pieces.sort_custom(func(a: Node3D, b: Node3D) -> bool: return int(a.get_meta("course_number")) < int(b.get_meta("course_number")))
	gates = pieces

	var saved := ConfigFile.new()
	if saved.load(BEST_FILE) == OK:
		record = saved.get_value("best", _map_key, 0.0)

	# A pointer to the next gate, seen through anything in the way.
	_marker = Label3D.new()
	_marker.font_size = 44
	_marker.outline_size = 12
	_marker.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_marker.fixed_size = true
	_marker.pixel_size = 0.0011
	_marker.no_depth_test = true
	_marker.render_priority = 10
	_marker.modulate = Color(1.0, 0.92, 0.3)
	add_child(_marker)
	_blip = _tone([[1320.0, 0.07]])
	_fanfare = _tone([[880.0, 0.09], [1320.0, 0.09], [1760.0, 0.16]])
	restart()
	return true


## Back to waiting at the start, clock at zero.
func restart() -> void:
	state = WAITING
	next = 0
	lap = 0
	lap_time = 0.0
	split = 0.0
	since_gate = 1000.0
	gates_passed = 0
	gates_in_lap = 0
	_has_last = false


## Where a restarted race should put the quad: the spawn point nearest the start.
func start_spawn(spawns: Array[Node3D]) -> int:
	var best := 0
	for i in spawns.size():
		if spawns[i].global_position.distance_to(gates[0].global_position) < spawns[best].global_position.distance_to(gates[0].global_position):
			best = i
	return best


## Call each frame with where the quad is and the flown time since the last call.
func advance(at: Vector3, delta: float, seen_from: Vector3) -> void:
	if state == RUNNING:
		lap_time += delta
	since_gate += delta
	if _has_last and delta > 0.0 and at.distance_to(_last) < 30.0:
		var through := _crossing(gates[next], _last, at)
		if through >= 0.0:
			# The part of this frame flown after the gate belongs to what follows.
			_passed(delta * (1.0 - through))
	_last = at
	_has_last = true
	_place_marker(seen_from)


func _passed(after: float) -> void:
	since_gate = 0.0
	if next == 0:
		if state == RUNNING:
			# Round: the lap ends here and the next begins.
			last_lap = lap_time - after
			if best_lap == 0.0 or last_lap < best_lap:
				best_lap = last_lap
			if record == 0.0 or last_lap < record:
				record = last_lap
				var saved := ConfigFile.new()
				saved.load(BEST_FILE)
				saved.set_value("best", _map_key, record)
				saved.save(BEST_FILE)
			_fanfare.play()
		else:
			_blip.play()
		state = RUNNING
		lap += 1
		lap_time = after
		split = 0.0
		gates_in_lap = 0
		if not _has_arch():
			# The first gate is itself the start.
			gates_in_lap = 1
			gates_passed += 1
	else:
		split = lap_time - after
		gates_passed += 1
		gates_in_lap += 1
		_blip.play()
	next = (next + 1) % gates.size()


func _has_arch() -> bool:
	return int(gates[0].get_meta("course_number")) == 0


## Where along the step from `from` to `to` (0..1) the quad went through the
## piece's opening, or -1 if it did not.
func _crossing(piece: Node3D, from: Vector3, to: Vector3) -> float:
	var opening: Array = piece.get_meta("course_opening")
	var center: Vector3 = opening[0]
	var size: Vector2 = opening[1]
	var level: bool = piece.get_meta("course_level", false)
	var inverse := piece.global_transform.affine_inverse()
	var a := inverse * from - center
	var b := inverse * to - center
	# Distance from the opening's plane, and position across it.
	var da := a.y if level else a.z
	var db := b.y if level else b.z
	if (da > 0.0) == (db > 0.0) or da == db:
		return -1.0
	var f := da / (da - db)
	var hit := a.lerp(b, f)
	var across := Vector2(hit.x, hit.z if level else hit.y)
	if absf(across.x) > size.x * 0.5 + MARGIN or absf(across.y) > size.y * 0.5 + MARGIN:
		return -1.0
	return f


func _place_marker(seen_from: Vector3) -> void:
	var piece := gates[next]
	var opening: Array = piece.get_meta("course_opening")
	var at: Vector3 = piece.global_transform * (opening[0] as Vector3)
	_marker.global_position = at
	var number := int(piece.get_meta("course_number"))
	var what := "START" if state == WAITING else ("FINISH" if number == 0 else str(number))
	_marker.text = "%s\n%d m" % [what, roundi(at.distance_to(seen_from))]


func set_marker_visible(on: bool) -> void:
	_marker.visible = on


## Lines for the HUD.
func readout() -> String:
	var count := gates.size() - 1 if _has_arch() else gates.size()
	var lines := PackedStringArray()
	if state == WAITING:
		lines.append("RACE: fly through the start")
	else:
		lines.append("LAP %d   %s   gate %d / %d" % [lap, clock(lap_time), gates_in_lap, count])
		if since_gate < 3.0 and split > 0.0:
			lines.append("split %s" % clock(split))
	if last_lap > 0.0:
		lines.append("last lap %s   best %s" % [clock(last_lap), clock(best_lap)])
	if record > 0.0:
		lines.append("record %s" % clock(record))
	lines.append("gates passed %d   (Enter: restart)" % gates_passed)
	return "\n".join(lines)


static func clock(seconds: float) -> String:
	return "%d:%05.2f" % [int(seconds / 60.0), fmod(seconds, 60.0)]


## A short run of beeps: [[frequency in Hz, length in s], ...].
func _tone(notes: Array) -> AudioStreamPlayer:
	const RATE := 22050
	var data := PackedByteArray()
	for note in notes:
		var count := int(RATE * float(note[1]))
		for i in count:
			# Fade each note in and out, or it clicks.
			var envelope := minf(1.0, minf(i, count - i) / (RATE * 0.008))
			var sample := int(9000.0 * envelope * sin(TAU * float(note[0]) * i / RATE))
			data.append(sample & 0xFF)
			data.append((sample >> 8) & 0xFF)
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = RATE
	stream.data = data
	var player := AudioStreamPlayer.new()
	player.stream = stream
	add_child(player)
	return player
