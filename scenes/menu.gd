extends Control

signal close_requested
signal recenter_menu_requested
signal recenter_home_requested
signal seat_selected(index: int)
signal exit_requested

const GOLD := Color("f2c990")
const INK := Color("171b21")
const INK_SOFT := Color("0f1217")
const TEXT := Color("ebebed")
const MUTED := Color("a9b0ba")
const DANGER := Color("ff8a80")
const FONT: Font = preload("res://thirdparty/Noto_Sans2/NotoSans-Medium.ttf")

const ROOM_LABELS: Array[String] = ["Theater", "Living room", "Pool patio"]
const ROOM_ICONS: Array[Texture2D] = [
	preload("res://assets/home/theater.svg"),
	preload("res://assets/home/living.svg"),
	preload("res://assets/home/patio.svg"),
]
const PROJECTION_LABELS: Array[String] = ["Flat", "180°", "360°", "360° EAC", "Fisheye", "Dual fisheye", "Cubemap"]
const STEREO_LABELS: Array[String] = ["Mono", "SBS", "TB"]
const TAB_LABELS: Array[String] = ["Playback", "Home", "Display", "Audio", "Files"]

var settings_path: String = "user://player_settings.cfg"

@export var video_node: VideoNode = null

var _core: PlayerCoreAdapter = null
var _home_core: HomeCoreAdapter = null
var _media_core: MediaCoreAdapter = null
var _home: Node = null

var _theme: Theme
var _tab_buttons: Array[Button] = []
var _pages: Array[Control] = []
var _active_tab: int = 0
var _updating: bool = false
var _scrubbing: bool = false
var _volume_dragging: bool = false
var _initialized: bool = false

# Header
var _file_label: Label
var _badge_label: Label
var _status_label: Label
# Playback
var _playback_status: Label
var _loop_button: Button
var _autopause_button: Button
var _media_info: Label
# Home
var _seat_buttons: Array[Button] = []
var _home_status: Label
# Display
var _auto_button: Button
var _remember: Button
var _forget: Button
var _adjust: Button
var _basic_rows: Array[Control] = []
var _fine_rows: Array[Control] = []
var _values: Dictionary[String, Button] = {}
var _steppers: Dictionary[String, HBoxContainer] = {}
var _step_buttons: Dictionary[String, Array] = {}
const OPTIONS: Dictionary = {
	"aspect": ["Auto", "4∶3", "16∶9", "2.35∶1", "1∶1", "2∶1"],
	"half_resolution": ["Full", "Half"],
	"cube_layout": ["3 × 2", "6 × 1", "1 × 6", "4 × 3 cross", "3 × 4 cross"],
	"lens_model": ["Equidistant", "Equisolid"]
}
var _projection_buttons: Array[Button] = []
var _stereo_buttons: Array[Button] = []
var _swap_button: Button
var _zoom_label: Label
var _zoom_out_button: Button
var _zoom_in_button: Button
var _zoom_reset_button: Button
var _recenter_view_button: Button
# Audio
var _mute_button: Button
var _volume_slider: HSlider
var _volume_percent_label: Label
var _volume_db_label: Label
var _audio_info: Label
# Footer
var _prev_button: Button
var _skip_back_button: Button
var _play_button: Button
var _skip_forward_button: Button
var _next_button: Button
var _footer_panel: PanelContainer
var _scrub_slider: HSlider
var _elapsed_label: Label
var _duration_label: Label
var _hint_label: Label
# Files
const CameraImport := preload("res://scenes/camera_import.gd")
var _camera_import: CameraImport
var _browser_row: HBoxContainer
var _camera_available: bool = false
var _camera_request: String = ""
var _export_camera: Button
var _level_camera: Button
var _choose_destination: Button
var _cancel_destination: Button
var _choosing_destination: bool = false
const BrowserScan := preload("res://scripts/core/browser_scan.gd")
var _location_box: VBoxContainer
var _scans: Array[BrowserScan] = []
var _locations: BrowserScan
var _listing: BrowserScan
var _breadcrumb_label: Label
var _up_button: Button
var _show_hidden_button: Button
var _file_list_box: VBoxContainer
var _file_scroll: ScrollContainer
var _selected_label: Label
var _open_button: Button
var _browser_error: Label
var _browser_entries: Array[Dictionary] = []
var _selected_path: String = ""
var _selected_folder: bool = false
var _browser_kind: BrowserScan.Kind = BrowserScan.Kind.FOLDER
var _favorite_button: Button
var _clear_history_button: Button
var _clear_history_dialog: ConfirmationDialog
var _favorite_folders := PackedStringArray()
var _favorite_media := PackedStringArray()
var _browser_dir: String = ""
var _recents: PackedStringArray = PackedStringArray()
var _last_folder: String = ""
var _pick_button: Button
var _pick_callback: Object
var _picker_notice: PanelContainer
var _import_file: FileAccess
var _import_path: String = ""
var _import_size: int = 0
const WEB_MEDIA := "/tmp/vrplayer"
var _settings_loaded: bool = false
# Dialog
var _exit_dialog: ConfirmationDialog
var _exit_button: Button


func _ready() -> void:
	_theme = _build_theme()
	theme = _theme
	_build_ui()


func bind(video: VideoNode, home: Node = null) -> void:
	video_node = video
	_home = home
	_core = video_node.core
	_home_core = video_node.home_core
	_media_core = video_node.media_core
	if _core != null and not _initialized:
		_initialized = true
		_load_settings()
		video_node.media_loaded.connect(_record_history)
		video_node.camera_opened.connect(_on_camera_opened)


func _style(bg: Color, radius: int = 16, border: Color = Color(1, 1, 1, 0.08)) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = bg
	style.set_corner_radius_all(radius)
	style.border_color = border
	style.set_border_width_all(1)
	style.content_margin_left = 18
	style.content_margin_right = 18
	style.content_margin_top = 10
	style.content_margin_bottom = 10
	return style


func _build_theme() -> Theme:
	var t := Theme.new()
	t.default_font = FONT
	t.default_font_size = 28
	t.set_stylebox("normal", "Button", _style(Color("202630")))
	t.set_stylebox("hover", "Button", _style(Color("2c3440"), 16, Color(1, 1, 1, 0.16)))
	t.set_stylebox("pressed", "Button", _style(GOLD, 16, GOLD))
	t.set_stylebox("disabled", "Button", _style(Color("171b21"), 16, Color(1, 1, 1, 0.04)))
	t.set_stylebox("focus", "Button", _style(Color(0, 0, 0, 0), 16, GOLD))
	t.set_color("font_color", "Button", TEXT)
	t.set_color("font_hover_color", "Button", Color.WHITE)
	t.set_color("font_pressed_color", "Button", INK)
	t.set_color("font_hover_pressed_color", "Button", INK)
	t.set_color("font_focus_color", "Button", TEXT)
	t.set_color("font_disabled_color", "Button", Color("68707b"))
	t.set_font_size("font_size", "Button", 28)
	t.set_stylebox("panel", "PanelContainer", _style(Color("151a21"), 20, Color(1, 1, 1, 0.07)))
	t.set_color("font_color", "Label", TEXT)
	t.set_font_size("font_size", "Label", 28)
	t.set_color("font_color", "CheckButton", TEXT)
	t.set_font_size("font_size", "CheckButton", 28)
	t.set_stylebox("panel", "PopupPanel", _style(Color("151a21"), 18, Color(1, 1, 1, 0.12)))
	return t


func _button(text: String, min_size: Vector2 = Vector2(72, 72), toggle: bool = false) -> Button:
	var button := Button.new()
	button.text = text
	button.custom_minimum_size = min_size
	button.focus_mode = Control.FOCUS_ALL
	if toggle:
		button.toggle_mode = true
	button.add_theme_font_override("font", FONT)
	button.add_theme_font_size_override("font_size", 28)
	return button


func _label(text: String, size: int = 28, color: Color = TEXT) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_override("font", FONT)
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	return label


