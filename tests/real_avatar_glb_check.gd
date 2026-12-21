extends Node

var failures := 0

func check(c: bool, label: String) -> void:
	print(("OK " if c else "FAIL ") + label)
	if not c:
		failures += 1

func _ready() -> void:
	var avatar := (load("res://scenes/network_player_avatar.tscn") as PackedScene).instantiate()
	var scene_rig := avatar.get_node_or_null("Visuals/RemoteModelRig") as PlayerModelRigGLB
	check(scene_rig != null and scene_rig.scene_file_path == "res://scenes/player_model_rig.tscn",
		"avatar scene instances the shared rig before entering the tree")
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
	rig.position.y += 0.25
	avatar.apply_network_revive(Vector3.ZERO)
	check(not avatar.is_network_dead, "network revive state applied")
	check(rig == scene_rig and is_equal_approx(rig.position.y, -0.8), "revive restores the scene rig at foot level")
	avatar.queue_free()
	await get_tree().process_frame

	var original_model_path := PlayerModelRigGLB.model_path
	PlayerModelRigGLB.model_path = "res://missing_player_model_for_test.glb"
	var fallback := preload("res://scenes/player_model_rig.tscn").instantiate() as PlayerModelRigGLB
	add_child(fallback)
	PlayerModelRigGLB.model_path = original_model_path
	check(not fallback.is_glb and fallback._hips != null, "shared scene builds a procedural rig when GLB is missing")
	fallback.queue_free()
	await get_tree().process_frame
	print("FAILURES: ", failures)
	get_tree().quit(failures)
