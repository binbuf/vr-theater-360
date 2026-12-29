## Optional local device-fixture check. Original media is only probed.
## A cancelled export and short stitched preview are written under build/.
extends SceneTree

const Root = preload("res://scenes/root.gd")
const Import = preload("res://scenes/camera_import.gd")


func _initialize() -> void:
	_run.call_deferred()


func _wait(panel: Import, timeout_ms: int) -> bool:
	var until: int = Time.get_ticks_msec() + timeout_ms
	while panel._pid >= 0 and Time.get_ticks_msec() < until:
		await process_frame
	print(panel._title.text, " / ", panel._message.text)
	return panel._pid == -1


func _run() -> void:
	var packed: PackedScene = load("res://scenes/root.tscn") as PackedScene
	var scene: Root = packed.instantiate() as Root
	var menu: Control = scene.get_node("MenuView/SubViewport/Menu") as Control
	menu.set("settings_path", "")
	root.add_child(scene)
	while scene.home.room == -1:
		await process_frame
	scene.video_node.set_mute(true)
	scene.show_menu()
	menu.call("_show_tab", 4)
	var panel: Import = menu.get("_camera_import") as Import
	if not panel or OS.get_cmdline_user_args().is_empty():
		push_error("Requires the desktop camera helper and local raw fixture paths")
		quit(1)
		return
	for source: String in OS.get_cmdline_user_args():
		menu.call("_on_browser_entry_pressed", {"name": source.get_file(), "path": source, "is_dir": false})
		menu.call("_on_export_pressed")
		if not await _wait(panel, 20000) or panel._seconds <= 0 or not panel.visible:
			push_error("Camera probe failed")
			quit(1)
			return
		var folder: String = ProjectSettings.globalize_path("res://build/qa-%s-%d" % [source.get_extension(), Time.get_ticks_usec()])
		if DirAccess.make_dir_recursive_absolute(folder) != OK:
			quit(1)
			return
		panel.choose_folder.emit()
		menu.call("_open_directory", folder)
		while menu.get("_listing") != null:
			await process_frame
		menu.call("_finish_import_folder", true)
		var output: String = panel._dest
		if output.get_base_dir() != folder or panel._complete:
			push_error("Incorrect import destination")
			quit(1)
			return
		await RenderingServer.frame_post_draw
		var viewport: SubViewport = scene.get_node("MenuView/SubViewport") as SubViewport
		viewport.get_texture().get_image().save_png("res://build/import-panel.png")
		panel._begin_export()
		await create_timer(0.6).timeout
		panel._close_or_cancel()
		if not await _wait(panel, 10000) or FileAccess.file_exists(output) or DirAccess.dir_exists_absolute(output + ".importing"):
			push_error("Cancel failed")
			quit(1)
			return
		var messages: Array = []
		var code: int = OS.execute(Import.executable(), [source, output, "2048", "level", "auto", "2"], messages)
		if code != 0:
			push_error("Camera export failed %s" % str(messages))
			quit(1)
			return
		var checksum: String = FileAccess.get_sha256(output)
		messages.clear()
		if OS.execute(Import.executable(), [source, output, "2048", "fixed", "software", "1"], messages) == 0 or checksum.is_empty() or FileAccess.get_sha256(output) != checksum:
			push_error("Camera import overwrote an existing file")
			quit(1)
			return
		panel.open_output.emit(output)
		await create_timer(0.6).timeout
		if scene.video_node.get_projection() != 2 or scene.video_node.player.stream_position <= 0.0 or "_360" not in scene.video_node._metadata:
			push_error("Stitched camera MP4 did not play as spherical video")
			quit(1)
			return
		scene.show_menu()
		menu.call("_show_tab", 4)
	print("Camera import completed with 0 failure(s)")
	quit(0)