func _build_ui() -> void:
	var bg := ColorRect.new()
	bg.color = INK_SOFT
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)

	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 34)
	margin.add_theme_constant_override("margin_right", 34)
	margin.add_theme_constant_override("margin_top", 24)
	margin.add_theme_constant_override("margin_bottom", 22)
	add_child(margin)

	var root_box := VBoxContainer.new()
	root_box.add_theme_constant_override("separation", 14)
	margin.add_child(root_box)

	_build_header(root_box)
	_build_tabs(root_box)
	_build_pages(root_box)
	_build_footer(root_box)
	if CoreBridge.is_web():
		_build_picker_notice()

	_exit_dialog = ConfirmationDialog.new()
	_exit_dialog.name = "ExitDialog"
	_exit_dialog.title = "Exit VR Media Player"
	_exit_dialog.dialog_text = "Close the player and return to your home environment?"
	_exit_dialog.ok_button_text = "Exit"
	_exit_dialog.cancel_button_text = "Cancel"
	_exit_dialog.handle_input_locally = false
	_exit_dialog.confirmed.connect(func() -> void: exit_requested.emit())
	add_child(_exit_dialog)
	_clear_history_dialog = ConfirmationDialog.new()
	_clear_history_dialog.title = "Clear history?"
	_clear_history_dialog.dialog_text = "Forget all recently opened media and the last folder?\nYour favorites and files will stay unchanged."
	_clear_history_dialog.ok_button_text = "Clear history"
	_clear_history_dialog.handle_input_locally = false
	_clear_history_dialog.confirmed.connect(_clear_history)
	add_child(_clear_history_dialog)


func _build_header(parent: VBoxContainer) -> void:
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 14)
	parent.add_child(header)
	var now := _label("NOW PLAYING", 22, GOLD)
	header.add_child(now)
	_file_label = _label("No media", 34)
	_file_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_file_label.clip_text = true
	_file_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	header.add_child(_file_label)
	_badge_label = _label("Ready", 26, GOLD)
	header.add_child(_badge_label)
	_exit_button = _button("Exit VR" if CoreBridge.is_web() else "Exit", Vector2(96, 64))
	if CoreBridge.is_web():
		_exit_button.hide()
		_exit_button.pressed.connect(exit_requested.emit)
	else:
		_exit_button.pressed.connect(func() -> void: _exit_dialog.popup_centered(Vector2i(560, 260)))
	header.add_child(_exit_button)
	var close_button := _button("Close", Vector2(112, 64))
	close_button.pressed.connect(func() -> void: close_requested.emit())
	header.add_child(close_button)


func set_web_xr(active: bool) -> void:
	_exit_button.visible = active
	if not active:
		_picker_notice.hide()


func _build_picker_notice() -> void:
	# The browser's native chooser and DOM overlays are outside both XR views.
	_picker_notice = PanelContainer.new()
	_picker_notice.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_picker_notice.add_theme_stylebox_override("panel", _style(INK_SOFT, 20, GOLD))
	_picker_notice.hide()
	add_child(_picker_notice)
	var lines := VBoxContainer.new()
	lines.alignment = BoxContainer.ALIGNMENT_CENTER
	lines.add_theme_constant_override("separation", 30)
	_picker_notice.add_child(lines)
	var title := _label("Choose a file on your desktop", 58, GOLD)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lines.add_child(title)
	var body := _label("Switch to your desktop or take off your headset.\nChoose a file or cancel to return to VR.", 40)
	body.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lines.add_child(body)


func _build_tabs(parent: VBoxContainer) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	parent.add_child(row)
	var group := ButtonGroup.new()
	for i in TAB_LABELS.size():
		var button := _button(TAB_LABELS[i], Vector2(120, 64), true)
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.button_group = group
		button.pressed.connect(_show_tab.bind(i))
		row.add_child(button)
		_tab_buttons.append(button)
	_tab_buttons[0].button_pressed = true


func _page() -> VBoxContainer:
	var page := VBoxContainer.new()
	page.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	page.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	page.size_flags_vertical = Control.SIZE_EXPAND_FILL
	page.add_theme_constant_override("separation", 16)
	_pages.append(page)
	return page


func _display_row(page: VBoxContainer, fine: bool) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	page.add_child(row)
	if fine:
		_fine_rows.append(row)
		row.hide()
	else:
		_basic_rows.append(row)
	return row


func _choice(row: HBoxContainer, key: String, width: float) -> void:
	var button := _button("", Vector2(width, 72))
	_values[key] = button
	row.add_child(button)
	button.pressed.connect(func() -> void:
		if video_node:
			video_node.set_tuning(key, (int(video_node.get_tuning(key)) + 1) % OPTIONS[key].size())
	)


func _stepper(row: HBoxContainer, key: String, title: String, step: float, limit: float) -> void:
	var box := HBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(box)
	_steppers[key] = box
	box.add_child(_label(title, 25, MUTED))
	var minus := _button("−")
	var plus := _button("+")
	var value := _button("", Vector2(104, 72))
	value.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_values[key] = value
	_step_buttons[key] = [minus, value, plus]
	box.add_child(minus)
	box.add_child(value)
	box.add_child(plus)
	var lower: float = 90.0 if key == "fov" else -limit
	minus.pressed.connect(_step_tuning.bind(key, -step, lower, limit))
	plus.pressed.connect(_step_tuning.bind(key, step, lower, limit))
	value.pressed.connect(func() -> void:
		if video_node:
			video_node.set_tuning(key, float(VideoNode.DEFAULT_TUNING[key]))
	)


func _step_tuning(key: String, step: float, lower: float, upper: float) -> void:
	if video_node:
		video_node.set_tuning(key, clampf(video_node.get_tuning(key) + step, lower, upper))


func _toggle_adjustments() -> void:
	for row: Control in _basic_rows:
		row.visible = not _adjust.button_pressed
	for row: Control in _fine_rows:
		row.visible = _adjust.button_pressed
	_adjust.text = "Back to format" if _adjust.button_pressed else "Lens & alignment"


func _remember_display() -> void:
	video_node.remember_display()
	_save_settings()


func _forget_display() -> void:
	video_node.display_profiles.erase(video_node.current_path)
	_save_settings()
	video_node.rerun_auto_detect()


