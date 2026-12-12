shader_type spatial;
// Masonry and rock for meshes without UVs, mapped from world position.
// Sides get courses of blocks, fading into natural rock where `rock` says
// so; level tops get flagstones.

uniform sampler2D noise_tex : repeat_enable, filter_linear_mipmap_anisotropic;
uniform vec3 stone : source_color = vec3(0.80, 0.78, 0.73);
uniform vec3 top : source_color = vec3(0.62, 0.60, 0.55);
/// Width and height of a block, m.
uniform vec2 block = vec2(0.64, 0.32);
/// Size of a paving slab on level tops, m.
uniform float slab = 0.6;
/// How much of the sides is natural rock showing through, 0..1.
uniform float rock = 0.0;
/// Darker band of damp and moss at the foot of walls standing on y = `foot`.
uniform float foot = -1000.0;
/// Height of one storey of the city, m: its faces repeat with this.
uniform float storey = 35.56;
/// 1 = a row of blind arches along the foot of each storey, with a string
/// course above.
uniform float arcade = 0.0;
/// On the ring cliffs: about this many metres of masonry at the top of each
/// storey, where builders levelled the rock up to carry the wall. 0 = none.
uniform float capped = 0.0;
/// 1 = a projecting band near the top of each `band_every` metres.
uniform float band_every = 0.0;

/// Lay photographed surfaces over the drawn ones, see surface.gdshaderinc.
uniform bool fancy = false;
uniform sampler2D side_albedo : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D side_normal : hint_normal, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D side_arm : repeat_enable, filter_linear_mipmap_anisotropic;
uniform vec3 side_mean = vec3(0.5);
/// Width of ground one repeat of the picture covers, m.
uniform float side_size = 2.0;
uniform sampler2D top_albedo : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D top_normal : hint_normal, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D top_arm : repeat_enable, filter_linear_mipmap_anisotropic;
uniform vec3 top_mean = vec3(0.5);
/// Width of ground one repeat of the picture covers, m.
uniform float top_size = 2.0;
uniform sampler2D rock_albedo : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D rock_normal : hint_normal, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D rock_arm : repeat_enable, filter_linear_mipmap_anisotropic;
uniform vec3 rock_mean = vec3(0.5);
/// Width of ground one repeat of the picture covers, m.
uniform float rock_size = 2.7;

#include "surface.gdshaderinc"
#include "clouds.gdshaderinc"

varying vec3 wpos;
varying vec3 wnormal;

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnormal = normalize(MODEL_NORMAL_MATRIX * NORMAL);
}

