extends Node

var failures := 0

func check(condition: bool, label: String) -> void:
	print(("OK " if condition else "FAIL ") + label)
	if not condition:
		failures += 1

func _ready() -> void:
	var rig := PlayerModelRigGLB.new()
	add_child(rig)
	await get_tree().process_frame
	check(rig.is_glb and rig.clips.get("idle", "") == "Idle_Relaxed" and rig._anim.current_animation == "Idle_Relaxed", "player uses custom idle")
	var clip := rig._anim.get_animation("Idle_Relaxed")
	check(clip != null and clip.loop_mode == Animation.LOOP_LINEAR and is_equal_approx(clip.length, 8.0), "idle is an eight-second loop")
	var skel := rig._skel
	var names := ["mixamorig_LeftUpLeg", "mixamorig_LeftLeg", "mixamorig_LeftFoot", "mixamorig_RightUpLeg", "mixamorig_RightLeg", "mixamorig_RightFoot"]
	rig.update_animation_v2(0.1, Vector3(1, 0, 0), Vector3.FORWARD, false, true, 0.0)
	rig._anim.seek(0.3, true)
	check(rig._anim.current_animation == "Walking", "walking starts")
	rig.update_animation_v2(0.1, Vector3.ZERO, Vector3.FORWARD, false, true, 0.0)
	rig._anim.advance(0.4)
	rig._anim.advance(0.4)
	var legs_idle := true
	for name in names:
		var index := skel.find_bone(name)
		var track := clip.find_track(NodePath("Armature/Skeleton3D:" + name), Animation.TYPE_ROTATION_3D)
		var expected := clip.rotation_track_interpolate(track, rig._anim.current_animation_position)
		if absf(skel.get_bone_pose_rotation(index).dot(expected)) < 0.9999:
			legs_idle = false
	check(rig._anim.current_animation == "Idle_Relaxed" and legs_idle, "walking returns to the authored idle pose")
	rig.set_equipped_tool(PlayerModelRig.EquippedTool.DRILL)
	for i in 40:
		rig.update_animation_v2(1.0 / 60.0, Vector3.ZERO, Vector3.FORWARD, false, true, 0.0)
		await get_tree().process_frame
	check(rig._arm_weight > 0.99 and rig._drill_node.visible and rig._drill_node.get_node_or_null("DisintegratorModel") != null, "equipped drill keeps arm pose")
	rig.set_back_containers(true, 0.75, true, 0.25, true)
	check(rig._backpack_node.visible and rig._ore_canister_node.visible and rig._slag_canister_node.visible and is_equal_approx(rig._ore_liquid_mesh.scale.y, 0.75) and is_equal_approx(rig._slag_liquid_mesh.scale.y, 0.25), "separate canisters still work")
	rig.set_equipped_tool(PlayerModelRig.EquippedTool.NONE)
	for i in 40:
		rig.update_animation_v2(1.0 / 60.0, Vector3.ZERO, Vector3.FORWARD, false, true, 0.0)
		await get_tree().process_frame
	check(rig._arm_weight < 0.01 and rig._anim.current_animation == "Idle_Relaxed", "unequipped hands return to idle")
	var zombie := PlayerZombie.new()
	add_child(zombie)
	await get_tree().process_frame
	var zombie_rig := zombie._rig as PlayerModelRigGLB
	check(zombie_rig != null and not zombie_rig.use_custom_idle and not zombie_rig.clips.has("idle"), "zombie retains previous idle")
	for i in 10:
		zombie_rig.update_zombie_animation(0.05, 2.0, false, false, 0.0)
		await get_tree().process_frame
	check(zombie_rig._anim.current_animation == "Walking", "zombie uses its walk clip")
	for i in 25:
		zombie_rig.update_zombie_animation(0.05, 0.0, false, false, 0.0)
		await get_tree().process_frame
	check(not zombie_rig._anim.is_playing() and zombie_rig._motion.weight == 1.0, "zombie switches from walk to procedural idle")
	PlayerModelRigGLB.idle_animation_path = "res://missing_idle_test.tres"
	var fallback := PlayerModelRigGLB.new()
	add_child(fallback)
	await get_tree().process_frame
	check(fallback.is_glb and not fallback.clips.has("idle") and fallback._motion.weight == 1.0, "missing idle uses procedural pose")
	var ankle: int = fallback._legs[0].foot
	var start: Vector3 = fallback._posed[ankle].origin
	for i in 30:
		fallback.update_animation_v2(0.05, Vector3.ZERO, Vector3.FORWARD, false, true, 0.0)
		await get_tree().process_frame
	check(fallback._posed[ankle].origin.distance_to(start) < 0.003, "modifier pose does not accumulate across frames")
	PlayerModelRigGLB.idle_animation_path = "res://animations/player_idle.tres"
	print("FAILURES: ", failures)
	get_tree().quit(failures)