func _build_pages(parent: VBoxContainer) -> void:
	var content_panel := PanelContainer.new()
	content_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	parent.add_child(content_panel)
	var content_margin := MarginContainer.new()
	content_margin.add_theme_constant_override("margin_left", 26)
	content_margin.add_theme_constant_override("margin_right", 26)
	content_margin.add_theme_constant_override("margin_top", 18)
	content_margin.add_theme_constant_override("margin_bottom", 18)
	content_panel.add_child(content_margin)
	var content := Control.new()
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	content_margin.add_child(content)

	# Playback page.
	var playback := _page()
	content.add_child(playback)
	_playback_status = _label("Open media to begin.", 30)
	_playback_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	playback.add_child(_playback_status)
	var playback_row := HBoxContainer.new()
	playback_row.add_theme_constant_override("separation", 14)
	playback.add_child(playback_row)
	_loop_button = _button("Loop: On", Vector2(220, 72), true)
	_loop_button.pressed.connect(_on_loop_pressed)
	playback_row.add_child(_loop_button)
	_autopause_button = _button("Pause when headset removed: On", Vector2(460, 72), true)
	_autopause_button.pressed.connect(_on_autopause_pressed)
	playback_row.add_child(_autopause_button)
	_media_info = _label("", 24, MUTED)
	_media_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	playback.add_child(_media_info)
	var playback_spacer := Control.new()
	playback_spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	playback.add_child(playback_spacer)

	# Home page.
	var home_page := _page()
	content.add_child(home_page)
	home_page.add_child(_label("Choose a seat. Playback continues while the room changes.", 28, MUTED))
	var seats := HBoxContainer.new()
	seats.add_theme_constant_override("separation", 16)
	home_page.add_child(seats)
	var seat_group := ButtonGroup.new()
	for i in ROOM_LABELS.size():
		var seat := _button(ROOM_LABELS[i], Vector2(240, 132), true)
		seat.icon = ROOM_ICONS[i]
		seat.expand_icon = true
		seat.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		seat.button_group = seat_group
		seat.pressed.connect(_on_seat_pressed.bind(i))
		seats.add_child(seat)
		_seat_buttons.append(seat)
	_home_status = _label("", 26, MUTED)
	home_page.add_child(_home_status)
	var home_actions := HBoxContainer.new()
	home_actions.add_theme_constant_override("separation", 14)
	home_page.add_child(home_actions)
	var recenter_home := _button("Recenter Home", Vector2(260, 72))
	recenter_home.pressed.connect(func() -> void: recenter_home_requested.emit())
	home_actions.add_child(recenter_home)
	var recenter_menu := _button("Recenter Menu", Vector2(260, 72))
	recenter_menu.pressed.connect(func() -> void: recenter_menu_requested.emit())
	home_actions.add_child(recenter_menu)
	var home_spacer := Control.new()
	home_spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	home_page.add_child(home_spacer)

	# Display page.
	var display := _page()
	content.add_child(display)
	var auto_row := HBoxContainer.new()
	auto_row.add_theme_constant_override("separation", 14)
	display.add_child(auto_row)
	_auto_button = _button("Auto-detect format", Vector2(280, 72))
	_auto_button.pressed.connect(_on_auto_pressed)
	auto_row.add_child(_auto_button)
	_remember = _button("Save for file", Vector2(218, 72))
	_remember.pressed.connect(_remember_display)
	auto_row.add_child(_remember)
	_forget = _button("Forget", Vector2(144, 72))
	_forget.pressed.connect(_forget_display)
	auto_row.add_child(_forget)
	_adjust = _button("Lens & alignment", Vector2(288, 72), true)
	_adjust.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_adjust.pressed.connect(_toggle_adjustments)
	auto_row.add_child(_adjust)
	_level_camera = _button("Level horizon", Vector2(260, 72), true)
	_level_camera.toggled.connect(func(enabled: bool) -> void:
		if video_node:
			video_node.set_level_horizon(enabled))
	auto_row.add_child(_level_camera)
	_level_camera.hide()
	var projection_row := _display_row(display, false)
	var proj_group := ButtonGroup.new()
	for i in PROJECTION_LABELS.size():
		var button := _button(PROJECTION_LABELS[i], Vector2(80, 72), true)
		button.add_theme_font_size_override("font_size", 25)
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.button_group = proj_group
		button.pressed.connect(_on_projection_pressed.bind(i))
		projection_row.add_child(button)
		_projection_buttons.append(button)
	var stereo_row := _display_row(display, false)
	var stereo_group := ButtonGroup.new()
	for i in STEREO_LABELS.size():
		var button := _button(STEREO_LABELS[i], Vector2(128, 72), true)
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.button_group = stereo_group
		button.pressed.connect(_on_stereo_pressed.bind(i))
		stereo_row.add_child(button)
		_stereo_buttons.append(button)
	_swap_button = _button("Swap eyes", Vector2(200, 72), true)
	_swap_button.pressed.connect(_on_swap_pressed)
	stereo_row.add_child(_swap_button)
	_choice(stereo_row, "half_resolution", 132)
	_choice(stereo_row, "aspect", 212)
	_choice(stereo_row, "cube_layout", 280)
	var zoom_row := _display_row(display, false)
	_zoom_out_button = _button("− Zoom", Vector2(160, 72))
	_zoom_out_button.pressed.connect(func() -> void: if video_node: video_node.zoom_out())
	zoom_row.add_child(_zoom_out_button)
	_zoom_label = _label("100%", 28)
	_zoom_label.custom_minimum_size = Vector2(110, 0)
	_zoom_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	zoom_row.add_child(_zoom_label)
	_zoom_in_button = _button("Zoom +", Vector2(160, 72))
	_zoom_in_button.pressed.connect(func() -> void: if video_node: video_node.zoom_in())
	zoom_row.add_child(_zoom_in_button)
	_zoom_reset_button = _button("Reset", Vector2(140, 72))
	_zoom_reset_button.pressed.connect(func() -> void: if video_node: video_node.reset_zoom())
	zoom_row.add_child(_zoom_reset_button)
	_recenter_view_button = _button("Recenter View", Vector2(220, 72))
	_recenter_view_button.pressed.connect(func() -> void: if video_node: video_node.recenter_view())
	zoom_row.add_child(_recenter_view_button)
	_stepper(zoom_row, "fov", "FOV", 5.0, 360.0)
	var optics := _display_row(display, true)
	_choice(optics, "lens_model", 230)
	_stepper(optics, "lens", "Radial correction", 0.025, 0.5)
	optics.add_child(_label("Tap a value to reset", 23, MUTED))
	var center := _display_row(display, true)
	_stepper(center, "offset_x", "Center X", 0.005, 0.25)
	_stepper(center, "offset_y", "Center Y", 0.005, 0.25)
	var alignment := _display_row(display, true)
	_stepper(alignment, "convergence", "Eye shift X", 0.001, 0.1)
	_stepper(alignment, "vertical", "Eye shift Y", 0.001, 0.1)

	# Audio page.
	var audio := _page()
	content.add_child(audio)
	audio.add_child(_label("Volume is a bounded 0–100% level; 100% is 0 dB.", 26, MUTED))
	var audio_row := HBoxContainer.new()
	audio_row.add_theme_constant_override("separation", 16)
	audio.add_child(audio_row)
	_mute_button = _button("Mute", Vector2(180, 72), true)
	_mute_button.pressed.connect(_on_mute_pressed)
	audio_row.add_child(_mute_button)
	_volume_slider = HSlider.new()
	_volume_slider.min_value = 0.0
	_volume_slider.max_value = 100.0
	_volume_slider.step = 5.0
	_volume_slider.value = 100.0
	_volume_slider.custom_minimum_size = Vector2(420, 72)
	_volume_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_volume_slider.value_changed.connect(_on_volume_slider_changed)
	_volume_slider.drag_started.connect(func() -> void: _volume_dragging = true)
	_volume_slider.drag_ended.connect(_on_volume_drag_ended)
	audio_row.add_child(_volume_slider)
	_volume_percent_label = _label("100%", 34, GOLD)
	_volume_percent_label.custom_minimum_size = Vector2(130, 0)
	_volume_percent_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	audio_row.add_child(_volume_percent_label)
	_volume_db_label = _label("0.0 dB", 26, MUTED)
	_volume_db_label.custom_minimum_size = Vector2(150, 0)
	_volume_db_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	audio_row.add_child(_volume_db_label)
	_audio_info = _label("", 24, MUTED)
	audio.add_child(_audio_info)
	var audio_spacer := Control.new()
	audio_spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	audio.add_child(audio_spacer)

	# Files page.
	var files := _page()
	content.add_child(files)
	_build_files_page(files)

	_show_tab(0)


