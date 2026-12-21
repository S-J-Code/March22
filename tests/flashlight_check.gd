extends SceneTree

func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var db := root.get_node("GameDB")
	var errors: PackedStringArray = db.validate_all()
	if not errors.is_empty():
		printerr(errors)
		quit(1)
		return
	var data: Dictionary = db.get_weapon("flashlight")
	var lamp: Node = load("res://scripts/player/flashlight_component.gd").new()
	var suit: Node = load("res://scripts/player/suit_survival_component.gd").new()
	var main := SpotLight3D.new()
	var spill := SpotLight3D.new()
	lamp.configure({})
	lamp.tick(1.0, true, suit, null, 1.0)
	lamp.bind_lights(main, spill)
	lamp.configure(data)
	var initial: float = suit.battery
	lamp.tick(1.0, true, suit, null, 1.0)
	var ok := is_equal_approx(main.spot_range, data.spot_range) and is_equal_approx(main.spot_angle, data.spot_angle_deg)
	ok = ok and is_equal_approx(main.light_energy, data.main_energy) and is_equal_approx(spill.light_energy, data.spill_energy)
	ok = ok and is_equal_approx(suit.battery, initial - data.battery_drain_per_sec)
	var remaining: float = suit.battery
	lamp.tick(1.0, false, suit, null, 1.0)
	ok = ok and not main.visible and not spill.visible and suit.battery == remaining
	suit.battery = data.low_battery_threshold / 2.0
	lamp.tick(0.0, true, suit, null, 1.0)
	ok = ok and main.visible and is_equal_approx(main.light_energy, data.main_energy / 2.0)
	suit.battery = 0.0
	lamp.tick(1.0, true, suit, null, 1.0)
	ok = ok and not main.visible and not spill.visible
	for node: Node in [lamp, suit, main, spill]:
		node.free()
	print("flashlight_check: ", ok)
	quit(0 if ok else 1)
