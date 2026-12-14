extends Node

var failures := 0

func check(condition: bool, label: String) -> void:
	print(("OK " if condition else "FAIL ") + label)
	if not condition:
		failures += 1

func _ready() -> void:
	var preview_scene := (load("res://scenes/player_hand_attachments.tscn") as PackedScene).instantiate() as Node3D
	add_child(preview_scene)
	var rig := PlayerModelRigGLB.new()
	add_child(rig)
	await get_tree().process_frame
	await get_tree().process_frame
	check(rig.is_glb, "uses GLB player")
	check(rig._hand_scene_grips.size() == 14, "reads all 14 grips")
	for child in preview_scene.get_node("HandSpace").get_children():
		var node := child as Node3D
		if node == null or not node.name.begins_with("Grip_"):
			continue
		var preview := node.get_node("Preview") as Node3D
		var composed := node.transform * preview.transform
		check(rig._hand_scene_grips.has(String(node.name)) and (rig._hand_scene_grips[String(node.name)] as Transform3D).is_equal_approx(composed), String(node.name) + " keeps grip and preview transforms")
	var left_scene := (load("res://scenes/player_left_hand_attachments.tscn") as PackedScene).instantiate()
	for grip: Node3D in left_scene.get_node("HandSpace").get_children():
		var preview := grip.get_node("Preview") as Node3D
		var expected := grip.transform * preview.transform
		check((rig._left_grips[String(grip.name)] as Transform3D).is_equal_approx(expected), "left hand " + String(grip.name))
	left_scene.free()
	check(rig._backpack_node.get_node_or_null("BackpackModel") != null, "backpack model attached")
	var group := preview_scene.get_node("BackEquipment") as Node3D
	var ref_to_rig := Transform3D(Basis.IDENTITY, Vector3(0, 0.88, 0))
	check((ref_to_rig * rig._backpack_node.transform).is_equal_approx(group.transform), "back group matches editor")
	check((rig._backpack_node.get_node("BackpackModel") as Node3D).transform.is_equal_approx((group.get_node("BackpackModel") as Node3D).transform), "backpack model matches editor")
	check((ref_to_rig * rig._ore_canister_node.transform).is_equal_approx(group.transform * (group.get_node("OreCanister") as Node3D).transform), "ore canister matches editor")
	check((ref_to_rig * rig._slag_canister_node.transform).is_equal_approx(group.transform * (group.get_node("SlagCanister") as Node3D).transform), "slag canister matches editor")
	group.position += Vector3(0.075, 0.08, -0.02)
	group.rotation_degrees = Vector3(12, 18, -8)
	group.scale = Vector3.ONE * 0.92
	(group.get_node("BackpackModel") as Node3D).position = Vector3(0.02, 0.01, 0.03)
	(group.get_node("OreCanister") as Node3D).position += Vector3(-0.04, 0.02, 0.01)
	(group.get_node("SlagCanister") as Node3D).rotation_degrees = Vector3(0, 0, 7)
	var packed_test := PackedScene.new()
	check(packed_test.pack(preview_scene) == OK and ResourceSaver.save(packed_test, "user://backpack_test.tscn") == OK, "save adjusted preview scene")
	PlayerModelRigGLB.hand_scene_path = "user://backpack_test.tscn"
	var moved := PlayerModelRigGLB.new()
	add_child(moved)
	await get_tree().process_frame
	check((ref_to_rig * moved._backpack_node.transform).is_equal_approx(group.transform), "edited group applies to rig")
	check((moved._backpack_node.get_node("BackpackModel") as Node3D).transform.is_equal_approx((group.get_node("BackpackModel") as Node3D).transform), "edited backpack model applies to rig")
	check((ref_to_rig * moved._ore_canister_node.transform).is_equal_approx(group.transform * (group.get_node("OreCanister") as Node3D).transform), "edited ore and group apply together")
	check((ref_to_rig * moved._slag_canister_node.transform).is_equal_approx(group.transform * (group.get_node("SlagCanister") as Node3D).transform), "edited slag and group apply together")
	PlayerModelRigGLB.hand_scene_path = "res://scenes/player_hand_attachments.tscn"
	check(rig._drill_node.get_node_or_null("DisintegratorModel") != null, "drill model attached")
	var drill_preview := preview_scene.get_node_or_null("HandSpace/Grip_Drill/Preview/DisintegratorModel") as Node3D
	check(drill_preview != null and rig._drill_node.get_node("DisintegratorModel").transform.is_equal_approx(drill_preview.transform), "drill editor mount matches runtime")
	rig.set_held_item(GameDB.make_item_data("battery"))
	var battery := rig._held_item_node.get_node_or_null("BatteryModel") as Node3D
	var battery_preview := preview_scene.get_node_or_null("HandSpace/Grip_Battery/Preview/BatteryModel") as Node3D
	check(battery != null and battery_preview != null and battery.transform.is_equal_approx(battery_preview.transform), "battery editor mount matches runtime")
	rig.set_held_item(GameDB.make_item_data("flare"), true)
	check(rig._held_item_node.get_node_or_null("BatteryModel") == null and not rig._held_flare_rig.is_empty(), "switching to flare preserves effect")
	var flare_xf := (preview_scene.get_node("HandSpace/Grip_Flare") as Node3D).transform * (preview_scene.get_node("HandSpace/Grip_Flare/Preview") as Node3D).transform
	check(rig._held_item_node.transform.is_equal_approx(flare_xf), "flare uses saved preview offset")
	rig.set_held_item(GameDB.make_item_data("battery"))
	check(rig._held_item_node.get_node_or_null("BatteryModel") != null, "battery restored when switching back")
	rig.set_back_containers(true, 1.0, true, 0.3, true)
	check(rig._ore_canister_node.visible and rig._slag_canister_node.visible and is_equal_approx(rig._ore_liquid_mesh.scale.y, 1.0) and is_equal_approx(rig._slag_liquid_mesh.scale.y, 0.3), "two independently filled canisters")
	rig.set_back_containers(false, 0.0, true, 0.0, false)
	check(not rig._ore_canister_node.visible and rig._slag_canister_node.visible and not rig._backpack_node.visible, "equipment visibility remains independent")
	var previous_angle := rig._drill_bit.rotation.z
	var previous_glow := rig._drill_glow_mat.emission_energy_multiplier
	rig.update_animation_v2(0.1, Vector3.ZERO, Vector3.FORWARD, false, true, 0.0, true)
	check(not is_equal_approx(previous_angle, rig._drill_bit.rotation.z), "drill bit still spins")
	check(rig._drill_glow_mat.emission_energy_multiplier > previous_glow, "drill glow responds to activity")
	PlayerModelRigGLB.model_path = "res://no-such-player.glb"
	var fallback := PlayerModelRigGLB.new()
	add_child(fallback)
	await get_tree().process_frame
	check(not fallback.is_glb and fallback._backpack_node.get_node_or_null("BackpackModel") == null, "procedural rig unchanged when player GLB missing")
	PlayerModelRigGLB.model_path = "res://assets/models/player/player.glb"
	for item_id in ["backpack_basic", "tool_drill", "battery"]:
		var icon_model := ItemIconBaker.build_item_model(item_id)
		var nodes := icon_model.find_children("*", "MeshInstance3D", true, false)
		var textured := false
		for entry in nodes:
			var mesh := entry as MeshInstance3D
			for n in mesh.mesh.get_surface_count():
				var mat := mesh.get_active_material(n) as BaseMaterial3D
				if mat != null and mat.albedo_texture != null:
					textured = true
		check(textured, item_id + " world and inspection use textured model")
		icon_model.free()
	for item_id in ["backpack_tactical", "backpack_heavy"]:
		check(ItemIconBaker._equipment_item_model(item_id) == null, item_id + " keeps its own visual")
	var pickup := WorldPickup.new()
	pickup.item_data = GameDB.make_item_data("battery")
	add_child(pickup)
	await get_tree().process_frame
	var collisions := pickup.find_children("*", "CollisionShape3D", true, false)
	check(pickup.collision_layer == 8 and pickup.collision_mask == 3 and collisions.size() == 1 and (collisions[0] as CollisionShape3D).shape is BoxShape3D, "pickup collision layers and shape unchanged")
	print("FAILURES: ", failures)
	get_tree().quit(failures)
