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

/// Lay photographed surfaces over the drawn ones, see surface.gdshaderinc.
uniform bool fancy = false;
uniform sampler2D ground_albedo : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D ground_normal : hint_normal, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D ground_arm : repeat_enable, filter_linear_mipmap_anisotropic;
uniform vec3 ground_mean = vec3(0.5);
/// Width of ground one repeat of the picture covers, m.
uniform float ground_size = 2.0;

#include "surface.gdshaderinc"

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
		// Rows too fine to draw average out: far away, and sooner where the
		// ground is seen at a shallow angle and a pixel spans several rows
		// (drawn anyway, they turn into bands that shift as the view turns).
		float fade = max(smoothstep(150.0, 900.0, dist), smoothstep(0.25, 0.8, fwidth(across / rows)));
		col = mix(col, soil, bare * mix(furrow, 0.5, fade));
	}
	float n_grain = texture(noise_tex, wpos.xz / 1.3).r;
	col *= 0.84 + 0.16 * n_fine + 0.16 * n_grain;
	if (fancy) {
		vec3 colour, bump, orm;
		vec2 tuv = wpos.xz / ground_size;
		surface(ground_albedo, ground_normal, ground_arm, noise_tex, tuv, smoothstep(25.0, 150.0, dist), colour, bump, orm);
		col *= variation(colour, ground_mean);
		bump = normalize(mix(bump, vec3(0.0, 0.0, 1.0), smoothstep(200.0, 900.0, dist)));
		NORMAL = bend(VERTEX, NORMAL, tuv, bump);
		AO = orm.r;
		AO_LIGHT_AFFECT = 0.25;
	}
	ALBEDO = col;
	ROUGHNESS = 1.0;
	SPECULAR = 0.15;
}
