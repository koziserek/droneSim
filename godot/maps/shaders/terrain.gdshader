shader_type spatial;
// Ground of the valley map: grass, rock on slopes, snow up high, sand at the
// waterline. Vertex colour red = how wooded the spot is.

uniform sampler2D noise_tex : repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D detail_normal : hint_normal, repeat_enable, filter_linear_mipmap_anisotropic;
uniform float water_level = -2.0;
uniform float field_radius = 75.0;

#include "clouds.gdshaderinc"
varying vec3 wpos;
varying vec3 wnormal;

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnormal = NORMAL;
	TANGENT = normalize(cross(NORMAL, vec3(0.0, 0.0, 1.0)));
	BINORMAL = normalize(cross(NORMAL, TANGENT));
}

void fragment() {
	float n_big = texture(noise_tex, wpos.xz / 310.0).r;
	float n_mid = texture(noise_tex, wpos.xz / 47.0 + 0.37).r;
	float n_fine = texture(noise_tex, wpos.xz / 6.3).r;
	float slope = 1.0 - normalize(wnormal).y;

	vec3 grass = mix(vec3(0.045, 0.10, 0.02), vec3(0.17, 0.24, 0.045), smoothstep(0.3, 0.7, n_big));
	grass = mix(grass, vec3(0.20, 0.21, 0.06), smoothstep(0.5, 0.8, n_mid) * 0.3);
	float n_grain = texture(noise_tex, wpos.xz / 1.3).r;
	grass *= 0.86 + 0.14 * n_fine + 0.14 * n_grain;
	grass = mix(grass, vec3(0.025, 0.05, 0.018), COLOR.r * 0.8);

	vec3 rock = mix(vec3(0.13, 0.115, 0.10), vec3(0.30, 0.27, 0.24), n_mid) * (0.7 + 0.6 * n_fine);
	float rock_m = smoothstep(0.20, 0.40, slope + (n_mid - 0.5) * 0.18);
	vec3 col = mix(grass, rock, rock_m);

	float snow = smoothstep(400.0, 500.0, wpos.y + (n_big - 0.5) * 160.0)
			* (1.0 - smoothstep(0.5, 0.75, slope));
	col = mix(col, vec3(0.80, 0.84, 0.90), snow);

	float above = wpos.y - water_level;
	float shore = 1.0 - smoothstep(0.15, 1.3, above + (n_fine - 0.5) * 0.7);
	col = mix(col, vec3(0.30, 0.25, 0.15) * (0.8 + 0.4 * n_fine), shore);
	col *= mix(1.0, 0.5, smoothstep(0.25, -0.6, above));

	// The mown flying field.
	float r = length(wpos.xz);
	float field = 1.0 - smoothstep(field_radius * 0.82, field_radius, r + (n_mid - 0.5) * 22.0);
	float stripe = smoothstep(0.47, 0.53, abs(fract(wpos.x / 9.0) - 0.5) * 2.0);
	vec3 mown = mix(vec3(0.085, 0.16, 0.03), vec3(0.115, 0.195, 0.04), stripe) * (0.88 + 0.12 * n_fine + 0.12 * n_grain);
	col = mix(col, mown, field * (1.0 - rock_m));

	ALBEDO = col * cloud_light(wpos);
	ROUGHNESS = mix(0.95, 0.55, snow);
	SPECULAR = 0.25;
	float near = 1.0 - smoothstep(60.0, 250.0, length(wpos - CAMERA_POSITION_WORLD));
	NORMAL_MAP = texture(detail_normal, wpos.xz / 3.0).rgb;
	NORMAL_MAP_DEPTH = mix(0.15, 0.4, near) * mix(1.0, 2.5, rock_m) * (1.0 - snow * 0.7);
}
