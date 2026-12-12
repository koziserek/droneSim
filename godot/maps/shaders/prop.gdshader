shader_type spatial;
// Small things in the citadel's streets and on its houses (sills, shutters,
// awnings, barrels, stalls...), all drawn as stretched boxes and cylinders
// from a MultiMesh, see citadel_soup.gd. The instance's colour is the paint.
// Its custom data picks the finish: r = 0 plain, 1 = bands across the height
// (barrel hoops, planks), 2 = stripes of pale cloth along the width; g = how
// many; b = how strongly it shines as a lamp.

uniform sampler2D noise_tex : repeat_enable, filter_linear_mipmap_anisotropic;
/// 0 by day, 1 at dusk: lamps are lit.
uniform float lamp = 0.0;

varying vec3 local;
varying flat vec4 finish;
#include "clouds.gdshaderinc"
varying vec3 wpos;

void vertex() {
	local = VERTEX;
	finish = INSTANCE_CUSTOM;
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 col = COLOR.rgb;
	if (finish.r > 1.5) {
		col = mix(col, vec3(0.75, 0.72, 0.64), step(0.5, fract(local.x * finish.g)));
	} else if (finish.r > 0.5) {
		col *= 1.0 - 0.5 * step(0.82, fract(local.y * finish.g + 0.09));
	}
	// A little dirt, so nothing is one flat colour.
	col *= 0.8 + 0.4 * texture(noise_tex, (wpos.xz + wpos.y) * 0.23).r;
	ALBEDO = col * cloud_light(wpos);
	ROUGHNESS = 0.85;
	SPECULAR = 0.3;
	EMISSION = COLOR.rgb * finish.b * (0.03 + lamp) * 5.0;
}
