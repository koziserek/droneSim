shader_type spatial;
// House walls for the citadel. Each wall is a quad with UV in metres (along
// the wall, up from its foot), UV2 = wall length and eave height,
// COLOR.r = a number per building (k / 255) and CUSTOM0 = the wall's layout
// as whole numbers: storeys, window bays, the bay with the door (-1 for
// none) and which wall of the house it is. Above the eave (a gable) and below
// the foot (a footing on sloping land) the wall is left plain.
//
// Windows, doors and shop fronts are set back into the wall: the shader
// follows the line of sight to the glass or door behind the wall face, shows
// the sides of the opening where the line meets them first, and lets the sun
// in only as far as it would really reach. `citadel_houses.gd` works out the
// same layout (same numbers, same `ihash`) to hang real sills, shutters and
// awnings on it, so change the two together.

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
/// Share of windows with a lamp lit behind them by day.
uniform float lit = 0.05;
/// 0 by day, 1 at dusk: more windows and the shops light up.
uniform float lamp = 0.0;

/// Lay photographed surfaces over the drawn ones, see surface.gdshaderinc.
uniform bool fancy = false;
uniform sampler2D face_albedo : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D face_normal : hint_normal, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D face_arm : repeat_enable, filter_linear_mipmap_anisotropic;
uniform vec3 face_mean = vec3(0.5);
/// Width of ground one repeat of the picture covers, m.
uniform float face_size = 2.0;

#include "surface.gdshaderinc"
#include "clouds.gdshaderinc"

/// How far the glass, a door and a shop's inner face sit behind the wall face, m.
const float WINDOW_DEPTH = 0.17;
const float DOOR_DEPTH = 0.24;
const float SHOP_DEPTH = 0.32;

varying flat vec2 dims;
varying flat float seed;
varying flat vec4 lay;
varying vec3 wpos;
// The wall's own directions in view space: along it, up, and out of it.
varying vec3 along_view;
varying vec3 up_view;
varying vec3 out_view;
// For light(): the opening this point lies behind (left, bottom, right, top
// in the bay's frame) and where the point is (x, y, depth behind the face).
varying vec4 shade_rect;
varying vec3 shade_hit;

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

/// A number 0..1 from whole numbers, exactly the same as `ihash` in
/// citadel_houses.gd.
float ihash(ivec2 cell, int salt) {
	uint h = uint(cell.x) * 374761393u + uint(cell.y) * 668265263u + uint(salt) * 1274126177u;
	h = (h ^ (h >> 13u)) * 1103515245u;
	h ^= h >> 16u;
	return float(h & 16777215u) / 16777216.0;
}

vec3 paint(float h) {
	// Muted paints for shutters, doors and awnings.
	if (h < 0.25) return vec3(0.07, 0.16, 0.25);
	if (h < 0.5) return vec3(0.10, 0.20, 0.11);
	if (h < 0.75) return vec3(0.30, 0.08, 0.06);
	return vec3(0.33, 0.22, 0.07);
}

/// Follow the line of sight from `q` on the wall face into an opening
/// (`lo`..`hi`) that is `depth` deep; `slope` is how far the line moves
/// sideways and up per metre of depth. True if it reaches the back. `at` is
/// where it ends, `t` how deep, and `face` the way the side it met is facing.
bool recess(vec2 q, vec2 lo, vec2 hi, vec2 slope, float depth, out vec2 at, out float t, out vec2 face) {
	at = q + slope * depth;
	t = depth;
	face = vec2(0.0);
	if (at.x > lo.x && at.x < hi.x && at.y > lo.y && at.y < hi.y) {
		return true;
	}
	float tx = slope.x > 0.0 ? (hi.x - q.x) / slope.x : (slope.x < 0.0 ? (lo.x - q.x) / slope.x : 1e9);
	float ty = slope.y > 0.0 ? (hi.y - q.y) / slope.y : (slope.y < 0.0 ? (lo.y - q.y) / slope.y : 1e9);
	if (tx < ty) {
		t = tx;
		face = vec2(-sign(slope.x), 0.0);
	} else {
		t = ty;
		face = vec2(0.0, -sign(slope.y));
	}
	t = clamp(t, 0.0, depth);
	at = q + slope * t;
	return false;
}

