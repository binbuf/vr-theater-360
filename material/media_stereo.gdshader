shader_type spatial;
render_mode unshaded, cull_disabled;

uniform sampler2D stereo_img : source_color, filter_linear, repeat_disable;
uniform sampler2D stereo_img2 : source_color, filter_linear, repeat_disable;
uniform bool swap_eyes = false;
uniform bool separate_images = false;
uniform bool top_bottom = false;
uniform bool eac = false;

uniform bool mono = false;
uniform int projection = 0;
uniform float immersive_zoom = 1.0;
uniform int cube_layout = 0;
uniform float field_of_view = 180.0;
uniform float lens = 0.0;
uniform bool equisolid = false;
uniform vec2 center_shift = vec2(0.0);
uniform vec2 eye_shift = vec2(0.0);
varying vec3 direction;

void vertex() {
	direction = VERTEX;
	// Scale tan(angle/2) about the forward axis. Poles and the back of
	// the sphere stay connected, including across cubemap face edges.
	if (immersive_zoom != 1.0) {
		float k = immersive_zoom * immersive_zoom;
		float front = 1.0 - VERTEX.z;
		float rear = (1.0 + VERTEX.z) * k;
		VERTEX = vec3(2.0 * immersive_zoom * VERTEX.xy, rear - front) / (front + rear);
	}
}

// FFmpeg v360 face order is right, left, up, down, front, back.
// The two crosses use conventional upright faces, except the folded back tile.
vec2 cube_uv(vec3 ray, vec2 pixels) {
	vec3 a = abs(ray);
	vec2 local;
	int face;
	if (a.x >= max(a.y, a.z)) {
		face = ray.x > 0.0 ? 0 : 1;
		local = vec2(sign(ray.x) * ray.z, -ray.y) / a.x;
	} else if (a.y >= a.z) {
		face = ray.y > 0.0 ? 2 : 3;
		local = vec2(ray.x, -sign(ray.y) * ray.z) / a.y;
	} else {
		face = ray.z < 0.0 ? 4 : 5;
		local = vec2(-sign(ray.z) * ray.x, -ray.y) / a.z;
	}
	vec2 grid = vec2(3.0, 2.0);
	if (cube_layout == 1) grid = vec2(6.0, 1.0);
	if (cube_layout == 2) grid = vec2(1.0, 6.0);
	vec2 cell = vec2(mod(float(face), grid.x), floor(float(face) / grid.x));
	if (cube_layout >= 3) {
		grid = cube_layout == 3 ? vec2(4.0, 3.0) : vec2(3.0, 4.0);
		cell = vec2(1.0);
		if (face == 0) cell.x = 2.0;
		if (face == 1) cell.x = 0.0;
		if (face == 2) cell.y = 0.0;
		if (face == 3) cell.y = 2.0;
		if (face == 5) {
			if (cube_layout == 3) cell.x = 3.0;
			else {
				cell.y = 3.0;
				local = -local;
			}
		}
	}
	vec2 padding = 0.5 * grid / pixels;
	return (cell + clamp(local * 0.5 + 0.5, padding, 1.0 - padding)) / grid;
}

void fragment() {
	// Godot supplies the eye explicitly, including on symmetric projections.
	// Single-view desktop rendering previews the first eye.
	bool right = !mono && ((VIEW_INDEX == VIEW_RIGHT) != swap_eyes);
	vec2 size = vec2(textureSize(stereo_img, 0));
	vec2 span = vec2(1.0);
	if (!mono && !separate_images) {
		span = top_bottom ? vec2(1.0, 0.5) : vec2(0.5, 1.0);
	}
	vec2 uv = UV;
	vec3 ray = normalize(direction);
	bool visible = true;
	if (projection == 1) {
		// Use a full sphere so a cropped equirectangular view can extend beyond 180°.
		uv.x = 0.5 + (uv.x - 0.5) * 360.0 / field_of_view;
	} else if (projection == 4 || projection == 5) {
		bool rear = projection == 5 && ray.z > 0.0;
		if (rear) ray.xz = -ray.xz;
		float theta = acos(clamp(-ray.z, -1.0, 1.0));
		float limit = radians(field_of_view * 0.5);
		float radius = equisolid ? sin(theta * 0.5) / sin(limit * 0.5) : theta / limit;
		visible = radius <= 1.0;
		radius *= 1.0 + lens * (radius * radius - 1.0);
		uv = vec2(0.5) + vec2(ray.x, -ray.y) * (0.5 * radius / max(length(ray.xy), 0.000001));
		if (projection == 5) uv.x = (uv.x + (rear ? 0.0 : 1.0)) * 0.5;
	} else if (projection == 6) {
		uv = cube_uv(ray, size * span);
	} else if (eac && span.x == 0.5 && abs(size.x / size.y - 4.0 / 3.0) < 0.03) {
		uv = vec2(uv.y, 1.0 - uv.x);
	}
	uv += center_shift;
	if (!mono) uv += right ? eye_shift : -eye_shift;
	if (projection == 2 || (projection == 1 && field_of_view == 360.0)) uv.x = fract(uv.x);
	visible = visible && all(greaterThanEqual(uv, vec2(0.0))) && all(lessThanEqual(uv, vec2(1.0)));
	vec2 inset = 0.5 / size;
	vec2 sample_uv = clamp(uv * span, inset, span - inset);
	if (right) sample_uv += 1.0 - span;
	vec3 color = separate_images && right ? texture(stereo_img2, uv).rgb : texture(stereo_img, sample_uv).rgb;
	ALBEDO = visible ? color : vec3(0.0);
}
