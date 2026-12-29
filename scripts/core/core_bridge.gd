class_name CoreBridge
extends RefCounted

## Platform-neutral access to the shared C++20 core.
## Native targets use the GDExtension classes through ClassDB (no static
## references, so scripts parse when the extension is absent). Web targets load
## the self-hosted WASM bridge from res://web/ through JavaScriptBridge.

static var _web_loader_started: bool = false
static var _web_load_error: String = ""


static func has_native() -> bool:
	return ClassDB.class_exists("VRPlayerCore") and ClassDB.class_exists("VRHomeCore") and ClassDB.class_exists("VRMediaCore")


static func is_web() -> bool:
	return OS.has_feature("web")


static func _js() -> Object:
	if not is_web():
		return null
	return Engine.get_singleton("JavaScriptBridge")


static func _start_web_loader() -> void:
	if _web_loader_started:
		return
	_web_loader_started = true
	var js := _js()
	if js == null:
		_web_load_error = "JavaScriptBridge unavailable"
		return
	var core_js := FileAccess.get_file_as_string("res://web/vrplayer_core.js")
	var video_js := FileAccess.get_file_as_string("res://web/video.js")
	var camera_js := FileAccess.get_file_as_string("res://web/camera.js")
	var bridge_js := FileAccess.get_file_as_string("res://web/bridge.js")
	var wasm_bytes := FileAccess.get_file_as_bytes("res://web/vrplayer_core.wasm")
	if video_js.is_empty() or camera_js.is_empty() or core_js.is_empty() or bridge_js.is_empty() or wasm_bytes.is_empty():
		_web_load_error = "Web core assets missing (run tools/build_web_core.py and include web/ files in the Web export)"
		push_warning(_web_load_error)
		return
	# Local evaluation keeps the upload adapter in the WebGL module's scope.
	js.call("eval", video_js, false)
	js.call("eval", camera_js, false)
	var wasm_b64 := Marshalls.raw_to_base64(wasm_bytes)
	var code := """
(function() {
  if (window.VRPlayerBridge) { return; }
  try {
    var wasmB64 = %s;
    var binary = atob(wasmB64);
    var bytes = new Uint8Array(binary.length);
    for (var i = 0; i < binary.length; i++) { bytes[i] = binary.charCodeAt(i); }

    window.eval(%s);
    var originalFactory = window.createVRPlayerCore;
    window.createVRPlayerCore = function(opts) {
      opts = opts || {};
      opts.wasmBinary = bytes;
      return originalFactory(opts);
    };
    window.eval(%s);
  } catch (error) {
    window.__vrplayerCoreError = String(error);
    console.error("VR core bridge load failed", error);
  }
})();
""" % [JSON.stringify(wasm_b64), JSON.stringify(core_js), JSON.stringify(bridge_js)]
	js.call("eval", code)


static func is_ready() -> bool:
	if has_native():
		return true
	if not is_web():
		return false
	_start_web_loader()
	var js := _js()
	if js == null:
		return false
	var result: Variant = js.call("eval", "window.VRPlayerBridge ? 1 : 0")
	return int(result) == 1


static func web_error() -> String:
	if _web_load_error != "":
		return _web_load_error
	var js := _js()
	if js == null:
		return ""
	var result: Variant = js.call("eval", "window.__vrplayerCoreError || ''")
	return str(result)


static func create_core_handle() -> int:
	if not is_ready():
		return -1
	var js := _js()
	var bridge: Variant = js.call("get_interface", "VRPlayerBridge")
	if bridge == null:
		return -1
	return int(bridge.createCore())


static func create_home_handle() -> int:
	if not is_ready():
		return -1
	var js := _js()
	var bridge: Variant = js.call("get_interface", "VRPlayerBridge")
	if bridge == null:
		return -1
	return int(bridge.createHome())


static func core_call(handle: int, method: String, args: Array) -> Variant:
	if handle < 0 or not is_ready():
		return null
	var js := _js()
	var bridge: Variant = js.call("get_interface", "VRPlayerBridge")
	if bridge == null:
		return null
	var encoded: String = bridge.coreCall(handle, method, JSON.stringify(args))
	return JSON.parse_string(encoded)


static func core_snapshot(handle: int) -> Dictionary:
	if handle < 0 or not is_ready():
		return {}
	var js := _js()
	var bridge: Variant = js.call("get_interface", "VRPlayerBridge")
	if bridge == null:
		return {}
	var parsed: Variant = JSON.parse_string(str(bridge.coreSnapshot(handle)))
	return parsed if parsed is Dictionary else {}


static func core_drain(handle: int) -> Array:
	if handle < 0 or not is_ready():
		return []
	var js := _js()
	var bridge: Variant = js.call("get_interface", "VRPlayerBridge")
	if bridge == null:
		return []
	var parsed: Variant = JSON.parse_string(str(bridge.coreDrain(handle)))
	return parsed if parsed is Array else []


static func home_call(handle: int, method: String, args: Array) -> Variant:
	if handle < 0 or not is_ready():
		return null
	var js := _js()
	var bridge: Variant = js.call("get_interface", "VRPlayerBridge")
	if bridge == null:
		return null
	var encoded: String = bridge.homeCall(handle, method, JSON.stringify(args))
	return JSON.parse_string(encoded)


static func home_snapshot(handle: int) -> Dictionary:
	if handle < 0 or not is_ready():
		return {}
	var js := _js()
	var bridge: Variant = js.call("get_interface", "VRPlayerBridge")
	if bridge == null:
		return {}
	var parsed: Variant = JSON.parse_string(str(bridge.homeSnapshot(handle)))
	return parsed if parsed is Dictionary else {}


static func home_drain(handle: int) -> Array:
	if handle < 0 or not is_ready():
		return []
	var js := _js()
	var bridge: Variant = js.call("get_interface", "VRPlayerBridge")
	if bridge == null:
		return []
	var parsed: Variant = JSON.parse_string(str(bridge.homeDrain(handle)))
	return parsed if parsed is Array else []


static func media_call(method: String, args: Array) -> Variant:
	if not is_ready():
		return null
	var js := _js()
	var bridge: Variant = js.call("get_interface", "VRPlayerBridge")
	if bridge == null:
		return null
	var encoded: String = bridge.mediaCall(method, JSON.stringify(args))
	return JSON.parse_string(encoded)