func _build_files_page(page: VBoxContainer) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 14)
	row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	page.add_child(row)

	_browser_row = row
	_camera_available = CameraImport.executable() != ""
	if _camera_available:
		_camera_import = CameraImport.new()
		page.add_child(_camera_import)
		_camera_import.hide()
		_camera_import.dismissed.connect(_close_import)
		_camera_import.choose_folder.connect(_choose_import_folder)
		_camera_import.open_output.connect(_play_import)

	var side_scroll := ScrollContainer.new()
	side_scroll.custom_minimum_size = Vector2(292, 0)
	side_scroll.follow_focus = true
	side_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	row.add_child(side_scroll)
	var side := VBoxContainer.new()
	side.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	side.add_theme_constant_override("separation", 8)
	side_scroll.add_child(side)
	if CoreBridge.is_web():
		_pick_button = _button("Add file", Vector2(220, 72))
		_pick_button.pressed.connect(_pick_web_file)
		side.add_child(_pick_button)
	var favorites := _button("Favorites", Vector2(220, 72))
	favorites.add_theme_font_size_override("font_size", 24)
	favorites.pressed.connect(_show_favorites)
	side.add_child(favorites)
	var history := _button("History", Vector2(220, 72))
	history.add_theme_font_size_override("font_size", 24)
	history.pressed.connect(_show_history)
	side.add_child(history)
	_location_box = VBoxContainer.new()
	_location_box.add_theme_constant_override("separation", 8)
	side.add_child(_location_box)
	if CoreBridge.is_web():
		DirAccess.make_dir_recursive_absolute(WEB_MEDIA)
		_set_locations([{"label": "This session", "path": WEB_MEDIA}])

	var main := VBoxContainer.new()
	main.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	main.size_flags_vertical = Control.SIZE_EXPAND_FILL
	main.add_theme_constant_override("separation", 10)
	row.add_child(main)
	var crumb_row := HBoxContainer.new()
	crumb_row.add_theme_constant_override("separation", 10)
	main.add_child(crumb_row)
	_up_button = _button("Up", Vector2(90, 72))
	_up_button.visible = not CoreBridge.is_web()
	_up_button.pressed.connect(_on_up_pressed)
	crumb_row.add_child(_up_button)
	_breadcrumb_label = _label("Home", 26, MUTED)
	_breadcrumb_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_breadcrumb_label.clip_text = true
	_breadcrumb_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	crumb_row.add_child(_breadcrumb_label)
	_show_hidden_button = _button("Show hidden: Off", Vector2(248, 72), true)
	_show_hidden_button.add_theme_font_size_override("font_size", 24)
	_show_hidden_button.toggled.connect(_on_show_hidden_toggled)
	crumb_row.add_child(_show_hidden_button)
	_clear_history_button = _button("Clear history", Vector2(190, 72))
	_clear_history_button.add_theme_font_size_override("font_size", 24)
	_clear_history_button.pressed.connect(func() -> void: _clear_history_dialog.popup_centered(Vector2i(680, 260)))
	_clear_history_button.visible = false
	crumb_row.add_child(_clear_history_button)
	if OS.get_name() in ["Windows", "macOS", "Linux"]:
		var refresh := _button("Refresh", Vector2(140, 72))
		refresh.add_theme_font_size_override("font_size", 24)
		refresh.pressed.connect(_refresh_browser)
		crumb_row.add_child(refresh)

	_file_scroll = ScrollContainer.new()
	_file_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_file_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	main.add_child(_file_scroll)
	_file_list_box = VBoxContainer.new()
	_file_list_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_file_list_box.add_theme_constant_override("separation", 8)
	_file_scroll.add_child(_file_list_box)

	var action_row := HBoxContainer.new()
	action_row.add_theme_constant_override("separation", 12)
	main.add_child(action_row)
	_selected_label = _label("Select a media file", 24, MUTED)
	_selected_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_selected_label.clip_text = true
	_selected_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	action_row.add_child(_selected_label)
	_favorite_button = _button("Favorite", Vector2(180, 72))
	_favorite_button.add_theme_font_size_override("font_size", 24)
	_favorite_button.pressed.connect(_toggle_favorite)
	action_row.add_child(_favorite_button)
	_open_button = _button("Open", Vector2(140, 72))
	_open_button.disabled = true
	_open_button.pressed.connect(_on_open_pressed)
	_export_camera = _button("Export to MP4", Vector2(200, 72))
	_export_camera.add_theme_font_size_override("font_size", 24)
	_export_camera.pressed.connect(_on_export_pressed)
	action_row.add_child(_export_camera)
	_export_camera.hide()
	action_row.add_child(_open_button)
	if _camera_available:
		_choose_destination = _button("Save here", Vector2(170, 72))
		_cancel_destination = _button("Cancel", Vector2(140, 72))
		action_row.add_child(_choose_destination)
		action_row.add_child(_cancel_destination)
		_choose_destination.hide()
		_cancel_destination.hide()
		_choose_destination.pressed.connect(_finish_import_folder.bind(true))
		_cancel_destination.pressed.connect(_finish_import_folder.bind(false))
	_browser_error = _label("", 24, DANGER)
	_browser_error.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	main.add_child(_browser_error)


func _build_footer(parent: VBoxContainer) -> void:
	var panel := PanelContainer.new()
	_footer_panel = panel
	parent.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	panel.add_child(box)
	var transport := HBoxContainer.new()
	transport.add_theme_constant_override("separation", 10)
	box.add_child(transport)
	_prev_button = _button("⏮ Prev", Vector2(150, 72))
	_prev_button.pressed.connect(func() -> void: if video_node: video_node.load_prev_file())
	transport.add_child(_prev_button)
	_skip_back_button = _button("−30 s", Vector2(140, 72))
	_skip_back_button.button_down.connect(_on_skip_back_down)
	_skip_back_button.button_up.connect(_on_skip_back_up)
	transport.add_child(_skip_back_button)
	_play_button = _button("Play", Vector2(180, 76))
	_play_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_play_button.add_theme_stylebox_override("normal", _style(Color("d9b47e"), 16, GOLD))
	_play_button.add_theme_stylebox_override("hover", _style(GOLD, 16, GOLD))
	_play_button.add_theme_color_override("font_color", INK)
	_play_button.add_theme_color_override("font_hover_color", INK)
	_play_button.add_theme_color_override("font_focus_color", INK)
	_play_button.pressed.connect(_on_play_pressed)
	transport.add_child(_play_button)
	_skip_forward_button = _button("+30 s", Vector2(140, 72))
	_skip_forward_button.button_down.connect(_on_skip_forward_down)
	_skip_forward_button.button_up.connect(_on_skip_forward_up)
	transport.add_child(_skip_forward_button)
	_next_button = _button("Next ⏭", Vector2(150, 72))
	_next_button.pressed.connect(func() -> void: if video_node: video_node.load_next_file())
	transport.add_child(_next_button)

	var scrub_row := HBoxContainer.new()
	scrub_row.add_theme_constant_override("separation", 14)
	box.add_child(scrub_row)
	_elapsed_label = _label("0:00", 28)
	_elapsed_label.custom_minimum_size = Vector2(120, 0)
	scrub_row.add_child(_elapsed_label)
	_scrub_slider = HSlider.new()
	_scrub_slider.min_value = 0.0
	_scrub_slider.max_value = 1000.0
	_scrub_slider.step = 0.1
	_scrub_slider.custom_minimum_size = Vector2(300, 64)
	_scrub_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scrub_slider.value_changed.connect(_on_scrub_value_changed)
	_scrub_slider.drag_started.connect(_on_scrub_drag_started)
	_scrub_slider.drag_ended.connect(_on_scrub_drag_ended)
	scrub_row.add_child(_scrub_slider)
	_duration_label = _label("0:00", 28)
	_duration_label.custom_minimum_size = Vector2(120, 0)
	_duration_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	scrub_row.add_child(_duration_label)
	_hint_label = _label("Trigger Select · Grip Switch Hand · B Back", 22, MUTED)
	box.add_child(_hint_label)


func _set_locations(locations: Array) -> void:
	for child: Node in _location_box.get_children():
		_location_box.remove_child(child)
		child.queue_free()
	var seen: Dictionary[String, bool] = {}
	var groups: Dictionary[String, Array] = {"Network": [], "Folders": [], "Shortcuts": [], "Drives": []}
	for entry: Dictionary in locations:
		var path: String = str(entry["path"])
		if OS.get_name() == "Windows":
			path = path.replace("\\", "/")
		if not path.is_absolute_path() or "://" in path:
			continue
		path = path.simplify_path()
		var key := _path_key(path)
		if seen.has(key):
			continue
		seen[key] = true
		var label: String = str(entry["label"]).strip_edges()
		if label == "":
			label = path.get_file() if path.get_file() != "" else path
		var group: String = str(entry.get("group", "Folders"))
		groups[group].append({"path": path, "label": label})
	for group: String in groups:
		if groups[group].is_empty():
			continue
		if not CoreBridge.is_web():
			_location_box.add_child(_label(group, 22, GOLD))
		for entry: Dictionary in groups[group]:
			var button := _button(entry["label"], Vector2(220, 72))
			button.add_theme_font_size_override("font_size", 24)
			button.alignment = HORIZONTAL_ALIGNMENT_LEFT
			button.clip_text = true
			button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			button.tooltip_text = entry["path"]
			button.pressed.connect(_open_directory.bind(entry["path"]))
			_location_box.add_child(button)


func _refresh_locations() -> void:
	if CoreBridge.is_web() or _locations != null:
		return
	_locations = BrowserScan.new()
	_locations.kind = BrowserScan.Kind.LOCATIONS
	_start_scan(_locations, _locations.discover.bind(_media_core))


func _refresh_browser() -> void:
	_refresh_locations()
	match _browser_kind:
		BrowserScan.Kind.HISTORY:
			_show_history()
		BrowserScan.Kind.FAVORITES:
			_show_favorites()
		_:
			_open_directory(_browser_dir)


