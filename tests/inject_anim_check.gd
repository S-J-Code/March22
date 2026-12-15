extends SceneTree
# godot --headless --script res://tests/inject_anim_check.gd

var fails := 0


func _initialize() -> void:
	await process_frame
	await check_pose(PlayerModelRig.new(), false)
	for left in [false, true]:
		await check_pose(PlayerModelRigGLB.new(), left)
	await check_use()
	print("inject_anim_check fails=", fails)
	quit(fails)


func check_pose(rig: PlayerModelRig, left: bool) -> void:
	root.add_child(rig)
	await process_frame
	var glb := rig as PlayerModelRigGLB
	if glb:
		glb.set_left_hand(left)
	for kind in [ItemData.ItemType.INJECTOR_ADRENALINE, ItemData.ItemType.INJECTOR_COAGULANT]:
		var item := ItemData.new()
		item.item_type = kind
		rig.set_held_item(item)
		for i in 55:
			rig.set_action_anim(PlayerModelRig.ActionAnim.INJECT, i / 54.0)
			rig.update_animation_v2(1.0 / 60.0, Vector3.ZERO, Vector3.FORWARD, false, true, 0.0)
			await process_frame
			var target := rig._forearm_l.to_global(Vector3(0, -0.19, 0))
			if glb:
				var side := "r" if left else "l"
				var elbow := glb._posed[glb._bones["forearm_" + side]].origin
				var wrist := glb._posed[glb._bones["hand_" + side]].origin
				target = glb._skel_to_rig() * elbow.lerp(wrist, 0.71)
			var tip := rig._held_item_node.to_global(Vector3(0, 0.02, -0.225))
			check(rig._held_item_node.visible, "Hidden injector")
			if i in [15, 48]:
				check(tip.distance_to(target) > 0.14, "No approach or withdrawal")
			if i in [27, 34]:
				check(tip.distance_to(target) < 0.085, "Missed forearm %s" % tip.distance_to(target))
		rig.set_action_anim(PlayerModelRig.ActionAnim.NONE)
		check(not rig._held_item_node.visible, "Injector still visible")
	rig.queue_free()


func check(ok: bool, message: String) -> void:
	if not ok:
		fails += 1
		push_error(message)


func check_use() -> void:
	var sound = load("res://scripts/audio/sound_manager.gd").new()
	root.add_child(sound)
	var floor_body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(12, 0.2, 12)
	shape.shape = box
	floor_body.add_child(shape)
	floor_body.position.y = -0.1
	root.add_child(floor_body)
	var player = load("res://scenes/player.tscn").instantiate()
	player.position.y = 0.8
	root.add_child(player)
	player.set_physics_process(false)
	player.inventory = InventoryComponent.new()
	player.survival = load("res://scripts/player/suit_survival_component.gd").new()
	player.add_child(player.inventory)
	player.add_child(player.survival)
	await process_frame
	var rig: PlayerModelRigGLB = player._model_rig
	var count := 0
	for buff in ["adrenaline", "coagulant", "echolocator"]:
		if buff == "coagulant":
			player.survival.set_environment(SuitSurvivalComponent.EnvKind.MINE, 1.0)
			player.survival.oxygen = 0.0
			player.survival._process(0.01)
		var item: ItemData = root.get_node("GameDB").make_item_data("injector_" + buff)
		player.inventory.set_slot_direct("belt", 0, {"item": item, "count": 1, "meta": {}})
		player.use_slot_item("belt", 0)
		player._tick_timed_action(0.2)
		player._cancel_timed_action()
		check(not player.survival.has_buff(buff), "Buff after cancellation")
		check(player.inventory.get_slot("belt", 0).item == item, "Consumed on cancellation")
		player.use_slot_item("belt", 0)
		var audio_index: int = sound._idx_2d
		sound._last_3d_player = null
		for i in 55:
			player._tick_timed_action(1.0 / 60.0)
			player._sync_held_item_visual()
			rig.set_action_anim(player._action_anim, minf((i + 1) / 54.0, 1.0))
			rig.update_animation_v2(1.0 / 60.0, Vector3.ZERO, Vector3.FORWARD, false, true, 0.0)
			await process_frame
			if i == 15:
				check(sound._idx_2d == audio_index, "Premature sound")
			if i == 25:
				check(sound._idx_2d == audio_index + 1, "No sound on contact")
				check(sound._pool_2d[audio_index].stream == sound._streams["injector_use"], "Wrong sound")
				check(rig._held_key.begins_with(item.id), "Wrong action item")
		check(sound._idx_2d == audio_index + 1, "Repeated injection sound")
		count += 1
		check(player.survival.has_buff(buff), "Missing " + buff)
		check(player.inventory.get_slot("belt", 0).item == null, "Not consumed")
		var bodies := rig.find_children("*", "RigidBody3D", false, false)
		check(bodies.size() == count, "Wrong number of spent injectors")
		for i in 65:
			await physics_frame
		check(sound._last_3d_player != null and sound._last_3d_player.stream == sound._streams["drop_rock"], "Missing landing sound")
		for body in bodies:
			check(body.global_position.y > 0 and body.global_position.y < 0.12, "Missed floor")
	sound.queue_free()
	player.queue_free()
	floor_body.queue_free()
	await process_frame
