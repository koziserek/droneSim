extends Node3D
## A bare test field: level ground, a slalom of gates and a few towers.
## Cheap to draw and easy to judge distances on; useful for tuning.


## The slalom of gates and the towers. Off when a track is laid over the
## field instead (see tracks.gd).
@export var race_course := true


func _ready() -> void:
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50.0, -30.0, 0.0)
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 200.0
	add_child(sun)

	var sky := Sky.new()
	sky.sky_material = ProceduralSkyMaterial.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var world_env := WorldEnvironment.new()
	world_env.environment = env
	add_child(world_env)

	var ground_mat := ShaderMaterial.new()
	ground_mat.shader = preload("res://maps/shaders/checker.gdshader")
	var plane := PlaneMesh.new()
	plane.size = Vector2(4000.0, 4000.0)
	var ground := MeshInstance3D.new()
	ground.mesh = plane
	ground.material_override = ground_mat
	# Endless level ground for the drone, rather than the mesh's two triangles.
	ground.set_meta("ground_plane", 0.0)
	ground.add_to_group("no_collision")
	add_child(ground)

	var spawn := Marker3D.new()
	spawn.name = "Spawn"
	add_child(spawn)

	if not race_course:
		return
	var gate_mat := StandardMaterial3D.new()
	gate_mat.albedo_color = Color(0.95, 0.45, 0.1)
	for i in 8:
		_add_gate(Vector3(sin(i * 1.3) * 8.0, 0.0, -15.0 - i * 18.0), sin(i * 0.9) * 0.5, gate_mat)

	var tower_mat := StandardMaterial3D.new()
	tower_mat.albedo_color = Color(0.6, 0.62, 0.68)
	for i in 6:
		var h := 12.0 + 7.0 * (i % 3)
		var a := i * TAU / 6.0
		_add_box(self, Vector3(cos(a) * 60.0, h * 0.5, -80.0 + sin(a) * 60.0), Vector3(6.0, h, 6.0), tower_mat)


## A gate with a 3 m wide, 2.5 m tall opening.
func _add_gate(base: Vector3, yaw: float, mat: Material) -> void:
	var gate := Node3D.new()
	gate.position = base
	gate.rotation.y = yaw
	add_child(gate)
	_add_box(gate, Vector3(-1.6, 1.25, 0.0), Vector3(0.2, 2.5, 0.2), mat)
	_add_box(gate, Vector3(1.6, 1.25, 0.0), Vector3(0.2, 2.5, 0.2), mat)
	_add_box(gate, Vector3(0.0, 2.6, 0.0), Vector3(3.4, 0.2, 0.2), mat)


func _add_box(parent: Node3D, center: Vector3, size: Vector3, mat: Material) -> void:
	var mesh := BoxMesh.new()
	mesh.size = size
	var inst := MeshInstance3D.new()
	inst.mesh = mesh
	inst.position = center
	inst.material_override = mat
	parent.add_child(inst)
