extends Node3D

@onready var left_hand: XRController3D = $XROrigin3D/LeftHand
@onready var right_hand: XRController3D = $XROrigin3D/RightHand

@onready var camera: XRCamera3D = $XROrigin3D/XRCamera3D

@onready var left_hand_mesh: MeshInstance3D = $XROrigin3D/LeftHand/MeshInstance3D
@onready var right_hand_mesh: MeshInstance3D = $XROrigin3D/RightHand/MeshInstance3D



func _on_left_hand_tracking_changed(tracking: bool) -> void:
	left_hand.visible = tracking


func _on_right_hand_tracking_changed(tracking: bool) -> void:
	right_hand.visible = tracking
