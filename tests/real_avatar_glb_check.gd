extends Node

var failures := 0

func check(c: bool, label: String) -> void:
	print(("OK " if c else "FAIL ") + label)
	if not c:
		failures += 1

func _ready() -> void:
	var avatar := (load("res://scenes/network_player_avatar.tscn") as PackedScene).instantiate()
	add_child(avatar)
	await get_tree().process_frame
	await get_tree().process_frame
	var rig: PlayerModelRigGLB = avatar.get("model_rig") as PlayerModelRigGLB
	check(rig != null and rig.is_glb, "network avatar uses real GLB")
	if rig == null or not rig.is_glb:
		get_tree().quit(1)
		return
	avatar.apply_network_pose(Vector3.ZERO, 0.0)
	for i in 5:
		await get_tree().process_frame
	check(rig._anim.current_animation == "Idle_Relaxed", "network avatar plays idle when standing")
	avatar.apply_network_pose(Vector3(0, 0, -2), 0.0, true, true)
	for i in 5:
		await get_tree().process_frame
	check(rig._anim.current_animation == "Walking", "network position updates animate walking")
	avatar.apply_network_death(Vector3.ZERO)
	check(avatar.is_network_dead, "network death state applied")
	avatar.apply_network_revive(Vector3.ZERO)
	check(not avatar.is_network_dead, "network revive state applied")
	avatar.queue_free()
	await get_tree().process_frame
	print("FAILURES: ", failures)
	get_tree().quit(failures)
