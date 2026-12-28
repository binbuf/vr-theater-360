extends Node3D

@onready var left_hand: XRController3D = $XROrigin3D/LeftHand
@onready var right_hand: XRController3D = $XROrigin3D/RightHand

@onready var camera: XRCamera3D = $XROrigin3D/XRCamera3D


func _on_left_hand_tracking_changed(tracking: bool) -> void:
	left_hand.visible = tracking


func _on_right_hand_tracking_changed(tracking: bool) -> void:
	right_hand.visible = tracking
