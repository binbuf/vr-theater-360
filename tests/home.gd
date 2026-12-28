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


func _run() -> void:
	var packed := load("res://scenes/root.tscn") as PackedScene
	scene = packed.instantiate() as Root
	root.add_child(scene)
	await process_frame
	_check(scene.landing.visible and not scene.is_menu_open(), "Landing controls missing")
	await _wait_for_room(0)
	for index in [1, 2, 0]:
		scene.landing.buttons[index].pressed.emit()
		await _wait_for_room(index)
		var surface: MeshInstance3D = scene.video_node.video_surface
		var screen: Vector3 = scene.home.SCREENS[index]
		_check(is_equal_approx(surface.scale.x / surface.scale.y, 16.0 / 9.0), "Idle aspect ratio")
		_check(is_equal_approx(surface.scale.x / VideoNode.SCREEN_DISTANCE, screen.x / screen.z), "Screen fit")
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
	var snap: Dictionary = video.get_playback_snapshot()
	_check(int(snap.get("kind", 0)) == 2, "Image kind not reflected in core snapshot")
	_check(int(snap.get("phase", -1)) == VideoNode.PHASE_IMAGE, "Image phase not reflected in core snapshot")
	print("Home smoke test completed with %d failure(s)" % failures)
	quit(1 if failures else 0)
