extends WorldEnvironment

signal room_changed(index: int)

const ROOMS: Array[String] = ["theater", "living", "patio"]
## Screen width, centre above the viewer and viewing distance, in Blender metres.
const SCREENS: Array[Vector3] = [
	Vector3(5.6, 0.68, 4.9),
	Vector3(4.02, 0.62, 4.28),
	Vector3(8.68, 1.73, 9.36),
]

var room: int = -1
var _requested: int = -1
var _loading: int = -1
var _path: String
@onready var video: VideoNode = $"../VideoNode"


func _ready() -> void:
	set_process(false)


func select_room(index: int) -> void:
	_requested = index
	if index == room:
		if video.get_projection() == VideoNode.SURFACES.PLANE:
			recenter()
		return
	# Finish one decode at a time, even when the user taps several seats quickly.
	if _loading != -1:
		return
	var tier := "mobile" if OS.has_feature("web") or OS.has_feature("mobile") else "desktop"
	_path = "res://assets/home/%s/%s.jpg" % [tier, ROOMS[index]]
	if room == -1 or OS.has_feature("web"):
		_apply(index, load(_path) as Texture2D)
	elif ResourceLoader.load_threaded_request(_path, "Texture2D") == OK:
		_loading = index
		set_process(true)
	else:
		_apply(index, null)


func _process(_delta: float) -> void:
	if ResourceLoader.load_threaded_get_status(_path) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
		return
	set_process(false)
	var finished := _loading
	_loading = -1
	var panorama := ResourceLoader.load_threaded_get(_path) as Texture2D
	if finished != _requested:
		select_room(_requested)
		return
	_apply(finished, panorama)


func _apply(index: int, panorama: Texture2D) -> void:
	if not panorama:
		push_error("Unable to load room %s" % _path)
		if room >= 0:
			room_changed.emit(room)
		return
	var sky := environment.sky.sky_material as PanoramaSkyMaterial
	sky.panorama = panorama
	room = index
	video.set_screen(SCREENS[index])
	room_changed.emit(room)
	if video.get_projection() == VideoNode.SURFACES.PLANE:
		recenter()


func recenter() -> void:
	var camera := get_viewport().get_camera_3d()
	if not get_viewport().use_xr:
		camera.rotation = Vector3(0.045, 0, 0)
	var yaw := camera.global_rotation.y
	# Godot places the texture seam at -Z. Blender renders forward at U = 0.5.
	environment.sky_rotation = Vector3(0, yaw + PI, 0)
	video.orient_screen(yaw)