func _show_tab(index: int) -> void:
	_active_tab = clampi(index, 0, _pages.size() - 1)
	for i: int in _pages.size():
		_pages[i].visible = i == _active_tab
	for i: int in _tab_buttons.size():
		_tab_buttons[i].set_pressed_no_signal(i == _active_tab)
	if _footer_panel != null:
		_footer_panel.visible = _active_tab != 4
	if _active_tab != 4:
		return
	_refresh_locations()
	if _listing != null or _browser_kind != BrowserScan.Kind.FOLDER or _browser_dir != "":
		return
	if CoreBridge.is_web():
		_open_directory(WEB_MEDIA)
		return
	var start := _last_folder if _last_folder != "" else OS.get_system_dir(OS.SYSTEM_DIR_MOVIES)
	if start != "":
		_open_directory(start)
	else:
		_show_history()


func back() -> bool:
	if _picker_notice != null and _picker_notice.visible:
		return true
	if _clear_history_dialog.visible:
		_clear_history_dialog.hide()
		return true
	if _exit_dialog != null and _exit_dialog.visible:
		_exit_dialog.hide()
		return true
	if _active_tab != 0:
		_show_tab(0)
		return true
	close_requested.emit()
	return false


func select_seat(index: int) -> void:
	seat_selected.emit(index)


func open_files_tab() -> void:
	_show_tab(4)


func is_dialog_open() -> bool:
	return _exit_dialog.visible or _clear_history_dialog.visible or (_picker_notice != null and _picker_notice.visible)


func set_input_hint(text: String) -> void:
	if _hint_label != null:
		_hint_label.text = text


# ---------------------------------------------------------------------------
# Settings and recents (I/O lives here; schema/serialization live in C++).

func _load_settings() -> void:
	if _settings_loaded or _media_core == null:
		return
	_settings_loaded = true
	var defaults: Dictionary = _media_core.default_settings()
	var settings: Dictionary = defaults
	if not CoreBridge.is_web() and settings_path != "" and FileAccess.file_exists(settings_path):
		var file := FileAccess.open(settings_path, FileAccess.READ)
		if file != null:
			var parsed: Dictionary = _media_core.parse_settings(file.get_as_text())
			if bool(parsed.get("valid", false)):
				settings = parsed
	_recents = PackedStringArray(settings.get("recents", PackedStringArray()))
	_favorite_folders = PackedStringArray(settings.get("favorite_folders", PackedStringArray()))
	_favorite_media = PackedStringArray(settings.get("favorite_media", PackedStringArray()))
	_last_folder = str(settings.get("last_folder", ""))
	if video_node != null:
		video_node.display_profiles = settings.get("display_profiles", {})
		video_node.is_loop = bool(settings.get("loop", true))
		video_node.set_loop(video_node.is_loop)
		video_node.set_volume_percent(float(settings.get("volume_percent", 100.0)))
		video_node.set_mute(bool(settings.get("muted", false)))
		video_node.core.set_auto_pause_on_presence_loss(bool(settings.get("auto_pause_on_presence_loss", true)))
		video_node._drain_core_commands()


func _save_settings() -> void:
	if CoreBridge.is_web() or settings_path == "":
		return
	if _media_core == null or video_node == null:
		return
	var snap: Dictionary = video_node.core.get_snapshot()
	var settings: Dictionary = _media_core.default_settings()
	settings["version"] = 1
	settings["volume_percent"] = float(snap.get("volume_percent", 100.0))
	settings["muted"] = bool(snap.get("muted", false))
	settings["loop"] = bool(snap.get("loop", true))
	settings["auto_pause_on_presence_loss"] = bool(snap.get("auto_pause_on_presence_loss", true))
	settings["last_folder"] = _last_folder
	settings["recents"] = _recents
	settings["favorite_folders"] = _favorite_folders
	settings["favorite_media"] = _favorite_media
	settings["display_profiles"] = video_node.display_profiles
	var file := FileAccess.open(settings_path, FileAccess.WRITE)
	if file != null:
		file.store_string(_media_core.serialize_settings(settings))
		file.close()
	else:
		_browser_error.text = "Could not save changes to player settings."


# ---------------------------------------------------------------------------
# Actions.

func _on_play_pressed() -> void:
	if video_node != null:
		video_node.toggle_pause()


func _on_skip_back_down() -> void:
	if video_node != null:
		video_node.press_seek(-1)


func _on_skip_back_up() -> void:
	if video_node != null:
		video_node.release_seek()


func _on_skip_forward_down() -> void:
	if video_node != null:
		video_node.press_seek(1)


func _on_skip_forward_up() -> void:
	if video_node != null:
		video_node.release_seek()


func _on_scrub_drag_started() -> void:
	_scrubbing = true
	if video_node != null:
		video_node.begin_scrub_interaction()


func _on_scrub_value_changed(value: float) -> void:
	if _updating or _scrub_slider == null or video_node == null:
		return
	if _scrubbing:
		video_node.scrub_to(value)
	else:
		video_node.scrub_to(value)
		video_node.end_scrub_interaction()


func _on_scrub_drag_ended(_value_changed: bool) -> void:
	_scrubbing = false
	if video_node != null:
		video_node.end_scrub_interaction()


func _on_volume_slider_changed(value: float) -> void:
	if _updating or video_node == null:
		return
	video_node.set_volume_percent(value)
	_save_settings()


func _on_volume_drag_ended(_value_changed: bool) -> void:
	_volume_dragging = false


func _on_mute_pressed() -> void:
	if video_node == null:
		return
	video_node.toggle_mute()
	_save_settings()


func _on_loop_pressed() -> void:
	if video_node == null or _updating:
		return
	video_node.set_loop(_loop_button.button_pressed)
	_save_settings()


func _on_autopause_pressed() -> void:
	if video_node == null or _updating:
		return
	video_node.core.set_auto_pause_on_presence_loss(_autopause_button.button_pressed)
	video_node._drain_core_commands()
	_save_settings()


func _on_seat_pressed(index: int) -> void:
	seat_selected.emit(index)


func _on_auto_pressed() -> void:
	if video_node != null:
		video_node.rerun_auto_detect()


func _on_projection_pressed(index: int) -> void:
	if _updating or video_node == null:
		return
	video_node.set_projection(index)


func _on_stereo_pressed(index: int) -> void:
	if _updating or video_node == null:
		return
	if index == 0:
		video_node.set_stereo_manual(false, video_node.get_stereo_layout())
	else:
		video_node.set_stereo_manual(true, index - 1)


func _on_swap_pressed() -> void:
	if video_node != null and not _updating:
		video_node.set_swap_eyes(_swap_button.button_pressed)


# ---------------------------------------------------------------------------
# Files browser.

func _pick_web_file() -> void:
	var js: Object = Engine.get_singleton("JavaScriptBridge")
	var bridge: Variant = js.call("get_interface", "VRPlayerBridge")
	if bridge == null:
		_browser_error.text = "Media controls unavailable. Reload this page."
		return
	var caps := _media_core.get_capabilities(_preset())
	var extensions := PackedStringArray(caps["image_exts"])
	extensions.append_array(PackedStringArray(caps["video_exts"]))
	extensions.append_array(PackedStringArray(caps["camera_exts"]))
	_pick_callback = js.call("create_callback", _receive_web_file)
	_pick_button.disabled = true
	_browser_error.text = ""
	if _exit_button.visible:
		_picker_notice.show()
		# Submit the notice before a modal OS dialog can suspend XR frames.
		await RenderingServer.frame_post_draw
		await get_tree().process_frame
		if not _picker_notice.visible:
			_pick_button.disabled = false
			return
	bridge.pickFile("." + ",.".join(extensions), _pick_callback, _picker_notice.visible)


