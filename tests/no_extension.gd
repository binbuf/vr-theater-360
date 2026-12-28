## godot --headless --xr-mode off --path . --script tests/no_extension.gd
## Run with the native GDExtension manifest temporarily disabled. Presentation
## scripts must parse and the scene must load using the platform-neutral adapter.
extends SceneTree

var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error(message)


func _run() -> void:
	_check(not ClassDB.class_exists("VRPlayerCore"), "native extension must be absent for this test")
	var root_script: GDScript = load("res://scenes/root.gd") as GDScript
	_check(root_script != null, "root.gd parses without native extension")
	var menu_script: GDScript = load("res://scenes/menu.gd") as GDScript
	_check(menu_script != null, "menu.gd parses without native extension")
	var video_script: GDScript = load("res://scenes/video_node.gd") as GDScript
	_check(video_script != null, "video_node.gd parses without native extension")
	var home_script: GDScript = load("res://scenes/home.gd") as GDScript
	_check(home_script != null, "home.gd parses without native extension")
	var packed := load("res://scenes/root.tscn") as PackedScene
	_check(packed != null, "root scene loads without native extension")
	if packed != null:
		var scene: Node = packed.instantiate()
		root.add_child(scene)
		await process_frame
		await process_frame
		_check(scene.get("video_node") != null, "scene instantiates with adapter-backed video node")
		scene.queue_free()
		await process_frame
	print("No-extension parse test completed with %d failure(s)" % failures)
	quit(1 if failures else 0)
