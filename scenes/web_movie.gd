extends AudioStreamPlayer
## Match CameraMovie's command boundary for both web backends. A regular
## video has one texture and uses the player's existing display controls.

var _movie: Variant
var _material: ShaderMaterial
var _front: ImageTexture
var _rear: ImageTexture
var _front_id: int
var _rear_id: int
var _configured: bool = false
var _js: Object


func open_camera(path: String, material: ShaderMaterial) -> void:
	_material = material
	_js = Engine.get_singleton("JavaScriptBridge")
	var bridge: Variant = _js.call("get_interface", "VRPlayerBridge")
	_configured = false
	_movie = bridge.openCamera(path) if material else bridge.openVideo(path)


func close_camera() -> void:
	if _movie != null:
		_movie.close()
	_movie = null
	_material = null
	_front = null
	_rear = null


func _basis(values: Variant) -> Basis:
	return Basis(Vector3(values[0], values[1], values[2]), Vector3(values[3], values[4], values[5]),
			Vector3(values[6], values[7], values[8]))


func _lens(suffix: String, values: Variant) -> void:
	_material.set_shader_parameter("orientation" + suffix, _basis(values))
	_material.set_shader_parameter("center" + suffix, Vector4(values[9], values[10], values[11], values[12]))
	_material.set_shader_parameter("distortion" + suffix, Vector4(values[13], values[14], values[15], values[16]))
	_material.set_shader_parameter("tangent" + suffix, Vector2(values[17], values[18]))


func _configure() -> void:
	var size := Vector2i(int(_movie.data.front.width), int(_movie.data.front.height))
	var blank := Image.create_empty(size.x, size.y, false, Image.FORMAT_RGBA8)
	_front = ImageTexture.create_from_image(blank)
	_rear = ImageTexture.create_from_image(blank)
	_front_id = RenderingServer.texture_get_native_handle(_front.get_rid())
	_rear_id = RenderingServer.texture_get_native_handle(_rear.get_rid())
	_material.set_shader_parameter("front_y", _front)
	_material.set_shader_parameter("rear_y", _rear)
	_material.set_shader_parameter("browser_rgb", true)
	_material.set_shader_parameter("camera_model", 1 if _movie.max else 0)
	_configured = true


func video_tags() -> String:
	return str(_movie.tags)


func video_texture() -> ImageTexture:
	return _front


func video_preview() -> Image:
	var sample: Variant = _movie.preview()
	var bytes: PackedByteArray = _js.call("js_buffer_to_packed_byte_array", sample.data.buffer)
	return Image.create_from_data(int(sample.width), int(sample.height), false, Image.FORMAT_RGBA8, bytes)


func _volume() -> float:
	return 0.0 if volume_db <= -79.0 else volume_linear


func advance_camera() -> int:
	if not _material:
		if not _configured and _movie.ready:
			var blank := Image.create_empty(int(_movie.width), int(_movie.height), false, Image.FORMAT_RGBA8)
			_front = ImageTexture.create_from_image(blank)
			_front_id = RenderingServer.texture_get_native_handle(_front.get_rid())
			_configured = true
		return int(_movie.tick(_front_id, _volume()))
	if not str(_movie.error).is_empty():
		return -1
	if not _configured:
		if _movie.queue == null:
			return 0
		_configure()
	var status: int = int(_movie.tick(_front_id, _rear_id, _volume()))
	if status == 1:
		if _movie.shown == 1 and not _movie.max:
			_lens("0", _movie.lenses.lens0)
			_lens("1", _movie.lenses.lens1)
		var field: PackedByteArray = _js.call("js_buffer_to_packed_byte_array", _movie.seam)
		_material.set_shader_parameter("seam_offsets", field.to_vector4_array())
		_material.set_shader_parameter("horizon", _basis(_movie.orientation))
	return status


func camera_error() -> String:
	return str(_movie.error)


func set_running(running: bool) -> void:
	_movie.play(running, _volume())


func reposition(seconds: float) -> void:
	_movie.seek(seconds)


func camera_length() -> float:
	return float(_movie.duration)


func camera_position() -> float:
	return float(_movie.position)


func camera_stats() -> Dictionary:
	return {"leveling": true, "audio_skips": 0}
