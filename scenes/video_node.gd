extends Node3D
class_name VideoNode

const BrowserScan := preload("res://scripts/core/browser_scan.gd")

const VIDEO_FILE_EXTS = ["avi", "flv", "h264", "m4v", "mkv", "mod", "mov", "mp4", "mpeg", "mpg", "ogv", "webm", "wmv"]
const IMAGE_FILE_EXTS = ["png", "bmp", "tga", "webp", "jpg", "jpeg", "mpo"]
const FILE_EXTS = VIDEO_FILE_EXTS + IMAGE_FILE_EXTS

enum PLAYBACK_STATE {STOPPED, PLAYING, PAUSED}
signal playback_state_changed(state: PLAYBACK_STATE)
signal media_loaded
signal camera_opened(path: String, error: String)
signal screen_recenter_requested
signal immersive_changed(active: bool)

enum VIEW_MODE {VIDEO, IMAGE}
enum SURFACES {PLANE, HALF_SPHERE, SPHERE, EAC_SPHERE, FISHEYE, DUAL_FISHEYE, CUBEMAP}
const ASPECT_VALUES: Array[float] = [0.0, 4.0/3.0, 16.0/9.0, 2.35, 1.0, 2.0]
const DEFAULT_TUNING: Dictionary = {
	"fov": 180, "lens": 0.0, "lens_model": 0, "cube_layout": 0, "aspect": 0,
	"offset_x": 0.0, "offset_y": 0.0, "convergence": 0.0, "vertical": 0.0
}
var display_profiles: Dictionary = {}
var _tuning: Dictionary = DEFAULT_TUNING.duplicate()
var _metadata: String = ""
var _half_mesh: Mesh

enum STEREO_LAYOUT {SBS, TB}

# Command/phase values mirror src/core/player_core.h.
const CMD_LOAD := 0
const CMD_PLAY := 1
const CMD_PAUSE := 2
const CMD_SEEK := 3
const CMD_REFRESH_FRAME := 4
const CMD_CANCEL_REFRESH := 5
const CMD_SET_AUDIO := 6

const PHASE_IDLE := 0
const PHASE_LOADING := 1
const PHASE_PLAYING := 2
const PHASE_PAUSED := 3
const PHASE_ENDED := 4
const PHASE_ERROR := 5
const PHASE_IMAGE := 6

const MEDIA_NONE := 0
const MEDIA_VIDEO := 1
const MEDIA_IMAGE := 2
const MEDIA_CAMERA := 3
const WebMovie := preload("res://scenes/web_movie.gd")
const CAMERA_SHADER := preload("res://material/camera_sphere.gdshader")
var _direct_movie: AudioStreamPlayer
var camera_movie: AudioStreamPlayer:
	get:
		return _direct_movie if camera_material else null
var _web_video: WebMovie
var camera_material: ShaderMaterial
var level_horizon: bool = true
var _pending_movie: AudioStreamPlayer
var _pending_material: ShaderMaterial
var _pending_path: String
var _pending_hidden: bool
var _pending_step: int
var _pending_index: int
var _camera_refresh: int = 0
var _camera_target: float = 0.0
var _camera_failed: bool = false

var mono_material: StandardMaterial3D
const STEREO_SHADER := preload("res://material/media_stereo.gdshader")
var stereo_material := ShaderMaterial.new()
var stereo_2img_material := ShaderMaterial.new()
var _texture2: Texture2D = null

var video_surface: MeshInstance3D = null
var surfaces: Array[MeshInstance3D] = []
var _surface_id: int = -1
var _is_stereo: bool = false
var _half_resolution := false
var _stereo_layout: int = STEREO_LAYOUT.SBS
var _view_mode: int = VIEW_MODE.VIDEO

@export var auto_detect_mode: bool = true
var _auto_mode: bool = true
var _detect_seq: int = 0

var _screen: Vector3 = Vector3.ZERO
var _zoom: float = 1.0
var _idle: ShaderMaterial = ShaderMaterial.new()

@onready var player: VideoStreamPlayer = $VideoViewport/VideoPlayer

# Shared core and adapters. The core owns authoritative playback, home and
# media rules; this node renders and executes backend commands.
var core: PlayerCoreAdapter = null
var home_core: HomeCoreAdapter = null
var media_core: MediaCoreAdapter = null

var current_file: String = ""
var current_path: String = ""
var is_loop: bool = true
var _file_list := PackedStringArray()
var _playlist_include_hidden: bool = false
var _current_file_idx: int = -1

