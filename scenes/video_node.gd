extends Node3D
class_name VideoNode

const VIDEO_FILE_EXTS = ["avi", "flv", "h264", "m4v", "mkv", "mod", "mov", "mp4", "mpeg", "mpg", "ogv", "webm", "wmv"]
const IMAGE_FILE_EXTS = ["png", "bmp", "tga", "webp", "jpg", "jpeg", "mpo"]
const FILE_EXTS = VIDEO_FILE_EXTS + IMAGE_FILE_EXTS

enum PLAYBACK_STATE {STOPPED, PLAYING, PAUSED}
signal playback_state_changed(state: PLAYBACK_STATE)

var is_loop = true

enum VIEW_MODE {VIDEO, IMAGE}
var _view_mode = VIEW_MODE.VIDEO

var mono_material
# stereo_materials[STEREO_LAYOUT][SURFACES]
var stereo_materials = {}
# mpo image support
var _texture2 = null
var stereo_2img_material = preload("res://material/stereo_shader_2img.tres")


var video_surface = null
enum SURFACES {PLANE, HALF_SPHERE, SPHERE, EAC_SPHERE}
enum STEREO_LAYOUT {SBS, TB}

var surfaces = []
var _surface_id = -1
var _is_stereo = false #: set = set_stereo
var _stereo_layout = STEREO_LAYOUT.SBS

# automatically detect 180/360/flat and stereo layout from the first video frame
@export var auto_detect_mode := true
var _detect_seq := 0

signal media_loaded
signal screen_recenter_requested

# A distant quad shares the baked room's effectively zero binocular disparity.
const SCREEN_DISTANCE := 750.0
var _screen: Vector3
var _zoom := 1.0
var _idle := ShaderMaterial.new()

@onready var player = $VideoViewport/VideoPlayer


# quick file navigation
var _file_list
var _current_dir
var _current_file_idx
var current_file # for file dialog

# scrubbing by holding left/right (keyboard or VR stick / dpad)
const SCRUB_INITIAL_SKIP := 10.0    # seconds jumped right when a direction is pressed
const SCRUB_HOLD_DELAY := 0.35      # seconds to hold before continuous scrubbing starts
const SCRUB_BASE_RATE := 10.0       # video seconds per real second at the start
const SCRUB_ACCELERATION := 1.5     # rate growth per second held
const SCRUB_MAX_RATE := 600.0       # upper limit of video seconds per real second
const SCRUB_SEEK_STEP := 1.0        # video seconds to accumulate before seeking
var _scrub_dir := 0
var _scrub_hold_time := 0.0
var _scrub_target := 0.0
var _scrub_accum := 0.0

# when seeking while paused the player is briefly resumed to refresh the frame
const PAUSED_SEEK_PLAY_TIME := 0.1
var _resume_pause_time := 0.0

var _volume_db: float = 0.0
var volume_db: float:
	set(val):
		_volume_db = val
		if player && !is_muted():
			player.volume_db = val
	get:
		return _volume_db


# Called when the node enters the scene tree for the first time.
func _ready():

	# initialize materials
	stereo_materials = {}
	for layout in [STEREO_LAYOUT.SBS, STEREO_LAYOUT.TB]:
		var mats = []
		for res in _stereo_material_paths(layout):
			var m = load(res)
			m.set_shader_parameter("stereo_img", $VideoViewport.get_texture())
			m.set_shader_parameter("cross_eyes", 0)
			mats.push_back(m)
		stereo_materials[layout] = mats

	mono_material = StandardMaterial3D.new()
	mono_material.albedo_texture = $VideoViewport.get_texture()
	mono_material.flags_unshaded = true


	# initialize surfaces
	for i in range(SURFACES.size()):
		surfaces.append(MeshInstance3D.new())
		surfaces[i].scale = Vector3(1000, 1000, 1000)
		surfaces[i].material_override = mono_material

	surfaces[SURFACES.PLANE].mesh = QuadMesh.new()
	_idle.shader = preload("res://material/idle.gdshader")

	surfaces[SURFACES.HALF_SPHERE].mesh = load("res://geometry/half_sphere.obj")
	surfaces[SURFACES.EAC_SPHERE].mesh = load("res://geometry/eac_sphere.obj")
	surfaces[SURFACES.SPHERE].mesh = load("res://geometry/sphere.obj")

	load_surface(SURFACES.PLANE)


