shader_type spatial;
render_mode cull_disabled;
// Falling water: a waterfall, a chute down a wall, a stepped cascade.
// UV.x runs across the stream (0..1), UV.y along it downstream, in metres.

uniform sampler2D noise_tex : repeat_enable, filter_linear_mipmap_anisotropic;
/// How fast the water runs, m/s.
uniform float speed = 7.0;
uniform vec3 water : source_color = vec3(0.30, 0.52, 0.55);
/// 0 = mostly clear water with streaks of foam, 1 = all white.
uniform float white = 0.6;

void fragment() {
	float run = UV.y - TIME * speed;
	// Long streaks pulled out along the fall, two sizes sliding past each other.
	float a = texture(noise_tex, vec2(UV.x * 0.35, run * 0.012)).r;
	float b = texture(noise_tex, vec2(UV.x * 0.9 + 0.37, run * 0.031 + 0.5)).r;
	float c = texture(noise_tex, vec2(UV.x * 0.12 + 0.71, (UV.y - TIME * speed * 0.6) * 0.004)).r;
	float foam = smoothstep(0.42 - 0.3 * white, 0.72 - 0.3 * white, a * 0.55 + b * 0.45 + (c - 0.5) * 0.5);
	// Thinner and whiter at the edges.
	foam = max(foam, smoothstep(0.75, 1.0, abs(UV.x - 0.5) * 2.0) * 0.8);
	ALBEDO = mix(water * (0.7 + 0.6 * b), vec3(0.93, 0.96, 0.97), foam);
	ROUGHNESS = mix(0.12, 0.6, foam);
	SPECULAR = 0.6;
}