var _backend_generation: int = 0
var _backend_kind: int = MEDIA_NONE
var _audio_gain_db: float = 0.0
var _audio_muted: bool = false
var _refresh_active: bool = false
var _refresh_generation: int = 0
var _refresh_serial: int = 0
var _refresh_target: float = 0.0
var _refresh_texture: Texture2D
var _refresh_updated: bool = false
var _refresh_deadline: int = 0
var _image_scrub_dir: int = 0
var _swapped_eyes: bool = false


func _ready() -> void:
	if core == null:
		core = PlayerCoreAdapter.new()
	if media_core == null:
		media_core = MediaCoreAdapter.new()

	stereo_material.shader = STEREO_SHADER
	stereo_2img_material.shader = STEREO_SHADER
	stereo_2img_material.set_shader_parameter("separate_images", true)
	mono_material = StandardMaterial3D.new()
	mono_material.albedo_texture = $VideoViewport.get_texture()
	mono_material.flags_unshaded = true

	# initialize surfaces
	for i in range(SURFACES.size()):
		var surface := MeshInstance3D.new()
		surface.scale = Vector3(1000, 1000, 1000)
		surface.material_override = mono_material
		surfaces.append(surface)

	surfaces[SURFACES.PLANE].mesh = QuadMesh.new()
	_idle.shader = preload("res://material/idle.gdshader")
	_half_mesh = load("res://geometry/half_sphere.obj") as Mesh
	surfaces[SURFACES.HALF_SPHERE].mesh = _half_mesh
	surfaces[SURFACES.EAC_SPHERE].mesh = load("res://geometry/eac_sphere.obj")
	surfaces[SURFACES.SPHERE].mesh = load("res://geometry/sphere.obj")
	for index: int in [SURFACES.FISHEYE, SURFACES.DUAL_FISHEYE, SURFACES.CUBEMAP]:
		surfaces[index].mesh = surfaces[SURFACES.SPHERE].mesh

	load_surface(SURFACES.PLANE)
	_drain_core_commands()


func _process(delta: float) -> void:
	if _direct_movie:
		_advance_movie()
	elif _refresh_active:
		_update_refresh()
	elif _backend_kind == MEDIA_VIDEO and player.stream != null and not player.paused:
		core.observe_position(player.stream_position)

	# Submit the first camera frame before starting the generator. The first
	# draw may need to compile a pipeline on a cold shader cache.
	if _pending_movie:
		_poll_candidate()
	core.advance(delta)
	_drain_core_commands()

	if _surface_id == SURFACES.PLANE and _screen.z > 0.0:
		var camera := get_viewport().get_camera_3d()
		if camera:
			var offset := Vector3.UP * _screen.y
			video_surface.position = camera.global_position + offset - video_surface.basis.z * _screen.z


func _exit_tree() -> void:
	cancel_camera_open()
	_release_movie()


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		for surface in surfaces:
			if is_instance_valid(surface) and not surface.is_inside_tree():
				surface.free()


func _capability_preset() -> String:
	if OS.has_feature("web"):
		return "web_camera"
	if not ClassDB.class_exists("FFmpegVideoStream"):
		return "theora_only"
	if OS.has_feature("android"):
		return "android_ffmpeg"
	if ClassDB.class_exists("CameraMovie"):
		return "direct_camera"
	return "desktop_ffmpeg"


func _snapshot() -> Dictionary:
	return core.get_snapshot()


func get_playback_snapshot() -> Dictionary:
	return core.get_snapshot()


func set_screen(dimensions: Vector3) -> void:
	_screen = dimensions
	_adjust_plane_size()


func orient_screen(yaw: float) -> void:
	surfaces[SURFACES.PLANE].rotation.y = yaw


func _adjust_plane_size() -> void:
	if _surface_id != SURFACES.PLANE or _screen.z <= 0.0:
		return
	var aspect := 16.0 / 9.0
	if current_file != "":
		var texture: Texture2D = mono_material.albedo_texture
		if _view_mode == VIEW_MODE.VIDEO and not _web_video:
			texture = player.get_video_texture()
		if texture and texture.get_height() > 0:
			aspect = float(texture.get_width()) / float(texture.get_height())
			if _is_stereo and not _texture2 and not _half_resolution:
				aspect *= 0.5 if _stereo_layout == STEREO_LAYOUT.SBS else 2.0
		if int(_tuning.aspect) != 0:
			aspect = ASPECT_VALUES[int(_tuning.aspect)]
	if home_core != null:
		var home_snap := home_core.get_snapshot()
		var room: int = int(home_snap.get("current_room", -1))
		if room >= 0:
			var fit: Vector2 = home_core.fit_screen(room, aspect, _zoom, _screen.z)
			if fit.x > 0.0 and fit.y > 0.0:
				video_surface.scale = Vector3(fit.x, fit.y, 1.0)
				return
	# Fallback for tests before HomeCore is linked; same calibrated formula.
	var width := _screen.x * _zoom
	var height: float = minf(width / aspect, width * 9.0 / 16.0)
	video_surface.scale = Vector3(height * aspect, height, 1.0)


