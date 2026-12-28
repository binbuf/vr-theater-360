extends Node3D

## helper class to make vr inputs easier to use
class Switch:
	enum {IDLE, PRESSED, RELEASED}
	var event
	var state: bool = false
	func update(b: bool):
		if state && !b:
			event = RELEASED
		elif !state && b:
			event = PRESSED
		else:
			event = IDLE
		state = b
# to emulate mouse wheel with joystick
class ScrollSwitch:
	enum {IDLE, PRESSED}
	var event
	var time_to_trigger : float = 0.1
	var state: bool = false
	func update(b: bool, t = 0.0):
		event = IDLE
		if !state && b:
			event = PRESSED
			time_to_trigger = 0.1
		elif state && b:
			time_to_trigger -= t
			if time_to_trigger <= 0:
				event = PRESSED
				time_to_trigger = 0.1
		state = b

const Home = preload("res://scenes/home.gd")
const Landing = preload("res://scenes/landing.gd")

## nodes
@onready var menu_pointer = $FlatView/RayCast3D
@onready var menu_view = $MenuView
# @onready var keyboard_view = $Keyboard
@onready var video_node: VideoNode = $VideoNode
@onready var home: Home = $WorldEnvironment
@onready var landing: Landing = $Landing

## other vars

var _use_vr = false
var vr_stuff = null

var menu_hand
# flat screen controls
var flatscreen_fps_mode_enabled = false
var _menu_transform_base = null


var vr_menu_trigger = Switch.new()
var vr_left_trigger = Switch.new()
var vr_right_trigger = Switch.new()
var vr_scroll_up = ScrollSwitch.new()
var vr_scroll_down = ScrollSwitch.new()

# horizontal VR input (joystick or trackpad/dpad) below this magnitude is ignored
const SCRUB_AXIS_DEADZONE := 0.5

@onready var volume_indicator = $VolumeIndicator3D



func show_menu():
	landing.hide()
	# show in front of controller or, failing that, camera
	var t
	if vr_stuff && menu_pointer in vr_stuff.left_hand.get_children():
		t = vr_stuff.left_hand.global_transform
	elif vr_stuff && menu_pointer in vr_stuff.right_hand.get_children():
		t = vr_stuff.right_hand.global_transform
	else:
		t = get_viewport().get_camera_3d().transform
	menu_view.transform = t * _menu_transform_base
	menu_view.show()
	menu_view.process_mode = Node.PROCESS_MODE_ALWAYS
	menu_view.viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	menu_pointer.visible = true
	flatscreen_fps_mode_enabled = false
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)

func hide_menu() -> void:
	menu_view.hide()
	menu_view.process_mode = Node.PROCESS_MODE_DISABLED
	menu_view.viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	menu_pointer.visible = false
	landing.visible = not _use_vr and not video_node.current_file and not flatscreen_fps_mode_enabled


func _open_media() -> void:
	show_menu()
	menu_view.get_node("SubViewport/Menu")._on_LoadButton_pressed()


func _change_room(index: int) -> void:
	home.select_room(index)
	hide_menu()


func _media_loaded() -> void:
	if is_menu_open() and video_node.get_projection() == VideoNode.SURFACES.PLANE:
		home.recenter()
	hide_menu()


func is_menu_open() -> bool:
	return menu_view.visible
func toggle_menu():
	if is_menu_open():
		hide_menu()
	else:
		show_menu()


# Called when the node enters the scene tree for the first time.
func _ready():
	process_mode = PROCESS_MODE_ALWAYS
	# debug

	# VR stuff
	print("XR interfaces: ", XRServer.get_interfaces())
	var interface = XRServer.find_interface("OpenXR")
	if interface and interface.is_initialized(): ## DEBUG TODO
		print("OpenXR found")
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		get_viewport().use_xr = true

		menu_pointer.visible = true
		menu_view.pointer = menu_pointer
		# keyboard_view.pointer = menu_pointer
		$FlatView.remove_child(menu_pointer)
		remove_child($FlatView)
		vr_stuff = load("res://scenes/vr_stuff.tscn").instantiate()
		add_child(vr_stuff)
		_use_vr = true
		print("vr initialized")


		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)

		# pointer switching
		menu_hand = vr_stuff.right_hand
		menu_hand.add_child(menu_pointer)

		vr_stuff.left_hand.button_pressed.connect(_on_left_btn_pressed)
		vr_stuff.right_hand.button_pressed.connect(_on_right_btn_pressed)
	else:
		print("no OpenXR found: proceeding with flatscreen mode")
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED)

	_menu_transform_base = menu_view.transform
	landing.seat_selected.connect(_change_room)
	landing.open_requested.connect(_open_media)
	landing.controls_requested.connect(show_menu)
	video_node.media_loaded.connect(_media_loaded)
	video_node.screen_recenter_requested.connect(home.recenter)
	home.room_changed.connect(landing.select_room)
	var seats := menu_view.get_node("SubViewport/Menu/VBoxContainer/Seats") as HBoxContainer
	for i in seats.get_child_count():
		var button := seats.get_child(i) as Button
		button.pressed.connect(_change_room.bind(i))
	home.select_room(0)
	hide_menu()
	print("root ready")

