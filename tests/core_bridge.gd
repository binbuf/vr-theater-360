## godot --headless --xr-mode off --path . --script tests/core_bridge.gd
extends SceneTree

const Root = preload("res://scenes/root.gd")
var failures := 0
var scene: Root


func _initialize() -> void:
	_run.call_deferred()


func _check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error(message)


func _cmd_types(commands: Array) -> Array[int]:
	var out: Array[int] = []
	for command in commands:
		out.append(int(command.get("type", -1)))
	return out


func _test_binding_core() -> void:
	var core: Object = ClassDB.instantiate("VRPlayerCore")
	core.open_media("/tmp/clip.mp4", 1, true, true)
	var commands: Array = core.drain_commands()
	_check(commands.size() == 1 and int(commands[0]["type"]) == 0, "binding open emits Load")
	var gen := int(core.get_snapshot()["generation"])
	core.observe_load_completed(gen, true, 120.0)
	commands = core.drain_commands()
	_check(1 in _cmd_types(commands), "binding load completion emits Play")
	core.observe_play_confirmed(gen)
	var snap: Dictionary = core.get_snapshot()
	_check(bool(snap["transport_playing"]) and int(snap["phase"]) == 2, "binding confirms playing")

	core.toggle_play_pause()
	core.drain_commands()
	core.seek_tap(1)
	commands = core.drain_commands()
	_check(4 in _cmd_types(commands), "binding paused seek emits RefreshFrame")
	_check(not (1 in _cmd_types(commands)), "binding paused seek does not emit Play")
	snap = core.get_snapshot()
	_check(is_equal_approx(float(snap["position"]), 30.0), "binding paused seek previews 30 s")
	var refresh: Dictionary = commands[commands.size() - 1]
	core.observe_refreshed(gen, int(refresh["serial"]), 30.0)
	_check(not bool(core.get_snapshot()["seeking"]), "binding refresh clears seeking")

	core.set_presence(false)
	core.drain_commands()
	core.seek_tap(1)
	commands = core.drain_commands()
	_check(not (4 in _cmd_types(commands)), "binding defers refresh while absent")
	core.set_presence(true)
	commands = core.drain_commands()
	_check(4 in _cmd_types(commands), "binding runs deferred refresh on return")
	_check(not (1 in _cmd_types(commands)), "binding deferred refresh does not play")

	core.set_volume_percent(53.0)
	snap = core.get_snapshot()
	_check(is_equal_approx(float(snap["volume_percent"]), 55.0), "binding volume quantizes")
	_check(absf(float(snap["gain_db"]) - 40.0 * log(0.55) / log(10.0)) < 0.001, "binding gain curve")
	core.set_volume_percent(120.0)
	_check(is_equal_approx(float(core.get_snapshot()["gain_db"]), 0.0), "binding gain caps at 0 dB")


func _test_menu_seek_adapter() -> void:
	var core := PlayerCoreAdapter.new()
	core.open_media("demo.ogv", VideoNode.MEDIA_VIDEO, true, true)
	core.drain_commands()
	var generation := int(core.get_snapshot()["generation"])
	core.observe_load_completed(generation, true, 300.0)
	core.drain_commands()
	core.observe_play_confirmed(generation)
	core.observe_position(120.0)
	core.press_seek(-1)
	core.release_seek()
	var commands := core.drain_commands()
	_check(_cmd_types(commands) == [VideoNode.CMD_SEEK], "menu tap dispatches one seek")
	core.observe_position(120.0)
	core.press_seek(-1)
	core.release_seek()
	_check(core.drain_commands().is_empty(), "menu coalesces rapid taps")
	core.advance(0.25)
	commands = core.drain_commands()
	_check(_cmd_types(commands) == [VideoNode.CMD_SEEK] and is_equal_approx(float(commands[0]["value"]), 60.0), "menu flushes accumulated target")
	core.advance(0.25)
	_check(core.drain_commands().is_empty(), "menu does not reissue a dispatched seek")


