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

/// The open land (see citadel_land.gd): the plots are not separate meshes
/// but drawn here, from where the generator laid them out in rings round the
/// city. `plot_map` has a texel per plot (column along the ring, ring): its
/// crop (an index into the lists below, 0 for none) and two random numbers.
uniform bool plots = false;
uniform sampler2D plot_map : filter_nearest, repeat_disable;
uniform vec3 plot_crop[7];
uniform float plot_rows[7];
uniform float plot_bare[7];
const float PLOTS_FROM = 550.0;
const float PLOT_DEPTH = 320.0;
const float PLOT_LENGTH = 340.0;
const float PLOT_GAP = 7.0;
const float PLOT_SECTOR = 112.0;

/// Lay photographed surfaces over the drawn ones, see surface.gdshaderinc.
uniform bool fancy = false;
uniform sampler2D ground_albedo : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D ground_normal : hint_normal, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D ground_arm : repeat_enable, filter_linear_mipmap_anisotropic;
uniform vec3 ground_mean = vec3(0.5);
/// Width of ground one repeat of the picture covers, m.
uniform float ground_size = 2.0;

#include "surface.gdshaderinc"
#include "clouds.gdshaderinc"

varying vec3 wpos;
varying vec3 wnormal;

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnormal = normalize(MODEL_NORMAL_MATRIX * NORMAL);
}

void fragment() {
	float dist = length(wpos - CAMERA_POSITION_WORLD);
	float n_mid = texture(noise_tex, wpos.xz / 140.0).r;
	float n_fine = texture(noise_tex, wpos.xz / 9.0).r;
	vec3 crop_here = crop;
	float rows_here = rows;
	float bare_here = bare;
	vec2 plot = COLOR.rg;
	if (plots) {
		plot = vec2(0.5);
		float r = length(wpos.xz);
		float ring = floor((r - PLOTS_FROM) / PLOT_DEPTH);
		float inner = PLOTS_FROM + ring * PLOT_DEPTH;
		float count = max(1.0, floor(radians(2.0 * PLOT_SECTOR) * (inner + 0.5 * PLOT_DEPTH) / PLOT_LENGTH));
		float along = (degrees(atan(-wpos.z, wpos.x)) + PLOT_SECTOR) / (2.0 * PLOT_SECTOR) * count;
		if (ring >= 0.0 && ring < 64.0 && along >= 0.0 && along < min(count, 256.0)) {
			vec4 texel = texelFetch(plot_map, ivec2(int(along), int(ring)), 0);
			int use = int(texel.r * 255.0 + 0.5);
			// Metres inside the plot's edge; the strip between plots is left as grass.
			float edge = min(min(r - inner, inner + PLOT_DEPTH - r),
					min(fract(along), 1.0 - fract(along)) * radians(2.0 * PLOT_SECTOR) / count * r) - PLOT_GAP;
			float inside = smoothstep(-0.5, 0.5, edge / max(fwidth(r), 0.02));
			// Steep ground (stream banks, the river's edge) is left rough.
			inside *= smoothstep(0.90, 0.97, normalize(wnormal).y);
			if (use > 0 && use < 7 && inside > 0.0) {
				crop_here = mix(crop, plot_crop[use], inside);
				rows_here = plot_rows[use];
				bare_here = plot_bare[use] * inside;
				plot = texel.gb;
			}
		}
	}
	vec3 col = crop_here * mix(vec3(0.82, 0.86, 0.80), vec3(1.2, 1.12, 0.95), plot.r);
	col *= 0.8 + 0.4 * n_mid;
	// Drier, yellower stretches across the plain.
	float n_big = texture(noise_tex, wpos.xz / 1700.0 + 0.2).r;
	col = mix(col, col * vec3(1.35, 1.12, 0.75), smoothstep(0.35, 0.7, n_big) * 0.55);
	if (rows_here > 0.0) {
		float a = plot.g * PI;
		float across = dot(wpos.xz, vec2(cos(a), sin(a)));
		float furrow = smoothstep(0.25, 0.5, abs(fract(across / rows_here) - 0.5) * 2.0 * 0.5 + 0.25 * n_fine);
		// Rows too fine to draw average out: far away, and sooner where the
		// ground is seen at a shallow angle and a pixel spans several rows
		// (drawn anyway, they turn into bands that shift as the view turns).
		float fade = max(smoothstep(30.0 * rows_here, 160.0 * rows_here, dist), smoothstep(0.2, 0.6, fwidth(across / rows_here)));
		col = mix(col, soil, bare_here * mix(furrow, 0.5, fade));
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
	ALBEDO = col * cloud_light(wpos);
	ROUGHNESS = 1.0;
	SPECULAR = 0.15;
}
