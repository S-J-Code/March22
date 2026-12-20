extends Node

const Adaptation = preload("res://scripts/world/visual_adaptation.gd")
const Atmosphere = preload("res://scripts/world/atmosphere_controller.gd")
var failures: int = 0

func check(condition: bool, label: String) -> void:
	print(("OK " if condition else "FAIL ") + label)
	if not condition:
		failures += 1


func _ready() -> void:
	check(is_zero_approx(Adaptation.surface_response(2.0, 1.0, 0.0, 4.0)), "unlit surface")
	check(Adaptation.surface_response(2.0, 1.0, 7.5, 4.0) > 0.8, "near lit surface")
	check(is_zero_approx(Adaptation.surface_response(19.0, 1.0, 7.5, 4.0)), "distant surface")
	check(is_zero_approx(Adaptation.surface_response(2.0, -1.0, 7.5, 4.0)), "back face")
	var attack: float = Adaptation.advance(0.0, 1.0, 1.0, 0.7, 3.5)
	var recovery: float = Adaptation.advance(1.0, 0.0, 1.0, 0.7, 3.5)
	check(attack > 1.0 - recovery, "faster response than recovery")
	check(is_equal_approx(Adaptation.exposure(1.0, 0.0, 0.18), 1.0), "baseline preserved")
	check(Adaptation.exposure(1.0, 2.0, 0.18) >= pow(2.0, -0.18) - 0.00001, "darkening bounded")
	check(Adaptation.exposure(1.0, -1.0, 0.18) <= 1.0, "no exposure boost")
	var wall := StaticBody3D.new()
	wall.position = Vector3(0.0, 0.0, -3.0)
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	wall.add_child(shape)
	add_child(wall)
	var lamp := SpotLight3D.new()
	lamp.light_energy = 7.5
	lamp.spot_range = 19.0
	add_child(lamp)
	var atmosphere := Atmosphere.new()
	atmosphere._wall_lamp = lamp
	atmosphere._current_level = 1
	add_child(atmosphere)
	await get_tree().physics_frame
	await get_tree().physics_frame
	await get_tree().physics_frame
	check(atmosphere._adaptation_target > 0.8, "terrain ray samples nearby lit wall")
	lamp.visible = false
	await get_tree().physics_frame
	await get_tree().physics_frame
	check(is_zero_approx(atmosphere._adaptation_target), "lamp off clears target")
	atmosphere._current_level = 0
	lamp.visible = true
	await get_tree().physics_frame
	await get_tree().physics_frame
	check(is_zero_approx(atmosphere._adaptation_target), "base disables sampling")
	get_tree().quit(failures)