void fragment() {
	vec3 n = normalize(wnormal);
	float dist = length(wpos - CAMERA_POSITION_WORLD);
	float detail = 1.0 - smoothstep(60.0, 260.0, dist);
	float n_big = texture(noise_tex, wpos.xz / 190.0 + wpos.y / 130.0).r;
	vec3 col;
	// Photographed surface: where it is read, its bump, roughness, occlusion.
	float far = smoothstep(25.0, 150.0, dist);
	vec2 tuv = vec2(0.0);
	vec3 bump = vec3(0.0, 0.0, 1.0);
	float rough = 0.9;
	float occlusion = 1.0;
	if (n.y > 0.6) {
		// Flagstones.
		vec2 g = wpos.xz / slab;
		float row = floor(g.y);
		g.x += 0.5 * mod(row, 2.0) + hash(vec2(row, 1.0)) * 0.3;
		float shade = hash(floor(g));
		vec2 f = fract(g);
		// Slabs smaller than a pixel (seen at a shallow angle) average out.
		vec2 span = fwidth(wpos.xz / slab);
		detail *= 1.0 - smoothstep(0.25, 0.8, max(span.x, span.y));
		if (fancy) {
			// The photograph has its own slabs.
			detail = 0.0;
		}
		float edge = min(min(f.x, 1.0 - f.x), min(f.y, 1.0 - f.y)) * slab;
		col = top * (0.90 + 0.14 * mix(0.5, shade, detail));
		col *= 1.0 - 0.22 * detail * (1.0 - smoothstep(0.0, 0.02, edge));
		col *= 0.84 + 0.3 * texture(noise_tex, wpos.xz / 23.0).r;
		col = mix(col, top * vec3(0.78, 0.82, 0.70), smoothstep(0.55, 0.8, n_big) * 0.4);
		if (fancy) {
			vec3 colour, orm;
			tuv = wpos.xz / top_size;
			surface(top_albedo, top_normal, top_arm, noise_tex, tuv, far, colour, bump, orm);
			col *= fading(variation(colour, top_mean), dist);
			occlusion = orm.r;
			rough = orm.g;
		}
	} else {
		// Along the wall: round the city's centre for the ring walls and
		// cliffs, straight for everything else.
		vec2 radial = normalize(wpos.xz + 1e-4);
		vec2 nxz = normalize(n.xz + 1e-5);
		bool ring = abs(dot(nxz, radial)) > 0.9;
		float u = ring ? atan(wpos.z, wpos.x) * length(wpos.xz) : dot(wpos.xz, vec2(-nxz.y, nxz.x));
		float row = floor(wpos.y / block.y);
		float bx = u / block.x + 0.5 * mod(row, 2.0) + hash(vec2(row, 2.0)) * 0.4;
		float shade = hash(vec2(floor(bx), row));
		// Blocks smaller than a pixel average out.
		detail *= 1.0 - smoothstep(0.25, 0.8, max(fwidth(u / block.x), fwidth(wpos.y / block.y)));
		vec3 rock_bump = vec3(0.0, 0.0, 1.0);
		vec3 rock_orm = vec3(1.0, 0.9, 0.0);
		vec3 rock_look = vec3(1.0);
		vec3 side_look = vec3(1.0);
		if (fancy) {
			detail = 0.0;
			vec3 colour, orm;
			tuv = vec2(u, -wpos.y) / side_size;
			surface(side_albedo, side_normal, side_arm, noise_tex, tuv, far, colour, bump, orm);
			side_look = fading(variation(colour, side_mean), dist);
			occlusion = orm.r;
			rough = orm.g;
			if (rock > 0.001) {
				surface(rock_albedo, rock_normal, rock_arm, noise_tex, vec2(u, -wpos.y) / rock_size, far, colour, rock_bump, rock_orm);
				rock_look = fading(variation(colour, rock_mean), dist * 0.4);
			}
		}
		vec2 f = vec2(fract(bx), fract(wpos.y / block.y));
		float edge = min(min(f.x, 1.0 - f.x) * block.x, min(f.y, 1.0 - f.y) * block.y);
		vec3 built = stone * (0.90 + 0.14 * mix(0.5, shade, detail));
		built *= 1.0 - 0.2 * detail * (1.0 - smoothstep(0.0, 0.018, edge));
		built *= side_look;
		// Natural rock: strata and cracks.
		float strata = texture(noise_tex, vec2(u / 260.0, wpos.y / 9.0)).r;
		float crags = texture(noise_tex, vec2(u / 31.0, wpos.y / 47.0) + 0.3).r;
		vec3 raw = stone * mix(vec3(0.62, 0.60, 0.58), vec3(0.95, 0.93, 0.90), strata) * (0.75 + 0.5 * crags);
		if (fancy) {
			raw = stone * 0.8 * rock_look;
		}
		float show = smoothstep(0.45, 0.6, crags * 0.6 + n_big * 0.4 + (rock - 0.5));
		if (arcade > 0.5 && !ring) {
			// Straight faces (the keel): only a ledge at each storey.
			float hy = mod(wpos.y + 0.05, storey);
			built *= 1.0 + 0.08 * step(storey - 1.2, hy) - 0.25 * step(storey - 1.7, hy) * step(hy, storey - 1.2);
		} else if (arcade > 0.5) {
			float hy = mod(wpos.y + 0.05, storey);
			float au = fract(u / 9.5) * 9.5 - 4.75;
			float crown = 8.5 + sqrt(max(0.0, 2.7 * 2.7 - au * au));
			if (abs(au) < 2.7 && hy < crown) {
				// The recess: in shadow, darkest at the back of the arch.
				built *= 0.60 + 0.14 * smoothstep(2.7, 1.2, abs(au));
			} else if (hy < 8.5 ? abs(au) < 3.15 : length(vec2(au, hy - 8.5)) < 3.15) {
				built *= 1.07;
			}
			built *= 1.0 + 0.10 * step(12.2, hy) * step(hy, 12.9) - 0.28 * step(11.75, hy) * step(hy, 12.2);
			built *= 1.0 - 0.25 * step(storey - 1.6, hy) * step(hy, storey - 1.2);
			show *= smoothstep(13.0, 16.0, hy);
		}
		if (capped > 0.0 && ring) {
			// The line between rock and masonry rises and falls along the
			// cliff, and steps with the courses of blocks.
			float hy = mod(wpos.y + 0.05, storey);
			float reach = capped * (0.35 + 1.3 * texture(noise_tex, vec2(u / 85.0, floor(wpos.y / storey) * 0.37)).r);
			float line = floor((storey - reach) / block.y) * block.y;
			show = max(show, 0.0) * (1.0 - smoothstep(line - 0.15, line, hy));
		}
		if (band_every > 0.0) {
			float by = mod(wpos.y - foot, band_every);
			built *= 1.0 + 0.12 * step(band_every - 1.6, by) * step(by, band_every - 0.9) - 0.3 * step(band_every - 2.0, by) * step(by, band_every - 1.6);
		}
		float bare = show * step(0.001, rock);
		col = mix(built, raw, bare);
		bump = normalize(mix(bump, rock_bump, bare));
		occlusion = mix(occlusion, rock_orm.r, bare);
		rough = mix(rough, rock_orm.g, bare);
		// Rain streaks down the face.
		float streak = texture(noise_tex, vec2(u / 6.0, wpos.y / 110.0)).r;
		col *= 0.82 + 0.3 * streak;
		col = mix(col, col * vec3(0.55, 0.62, 0.45), (1.0 - smoothstep(0.0, 2.5, wpos.y - foot)) * 0.6);
	}
	ALBEDO = col * cloud_light(wpos);
	ROUGHNESS = rough;
	SPECULAR = 0.25;
	if (fancy) {
		// Bumps too small to see from far off only glitter: flatten them.
		bump = normalize(mix(bump, vec3(0.0, 0.0, 1.0), smoothstep(300.0, 1200.0, dist)));
		NORMAL = bend(VERTEX, NORMAL, tuv, bump);
		AO = occlusion;
		AO_LIGHT_AFFECT = 0.25;
	}
}
