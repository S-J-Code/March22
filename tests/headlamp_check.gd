extends Node

var failures: int = 0


func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error(message)


func _ready() -> void:
	var rig := PlayerModelRigGLB.new()
	add_child(rig)
	var light := SpotLight3D.new()
	add_child(light)
	light.light_energy = 8.0
	rig.sync_headlamp(light, 8.0)
	check(rig._headlamp_material != null, "Headlamp exists")
	if rig._headlamp_material != null:
		check(rig._headlamp_material.emission_enabled, "Headlamp lights up")
		light.light_energy = 2.0
		rig.sync_headlamp(light, 8.0)
		check(is_equal_approx(rig._headlamp_material.emission_energy_multiplier, 0.75), "Headlamp follows beam dimming")
		light.visible = false
		rig.sync_headlamp(light, 8.0)
		check(not rig._headlamp_material.emission_enabled, "Headlamp switches off")
		light.visible = true
		rig.set_suit_powered(false)
		rig.sync_headlamp(light, 8.0)
		check(rig._headlamp_material.emission_enabled, "Headlamp follows beam independently of suit lighting")
	print("Headlamp check: %s" % ("PASS" if failures == 0 else "FAIL"))
	get_tree().quit(0 if failures == 0 else 1)
