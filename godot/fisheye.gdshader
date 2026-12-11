shader_type canvas_item;
// Turns an ordinary (flat, rectilinear) camera picture into what a fisheye
// lens sees. The corners of the screen keep looking in the same directions;
// in between, angle from the centre grows evenly with distance on screen
// (an equidistant fisheye), so the middle is drawn larger and things no
// longer stretch towards the edges.

/// The camera's picture, rendered larger than the screen by `oversample`.
uniform sampler2D source : filter_linear, repeat_disable;
/// Tangent of half the camera's vertical field of view.
uniform float half_tan = 1.0;
/// Width / height of the screen.
uniform float aspect = 1.7778;
/// Height of the screen, pixels.
uniform float screen_height = 1080.0;
/// Source pixels per screen pixel, each way.
uniform float oversample = 1.5;

void fragment() {
	vec2 frame = vec2(aspect, 1.0);
	// Position on screen, centre 0, top and bottom edges at -1 and +1.
	vec2 p = (UV * 2.0 - 1.0) * frame;
	float r = length(p);
	float corner = length(frame);
	float corner_angle = atan(corner * half_tan);
	float per_unit = corner_angle / corner;
	vec2 dir = r > 1e-5 ? p / r : vec2(0.0);

	// Towards the edges one screen pixel covers several source pixels along
	// the radius: average over them, or thin lines there shimmer.
	float angle = r * per_unit;
	float squeeze = per_unit / (half_tan * cos(angle) * cos(angle)) * oversample;
	int taps = clamp(int(ceil(squeeze)), 1, 6);
	float pixel = 2.0 / screen_height;
	vec3 sum = vec3(0.0);
	for (int i = 0; i < taps; i++) {
		float ri = r + ((float(i) + 0.5) / float(taps) - 0.5) * pixel;
		float flat_r = tan(ri * per_unit) / half_tan;
		sum += texture(source, dir * flat_r / frame * 0.5 + 0.5).rgb;
	}
	COLOR = vec4(sum / float(taps), 1.0);
}
