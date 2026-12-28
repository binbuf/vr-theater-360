shader_type spatial;
render_mode unshaded, fog_disabled, depth_draw_never;

uniform bool pressed;

void fragment() {
	float r = length(UV * 2.0 - 1.0);
	float aa = max(fwidth(r) * 0.55, 0.01);
	float ring = abs(r - (pressed ? 0.54 : 0.73));
	float mark = min(r - (pressed ? 0.27 : 0.16), ring - 0.084);
	float fill = 1.0 - smoothstep(-aa, aa, mark);
	vec3 ink = pressed ? vec3(1.0, 0.52, 0.12) : vec3(1.0, 0.95, 0.83);
	ALBEDO = mix(vec3(0.015, 0.018, 0.023), ink, fill);
	ALPHA = 1.0 - smoothstep(0.095 - aa, 0.095 + aa, mark);
}