func _receive_web_file(args: Array) -> void:
	if _picker_notice.visible:
		_picker_notice.hide()
	match str(args[0]):
		"open", "local":
			var filename := str(args[1]).get_file().validate_filename()
			var local_video: bool = str(args[0]) == "local"
			_import_size = 1 if local_video else int(args[2])
			if _media_core.classify_path(filename, _preset()) == 0 or _import_size <= 0:
				_pick_button.disabled = false
				_browser_error.text = "Choose a supported video, image, X4 INSV or MAX .360. See Help."
				return
			_import_path = WEB_MEDIA.path_join(filename)
			var suffix := 1
			while FileAccess.file_exists(_import_path):
				_import_path = WEB_MEDIA.path_join("%s (%d).%s" % [filename.get_basename(), suffix, filename.get_extension()])
				suffix += 1
			_import_file = FileAccess.open(_import_path, FileAccess.WRITE)
			if local_video:
				# A tiny marker keeps the session listing and playlist in sync.
				# The multi-GB File itself never enters Godot's filesystem.
				_pick_button.disabled = false
				if _import_file == null:
					_import_path = ""
					_browser_error.text = "Unable to add this recording."
					return
				_import_file.store_8(1)
				_import_file.close()
				_import_file = null
				var bridge: Variant = Engine.get_singleton("JavaScriptBridge").call("get_interface", "VRPlayerBridge")
				bridge.retainFile(_import_path, args[2])
				_open_directory(WEB_MEDIA)
				_selected_path = _import_path
				_import_path = ""
				_on_open_pressed()
				return
			_selected_label.text = "Reading local file…"
			return
		"data":
			if _import_file != null:
				var js: Object = Engine.get_singleton("JavaScriptBridge")
				var bytes: PackedByteArray = js.call("js_buffer_to_packed_byte_array", args[1])
				_import_file.store_buffer(bytes)
			return
		"unsupported":
			_browser_error.text = "Unsupported or empty file. See Help for video formats."
		"blocked":
			_browser_error.text = "The browser blocked the file picker. Try Add file again."
	_pick_button.disabled = false
	if _import_path.is_empty():
		return
	var complete := str(args[0]) == "complete" and _import_file != null and _import_file.get_position() == _import_size
	if _import_file != null:
		_import_file.close()
		_import_file = null
	var path := _import_path
	_import_path = ""
	if not complete:
		DirAccess.remove_absolute(path)
		_browser_error.text = "Could not read the local file."
		return
	_open_directory(WEB_MEDIA)
	_selected_path = path
	_on_open_pressed()


func _parent_folder(path: String) -> String:
	if path.is_empty():
		return ""
	# A UNC host without a share is not a browsable filesystem directory.
	if path.begins_with("//") and path.trim_prefix("//").count("/") < 2:
		return ""
	var parent := path.get_base_dir().simplify_path()
	return "" if parent == path else parent


func _on_up_pressed() -> void:
	var parent := _parent_folder(_browser_dir)
	if parent != "":
		_open_directory(parent)


func _start_scan(scan: BrowserScan, work: Callable) -> void:
	if CoreBridge.is_web():
		work.call()
		_finish_scan(scan)
		return
	scan.task_id = WorkerThreadPool.add_task(work)
	_scans.append(scan)


func _poll_scans() -> void:
	for i: int in range(_scans.size() - 1, -1, -1):
		var scan := _scans[i]
		if WorkerThreadPool.is_task_completed(scan.task_id):
			WorkerThreadPool.wait_for_task_completion(scan.task_id)
			_scans.remove_at(i)
			_finish_scan(scan)


func _exit_tree() -> void:
	for scan: BrowserScan in _scans:
		scan.cancel()
	for scan: BrowserScan in _scans:
		WorkerThreadPool.wait_for_task_completion(scan.task_id)
	_scans.clear()


func _on_show_hidden_toggled(enabled: bool) -> void:
	_show_hidden_button.text = "Show hidden: On" if enabled else "Show hidden: Off"
	_open_directory(_browser_dir)


func _open_directory(path: String) -> void:
	_begin_listing(BrowserScan.Kind.FOLDER, path)
	var preset: String = "desktop_camera" if _camera_available else _preset()
	_start_scan(_listing, _listing.list_folder.bind(_media_core, preset, _show_hidden_button.button_pressed))


func _show_history() -> void:
	_begin_listing(BrowserScan.Kind.HISTORY)
	_start_scan(_listing, _listing.list_recents.bind(_media_core, _recents.duplicate()))


func _record_history() -> void:
	var path := video_node.current_path
	if path == "":
		return
	_recents = _media_core.add_recent(_recents, path, 64)
	_last_folder = path.get_base_dir().simplify_path()
	_save_settings()
	if _browser_kind == BrowserScan.Kind.HISTORY and _camera_request.is_empty():
		_show_history()


func _clear_history() -> void:
	_recents.clear()
	_last_folder = ""
	_show_history()
	_save_settings()


func _show_favorites() -> void:
	_begin_listing(BrowserScan.Kind.FAVORITES)
	# Keep offline paths removable without contacting any network devices.
	for folder: String in _favorite_folders:
		var name := folder.get_file() if folder.get_file() != "" else folder
		_listing.entries.append({"name": name, "path": folder, "is_dir": true})
	for path: String in _favorite_media:
		_listing.entries.append({"name": path.get_file(), "path": path, "is_dir": false})
	_finish_scan(_listing)


func _path_key(path: String) -> String:
	return path.to_lower() if OS.get_name() == "Windows" else path


func _favorite_index(saved: PackedStringArray, path: String) -> int:
	var key := _path_key(path)
	for i: int in saved.size():
		if _path_key(saved[i]) == key:
			return i
	return -1


func _update_favorite_button() -> void:
	var folder := _selected_folder or _selected_path == ""
	var path := _browser_dir if _selected_path == "" else _selected_path
	var saved := _favorite_folders if folder else _favorite_media
	_favorite_button.disabled = path == "" or _listing != null or (folder and CoreBridge.is_web())
	_favorite_button.text = "Unfavorite" if _favorite_index(saved, path) >= 0 else "Favorite"
	if _selected_path == "" and path != "" and not CoreBridge.is_web():
		_favorite_button.text += " folder"


func _toggle_favorite() -> void:
	if _favorite_button.disabled:
		return
	var folder := _selected_folder or _selected_path == ""
	var path := _browser_dir if _selected_path == "" else _selected_path
	var saved := _favorite_folders if folder else _favorite_media
	var index := _favorite_index(saved, path)
	if index >= 0:
		saved.remove_at(index)
	else:
		saved.append(path)
	if _browser_kind == BrowserScan.Kind.FAVORITES:
		_show_favorites()
	else:
		_update_favorite_button()
	_save_settings()


func _begin_listing(kind: BrowserScan.Kind, path: String = "") -> void:
	_cancel_camera_request()
	if _listing != null:
		_listing.cancel()
	_listing = BrowserScan.new()
	_listing.path = path
	if _choosing_destination:
		_choose_destination.disabled = true
	_listing.kind = kind
	_browser_kind = kind
	_browser_dir = path
	_breadcrumb_label.text = "This session" if CoreBridge.is_web() else path
	if kind == BrowserScan.Kind.HISTORY:
		_breadcrumb_label.text = "History"
	elif kind == BrowserScan.Kind.FAVORITES:
		_breadcrumb_label.text = "Favorites"
	_show_hidden_button.visible = kind == BrowserScan.Kind.FOLDER
	_clear_history_button.visible = kind == BrowserScan.Kind.HISTORY
	_clear_history_button.disabled = _recents.is_empty() and _last_folder == ""
	_breadcrumb_label.tooltip_text = _breadcrumb_label.text
	_up_button.disabled = _parent_folder(path) == ""
	_browser_error.text = ""
	_selected_path = ""
	_selected_folder = false
	_update_favorite_button()
	_selected_label.tooltip_text = ""
	_selected_label.text = "Loading…"
	_open_button.disabled = true
	_open_button.text = "Open"
	_export_camera.hide()
	_browser_entries.clear()
	_clear_file_list()


func _finish_scan(scan: BrowserScan) -> void:
	if scan == _locations:
		_locations = null
		_set_locations(scan.entries)
		return
	# A slow network request can finish after the user has navigated away.
	if scan != _listing:
		return
	_listing = null
	_selected_label.text = "Select a folder or file"
	if scan.kind == BrowserScan.Kind.FOLDER:
		if not scan.readable:
			_browser_error.text = "Cannot read this folder. Check access or reconnect the drive and try again."
			return
		if _choosing_destination:
			_choose_destination.disabled = false
		else:
			_last_folder = scan.path
	_update_favorite_button()
	var max_rows := 300 if scan.kind == BrowserScan.Kind.FOLDER else scan.entries.size()
	for i: int in mini(scan.entries.size(), max_rows):
		if not _choosing_destination or bool(scan.entries[i].get("is_dir", false)):
			_browser_entries.append(scan.entries[i])
	if _browser_entries.is_empty():
		if _choosing_destination:
			_selected_label.text = "Choose a destination folder"
		elif scan.kind == BrowserScan.Kind.HISTORY:
			_selected_label.text = "No history yet." if _recents.is_empty() else "Recent media is currently unavailable."
		elif scan.kind == BrowserScan.Kind.FAVORITES:
			_selected_label.text = "Select an item and choose Favorite."
		elif CoreBridge.is_web():
			_selected_label.text = "Add a local video or image."
		else:
			_browser_error.text = "No playable media or subfolders in this folder."
		return
	_render_browser_entries()
	if scan.entries.size() > max_rows:
		_selected_label.text = "Showing the first %d entries" % max_rows


