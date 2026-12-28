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
	video.load_media_file(ProjectSettings.globalize_path("res://icon.png"))
	_check(not scene.landing.visible, "Landing controls cover the media")
	var plane: MeshInstance3D = video.video_surface
	_check(is_equal_approx(plane.scale.x, plane.scale.y), "Square image stretched")
	video.set_stereo(true)
	_check(is_equal_approx(plane.scale.x / plane.scale.y, 0.5), "Incorrect SBS ratio")
	video.set_stereo(false)
	video.set_projection(VideoNode.SURFACES.SPHERE)
	scene.show_menu()
	var button := scene.menu_view.get_node("SubViewport/Menu/VBoxContainer/Seats/Theater") as Button
	button.pressed.emit()
	await _wait_for_room(0)
	_check(not scene.is_menu_open(), "Menu remains open")
	_check(video.get_projection() == VideoNode.SURFACES.SPHERE, "Seat change reset immersive projection")
	video.set_projection(VideoNode.SURFACES.PLANE)
	_check(video.video_surface == plane and is_equal_approx(plane.scale.x, plane.scale.y), "Return to flat")
	print("Home smoke test completed with %d failure(s)" % failures)
	quit(1 if failures else 0)
