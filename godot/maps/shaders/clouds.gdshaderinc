// Shadows of clouds drifting over the land. There are no clouds to cast
// them: the sky is a picture. The ground is simply darker in patches that
// move with the wind. main.gd sets how dark (0 for a clear sky) and how far
// the patches have drifted; both are project-wide shader settings, see
// [shader_globals] in project.godot.

global uniform float cloud_shade;
global uniform vec2 cloud_drift;
global uniform sampler2D cloud_tex : repeat_enable, filter_linear_mipmap;

/// How much sunlight reaches world position `p`, 1 for all of it.
float cloud_light(vec3 p) {
	if (cloud_shade <= 0.0) {
		return 1.0;
	}
	vec2 uv = p.xz / 5000.0 + cloud_drift;
	float c = textureLod(cloud_tex, uv, 0.0).r * 0.7 + textureLod(cloud_tex, uv * 3.1 + 0.37, 1.0).r * 0.3;
	return 1.0 - cloud_shade * smoothstep(0.47, 0.66, c);
}
