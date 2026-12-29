extends VBoxContainer
## Runs the optional native camera importer outside the playback process.

signal dismissed
signal choose_folder
signal open_output(path: String)

const WIDTHS: Array[int] = [2048, 3840, 5376, 7680]
var _source: String
var _dest: String
var _folder: String
var _change_folder: Button
var _seconds: float = 0.0
var _width_index: int = 0
var _pid: int = -1
var _pipe: FileAccess
var _stderr: FileAccess
var _buffer: String = ""
var _probing: bool
var _cancel_requested: bool
var _complete: bool
var _next_poll: int = 0
var _title: Label
var _details: Label
var _message: Label
var _size: Button
var _level: Button
var _encoder: Button
var _back: Button
var _convert: Button
var _progress: ProgressBar


static func executable() -> String:
	if not OS.has_feature("x86_64") or OS.get_name() not in ["Windows", "Linux"] or not ClassDB.class_exists("FFmpegVideoStream"):
		return ""
	var windows: bool = OS.get_name() == "Windows"
	var name: String = "camera_import.exe" if windows else "camera_import"
	var path: String = OS.get_executable_path().get_base_dir().path_join(name)
	if OS.has_feature("editor"):
		var platform: String = "win64" if windows else "linux64"
		path = ProjectSettings.globalize_path("res://addons/ffmpeg/" + platform + "/" + name)
	return path if FileAccess.file_exists(path) else ""


func _button(row: HBoxContainer, title: String) -> Button:
	var button := Button.new()
	button.text = title
	button.custom_minimum_size = Vector2(120, 72)
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(button)
	return button


func _label(size_px: int) -> Label:
	var label := Label.new()
	label.add_theme_font_size_override("font_size", size_px)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(label)
	return label


func _ready() -> void:
	add_theme_constant_override("separation", 16)
	_title = _label(32)
	_details = _label(24)
	_details.max_lines_visible = 3
	_details.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	var options := HBoxContainer.new()
	options.add_theme_constant_override("separation", 12)
	add_child(options)
	_size = _button(options, "")
	_size.pressed.connect(_change_size)
	_level = _button(options, "Level horizon")
	_level.toggle_mode = true
	_level.button_pressed = true
	_encoder = _button(options, "Encoder · Auto")
	_encoder.toggle_mode = true
	_encoder.toggled.connect(func(cpu: bool) -> void:
		_encoder.text = "Encoder · CPU" if cpu else "Encoder · Auto"
	)
	_message = _label(24)
	_progress = ProgressBar.new()
	_progress.custom_minimum_size.y = 38
	add_child(_progress)
	var action := HBoxContainer.new()
	action.add_theme_constant_override("separation", 12)
	add_child(action)
	_back = _button(action, "Back to files")
	_back.pressed.connect(_close_or_cancel)
	_change_folder = _button(action, "Change folder")
	_change_folder.pressed.connect(choose_folder.emit)
	_convert = _button(action, "Export to MP4")
	_convert.pressed.connect(_begin_export)
	set_process(false)


func inspect(path: String) -> void:
	if _pid >= 0:
		return
	_source = path
	_folder = path.get_base_dir()
	_seconds = 0.0
	_title.text = "Checking camera tracks…"
	_details.text = path.get_file()
	_message.text = "Reading calibration, motion and audio."
	_refresh_size()
	_launch(true)


func set_folder(path: String) -> void:
	if _pid < 0 and not path.is_empty():
		_folder = path
		_refresh_size()


func _change_size() -> void:
	_width_index = (_width_index + 1) % WIDTHS.size()
	_refresh_size()


func _refresh_size() -> void:
	var width: int = WIDTHS[_width_index]
	_size.text = "%d × %d" % [width, width / 2]
	_dest = _folder.path_join("%s_%d_360_mono.mp4" % [_source.get_file().get_basename(), width])
	if _seconds > 0:
		var estimate: float = width * width * _seconds * 0.32 / 1000000000.0 + 0.1
		_details.text = "Allow %.2f GB  ·  %s\n%s" % [estimate, _dest.get_file(), _folder]
		_details.tooltip_text = _dest
		var exists: bool = FileAccess.file_exists(_dest)
		_message.text = "This file already exists. Open it or change the size or folder." if exists else "The original stays unchanged. Export keeps stereo audio and omits location data."
		_complete = exists
		_convert.text = "Open MP4" if exists else "Export to MP4"


