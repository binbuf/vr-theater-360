extends PanelContainer

signal seat_selected(index: int)
signal open_requested
signal controls_requested

const LABELS: Array[String] = ["Theater", "Living room", "Pool patio", "Open media", "Controls"]
const ICONS: Array[Texture2D] = [
	preload("res://assets/home/theater.svg"),
	preload("res://assets/home/living.svg"),
	preload("res://assets/home/patio.svg"),
	preload("res://assets/home/open.svg"),
	preload("res://assets/home/controls.svg")
]
const GOLD := Color("f2c990")
const INK := Color("201c1a")
var buttons: Array[Button] = []


func _panel(color: Color, radius: int, margin: int) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = color
	style.set_corner_radius_all(radius)
	style.content_margin_left = margin
	style.content_margin_right = margin
	style.content_margin_top = 7
	style.content_margin_bottom = 7
	return style


func _ready() -> void:
	var panel := _panel(Color("13161bf5"), 19, 7)
	panel.border_color = Color("ffffff33")
	panel.set_border_width_all(1)
	panel.shadow_size = 9
	panel.shadow_color = Color("00000055")
	add_theme_stylebox_override("panel", panel)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	add_child(row)
	var seats := ButtonGroup.new()
	for i in LABELS.size():
		var button := Button.new()
		button.name = LABELS[i]
		button.icon = ICONS[i]
		button.tooltip_text = LABELS[i]
		button.custom_minimum_size = Vector2(46, 46)
		button.focus_mode = Control.FOCUS_NONE
		button.add_theme_font_override("font", preload("res://thirdparty/Noto_Sans2/NotoSans-Medium.ttf"))
		button.add_theme_font_size_override("font_size", 16)
		button.add_theme_constant_override("h_separation", 9)
		var primary := i == 3
		button.add_theme_stylebox_override("normal", _panel(GOLD if primary else Color.TRANSPARENT, 13, 14))
		button.add_theme_stylebox_override("hover", _panel(GOLD.lightened(.2) if primary else Color("39393c"), 13, 14))
		button.add_theme_stylebox_override("pressed", _panel(Color("453a30"), 13, 14))
		for item in ["font", "icon"]:
			var prefix: String = "icon_normal" if item == "icon" else "font"
			button.add_theme_color_override(prefix + "_color", INK if primary else Color("ebebed"))
			button.add_theme_color_override(item + "_hover_color", INK if primary else Color.WHITE)
			button.add_theme_color_override(item + "_pressed_color", GOLD)
			button.add_theme_color_override(item + "_hover_pressed_color", GOLD)
		if i < 3:
			button.button_group = seats
			button.toggle_mode = true
			button.pressed.connect(seat_selected.emit.bind(i))
		elif primary:
			button.pressed.connect(open_requested.emit)
		else:
			button.pressed.connect(controls_requested.emit)
		row.add_child(button)
		buttons.append(button)
	get_viewport().size_changed.connect(_layout)
	_layout()


func select_room(index: int) -> void:
	buttons[index].button_pressed = true


func _layout() -> void:
	var width := get_viewport_rect().size.x
	for i in buttons.size():
		var show_label := width >= 660 if i < 3 else i == 3 and width >= 430
		buttons[i].text = LABELS[i] if show_label else ""
		buttons[i].icon_alignment = HORIZONTAL_ALIGNMENT_LEFT if show_label else HORIZONTAL_ALIGNMENT_CENTER
	reset_size()
