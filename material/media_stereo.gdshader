shader_type spatial;
render_mode unshaded, cull_disabled;

uniform sampler2D stereo_img : source_color, filter_linear, repeat_disable;
uniform sampler2D stereo_img2 : source_color, filter_linear, repeat_disable;
uniform bool swap_eyes = false;
uniform bool separate_images = false;
uniform bool top_bottom = false;
uniform bool eac = false;

void fragment() {
	// Godot supplies the eye explicitly, including on symmetric projections.
	// Single-view desktop rendering previews the first eye.
	bool right = (VIEW_INDEX == VIEW_RIGHT) != swap_eyes;
	vec2 uv = UV;
	vec2 size = vec2(textureSize(stereo_img, 0));
	if (separate_images) {
		ALBEDO = right ? texture(stereo_img2, uv).rgb : texture(stereo_img, uv).rgb;
	} else {
		vec2 span = vec2(1.0);
		vec2 offset = vec2(0.0);
		if (top_bottom) {
			span.y = 0.5;
		} else {
			// The 4:3 stereo EAC transport rotates each 3x2 eye atlas.
			if (eac && abs(size.x / size.y - 4.0 / 3.0) < 0.03) {
				uv = vec2(uv.y, 1.0 - uv.x);
			}
			span.x = 0.5;
		}
		if (right) {
			offset = vec2(1.0) - span;
		}
		// Keep bilinear samples inside this eye at the packing boundary.
		vec2 inset = 0.5 / size;
		ALBEDO = texture(stereo_img, offset + clamp(uv * span, inset, span - inset)).rgb;
	}
}
