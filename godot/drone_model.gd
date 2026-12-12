extends Node3D
## What the quad looks like from outside: a 5" freestyle frame built from
## simple shapes, sized from the sim's own rotor layout so it matches what
## collides and flies. Front props are orange and the tail light is red, to
## tell which way it points from a distance.
##
## Forward is -Z, up is +Y, and the origin is the centre of mass.

const BLADES := 3
## Rotor speed (rad/s) by which single blades have blurred into a disc.
const BLUR_SPEED := 500.0

var _props: Array[Node3D] = []
var _discs: Array[StandardMaterial3D] = []
var _disc_nodes: Array[MeshInstance3D] = []
var _blades: Array[StandardMaterial3D] = []
var _turns: PackedFloat32Array = []
var _layout: PackedVector4Array = []
var _meshes: Array[MeshInstance3D] = []


## `layout` is `Drone.get_rotor_layout()`: hub position in x, y, z and the
## turning direction in w, per rotor.
func setup(layout: PackedVector4Array, prop_radius: float) -> void:
	var carbon := _mat(Color(0.035, 0.035, 0.04), 0.55, 0.3)
	var metal := _mat(Color(0.25, 0.26, 0.28), 0.35, 0.9)
	var hub_y := layout[0].y
	var reach := Vector2(layout[0].x, layout[0].z).length()

	# Frame: two arms crossing, a bottom and a top plate, the stack between.
	for angle in [45.0, -45.0]:
		var arm := _box(Vector3(2.0 * reach + 0.03, 0.005, 0.016), Vector3(0.0, hub_y - 0.021, 0.0), carbon)
		arm.rotation_degrees.y = angle
	_box(Vector3(0.042, 0.004, 0.16), Vector3(0.0, hub_y - 0.021, 0.0), carbon)
	_box(Vector3(0.038, 0.003, 0.14), Vector3(0.0, hub_y + 0.012, 0.0), carbon)
	_box(Vector3(0.030, 0.022, 0.030), Vector3(0.0, hub_y - 0.006, 0.005), _mat(Color(0.05, 0.16, 0.10), 0.6, 0.0))
	for x in [-0.016, 0.016]:
		for z in [-0.06, 0.0, 0.06]:
			_cylinder(0.0025, 0.03, Vector3(x, hub_y - 0.004, z), _mat(Color(0.75, 0.15, 0.1), 0.4, 0.8))

	# Battery strapped on top, camera in the nose, antenna and light at the tail.
	_box(Vector3(0.038, 0.032, 0.078), Vector3(0.0, hub_y + 0.030, 0.005), _mat(Color(0.85, 0.65, 0.08), 0.5, 0.0))
	_box(Vector3(0.040, 0.034, 0.016), Vector3(0.0, hub_y + 0.030, 0.005), carbon)
	var camera := _box(Vector3(0.020, 0.020, 0.018), Vector3(0.0, hub_y - 0.004, -0.072), _mat(Color(0.08, 0.08, 0.09), 0.5, 0.2))
	camera.rotation_degrees.x = 25.0
	var lens := _cylinder(0.007, 0.008, Vector3(0.0, hub_y + 0.001, -0.083), _mat(Color(0.02, 0.02, 0.05), 0.05, 0.6))
	lens.rotation_degrees.x = 90.0 - 25.0
	var antenna := _cylinder(0.0015, 0.07, Vector3(0.0, hub_y + 0.035, 0.085), carbon)
	antenna.rotation_degrees.x = 30.0
	var light := StandardMaterial3D.new()
	light.albedo_color = Color(0.4, 0.0, 0.0)
	light.emission_enabled = true
	light.emission = Color(1.0, 0.05, 0.02)
	light.emission_energy_multiplier = 4.0
	_box(Vector3(0.030, 0.006, 0.004), Vector3(0.0, hub_y - 0.008, 0.081), light)

	# Motors and props.
	for i in layout.size():
		var at := Vector3(layout[i].x, layout[i].y, layout[i].z)
		var front := at.z < 0.0
		_cylinder(0.0135, 0.016, at + Vector3(0.0, -0.011, 0.0), metal)
		_cylinder(0.0045, 0.008, at + Vector3(0.0, 0.001, 0.0), metal)
		var colour := Color(1.0, 0.42, 0.05) if front else Color(0.12, 0.12, 0.13)

		var prop := Node3D.new()
		prop.position = at
		add_child(prop)
		var blade_mat := _mat(colour, 0.5, 0.0)
		blade_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		# Blades are pitched against the way they turn.
		var pitch: float = 14.0 * layout[i].w
		for b in BLADES:
			var arm := Node3D.new()
			arm.rotation.y = TAU * b / BLADES
			prop.add_child(arm)
			var blade := MeshInstance3D.new()
			var mesh := BoxMesh.new()
			mesh.size = Vector3(prop_radius - 0.004, 0.0012, 0.013)
			blade.mesh = mesh
			blade.material_override = blade_mat
			blade.position.x = 0.004 + 0.5 * mesh.size.x
			blade.rotation_degrees.x = pitch
			arm.add_child(blade)
			_meshes.append(blade)
		_props.append(prop)
		_blades.append(blade_mat)

		# What a fast prop looks like: a faint disc.
		var disc_mat := StandardMaterial3D.new()
		disc_mat.albedo_color = Color(colour, 0.0)
		disc_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		disc_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		disc_mat.roughness = 0.6
		var disc := _cylinder(prop_radius, 0.0015, at, disc_mat)
		disc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_meshes.erase(disc)
		_discs.append(disc_mat)
		_disc_nodes.append(disc)
	_turns.resize(layout.size())
	_turns.fill(0.0)
	_layout = layout


## Turn the props by `delta` seconds at `speeds` (rad/s per rotor).
func update(speeds: PackedFloat32Array, delta: float) -> void:
	for i in _props.size():
		var speed := absf(speeds[i])
		# Clockwise seen from above is a negative turn about +Y.
		_turns[i] = fposmod(_turns[i] - _layout[i].w * speed * delta, TAU)
		_props[i].rotation.y = _turns[i]
		var blur := clampf(speed / BLUR_SPEED, 0.0, 1.0)
		_blades[i].albedo_color.a = 1.0 - 0.85 * blur
		_discs[i].albedo_color.a = 0.28 * blur


## Seen through its own camera the quad is not drawn, only its shadow.
func set_shadow_only(on: bool) -> void:
	for mesh in _meshes:
		mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY if on else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	for disc in _disc_nodes:
		disc.visible = not on


func _mat(colour: Color, roughness: float, metallic: float) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = colour
	mat.roughness = roughness
	mat.metallic = metallic
	return mat


func _box(size: Vector3, at: Vector3, mat: Material) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	return _add(mesh, at, mat)


func _cylinder(radius: float, height: float, at: Vector3, mat: Material) -> MeshInstance3D:
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = height
	mesh.radial_segments = 24
	mesh.rings = 1
	return _add(mesh, at, mat)


func _add(mesh: Mesh, at: Vector3, mat: Material) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.material_override = mat
	node.position = at
	add_child(node)
	_meshes.append(node)
	return node
