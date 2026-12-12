shader_type spatial;
render_mode cull_back, depth_draw_never;
// Lake water: colour deepens with depth, ripples catch the sun.

uniform sampler2D depth_tex : hint_depth_texture, filter_nearest, repeat_disable;
uniform sampler2D ripples : hint_normal, repeat_enable, filter_linear_mipmap_anisotropic;
uniform vec3 shallow : source_color = vec3(0.08, 0.36, 0.36);
uniform vec3 deep : source_color = vec3(0.01, 0.07, 0.11);
/// Off for water that is a flat sheet laid on the ground: no depth to read.
uniform bool shoreline = true;
/// Which way and how fast the surface drifts, m/s (x, z): for canals and streams.
uniform vec2 flow = vec2(0.0);

varying vec3 wpos;

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 uv = wpos.xz - flow * TIME;
	vec3 n1 = texture(ripples, uv * 0.045 + TIME * vec2(0.011, 0.006)).rgb;
	vec3 n2 = texture(ripples, uv * 0.17 - TIME * vec2(0.013, 0.019)).rgb;
	vec3 n3 = texture(ripples, uv * 0.011 + TIME * vec2(-0.002, 0.003)).rgb;
	NORMAL_MAP = (n1 + n2 + n3) / 3.0;
	float dist = length(wpos - CAMERA_POSITION_WORLD);
	NORMAL_MAP_DEPTH = mix(0.55, 0.12, smoothstep(30.0, 700.0, dist));

	float fresnel = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 4.0);
	if (shoreline) {
		float depth = texture(depth_tex, SCREEN_UV).r;
		vec4 behind = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, depth, 1.0);
		float thickness = max(VERTEX.z - behind.z / behind.w, 0.0);
		float t = 1.0 - exp(-thickness * 0.22);
		ALBEDO = mix(shallow, deep, t) * (1.0 - fresnel * 0.6);
		// Thin foam line where the water meets the land.
		float foam = (1.0 - smoothstep(0.0, 0.35, thickness)) * 0.5;
		ALBEDO = mix(ALBEDO, vec3(0.8), foam);
		ALPHA = clamp(thickness * 4.0, 0.0, 1.0) * mix(0.72, 0.97, max(t, fresnel));
	} else {
		ALBEDO = mix(shallow, deep, 0.7) * (1.0 - fresnel * 0.6);
	}
	ROUGHNESS = 0.07;
	SPECULAR = 0.7;
	METALLIC = 0.0;
}
