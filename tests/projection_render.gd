## Run with a real rendering driver and --xr-mode off.
extends SceneTree

const Root = preload("res://scenes/root.gd")
var scene: Root
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _capture(label: String) -> Image:
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var frame := root.get_texture().get_image()
	frame.save_png("res://build/projection-" + label + ".png")
	return frame


func _expect(label: String, expected: Color) -> void:
	var frame := await _capture(label)
	var sample := frame.get_pixelv(frame.get_size() / 2)
	if absf(sample.r - expected.r) + absf(sample.g - expected.g) + absf(sample.b - expected.b) > 0.08:
		failures += 1
		push_error("%s expected %s saw %s" % [label, expected, sample])


func _test_seat_depth(camera: Camera3D) -> void:
	# Emulate the two eyes in a flat viewport. At 4.16 m the centre seam
	# shifts about 2.7 pixels either way for a 64 mm eye separation.
	var home := scene.home
	var sky := home.environment.sky.sky_material as PanoramaSkyMaterial
	var room_texture := sky.panorama
	var bars := Image.create_empty(2048, 1024, false, Image.FORMAT_RGB8)
	bars.fill(Color.RED)
	bars.fill_rect(Rect2i(1024, 0, 1024, 1024), Color.BLUE)
	home._apply(0, ImageTexture.create_from_image(bars))
	# WebXR starts after the room loads in a flat viewport.
	home.set_xr_backdrop(true)
	scene.video_node.video_surface.hide()
	await RenderingServer.frame_post_draw
	home.set_process(false)
	var midpoint := camera.global_position
	camera.global_position = midpoint + Vector3.LEFT * 0.032
	await _expect("seat-left", Color.RED)
	camera.global_position = midpoint + Vector3.RIGHT * 0.032
	await _expect("seat-right", Color.BLUE)
	camera.global_position = midpoint
	home.set_process(true)
	home.set_xr_backdrop(false)
	if home._backdrop.visible:
		failures += 1
		push_error("Stereo room still active after exit")
	home._apply(0, room_texture)
	scene.video_node.video_surface.show()


func _run() -> void:
	var packed := load("res://scenes/root.tscn") as PackedScene
	scene = packed.instantiate() as Root
	scene.get_node("MenuView/SubViewport/Menu").set("settings_path", "")
	root.add_child(scene)
	while scene.home.room == -1:
		await process_frame
	var video := scene.video_node
	var camera := root.get_camera_3d()
	await _test_seat_depth(camera)
	var front := camera.rotation
	for label: String in ["rotated_EAC_SBS", "VR180_SBS", "360_TB", "EAC_SBS", "EAC_TB", "360_mono", "VR180_mono", "EAC_mono"]:
		var rotated := label.begins_with("rotated")
		var pattern := Image.create_empty(384, 288 if rotated else 192, false, Image.FORMAT_RGB8)
		pattern.fill(Color.BLUE)
		var eye := pattern.get_size()
		if label.ends_with("SBS"):
			eye.x /= 2
		if label.ends_with("TB"):
			eye.y /= 2
		pattern.fill_rect(Rect2i(Vector2i.ZERO, eye), Color.RED)
		if rotated:
			pattern.fill_rect(Rect2i(0, eye.y / 3, eye.x / 2, eye.y / 3), Color.GREEN)
		elif label.begins_with("EAC"):
			pattern.fill_rect(Rect2i(eye.x / 3, 0, eye.x / 3, eye.y / 2), Color.GREEN)
		var path := "user://test_media/check_" + label + ".png"
		DirAccess.make_dir_recursive_absolute("user://test_media")
		if pattern.save_png(path) != OK or not video.load_media_file(path):
			push_error("Failed to load " + label)
			quit(1)
			return
		await create_timer(0.35).timeout
		await _expect(label, Color.GREEN if "EAC" in label else Color.RED)
		if not label.ends_with("mono"):
			video.set_swap_eyes(true)
			await _expect(label + "-right", Color.BLUE)
			video.set_swap_eyes(false)
		camera.rotation.y = front.y + PI
		await _expect(label + "-rear", Color.BLACK if label.begins_with("VR180") else Color.RED)
		camera.rotation = front
	video.set_projection(VideoNode.SURFACES.PLANE)
	await create_timer(0.35).timeout
	var room := await _capture("flat")
	room.resize(1, 1, Image.INTERPOLATE_LANCZOS)
	if room.get_pixel(0, 0).b < 0.02:
		failures += 1
		push_error("Room did not return")
	# Step a real tween at its midpoint and compare the rear panorama.
	camera.rotation.y = front.y + PI
	var full := await _capture("room-rear")
	video.set_projection(VideoNode.SURFACES.HALF_SPHERE)
	scene.home._room_fade.pause()
	scene.home._room_fade.custom_step(0.125)
	var dimmed := await _capture("half-fade")
	full.resize(1, 1, Image.INTERPOLATE_LANCZOS)
	dimmed.resize(1, 1, Image.INTERPOLATE_LANCZOS)
	var level := dimmed.get_pixel(0, 0).get_luminance()
	if level <= 0.0 or level >= full.get_pixel(0, 0).get_luminance():
		failures += 1
		push_error("Rendered environment did not dim gradually")
	scene.home._room_fade.play()
	camera.rotation = front

	# Theora test bars put green in the center of the first eye and magenta
	# in the second. Sample below the running timecode.
	var clip := "user://test_media/video_VR180_SBS.ogv"
	var file := FileAccess.open(clip, FileAccess.WRITE)
	file.store_buffer(Marshalls.base64_to_raw(FileAccess.get_file_as_string("res://tests/fixtures/test_clip.ogv.b64")))
	file.close()
	if not video.load_media_file(ProjectSettings.globalize_path(clip)):
		push_error("Failed to load VR180 video")
		quit(1)
		return
	await create_timer(0.4).timeout
	var before := video.player.stream_position
	var first := await _capture("theora-left")
	video.set_swap_eyes(true)
	await create_timer(0.1).timeout
	var second := await _capture("theora-right")
	var point := Vector2i(first.get_width() / 2, first.get_height() * 4 / 5)
	var left := first.get_pixelv(point)
	var right := second.get_pixelv(point)
	if left.g <= left.r + 0.05 or right.b <= right.g + 0.05 or video.player.stream_position <= before:
		failures += 1
		push_error("Theora eye selection or playback failed, left %s, right %s" % [left, right])
	camera.rotation.y = front.y + PI
	await _expect("theora-rear", Color.BLACK)
	print("Projection rendering completed with %d failure(s)" % failures)
	quit(1 if failures else 0)
