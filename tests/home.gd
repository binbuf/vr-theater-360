## godot --headless --xr-mode off --path . --script tests/home.gd
extends SceneTree

const Root = preload("res://scenes/root.gd")
var scene: Root
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error(message)


func _wait_for_room(index: int) -> void:
	var deadline := Time.get_ticks_msec() + 10000
	while scene.home.room != index and Time.get_ticks_msec() < deadline:
		await process_frame
	_check(scene.home.room == index, "Seat did not switch to %d" % index)
	_check(scene.landing.buttons[index].button_pressed, "Wrong active seat")
	var sky := scene.home.environment.sky.sky_material as PanoramaSkyMaterial
	_check(sky.panorama.resource_path.ends_with(scene.home.ROOMS[index] + ".jpg"), "Unexpected room texture")


func _test_aim_pointer() -> void:
	var rig_scene := preload("res://scenes/vr_stuff.tscn")
	var rig := rig_scene.instantiate() as Node3D
	scene.add_child(rig)
	var right := rig.get_node("XROrigin3D/RightHand") as XRController3D
	var left := rig.get_node("XROrigin3D/LeftHand") as XRController3D
	var pointer := right.get_node("AimPointer") as MenuView.AimPointer
	var panel := scene.menu_view
	scene.menu_hand = right
	scene.menu_pointer = pointer
	panel.pointer = pointer
	right.show()
	left.show()
	scene.show_menu()
	var target := panel.global_position + Vector3(0.4, -0.25, 0)
	right.global_position = panel.global_position + Vector3(0.25, -0.3, 1.4)
	right.look_at(target)
	panel.update_pointer()
	_check(panel._mouse_position.is_equal_approx(Vector2(960, 600)), "Aim matches menu pixel")
	_check(pointer.cursor.visible and pointer.cursor.global_position.distance_to(target) < 0.003, "Cursor at hit")
	var tip := pointer.beam.to_global(Vector3.UP * 0.5)
	_check(tip.distance_to(target) < 0.001, "Beam ends at cursor")
	panel.press(true)
	_check(panel._pressed, "Trigger down on menu")
	var before := panel.global_transform
	scene.switch_hand(left)
	_check(not panel._pressed and pointer.get_parent() == left, "Grip transfers aim and cancels press")
	_check(panel.global_transform == before, "Grip leaves panel in place")
	left.rotation.y = PI
	panel.update_pointer()
	_check(not pointer.cursor.visible and pointer.beam.scale.y < 0.5, "Miss hides cursor and shortens beam")
	left.global_transform = right.global_transform
	panel.update_pointer()
	panel.press(true)
	left.hide()
	panel.update_pointer()
	_check(not panel._pressed and panel._mouse_position.x < 0, "Tracking loss cancels press")
	scene.hide_menu()
	_check(not pointer.visible, "No pointer during playback")
	scene.menu_pointer = null
	scene.menu_hand = null
	panel.pointer = null
	rig.free()


