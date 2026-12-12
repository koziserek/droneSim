shader_type spatial;
render_mode cull_disabled, skip_vertex_transform;
// Trees and bushes close enough to see their leaves: sprays of leaves on
// flat cards, cut out of a picture, and bark. See maps/vegetation.gd.
//
// COLOR.a is 1 on leaves and 0 on bark; COLOR.r is shade (darker deep in
// the crown) and COLOR.g how much sunlight comes through from behind. UV2.x is height up the tree, 0 to 1; UV2.y a random number
// per card. INSTANCE_CUSTOM.rgb tints the leaves of one tree.

#include "veg_lod.gdshaderinc"
#include "clouds.gdshaderinc"

uniform sampler2D leaves : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
/// Where the bark is in that picture: corner and size, in UV.
uniform vec4 bark_tile = vec4(0.25, 0.5, 0.25, 0.5);
/// How hard the wind blows, 1 for a light breeze, and where to (x, z).
uniform float wind = 1.0;
uniform vec2 wind_to = vec2(-0.74, -0.67);

varying vec2 lod;
varying float leafy;
varying vec3 tint;

void vertex() {
	vec3 origin = MODEL_MATRIX[3].xyz;
	lod = lod_at(origin, PROJECTION_MATRIX);
	leafy = COLOR.a;
	tint = mix(vec3(1.0), INSTANCE_CUSTOM.rgb, leafy) * cloud_light(origin);
	vec3 world = origin;
	if (!lod_gone(lod)) {
		world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
		float tall = length(MODEL_MATRIX[1].xyz);
		float phase = origin.x * 0.31 + origin.z * 0.23;
		// The whole tree leans and comes back; boughs shake faster.
		float gust = sin(TIME * 1.1 + phase) * 0.6 + sin(TIME * 0.47 + phase * 1.7) * 0.4 + 0.5;
		world.xz += wind_to * (gust * wind * 0.006 * tall * UV2.x * UV2.x);
		float flutter = TIME * 3.1 + phase + UV2.y * 40.0;
		world += vec3(sin(flutter), cos(flutter * 1.3) * 0.6, sin(flutter * 0.7 + 1.0)) * (0.02 * wind * leafy * (0.4 + UV2.y));
	}
	VERTEX = (VIEW_MATRIX * vec4(world, 1.0)).xyz;
	NORMAL = mat3(VIEW_MATRIX) * world_normal(MODEL_MATRIX, NORMAL);
}

void fragment() {
	vec4 c;
	if (leafy > 0.5) {
		c = texture(leaves, UV);
	} else {
		// Bark repeats up the trunk; take the picture's smaller copies by
		// how fast UV moves, which does not jump where it repeats.
		c = textureGrad(leaves, bark_tile.xy + fract(UV) * bark_tile.zw, dFdx(UV) * bark_tile.zw, dFdy(UV) * bark_tile.zw);
		c.a = 1.0;
	}
	ALPHA = lod_keep(lod, FRAGCOORD.xy, PROJECTION_MATRIX[3][3] != 0.0) ? c.a : 0.0;
	ALPHA_SCISSOR_THRESHOLD = 0.4;
	ALBEDO = c.rgb * tint * mix(0.55, 1.0, COLOR.r);
	// A leaf card is lit as the crown it belongs to, whichever way it faces.
	if (!FRONT_FACING) {
		NORMAL = -NORMAL;
	}
	// Dull: a whole crown shares a few normals, and any shine would light
	// it up in one pale patch.
	ROUGHNESS = 0.95;
	SPECULAR = mix(0.2, 0.12, leafy);
	// Sunlight comes through leaves.
	BACKLIGHT = ALBEDO * (1.1 * leafy * COLOR.g);
	AO = mix(1.0, COLOR.r, 0.7);
	AO_LIGHT_AFFECT = 0.35;
}