func recenter_view() -> void:
	if _surface_id == SURFACES.PLANE:
		screen_recenter_requested.emit()
		return
	var camera := get_viewport().get_camera_3d()
	var angles := camera.global_rotation
	angles.z = 0.0
	for i in range(SURFACES.HALF_SPHERE, surfaces.size()):
		surfaces[i].rotation = angles
		surfaces[i].position = camera.global_position


func _load_mpo(buffer: PackedByteArray) -> Image:
	var img := Image.new()
	img.load_jpg_from_buffer(buffer)
	var img2 := Image.new()
	var buffer2: PackedByteArray = PackedByteArray()
	# The second JPEG starts at the APP1 marker ffd8ffe1 (four bytes). Compare
	# all four bytes; the previous three-byte comparison could never match.
	for i in range(3, buffer.size() - 3):
		if buffer[i] == 0xff and buffer[i + 1] == 0xd8 and buffer[i + 2] == 0xff and buffer[i + 3] == 0xe1:
			buffer2 = buffer.slice(i)
	if buffer2.size() > 0:
		img2.load_jpg_from_buffer(buffer2)
		if not img2.is_empty():
			# ImageTexture.create_from_image() returns the created texture; keep
			# that returned resource rather than calling the method on a new,
			# uninitialized instance.
			_texture2 = ImageTexture.create_from_image(img2)
	return img


func _load_external_image(path: String) -> Image:
	var ext := path.get_extension().to_lower()
	if not (ext in IMAGE_FILE_EXTS):
		return null
	var tex_file := FileAccess.open(path, FileAccess.READ)
	if tex_file == null:
		return null
	var bytes := tex_file.get_buffer(tex_file.get_length())
	_metadata = media_core.photo_tags(bytes)
	var img := Image.new()
	var lower_path := path.to_lower()
	if lower_path.ends_with(".png"):
		img.load_png_from_buffer(bytes)
	elif lower_path.ends_with(".bmp"):
		img.load_bmp_from_buffer(bytes)
	elif lower_path.ends_with(".tga"):
		img.load_tga_from_buffer(bytes)
	elif lower_path.ends_with(".webp"):
		img.load_webp_from_buffer(bytes)
	elif lower_path.ends_with(".jpg") or lower_path.ends_with(".jpeg"):
		img.load_jpg_from_buffer(bytes)
	elif lower_path.ends_with(".mpo"):
		img = _load_mpo(bytes)
	tex_file.close()
	if img.is_empty():
		return null
	return img


func _refresh_playlist(path: String) -> void:
	var scan := BrowserScan.new()
	scan.path = path.get_base_dir()
	var entries := scan.read_folder(_playlist_include_hidden)
	_file_list = media_core.build_playlist(entries, _capability_preset())
	_current_file_idx = media_core.playlist_index_of(_file_list, path)
	if _current_file_idx < 0:
		# A favorite or history item can be hidden by the current folder filter.
		_file_list = PackedStringArray([path])
		_current_file_idx = 0


func uses_browser_video(path: String, kind: int = -1) -> bool:
	if not CoreBridge.is_web() or path.get_extension().to_lower() == "ogv":
		return false
	if kind < 0:
		kind = media_core.classify_path(path, _capability_preset())
	return kind == MEDIA_VIDEO


# Commit a direct decoder only after its first texture upload succeeds.
func load_media_file(path: String, include_hidden: bool = false) -> bool:
	return _request_file(path, include_hidden, 0, -1)


func _request_file(path: String, include_hidden: bool, step: int, index: int) -> bool:
	cancel_camera_open()
	var kind: int = media_core.classify_path(path, _capability_preset())
	if kind == MEDIA_CAMERA or uses_browser_video(path, kind):
		if CoreBridge.is_web():
			_pending_movie = WebMovie.new()
		else:
			_pending_movie = ClassDB.instantiate("CameraMovie") as AudioStreamPlayer
		if not _pending_movie:
			return false
		_pending_path = path
		_pending_hidden = include_hidden
		_pending_step = step
		_pending_index = index
		if kind == MEDIA_CAMERA:
			_pending_material = ShaderMaterial.new()
			_pending_material.shader = CAMERA_SHADER
		add_child(_pending_movie)
		_pending_movie.call("open_camera", path if CoreBridge.is_web() else ProjectSettings.globalize_path(path), _pending_material)
		return true
	if kind == MEDIA_NONE:
		push_warning("Unsupported media type: %s" % path)
		return false
	_playlist_include_hidden = include_hidden
	var snap := _snapshot()
	core.open_media(path, kind, is_loop, bool(snap.get("present", true)))
	_drain_core_commands()
	return current_path == path and not _is_error()