func _process(delta: float) -> void:
	if _surface_id == SURFACES.PLANE and _screen.z > 0:
		var camera := get_viewport().get_camera_3d()
		if camera:
			var offset := Vector3.UP * (_screen.y * SCREEN_DISTANCE / _screen.z)
			video_surface.position = camera.global_position + offset - video_surface.basis.z * SCREEN_DISTANCE
	if _resume_pause_time > 0.0:
		_resume_pause_time -= delta
		if _resume_pause_time <= 0.0:
			_resume_pause_time = 0.0
			player.paused = true


## Shader materials per surface for a stereo layout (SBS = left/right halves,
## TB = top/bottom halves). EAC only supports one layout, so both entries use
## the same material.
func _stereo_material_paths(layout) -> Array:
	if layout == STEREO_LAYOUT.SBS:
		return [
			"res://material/stereo_shader.tres",           # PLANE (SBS)
			"res://material/stereo_shader.tres",           # HALF_SPHERE (SBS)
			"res://material/stereo_shader360_sbs.tres",    # SPHERE (SBS)
			"res://material/stereo_shader360eac.tres",     # EAC_SPHERE
		]
	return [
		"res://material/stereo_shader_tb.tres",            # PLANE (TB)
		"res://material/stereo_shader_tb.tres",            # HALF_SPHERE (TB)
		"res://material/stereo_shader360.tres",            # SPHERE (TB)
		"res://material/stereo_shader360eac.tres",         # EAC_SPHERE
	]


func _notification(what):
	if what == NOTIFICATION_PREDELETE:
		# Surfaces that are not currently displayed are kept outside the scene
		# tree. Free them explicitly so they don't leak (or crash on exit).
		for surface in surfaces:
			if is_instance_valid(surface) and not surface.is_inside_tree():
				surface.free()


func set_screen(dimensions: Vector3) -> void:
	_screen = dimensions
	_zoom = 1.0
	_adjust_plane_size()


func orient_screen(yaw: float) -> void:
	surfaces[SURFACES.PLANE].rotation.y = yaw


func _adjust_plane_size() -> void:
	if _surface_id != SURFACES.PLANE or _screen.z <= 0:
		return
	var aspect := 16.0 / 9.0
	if current_file:
		var texture: Texture2D = mono_material.albedo_texture
		if _view_mode == VIEW_MODE.VIDEO:
			texture = player.get_video_texture()
		if texture and texture.get_height() > 0:
			aspect = float(texture.get_width()) / texture.get_height()
			if _is_stereo and not _texture2:
				aspect *= 0.5 if _stereo_layout == STEREO_LAYOUT.SBS else 2.0
	var width := SCREEN_DISTANCE * _screen.x / _screen.z * _zoom
	var height := minf(width / aspect, width * 9.0 / 16.0)
	video_surface.scale = Vector3(height * aspect, height, 1.0)


func recenter_view() -> void:
	if _surface_id == SURFACES.PLANE:
		screen_recenter_requested.emit()
		return
	var camera := get_viewport().get_camera_3d()
	var angles := camera.global_rotation
	angles.z = 0
	for i in range(SURFACES.HALF_SPHERE, surfaces.size()):
		surfaces[i].rotation = angles
		surfaces[i].position = camera.global_position


func _load_mpo(buffer):
	# TODO
	# first image
	var img = Image.new()
	img.load_jpg_from_buffer(buffer)


	var img2 = Image.new()
	var buffer2 = null

	for i in range(3, buffer.size() - 4):
		if buffer.subarray(i,i+3).hex_encode() == "ffd8ffe1":
			buffer2 = buffer.subarray(i, -1)
	if buffer2:
		img2.load_jpg_from_buffer(buffer2)
		_texture2 = ImageTexture.new()
		_texture2.create_from_image(img2)

	return img