func _test_binding_home_media() -> void:
	var home: Object = ClassDB.instantiate("VRHomeCore")
	var screens := PackedVector3Array(Root.Home.SCREENS)
	home.configure(screens, -1)
	home.select_room(0)
	var commands: Array = home.drain_commands()
	_check(commands.size() == 1 and int(commands[0]["room"]) == 0, "binding home requests room 0")
	var serial := int(commands[0]["serial"])
	home.observe_room_loaded(serial, 0, true)
	_check(int(home.get_snapshot()["current_room"]) == 0, "binding home applies room 0")
	home.select_room(1)
	commands = home.drain_commands()
	var load_one := int(commands[0]["serial"])
	home.select_room(2)
	home.observe_room_loaded(load_one, 1, true)
	commands = home.drain_commands()
	_check(commands.size() == 1 and int(commands[0]["room"]) == 2, "binding home queues latest seat")
	var fit: Vector2 = home.fit_screen(0, 16.0 / 9.0, 1.0, screens[0].z)
	_check(is_equal_approx(fit.x / fit.y, 16.0 / 9.0), "binding fit preserves aspect")

	var media: Object = ClassDB.instantiate("VRMediaCore")
	var entries: Array = [
		{"name": "ep10.mp4", "path": "/m/ep10.mp4", "is_dir": false, "hidden": false},
		{"name": "ep2.MP4", "path": "/m/ep2.MP4", "is_dir": false, "hidden": false},
		{"name": "notes.txt", "path": "/m/notes.txt", "is_dir": false, "hidden": false},
		{"name": "album", "path": "/m/album", "is_dir": true, "hidden": false},
	]
	var filtered: Array = media.filter_entries(entries, "desktop_ffmpeg")
	_check(filtered.size() == 3 and bool(filtered[0]["is_dir"]), "binding filter dirs first, media only")
	var playlist: PackedStringArray = media.build_playlist(entries, "desktop_ffmpeg")
	_check(playlist.size() == 2 and playlist[0].ends_with("ep2.MP4"), "binding playlist natural order")
	_check(media.playlist_index_of(playlist, "/m/ep10.mp4") == 1, "binding playlist index")
	var caps: Dictionary = media.get_capabilities("theora_only")
	_check(PackedStringArray(caps["video_exts"]).size() == 1, "binding capability preset")
	var recents: PackedStringArray = media.validate_recents(PackedStringArray(["/m/a.mp4", "/m/missing.mp4"]), PackedStringArray(["/m/a.mp4"]))
	_check(recents.size() == 1, "binding recents validation")
	var added: PackedStringArray = media.add_recent(PackedStringArray(["/m/a.mp4"]), "/m/b.mp4", 12)
	_check(added.size() == 2 and added[0] == "/m/b.mp4", "binding add_recent")
	var profile: int = media.choose_input_profile({"in_vr": true})
	_check(profile == 6, "binding input policy gaze fallback")
	profile = media.choose_input_profile({"in_vr": true, "controllers": true, "hands": true})
	_check(profile == 1, "binding input policy controllers first")

	var settings: Dictionary = media.default_settings()
	settings["volume_percent"] = 55.0
	settings["muted"] = true
	settings["recents"] = PackedStringArray(["/m/a.mp4", "/m/b c.mp4"])
	settings["favorite_media"] = PackedStringArray(["/m/a.mp4"])
	settings["favorite_folders"] = PackedStringArray(["//nas/shared films"])
	var encoded: String = media.serialize_settings(settings)
	var decoded: Dictionary = media.parse_settings(encoded)
	_check(bool(decoded.get("valid", false)), "binding settings roundtrip valid")
	_check(is_equal_approx(float(decoded["volume_percent"]), 55.0) and bool(decoded["muted"]), "binding settings roundtrip values")
	_check(PackedStringArray(decoded["recents"]) == PackedStringArray(["/m/a.mp4", "/m/b c.mp4"]), "binding settings recents")
	_check(decoded["favorite_folders"] == settings["favorite_folders"] and decoded["favorite_media"] == settings["favorite_media"], "binding settings favorites")


