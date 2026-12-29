extends Node3D

## helper class to make vr inputs easier to use
class Switch:
	enum {IDLE, PRESSED, RELEASED}
	var event: int = IDLE
	var state: bool = false
	func update(b: bool) -> void:
		if state and not b:
			event = RELEASED
		elif not state and b:
			event = PRESSED
		else:
			event = IDLE
		state = b

# to emulate mouse wheel with joystick
class ScrollSwitch:
	enum {IDLE, PRESSED}
	var event: int = IDLE
	var time_to_trigger: float = 0.1
	var state: bool = false
	func update(b: bool, t: float = 0.0) -> void:
		event = IDLE
		if not state and b:
			event = PRESSED
			time_to_trigger = 0.1
		elif state and b:
			time_to_trigger -= t
			if time_to_trigger <= 0.0:
				event = PRESSED
				time_to_trigger = 0.1
		state = b

# WebXR can deliver select/squeeze without an xr-standard gamepad. Latch
# short taps through one frame and merge with pressure before detecting edges.
class WebHand:
	const SELECT := 1
	const SQUEEZE := 2
	var source: int
	var held := 0
	var tapped := 0

	func _init(id: int) -> void:
		source = id

	func clear() -> void:
		held = 0
		tapped = 0

	func sample() -> int:
		var buttons := held | tapped
		tapped = 0
		return buttons

const Home = preload("res://scenes/home.gd")
const Landing = preload("res://scenes/landing.gd")

## nodes
var menu_pointer: MenuView.AimPointer
@onready var menu_view: MenuView = $MenuView
@onready var video_node: VideoNode = $VideoNode
@onready var home: Home = $WorldEnvironment
@onready var landing: Landing = $Landing

## other vars
var _use_vr: bool = false
var vr_stuff: Node3D = null
var menu_hand: XRController3D = null
var flatscreen_fps_mode_enabled: bool = false
var _menu_transform_base: Transform3D
var _menu: Control = null
var _xr_interface: XRInterface
var _web_panel: Variant
var _web_callback: Variant
var _web_center_pending := false
var _web_left := WebHand.new(0)
var _web_right := WebHand.new(1)
var _web_tracking := -1
var _web_focused := false
var _primary_axis: StringName = &"primary"
var _secondary_axis: StringName = &"secondary"

var vr_menu_trigger := Switch.new()
var vr_left_trigger := Switch.new()
var vr_right_trigger := Switch.new()
var vr_left_grip := Switch.new()
var vr_right_grip := Switch.new()
var vr_scroll_up := ScrollSwitch.new()
var vr_scroll_down := ScrollSwitch.new()

const SCRUB_AXIS_DEADZONE := 0.5
const GRIP_THRESHOLD := 0.6
const JOYSTICK_VOLUME_RATE := 60.0

@onready var volume_indicator: Label3D = $VolumeIndicator3D


func show_menu() -> void:
	landing.hide()
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return
	# Head-relative spawn: 1.8 m ahead on the horizontal look direction and
	# about 5 degrees below eye level. Pitch/roll from looking around do not
	# tilt the panel. It stays world-locked until recentered or reopened.
	var yaw := camera.global_rotation.y
	var yaw_transform := Transform3D(Basis(Vector3.UP, yaw), camera.global_position)
	menu_view.transform = yaw_transform * _menu_transform_base
	menu_view.show()
	menu_view.process_mode = Node.PROCESS_MODE_ALWAYS
	menu_view.viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	if menu_pointer != null:
		menu_pointer.show()
		menu_view.update_pointer()
	flatscreen_fps_mode_enabled = false
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)


func hide_menu() -> void:
	menu_view.hide()
	menu_view.process_mode = Node.PROCESS_MODE_DISABLED
	menu_view.viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	if menu_pointer != null:
		menu_view.cancel_pointer()
		menu_pointer.hide()
	landing.visible = not _use_vr and video_node.current_file.is_empty() and not flatscreen_fps_mode_enabled


