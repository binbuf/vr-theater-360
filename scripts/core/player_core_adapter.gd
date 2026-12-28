class_name PlayerCoreAdapter
extends RefCounted

## Presentation-facing playback core adapter. Native builds forward to the
## GDExtension class; Web forwards to the same C++ core compiled to WASM.

var _native: Object = null
var _web_handle: int = -1
var _use_web: bool = false


func _init() -> void:
	if CoreBridge.has_native():
		_native = ClassDB.instantiate("VRPlayerCore")
	elif CoreBridge.is_web():
		_use_web = true
		_web_handle = CoreBridge.create_core_handle()


func _ensure_web() -> bool:
	if not _use_web:
		return _native != null
	if _web_handle < 0 and CoreBridge.is_ready():
		_web_handle = CoreBridge.create_core_handle()
	return _web_handle >= 0


func _call(method: String, args: Array = []) -> Variant:
	if _native != null:
		return _native.callv(method, args)
	if _ensure_web():
		return CoreBridge.core_call(_web_handle, method, args)
	return null


func open_media(path: String, kind: int, loop: bool, present: bool) -> void:
	_call("open_media", [path, kind, loop, present])


func observe_load_completed(generation: int, ok: bool, duration: float, error: String = "") -> void:
	_call("observe_load_completed", [generation, ok, duration, error])


func observe_play_confirmed(generation: int) -> void:
	_call("observe_play_confirmed", [generation])


func observe_play_rejected(generation: int, reason: String = "") -> void:
	_call("observe_play_rejected", [generation, reason])


func observe_transport_stopped(generation: int) -> void:
	_call("observe_transport_stopped", [generation])


func observe_position(position: float) -> void:
	_call("observe_position", [position])


func observe_refreshed(generation: int, serial: int, target: float) -> void:
	_call("observe_refreshed", [generation, serial, target])


func observe_ended(generation: int) -> void:
	_call("observe_ended", [generation])


func observe_error(generation: int, message: String) -> void:
	_call("observe_error", [generation, message])


func toggle_play_pause() -> void:
	_call("toggle_play_pause")


func retry() -> void:
	_call("retry")


func request_play_from_gesture() -> void:
	_call("request_play_from_gesture")


func set_presence(present: bool) -> void:
	_call("set_presence", [present])


func press_seek(direction: int) -> void:
	_call("press_seek", [direction])


func release_seek() -> void:
	_call("release_seek")


func seek_tap(direction: int) -> void:
	_call("seek_tap", [direction])


func begin_scrub_interaction() -> void:
	_call("begin_scrub_interaction")


func scrub_to(target: float) -> void:
	_call("scrub_to", [target])


func end_scrub_interaction() -> void:
	_call("end_scrub_interaction")


func seek_to(target: float) -> void:
	_call("seek_to", [target])


func scrub_update(direction: int, delta_seconds: float, strength: float = 1.0) -> void:
	_call("scrub_update", [direction, delta_seconds, strength])


func advance(delta_seconds: float) -> void:
	_call("advance", [delta_seconds])


func set_volume_percent(percent: float) -> void:
	_call("set_volume_percent", [percent])


func adjust_volume_percent(delta_percent: float) -> void:
	_call("adjust_volume_percent", [delta_percent])


func toggle_mute() -> void:
	_call("toggle_mute")


func set_muted(muted: bool) -> void:
	_call("set_muted", [muted])


func set_loop(loop: bool) -> void:
	_call("set_loop", [loop])


func set_auto_pause_on_presence_loss(enabled: bool) -> void:
	_call("set_auto_pause_on_presence_loss", [enabled])


func gain_db_for_percent(percent: float) -> float:
	if _native != null:
		return float(_native.call("gain_db_for_percent", percent))
	if percent <= 0.0:
		return -80.0
	return clampf(40.0 * log(percent / 100.0) / log(10.0), -80.0, 0.0)


func get_snapshot() -> Dictionary:
	if _native != null:
		return _native.call("get_snapshot") as Dictionary
	if _ensure_web():
		var snap: Dictionary = CoreBridge.core_snapshot(_web_handle)
		if not snap.is_empty():
			return snap
	return _default_snapshot()


func drain_commands() -> Array:
	if _native != null:
		# Avoid allocating an Array/Dictionary batch on the common empty frame.
		if not bool(_native.call("has_commands")):
			return []
		return _native.call("drain_commands") as Array
	if _ensure_web():
		if not bool(CoreBridge.core_call(_web_handle, "has_commands", [])):
			return []
		return CoreBridge.core_drain(_web_handle)
	return []


static func _default_snapshot() -> Dictionary:
	return {
		"kind": 0,
		"has_item": false,
		"loaded": false,
		"desired_playing": false,
		"should_play": false,
		"transport_playing": false,
		"awaiting_play_gesture": false,
		"seeking": false,
		"refresh_active": false,
		"present": true,
		"loop": true,
		"muted": false,
		"auto_pause_on_presence_loss": true,
		"pause_reasons": 0,
		"phase": 0,
		"generation": 0,
		"position": 0.0,
		"duration": 0.0,
		"seek_target": 0.0,
		"volume_percent": 100.0,
		"gain_db": 0.0,
		"error": "",
	}