func _wait_for_browser(menu: Control) -> void:
	while not menu.get("_scans").is_empty():
		await process_frame


func _test_hidden_items(menu: Control) -> void:
	var toggle := menu.get("_show_hidden_button") as Button
	_check(not toggle.visible and not toggle.button_pressed, "Favorites has no folder filter and hidden items default off")
	var folder := ProjectSettings.globalize_path("user://test_media/visibility-%d" % Time.get_ticks_usec())
	var subfolder := folder.path_join(".folder")
	var hidden := folder.path_join(".hidden.png")
	var visible := folder.path_join("visible.png")
	var unsupported := folder.path_join(".notes.txt")
	_check(DirAccess.make_dir_recursive_absolute(subfolder) == OK, "Create dot folder")
	var image := Image.create(8, 8, false, Image.FORMAT_RGB8)
	_check(image.save_png(hidden) == OK and image.save_png(visible) == OK, "Create media fixtures")
	FileAccess.open(unsupported, FileAccess.WRITE).close()
	var native_hidden := folder.path_join("private")
	if OS.get_name() == "Windows":
		_check(DirAccess.make_dir_absolute(native_hidden) == OK and FileAccess.set_hidden_attribute(native_hidden, true) == OK, "Set Windows hidden attribute")
	menu.call("_open_directory", folder)
	await _wait_for_browser(menu)
	var items: Array = menu.get("_browser_entries")
	_check(toggle.visible and items.size() == 1 and items[0]["path"] == visible, "Default listing hides dot names and OS-hidden entries")
	toggle.button_pressed = true
	await _wait_for_browser(menu)
	items = menu.get("_browser_entries")
	var paths := PackedStringArray()
	for entry: Dictionary in items:
		paths.append(entry["path"])
	_check(paths.has(subfolder) and paths.has(hidden) and paths.has(visible) and not paths.has(unsupported), "Show hidden keeps media filtering")
	if OS.get_name() == "Windows":
		_check(paths.has(native_hidden), "Show hidden reveals Windows hidden folders")
		DirAccess.remove_absolute(native_hidden)
	menu.call("_open_directory", subfolder)
	await _wait_for_browser(menu)
	menu.call("_on_up_pressed")
	await _wait_for_browser(menu)
	_check(toggle.button_pressed and menu.get("_browser_entries").size() == 3, "Show hidden survives folder navigation")
	for entry: Dictionary in menu.get("_browser_entries"):
		if entry["path"] == hidden:
			menu.call("_on_browser_entry_pressed", entry)
			break
	menu.call("_on_open_pressed")
	var video := scene.video_node
	_check(video.current_path == hidden and video._file_list.size() == 2, "Open hidden media in folder playlist")
	video.load_next_file()
	_check(video.current_path == visible and video._file_list.has(hidden), "Next retains hidden playlist entries")
	scene.show_menu()
	toggle.button_pressed = false
	await _wait_for_browser(menu)
	_check(menu.get("_browser_entries").size() == 1 and menu.get("_selected_path") == "", "Hiding entries clears selection and refreshes the folder")
	menu.call("_show_history")
	await _wait_for_browser(menu)
	_check(not toggle.visible and menu.get("_browser_entries").size() == 2, "History retains explicitly opened hidden media")
	_check(video.load_media_file(hidden) and video._file_list == PackedStringArray([hidden]), "Hidden media opened with filter off plays alone")
	scene.show_menu()
	menu.call("_clear_history")
	await _wait_for_browser(menu)
	for path: String in [unsupported, visible, hidden, subfolder, folder]:
		_check(DirAccess.remove_absolute(path) == OK, "Remove visibility fixture " + path)


