shader_type sky;
// Late-afternoon sky with a layer of lit clouds. Static, so the reflection
// map built from it is only computed once.

uniform sampler2D cloud_noise : repeat_enable, filter_linear_mipmap;
uniform vec3 zenith : source_color = vec3(0.09, 0.26, 0.60);
uniform vec3 horizon : source_color = vec3(0.80, 0.66, 0.50);
uniform vec3 sun_glow : source_color = vec3(1.0, 0.55, 0.22);
uniform vec3 ground : source_color = vec3(0.34, 0.31, 0.29);
uniform float cover = 0.55;

float clouds(vec2 uv) {
	float n = texture(cloud_noise, uv).r * 0.62;
	n += texture(cloud_noise, uv * 2.7 + 0.31).r * 0.26;
	n += texture(cloud_noise, uv * 7.1 + 0.67).r * 0.12;
	return n;
}

void sky() {
	vec3 dir = EYEDIR;
	float h = dir.y;
	vec3 sun = LIGHT0_ENABLED ? LIGHT0_DIRECTION : vec3(0.0, 1.0, 0.0);
	float toward = max(dot(dir, sun), 0.0);
	float flat_toward = max(dot(normalize(vec3(dir.x, 0.0, dir.z) + 1e-5), normalize(vec3(sun.x, 0.0, sun.z) + 1e-5)), 0.0);

	vec3 col = mix(horizon, zenith, pow(clamp(h, 0.0, 1.0), 0.42));
	// The horizon burns warmer toward the sun, cooler away from it.
	float low = pow(1.0 - clamp(h, 0.0, 1.0), 5.0);
	col = mix(col, mix(vec3(0.60, 0.66, 0.78), sun_glow * 1.25, pow(flat_toward, 2.0)), low * 0.75);
	col += sun_glow * (pow(toward, 24.0) * 0.45 + pow(toward, 220.0) * 1.2);

	if (h > 0.0) {
		vec2 uv = dir.xz / (h + 0.16) * 0.085;
		float n = clouds(uv);
		float c = smoothstep(cover, cover + 0.2, n);
		// Thicker toward the middle of a cloud, lit edge toward the sun.
		float n_sun = clouds(uv + normalize(sun.xz + 1e-5) * 0.012);
		float lit = clamp((n - n_sun) * 9.0 + 0.55, 0.0, 1.0);
		vec3 shade = mix(vec3(0.50, 0.48, 0.55), vec3(0.52, 0.56, 0.68), clamp(h * 2.0, 0.0, 1.0));
		vec3 bright = mix(vec3(1.05, 0.95, 0.84), vec3(1.3, 0.92, 0.62), pow(toward, 3.0));
		vec3 cloud = mix(shade, bright, lit);
		cloud += sun_glow * pow(toward, 10.0) * (1.0 - c * 0.5) * 0.9;
		float fade = smoothstep(0.015, 0.22, h);
		col = mix(col, cloud, c * fade * 0.88);
	} else {
		col = mix(col, ground, smoothstep(0.0, -0.12, h));
	}

	if (!AT_CUBEMAP_PASS && LIGHT0_ENABLED) {
		float disc = smoothstep(cos(0.012), cos(0.008), dot(dir, sun));
		col += LIGHT0_COLOR * disc * 14.0;
	}
	COLOR = col;
}
