extends SceneTree

const Root = preload("res://scenes/root.gd")
var video: VideoNode
var failure: String = ""


func _initialize() -> void:
	_run.call_deferred()


func _check(ok: bool, what: String) -> bool:
	if not ok:
		push_error(what + " " + failure + " " + str(video.get_playback_snapshot()))
		quit(1)
	return ok


func _wait(predicate: Callable, ms: int = 8000) -> bool:
	var until: int = Time.get_ticks_msec() + ms
	while not predicate.call() and failure.is_empty() and Time.get_ticks_msec() < until:
		await process_frame
	return failure.is_empty() and bool(predicate.call())


func _check_render(ext: String, index: int) -> bool:
	# Compare the actual paused camera textures after shader conversion.
	# RD wraps RG8 as LA8, while Compatibility samples RG8 directly.
	var frame: Image = root.get_texture().get_image()
	var name: String = "res://build/direct-%d-%s.png" % [index, ext]
	if RenderingServer.get_rendering_device() != null:
		return _check(frame.save_png(name) == OK, "Cannot save reference")
	var reference: Image = Image.load_from_file(name)
	if not _check(reference != null and reference.get_size() == frame.get_size(), "Missing Forward+ reference"):
		return false
	var error: float = 0
	var count: int = 0
	for y: int in range(10, frame.get_height()-10, 11):
		for x: int in range(10, frame.get_width()-10, 11):
			var diff: Color = frame.get_pixel(x,y)-reference.get_pixel(x,y)
			error += absf(diff.r)+absf(diff.g)+absf(diff.b)
			count += 3
	print(ext, " mean color difference ", error * 255.0 / count)
	return _check(error / count < 0.025, "Camera renderer color mismatch")


func _stress(source: String) -> bool:
	# Opt-in qualification on a single local fixture. Reopen the same file
	# so changes in working set aren't explained by different resolutions.
	for cycle: int in 10:
		if not _check(video.load_media_file(source), "Reopen rejected"):
			return false
		if not _check(await _wait(func() -> bool: return video._pending_movie == null), "Reopen failed"):
			return false
		video.toggle_pause()
		var duration: float = float(video.camera_movie.call("camera_length"))
		for offset: int in 2:
			var fraction: float = (cycle+1)*0.047
			var target: float = duration * (fraction if offset == 0 else 1.0-fraction)
			video.set_video_position(target)
			if not _check(await _wait(func() -> bool: return video._camera_refresh == 0 and absf(float(video.get_playback_snapshot().position)-target) < 0.05), "Stress seek"):
				return false
		if not _check(video.load_media_file(ProjectSettings.globalize_path("res://icon.png")), "Stress close"):
			return false
		await RenderingServer.frame_post_draw
		print("Close ", cycle, " VRAM ", RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_VIDEO_MEM_USED))
	video.load_media_file(source)
	if not _check(await _wait(func() -> bool: return video.current_path == source), "Sustained open"):
		return false
	for sample: int in 10:
		await create_timer(30.0, true, false, true).timeout
		var stats: Dictionary = video.camera_movie.call("camera_stats")
		print("Elapsed ", (sample+1)*30, " s ", stats, " VRAM ", RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_VIDEO_MEM_USED))
		if not _check(int(video.get_playback_snapshot().phase) == VideoNode.PHASE_PLAYING, "Sustained playback"):
			return false
	return true


func _run() -> void:
	var packed: PackedScene = load("res://scenes/root.tscn") as PackedScene
	var scene: Root = packed.instantiate() as Root
	var menu: Control = scene.get_node("MenuView/SubViewport/Menu") as Control
	menu.set("settings_path", "")
	root.add_child(scene)
	while scene.home.room == -1:
		await process_frame
	video = scene.video_node
	video.set_mute(true)
	video.camera_opened.connect(func(_path: String, error: String) -> void: failure = error)
	var paths: PackedStringArray = OS.get_cmdline_user_args()
	for index: int in paths.size():
		var source: String = paths[index]
		scene.show_menu()
		menu.call("_show_tab", 4)
		while menu.get("_listing") != null:
			await process_frame
		menu.call("_on_browser_entry_pressed", {"name": source.get_file(), "path": source, "is_dir": false})
		var open: Button = menu.get("_open_button") as Button
		var export_button: Button = menu.get("_export_camera") as Button
		if not _check(open.text == "Open" and export_button.visible, "Direct Open and Export must be separate"):
			return
		var start: int = Time.get_ticks_msec()
		menu.call("_on_open_pressed")
		if not _check(await _wait(func() -> bool: return video.current_path == source), "Open failed"):
			return
		var ext: String = source.get_extension().to_lower()
		print("Open ", ext, " ", Time.get_ticks_msec() - start, " ms")
		if not _check(video.get_projection() == 2 and video.camera_movie != null, "Missing camera sphere"):
			return
		if not _check(await _wait(func() -> bool: return float(video.camera_movie.call("camera_position")) > 2.0, 20000), "No progress"):
			return
		print("Playing ", ext, " ", (Time.get_ticks_msec()-start), " ms ", video.camera_movie.call("camera_stats"))
		video.toggle_pause()
		var duration: float = float(video.camera_movie.call("camera_length"))
		var target: float = duration * 0.53
		start = Time.get_ticks_msec()
		video.set_video_position(duration * 0.15)
		video.set_video_position(target)
		if not _check(await _wait(func() -> bool: return video._camera_refresh == 0 and absf(float(video.get_playback_snapshot().position)-target) < 0.05), "Paused seek failed"):
			return
		var stats: Dictionary = video.camera_movie.call("camera_stats")
		print("Seek ", ext, " ", Time.get_ticks_msec()-start, " ms ", stats)
		if not _check(absf(float(stats.presented) - target) < 0.04 and bool(stats.leveling), "Wrong pair or lost motion"):
			return
		await RenderingServer.frame_post_draw
		if not _check_render(ext, index):
			return
		video.set_level_horizon(false)
		if not _check(not bool(video.camera_material.get_shader_parameter("level_horizon")), "Level toggle"):
			return
		# Look perpendicular to the lenses. Forward-facing views miss the stitch.
		var original: Vector3 = video.video_surface.rotation
		for side: int in [-1, 1]:
			video.video_surface.rotation = original + Vector3.UP * (side * PI / 2.0)
			await RenderingServer.frame_post_draw
			if not _check_render(ext + "-side" + str(side), index):
				return
		video.video_surface.rotation = original
		video.set_level_horizon(true)
		video.toggle_pause()
		video.set_video_position(duration - 0.45)
		if not _check(await _wait(func() -> bool: return float(video.camera_movie.call("camera_position")) < 1.0), "Loop failed"):
			return
		if not _check(await _wait(func() -> bool: return float(video.camera_movie.call("camera_position")) > 0.25), "Restart failed"):
			return
		video.load_media_file("user://missing-camera.360")
		await _wait(func() -> bool: return not failure.is_empty())
		if not _check(not failure.is_empty() and video.current_path == source and video.camera_movie != null, "Bad camera replaced playing item"):
			return
		failure = ""
		if OS.get_environment("VRPLAYER_CAMERA_STRESS") == "1" and not await _stress(source):
			return
	if not _check(video.load_media_file(ProjectSettings.globalize_path("res://icon.png")) and not video.camera_movie, "Camera teardown"):
		return
	# Give AudioServer a mix cycle to retire the stopped generator.
	await create_timer(0.25).timeout
	print("Direct camera playback completed")
	quit(0)