func _test_browser(menu: Control) -> void:
	await _wait_for_browser(menu)
	var side := menu.get("_location_box") as VBoxContainer
	_check(side != null and side.get_child_count() > 0, "native locations populated")
	_check(menu.call("_parent_folder", "//server/share") == "", "Up stops at share root")
	_check(menu.call("_parent_folder", "//server/share/films") == "//server/share", "Up preserves UNC host")
	_check(menu.call("_parent_folder", "Z:/") == "", "Up stops at mapped drive root")
	var clip := _ensure_video_fixture()
	var folder := clip.get_base_dir()
	var config := folder.path_join("browser-%d.cfg" % Time.get_ticks_usec())
	menu.set("settings_path", config)
	menu.call("_set_locations", [
		{"label": "Cinema", "path": folder, "group": "Network"},
		{"label": "Alias", "path": folder + "/", "group": "Shortcuts"},
		{"label": "Unsupported", "path": "smb://host/storage", "group": "Shortcuts"},
		{"label": "Offline", "path": folder.path_join("missing"), "group": "Shortcuts"},
	])
	var buttons: Array[Button] = []
	for child: Node in side.get_children():
		if child is Button:
			buttons.append(child as Button)
	_check(buttons.size() == 2, "sidebar deduplicates paths and excludes unsupported URI schemes")
	if buttons.size() != 2:
		return
	buttons[1].pressed.emit()
	await _wait_for_browser(menu)
	var error := menu.get("_browser_error") as Label
	_check(error != null and error.text != "", "offline shortcut gives a recoverable error")
	buttons[1].pressed.emit()
	buttons[0].pressed.emit()
	await _wait_for_browser(menu)
	_check(menu.get("_browser_dir") == folder and error.text == "", "latest click wins over a stale listing")
	menu.call("_toggle_favorite")
	menu.call("_on_browser_entry_pressed", {"name": clip.get_file(), "path": clip, "is_dir": false})
	menu.call("_toggle_favorite")
	menu.call("_show_favorites")
	var items: Array = menu.get("_browser_entries")
	_check(items.size() == 2 and items[0]["path"] == folder and items[1]["path"] == clip, "favorites include folders and media")
	if items.size() != 2:
		return
	menu.call("_on_browser_entry_pressed", items[0])
	menu.call("_on_open_pressed")
	await _wait_for_browser(menu)
	_check(menu.get("_browser_dir") == folder, "Open navigates to the favorite folder")
	menu.call("_on_browser_entry_pressed", {"name": clip.get_file(), "path": clip, "is_dir": false})
	menu.call("_on_open_pressed")
	scene.show_menu()
	menu.call("_show_history")
	await _wait_for_browser(menu)
	items = menu.get("_browser_entries")
	_check(items.size() == 1 and items[0]["path"] == clip, "History records successful opens")
	var clear_button := menu.get("_clear_history_button") as Button
	var dialog := menu.get("_clear_history_dialog") as ConfirmationDialog
	if clear_button != null and dialog != null:
		clear_button.pressed.emit()
		_check(dialog.visible, "clear requires confirmation")
		menu.call("back")
		_check(not dialog.visible and menu.get("_recents").size() == 1, "back cancels clear")
		clear_button.pressed.emit()
		dialog.confirmed.emit()
		dialog.hide()
	await _wait_for_browser(menu)
	var saved := scene.video_node.media_core.parse_settings(FileAccess.get_file_as_string(config))
	_check(saved["recents"].is_empty() and saved["last_folder"] == "", "clear persists empty history")
	_check(saved["favorite_media"].has(clip) and saved["favorite_folders"].has(folder) and FileAccess.file_exists(clip), "clear preserves favorites and media")
	menu.call("_show_favorites")
	menu.call("_on_browser_entry_pressed", {"name": clip.get_file(), "path": clip, "is_dir": false})
	menu.call("_toggle_favorite")
	_check(menu.get("_favorite_media").is_empty() and menu.get("_browser_entries").size() == 1, "unfavorite updates the view")
	menu.set("settings_path", "")
	DirAccess.remove_absolute(config)