func cancel_camera_open() -> void:
	if _pending_movie:
		_pending_movie.call("close_camera")
		_pending_movie.queue_free()
	_pending_movie = null
	_pending_material = null
	_pending_path = ""


func _release_movie() -> void:
	if camera_movie:
		surfaces[SURFACES.SPHERE].material_override = mono_material
	if _direct_movie:
		_direct_movie.call("close_camera")
		_direct_movie.queue_free()
	_direct_movie = null
	_web_video = null
	camera_material = null
	_camera_refresh = 0
	_camera_failed = false


func _poll_candidate() -> void:
	var status: int = int(_pending_movie.call("advance_camera"))
	if status == 0:
		return
	var path: String = _pending_path
	if status < 0:
		var reason: String = str(_pending_movie.call("camera_error"))
		cancel_camera_open()
		if _pending_step != 0:
			var next: int = _pending_index + _pending_step
			if next >= 0 and next < _file_list.size():
				_request_file(_file_list[next], _playlist_include_hidden, _pending_step, next)
				return
			reason = "No further playable files. " + reason
		camera_opened.emit(path, reason)
		return
	_playlist_include_hidden = _pending_hidden
	core.open_media(path, MEDIA_VIDEO, is_loop, bool(_snapshot().get("present", true)))
	_drain_core_commands()
	camera_opened.emit(path, "")


func _advance_movie() -> void:
	if _camera_failed:
		return
	var status: int = int(_direct_movie.call("advance_camera"))
	if status < 0:
		_camera_failed = true
		_direct_movie.call("set_running", false)
		core.observe_error(_backend_generation, str(_direct_movie.call("camera_error")))
	elif status == 4:
		core.observe_play_confirmed(_backend_generation)
		playback_state_changed.emit(PLAYBACK_STATE.PLAYING)
	elif status == 5:
		core.observe_play_rejected(_backend_generation, "Press Play to start this video.")
		playback_state_changed.emit(PLAYBACK_STATE.PAUSED)
	elif status == 3:
		_on_video_player_finished()
	elif status == 1 and _camera_refresh != 0:
		core.observe_refreshed(_backend_generation, _camera_refresh, _camera_target)
		_camera_refresh = 0
	elif status > 0:
		core.observe_position(float(_direct_movie.call("camera_position")))


func set_level_horizon(enabled: bool) -> void:
	level_horizon = enabled
	if camera_material:
		camera_material.set_shader_parameter("level_horizon", enabled)


func _is_error() -> bool:
	return int(_snapshot().get("phase", PHASE_IDLE)) == PHASE_ERROR


func _load_video_stream(video: String) -> bool:
	var has_ffmpeg := ClassDB.class_exists("FFmpegVideoStream")
	if video.get_extension().to_lower() == "ogv":
		# OGV is Godot's built-in Theora path; do not route it through FFmpeg
		# (FFmpeg builds here do not include a Theora decoder).
		var theora := VideoStreamTheora.new()
		theora.file = video
		player.stream = theora
	elif has_ffmpeg:
		var stream: Variant = ClassDB.instantiate("FFmpegVideoStream")
		stream.set("file", video)
		player.stream = stream
	if player.get_video_texture() == null and video.get_extension().to_lower() != "ogv":
		if ResourceLoader.exists(video):
			player.stream = load(video)
	if player.get_video_texture() == null:
		if not has_ffmpeg:
			push_warning("FFmpegVideoStream is not available for this video.")
		return false
	$VideoViewport.size = player.get_video_texture().get_size()
	return true


func _apply_texture(texture: Texture2D) -> void:
	mono_material.albedo_texture = texture
	stereo_material.set_shader_parameter("stereo_img", texture)
	stereo_2img_material.set_shader_parameter("stereo_img", texture)
	stereo_2img_material.set_shader_parameter("stereo_img2", _texture2)
	_adjust_plane_size()
	set_stereo(_is_stereo)


