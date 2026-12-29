extends WorldEnvironment

signal room_changed(index: int)

const ROOMS: Array[String] = ["theater", "living", "patio"]
const STANDING_EYE := 1.65
const SEATED_EYE := 1.26
## Screen width, centre above the viewer and viewing distance, in Blender metres.
const SCREENS: Array[Vector3] = [
	Vector3(3.92, 0.388, 4.16),
	Vector3(2.48, 0.244, 3.744),
	Vector3(5.68, 0.828, 7.848),
]

const CMD_LOAD_ROOM := 0

var room: int = -1
var core: HomeCoreAdapter = null
var _backdrop: MeshInstance3D
var _seat_material: ShaderMaterial
var _room_fade: Tween
var _room_energy: float
var _loading_serial: int = 0
var _loading_index: int = -1
var _path: String = ""
@onready var video: VideoNode = $"../VideoNode"


func _screen(index: int) -> Vector3:
	var screen := SCREENS[index]
	if OS.has_feature("web"):
		screen.y -= STANDING_EYE - SEATED_EYE
	return screen


func _ready() -> void:
	_room_energy = environment.background_energy_multiplier
	if core == null:
		core = HomeCoreAdapter.new()
	var screens := PackedVector3Array()
	for index in SCREENS.size():
		screens.append(_screen(index))
	core.configure(screens, -1)
	set_process(false)


func set_immersive(active: bool) -> void:
	# Dim only the environment. Unshaded media, controls and HUD stay visible.
	# A switch between immersive surfaces leaves the existing fade untouched.
	if _room_fade != null and _room_fade.is_valid():
		_room_fade.kill()
	environment.background_mode = Environment.BG_SKY
	if _backdrop != null:
		_backdrop.visible = get_viewport().use_xr
	var energy := 0.0 if active else _room_energy
	_room_fade = create_tween().set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_room_fade.tween_method(_set_brightness, environment.background_energy_multiplier, energy, 0.25)
	if active:
		_room_fade.tween_callback(_hide_panorama)


func _set_brightness(energy: float) -> void:
	environment.background_energy_multiplier = energy
	if _seat_material != null:
		_seat_material.set_shader_parameter(&"brightness", energy)


func _hide_panorama() -> void:
	if _backdrop != null:
		_backdrop.hide()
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
	var tier := "mobile" if OS.has_feature("mobile") else "desktop"
	if OS.has_feature("web"):
		tier = "standing"
	_path = "res://assets/home/%s/%s.jpg" % [tier, ROOMS[index]]
	if room == -1 or OS.has_feature("web"):
		var panorama := load(_path) as Texture2D
		core.observe_room_loaded(serial, index, panorama != null)
		if panorama != null:
			_apply(index, panorama)
		else:
			push_error("Unable to load room %s" % _path)
		_drain_core_commands()
	elif ResourceLoader.load_threaded_request(_path, "Texture2D") == OK:
		_loading_serial = serial
		_loading_index = index
		set_process(true)
	else:
		core.observe_room_loaded(serial, index, false)
		_drain_core_commands()


func _process(_delta: float) -> void:
	if _backdrop != null and _backdrop.visible:
		_position_backdrop()
	if _loading_index < 0:
		return
	if ResourceLoader.load_threaded_get_status(_path) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
		return
	set_process(_backdrop != null)
	var serial := _loading_serial
	var index := _loading_index
	_loading_index = -1
	var panorama := ResourceLoader.load_threaded_get(_path) as Texture2D
	if panorama == null:
		push_error("Unable to load room %s" % _path)
	core.observe_room_loaded(serial, index, panorama != null)
	if panorama != null and int(core.get_snapshot()["requested_room"]) == index:
		_apply(index, panorama)
	_drain_core_commands()


func _create_backdrop() -> void:
	var grid := SphereMesh.new()
	grid.radial_segments = 320
	grid.rings = 159
	_seat_material = ShaderMaterial.new()
	_seat_material.shader = preload("res://material/seat.gdshader")
	_backdrop = MeshInstance3D.new()
	_backdrop.mesh = grid
	_backdrop.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_backdrop.material_override = _seat_material
	add_child(_backdrop)
	_position_backdrop()
	set_process(true)


func _position_backdrop() -> void:
	var camera := get_viewport().get_camera_3d()
	if camera != null:
		_backdrop.global_position = camera.global_position


func _apply(index: int, panorama: Texture2D) -> void:
	var sky := environment.sky.sky_material as PanoramaSkyMaterial
	sky.panorama = panorama
	room = index
	set_xr_backdrop(get_viewport().use_xr)
	video.set_screen(_screen(index))
	room_changed.emit(room)
	if video.get_projection() == VideoNode.SURFACES.PLANE:
		recenter()


func set_xr_backdrop(enabled: bool) -> void:
	# WebXR can start after the flat room has already loaded.
	if not enabled or room < 0:
		if _backdrop != null:
			_backdrop.hide()
		return
	if _backdrop == null:
		_create_backdrop()
	var tier := "standing" if OS.has_feature("web") else "depth"
	var depth := load("res://assets/home/%s/%s.png" % [tier, ROOMS[room]]) as Texture2D
	var sky := environment.sky.sky_material as PanoramaSkyMaterial
	_seat_material.set_shader_parameter(&"seat_depth", depth)
	_seat_material.set_shader_parameter(&"panorama", sky.panorama)
	_set_brightness(environment.background_energy_multiplier)
	_backdrop.visible = environment.background_mode == Environment.BG_SKY


func recenter() -> void:
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return
	if not get_viewport().use_xr:
		camera.rotation = Vector3.ZERO if OS.has_feature("web") else Vector3(0.045, 0, 0)
	var yaw := camera.global_rotation.y
	# Godot places the texture seam at -Z. Blender renders forward at U = 0.5.
	environment.sky_rotation = Vector3(0, core.sky_yaw_for_camera_yaw(yaw), 0)
	if _backdrop != null:
		_backdrop.rotation.y = yaw
	video.orient_screen(yaw)