func _test_video_and_menu() -> void:
	var packed := load("res://scenes/root.tscn") as PackedScene
	scene = packed.instantiate() as Root
	scene.get_node("MenuView/SubViewport/Menu").set("settings_path", "")
	root.add_child(scene)
	await process_frame
	await process_frame
	_check(scene.menu_view.viewport.size == Vector2i(1280, 800), "menu viewport is 1280x800")
	scene.show_menu()
	await process_frame
	var camera := scene.get_viewport().get_camera_3d()
	var distance := scene.menu_view.global_position.distance_to(camera.global_position)
	_check(absf(distance - 1.8) < 0.05, "menu spawns about 1.8 m from viewer")
	_check(scene.menu_view.global_position.y < camera.global_position.y - 0.1, "menu sits below eye level")
	var menu: Control = scene.menu_view.get_node("SubViewport/Menu") as Control
	_check(menu.size == Vector2(1280, 800), "menu fills its viewport")
	menu.call("_show_tab", 4)
	await process_frame
	_check(int(menu.get("_active_tab")) == 4, "files tab opens")
	await _test_browser(menu)
	await _test_hidden_items(menu)
	menu.call("back")
	_check(int(menu.get("_active_tab")) == 0 and scene.is_menu_open(), "back leaves Files before closing menu")
	menu.call("back")
	_check(not scene.is_menu_open(), "second back closes menu")
	scene.show_menu()

	var video := scene.video_node
	var video_path := _ensure_video_fixture()
	_check(video.load_media_file(video_path), "video loads from reproducible fixture")
	for i in 6:
		await process_frame
	var snap: Dictionary = video.get_playback_snapshot()
	_check(bool(snap["transport_playing"]) and int(snap["phase"]) == 2, "video plays immediately on open")
	_check(float(snap["position"]) > 0.0, "video position advances")
	video.toggle_pause()
	await process_frame
	snap = video.get_playback_snapshot()
	_check(not bool(snap["transport_playing"]) and (int(snap["pause_reasons"]) & 1) != 0, "manual pause sets USER")

	# Paused seek then immediate Play must cancel the refresh transaction and
	# leave the actual decoder unpaused and advancing.
	video.set_video_position(0.8)
	video.toggle_pause()
	for i in 10:
		await process_frame
	snap = video.get_playback_snapshot()
	_check(bool(snap["transport_playing"]), "immediate Play after paused seek reports playing")
	_check(not video.player.paused, "immediate Play after paused seek unpauses actual decoder")
	_check(not bool(snap["refresh_active"]), "refresh transaction cancelled before resume")
	_check(float(snap["position"]) > 0.8, "position advances after paused-seek Play race")
	video.toggle_pause()
	for i in 4:
		await process_frame

	# Paused seek alone still refreshes without starting transport.
	var decoder_texture := video.player.get_video_texture()
	var updates: Array[int] = [0]
	var count_frame := func() -> void: updates[0] += 1
	decoder_texture.changed.connect(count_frame)
	video.set_video_position(1.0)
	for i in 8:
		await process_frame
	decoder_texture.changed.disconnect(count_frame)
	_check(updates[0] > 0, "paused seek updated actual decoder texture")
	snap = video.get_playback_snapshot()
	_check(absf(float(snap["position"]) - 1.0) < 0.05 and not bool(snap["seeking"]), "paused seek refreshes at target")
	_check(not bool(snap["transport_playing"]) and video.player.paused, "paused refresh does not start transport")

	# Presence gating and auto-pause opt-out.
	video.set_presence(false)
	video.toggle_pause()
	for i in 4:
		await process_frame
	snap = video.get_playback_snapshot()
	_check(not bool(snap["transport_playing"]) and (int(snap["pause_reasons"]) & 2) != 0, "play while absent is blocked by PRESENCE")
	video.set_presence(true)
	for i in 4:
		await process_frame
	snap = video.get_playback_snapshot()
	_check(bool(snap["transport_playing"]), "presence return resumes eligible playback")
	video.core.set_auto_pause_on_presence_loss(false)
	video._drain_core_commands()
	video.set_presence(false)
	for i in 4:
		await process_frame
	snap = video.get_playback_snapshot()
	_check(bool(snap["transport_playing"]), "auto-pause opt-out keeps playing while absent")
	video.set_presence(true)
	video.core.set_auto_pause_on_presence_loss(true)
	video._drain_core_commands()

	# Fractional joystick volume deltas accumulate before 5% quantization.
	video.set_volume_percent(50.0)
	for i in 10:
		video.adjust_volume_percent(0.84)
	snap = video.get_playback_snapshot()
	_check(absf(float(snap["volume_percent"]) - 60.0) < 0.01, "fractional joystick volume accumulates to 60%")
	video.set_volume_percent(100.0)

	# Failed replacement stops the previous video and enters Error consistently.
	_check(not video.load_media_file("user://test_media/does_not_exist.png"), "missing image replacement fails")
	snap = video.get_playback_snapshot()
	_check(int(snap["phase"]) == 5, "failed replacement enters Error phase")
	_check(not video.player.is_playing() and video.player.paused, "failed replacement stops previous video transport")
	_check(video.current_file == "", "failed replacement clears active file")

	# Synthetic MPO with an APP1-prefixed second JPEG populates the second texture.
	var mpo_path := _make_mpo_fixture()
	if mpo_path != "":
		_check(video.load_media_file(mpo_path), "synthetic MPO loads")
		_check(video._texture2 != null, "MPO second eye texture populated")
		if video._texture2 != null:
			_check(video._texture2.get_width() == 8 and video._texture2.get_height() == 8, "MPO second texture dimensions")
		video.set_stereo(true)
		_check(video.video_surface.material_override == video.stereo_2img_material, "MPO stereo uses two-image material")
		video.set_stereo(false)
	else:
		_check(false, "MPO fixture could not be generated")


