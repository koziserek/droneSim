shader_type spatial;
render_mode cull_disabled, skip_vertex_transform;
// Ground cover near the camera: tufts of grass, flowers, reeds and crops,
// each a few crossed cards cut out of a picture. See maps/vegetation.gd.
//
// INSTANCE_CUSTOM: x which tile of the picture, y a random number, z the
// distance (m) at which this tuft has shrunk away to nothing. COLOR tints.

uniform sampler2D cover : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
/// Where the camera is, set every frame by vegetation.gd.
uniform vec3 eye;
uniform float wind = 1.0;
uniform vec2 wind_to = vec2(-0.74, -0.67);

#include "clouds.gdshaderinc"
varying float height;
varying float sunlit;

void vertex() {
	vec3 origin = MODEL_MATRIX[3].xyz;
	float reach = INSTANCE_CUSTOM.z;
	sunlit = cloud_light(origin);
	// Tufts sink into the ground with distance, the smallest first, so
	// the cover thins out rather than ending at a line.
	float grown = 1.0 - smoothstep(0.7 * reach, reach, distance(origin, eye));
	height = 1.0 - UV.y;
	float tile = INSTANCE_CUSTOM.x;
	UV = (vec2(mod(tile, 4.0), floor(tile / 4.0)) + 0.01 + UV * 0.98) / vec2(4.0, 2.0);
	float phase = origin.x * 0.9 + origin.z * 0.7 + INSTANCE_CUSTOM.y * 6.0;
	vec3 offset = mat3(MODEL_MATRIX) * VERTEX;
	float gust = sin(TIME * 1.7 + phase) * 0.6 + sin(TIME * 0.6 + phase * 0.3) * 0.4 + 0.4;
	offset.xz += wind_to * (gust * wind * 0.12 * height * height * length(MODEL_MATRIX[1].xyz));
	VERTEX = (VIEW_MATRIX * vec4(origin + offset * grown, 1.0)).xyz;
	// Lit as the ground is, so a field of tufts does not flicker with
	// the way each card happens to face.
	vec3 facing = normalize(mat3(MODEL_MATRIX) * NORMAL);
	NORMAL = mat3(VIEW_MATRIX) * normalize(vec3(facing.x * 0.25, 1.0, facing.z * 0.25));
}

void fragment() {
	vec4 c = texture(cover, UV);
	ALPHA = c.a;
	ALPHA_SCISSOR_THRESHOLD = 0.4;
	// Darker toward the root, where blades shade each other.
	ALBEDO = c.rgb * COLOR.rgb * mix(0.62, 1.0, smoothstep(0.0, 0.6, height)) * sunlit;
	if (!FRONT_FACING) {
		NORMAL = -NORMAL;
	}
	// Dull, like the ground under it: a sheen would make every tuft stand
	// out pale against the sun.
	ROUGHNESS = 1.0;
	SPECULAR = 0.08;
	BACKLIGHT = ALBEDO * 0.3;
}
