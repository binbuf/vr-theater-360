shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled, shadows_disabled;

uniform sampler2D panorama : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D seat_depth : filter_linear, repeat_enable;
uniform float brightness = 1.0;

void vertex() {
	// Blender's panorama looks forward at (0.5, 0.5). Wrap longitude
	// continuously, but keep the opposite poles out of the filter footprint.
	vec2 angles = (UV - 0.5) * vec2(TAU, PI);
	vec3 direction = vec3(sin(angles.x) * cos(angles.y), -sin(angles.y),
			-cos(angles.x) * cos(angles.y));
	float half_texel = 0.5 / float(textureSize(seat_depth, 0).y);
	vec2 sample_uv = vec2(UV.x, clamp(UV.y, half_texel, 1.0 - half_texel));
	float inverse_metres = textureLod(seat_depth, sample_uv, 0.0).r / 0.32;

	// Keep inverse distance in w through projection. Godot multiview can
	// include the eye translation in PROJECTION_MATRIX, not just the view.
	POSITION = PROJECTION_MATRIX * (MODELVIEW_MATRIX * vec4(direction, inverse_metres));
	// Keep the backdrop behind even the immersive media during a fade.
	POSITION.z = mix(CLIP_SPACE_FAR, 1.0, 0.000001) * POSITION.w;
}

void fragment() {
	ALBEDO = texture(panorama, UV).rgb * brightness;
}
