extends Node3D

const EMITTER := 0.058
const MISS_LENGTH := 0.42

@onready var beam: MeshInstance3D = $Beam
@onready var cursor: MeshInstance3D = $Cursor
@onready var _light: ShaderMaterial = beam.material_override as ShaderMaterial
@onready var _reticle: ShaderMaterial = cursor.material_override as ShaderMaterial


func aim_at_panel(hit: Vector3, panel_basis: Basis, on_panel: bool) -> void:
	var length := global_position.distance_to(hit) - EMITTER if on_panel else MISS_LENGTH
	beam.visible = length > 0.0
	if beam.visible:
		beam.scale.y = length
		beam.position.z = -EMITTER - length * 0.5
	if on_panel != cursor.visible:
		_light.set_shader_parameter(&"on_panel", on_panel)
		cursor.visible = on_panel
	if on_panel:
		cursor.global_transform = Transform3D(panel_basis, hit + panel_basis.z * 0.002)


func set_pressed(pressed: bool) -> void:
	_reticle.set_shader_parameter(&"pressed", pressed)