func _begin_export() -> void:
	if _complete:
		open_output.emit(_dest)
	elif _seconds > 0:
		_message.text = "Stitching both tracks. You can close the panel during export."
		_launch(false)


func _launch(probe: bool) -> void:
	_probing = probe
	_cancel_requested = false
	_complete = false
	_progress.value = 0
	_buffer = ""
	_back.text = "Cancel"
	_convert.disabled = true
	_size.disabled = true
	_level.disabled = true
	_encoder.disabled = true
	_change_folder.disabled = true
	var args := PackedStringArray([_source])
	if not probe:
		args.append_array(PackedStringArray([_dest, str(WIDTHS[_width_index]),
				"level" if _level.button_pressed else "fixed", "software" if _encoder.button_pressed else "auto"]))
	var result: Dictionary = OS.execute_with_pipe(executable(), args, false)
	_pid = int(result.get("pid", -1))
	_pipe = result.get("stdio") as FileAccess
	_stderr = result.get("stderr") as FileAccess
	if _pid < 0 or not _pipe:
		_message.text = "Camera exporter could not start. Check the desktop decoder installation."
		_finish()
		return
	set_process(true)


func _read_status() -> void:
	var bytes: PackedByteArray = _pipe.get_buffer(4096)
	if _stderr:
		_stderr.get_buffer(4096)
	_buffer += bytes.get_string_from_utf8()
	while "\n" in _buffer:
		var end: int = _buffer.find("\n")
		var line: String = _buffer.left(end).strip_edges()
		_buffer = _buffer.substr(end + 1)
		if line.begins_with("READY ") and _probing:
			_seconds = line.get_slice(" ", 3).to_float()
			var model: String = line.trim_prefix("READY ").rsplit(" ", true, 1)[0].replace("Osmo360", "Osmo 360")
			_title.text = "%s  ·  %d seconds" % [model, ceili(_seconds)]
			_refresh_size()
		elif line.begins_with("PROGRESS "):
			_progress.value = line.get_slice(" ", 1).to_int()
		elif line.begins_with("FAILED "):
			_message.text = line.trim_prefix("FAILED ")
			if _probing:
				_title.text = "Cannot export this recording"
		elif line.begins_with("DONE "):
			_complete = true
			_message.text = "Export complete. The MP4 is ready to play."
			_convert.text = "Open MP4"
			_progress.value = 100


func _process(_delta: float) -> void:
	if Time.get_ticks_msec() < _next_poll:
		return
	_next_poll = Time.get_ticks_msec() + 150
	_read_status()
	if _cancel_requested:
		_send_cancel()
	if not OS.is_process_running(_pid):
		_read_status()
		if _cancel_requested and not _complete:
			_message.text = "Export cancelled."
		elif not _complete and _message.text.begins_with("Stitching"):
			_message.text = "Export stopped. Check space and try the CPU encoder."
		_finish()


func _finish() -> void:
	_pid = -1
	_pipe = null
	_stderr = null
	set_process(false)
	_back.text = "Back to files"
	_back.disabled = false
	_convert.disabled = _seconds <= 0.0
	_size.disabled = _seconds <= 0.0
	_level.disabled = _seconds <= 0.0
	_encoder.disabled = _seconds <= 0.0
	_change_folder.disabled = _seconds <= 0.0


func _send_cancel() -> void:
	if not _probing and DirAccess.dir_exists_absolute(_dest + ".importing"):
		var marker := FileAccess.open(_dest + ".importing/cancel", FileAccess.WRITE)
		if marker:
			marker.close()


func _close_or_cancel() -> void:
	if _pid == -1:
		dismissed.emit()
		return
	_cancel_requested = true
	_back.disabled = true
	_message.text = "Cancelling…"
	_send_cancel()


func _exit_tree() -> void:
	if _pid < 0:
		return
	for attempt: int in 100:
		if not OS.is_process_running(_pid):
			return
		_send_cancel()
		OS.delay_msec(20)
	if OS.is_process_running(_pid):
		OS.kill(_pid)
