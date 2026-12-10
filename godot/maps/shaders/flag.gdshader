shader_type spatial;
render_mode cull_disabled;
// A feather flag flapping from its pole (the pole is at UV.x = 0).

uniform vec3 tint : source_color = vec3(1.0, 0.3, 0.1);
/// Length of the flag from the pole, m: bigger flags wave bigger.
uniform float reach = 0.9;

void vertex() {
	float loose = UV.x * UV.x;
	float phase = MODEL_MATRIX[3].x + MODEL_MATRIX[3].z;
	VERTEX.z += sin(TIME * 5.0 + phase - UV.x * 5.0 + UV.y * 3.0) * 0.18 * reach * loose;
	VERTEX.z += sin(TIME * 8.3 + phase * 2.0 - UV.x * 11.0) * 0.055 * reach * loose;
}

void fragment() {
	float band = step(0.5, fract(UV.y * 3.0));
	ALBEDO = tint * mix(0.75, 1.0, band);
	ROUGHNESS = 0.8;
	BACKLIGHT = tint * 0.6;
}
