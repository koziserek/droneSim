// Levels of detail for instanced plants, shared by the vegetation shaders.
//
// Every level of a plant is drawn from the same place with the same
// numbers, so two levels can swap by each drawing a share of the pixels:
// the nearer level drops out over the same stretch of distance the farther
// one comes in over, and they pick opposite pixels of one pattern.

/// Where the camera is, set every frame by vegetation.gd. (The built-in
/// camera position is the light's while shadows are drawn.)
uniform vec3 eye;
/// Distances (m) between which this level comes in, and goes out.
uniform vec2 fade_in = vec2(-2.0, -1.0);
uniform vec2 fade_out = vec2(1.0e9, 2.0e9);

/// The same while the sun's shadows are drawn. A level may cast the
/// shadows of plants nearer than it is seen for, so that the most detailed
/// level need not be drawn a second time for every shadow.
uniform vec2 shadow_in = vec2(-2.0, -1.0);
uniform vec2 shadow_out = vec2(1.0e9, 2.0e9);

/// How far in (x) and how far out (y) a plant at `origin` is, each 0 to 1.
/// `projection` is PROJECTION_MATRIX: the sun's view has no perspective,
/// which is how the shadow pass is told from the picture.
vec2 lod_at(vec3 origin, mat4 projection) {
	float d = distance(origin, eye);
	bool shadows = projection[3][3] != 0.0;
	vec2 come = shadows ? shadow_in : fade_in;
	vec2 go = shadows ? shadow_out : fade_out;
	return clamp((vec2(d) - vec2(come.x, go.x)) / vec2(come.y - come.x, go.y - go.x), 0.0, 1.0);
}

/// True if a plant with these numbers is not drawn at all.
bool lod_gone(vec2 lod) {
	return lod.x <= 0.0 || lod.y >= 1.0;
}

/// The way a plant's own normal `n` faces in the world, for an instance
/// that is turned and stretched but not sheared. Done here rather than left
/// to the engine, which gets the normals of unevenly stretched instances of
/// a MultiMesh wrong (a tall thin cypress would be lit like a floor).
vec3 world_normal(mat4 model, vec3 n) {
	vec3 a = model[0].xyz;
	vec3 b = model[1].xyz;
	vec3 c = model[2].xyz;
	return normalize(a * (n.x / dot(a, a)) + b * (n.y / dot(b, b)) + c * (n.z / dot(c, c)));
}

/// True if this pixel of it is drawn. The pattern changes from frame to
/// frame, so that a plant half way between two levels looks like a blend of
/// them and not like one seen through a sieve. `shadows` is true while the
/// sun's shadows are drawn: there it keeps still, or the shadows would boil.
bool lod_keep(vec2 lod, vec2 pixel, bool shadows) {
	float pattern = fract(52.9829189 * fract(dot(floor(pixel), vec2(0.06711056, 0.00583715))));
	if (!shadows) {
		pattern = fract(pattern + floor(TIME * 240.0) * 0.61803399);
	}
	return pattern < lod.x && pattern >= lod.y;
}