func _backend_load(path: String, kind: int, generation: int) -> void:
	# Media replacement is transactional: stop the previous transport before
	# attempting the new item, so a failed replacement can never leave the old
	# video playing behind an error state.
	_release_movie()
	_backend_generation = generation
	_backend_kind = kind
	_cancel_local_refresh()
	if player.is_playing() or not player.paused:
		player.stop()
		player.paused = true
	_restore_audio()
	current_file = ""
	current_path = ""
	_texture2 = null
	_detect_seq += 1
	_zoom = 1.0
	_metadata = ""
	_tuning = DEFAULT_TUNING.duplicate()
	_auto_mode = auto_detect_mode
	if kind == MEDIA_IMAGE:
		var image := _load_external_image(path)
		if image == null:
			_set_idle_surface()
			core.observe_load_completed(generation, false, 0.0, "Unable to decode image")
			return
		_view_mode = VIEW_MODE.IMAGE
		current_file = path.get_file()
		current_path = path
		_refresh_playlist(path)
		_apply_texture(ImageTexture.create_from_image(image))
		if not _restore_profile() and _auto_mode:
			_apply_format(media_core.detect_format(current_file, image, _metadata))
		media_loaded.emit()
		core.observe_load_completed(generation, true, 0.0)
		return

	_view_mode = VIEW_MODE.VIDEO
	player.paused = true
	if _pending_movie and path == _pending_path:
		_direct_movie = _pending_movie
		camera_material = _pending_material
		_pending_movie = null
		_pending_material = null
		_pending_path = ""
		player.stream = null
		if camera_material:
			current_file = path.get_file()
			current_path = path
			_refresh_playlist(path)
			_is_stereo = false
			_half_resolution = false
			_apply_eye_order(false)
			load_surface(SURFACES.SPHERE)
			set_stereo(false)
			set_level_horizon(level_horizon)
			_restore_audio()
			core.observe_load_completed(generation, true, float(_direct_movie.call("camera_length")))
			media_loaded.emit()
			return
		_web_video = _direct_movie as WebMovie
		_restore_audio()
	elif not _load_video_stream(path):
		_set_idle_surface()
		core.observe_load_completed(generation, false, 0.0, "Unable to load video")
		return
	current_file = path.get_file()
	current_path = path
	_refresh_playlist(path)
	if _web_video:
		_metadata = _web_video.video_tags()
		_apply_texture(_web_video.video_texture())
	else:
		_apply_texture($VideoViewport.get_texture())
		_metadata = str(player.stream.get_meta("spatial_tags", ""))
	var hints := media_core.detect_format(current_file, null, _metadata)
	if not _restore_profile() and _auto_mode:
		_apply_format(hints)
	media_loaded.emit()
	var duration: float = _web_video.camera_length() if _web_video else maxf(0.0, player.get_stream_length())
	core.observe_load_completed(generation, true, duration)
	if _auto_mode and not bool(hints.get("complete_hints", false)):
		_auto_detect_mode(_detect_seq, path)


func _set_idle_surface() -> void:
	load_surface(SURFACES.PLANE)
	_adjust_plane_size()
	set_stereo(_is_stereo)


func _backend_play(generation: int) -> void:
	if generation != _backend_generation or _backend_kind != MEDIA_VIDEO:
		return
	if _refresh_active:
		_cancel_local_refresh()
	_restore_audio()
	if _direct_movie:
		_camera_refresh = 0
		_direct_movie.call("set_running", true)
		if _web_video:
			return  # Wait for the browser play promise.
	else:
		if not player.is_playing():
			player.play()
		player.paused = false
	core.observe_play_confirmed(generation)
	playback_state_changed.emit(PLAYBACK_STATE.PLAYING)


func _backend_pause(generation: int) -> void:
	if generation != _backend_generation:
		return
	if _refresh_active:
		_cancel_local_refresh()
	if _direct_movie:
		_direct_movie.call("set_running", false)
	elif player.is_playing():
		player.paused = true
	_restore_audio()
	core.observe_transport_stopped(generation)
	playback_state_changed.emit(PLAYBACK_STATE.PAUSED)


func _backend_seek(generation: int, target: float) -> void:
	if _direct_movie and generation == _backend_generation:
		_camera_refresh = 0
		_direct_movie.call("reposition", target)
		return
	if generation != _backend_generation or player.stream == null:
		return
	player.stream_position = maxf(0.0, target)


func _backend_refresh(generation: int, serial: int, target: float) -> void:
	if _direct_movie and generation == _backend_generation:
		_camera_refresh = serial
		_camera_target = target
		_direct_movie.call("reposition", target)
		return
	if generation != _backend_generation or _backend_kind != MEDIA_VIDEO or player.stream == null:
		return
	_cancel_local_refresh()
	_refresh_texture = player.get_video_texture()
	if _refresh_texture == null:
		return
	_refresh_active = true
	_refresh_generation = generation
	_refresh_serial = serial
	_refresh_target = target
	_refresh_updated = false
	_refresh_deadline = Time.get_ticks_msec() + 150
	# Theora uploads synchronously on seek. Other decoders may need a muted
	# step. Observe the decoder texture directly to avoid GPU readback.
	_refresh_texture.changed.connect(_on_decoder_frame)
	player.volume = 0.0
	player.paused = true
	player.stream_position = maxf(0.0, target)
	if not _refresh_updated and player.is_playing():
		player.paused = false


