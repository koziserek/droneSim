shader_type spatial;
// Conifers: colour comes from the mesh and a per-tree tint; tops sway a little.

void vertex() {
	float phase = MODEL_MATRIX[3].x * 0.31 + MODEL_MATRIX[3].z * 0.23;
	float bend = VERTEX.y * VERTEX.y;
	VERTEX.x += sin(TIME * 1.3 + phase) * 0.010 * bend;
	VERTEX.z += sin(TIME * 0.9 + phase * 1.7) * 0.007 * bend;
}

void fragment() {
	ALBEDO = COLOR.rgb;
	ROUGHNESS = 0.9;
	SPECULAR = 0.1;
	BACKLIGHT = COLOR.rgb * 0.5;
}