# stupid workaround
func _load_external_tex(path):
	if not path.get_extension() in IMAGE_FILE_EXTS:
		return null

	var tex_file = FileAccess.open(path, FileAccess.READ)
	var bytes = tex_file.get_buffer(tex_file.get_length())
	var img = Image.new()
	if path.ends_with(".png"):
		img.load_png_from_buffer(bytes)
	if path.ends_with(".bmp"):
		img.load_bmp_from_buffer(bytes)
	if path.ends_with(".tga"):
		img.load_tga_from_buffer(bytes)
	if path.ends_with(".webp"):
		img.load_webp_from_buffer(bytes)
	if path.ends_with(".jpg") or path.ends_with(".jpeg"):
		img.load_jpg_from_buffer(bytes)
	if path.ends_with(".mpo"):
		img = _load_mpo(bytes)
	var imgtex = ImageTexture.create_from_image(img)
	tex_file.close()
	return imgtex

func load_media_file(path):
	# try to load video
	var texture
	_texture2 = null # mpo support
	_scrub_dir = 0
	_scrub_hold_time = 0.0
	_scrub_accum = 0.0
	_resume_pause_time = 0.0
	_detect_seq += 1 # cancel a pending auto-detection of the previous file
		# try to load image
	texture = _load_external_tex(path)
	if texture:
		_view_mode = VIEW_MODE.IMAGE
		player.stop()

	elif _load_video(path):
		texture = $VideoViewport.get_texture()
		_view_mode = VIEW_MODE.VIDEO
	else:
		print("ERROR: Couldn't _recognize file: %s" % path)
		return

	if path.get_base_dir() != _current_dir:
		_current_dir = path.get_base_dir()
		_file_list = _get_file_list(_current_dir)
		_current_file_idx = _file_list.find(path)
	current_file = path.get_file()
	_zoom = 1.0
	media_loaded.emit()

	mono_material.albedo_texture = texture
	for layout in stereo_materials:
		for m in stereo_materials[layout]:
			m.set_shader_parameter("stereo_img", texture)
	if _texture2:
		stereo_2img_material.set_shader_parameter("stereo_img", texture)
		stereo_2img_material.set_shader_parameter("stereo_img2", _texture2)

	_adjust_plane_size()
	set_stereo(_is_stereo)

	if _view_mode == VIEW_MODE.VIDEO and auto_detect_mode:
		_auto_detect_mode(_detect_seq, path)


func _load_video(video):
	# FFmpegVideoStream is provided by the EIRTeam.FFmpeg GDExtension
	# (see README). Look it up at runtime so the project still loads and runs
	# with built-in video formats if the addon isn't installed.
	var has_ffmpeg = ClassDB.class_exists("FFmpegVideoStream")
	if has_ffmpeg:
		var stream = ClassDB.instantiate("FFmpegVideoStream")
		stream.file = video
		player.stream = stream
	#var stream = VideoStreamGDNative.new()
	#stream.set_file(video)
	#player.stream = stream

	if(!player.get_video_texture()):
		# fallback option: Godot's built-in Theora stream (.ogv)
		if video.get_extension().to_lower() == "ogv":
			var theora = VideoStreamTheora.new()
			theora.file = video
			player.stream = theora
		elif ResourceLoader.exists(video):
			player.stream = load(video)
	if(!player.get_video_texture()):
		if not has_ffmpeg:
			print("FFmpegVideoStream is not available. Install the EIRTeam.FFmpeg addon to play this video format.")
		print("ERROR: Couldn't load video")
		return false

	$VideoViewport.size = player.get_video_texture().get_size()
	player.play()
	playback_state_changed.emit(PLAYBACK_STATE.PLAYING)
	player.paused = false
	return true

func _clamp_video_position(p: float) -> float:
	var length = player.get_stream_length()
	if length > 0.0:
		p = min(p, length)
	return max(p, 0.0)


func _seek_video(p: float):
	if player.stream == null:
		return
	player.stream_position = p
	if player.paused or _resume_pause_time > 0.0:
		# VideoStreamPlayer only decodes and uploads a new frame while it is
		# playing, so keep it running for a moment after a seek while paused,
		# then pause again in _process().
		_resume_pause_time = PAUSED_SEEK_PLAY_TIME
		player.paused = false


# p in seconds
func set_video_position(p):
	p = _clamp_video_position(p)
	if abs(player.stream_position - p) > 1.0:
		_seek_video(p)


