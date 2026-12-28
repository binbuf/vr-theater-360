extends Label3D

@export var time_left: float = 1.0

var percent: float = 100.0
var muted: bool = false


func set_level(volume_percent: float, is_muted: bool) -> void:
	percent = clampf(volume_percent, 0.0, 100.0)
	muted = is_muted
	if muted:
		text = "Muted"
		modulate = Color("a9b0ba")
		return
	var filled := int(round(percent / 10.0))
	var bar := ""
	for i in 10:
		bar += "█" if i < filled else "░"
	text = "Volume %d%%  %s" % [int(round(percent)), bar]
	modulate = Color.WHITE if percent < 100.0 else Color("f2c990")


func _process(delta: float) -> void:
	time_left -= delta
	if time_left < 0.0:
		visible = false