func _on_decoder_frame() -> void:
	_refresh_updated = true


func _update_refresh() -> void:
	if _refresh_updated and absf(player.stream_position - _refresh_target) <= 0.5:
		_cancel_local_refresh()
		core.observe_refreshed(_refresh_generation, _refresh_serial, _refresh_target)
	elif Time.get_ticks_msec() >= _refresh_deadline:
		# A decoder that cannot confirm a frame keeps the preview pending.
		_cancel_local_refresh()


func _cancel_local_refresh() -> void:
	if not _refresh_active:
		return
	_refresh_active = false
	_refresh_texture.changed.disconnect(_on_decoder_frame)
	_refresh_texture = null
	player.paused = true
	_restore_audio()


func _backend_cancel_refresh(serial: int) -> void:
	if _camera_refresh == serial:
		_camera_refresh = 0
	_cancel_local_refresh()


func _backend_audio(gain_db: float, muted: bool) -> void:
	_audio_gain_db = gain_db
	_audio_muted = muted
	if not _refresh_active:
		_restore_audio()


func _restore_audio() -> void:
	if _direct_movie:
		_direct_movie.volume_db = -80.0 if _audio_muted else clampf(_audio_gain_db, -80.0, 0.0)
		return
	if player == null:
		return
	if _audio_muted or _audio_gain_db <= -79.0:
		player.volume = 0.0
	else:
		player.volume = 1.0
		player.volume_db = clampf(_audio_gain_db, -79.0, 0.0)


func _drain_core_commands() -> void:
	var guard := 0
	while guard < 128:
		guard += 1
		var commands: Array = core.drain_commands()
		if commands.is_empty():
			break
		for command_variant in commands:
			var command: Dictionary = command_variant
			var type: int = int(command.get("type", -1))
			var generation: int = int(command.get("generation", 0))
			var serial: int = int(command.get("serial", 0))
			var value: float = float(command.get("value", 0.0))
			match type:
				CMD_LOAD:
					_backend_load(str(command.get("text", "")), int(value), generation)
				CMD_PLAY:
					_backend_play(generation)
				CMD_PAUSE:
					_backend_pause(generation)
				CMD_SEEK:
					_backend_seek(generation, value)
				CMD_REFRESH_FRAME:
					_backend_refresh(generation, serial, value)
				CMD_CANCEL_REFRESH:
					_backend_cancel_refresh(serial)
				CMD_SET_AUDIO:
					_backend_audio(value, bool(command.get("flag", false)))


func set_stereo(is_stereo: bool) -> void:
	if camera_movie:
		camera_material.set_shader_parameter("zoom", _zoom)
		video_surface.material_override = camera_material
		return
	_is_stereo = is_stereo
	if current_file.is_empty() and _surface_id == SURFACES.PLANE:
		video_surface.material_override = _idle
		return
	var center := Vector2(float(_tuning.offset_x), float(_tuning.offset_y))
	var eye := Vector2(float(_tuning.convergence), float(_tuning.vertical))
	var cropped: bool = _surface_id == SURFACES.HALF_SPHERE and int(_tuning.fov) != 180
	if _surface_id == SURFACES.HALF_SPHERE:
		video_surface.mesh = surfaces[SURFACES.SPHERE].mesh if cropped else _half_mesh
	var immersive_zoom: float = 1.0 if _surface_id == SURFACES.PLANE else _zoom
	if not _is_stereo and _surface_id < SURFACES.FISHEYE and not cropped and center == Vector2.ZERO and immersive_zoom == 1.0:
		video_surface.material_override = mono_material
	else:
		var mat: ShaderMaterial = stereo_2img_material if _is_stereo and _texture2 != null else stereo_material
		mat.set_shader_parameter("mono", not _is_stereo)
		mat.set_shader_parameter("immersive_zoom", immersive_zoom)
		mat.set_shader_parameter("top_bottom", _stereo_layout == STEREO_LAYOUT.TB)
		mat.set_shader_parameter("eac", _surface_id == SURFACES.EAC_SPHERE)
		mat.set_shader_parameter("projection", 0 if _surface_id == SURFACES.HALF_SPHERE and not cropped else _surface_id)
		mat.set_shader_parameter("field_of_view", float(_tuning.fov))
		mat.set_shader_parameter("cube_layout", int(_tuning.cube_layout))
		mat.set_shader_parameter("lens", float(_tuning.lens))
		mat.set_shader_parameter("equisolid", int(_tuning.lens_model) == 1)
		mat.set_shader_parameter("center_shift", center)
		mat.set_shader_parameter("eye_shift", eye)
		video_surface.material_override = mat
	_adjust_plane_size()