void vertex() {
	dims = UV2;
	seed = COLOR.r;
	lay = CUSTOM0;
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	out_view = normalize((MODELVIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	up_view = normalize((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
	along_view = cross(up_view, out_view);
}

void fragment() {
	float len = dims.x;
	float eave = dims.y;
	vec2 p = UV;
	float dist = length(wpos - CAMERA_POSITION_WORLD);
	float detail = 1.0 - smoothstep(90.0, 320.0, dist);

	// The line of sight in the wall's frame. Far off the set-back is smaller
	// than a pixel and only makes sparkle, so it fades out.
	vec3 ray = normalize(VERTEX);
	vec3 nv = normalize(out_view);
	vec3 tv = normalize(along_view);
	vec3 uv = normalize(up_view);
	vec2 slope = vec2(dot(ray, tv), dot(ray, uv)) / max(-dot(ray, nv), 0.06);
	slope *= 1.0 - smoothstep(260.0, 420.0, dist);

	// The layout: storeys and bays, and what stands in this bay.
	int sid = int(seed * 255.0 + 0.5);
	int floors = max(int(lay.x + 0.5), 1);
	int cols = max(int(lay.y + 0.5), 1);
	int door_col = int(floor(lay.z + 0.5));
	int salt = sid * 64 + int(lay.w + 0.5) * 8;
	float fh = eave / float(floors);
	float cw = len / float(cols);
	ivec2 cell = ivec2(clamp(int(floor(p.x / cw)), 0, cols - 1), clamp(int(floor(p.y / fh)), 0, floors - 1));
	vec2 q = vec2(p.x - (float(cell.x) + 0.5) * cw, p.y - float(cell.y) * fh);
	bool body = p.y >= 0.0 && p.y < eave;
	float pick = ihash(cell, salt);
	vec3 trim = paint(ihash(ivec2(-1), sid * 64));
	bool ground = cell.y == 0;
	bool door = body && ground && cell.x == door_col;
	bool shop = body && ground && shopfront > 0.5 && !door;
	bool has_window = body && !door && !shop && pick > 0.1 && cw > 1.6;
	float lo = window.y;
	float hi = min(window.z, fh - 0.5);
	float hw = window.x;
	// Shutters: 0 = none, 1 = closed, 2 = ajar, 3 = open flat on the wall.
	float state = ihash(cell, salt + 1);
	int leaves = shutters < 0.5 ? 0 : (state < 0.05 ? 1 : (state < 0.2 ? 2 : 3));

	// What the line of sight ends on: 0 = the wall face, 1 = the side of an
	// opening, 2 = something else (`col` is then its colour).
	int what = 0;
	vec3 col = vec3(0.0);
	float rough = 0.85;
	float gloss = 0.3;
	vec3 glow = vec3(0.0);
	vec2 face = vec2(0.0);
	float sink = 0.0;
	shade_rect = vec4(0.0);
	shade_hit = vec3(0.0);
	vec2 at;
	float t;

	if (has_window) {
		float head = hi;
		if (arched > 0.5) {
			// Round the head off.
			head -= hw - sqrt(max(hw * hw - q.x * q.x, 0.0));
		}
		if (abs(q.x) < hw && q.y > lo && q.y < head) {
			if (leaves == 1) {
				// Shutters closed over the window.
				col = trim * (0.8 + 0.3 * step(0.5, fract(q.y / 0.12)) * detail);
				col *= 1.0 - 0.5 * step(abs(q.x), 0.012);
				rough = 0.6;
				what = 2;
			} else {
				bool through = recess(q, vec2(-hw, lo), vec2(hw, hi), slope, WINDOW_DEPTH, at, t, face);
				if (through && arched > 0.5 && at.y > hi - hw + sqrt(max(hw * hw - at.x * at.x, 0.0))) {
					through = false;
					face = vec2(0.0, -1.0);
				}
				shade_rect = vec4(-hw, lo, hw, hi);
				shade_hit = vec3(at, t);
				if (through) {
					// Glass, in a frame, with glazing bars; curtains behind some.
					float frame = min(min(hw - abs(at.x), at.y - lo), hi - at.y);
					float bars = step(abs(at.x), 0.025) + step(abs(at.y - (lo + hi) * 0.5), 0.025) + step(frame, 0.05);
					bars = min(bars, 1.0);
					float cloth = ihash(cell, salt + 2);
					float curtain = cloth < 0.4 ? smoothstep(hw * 0.5, hw * 0.56, abs(at.x)) : 0.0;
					// Folds.
					curtain *= 0.75 + 0.25 * sin(at.x * 70.0);
					vec3 glass = mix(vec3(0.02, 0.03, 0.045), vec3(0.30, 0.28, 0.24) * (0.6 + cloth), curtain * 0.6);
					col = mix(glass, vec3(0.22, 0.21, 0.19), bars);
					rough = mix(fancy ? 0.06 : 0.15, 0.7, bars);
					gloss = mix(fancy ? 0.7 : 0.5, 0.3, bars);
					if (pick > 1.0 - lit - lamp * 0.32) {
						glow = vec3(1.0, 0.62, 0.26) * (1.2 - bars) * (1.0 - 0.45 * curtain) * (0.6 + 0.8 * cloth);
					}
					what = 2;
				} else {
					what = 1;
					sink = t / WINDOW_DEPTH;
				}
			}
		}
	} else if (door) {
		float arch = 2.3 - 0.9 * q.x * q.x;
		if (abs(q.x) < 0.62 && q.y < arch) {
			bool through = recess(q, vec2(-0.62, 0.0), vec2(0.62, 2.3), slope, DOOR_DEPTH, at, t, face);
			if (through && at.y > 2.3 - 0.9 * at.x * at.x) {
				through = false;
				face = vec2(0.0, -1.0);
			}
			shade_rect = vec4(-0.62, 0.0, 0.62, 2.3);
			shade_hit = vec3(at, t);
			if (through) {
				// Planks, two iron straps and a ring.
				col = trim * (0.55 + 0.25 * step(0.5, fract(at.x / 0.31 + 0.5)));
				col *= 1.0 - 0.35 * (1.0 - smoothstep(0.0, 0.012, abs(fract(at.x / 0.155 + 0.5) - 0.5) * 0.155)) * detail;
				float strap = step(abs(at.y - 0.45), 0.035) + step(abs(at.y - 1.75), 0.035);
				col = mix(col, vec3(0.03, 0.03, 0.035), min(strap, 1.0) * step(at.x, 0.3));
				col = mix(col, vec3(0.05, 0.045, 0.04), step(length(at - vec2(0.42, 1.05)), 0.05));
				// Scuffed and dirty at the foot.
				col *= 1.0 - 0.35 * smoothstep(0.5, 0.0, at.y);
				rough = 0.6;
				what = 2;
			} else {
				what = 1;
				sink = t / DOOR_DEPTH;
			}
		}
	} else if (shop) {
		float half_w = cw * 0.5 - 0.35;
		if (abs(q.x) < half_w && q.y < 2.5) {
			bool through = recess(q, vec2(-half_w, 0.0), vec2(half_w, 2.5), slope, SHOP_DEPTH, at, t, face);
			shade_rect = vec4(-half_w, 0.0, half_w, 2.5);
			shade_hit = vec3(at, t);
			if (!through) {
				what = 1;
				sink = t / SHOP_DEPTH;
			} else {
				// Inside: a counter across the front with goods on it, a room
				// behind with shelves on the back wall.
				what = 2;
				rough = 0.8;
				float goods_seed = hash(vec2(cell) + seed * 5.0);
				if (at.y < 0.9) {
					col = vec3(0.20, 0.13, 0.07) * (0.7 + 0.5 * step(0.5, fract(at.x / 0.36)));
					col *= 0.75 + 0.4 * goods_seed;
				} else {
					float side = half_w + 0.25;
					float t_back = 2.4;
					float t_top = slope.y < 0.0 ? (at.y - 0.9) / -slope.y : 1e9;
					float t_ceil = slope.y > 0.0 ? (2.75 - at.y) / slope.y : 1e9;
					float t_side = slope.x > 0.0 ? (side - at.x) / slope.x : (slope.x < 0.0 ? (-side - at.x) / slope.x : 1e9);
					float dt = min(min(t_back, t_top), min(t_ceil, t_side));
					vec2 in_at = at + slope * dt;
					if (dt == t_top && dt < 0.7) {
						// The counter top: wares in rows.
						vec2 ware = vec2(floor(in_at.x / 0.24), floor(dt / 0.23));
						float w = hash(ware + goods_seed * 37.0);
						vec3 wares = w < 0.3 ? vec3(0.50, 0.10, 0.05) : (w < 0.5 ? vec3(0.55, 0.30, 0.05) : (w < 0.7 ? vec3(0.18, 0.30, 0.08) : vec3(0.50, 0.40, 0.24)));
						vec2 inside_ware = abs(fract(vec2(in_at.x / 0.24, dt / 0.23)) - 0.5);
						col = mix(vec3(0.22, 0.15, 0.08), wares, step(max(inside_ware.x, inside_ware.y), 0.4) * step(0.25, hash(ware + 3.0)));
					} else if (dt == t_top) {
						col = vec3(0.05, 0.04, 0.035);
					} else if (dt == t_back) {
						// Shelves.
						float shelf = fract(in_at.y / 0.46);
						vec2 thing = vec2(floor(in_at.x / 0.19), floor(in_at.y / 0.46));
						float w = hash(thing + goods_seed * 11.0);
						col = vec3(0.16, 0.12, 0.09);
						col = mix(col, mix(vec3(0.35, 0.20, 0.10), vec3(0.30, 0.33, 0.30), w) * (0.5 + w), step(0.12, shelf) * step(shelf, 0.3 + 0.5 * w) * step(0.2, w));
						col = mix(col, vec3(0.10, 0.07, 0.04), step(shelf, 0.1));
					} else {
						col = vec3(0.17, 0.14, 0.11);
					}
					// Darker the further in.
					col *= 0.9 * exp(-dt * 0.55);
					shade_hit = vec3(in_at, SHOP_DEPTH + dt);
					// Some keep a lamp burning inside when the light goes.
					glow = col * vec3(1.0, 0.72, 0.40) * 1.3 * lamp * step(0.35, goods_seed);
				}
			}
		}
	}

	bool masonry = what < 2;
	vec2 tuv = vec2(p.x + seed * 13.0, -p.y) / face_size;
	vec3 bump = vec3(0.0, 0.0, 1.0);
	vec3 orm = vec3(1.0, 0.85, 0.0);
	if (masonry) {
		// Coursed stone.
		const float COURSE = 0.42;
		float row = floor(p.y / COURSE);
		float bx = p.x / 0.85 + 0.5 * mod(row, 2.0) + hash(vec2(row, seed)) * 0.35;
		float shade = hash(vec2(floor(bx), row) + seed * 17.0);
		// The photographed wall has its own stones.
		float courses = fancy ? 0.0 : detail;
		col = stone * (0.93 + 0.11 * mix(0.5, shade, courses));
		float edge = min(min(fract(bx), 1.0 - fract(bx)) * 0.85, min(fract(p.y / COURSE), 1.0 - fract(p.y / COURSE)) * COURSE);
		col *= 1.0 - 0.16 * courses * (1.0 - smoothstep(0.0, 0.025, edge));
		if (fancy) {
			vec3 colour;
			surface(face_albedo, face_normal, face_arm, noise_tex, tuv, smoothstep(25.0, 150.0, dist), colour, bump, orm);
			// Plaster is a quiet surface: keep it so.
			col *= mix(vec3(1.0), fading(variation(colour, face_mean), dist), 0.6);
			bump = normalize(vec3(bump.xy * 0.45, bump.z));
		}
		// Each house a slightly different stone.
		col *= mix(vec3(1.0), vec3(1.0, 0.95, 0.86), ihash(ivec2(-1), sid * 64 + 1) * 0.6);

		if (what == 0 && body) {
			// Dressed stone round the openings, and painted things that lie
			// flat on the wall (near by, real ones are hung over them).
			if (has_window) {
				bool in_y = q.y > lo && q.y < hi;
				float ax = abs(q.x);
				if (ax < hw + 0.16 && q.y > lo - 0.12 && q.y <= lo) {
					col = stone * 1.12;
				} else if (ax < hw + 0.1 && q.y > lo - 0.12 && q.y < hi + 0.14) {
					col = stone * 1.1;
				} else if (leaves == 3 && ax > hw + 0.08 && ax < hw * 2.0 + 0.08 && in_y) {
					col = trim * (0.8 + 0.3 * step(0.5, fract(q.y / 0.12)) * detail);
					rough = 0.6;
					masonry = false;
				} else if (leaves == 2 && ax > hw + 0.08 && ax < hw * 2.0 + 0.08 && in_y) {
					// Ajar: real leaves near by, painted flat ones far off.
					float far = smoothstep(215.0, 235.0, dist);
					if (far > 0.5) {
						col = trim * 0.85;
						rough = 0.6;
						masonry = false;
					}
				} else if (ax < hw + 0.2 && q.y < lo - 0.12 && q.y > lo - 1.3) {
					// The sill's shadow, and what the rain washes off it.
					float below = lo - 0.12 - q.y;
					col *= 1.0 - 0.22 * (1.0 - smoothstep(0.0, 0.09, below));
					float run = texture(noise_tex, vec2(p.x * 1.7 + seed * 5.0, p.y * 0.05)).r;
					col *= 1.0 - 0.17 * smoothstep(0.45, 0.75, run) * (1.0 - smoothstep(0.1, 1.15, below)) * smoothstep(hw + 0.2, hw - 0.1, ax);
				}
			} else if (door) {
				float arch = 2.3 - 0.9 * q.x * q.x;
				if (abs(q.x) < 0.78 && q.y < arch + 0.16) {
					col = stone * 1.08;
					// Hands and shoulders darken the jambs.
					col *= 1.0 - 0.18 * smoothstep(1.7, 0.6, q.y);
				}
			} else if (shop) {
				float half_w = cw * 0.5 - 0.35;
				if (abs(q.x) < half_w + 0.2 && q.y > 2.5 && q.y < 3.0) {
					vec3 awning = paint(ihash(cell, salt + 3));
					col = mix(awning * 1.6, vec3(0.75, 0.72, 0.64), step(0.5, fract((q.x + half_w + 0.2) / 0.5)));
					rough = 0.8;
					masonry = false;
				}
			}
		}

		if (masonry) {
			// Weather: streaks down the wall, drips below the eave, splashed
			// dirt and damp rising from the street.
			float streak = texture(noise_tex, vec2(p.x * 0.13 + seed * 9.0, p.y * 0.017)).r;
			col *= 0.86 + 0.26 * streak;
			float drip = texture(noise_tex, vec2(p.x * 0.9 + seed * 3.0, p.y * 0.03)).r;
			col *= 1.0 - 0.3 * smoothstep(0.45, 0.75, drip) * smoothstep(eave - 2.6, eave - 0.2, p.y) * step(p.y, eave);
			col *= 1.0 - 0.18 * smoothstep(eave - 0.5, eave, p.y) * step(p.y, eave);
			col *= 1.0 - (fancy ? 0.4 : 0.22) * smoothstep(1.4, 0.0, p.y);
			float patchy = texture(noise_tex, vec2(p.x * 0.31 + seed * 21.0, 0.37)).r;
			float damp = smoothstep(0.15 + 1.1 * patchy, 0.0, p.y);
			vec3 soil = mix(vec3(0.30, 0.26, 0.20), vec3(0.17, 0.21, 0.12), smoothstep(0.5, 0.7, patchy));
			// (The photographed light is hard and bleaches pale walls: more dirt.)
			col = mix(col, col * (fancy ? 0.24 : 0.42) + soil * (fancy ? 0.06 : 0.1), damp * (fancy ? 0.95 : 0.85));
			// A footing course, and whatever stands below the foot.
			col *= 1.0 - 0.2 * (1.0 - smoothstep(0.0, 0.03, abs(p.y - 0.5))) * detail;
			col *= mix(1.0, 0.9, step(p.y, 0.5));
			col *= mix(1.0, 0.6, step(p.y, 0.0));
		}
		if (what == 1) {
			// The side of an opening: plain stone, darker towards the back,
			// worn pale on a doorstep.
			col = mix(col, stone * 0.95, 0.5) * (1.0 - 0.3 * sink);
			if (door && face.y > 0.5) {
				col = stone * 0.8;
			}
			masonry = false;
			rough = 0.85;
		}
	}

	ALBEDO = col * cloud_light(wpos);
	ROUGHNESS = rough;
	SPECULAR = gloss;
	if (what == 1) {
		NORMAL = normalize(tv * face.x + uv * face.y);
	} else if (fancy && masonry) {
		bump = normalize(mix(bump, vec3(0.0, 0.0, 1.0), smoothstep(300.0, 1200.0, dist)));
		NORMAL = bend(VERTEX, NORMAL, tuv, bump);
		ROUGHNESS = orm.g;
		AO = orm.r;
		AO_LIGHT_AFFECT = 0.25;
	}
	EMISSION = glow * 1.6;
}

void light() {
	// The usual light, except that inside an opening the sun reaches only
	// what it can see through the hole in the wall face.
	float sun = 1.0;
	if (shade_hit.z > 0.0) {
		vec3 l = vec3(dot(LIGHT, normalize(along_view)), dot(LIGHT, normalize(up_view)), dot(LIGHT, normalize(out_view)));
		if (l.z < 0.02) {
			sun = 0.0;
		} else {
			vec2 e = shade_hit.xy + l.xy / l.z * shade_hit.z;
			vec2 d = min(e - shade_rect.xy, shade_rect.zw - e);
			sun = smoothstep(-0.01, 0.02 + 0.03 * shade_hit.z, min(d.x, d.y));
		}
	}
	float ndl = clamp(dot(NORMAL, LIGHT), 0.0, 1.0);
	vec3 radiance = LIGHT_COLOR * ATTENUATION * sun;
	DIFFUSE_LIGHT += ndl * radiance / PI;
	vec3 h = normalize(LIGHT + VIEW);
	float ndh = max(dot(NORMAL, h), 0.0);
	float ndv = max(dot(NORMAL, VIEW), 1e-4);
	float a = max(ROUGHNESS * ROUGHNESS, 0.002);
	float a2 = a * a;
	float d = ndh * ndh * (a2 - 1.0) + 1.0;
	float ggx = a2 / (PI * d * d);
	float k = a * 0.5;
	float vis = 0.25 / ((ndl * (1.0 - k) + k) * (ndv * (1.0 - k) + k));
	float f0 = 0.16 * SPECULAR_AMOUNT * SPECULAR_AMOUNT;
	float fresnel = f0 + (1.0 - f0) * pow(1.0 - max(dot(LIGHT, h), 0.0), 5.0);
	SPECULAR_LIGHT += ndl * ggx * vis * fresnel * radiance;
}
