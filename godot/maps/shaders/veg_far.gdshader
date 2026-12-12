shader_type spatial;
render_mode skip_vertex_transform;
// Trees too far away to see their leaves, and hedges likewise: plain
// shapes in the colour of the leaves. See maps/vegetation.gd.
//
// COLOR.rgb is the colour; INSTANCE_CUSTOM.rgb tints one tree's leaves
// (COLOR.a 1) and leaves its trunk (COLOR.a 0) alone.

#include "veg_lod.gdshaderinc"
#include "clouds.gdshaderinc"

/// For one long mesh rather than instances (a run of hedges): each part of
/// it comes and goes by its own distance.
uniform bool by_vertex = false;

varying vec2 lod;
varying vec3 tint;

void vertex() {
	vec3 world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 origin = by_vertex ? world : MODEL_MATRIX[3].xyz;
	lod = lod_at(origin, PROJECTION_MATRIX);
	tint = (by_vertex ? vec3(1.0) : mix(vec3(1.0), INSTANCE_CUSTOM.rgb, COLOR.a)) * cloud_light(world);
	if (!by_vertex && lod_gone(lod)) {
		world = origin;
	}
	VERTEX = (VIEW_MATRIX * vec4(world, 1.0)).xyz;
	NORMAL = mat3(VIEW_MATRIX) * world_normal(MODEL_MATRIX, NORMAL);
}

void fragment() {
	ALPHA = lod_keep(lod, FRAGCOORD.xy, PROJECTION_MATRIX[3][3] != 0.0) ? 1.0 : 0.0;
	ALPHA_SCISSOR_THRESHOLD = 0.5;
	ALBEDO = COLOR.rgb * tint;
	ROUGHNESS = 0.95;
	SPECULAR = 0.12;
	BACKLIGHT = ALBEDO * 0.6;
}
