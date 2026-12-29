class_name MediaCoreAdapter
extends RefCounted

## Presentation-facing media policy adapter for native GDExtension and Web WASM.

var _native: Object = null
var _use_web: bool = false


func _init() -> void:
	if CoreBridge.has_native():
		_native = ClassDB.instantiate("VRMediaCore")
	elif CoreBridge.is_web():
		_use_web = true


func _call(method: String, args: Array) -> Variant:
	if _native != null:
		return _native.callv(method, args)
	if _use_web:
		return CoreBridge.media_call(method, args)
	return null


static func _to_array(values: PackedStringArray) -> Array:
	var out: Array = []
	for value in values:
		out.append(value)
	return out


func photo_tags(bytes: PackedByteArray) -> String:
	var header: PackedByteArray = bytes.slice(0, mini(262144, bytes.size()))
	var payload: Variant = header
	if _use_web:
		payload = Marshalls.raw_to_base64(header)
	var tags: Variant = _call("photo_tags", [payload])
	return str(tags) if tags != null else ""


func detect_format(filename: String, frame: Image = null, tags: String = "") -> Dictionary:
	var sample := PackedByteArray()
	var size := Vector2i.ZERO
	if frame != null and not frame.is_empty():
		var pixels: Image = frame.duplicate() as Image
		var scale := minf(1.0, 384.0 / maxi(pixels.get_width(), pixels.get_height()))
		size = Vector2i((Vector2(pixels.get_size()) * scale).round()).max(Vector2i.ONE)
		if scale < 1.0:
			pixels.resize(size.x, size.y, Image.INTERPOLATE_BILINEAR)
		pixels.convert(Image.FORMAT_L8)
		sample = pixels.get_data()
	var payload: Variant = sample
	if _use_web:
		payload = Marshalls.raw_to_base64(sample) if not sample.is_empty() else ""
	var result: Variant = _call("detect_format", [filename, payload, size.x, size.y, tags])
	return result if result is Dictionary else {}


func desktop_locations() -> Array:
	if _native == null:
		return []
	var result: Variant = _native.call("desktop_locations")
	return result if result is Array else []


func get_capabilities(preset: String) -> Dictionary:
	var result: Variant = _call("get_capabilities", [preset])
	return result if result is Dictionary else {"video_exts": PackedStringArray(), "image_exts": PackedStringArray()}


func filter_entries(entries: Array, preset: String, include_hidden: bool = false) -> Array:
	var result: Variant = _call("filter_entries", [entries, preset, include_hidden])
	return result if result is Array else []


func build_playlist(entries: Array, preset: String) -> PackedStringArray:
	var result: Variant = _call("build_playlist", [entries, preset])
	if result is PackedStringArray:
		return result
	if result is Array:
		return PackedStringArray(result)
	return PackedStringArray()


func playlist_index_of(playlist: PackedStringArray, path: String) -> int:
	var result: Variant = _call("playlist_index_of", [_to_array(playlist), path])
	return int(result) if result != null else -1


func validate_recents(recents: PackedStringArray, existing_paths: PackedStringArray) -> PackedStringArray:
	var result: Variant = _call("validate_recents", [_to_array(recents), _to_array(existing_paths)])
	if result is PackedStringArray:
		return result
	if result is Array:
		return PackedStringArray(result)
	return PackedStringArray()


func add_recent(recents: PackedStringArray, path: String, max_count: int = 12) -> PackedStringArray:
	var result: Variant = _call("add_recent", [_to_array(recents), path, max_count])
	if result is PackedStringArray:
		return result
	if result is Array:
		return PackedStringArray(result)
	return PackedStringArray()


func classify_path(path: String, preset: String) -> int:
	var result: Variant = _call("classify_path", [path, preset])
	return int(result) if result != null else 0


func choose_input_profile(capabilities: Dictionary) -> int:
	var result: Variant = _call("choose_input_profile", [capabilities])
	return int(result) if result != null else 0


static func _settings_paths(settings: Dictionary) -> Dictionary:
	for key: String in ["recents", "favorite_folders", "favorite_media"]:
		if settings.get(key) is Array:
			settings[key] = PackedStringArray(settings[key])
	return settings


func default_settings() -> Dictionary:
	var result: Variant = _call("default_settings", [])
	if result is Dictionary:
		return _settings_paths(result)
	return {
		"version": 1,
		"volume_percent": 100.0,
		"muted": false,
		"loop": true,
		"auto_pause_on_presence_loss": true,
		"last_folder": "",
		"recents": PackedStringArray(),
		"favorite_folders": PackedStringArray(),
		"favorite_media": PackedStringArray(),
	}


func serialize_settings(settings: Dictionary) -> String:
	var result: Variant = _call("serialize_settings", [settings])
	return str(result) if result != null else ""


func parse_settings(text: String) -> Dictionary:
	var result: Variant = _call("parse_settings", [text])
	if result is Dictionary:
		return _settings_paths(result)
	return {"valid": false}


func is_ready() -> bool:
	if _native != null:
		return true
	return _use_web and CoreBridge.is_ready()