func _on_left_btn_pressed(btn):
	on_vr_button_pressed(vr_stuff.left_hand, btn)
func _on_right_btn_pressed(btn):
	on_vr_button_pressed(vr_stuff.right_hand, btn)

func on_vr_button_pressed(hand, button):
	# B/Y, the controller's menu/start button and the system select button
	# all toggle the menu.
	if button in ["by_button", "menu_button", "select_button"]:
		switch_hand(hand)
		toggle_menu()

	if button == "ax_button":
		if is_menu_open():
			# TODO: register down&up press separately
			menu_view.press(true)
			menu_view.press(false)
		else:
			video_node.toggle_pause()

func show_menu_pointer(active = true):
	print("show menu pointer: ", active)
	if !vr_stuff:
		return
	if active && !menu_pointer in menu_hand.get_children():
		menu_hand.add_child(menu_pointer)
	elif !active && menu_pointer in menu_hand.get_children():
		menu_hand.remove_child(menu_pointer)

func switch_hand(new_hand):
	if menu_hand != new_hand && menu_pointer.is_inside_tree():
		menu_hand.remove_child(menu_pointer)
		new_hand.add_child(menu_pointer)
	menu_hand = new_hand

## Signed horizontal scrub input in [-1, 1]: keyboard left/right or VR joystick/dpad.
func _get_scrub_axis() -> float:
	var axis := 0.0
	if vr_stuff:
		# either hand, primary joystick or secondary trackpad/dpad
		for hand in [vr_stuff.left_hand, vr_stuff.right_hand]:
			for action in ["primary", "secondary"]:
				var v: Vector2 = hand.get_vector2(action)
				if abs(v.x) > SCRUB_AXIS_DEADZONE and abs(v.x) > abs(axis):
					axis = v.x
	if Input.is_key_pressed(KEY_LEFT) and not Input.is_key_pressed(KEY_RIGHT):
		axis = -1.0
	elif Input.is_key_pressed(KEY_RIGHT) and not Input.is_key_pressed(KEY_LEFT):
		axis = 1.0
	return axis


## True while one of the menu's own dialogs (file picker, exit confirmation) is open.
func _is_menu_dialog_open() -> bool:
	if not is_menu_open():
		return false
	var menu = menu_view.get_node_or_null("SubViewport/Menu")
	if not menu:
		return false
	for dialog_name in ["FileDialog", "ExitDialog"]:
		var dialog = menu.get_node_or_null(dialog_name)
		if dialog and dialog.visible:
			return true
	return false


