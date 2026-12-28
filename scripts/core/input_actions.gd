class_name InputActions
extends RefCounted

## Registers semantic InputMap actions at startup so desktop, touch, gamepad
## and controller shortcuts share one vocabulary. Actions already present in
## project settings are left untouched.


static func ensure_actions() -> void:
	_action("menu_back", [KEY_ESCAPE])
	_action("menu_toggle", [KEY_TAB])
	_action("play_pause", [KEY_SPACE, KEY_P], [JOY_BUTTON_A])
	_action("seek_backward", [KEY_LEFT], [JOY_BUTTON_DPAD_LEFT])
	_action("seek_forward", [KEY_RIGHT], [JOY_BUTTON_DPAD_RIGHT])
	_action("volume_up", [KEY_UP], [JOY_BUTTON_DPAD_UP])
	_action("volume_down", [KEY_DOWN], [JOY_BUTTON_DPAD_DOWN])
	_action("seat_1", [KEY_1])
	_action("seat_2", [KEY_2])
	_action("seat_3", [KEY_3])


static func _action(action_name: String, keys: Array = [], joy_buttons: Array = []) -> void:
	if not InputMap.has_action(action_name):
		InputMap.add_action(action_name)
	if not InputMap.action_get_events(action_name).is_empty():
		return
	for key in keys:
		var key_event := InputEventKey.new()
		key_event.keycode = key
		key_event.physical_keycode = key
		InputMap.action_add_event(action_name, key_event)
	for button in joy_buttons:
		var joy_event := InputEventJoypadButton.new()
		joy_event.button_index = button
		InputMap.action_add_event(action_name, joy_event)