func _open_media() -> void:
	show_menu()
	if _menu != null:
		_menu.call("open_files_tab")


func _change_room(index: int) -> void:
	home.select_room(index)


func _media_loaded() -> void:
	if is_menu_open() and video_node.get_projection() == VideoNode.SURFACES.PLANE:
		home.recenter()
	hide_menu()


func is_menu_open() -> bool:
	return menu_view.visible


func toggle_menu() -> void:
	if is_menu_open():
		hide_menu()
	else:
		show_menu()


func _ready() -> void:
	process_mode = PROCESS_MODE_ALWAYS
	InputActions.ensure_actions()

	# Web has no native GDExtension. Wait for the self-hosted WASM core bridge
	# before binding presentation state; native builds are ready immediately.
	if OS.has_feature("web"):
		var deadline := Time.get_ticks_msec() + 10000
		while not CoreBridge.is_ready() and Time.get_ticks_msec() < deadline:
			await get_tree().process_frame
		if not CoreBridge.is_ready():
			push_warning("Web core bridge unavailable: %s" % CoreBridge.web_error())

	# VR stuff
	print("XR interfaces: ", XRServer.get_interfaces())
	if OS.has_feature("web"):
		_setup_web()
	else:
		_xr_interface = XRServer.find_interface("OpenXR")
		if _xr_interface != null and _xr_interface.is_initialized():
			DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
			_activate_rig()
			_setup_presence(_xr_interface)
		else:
			DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED)

	_menu_transform_base = menu_view.transform
	_menu = menu_view.get_node("SubViewport/Menu") as Control
	video_node.home_core = home.core
	if _menu != null:
		_menu.call("bind", video_node, home)
		_menu.connect("close_requested", hide_menu)
		_menu.connect("recenter_menu_requested", show_menu)
		_menu.connect("recenter_home_requested", home.recenter)
		_menu.connect("seat_selected", _change_room)
		_menu.connect("exit_requested", _exit_player)
	landing.seat_selected.connect(_change_room)
	landing.open_requested.connect(_open_media)
	landing.controls_requested.connect(show_menu)
	video_node.media_loaded.connect(_media_loaded)
	video_node.screen_recenter_requested.connect(home.recenter)
	video_node.immersive_changed.connect(home.set_immersive)
	home.room_changed.connect(landing.select_room)
	home.select_room(0)
	hide_menu()
	print("root ready")


func _activate_rig() -> void:
	get_viewport().use_xr = true
	flatscreen_fps_mode_enabled = false
	vr_stuff = preload("res://scenes/vr_stuff.tscn").instantiate() as Node3D
	add_child(vr_stuff)
	(vr_stuff.get_node("XROrigin3D/XRCamera3D") as XRCamera3D).make_current()
	_use_vr = true
	print("vr initialized")
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	menu_hand = vr_stuff.get_node("XROrigin3D/RightHand") as XRController3D
	if menu_hand != null:
		menu_pointer = menu_hand.get_node("AimPointer") as MenuView.AimPointer
		menu_view.pointer = menu_pointer
	var left_hand := vr_stuff.get_node("XROrigin3D/LeftHand") as XRController3D
	if left_hand != null:
		left_hand.button_pressed.connect(_on_left_btn_pressed)
	if menu_hand != null:
		menu_hand.button_pressed.connect(_on_right_btn_pressed)


