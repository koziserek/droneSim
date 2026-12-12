shader_type spatial;
// Tiled roofs. UV is in metres: along the eave, and up the slope.
// COLOR.rgb is the tile colour of this roof; COLOR.a = 0 marks chimney stone
// and COLOR.a = 0.5 plain work in the colour given (boards under the eaves,
// the stone band below them, chimney pots).

uniform sampler2D noise_tex : repeat_enable, filter_linear_mipmap_anisotropic;
/// Lay photographed surfaces over the drawn ones, see surface.gdshaderinc.
uniform bool fancy = false;
uniform sampler2D tile_albedo : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D tile_normal : hint_normal, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D tile_arm : repeat_enable, filter_linear_mipmap_anisotropic;
uniform vec3 tile_mean = vec3(0.5);
/// Width of ground one repeat of the picture covers, m.
uniform float tile_size = 2.5;

#include "surface.gdshaderinc"
#include "clouds.gdshaderinc"

varying vec3 wpos;

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float dist = length(wpos - CAMERA_POSITION_WORLD);
	float detail = 1.0 - smoothstep(70.0, 260.0, dist);
	vec3 col;
	vec2 tuv = vec2(UV.x, -UV.y) / tile_size;
	vec3 bump = vec3(0.0, 0.0, 1.0);
	vec3 orm = vec3(1.0, 0.75, 0.0);
	bool tiled = false;
	if (COLOR.a < 0.25) {
		col = vec3(0.55, 0.52, 0.47) * (0.85 + 0.3 * hash(floor(wpos.xy * 3.0)) * detail);
		// Soot round the top.
		col *= 0.8 + 0.2 * texture(noise_tex, wpos.xz * 0.7 + wpos.y * 0.3).r;
	} else if (COLOR.a < 0.75) {
		col = COLOR.rgb * (0.8 + 0.4 * texture(noise_tex, (wpos.xz + wpos.y) * 0.21).r);
	} else {
		tiled = fancy;
		if (fancy) {
			// The photograph has its own tiles.
			detail = 0.0;
		}
		const float ROW = 0.34;
		float row = floor(UV.y / ROW);
		float tx = UV.x / 0.24 + 0.5 * mod(row, 2.0);
		float shade = hash(vec2(floor(tx), row));
		col = COLOR.rgb * (0.85 + 0.3 * mix(0.5, shade, detail));
		if (fancy) {
			vec3 colour;
			surface(tile_albedo, tile_normal, tile_arm, noise_tex, tuv, smoothstep(25.0, 150.0, dist), colour, bump, orm);
			col *= fading(variation(colour, tile_mean), dist);
		}
		// Each row of tiles shades the top of the one below.
		float fy = fract(UV.y / ROW);
		col *= 1.0 - 0.3 * detail * (1.0 - smoothstep(0.0, 0.3, 1.0 - fy));
		col *= 1.0 - 0.15 * detail * (1.0 - smoothstep(0.0, 0.12, min(fract(tx), 1.0 - fract(tx))));
		// Patches of lichen and weathering.
		float n = texture(noise_tex, wpos.xz * 0.06).r;
		col = mix(col, vec3(0.30, 0.31, 0.20), smoothstep(0.58, 0.8, n) * 0.35);
		col *= 0.85 + 0.3 * texture(noise_tex, wpos.xz * 0.011).r;
	}
	ALBEDO = col * cloud_light(wpos);
	ROUGHNESS = 0.75;
	SPECULAR = 0.3;
	if (tiled) {
		bump = normalize(mix(bump, vec3(0.0, 0.0, 1.0), smoothstep(300.0, 1200.0, dist)));
		NORMAL = bend(VERTEX, NORMAL, tuv, bump);
		ROUGHNESS = orm.g;
		AO = orm.r;
		AO_LIGHT_AFFECT = 0.25;
	}
}