func _process(delta):
	# scrub video position with keyboard left/right or VR joystick/dpad
	# (only while the menu is closed)
	var scrub_axis := 0.0
	if not is_menu_open():
		scrub_axis = _get_scrub_axis()
	var scrub_dir := 0
	if scrub_axis != 0.0:
		scrub_dir = 1 if scrub_axis > 0.0 else -1
	video_node.set_scrub(scrub_dir, delta, abs(scrub_axis))

	if vr_stuff:
		var ts = 0.1
		var left_joystick = vr_stuff.left_hand.get_vector2("primary")
		var right_joystick = vr_stuff.right_hand.get_vector2("primary")

		vr_left_trigger.update(vr_stuff.left_hand.get_float("trigger") > ts)
		vr_right_trigger.update(vr_stuff.right_hand.get_float("trigger") > ts)
		vr_menu_trigger.update(menu_hand.get_float("trigger") > ts)
		vr_scroll_up.update(left_joystick.y > 0.5 || right_joystick.y > 0.5, delta)
		vr_scroll_down.update(left_joystick.y < -0.5 || right_joystick.y < -0.5, delta)

		# in-menu stuff:
		if is_menu_open():
			if vr_menu_trigger.event != Switch.IDLE:
				menu_view.press(vr_menu_trigger.state)
				#keyboard_view.press(vr_menu_trigger.state)
			if vr_scroll_down.event == ScrollSwitch.PRESSED:
				menu_view.scroll_down()
			if vr_scroll_up.event == ScrollSwitch.PRESSED:
				menu_view.scroll_up()

			# maybe switch menu hand
			if vr_left_trigger.event == Switch.PRESSED:
				switch_hand(vr_stuff.left_hand)
			if vr_right_trigger.event == Switch.PRESSED:
				switch_hand(vr_stuff.right_hand)
		else:
			# navigation (left/right scrubbing is handled by set_scrub above)

			# audio
			# volume_indicator (only when the stick is pushed more vertically
			# than horizontally, so scrubbing sideways does not change volume)
			if abs(left_joystick.y) > 0.1 and abs(left_joystick.y) >= abs(left_joystick.x):
				add_volume_db(left_joystick.y * 20 * delta, vr_stuff.left_hand)
			if abs(right_joystick.y) > 0.1 and abs(right_joystick.y) >= abs(right_joystick.x):
				add_volume_db(right_joystick.y * 20 * delta, vr_stuff.right_hand)

			# pause
			if (vr_left_trigger.event == Switch.PRESSED) || (vr_right_trigger.event == Switch.PRESSED):
				video_node.toggle_pause()


func add_volume_db(delta: float, indicator_parent = null):
	video_node.volume_db += delta
	if indicator_parent:
		volume_indicator.volume_db = video_node.volume_db
		volume_indicator.time_left = 100.0
		if volume_indicator.is_inside_tree():
			#volume_indicator.reparent(indicator_parent)
			volume_indicator.get_parent().remove_child(volume_indicator)
			#print("ind rep")
		indicator_parent.add_child(volume_indicator)
		#print("ind add")
		volume_indicator.visible = true
	print("new vol:", video_node.volume_db)


func _input(event):
	# ESC toggles the menu. Handle it before the GUI so it works no matter
	# which control has focus, but let an open menu dialog close first.
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_ESCAPE or event.key_label == KEY_ESCAPE:
			if _is_menu_dialog_open():
				return
			toggle_menu()
			get_viewport().set_input_as_handled()


func _unhandled_input(event):
	# flat screen controls
	if event is InputEventKey and event.pressed and not event.echo and not _is_menu_dialog_open():
		if event.keycode >= KEY_1 and event.keycode <= KEY_3:
			_change_room(event.keycode - KEY_1)
			return

	if event is InputEventKey and event.pressed:
		if event.keycode == KEY_SPACE:
			video_node.toggle_pause()

		if event.keycode == KEY_UP:
			video_node.raise_volume()
		if event.keycode == KEY_DOWN:
			video_node.lower_volume()

	if vr_stuff:
		return

	if event is InputEventScreenTouch and event.pressed and event.double_tap and not is_menu_open():
		show_menu()
		return

	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_MIDDLE && !is_menu_open():
			flatscreen_fps_mode_enabled = not flatscreen_fps_mode_enabled
			if flatscreen_fps_mode_enabled:
				Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
			else:
				Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
			landing.visible = not flatscreen_fps_mode_enabled and not video_node.current_file
		if event.button_index == MOUSE_BUTTON_RIGHT:
			toggle_menu()

		# this doesn't work for the file dialog...
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN && is_menu_open():
			menu_view.scroll_down()
		elif event.button_index == MOUSE_BUTTON_WHEEL_UP && is_menu_open():
			menu_view.scroll_up()


	# mouse move
	var cam = get_viewport().get_camera_3d()
	if (flatscreen_fps_mode_enabled or (Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT)
			and not is_menu_open())) and event is InputEventMouseMotion:
		var r = event.relative / 200
		cam.rotation.y += r.x
		cam.rotation.x = clamp(cam.rotation.x + r.y, -TAU/4, TAU/4)

	# mouse plane zoom # and
	if event is InputEventMouseButton and event.is_pressed() and not is_menu_open():
		if event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			video_node.lower_volume()
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			video_node.raise_volume()