func _setup_web() -> void:
	var flat := $FlatView as Camera3D
	flat.position.y = Home.STANDING_EYE
	# About 91.5 degrees horizontally at 16:9. WebXR supplies its own
	# calibrated projection for each eye, independent of this flat camera.
	flat.fov = 60.0
	var js := Engine.get_singleton("JavaScriptBridge")
	# Engine scope gives the panel access to the current GodotWebXR session.
	js.call("eval", FileAccess.get_file_as_string("res://web/panel.js"), false)
	_web_panel = js.call("get_interface", "VRPanel")
	_web_callback = js.call("create_callback", _web_action)
	_xr_interface = XRServer.find_interface("WebXR")
	if _xr_interface != null:
		_xr_interface.set("session_mode", "immersive-vr")
		_xr_interface.set("required_features", "local")
		_xr_interface.set("optional_features", "local-floor")
		_xr_interface.set("requested_reference_space_types", "local-floor,local")
		_xr_interface.connect("session_started", _web_started)
		_xr_interface.connect("session_failed", _web_failed)
		_xr_interface.connect("session_ended", _web_ended)
		_xr_interface.connect("visibility_state_changed", _web_visibility)
		_xr_interface.connect("reference_space_reset", _web_recenter)
		_xr_interface.connect("selectstart", _web_button.bind(WebHand.SELECT, true))
		_xr_interface.connect("selectend", _web_button.bind(WebHand.SELECT, false))
		_xr_interface.connect("squeezestart", _web_button.bind(WebHand.SQUEEZE, true))
		_xr_interface.connect("squeezeend", _web_button.bind(WebHand.SQUEEZE, false))
		_primary_axis = &"thumbstick"
		_secondary_axis = &"touchpad"
	_web_panel.init(_web_callback, _xr_interface != null)


func _web_action(args: Array) -> void:
	match str(args[0]):
		"play":
			if bool(video_node.get_playback_snapshot().get("awaiting_play_gesture", false)):
				video_node.toggle_pause()
		"enter":
			if not _xr_interface.initialize():
				_web_failed("WebXR initialization failed.")
		"exit":
			_exit_player()
		"visibility":
			_web_visibility()
		"sources":
			if _use_vr:
				_bind_source(_web_left, vr_stuff.get_node("XROrigin3D/LeftHand") as XRController3D, int(args[1]))
				_bind_source(_web_right, vr_stuff.get_node("XROrigin3D/RightHand") as XRController3D, int(args[2]))


func _bind_source(input: WebHand, hand: XRController3D, id: int) -> void:
	input.clear()
	input.source = id
	if id < 2:
		hand.tracker = &"left_hand" if id == 0 else &"right_hand"
	else:
		hand.tracker = StringName("tracker_%d" % id)


func _web_button(id: int, button: int, pressed: bool) -> void:
	if not _use_vr or not _web_focused:
		return
	var input := _web_left if id == _web_left.source else _web_right
	if input.source != id:
		return
	if pressed:
		input.held |= button
		input.tapped |= button
	else:
		input.held &= ~button


func _exit_player() -> void:
	if not OS.has_feature("web"):
		get_tree().quit()
	elif _use_vr:
		_xr_interface.uninitialize()
		_web_ended()


func _web_started() -> void:
	_activate_rig()
	if str(_xr_interface.get("reference_space_type")) == "local":
		(vr_stuff.get_node("XROrigin3D") as XROrigin3D).position.y = Home.STANDING_EYE
	home.set_xr_backdrop(true)
	_menu.call("set_web_xr", true)
	landing.hide()
	_web_visibility()
	_web_recenter()


func _web_recenter() -> void:
	# Wait for the first tracked camera pose before placing the screen and menu.
	_web_center_pending = true


func _web_visibility() -> void:
	if _use_vr:
		var state := str(_xr_interface.get("visibility_state"))
		_web_focused = state == "visible" or state.is_empty()
		if not _web_focused:
			menu_view.cancel_pointer()
		video_node.set_presence(bool(_web_panel.visibility(state)))


func _web_failed(message: String) -> void:
	_web_panel.finish("Could not enter VR. Check headset access and site permissions, then try again. " + message)


