shader_type spatial;
// Tiled roofs. UV is in metres: along the eave, and up the slope.
// COLOR.rgb is the tile colour of this roof; COLOR.a = 0 marks chimney stone.

uniform sampler2D noise_tex : repeat_enable, filter_linear_mipmap_anisotropic;
varying vec3 wpos;

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float detail = 1.0 - smoothstep(70.0, 260.0, length(wpos - CAMERA_POSITION_WORLD));
	vec3 col;
	if (COLOR.a < 0.5) {
		col = vec3(0.55, 0.52, 0.47) * (0.85 + 0.3 * hash(floor(wpos.xy * 3.0)) * detail);
	} else {
		const float ROW = 0.34;
		float row = floor(UV.y / ROW);
		float tx = UV.x / 0.24 + 0.5 * mod(row, 2.0);
		float shade = hash(vec2(floor(tx), row));
		col = COLOR.rgb * (0.85 + 0.3 * shade * detail);
		// Each row of tiles shades the top of the one below.
		float fy = fract(UV.y / ROW);
		col *= 1.0 - 0.3 * detail * (1.0 - smoothstep(0.0, 0.3, 1.0 - fy));
		col *= 1.0 - 0.15 * detail * (1.0 - smoothstep(0.0, 0.12, min(fract(tx), 1.0 - fract(tx))));
		// Patches of lichen and weathering.
		float n = texture(noise_tex, wpos.xz * 0.06).r;
		col = mix(col, vec3(0.30, 0.31, 0.20), smoothstep(0.58, 0.8, n) * 0.35);
		col *= 0.85 + 0.3 * texture(noise_tex, wpos.xz * 0.011).r;
	}
	ALBEDO = col;
	ROUGHNESS = 0.75;
	SPECULAR = 0.3;
}
