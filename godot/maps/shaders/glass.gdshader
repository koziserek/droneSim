shader_type spatial;
// A glasshouse: panes in a frame of glazing bars, plants dimly seen inside.
// UV is in metres along and up the glazed face.

uniform sampler2D noise_tex : repeat_enable, filter_linear_mipmap_anisotropic;
/// Width and height of a pane, m.
uniform vec2 pane = vec2(1.1, 2.2);
uniform vec3 frame : source_color = vec3(0.78, 0.78, 0.74);
uniform vec3 inside : source_color = vec3(0.10, 0.24, 0.09);

void fragment() {
	vec2 g = UV / pane;
	vec2 f = abs(fract(g) - 0.5) * pane;
	// Bars 7 cm wide; too fine to draw far off, they grey the glass a little.
	vec2 span = fwidth(UV);
	float bar = max(smoothstep(0.5 * pane.x - 0.035 - span.x, 0.5 * pane.x - 0.035, f.x), smoothstep(0.5 * pane.y - 0.035 - span.y, 0.5 * pane.y - 0.035, f.y));
	bar = mix(bar, 0.12, smoothstep(0.3, 1.2, max(span.x, span.y)));
	float beds = texture(noise_tex, UV * vec2(0.02, 0.07)).r;
	float leaf = texture(noise_tex, UV * 0.31).r;
	vec3 seen = inside * (0.45 + 1.1 * beds) * (0.7 + 0.6 * leaf);
	ALBEDO = mix(seen, frame, bar);
	ROUGHNESS = mix(0.06, 0.7, bar);
	SPECULAR = mix(0.9, 0.3, bar);
}
