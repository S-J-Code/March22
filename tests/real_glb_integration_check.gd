extends SceneTree

var fails: int = 0

func check(condition: bool, message: String) -> void:
	print(("OK " if condition else "FAIL ") + message)
	if not condition:
		fails += 1

func tick(r: PlayerModelRigGLB, velocity: Vector3, sprint: bool = false) -> void:
	r.update_animation_v2(0.05, velocity, Vector3.FORWARD, sprint, true, 0.0)
	await process_frame
	await process_frame

func _initialize() -> void:
	PlayerModelRigGLB.model_path = "res://assets/models/player/player.glb"
	var r := PlayerModelRigGLB.new()
	root.add_child(r)
	await process_frame
	await process_frame
	check(r.is_glb, "real GLB loads with the required skeleton")
	if not r.is_glb:
		quit(1)
		return
	check(r.clips.get("walk") == "Walking", "Walking selected, not Unsteady_Walk")
	check(r.clips.get("run") == "Running", "Running selected")
	check(r.clips.get("death") == "Dead", "Dead selected")
	check(not r.clips.has("idle") and r._clip == "@rest" and not r._anim.is_playing(), "missing idle uses static rest pose")
	for key in ["walk", "run"]:
		var a: Animation = r._anim.get_animation(r.clips[key])
		var locked := false
		for t in a.get_track_count():
			if a.track_get_type(t) != Animation.TYPE_POSITION_3D or not String(a.track_get_path(t)).ends_with(":mixamorig_Hips"):
				continue
			var first: Vector3 = a.track_get_key_value(t, 0)
			locked = true
			for k in a.track_get_key_count(t):
				var v: Vector3 = a.track_get_key_value(t, k)
				if not is_equal_approx(v.x, first.x) or not is_equal_approx(v.z, first.z):
					locked = false
		check(locked and a.loop_mode == Animation.LOOP_LINEAR, key + " loops in place")
	await tick(r, Vector3(0, 0, -3))
	check(r._anim.current_animation == "Walking" and r._anim.is_playing(), "forward walking plays")
	await tick(r, Vector3(0, 0, -5), true)
	check(r._anim.current_animation == "Running" and r._anim.is_playing(), "sprinting plays")
	await tick(r, Vector3.ZERO)
	check(r._clip == "@rest" and not r._anim.is_playing(), "stopping returns to static rest pose")
	check(r._head_sock.find_children("*", "MeshInstance3D", true, false).is_empty(), "no extra procedural helmet lamps")
	check(r._backpack_node.position.x > 0.03 and r._ore_canister_node.position.x > -0.20 and r._slag_canister_node.position.x > -0.20, "backpack and canisters shifted inward")
	r.set_equipped_tool(PlayerModelRig.EquippedTool.PICKAXE)
	await tick(r, Vector3.ZERO)
	var tip: int = r._skel.find_bone("mixamorig_RightHandMiddle4")
	var wrist: Vector3 = r._skel.global_transform * r._posed[r._bones["hand_r"]].origin
	var end: Vector3 = r._skel.global_transform * r._posed[tip].origin
	var palm: Vector3 = wrist.lerp(end, 0.45)
	check(palm.distance_to(r._pickaxe_node.to_global(Vector3(0.0, -0.03, 0.0))) < 0.02, "pickaxe grip is at the palm")
	var held := ItemData.new()
	held.id = "dynamite"
	held.item_type = ItemData.ItemType.DYNAMITE
	r.set_equipped_tool(PlayerModelRig.EquippedTool.ITEM)
	r.set_held_item(held)
	await tick(r, Vector3.ZERO)
	wrist = r._skel.global_transform * r._posed[r._bones["hand_r"]].origin
	end = r._skel.global_transform * r._posed[tip].origin
	palm = wrist.lerp(end, 0.45)
	check(palm.distance_to(r._held_item_node.to_global(Vector3(0.0, 0.02, -0.10))) < 0.02, "dynamite grip is at the palm")
	r.play_death_fall()
	await process_frame
	check(r._anim.current_animation == "Dead", "death animation plays")
	r.reset_death_pose()
	check(r._clip == "@rest" and not r._anim.is_playing(), "revive returns to static pose")
	var z := PlayerModelRigGLB.new()
	root.add_child(z)
	await process_frame
	await process_frame
	z.apply_zombie_visuals()
	var mesh := z._model.find_children("*", "MeshInstance3D", true, false)[0] as MeshInstance3D
	var before_mesh := mesh.mesh
	var before: int = before_mesh.surface_get_arrays(0)[Mesh.ARRAY_INDEX].size()
	var gib := z.cut_limb(z._arm_r)
	check(gib != null, "real GLB right arm yields a detached piece")
	if gib != null:
		var after: int = mesh.mesh.surface_get_arrays(0)[Mesh.ARRAY_INDEX].size()
		var piece_mesh := (gib.get_child(0) as MeshInstance3D).mesh
		var part: int = piece_mesh.surface_get_arrays(0)[Mesh.ARRAY_INDEX].size()
		check(after + part == before and part > 0, "arm triangles partition without loss")
		check(mesh.mesh != before_mesh, "cut replaces only this instance mesh")
		check(z.cut_limb(z._arm_r) == null, "same arm cannot be cut twice")
		gib.free()
	PlayerModelRigGLB.model_path = "res://absent.glb"
	var fallback := PlayerModelRigGLB.new()
	root.add_child(fallback)
	await process_frame
	check(not fallback.is_glb and fallback._hips != null, "missing GLB uses old rig")
	r.queue_free()
	z.queue_free()
	fallback.queue_free()
	await process_frame
	print("FAILURES: ", fails)
	quit(fails)
