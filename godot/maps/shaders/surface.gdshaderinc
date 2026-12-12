// Photographed surfaces for the citadel's shaders ("fancy" mode): colour,
// normal and a packed occlusion / roughness / metal picture per surface,
// laid over shapes that have no texture coordinates of their own.

/// A normal map's direction, from its red and green.
vec3 unpack_normal(vec4 t) {
	vec2 xy = t.rg * 2.0 - 1.0;
	return vec3(xy, sqrt(max(0.0, 1.0 - dot(xy, xy))));
}

/// Read a surface at `uv`. Two things keep it from showing as a grid of
/// repeats: patches of it (picked by `noise`) are read shifted over, so a
/// stone that stands out does not line up across a whole wall; and `far`
/// (0..1) fades to the same pictures laid about four times larger.
void surface(sampler2D albedo, sampler2D normal, sampler2D arm, sampler2D noise, vec2 uv, float far, out vec3 colour, out vec3 bump, out vec3 orm) {
	vec2 wide = uv * 0.23 + 0.37;
	vec2 shifted = uv + vec2(0.43, 0.29);
	float patch = smoothstep(0.44, 0.56, texture(noise, uv * 0.11).r);
	colour = mix(texture(albedo, uv).rgb, texture(albedo, shifted).rgb, patch);
	bump = mix(unpack_normal(texture(normal, uv)), unpack_normal(texture(normal, shifted)), patch);
	orm = mix(texture(arm, uv).rgb, texture(arm, shifted).rgb, patch);
	colour = mix(colour, texture(albedo, wide).rgb, far);
	bump = normalize(mix(bump, unpack_normal(texture(normal, wide)), far));
	orm = mix(orm, texture(arm, wide).rgb, far);
}

/// How a photographed colour varies about its own average: multiply a
/// surface's intended colour by this and it keeps that colour, with the
/// photograph's stones, stains and joints in it.
vec3 variation(vec3 colour, vec3 mean) {
	vec3 ratio = colour / max(mean, vec3(0.02));
	float grey = dot(colour, vec3(0.3, 0.6, 0.1)) / max(dot(mean, vec3(0.3, 0.6, 0.1)), 0.02);
	return clamp(mix(vec3(grey), ratio, 0.65), 0.0, 3.0);
}

/// `look` (from `variation`) fading out with distance: far off, single
/// stones are too small to see and only the pattern of repeats would show.
vec3 fading(vec3 look, float dist) {
	return mix(look, vec3(1.0), smoothstep(120.0, 500.0, dist));
}

/// The surface normal (view space) bent by a normal map read at `uv`, for
/// meshes without tangents. `uv` must run with the picture's top towards
/// decreasing v.
vec3 bend(vec3 view_pos, vec3 view_normal, vec2 uv, vec3 bump) {
	vec3 dp1 = dFdx(view_pos);
	vec3 dp2 = dFdy(view_pos);
	vec2 duv1 = dFdx(uv);
	vec2 duv2 = dFdy(uv);
	vec3 dp2perp = cross(dp2, view_normal);
	vec3 dp1perp = cross(view_normal, dp1);
	vec3 t = dp2perp * duv1.x + dp1perp * duv2.x;
	vec3 b = dp2perp * duv1.y + dp1perp * duv2.y;
	float longest = max(dot(t, t), dot(b, b));
	if (longest < 1e-20) {
		return view_normal;
	}
	float scale = inversesqrt(longest);
	return normalize(t * scale * bump.x - b * scale * bump.y + view_normal * bump.z);
}
