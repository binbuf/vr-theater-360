shader_type spatial;
render_mode unshaded, fog_disabled;

uniform vec3 finish : source_color = vec3(0.85, 0.84, 0.8);

void fragment() {
	// A soft key and edge reflection keep the controls legible in dark video.
	float key = max(0.0, dot(NORMAL, normalize(vec3(-0.5, 0.8, 0.45))));
	float rim = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.0);
	ALBEDO = finish * (0.33 + 0.67 * key) + vec3(0.15, 0.17, 0.2) * rim;
}