func get_projection() -> int:
	return _surface_id


func is_stereo() -> bool:
	return _is_stereo


func get_stereo_layout() -> int:
	return _stereo_layout


func is_auto_mode() -> bool:
	return _auto_mode


func set_stereo_layout(layout: int) -> void:
	_stereo_layout = layout
	if _is_stereo:
		set_stereo(true)


func get_tuning(key: String) -> float:
	return float(_half_resolution) if key == "half_resolution" else float(_tuning[key])


func set_tuning(key: String, value: float) -> void:
	if key == "half_resolution":
		_half_resolution = value != 0.0
	elif DEFAULT_TUNING.has(key):
		_tuning[key] = value
	else:
		return
	_auto_mode = false
	cancel_auto_detect()
	set_stereo(_is_stereo)


func remember_display() -> void:
	if camera_movie:
		return
	if current_path.is_empty():
		return
	_auto_mode = false
	cancel_auto_detect()
	var profile: Dictionary = _tuning.duplicate()
	profile.merge({"projection": _surface_id, "layout": _stereo_layout, "stereo": int(_is_stereo),
			"swap": int(_swapped_eyes), "half_resolution": int(_half_resolution), "zoom": _zoom})
	display_profiles[current_path] = profile


func _restore_profile() -> bool:
	if not display_profiles.has(current_path):
		return false
	var profile: Dictionary = display_profiles[current_path]
	_auto_mode = false
	for key: String in DEFAULT_TUNING:
		_tuning[key] = profile.get(key, DEFAULT_TUNING[key])
	_zoom = float(profile.get("zoom", 1.0))
	_stereo_layout = int(profile.get("layout", 0))
	_half_resolution = bool(profile.get("half_resolution", 0))
	_apply_eye_order(bool(profile.get("swap", 0)))
	load_surface(int(profile.projection))
	set_stereo(bool(profile.get("stereo", 0)))
	return true


func set_stereo_manual(is_stereo: bool, layout: int = -1) -> void:
	if camera_movie:
		return
	_auto_mode = false
	cancel_auto_detect()
	if layout >= 0 and layout <= STEREO_LAYOUT.TB:
		if layout != _stereo_layout:
			_half_resolution = false
		_stereo_layout = layout
	set_stereo(is_stereo)


func set_projection(surface_id: int) -> void:
	if camera_movie:
		return
	_auto_mode = false
	cancel_auto_detect()
	load_surface(surface_id)


func cancel_auto_detect() -> void:
	_detect_seq += 1


func rerun_auto_detect() -> void:
	if camera_movie:
		return
	_auto_mode = true
	_tuning = DEFAULT_TUNING.duplicate()
	_zoom = 1.0
	_detect_seq += 1
	if current_path.is_empty():
		return
	if _view_mode == VIEW_MODE.IMAGE:
		_detect_image(mono_material.albedo_texture)
	else:
		var hints: Dictionary = media_core.detect_format(current_file, null, _metadata)
		_apply_format(hints)
		if not bool(hints.get("complete_hints", false)):
			_auto_detect_mode(_detect_seq, current_path)


func _detect_image(texture: Texture2D) -> void:
	var image: Image = texture.get_image() if DisplayServer.get_name() != "headless" else null
	_apply_format(media_core.detect_format(current_file, image, _metadata))


func _apply_format(result: Dictionary) -> void:
	if result.is_empty():
		return
	_tuning.fov = int(result.get("fov", 180))
	_tuning.cube_layout = int(result.get("cube_layout", 0))
	_stereo_layout = int(result["layout"])
	_half_resolution = bool(result["half_resolution"])
	_apply_eye_order(bool(result["swap"]))
	load_surface(int(result["projection"]))
	set_stereo(bool(result["stereo"]) or _texture2 != null)


func _auto_detect_mode(seq: int, path: String) -> void:
	if DisplayServer.get_name() == "headless":
		return
	# A clip may start on a black frame. Retry briefly, never letting a
	# delayed read override a different item or a manual selection.
	for attempt in 4:
		if attempt > 0:
			await get_tree().create_timer(0.4).timeout
		await RenderingServer.frame_post_draw
		if seq != _detect_seq or _view_mode != VIEW_MODE.VIDEO:
			return
		var img: Image = _web_video.video_preview() if _web_video else player.get_video_texture().get_image()
		if img == null or img.is_empty():
			continue
		var result := media_core.detect_format(path.get_file(), img, _metadata)
		if bool(result.get("informative", false)):
			_apply_format(result)
			return


