extends MeshInstance3D
class_name MenuView

const AimPointer = preload("res://scenes/aim_pointer.gd")

@onready var viewport: SubViewport = $SubViewport
@export var resolution: Vector2i = Vector2i(1280, 800)
var pointer: AimPointer
var _hit_position := Vector3.ZERO
var _mouse_position := Vector2(-1, -1)
var _pressed: bool = false
var _last_click: int = -1000
var _last_position := Vector2.ZERO


func _ready() -> void:
	viewport.size = resolution


func _panel_pixel(origin: Vector3, direction: Vector3) -> Vector2:
	var hit: Variant = Plane(global_basis.z, global_position).intersects_ray(origin, direction)
	if hit == null:
		return Vector2(-1, -1)
	_hit_position = hit
	var local := to_local(_hit_position)
	var quad := mesh as QuadMesh
	if quad == null:
		return Vector2(-1, -1)
	var uv := Vector2(local.x, -local.y) / quad.size + Vector2(0.5, 0.5)
	if not Rect2(0, 0, 1, 1).has_point(uv):
		return Vector2(-1, -1)
	return uv * Vector2(resolution)


func _move_to(pixel: Vector2) -> void:
	if pixel == _mouse_position:
		return
	var event := InputEventMouseMotion.new()
	event.position = pixel
	event.global_position = pixel
	event.relative = pixel - _mouse_position
	event.button_mask = MOUSE_BUTTON_MASK_LEFT if _pressed else 0
	_mouse_position = pixel
	viewport.push_input(event, true)


func _point_mouse(pos: Vector2) -> void:
	var camera := get_viewport().get_camera_3d()
	if camera != null:
		_move_to(_panel_pixel(camera.project_ray_origin(pos), camera.project_ray_normal(pos)))


func _process(_delta: float) -> void:
	if pointer != null:
		update_pointer()
	else:
		_point_mouse(get_viewport().get_mouse_position())


func cancel_pointer() -> void:
	_move_to(Vector2(-1, -1))
	press(false)


func update_pointer() -> void:
	if not pointer.is_visible_in_tree():
		cancel_pointer()
		return
	var pixel := _panel_pixel(pointer.global_position, -pointer.global_basis.z)
	_move_to(pixel)
	pointer.aim_at_panel(_hit_position, global_basis, pixel.x >= 0)


func _input(event: InputEvent) -> void:
	if pointer == null and event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		_point_mouse(event.position)
		press(event.pressed)


func press(pressed: bool = true) -> void:
	if _pressed == pressed or (pressed and _mouse_position.x < 0):
		return
	_pressed = pressed
	if pointer != null:
		pointer.set_pressed(pressed)
	var event := InputEventMouseButton.new()
	event.position = _mouse_position
	event.global_position = _mouse_position
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = pressed
	event.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
	if pressed:
		var now := Time.get_ticks_msec()
		event.double_click = now - _last_click < 500 and _last_position.distance_to(_mouse_position) < 12.0
		_last_click = now
		_last_position = _mouse_position
	viewport.push_input(event, true)


func _scroll(button: MouseButton) -> void:
	if _mouse_position.x < 0:
		return
	var event := InputEventMouseButton.new()
	event.position = _mouse_position
	event.button_index = button
	event.pressed = true
	viewport.push_input(event, true)
	event.pressed = false
	viewport.push_input(event, true)


func scroll_up() -> void:
	_scroll(MOUSE_BUTTON_WHEEL_UP)


func scroll_down() -> void:
	_scroll(MOUSE_BUTTON_WHEEL_DOWN)


func _unhandled_key_input(event: InputEvent) -> void:
	if event is InputEventKey:
		viewport.push_input(event, true)
