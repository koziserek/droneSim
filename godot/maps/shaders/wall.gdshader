shader_type spatial;
// House walls for the citadel. Each wall is a quad with UV in metres (along
// the wall, up from its foot), UV2 = wall length and eave height, and
// COLOR.r = a random number per building. Above the eave (a gable) the wall
// is left plain.

uniform sampler2D noise_tex : repeat_enable, filter_linear_mipmap_anisotropic;
uniform vec3 stone : source_color = vec3(0.80, 0.78, 0.72);
/// 1 = ground floor is open shop fronts with awnings.
uniform float shopfront = 0.0;
/// 1 = windows have painted shutters.
uniform float shutters = 1.0;
/// Height of a storey and width of a window bay, m.
uniform float storey = 3.3;
uniform float bay = 2.8;
/// Window: half width, sill height and head height above the floor, m.
uniform vec3 window = vec3(0.48, 1.0, 2.45);
/// 1 = round-headed windows.
uniform float arched = 0.0;
/// Share of windows with a lamp lit behind them.
uniform float lit = 0.05;

/// Lay photographed surfaces over the drawn ones, see surface.gdshaderinc.
uniform bool fancy = false;
uniform sampler2D face_albedo : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D face_normal : hint_normal, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D face_arm : repeat_enable, filter_linear_mipmap_anisotropic;
uniform vec3 face_mean = vec3(0.5);
/// Width of ground one repeat of the picture covers, m.
uniform float face_size = 2.0;

#include "surface.gdshaderinc"

varying flat vec2 dims;
varying flat float seed;
varying vec3 wpos;

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

vec3 paint(float h) {
	// Muted paints for shutters, doors and awnings.
	if (h < 0.25) return vec3(0.07, 0.16, 0.25);
	if (h < 0.5) return vec3(0.10, 0.20, 0.11);
	if (h < 0.75) return vec3(0.30, 0.08, 0.06);
	return vec3(0.33, 0.22, 0.07);
}

