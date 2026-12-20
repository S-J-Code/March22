extends Node

const Budget = preload("res://scripts/world/mine_light_budget.gd")


func _ready() -> void:
	var a := OmniLight3D.new()
	var b := OmniLight3D.new()
	add_child(a)
	add_child(b)
	a.position = Vector3.ZERO
	b.position = Vector3(12, 0, 0)
	Budget.register_light(a, 5.0, true)
	Budget.register_light(b, 1.0, true)
	var ok := a.light_energy == 0.0 and b.light_energy == 0.0 and not a.shadow_enabled and not b.shadow_enabled
	var cfg := {"light_limits": [1, 1, 1, 1], "shadow_limits": [1, 1, 1, 1], "light_fade_seconds": 0.25}
	Budget.update(get_tree(), Vector3.ZERO, cfg, 1.0)
	ok = ok and a.shadow_enabled and not b.shadow_enabled and a.light_energy > 0.0 and b.light_energy == 0.0
	Budget.request_energy(b, 3.0)
	ok = ok and b.light_energy == 0.0
	a.hide()
	Budget.update(get_tree(), b.global_position, cfg, 0.125)
	ok = ok and b.light_energy > 0.0 and b.light_energy < 3.0 and b.shadow_enabled
	Budget.update(get_tree(), b.global_position, cfg, 1.0)
	ok = ok and is_equal_approx(b.light_energy, 3.0)
	print("Mine light budget: ", "PASS" if ok else "FAIL")
	get_tree().quit(0 if ok else 1)