func _clear_file_list() -> void:
	for child in _file_list_box.get_children():
		child.queue_free()


func _render_browser_entries() -> void:
	_clear_file_list()
	var selection := ButtonGroup.new()
	for entry: Dictionary in _browser_entries:
		var button := _button("", Vector2(200, 72), true)
		button.button_group = selection
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.clip_text = true
		button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		var is_dir: bool = bool(entry.get("is_dir", false))
		button.text = ("Folder  " if is_dir else "") + str(entry.get("name", ""))
		button.tooltip_text = str(entry["path"])
		if _browser_kind != BrowserScan.Kind.FOLDER:
			button.text += "   ·   " + button.tooltip_text.get_base_dir()
		button.add_theme_font_size_override("font_size", 26)
		button.pressed.connect(_on_browser_entry_pressed.bind(entry))
		button.gui_input.connect(_on_browser_entry_gui_input.bind(entry, button))
		_file_list_box.add_child(button)
	_scroll_to_top.call_deferred()


func _scroll_to_top() -> void:
	if _file_scroll != null:
		_file_scroll.scroll_vertical = 0


func _on_browser_entry_pressed(entry: Dictionary) -> void:
	_cancel_camera_request()
	_browser_error.text = ""
	_selected_folder = bool(entry.get("is_dir", false))
	_selected_path = str(entry["path"])
	_selected_label.text = ("Folder: " if _selected_folder else "Selected: ") + str(entry["name"])
	_selected_label.tooltip_text = _selected_path
	_open_button.disabled = false
	var camera: bool = not _selected_folder and _is_camera(_selected_path)
	var direct: bool = _preset() in ["direct_camera", "web_camera"]
	_export_camera.visible = camera and direct and _camera_available
	_open_button.text = "Export to MP4" if camera and not direct else "Open"
	_update_favorite_button()


func _on_browser_entry_gui_input(event: InputEvent, entry: Dictionary, button: Button) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed and event.double_click:
		button.button_pressed = true
		_on_browser_entry_pressed(entry)
		_on_open_pressed()


func _choose_import_folder() -> void:
	_choosing_destination = true
	_camera_import.hide()
	_browser_row.show()
	_favorite_button.hide()
	_choose_destination.show()
	_cancel_destination.show()
	_open_directory(_camera_import._folder)


func _finish_import_folder(save: bool) -> void:
	if save:
		_camera_import.set_folder(_browser_dir)
	_choosing_destination = false
	_favorite_button.show()
	_choose_destination.hide()
	_cancel_destination.hide()
	_browser_row.hide()
	_camera_import.show()


func _close_import() -> void:
	_camera_import.hide()
	_browser_row.show()
	_refresh_browser()


func _play_import(path: String) -> void:
	_close_import()
	if video_node.load_media_file(path, _show_hidden_button.button_pressed):
		close_requested.emit()
	else:
		_browser_error.text = "Unable to play the imported MP4."


func _is_camera(path: String) -> bool:
	return _media_core.classify_path(path, "desktop_camera") == 3


func _cancel_camera_request() -> void:
	if _camera_request != "" and video_node:
		video_node.cancel_camera_open()
		_camera_request = ""
		_open_button.disabled = false


func _on_export_pressed() -> void:
	if not _camera_available or not _is_camera(_selected_path):
		_browser_error.text = "Camera export requires the desktop decoder."
		return
	_cancel_camera_request()
	_browser_row.hide()
	_camera_import.show()
	_camera_import.inspect(_selected_path)


func _on_camera_opened(path: String, error: String) -> void:
	if error != "":
		_browser_error.text = error
	if path != _camera_request:
		return
	_camera_request = ""
	_open_button.disabled = false
	if error.is_empty():
		close_requested.emit()
	else:
		_selected_label.text = _selected_path.get_file()


func _on_open_pressed() -> void:
	if _selected_path == "" or video_node == null:
		return
	if _selected_folder:
		_open_directory(_selected_path)
	elif _is_camera(_selected_path) or video_node.uses_browser_video(_selected_path):
		if _preset() not in ["direct_camera", "web_camera"]:
			_on_export_pressed()
		elif video_node.load_media_file(_selected_path, _show_hidden_button.button_pressed):
			_camera_request = _selected_path
			_browser_error.text = ""
			_selected_label.text = "Opening " + _selected_path.get_file() + "…"
			_open_button.disabled = true
		else:
			_browser_error.text = "Camera playback is unavailable."
	elif video_node.load_media_file(_selected_path, _show_hidden_button.button_pressed):
		close_requested.emit()
	else:
		_browser_error.text = "Cannot open this file. Check access, the drive connection, or the media format."


# ---------------------------------------------------------------------------
# Snapshot -> UI.

func _preset() -> String:
	if video_node != null:
		return video_node._capability_preset()
	return "desktop_ffmpeg"


func _sec_to_str(seconds: float) -> String:
	var total: int = maxi(0, int(seconds))
	var hours := int(total / 3600.0)
	var minutes := int(total / 60.0) % 60
	var secs := total % 60
	if hours > 0:
		return "%d:%02d:%02d" % [hours, minutes, secs]
	return "%d:%02d" % [minutes, secs]


func _process(_delta: float) -> void:
	if not _scans.is_empty():
		_poll_scans()
	if _core == null or video_node == null or not is_visible_in_tree():
		return
	_update_from_snapshot()


