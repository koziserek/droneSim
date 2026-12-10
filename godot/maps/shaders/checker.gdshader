shader_type spatial;

uniform float cell = 5.0;
varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 c = floor(world_pos.xz / cell);
	float k = mod(c.x + c.y, 2.0);
	// Fade the checker out with distance so it doesn't shimmer at the horizon.
	float fade = clamp(length(world_pos - CAMERA_POSITION_WORLD) / 400.0, 0.0, 1.0);
	ALBEDO = mix(vec3(0.19, 0.33, 0.17), vec3(0.25, 0.41, 0.21), mix(k, 0.5, fade));
	ROUGHNESS = 1.0;
}