func load_surface(surface_id: int) -> void:
	if surface_id == _surface_id or surface_id < 0 or surface_id >= surfaces.size():
		return
	if video_surface:
		remove_child(video_surface)
	video_surface = surfaces[surface_id]
	add_child(video_surface)
	var was_immersive := _surface_id > SURFACES.PLANE
	_surface_id = surface_id
	set_stereo(_is_stereo)
	var immersive := _surface_id != SURFACES.PLANE
	if immersive != was_immersive:
		immersive_changed.emit(immersive)


func toggle_pause() -> void:
	if _web_video and _camera_failed:
		load_media_file(current_path, _playlist_include_hidden)
		return
	core.toggle_play_pause()
	_drain_core_commands()


func _set_zoom(value: float) -> void:
	if current_file.is_empty():
		return
	_zoom = clampf(value, 0.25, 4.0)
	set_stereo(_is_stereo)


func zoom_in() -> void:
	_set_zoom(_zoom * 1.125)


func zoom_out() -> void:
	_set_zoom(_zoom / 1.125)


func reset_zoom() -> void:
	_set_zoom(1.0)


func get_zoom() -> float:
	return _zoom


func _on_video_player_finished() -> void:
	if _refresh_active:
		# EOF alone cannot confirm a decoded preview.
		_update_refresh()
		_cancel_local_refresh()
		return
	core.observe_ended(_backend_generation)
	_drain_core_commands()
	if int(_snapshot().get("phase", PHASE_IDLE)) == PHASE_ENDED:
		playback_state_changed.emit(PLAYBACK_STATE.STOPPED)


func set_swap_eyes(swap_eyes: bool) -> void:
	_auto_mode = false
	cancel_auto_detect()
	_apply_eye_order(swap_eyes)


func _apply_eye_order(swap_eyes: bool) -> void:
	_swapped_eyes = swap_eyes
	stereo_material.set_shader_parameter("swap_eyes", swap_eyes)
	stereo_2img_material.set_shader_parameter("swap_eyes", swap_eyes)


func _is_swapped_eyes() -> bool:
	return _swapped_eyes


func _navigate(step: int) -> void:
	if _file_list.size() <= 1:
		return
	var index: int = (_current_file_idx + step + _file_list.size()) % _file_list.size()
	_request_file(_file_list[index], _playlist_include_hidden, step, index)


func load_next_file() -> void:
	_navigate(1)


func load_prev_file() -> void:
	_navigate(-1)


func skip_forward() -> void:
	core.seek_tap(1)
	_drain_core_commands()


func skip_backward() -> void:
	core.seek_tap(-1)
	_drain_core_commands()


func press_left() -> void:
	if _view_mode == VIEW_MODE.VIDEO:
		skip_backward()
	else:
		load_prev_file()


func press_right() -> void:
	if _view_mode == VIEW_MODE.VIDEO:
		skip_forward()
	else:
		load_next_file()


func set_video_position(p: float) -> void:
	core.seek_to(p)
	_drain_core_commands()


func set_scrub(direction: int, delta: float, strength: float = 1.0) -> void:
	if _view_mode != VIEW_MODE.VIDEO:
		if direction != 0 and direction != _image_scrub_dir:
			if direction < 0:
				load_prev_file()
			else:
				load_next_file()
		_image_scrub_dir = direction
		return
	core.scrub_update(direction, delta, strength)
	_drain_core_commands()


func set_loop(loop: bool) -> void:
	is_loop = loop
	core.set_loop(loop)


func set_presence(present: bool) -> void:
	core.set_presence(present)
	_drain_core_commands()


func set_volume_percent(percent: float) -> void:
	core.set_volume_percent(percent)
	_drain_core_commands()


func adjust_volume_percent(delta_percent: float) -> void:
	core.adjust_volume_percent(delta_percent)
	_drain_core_commands()


func toggle_mute() -> void:
	core.toggle_mute()
	_drain_core_commands()


func set_mute(val: bool) -> void:
	core.set_muted(val)
	_drain_core_commands()


func is_muted() -> bool:
	return bool(_snapshot().get("muted", false))


func raise_volume() -> void:
	adjust_volume_percent(5.0)


func lower_volume() -> void:
	adjust_volume_percent(-5.0)


func press_seek(direction: int) -> void:
	core.press_seek(direction)
	_drain_core_commands()


func release_seek() -> void:
	core.release_seek()
	_drain_core_commands()


func seek_tap(direction: int) -> void:
	core.seek_tap(direction)
	_drain_core_commands()


func begin_scrub_interaction() -> void:
	core.begin_scrub_interaction()


func scrub_to(target: float) -> void:
	core.scrub_to(target)
	_drain_core_commands()


func end_scrub_interaction() -> void:
	core.end_scrub_interaction()
	_drain_core_commands()