func _update_from_snapshot() -> void:
	var snap: Dictionary = _core.get_snapshot()
	var kind: int = int(snap.get("kind", 0))
	var phase: int = int(snap.get("phase", 0))
	var has_item: bool = bool(snap.get("has_item", false))
	var is_video: bool = kind == 1
	var is_image: bool = kind == 2
	var duration: float = float(snap.get("duration", 0.0))
	var position: float = float(snap.get("position", 0.0))
	var reasons: int = int(snap.get("pause_reasons", 0))

	_updating = true
	_file_label.text = video_node.current_file if video_node.current_file != "" else "No media"
	_file_label.tooltip_text = video_node.current_path
	_badge_label.text = _format_badge(kind, is_video or is_image)
	_playback_status.text = _status_text(snap, kind, phase, reasons)
	_playback_status.add_theme_color_override("font_color", DANGER if phase == 5 else (GOLD if phase == 2 else TEXT))

	_loop_button.set_pressed_no_signal(bool(snap.get("loop", true)))
	_loop_button.text = "Loop: On" if bool(snap.get("loop", true)) else "Loop: Off"
	_loop_button.disabled = not is_video
	_autopause_button.set_pressed_no_signal(bool(snap.get("auto_pause_on_presence_loss", true)))
	_autopause_button.text = "Pause when headset removed: On" if bool(snap.get("auto_pause_on_presence_loss", true)) else "Pause when headset removed: Off"
	_autopause_button.disabled = not is_video
	_media_info.text = _media_info_text(snap, kind, duration, bool(snap.get("present", true)))

	# Home tab.
	var home_snap: Dictionary = _home_core.get_snapshot() if _home_core != null else {}
	var current_room: int = int(home_snap.get("current_room", -1))
	var requested_room: int = int(home_snap.get("requested_room", -1))
	var loading_room: int = int(home_snap.get("loading_room", -1))
	for i in _seat_buttons.size():
		_seat_buttons[i].set_pressed_no_signal(i == current_room)
		_seat_buttons[i].disabled = i == loading_room
	if loading_room >= 0:
		_home_status.text = "Loading %s…" % ROOM_LABELS[clampi(loading_room, 0, ROOM_LABELS.size() - 1)]
	elif requested_room >= 0 and requested_room != current_room:
		_home_status.text = "Waiting to switch to %s…" % ROOM_LABELS[clampi(requested_room, 0, ROOM_LABELS.size() - 1)]
	else:
		_home_status.text = "Current seat: %s" % ROOM_LABELS[clampi(current_room, 0, ROOM_LABELS.size() - 1)] if current_room >= 0 else ""

	# Display tab.
	var projection: int = video_node.get_projection()
	var stereo_layout: int = video_node.get_stereo_layout()
	var stereo: bool = video_node.is_stereo()
	var camera: bool = video_node.camera_movie != null
	_level_camera.visible = camera
	_level_camera.set_pressed_no_signal(video_node.level_horizon)
	if camera and _adjust.button_pressed:
		_adjust.set_pressed_no_signal(false)
		_toggle_adjustments()
	_adjust.visible = not camera
	_auto_button.disabled = camera or not (is_video or is_image)
	_auto_button.text = "Auto-detect format" if video_node.is_auto_mode() else "Re-run auto-detect"
	for i in _projection_buttons.size():
		_projection_buttons[i].set_pressed_no_signal(i == projection)
		_projection_buttons[i].disabled = camera or not has_item
	for i in _stereo_buttons.size():
		var active: bool = (i == 0 and not stereo) or (i == 1 and stereo and stereo_layout == 0) or (i == 2 and stereo and stereo_layout == 1)
		_stereo_buttons[i].set_pressed_no_signal(active)
		_stereo_buttons[i].disabled = camera or not has_item
	_swap_button.set_pressed_no_signal(video_node._is_swapped_eyes())
	_swap_button.disabled = not stereo
	_zoom_label.text = "%d%%" % int(round(video_node.get_zoom() * 100.0))
	var flat: bool = projection == VideoNode.SURFACES.PLANE
	_projection_buttons[1].text = "%d°" % int(video_node.get_tuning("fov")) if projection == VideoNode.SURFACES.HALF_SPHERE else "180°"
	var saved: bool = video_node.display_profiles.has(video_node.current_path)
	_remember.text = "Update file" if saved else "Save for file"
	_remember.disabled = camera or not has_item
	_forget.disabled = not saved
	var fish: bool = projection == VideoNode.SURFACES.FISHEYE or projection == VideoNode.SURFACES.DUAL_FISHEYE
	_values.aspect.visible = flat
	_values.cube_layout.visible = projection == VideoNode.SURFACES.CUBEMAP
	_values.half_resolution.disabled = not has_item or not stereo or video_node._texture2 != null
	_values.lens_model.disabled = not fish
	_steppers.fov.visible = fish or projection == VideoNode.SURFACES.HALF_SPHERE
	for key: String in _values:
		var value: float = video_node.get_tuning(key)
		if OPTIONS.has(key):
			var prefix: String = "Aspect " if key == "aspect" else ("Atlas " if key == "cube_layout" else "")
			_values[key].text = prefix + str(OPTIONS[key][int(value)])
		else:
			_values[key].text = "%d°" % int(value) if key == "fov" else "%+.1f%%" % (value * 100.0)
			var available: bool = has_item and (key != "lens" or fish) and (stereo or key not in ["convergence", "vertical"])
			for button: Button in _step_buttons[key]:
				button.disabled = not available
	_zoom_out_button.disabled = not has_item or video_node.get_zoom() <= 0.25
	_zoom_in_button.disabled = not has_item or video_node.get_zoom() >= 4.0
	_zoom_reset_button.disabled = not has_item
	_recenter_view_button.disabled = not has_item
	_recenter_view_button.text = "Recenter Home" if flat else "Recenter View"

	# Audio tab.
	var volume: float = float(snap.get("volume_percent", 100.0))
	var muted: bool = bool(snap.get("muted", false))
	if not _volume_dragging:
		_volume_slider.set_value_no_signal(volume)
	_volume_percent_label.text = "Muted" if muted else "%d%%" % int(round(volume))
	_volume_db_label.text = "—" if muted else ("%0.1f dB" % float(snap.get("gain_db", 0.0)))
	_mute_button.set_pressed_no_signal(muted)
	_mute_button.text = "Unmute" if muted else "Mute"
	_mute_button.disabled = is_image
	_volume_slider.editable = not is_image
	_audio_info.text = "Images have no audio track." if is_image else "The level never exceeds 0 dB. Mute remembers the previous level."

	# Footer.
	_play_button.text = "Pause" if bool(snap.get("transport_playing", false)) else "Play"
	_play_button.disabled = not is_video
	_prev_button.disabled = video_node._file_list.size() <= 1
	_next_button.disabled = video_node._file_list.size() <= 1
	_skip_back_button.disabled = not is_video or not bool(snap.get("loaded", false)) or phase == 5
	_skip_forward_button.disabled = not is_video or not bool(snap.get("loaded", false)) or phase == 5
	_scrub_slider.editable = is_video and duration > 0.0 and bool(snap.get("loaded", false)) and phase != 5
	if not _scrubbing:
		_scrub_slider.max_value = maxf(1.0, duration)
		_scrub_slider.set_value_no_signal(clampf(position, 0.0, maxf(1.0, duration)))
		_elapsed_label.text = _sec_to_str(position)
		_duration_label.text = _sec_to_str(duration)
	else:
		_elapsed_label.text = _sec_to_str(position)
	_hint_label.text = "Tap ±30 s; hold to seek further" if _scrubbing or bool(snap.get("seeking", false)) else "Trigger Select · Grip Switch Hand · B Back"
	_updating = false


func _format_badge(kind: int, _has_media: bool) -> String:
	if video_node.camera_movie:
		return "Camera · 360° · Mono"
	if kind == 2 or kind == 1:
		var mode := "Auto" if video_node.is_auto_mode() else "Manual"
		var projection_name: String = PROJECTION_LABELS[clampi(video_node.get_projection(), 0, PROJECTION_LABELS.size() - 1)]
		if video_node.get_projection() == VideoNode.SURFACES.HALF_SPHERE:
			projection_name = "%d°" % int(video_node.get_tuning("fov"))
		if not video_node.is_stereo():
			return "%s · %s · Mono" % [mode, projection_name]
		var layout_name: String = STEREO_LABELS[1 + clampi(video_node.get_stereo_layout(), 0, 1)]
		return "%s · %s · %s" % [mode, projection_name, layout_name]
	return "Ready"


func _status_text(snap: Dictionary, kind: int, phase: int, reasons: int) -> String:
	if kind == 0:
		return "Open media to begin."
	if kind == 2:
		return "Image displayed."
	if bool(snap.get("awaiting_play_gesture", false)):
		return "Browser blocked autoplay. Press Play to start."
	match phase:
		1:
			return "Loading…"
		2:
			return "Playing"
		4:
			return "Ended. Press Play to restart."
		5:
			var err := str(snap.get("error", "Unable to play this media."))
			return "Error: %s" % err
		3:
			if (reasons & 2) != 0:
				return "Paused because the headset is off."
			if (reasons & 1) != 0:
				return "Paused"
			if bool(snap.get("desired_playing", false)):
				return "Waiting to play…"
			return "Paused"
	return "Ready"


func _media_info_text(snap: Dictionary, kind: int, duration: float, present: bool) -> String:
	if kind == 0:
		return ""
	if kind == 2:
		return "Images and MPO stereo images are display-only: audio, play, loop and seeking are disabled."
	var parts: Array[String] = []
	parts.append("Duration %s" % _sec_to_str(duration))
	if video_node.camera_movie:
		var stats: Dictionary = video_node.camera_movie.call("camera_stats")
		if CoreBridge.is_web():
			parts.append("Browser HEVC")
		else:
			parts.append("Hardware decode" if stats.hardware else "Software decode")
		if not stats.leveling:
			parts.append("Horizon data unavailable")
		if video_node.current_path.get_extension().to_lower() == "osv" and not stats.p010:
			parts.append("8-bit preview")
		if int(stats.audio_skips) > 100 and _camera_available:
			parts.append("Playback stuttering? Try Files → Export to MP4")
		return " · ".join(parts)
	parts.append("Presence: %s" % ("worn" if present else "not worn"))
	parts.append("Auto-pause %s" % ("on" if bool(snap.get("auto_pause_on_presence_loss", true)) else "off"))
	return " · ".join(parts)
