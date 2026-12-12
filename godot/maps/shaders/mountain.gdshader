shader_type spatial;
// Mountainsides: scrub at the foot, bare rock above, snow on the heights.

uniform sampler2D noise_tex : repeat_enable, filter_linear_mipmap_anisotropic;
uniform float snow_line = 1150.0;
uniform vec3 plain : source_color = vec3(0.10, 0.17, 0.05);

/// Lay photographed surfaces over the drawn ones, see surface.gdshaderinc.
uniform bool fancy = false;
uniform sampler2D rock_albedo : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D rock_normal : hint_normal, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D rock_arm : repeat_enable, filter_linear_mipmap_anisotropic;
uniform vec3 rock_mean = vec3(0.5);
/// Width of ground one repeat of the picture covers, m.
uniform float rock_size = 55.0;

#include "surface.gdshaderinc"
#include "clouds.gdshaderinc"

varying vec3 wpos;
varying vec3 wnormal;

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnormal = normalize(MODEL_NORMAL_MATRIX * NORMAL);
}

void fragment() {
	vec3 n = normalize(wnormal);
	float slope = 1.0 - n.y;
	float n_big = texture(noise_tex, wpos.xz / 2300.0).r;
	float n_mid = texture(noise_tex, wpos.xz / 310.0 + 0.4).r;
	float n_fine = texture(noise_tex, wpos.xz / 37.0).r;
	// Tilted beds of rock.
	float beds = texture(noise_tex, vec2(wpos.x / 700.0 + wpos.z / 1100.0, wpos.y / 25.0 + n_mid * 0.25)).r;

	vec3 rock = mix(vec3(0.10, 0.095, 0.095), vec3(0.20, 0.19, 0.18), beds) * (0.75 + 0.5 * n_fine);
	rock = mix(rock, rock * vec3(1.12, 1.0, 0.86), n_big);
	vec3 scrub = mix(plain, vec3(0.16, 0.17, 0.07), n_mid) * (0.8 + 0.4 * n_fine);
	float green = (1.0 - smoothstep(60.0, 520.0, wpos.y + (n_mid - 0.5) * 300.0)) * (1.0 - smoothstep(0.25, 0.5, slope));
	vec3 col = mix(rock, scrub, green);
	float dist = length(wpos - CAMERA_POSITION_WORLD);
	vec2 tuv = wpos.xz / rock_size;
	vec3 bump = vec3(0.0, 0.0, 1.0);
	vec3 orm = vec3(1.0, 0.95, 0.0);
	if (fancy) {
		vec3 colour;
		surface(rock_albedo, rock_normal, rock_arm, noise_tex, tuv, smoothstep(400.0, 2500.0, dist), colour, bump, orm);
		col *= mix(vec3(1.0), variation(colour, rock_mean), 0.55);
		bump = normalize(vec3(bump.xy * 0.6, bump.z));
	}

	// Higher up, snow holds on steeper rock.
	float steep = mix(0.38, 0.72, smoothstep(snow_line, snow_line + 650.0, wpos.y));
	float snow = smoothstep(snow_line - 120.0, snow_line + 160.0, wpos.y + (n_mid - 0.5) * 500.0 + (n_fine - 0.5) * 120.0)
			* (1.0 - smoothstep(steep, steep + 0.24, slope + (n_fine - 0.5) * 0.15));
	col = mix(col, vec3(0.86, 0.89, 0.94), snow);

	ALBEDO = col * cloud_light(wpos);
	if (fancy) {
		// Snow lies smooth over the rock.
		bump = normalize(mix(bump, vec3(0.0, 0.0, 1.0), max(snow * 0.85, smoothstep(6000.0, 20000.0, dist))));
		NORMAL = bend(VERTEX, NORMAL, tuv, bump);
		AO = mix(orm.r, 1.0, snow);
		AO_LIGHT_AFFECT = 0.25;
	}
	ROUGHNESS = mix(0.95, 0.6, snow);
	SPECULAR = 0.25;
}