func _web_ended() -> void:
	if not _use_vr:
		return
	_use_vr = false
	_web_focused = false
	_web_tracking = -1
	_web_left.clear()
	_web_right.clear()
	_web_center_pending = false
	# In Godot 4.8 disabling XR resets the viewport's view count but can
	# leave its stereo framebuffer allocated. Resize while it still has two views.
	var size := DisplayServer.window_get_size()
	RenderingServer.viewport_set_size(get_viewport().get_viewport_rid(), size.x, size.y, 1)
	get_viewport().use_xr = false
	home.set_xr_backdrop(false)
	menu_view.cancel_pointer()
	menu_view.pointer = null
	_menu.call("set_web_xr", false)
	menu_pointer = null
	menu_hand = null
	if volume_indicator.get_parent() != self:
		volume_indicator.reparent(self, false)
		volume_indicator.hide()
	vr_stuff.queue_free()
	vr_stuff = null
	($FlatView as Camera3D).make_current()
	video_node.set_presence(true)
	video_node.recenter_view()
	if is_menu_open():
		show_menu()
	else:
		hide_menu()
	_web_panel.finish("")


func _setup_presence(interface: Object) -> void:
	if not interface.has_method("is_user_presence_supported"):
		return
	if not bool(interface.call("is_user_presence_supported")):
		return
	if interface.has_signal("user_presence_changed"):
		interface.connect("user_presence_changed", _on_user_presence_changed)
	if interface.has_method("is_user_present"):
		video_node.set_presence(bool(interface.call("is_user_present")))


func _on_user_presence_changed(present: bool) -> void:
	video_node.set_presence(present)


func _on_left_btn_pressed(btn: String) -> void:
	on_vr_button_pressed(vr_stuff.get_node("XROrigin3D/LeftHand"), btn)


func _on_right_btn_pressed(btn: String) -> void:
	on_vr_button_pressed(vr_stuff.get_node("XROrigin3D/RightHand"), btn)


func on_vr_button_pressed(_hand: Node, button: String) -> void:
	if OS.has_feature("web") and (not _web_focused or _is_menu_dialog_open()):
		return
	if button == "by_button":
		_perform_action("menu_back")
		return
	if button in ["menu_button", "select_button"] or (OS.has_feature("web") and button in ["thumbstick_click", "touchpad_click"]):
		_perform_action("menu_toggle")
		return
	if button == "ax_button":
		_perform_action("play_pause")


func _perform_action(action_name: String) -> void:
	match action_name:
		"menu_back":
			if is_menu_open() and _menu != null:
				_menu.call("back")
			else:
				show_menu()
		"menu_toggle":
			if OS.has_feature("web") and _is_menu_dialog_open():
				return
			if is_menu_open():
				hide_menu()
			else:
				show_menu()
		"play_pause":
			if not is_menu_open():
				video_node.toggle_pause()


func switch_hand(new_hand: XRController3D) -> void:
	if new_hand == null or menu_hand == new_hand or menu_pointer == null:
		return
	menu_view.cancel_pointer()
	menu_pointer.reparent(new_hand, false)
	menu_hand = new_hand
	menu_view.update_pointer()


func _get_scrub_axis() -> float:
	var axis := 0.0
	if vr_stuff != null:
		for hand in [vr_stuff.get_node("XROrigin3D/LeftHand"), vr_stuff.get_node("XROrigin3D/RightHand")]:
			for action: StringName in [_primary_axis, _secondary_axis]:
				var v: Vector2 = hand.get_vector2(action)
				if absf(v.x) > SCRUB_AXIS_DEADZONE and absf(v.x) > absf(axis):
					axis = v.x
	var backward := Input.is_action_pressed("seek_backward")
	var forward := Input.is_action_pressed("seek_forward")
	if backward and not forward:
		axis = -1.0
	elif forward and not backward:
		axis = 1.0
	return axis


func _is_menu_dialog_open() -> bool:
	if not is_menu_open() or _menu == null:
		return false
	if _menu.has_method("is_dialog_open"):
		return bool(_menu.call("is_dialog_open"))
	return false