## Feed the current scrub input. direction: -1 = left/back, 0 = none, 1 = right/forward.
## Holding a direction scrubs continuously after a short delay, accelerating over time.
func set_scrub(direction: int, delta: float, strength: float = 1.0):
	if _view_mode != VIEW_MODE.VIDEO:
		# images: step to the previous/next file once per press
		if direction != 0 and direction != _scrub_dir:
			if direction < 0:
				load_prev_file()
			else:
				load_next_file()
		_scrub_dir = direction
		return
	if direction == 0 or player.stream == null:
		_scrub_dir = 0
		_scrub_hold_time = 0.0
		_scrub_accum = 0.0
		return
	if direction != _scrub_dir:
		# initial press: skip immediately, continuous scrubbing starts after a delay
		_scrub_dir = direction
		_scrub_hold_time = 0.0
		_scrub_accum = 0.0
		_scrub_target = _clamp_video_position(player.stream_position + direction * SCRUB_INITIAL_SKIP)
		_seek_video(_scrub_target)
		return
	_scrub_hold_time += delta
	if _scrub_hold_time < SCRUB_HOLD_DELAY:
		return
	var held = _scrub_hold_time - SCRUB_HOLD_DELAY
	var rate = min(SCRUB_BASE_RATE * (1.0 + held * SCRUB_ACCELERATION), SCRUB_MAX_RATE)
	rate *= clamp(strength, 0.25, 1.0)
	_scrub_accum += rate * delta * direction
	if abs(_scrub_accum) >= SCRUB_SEEK_STEP:
		_scrub_target = _clamp_video_position(_scrub_target + _scrub_accum)
		_scrub_accum = 0.0
		_seek_video(_scrub_target)


func set_stereo(is_stereo):
	if !is_stereo:
		video_surface.material_override = mono_material
		_is_stereo = false
	else:
		video_surface.material_override = stereo_materials[_stereo_layout][_surface_id]
		_is_stereo = true

		# mpo support
		if _texture2:
			video_surface.material_override = stereo_2img_material
	if not current_file and _surface_id == SURFACES.PLANE:
		video_surface.material_override = _idle
	_adjust_plane_size()


func get_projection() -> int:
	return _surface_id


func is_stereo() -> bool:
	return _is_stereo


func get_stereo_layout() -> int:
	return _stereo_layout


## Switch between side-by-side and top-bottom stereo layouts.
func set_stereo_layout(layout: int):
	_stereo_layout = layout
	if _is_stereo:
		set_stereo(true)


## Manual projection change from the menu: use the traditional stereo layout
## for that projection (SBS for flat/180, TB for 360/EAC) and stop any pending
## auto-detection from overriding the choice.
func set_projection(surface_id: int):
	cancel_auto_detect()
	if surface_id in [SURFACES.PLANE, SURFACES.HALF_SPHERE]:
		_stereo_layout = STEREO_LAYOUT.SBS
	else:
		_stereo_layout = STEREO_LAYOUT.TB
	load_surface(surface_id)


func cancel_auto_detect():
	_detect_seq += 1


## Grabs an early frame of the current video and applies the detected
## projection / stereo layout if the detector is confident.
func _auto_detect_mode(seq: int, path: String):
	if DisplayServer.get_name() == "headless":
		return
	var result := {}
	# A video can start with a black/fade-in frame; try a few frames and retry
	# a little later when the frame has no usable content.
	for attempt in range(4):
		var img: Image = null
		for i in range(8):
			await get_tree().process_frame
			if seq != _detect_seq or _view_mode != VIEW_MODE.VIDEO:
				return
			await RenderingServer.frame_post_draw
			if seq != _detect_seq or _view_mode != VIEW_MODE.VIDEO:
				return
			img = $VideoViewport.get_texture().get_image()
			if img != null and not img.is_empty():
				break
		if img == null or img.is_empty():
			return
		result = MediaDetector.detect(img, path.get_file())
		if result["debug"]["informative"]:
			break
		await get_tree().create_timer(0.4).timeout
		if seq != _detect_seq or _view_mode != VIEW_MODE.VIDEO:
			return
		result = {}
	if result.is_empty() or seq != _detect_seq or _view_mode != VIEW_MODE.VIDEO:
		return
	if not result["debug"]["informative"]:
		return
	# MediaDetector.Mode / Layout values match SURFACES / STEREO_LAYOUT
	_stereo_layout = result["layout"]
	load_surface(result["projection"])
	set_stereo(result["stereo"])
	print("auto-detected %s: projection=%d stereo=%s layout=%d (confidence %.2f)" % [
		path.get_file(), result["projection"], str(result["stereo"]), result["layout"], result["confidence"]])


