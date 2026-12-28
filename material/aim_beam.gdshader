shader_type spatial;
render_mode unshaded, fog_disabled, depth_draw_never;

uniform bool on_panel;
varying float distance_along;

void vertex() {
	// The unit cylinder runs from -0.5 at the emitter to +0.5 at the tip.
	distance_along = VERTEX.y + 0.5;
}

void fragment() {
	float fade = on_panel ? 1.0 : 1.0 - smoothstep(0.0, 1.0, distance_along);
	ALBEDO = mix(vec3(1.0, 0.56, 0.18), vec3(1.0, 0.94, 0.81), distance_along);
	ALPHA = fade * mix(0.62, 0.9, distance_along);
}