func _web_update_hands(left: XRController3D, right: XRController3D) -> void:
	# A pose can already exist before the scene connects tracking_changed.
	left.visible = _web_focused and left.get_has_tracking_data()
	right.visible = _web_focused and right.get_has_tracking_data()
	var tracked := int(left.visible) | (int(right.visible) << 1)
	if tracked == _web_tracking:
		return
	_web_tracking = tracked
	_web_panel.tracking(left.visible, right.visible)
	if not left.visible:
		_web_left.clear()
	if not right.visible:
		_web_right.clear()
	if not menu_hand.visible:
		menu_view.cancel_pointer()
		if tracked:
			switch_hand(left if left.visible else right)


func _process(delta: float) -> void:
	if _web_center_pending and _use_vr:
		_web_center_pending = false
		video_node.recenter_view()
		if is_menu_open() or video_node.current_file.is_empty():
			show_menu()
	var scrub_axis := 0.0
	if not is_menu_open() and (_web_panel == null or not _use_vr or _web_focused):
		scrub_axis = _get_scrub_axis()
	var scrub_dir := 0
	if scrub_axis != 0.0:
		scrub_dir = 1 if scrub_axis > 0.0 else -1
	video_node.set_scrub(scrub_dir, delta, absf(scrub_axis))

	if vr_stuff != null:
		var ts := 0.1
		var left_hand := vr_stuff.get_node("XROrigin3D/LeftHand") as XRController3D
		var right_hand := vr_stuff.get_node("XROrigin3D/RightHand") as XRController3D
		var left_buttons := 0
		var right_buttons := 0
		if _web_panel != null:
			_web_update_hands(left_hand, right_hand)
			if not _web_focused:
				return
			left_buttons = _web_left.sample() if left_hand.visible else 0
			right_buttons = _web_right.sample() if right_hand.visible else 0
		var left_joystick: Vector2 = left_hand.get_vector2(_primary_axis)
		var right_joystick: Vector2 = right_hand.get_vector2(_primary_axis)

		vr_left_trigger.update(left_hand.get_float("trigger") > ts or (left_buttons & WebHand.SELECT) != 0)
		vr_right_trigger.update(right_hand.get_float("trigger") > ts or (right_buttons & WebHand.SELECT) != 0)
		vr_left_grip.update(left_hand.get_float("grip") > GRIP_THRESHOLD or (left_buttons & WebHand.SQUEEZE) != 0)
		vr_right_grip.update(right_hand.get_float("grip") > GRIP_THRESHOLD or (right_buttons & WebHand.SQUEEZE) != 0)
		if menu_hand != null:
			vr_menu_trigger.update(vr_left_trigger.state if menu_hand == left_hand else vr_right_trigger.state)
		vr_scroll_up.update(left_joystick.y > 0.5 or right_joystick.y > 0.5, delta)
		vr_scroll_down.update(left_joystick.y < -0.5 or right_joystick.y < -0.5, delta)

		if is_menu_open():
			if vr_menu_trigger.event != Switch.IDLE:
				menu_view.update_pointer()
				menu_view.press(vr_menu_trigger.state)
				_pulse(menu_hand, 0.35 if vr_menu_trigger.state else 0.15)
			if vr_scroll_down.event == ScrollSwitch.PRESSED:
				menu_view.scroll_down()
			if vr_scroll_up.event == ScrollSwitch.PRESSED:
				menu_view.scroll_up()
			# Grip on the other controller switches pointer hands without moving
			# the world-locked menu. Trigger no longer switches hands.
			if vr_left_grip.event == Switch.PRESSED:
				switch_hand(left_hand)
				_pulse(left_hand, 0.5)
			if vr_right_grip.event == Switch.PRESSED:
				switch_hand(right_hand)
				_pulse(right_hand, 0.5)
		elif _web_panel != null and (vr_left_grip.event == Switch.PRESSED or vr_right_grip.event == Switch.PRESSED):
			# Some WebXR profiles expose only select and squeeze.
			switch_hand(left_hand if vr_left_grip.event == Switch.PRESSED else right_hand)
			show_menu()
		else:
			if absf(left_joystick.y) > 0.1 and absf(left_joystick.y) >= absf(left_joystick.x):
				add_volume_percent(left_joystick.y * JOYSTICK_VOLUME_RATE * delta, left_hand)
			if absf(right_joystick.y) > 0.1 and absf(right_joystick.y) >= absf(right_joystick.x):
				add_volume_percent(right_joystick.y * JOYSTICK_VOLUME_RATE * delta, right_hand)
			if vr_left_trigger.event == Switch.PRESSED or vr_right_trigger.event == Switch.PRESSED:
				video_node.toggle_pause()