func _run() -> void:
	var packed := load("res://scenes/root.tscn") as PackedScene
	scene = packed.instantiate() as Root
	scene.get_node("MenuView/SubViewport/Menu").set("settings_path", "")
	root.add_child(scene)
	await process_frame
	_check(scene.landing.visible and not scene.is_menu_open(), "Landing controls missing")
	await _wait_for_room(0)
	_test_aim_pointer()
	for index in [1, 2, 0]:
		scene.landing.buttons[index].pressed.emit()
		await _wait_for_room(index)
		await process_frame
		var surface: MeshInstance3D = scene.video_node.video_surface
		var screen: Vector3 = scene.home.SCREENS[index]
		var depth := load("res://assets/home/depth/%s.png" % scene.home.ROOMS[index]) as Texture2D
		var centre_depth := depth.get_image().get_pixelv(depth.get_size() / 2).r
		_check(absf(centre_depth - 0.32 / screen.z) < 1.0 / 255.0, "Baked depth matches screen distance")
		_check(is_equal_approx(surface.scale.x / surface.scale.y, 16.0 / 9.0), "Idle aspect ratio")
		_check(is_equal_approx(surface.scale.x, screen.x), "Screen fit")
		var camera := root.get_camera_3d()
		var centre := surface.global_position - camera.global_position
		_check(centre.is_equal_approx(Vector3(0, screen.y, -screen.z)), "Physical seat offset")
	scene.home.select_room(1)
	scene.home.select_room(2)
	await _wait_for_room(2)
	var video := scene.video_node
	var loaded := video.load_media_file(ProjectSettings.globalize_path("res://icon.png"))
	_check(loaded, "Image failed to load")
	_check(not scene.landing.visible, "Landing controls cover the media")
	var plane: MeshInstance3D = video.video_surface
	_check(is_equal_approx(plane.scale.x, plane.scale.y), "Square image stretched")
	video.set_stereo(true)
	_check(is_equal_approx(plane.scale.x / plane.scale.y, 0.5), "Incorrect SBS ratio")
	video.set_stereo(false)
	var env: Environment = scene.home.environment
	var flat_energy := env.background_energy_multiplier
	video.set_projection(VideoNode.SURFACES.HALF_SPHERE)
	await create_timer(0.12).timeout
	_check(env.background_energy_multiplier > 0.0 and env.background_energy_multiplier < flat_energy, "Room fades gradually")
	await create_timer(0.22).timeout
	_check(env.background_mode == Environment.BG_COLOR and env.background_color == Color.BLACK, "180 rear hemisphere is black")
	for projection: int in [1, 2, 3]:
		for layout: int in [0, 1]:
			video.set_projection(VideoNode.SURFACES.PLANE)
			video.set_stereo_manual(true, layout)
			video.set_projection(projection)
			_check(video.is_stereo() and video.get_stereo_layout() == layout, "Changing projection must preserve eye packing")
			_check(bool(video.stereo_material.get_shader_parameter("top_bottom")) == (layout == 1), "Stereo shader matches layout")
			_check(bool(video.stereo_material.get_shader_parameter("eac")) == (projection == 3), "EAC shader state")
			video.set_swap_eyes(true)
			_check(bool(video.stereo_material.get_shader_parameter("swap_eyes")), "Eye swap reaches material")
			video.set_swap_eyes(false)
		video.set_stereo(false)
		_check(video.video_surface.material_override == video.mono_material, "Mono material selected")
		await create_timer(0.32).timeout
		_check(is_zero_approx(env.background_energy_multiplier), "Room remains dark for immersive format %d" % projection)
	video.set_projection(VideoNode.SURFACES.SPHERE)
	scene.show_menu()
	var menu: Control = scene.menu_view.get_node("SubViewport/Menu") as Control
	menu.call("select_seat", 0)
	await _wait_for_room(0)
	_check(scene.is_menu_open(), "Seat change from the menu must not close the panel")
	_check(video.get_projection() == VideoNode.SURFACES.SPHERE, "Seat change reset immersive projection")
	_check(env.background_mode == Environment.BG_COLOR, "Seat change must not reveal room behind immersive media")
	video.set_projection(VideoNode.SURFACES.PLANE)
	await create_timer(0.35).timeout
	_check(env.background_mode == Environment.BG_SKY and is_equal_approx(env.background_energy_multiplier, flat_energy), "Flat restores selected panorama brightness")
	_check(video.video_surface == plane and is_equal_approx(plane.scale.x, plane.scale.y), "Return to flat")
	# Save through the actual menu, reload the serialized file, then open a different item.
	var profile_path: String = "user://test_media/test-display-profile.cfg"
	DirAccess.make_dir_recursive_absolute("user://test_media")
	menu.set("settings_path", profile_path)
	video.set_projection(VideoNode.SURFACES.FISHEYE)
	video.set_stereo_manual(true, VideoNode.STEREO_LAYOUT.TB)
	video.set_swap_eyes(true)
	video.set_tuning("fov", 205)
	video.set_tuning("half_resolution", 1)
	video.set_tuning("vertical", -0.015)
	video.set_tuning("lens", 0.125)
	menu.call("_remember_display")
	var settings: Dictionary = video.media_core.parse_settings(FileAccess.get_file_as_string(profile_path))
	_check(bool(settings.get("valid", false)), "Display preferences must parse cleanly")
	video.display_profiles = settings.get("display_profiles", {})
	var other: String = "user://test_media/flat_mono.png"
	var test_image := Image.create_empty(64, 32, false, Image.FORMAT_RGB8)
	_check(test_image.save_png(other) == OK and video.load_media_file(other), "Open unrelated item")
	_check(video.is_auto_mode() and not video.is_stereo() and video.get_projection() == 0, "Profile leaked to another item")
	_check(video.load_media_file(ProjectSettings.globalize_path("res://icon.png")), "Reopen saved item")
	_check(not video.is_auto_mode() and video.get_projection() == VideoNode.SURFACES.FISHEYE, "Saved projection")
	_check(video.is_stereo() and video.get_stereo_layout() == 1 and video._is_swapped_eyes(), "Saved packing and eye order")
	_check(video.get_tuning("fov") == 205 and video.get_tuning("lens") == 0.125, "Saved lens")
	_check(is_equal_approx(video.get_tuning("vertical"), -0.015), "Saved alignment")
	video.set_projection(VideoNode.SURFACES.PLANE)
	_check(is_equal_approx(plane.scale.x / plane.scale.y, 1.0), "Half packing keeps display aspect")
	video.set_tuning("aspect", 2)
	video.zoom_in()
	menu.call("_remember_display")
	_check(video.load_media_file(ProjectSettings.globalize_path("res://icon.png")), "Reopen saved flat item")
	_check(is_equal_approx(plane.scale.x / plane.scale.y, 16.0/9.0) and video.get_zoom() > 1.0, "Saved aspect and zoom")
	menu.call("_forget_display")
	_check(video.display_profiles.is_empty() and video.is_auto_mode() and video.get_zoom() == 1.0, "Forget and detect again")
	menu.set("settings_path", "")
	var snap: Dictionary = video.get_playback_snapshot()
	_check(int(snap.get("kind", 0)) == 2, "Image kind not reflected in core snapshot")
	_check(int(snap.get("phase", -1)) == VideoNode.PHASE_IMAGE, "Image phase not reflected in core snapshot")
	print("Home smoke test completed with %d failure(s)" % failures)
	quit(1 if failures else 0)
