shader_type canvas_item;
// The look of footage from a small camera on a quad, laid over the finished
// picture: blur from the camera turning and moving during each exposure
// (the ground rushing by when low and fast), colour
// fringes and darkening towards the corners from a cheap wide lens, and
// sensor noise. Exposure that adapts to the scene is set on the camera, not
// here.

uniform sampler2D screen : hint_screen_texture, repeat_disable, filter_linear;
/// How fast the camera is turning, rad/s, about its own right, up and back axes.
uniform vec3 turning = vec3(0.0);
/// How fast the camera is moving, m/s, along the same axes, and which way is
/// down for it. What it sees is taken to be level ground `height` m below:
/// a canvas shader cannot read how far away things really are.
uniform vec3 moving = vec3(0.0);
uniform vec3 down = vec3(0.0, -1.0, 0.0);
uniform float height = 400.0;
/// How long the shutter is open, s.
uniform float shutter = 0.008;
/// Tangent of half the vertical field of view, and width / height.
uniform float half_tan = 1.0;
uniform float aspect = 1.7778;
/// Colour fringing at the corners, as a fraction of the picture's half height.
uniform float fringe = 0.0022;
uniform float corner_dark = 0.28;
uniform float noise = 0.035;

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453);
}

void fragment() {
	// Where this pixel looks, in the camera's own space (flat lens).
	vec2 p = (SCREEN_UV * 2.0 - 1.0) * vec2(aspect, -1.0) * half_tan;
	vec3 ray = vec3(p, -1.0);
	// Where the same thing was on screen when the shutter opened: the
	// scene appears to turn against the camera.
	vec3 before = ray + cross(turning, ray) * shutter;
	// And slid past, by more the nearer it is. Above the horizon is sky.
	float fall = dot(ray, down);
	if (fall > 0.01) {
		before += moving * shutter * fall / max(height, 0.3);
	}
	vec2 was = before.xy / max(-before.z, 0.05);
	vec2 smear = (was - p) / (vec2(aspect, -1.0) * half_tan) * 0.5;
	// Longer smears than this say nothing more and cost detail everywhere.
	float len = length(smear);
	smear *= min(1.0, 0.06 / max(len, 1e-6));

	vec2 from_centre = (SCREEN_UV - 0.5) * vec2(aspect, 1.0);
	vec2 split = from_centre * dot(from_centre, from_centre) * fringe / vec2(aspect, 1.0) * 4.0;
	vec3 colour = vec3(0.0);
	const int TAPS = 7;
	float jitter = hash(FRAGCOORD.xy * 0.71 + fract(TIME) * 37.1);
	for (int i = 0; i < TAPS; i++) {
		// Each pixel samples the smear at its own offsets, so that a long
		// smear shows as grain and not as seven copies of the picture.
		vec2 uv = SCREEN_UV + smear * ((float(i) + jitter) / float(TAPS));
		colour.r += texture(screen, uv + split).r;
		colour.g += texture(screen, uv).g;
		colour.b += texture(screen, uv - split).b;
	}
	colour /= float(TAPS);

	colour *= 1.0 - corner_dark * smoothstep(0.35, 1.05, length(from_centre));
	// Noise shows most in the dark parts, as on a small sensor.
	float grain = hash(FRAGCOORD.xy + fract(TIME) * 61.7) - 0.5;
	float luma = dot(colour, vec3(0.3, 0.6, 0.1));
	colour += grain * noise * mix(1.0, 0.35, smoothstep(0.0, 0.7, luma));
	COLOR = vec4(colour, 1.0);
}
