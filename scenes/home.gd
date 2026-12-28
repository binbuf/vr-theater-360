extends WorldEnvironment

signal room_changed(index: int)

const ROOMS: Array[String] = ["theater", "living", "patio"]
## Screen width, centre above the viewer and viewing distance, in Blender metres.
const SCREENS: Array[Vector3] = [
	Vector3(5.6, 0.68, 4.9),
	Vector3(4.02, 0.62, 4.28),
	Vector3(8.68, 1.73, 9.36),
]

const CMD_LOAD_ROOM := 0

var room: int = -1
var core: HomeCoreAdapter = null
var _room_fade: Tween
var _room_energy: float
var _loading_serial: int = 0
var _loading_index: int = -1
var _path: String = ""
@onready var video: VideoNode = $"../VideoNode"


func _ready() -> void:
	_room_energy = environment.background_energy_multiplier
	if core == null:
		core = HomeCoreAdapter.new()
	var screens := PackedVector3Array()
	for screen in SCREENS:
		screens.append(screen)
	core.configure(screens, -1)
	set_process(false)


func set_immersive(active: bool) -> void:
	# Dim only the environment. Unshaded media, controls and HUD stay visible.
	# A switch between immersive surfaces leaves the existing fade untouched.
	if _room_fade != null and _room_fade.is_valid():
		_room_fade.kill()
	environment.background_mode = Environment.BG_SKY
	var energy := 0.0 if active else _room_energy
	_room_fade = create_tween().set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_room_fade.tween_property(environment, "background_energy_multiplier", energy, 0.25)
	if active:
		_room_fade.tween_callback(_hide_panorama)


func _hide_panorama() -> void:
	environment.background_color = Color.BLACK
	environment.background_mode = Environment.BG_COLOR


func select_room(index: int) -> void:
	var before := core.get_snapshot()
	var was_current: bool = int(before.get("current_room", -1)) == index and not bool(before.get("pending", false))
	core.select_room(index)
	_drain_core_commands()
	if was_current and video.get_projection() == VideoNode.SURFACES.PLANE:
		recenter()


func _drain_core_commands() -> void:
	var guard := 0
	while guard < 32:
		guard += 1
		var commands: Array = core.drain_commands()
		if commands.is_empty():
			break
		for command_variant in commands:
			var command: Dictionary = command_variant
			if int(command.get("type", -1)) == CMD_LOAD_ROOM:
				_start_load(int(command.get("serial", 0)), int(command.get("room", -1)))


func _start_load(serial: int, index: int) -> void:
	if index < 0 or index >= ROOMS.size():
		core.observe_room_loaded(serial, index, false)
		_drain_core_commands()
		return
	var tier := "mobile" if OS.has_feature("web") or OS.has_feature("mobile") else "desktop"
	_path = "res://assets/home/%s/%s.jpg" % [tier, ROOMS[index]]
	_loading_serial = serial
	_loading_index = index
	if room == -1 or OS.has_feature("web"):
		var panorama := load(_path) as Texture2D
		core.observe_room_loaded(serial, index, panorama != null)
		if panorama != null:
			_apply(index, panorama)
		else:
			push_error("Unable to load room %s" % _path)
		_drain_core_commands()
	elif ResourceLoader.load_threaded_request(_path, "Texture2D") == OK:
		set_process(true)
	else:
		core.observe_room_loaded(serial, index, false)
		_drain_core_commands()


func _process(_delta: float) -> void:
	if ResourceLoader.load_threaded_get_status(_path) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
		return
	set_process(false)
	var serial := _loading_serial
	var index := _loading_index
	var panorama := ResourceLoader.load_threaded_get(_path) as Texture2D
	if panorama == null:
		push_error("Unable to load room %s" % _path)
	core.observe_room_loaded(serial, index, panorama != null)
	if panorama != null and int(core.get_snapshot()["requested_room"]) == index:
		_apply(index, panorama)
	_drain_core_commands()


func _apply(index: int, panorama: Texture2D) -> void:
	var sky := environment.sky.sky_material as PanoramaSkyMaterial
	sky.panorama = panorama
	room = index
	video.set_screen(SCREENS[index])
	room_changed.emit(room)
	if video.get_projection() == VideoNode.SURFACES.PLANE:
		recenter()


func recenter() -> void:
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return
	if not get_viewport().use_xr:
		camera.rotation = Vector3(0.045, 0, 0)
	var yaw := camera.global_rotation.y
	# Godot places the texture seam at -Z. Blender renders forward at U = 0.5.
	environment.sky_rotation = Vector3(0, core.sky_yaw_for_camera_yaw(yaw), 0)
	video.orient_screen(yaw)