func load_surface(surface_id):
	if surface_id == _surface_id:
		return

	if video_surface:
		remove_child(video_surface)
	video_surface = surfaces[surface_id]
	add_child(video_surface)
	_surface_id = surface_id
	_adjust_plane_size()
	set_stereo(_is_stereo) # refresh material

func toggle_pause():
	if _resume_pause_time > 0.0:
		# a paused seek is currently refreshing its frame; pause it right away
		_resume_pause_time = 0.0
		player.paused = true
		playback_state_changed.emit(PLAYBACK_STATE.PAUSED)
		return
	if player.is_playing():
		if player.paused:
			player.paused = false
			playback_state_changed.emit(PLAYBACK_STATE.PLAYING)

		else:
			player.paused = true
			playback_state_changed.emit(PLAYBACK_STATE.PAUSED)
	else:
		player.play()
		#set_video_position(0)
		playback_state_changed.emit(PLAYBACK_STATE.PLAYING)


func zoom_in() -> void:
	if _surface_id == SURFACES.PLANE and current_file:
		_zoom = minf(_zoom * 1.125, 4.0)
		_adjust_plane_size()


func zoom_out() -> void:
	if _surface_id == SURFACES.PLANE and current_file:
		_zoom = maxf(_zoom / 1.125, 0.25)
		_adjust_plane_size()


func _on_video_player_finished():
	if _resume_pause_time > 0.0:
		# reached the end while refreshing a paused seek: don't loop, stay paused
		_resume_pause_time = 0.0
		player.paused = true
		playback_state_changed.emit(PLAYBACK_STATE.PAUSED)
		return
	if is_loop:
		set_video_position(0)
		player.play()
		print("start again")
	else:
		playback_state_changed.emit(PLAYBACK_STATE.STOPPED)

func set_swap_eyes(swap_eyes):
	for layout in stereo_materials:
		for m in stereo_materials[layout]:
			m.set_shader_parameter("cross_eyes", int(swap_eyes))
	stereo_2img_material.set_shader_parameter("cross_eyes", int(swap_eyes))

## STATIC UTILITY FUNCTION
func _get_file_list(dir_path):
	var files = []
	var dir = DirAccess.open(dir_path)
	dir.list_dir_begin() # TODOConverter3To4 fill missing arguments https://github.com/godotengine/godot/pull/40547
	while true:
		var file = dir.get_next()
		if file.get_extension() in FILE_EXTS:
			files.push_back(file)
		elif file == "":
			return files

func load_next_file():
	if not _file_list:
		return
	if _current_file_idx + 1 < _file_list.size():
		_current_file_idx += 1
	else:
		_current_file_idx = 0
	load_media_file(_current_dir + '/' + _file_list[_current_file_idx])
func load_prev_file():
	if not _file_list:
		return
	if _current_file_idx > 0:
		_current_file_idx -= 1
	else:
		_current_file_idx = _file_list.size() - 1
	load_media_file(_current_dir + '/' + _file_list[_current_file_idx])


func skip_forward():
	print("skip forward")
	set_video_position(player.stream_position + 10)

func skip_backward():
	set_video_position(player.stream_position - 10)

func press_left():
	if _view_mode == VIEW_MODE.VIDEO:
		skip_backward()
	else:
		load_prev_file()
func press_right():
	if _view_mode == VIEW_MODE.VIDEO:
		skip_forward()
	else:
		load_next_file()


func set_mute(val: bool):
	if val:
		player.volume = 0
	else:
		player.volume_db = volume_db
func is_muted():
	return player && player.volume == 0

func raise_volume():
	volume_db += 5
func lower_volume():
	volume_db -= 5