void vertex() {
	dims = UV2;
	seed = COLOR.r;
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float len = dims.x;
	float eave = dims.y;
	vec2 p = UV;
	float dist = length(wpos - CAMERA_POSITION_WORLD);
	float detail = 1.0 - smoothstep(90.0, 320.0, dist);

	// Coursed stone.
	const float COURSE = 0.42;
	float row = floor(p.y / COURSE);
	float bx = p.x / 0.85 + 0.5 * mod(row, 2.0) + hash(vec2(row, seed)) * 0.35;
	float shade = hash(vec2(floor(bx), row) + seed * 17.0);
	// The photographed wall has its own stones.
	float courses = fancy ? 0.0 : detail;
	vec3 col = stone * (0.93 + 0.11 * mix(0.5, shade, courses));
	float edge = min(min(fract(bx), 1.0 - fract(bx)) * 0.85, min(fract(p.y / COURSE), 1.0 - fract(p.y / COURSE)) * COURSE);
	col *= 1.0 - 0.16 * courses * (1.0 - smoothstep(0.0, 0.025, edge));
	// Still bare wall here (not glass, wood or cloth)?
	bool masonry = true;
	vec2 tuv = vec2(p.x + seed * 13.0, -p.y) / face_size;
	vec3 bump = vec3(0.0, 0.0, 1.0);
	vec3 orm = vec3(1.0, 0.85, 0.0);
	if (fancy) {
		vec3 colour;
		surface(face_albedo, face_normal, face_arm, noise_tex, tuv, smoothstep(25.0, 150.0, dist), colour, bump, orm);
		// Plaster is a quiet surface: keep it so.
		col *= mix(vec3(1.0), fading(variation(colour, face_mean), dist), 0.6);
		bump = normalize(vec3(bump.xy * 0.45, bump.z));
	}
	// Each house a slightly different stone; streaks of weather; dirt at the foot.
	col *= mix(vec3(1.0), vec3(1.0, 0.95, 0.86), hash(vec2(seed, 3.0)) * 0.6);
	float streak = texture(noise_tex, vec2(p.x * 0.13 + seed * 9.0, p.y * 0.017)).r;
	col *= 0.86 + 0.26 * streak;
	col *= 1.0 - 0.22 * smoothstep(1.4, 0.0, p.y);
	col *= 1.0 - 0.18 * smoothstep(eave - 0.5, eave, p.y) * step(p.y, eave);

	float rough = 0.85;
	vec3 glow = vec3(0.0);
	if (p.y < eave) {
		float floors = max(1.0, floor(eave / storey));
		float fh = eave / floors;
		float cols = max(1.0, floor((len - 0.6) / bay));
		float cw = len / cols;
		vec2 cell = vec2(floor(p.x / cw), floor(p.y / fh));
		vec2 q = vec2(fract(p.x / cw) * cw - cw * 0.5, fract(p.y / fh) * fh);
		float pick = hash(cell + seed * 31.0);
		vec3 trim = paint(hash(vec2(seed, 7.0)));
		bool ground = cell.y < 0.5;
		bool door = ground && cell.x == floor(hash(vec2(seed, 11.0)) * cols);
		if (ground && shopfront > 0.5 && !door) {
			float half_w = cw * 0.5 - 0.35;
			if (abs(q.x) < half_w && q.y < 2.5) {
				// Open front: dark inside, a counter across it.
				col = q.y < 0.9 ? vec3(0.16, 0.10, 0.05) : vec3(0.025, 0.02, 0.018);
				masonry = false;
				col *= 0.7 + 0.6 * hash(cell + 5.0);
			} else if (abs(q.x) < half_w + 0.2 && q.y > 2.5 && q.y < 3.0) {
				vec3 awning = paint(hash(cell + seed));
				col = mix(awning * 1.6, vec3(0.75, 0.72, 0.64), step(0.5, fract(q.x / 0.5)));
				masonry = false;
			}
		} else if (door) {
			float arch = 2.3 - 0.9 * q.x * q.x;
			if (abs(q.x) < 0.62 && q.y < arch) {
				col = trim * (0.55 + 0.25 * step(0.5, fract(q.x / 0.31 + 0.5)));
				rough = 0.6;
				masonry = false;
			} else if (abs(q.x) < 0.78 && q.y < arch + 0.16) {
				col = stone * 1.08;
			}
		} else if (pick > 0.1 && cw > 1.6) {
			float lo = window.y;
			float hi = min(window.z, fh - 0.5);
			float half_w = window.x;
			if (arched > 0.5) {
				// Round the head off.
				hi -= half_w - sqrt(max(half_w * half_w - q.x * q.x, 0.0));
			}
			bool in_y = q.y > lo && q.y < hi;
			if (abs(q.x) < half_w && in_y) {
				// Glass, with glazing bars.
				float bars = step(abs(q.x), 0.03) + step(abs(q.y - (lo + hi) * 0.5), 0.03);
				col = mix(vec3(0.02, 0.03, 0.045), vec3(0.20, 0.19, 0.17), min(bars, 1.0));
				rough = fancy ? 0.06 : 0.15;
				masonry = false;
				if (pick > 1.0 - lit) {
					glow = vec3(1.0, 0.62, 0.26) * (1.2 - bars);
				}
			} else if (abs(q.x) < half_w + 0.1 && q.y > lo - 0.14 && q.y < hi + 0.1) {
				col = stone * 1.1;
			} else if (shutters > 0.5 && abs(q.x) < half_w + 0.52 && in_y) {
				col = trim * (0.8 + 0.3 * step(0.5, fract(q.y / 0.12)) * detail);
				rough = 0.6;
				masonry = false;
			}
		}
	}
	ALBEDO = col;
	ROUGHNESS = rough;
	SPECULAR = 0.3;
	if (fancy && masonry) {
		bump = normalize(mix(bump, vec3(0.0, 0.0, 1.0), smoothstep(300.0, 1200.0, dist)));
		NORMAL = bend(VERTEX, NORMAL, tuv, bump);
		ROUGHNESS = orm.g;
		AO = orm.r;
		AO_LIGHT_AFFECT = 0.25;
	} else if (fancy && rough < 0.1) {
		// Glass: mirrors the sky.
		SPECULAR = 0.7;
	}
	EMISSION = glow * 1.6;
}