func _ensure_video_fixture() -> String:
	var dir := "user://test_media"
	DirAccess.make_dir_recursive_absolute(dir)
	var path := ProjectSettings.globalize_path(dir.path_join("fixture.ogv"))
	var encoded := FileAccess.get_file_as_string("res://tests/fixtures/test_clip.ogv.b64")
	var bytes := Marshalls.base64_to_raw(encoded)
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_buffer(bytes)
	file.close()
	return path


func _make_mpo_fixture() -> String:
	var dir := "user://test_media"
	DirAccess.make_dir_recursive_absolute(dir)
	var path := ProjectSettings.globalize_path(dir.path_join("fixture.mpo"))
	var first := Image.create(8, 8, false, Image.FORMAT_RGB8)
	first.fill(Color(1.0, 0.1, 0.1))
	var second := Image.create(8, 8, false, Image.FORMAT_RGB8)
	second.fill(Color(0.1, 0.2, 1.0))
	var jpg1 := first.save_jpg_to_buffer(0.9)
	var jpg2 := second.save_jpg_to_buffer(0.9)
	if jpg1.is_empty() or jpg2.is_empty() or jpg2.size() < 2:
		return ""
	# Insert a valid APP1/Exif segment after the second JPEG's SOI. This makes
	# the second image start with the ffd8ffe1 marker the MPO parser looks for.
	var app1 := PackedByteArray([0xFF, 0xE1, 0x00, 0x08, 0x45, 0x78, 0x69, 0x66, 0x00, 0x00])
	var second_jpeg := jpg2.slice(0, 2)
	second_jpeg.append_array(app1)
	second_jpeg.append_array(jpg2.slice(2))
	var mpo := jpg1.duplicate()
	mpo.append_array(second_jpeg)
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return ""
	file.store_buffer(mpo)
	file.close()
	return path


func _run() -> void:
	_test_binding_core()
	_test_binding_home_media()
	_test_menu_seek_adapter()
	await _test_video_and_menu()
	print("Core bridge test completed with %d failure(s)" % failures)
	quit(1 if failures else 0)
