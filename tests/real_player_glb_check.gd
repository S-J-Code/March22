extends Node

var failures := 0

func check(c: bool, label: String) -> void:
	print(("OK " if c else "FAIL ") + label)
	if not c:
		failures += 1

func _ready() -> void:
	var scene := load("res://scenes/player.tscn") as PackedScene
	var player := scene.instantiate() as PlayerController
	add_child(player)
	player.set_physics_process(false)
	await get_tree().process_frame
	await get_tree().process_frame
	check(player._model_rig is PlayerModelRigGLB and player._model_rig.is_glb, "player scene loads real GLB")
	check(player.collision_layer == 4, "player physics layer is unchanged")
	check(player._model_rig._backpack_node != null and player._model_rig._ore_canister_node != null and player._model_rig._slag_canister_node != null, "backpack and canisters are built")
	player.queue_free()
	await get_tree().process_frame
	print("FAILURES: ", failures)
	get_tree().quit(failures)
