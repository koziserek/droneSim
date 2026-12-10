shader_type spatial;
// Farmland. COLOR.r is a random number per plot and COLOR.g the direction
// its rows run in (as a fraction of a half turn), so neighbours differ.

uniform sampler2D noise_tex : repeat_enable, filter_linear_mipmap_anisotropic;
uniform vec3 crop : source_color = vec3(0.20, 0.30, 0.08);
uniform vec3 soil : source_color = vec3(0.16, 0.12, 0.07);
/// Distance between rows, m; 0 for none (pasture).
uniform float rows = 3.0;
/// How much soil shows between the rows.
uniform float bare = 0.3;

varying vec3 wpos;

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float dist = length(wpos - CAMERA_POSITION_WORLD);
	float n_mid = texture(noise_tex, wpos.xz / 140.0).r;
	float n_fine = texture(noise_tex, wpos.xz / 9.0).r;
	vec3 col = crop * mix(vec3(0.82, 0.86, 0.80), vec3(1.2, 1.12, 0.95), COLOR.r);
	col *= 0.8 + 0.4 * n_mid;
	// Drier, yellower stretches across the plain.
	float n_big = texture(noise_tex, wpos.xz / 1700.0 + 0.2).r;
	col = mix(col, col * vec3(1.35, 1.12, 0.75), smoothstep(0.35, 0.7, n_big) * 0.55);
	if (rows > 0.0) {
		float a = COLOR.g * PI;
		float across = dot(wpos.xz, vec2(cos(a), sin(a)));
		float furrow = smoothstep(0.25, 0.5, abs(fract(across / rows) - 0.5) * 2.0 * 0.5 + 0.25 * n_fine);
		// Rows too fine to draw at a distance average out.
		float fade = smoothstep(150.0, 900.0, dist);
		col = mix(col, soil, bare * mix(furrow, 0.5, fade));
	}
	float n_grain = texture(noise_tex, wpos.xz / 1.3).r;
	col *= 0.84 + 0.16 * n_fine + 0.16 * n_grain;
	ALBEDO = col;
	ROUGHNESS = 1.0;
	SPECULAR = 0.15;
}
