class_name HomeCoreAdapter
extends RefCounted

## Presentation-facing home/seat core adapter for native GDExtension and Web WASM.

var _native: Object = null
var _web_handle: int = -1
var _use_web: bool = false
var _pending_configure: bool = false
var _pending_screens: Array = []
var _pending_initial: int = -1


func _init() -> void:
	if CoreBridge.has_native():
		_native = ClassDB.instantiate("VRHomeCore")
	elif CoreBridge.is_web():
		_use_web = true
		_web_handle = CoreBridge.create_home_handle()


func _ensure_web() -> bool:
	if not _use_web:
		return _native != null
	if _web_handle < 0 and CoreBridge.is_ready():
		_web_handle = CoreBridge.create_home_handle()
	if _web_handle >= 0 and _pending_configure:
		_pending_configure = false
		CoreBridge.home_call(_web_handle, "configure", [_pending_screens, _pending_initial])
		_pending_screens = []
	return _web_handle >= 0


func configure(screens: PackedVector3Array, initial_room: int) -> void:
	if _native != null:
		_native.call("configure", screens, initial_room)
		return
	var arrays: Array = []
	for screen in screens:
		arrays.append([screen.x, screen.y, screen.z])
	_pending_screens = arrays
	_pending_initial = initial_room
	_pending_configure = true
	_ensure_web()


func select_room(index: int) -> void:
	if _native != null:
		_native.call("select_room", index)
	elif _ensure_web():
		CoreBridge.home_call(_web_handle, "select_room", [index])


func observe_room_loaded(serial: int, room: int, ok: bool) -> void:
	if _native != null:
		_native.call("observe_room_loaded", serial, room, ok)
	elif _ensure_web():
		CoreBridge.home_call(_web_handle, "observe_room_loaded", [serial, room, ok])


func fit_screen(room: int, per_eye_aspect: float, zoom: float, screen_distance: float) -> Vector2:
	if _native != null:
		return _native.call("fit_screen", room, per_eye_aspect, zoom, screen_distance) as Vector2
	if _ensure_web():
		var result: Variant = CoreBridge.home_call(_web_handle, "fit_screen", [room, per_eye_aspect, zoom, screen_distance])
		if result is Dictionary:
			return Vector2(float(result.get("width", 0.0)), float(result.get("height", 0.0)))
	return Vector2.ZERO


func sky_yaw_for_camera_yaw(camera_yaw: float) -> float:
	if _native != null:
		return float(_native.call("sky_yaw_for_camera_yaw", camera_yaw))
	if _ensure_web():
		return float(CoreBridge.home_call(_web_handle, "sky_yaw_for_camera_yaw", [camera_yaw]))
	return camera_yaw + PI


func resets_zoom_on_room_change() -> bool:
	if _native != null:
		return bool(_native.call("resets_zoom_on_room_change"))
	if _ensure_web():
		return bool(CoreBridge.home_call(_web_handle, "resets_zoom_on_room_change", []))
	return true


func get_snapshot() -> Dictionary:
	if _native != null:
		return _native.call("get_snapshot") as Dictionary
	if _ensure_web():
		var snap: Dictionary = CoreBridge.home_snapshot(_web_handle)
		if not snap.is_empty():
			return snap
	return {"current_room": -1, "requested_room": -1, "loading_room": -1, "load_serial": 0, "pending": false}


func drain_commands() -> Array:
	if _native != null:
		return _native.call("drain_commands") as Array
	if _ensure_web():
		return CoreBridge.home_drain(_web_handle)
	return []