func _pulse(hand: XRController3D, amplitude: float) -> void:
	if hand == null or amplitude <= 0.0 or OS.has_feature("web"):
		return
	hand.trigger_haptic_pulse("haptic", 0.0, clampf(amplitude, 0.0, 1.0), 0.05, 0.0)


func add_volume_percent(delta_percent: float, indicator_parent: Node = null) -> void:
	video_node.adjust_volume_percent(delta_percent)
	var snap: Dictionary = video_node.get_playback_snapshot()
	if indicator_parent != null:
		volume_indicator.set_level(float(snap.get("volume_percent", 100.0)), bool(snap.get("muted", false)))
		volume_indicator.time_left = 100.0
		if volume_indicator.get_parent() != null and volume_indicator.get_parent() != indicator_parent:
			volume_indicator.get_parent().remove_child(volume_indicator)
		if volume_indicator.get_parent() == null:
			indicator_parent.add_child(volume_indicator)
		volume_indicator.visible = true


func _input(event: InputEvent) -> void:
	if event.is_action_pressed("menu_toggle"):
		_perform_action("menu_toggle")
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("menu_back"):
		if _is_menu_dialog_open():
			if _menu != null:
				_menu.call("back")
			get_viewport().set_input_as_handled()
			return
		_perform_action("menu_back")
		get_viewport().set_input_as_handled()


func _unhandled_input(event: InputEvent) -> void:
	if not _is_menu_dialog_open():
		if event.is_action_pressed("seat_1"):
			_change_room(0)
			return
		if event.is_action_pressed("seat_2"):
			_change_room(1)
			return
		if event.is_action_pressed("seat_3"):
			_change_room(2)
			return

	if event.is_action_pressed("play_pause"):
		_perform_action("play_pause")
	elif event.is_action_pressed("volume_up"):
		video_node.raise_volume()
	elif event.is_action_pressed("volume_down"):
		video_node.lower_volume()

	if vr_stuff != null:
		return

	if event is InputEventScreenTouch and event.pressed and event.double_tap and not is_menu_open():
		show_menu()
		return

	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_MIDDLE and not is_menu_open():
			flatscreen_fps_mode_enabled = not flatscreen_fps_mode_enabled
			if flatscreen_fps_mode_enabled:
				Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
			else:
				Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
			landing.visible = not flatscreen_fps_mode_enabled and video_node.current_file.is_empty()
		if event.button_index == MOUSE_BUTTON_RIGHT:
			if is_menu_open() and _menu != null:
				_menu.call("back")
			else:
				show_menu()
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN and is_menu_open():
			menu_view.scroll_down()
		elif event.button_index == MOUSE_BUTTON_WHEEL_UP and is_menu_open():
			menu_view.scroll_up()

	# mouse move
	var cam := get_viewport().get_camera_3d()
	if cam != null and (flatscreen_fps_mode_enabled or (Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) and not is_menu_open())) and event is InputEventMouseMotion:
		var r: Vector2 = event.relative / 200.0
		cam.rotation.y += r.x
		cam.rotation.x = clampf(cam.rotation.x + r.y, -TAU / 4.0, TAU / 4.0)

	# mouse wheel volume
	if event is InputEventMouseButton and event.is_pressed() and not is_menu_open():
		if event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			video_node.lower_volume()
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			video_node.raise_volume()
