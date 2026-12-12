extends RefCounted
## Times of day for any map. A map builds its own light and sky as it likes;
## `apply` then moves its sun and recolours light, sky and haze for the time
## chosen. It works on what it finds: a DirectionalLight3D named "Sun", a
## WorldEnvironment named "Environment", and the sky inside it.
##
## A map whose sky is a photograph offers its own skies instead, in the
## metadata `skies` on its root: {time: [panorama path, bearing of the sun
## in the picture, its elevation]}, both in degrees.

## In menu order. "default" leaves the map as it was built.
const TIMES := ["default", "morning", "noon", "golden", "dusk"]
const NAMES := {
	"default": "As the map has it", "morning": "Morning", "noon": "Midday",
	"golden": "Golden hour", "dusk": "Dusk",
}

## Sun elevation (degrees), its colour and strength, the drawn sky's colours,
## the strength of sky light, exposure, and the colour of the haze.
const LOOKS := {
	"morning": {"elevation": 21.0, "sun": Color(1.0, 0.91, 0.80), "energy": 2.6,
		"zenith": Color(0.10, 0.27, 0.62), "horizon": Color(0.80, 0.72, 0.62), "glow": Color(1.0, 0.66, 0.36),
		"ambient": 1.1, "exposure": 1.1, "haze": Color(0.68, 0.74, 0.84)},
	"noon": {"elevation": 58.0, "sun": Color(1.0, 0.97, 0.92), "energy": 3.1,
		"zenith": Color(0.07, 0.23, 0.66), "horizon": Color(0.62, 0.74, 0.90), "glow": Color(1.0, 0.95, 0.85),
		"ambient": 1.0, "exposure": 0.95, "haze": Color(0.62, 0.72, 0.86)},
	"golden": {"elevation": 9.0, "sun": Color(1.0, 0.72, 0.45), "energy": 2.3,
		"zenith": Color(0.09, 0.24, 0.56), "horizon": Color(0.86, 0.62, 0.42), "glow": Color(1.0, 0.52, 0.20),
		"ambient": 1.1, "exposure": 1.1, "haze": Color(0.80, 0.64, 0.52)},
	"dusk": {"elevation": 2.0, "sun": Color(1.0, 0.50, 0.30), "energy": 1.0,
		"zenith": Color(0.04, 0.09, 0.26), "horizon": Color(0.70, 0.40, 0.34), "glow": Color(1.0, 0.40, 0.18),
		"ambient": 0.9, "exposure": 1.3, "haze": Color(0.45, 0.40, 0.50)},
}


## How dark the shadows of clouds lie on the land at each time (0: a clear
## sky), see shaders/clouds.gdshaderinc. A map says otherwise in its
## metadata `cloud_shadows`: {time: darkness}.
const CLOUD_SHADOWS := {"default": 0.4, "morning": 0.35, "noon": 0.45, "golden": 0.3, "dusk": 0.15}


static func cloud_shadows(map: Node, time: String) -> float:
	var own: Dictionary = map.get_meta("cloud_shadows", {})
	return own.get(time, CLOUD_SHADOWS.get(time, 0.4))


## Set `map` to the time of day `time` (a key of `NAMES`).
static func apply(map: Node, time: String) -> void:
	if not LOOKS.has(time):
		return
	var look: Dictionary = LOOKS[time]
	var sun := map.find_child("Sun", true, false) as DirectionalLight3D
	var holder := map.find_child("Environment", true, false) as WorldEnvironment
	var env: Environment = holder.environment if holder else null
	var elevation: float = look["elevation"]

	var skies: Dictionary = map.get_meta("skies", {})
	var photo: Array = skies.get(time, [])
	if not photo.is_empty():
		# The photograph says where the sun stands.
		elevation = maxf(photo[2], 1.5)

	# Keep the sun's compass bearing: maps are laid out for it.
	var to_sun := Vector3(0.6, 0.0, 0.4)
	if sun:
		to_sun = sun.global_basis.z
	var level := Vector3(to_sun.x, 0.0, to_sun.z)
	level = level.normalized() if level.length() > 0.01 else Vector3(1.0, 0.0, 0.0)
	to_sun = level * cos(deg_to_rad(elevation)) + Vector3.UP * sin(deg_to_rad(elevation))
	if sun:
		sun.global_basis = Basis.looking_at(-to_sun)
		sun.light_color = look["sun"]
		sun.light_energy = look["energy"]
	if env == null:
		return
	env.ambient_light_energy = look["ambient"]
	env.tonemap_exposure = look["exposure"]
	env.fog_light_color = look["haze"]
	if env.sky == null:
		return
	var material := env.sky.sky_material
	if not photo.is_empty():
		var panorama := PanoramaSkyMaterial.new()
		panorama.panorama = load(photo[0])
		env.sky.sky_material = panorama
		env.sky_rotation = Vector3(0.0, atan2(to_sun.x, -to_sun.z) - deg_to_rad(photo[1]), 0.0)
		# Photographed skies are brighter than the drawn ones.
		env.tonemap_exposure = float(look["exposure"]) * 0.85
		env.ambient_light_energy = float(look["ambient"]) * 0.8
	elif material is ShaderMaterial:
		material.set_shader_parameter("zenith", look["zenith"])
		material.set_shader_parameter("horizon", look["horizon"])
		material.set_shader_parameter("sun_glow", look["glow"])
