extends Node
# Запуск: godot --headless res://tests/patch_anim_check.tscn

var fails: int = 0


func ck(condition: bool, label: String) -> void:
	if not condition:
		fails += 1
		push_error(label)


func _ready() -> void:
	await get_tree().process_frame
	await _check_action(PlayerModelRig.new(), false)
	await _check_action(PlayerModelRigGLB.new(), false)
	await _check_action(PlayerModelRigGLB.new(), true)
	print("patch_anim_check fails=", fails)
	get_tree().quit(fails)


func _free_palm(rig: PlayerModelRig, left: bool) -> Vector3:
	if rig is PlayerModelRigGLB:
		var glb := rig as PlayerModelRigGLB
		var side := "Right" if left else "Left"
		var tip := glb._skel.find_bone("mixamorig_" + side + "HandMiddle4")
		var wrist: int = glb._bones["hand_r" if left else "hand_l"]
		return glb._skel_to_rig() * glb._posed[wrist].origin.lerp(glb._posed[tip].origin, 0.55)
	return rig._forearm_l.to_global(Vector3(0.0, -0.25, 0.0))


func _check_action(rig: PlayerModelRig, left: bool) -> void:
	add_child(rig)
	await get_tree().process_frame
	if rig is PlayerModelRigGLB:
		if not rig.is_glb:
			ck(false, "Не загрузилась модель игрока")
			rig.queue_free()
			return
		rig.set_left_hand(left)
	var kit := ItemData.new()
	kit.item_type = ItemData.ItemType.PATCH_KIT
	rig.set_held_item(kit)
	rig.set_equipped_tool(PlayerModelRig.EquippedTool.PICKAXE)
	ck(rig._pickaxe_node.visible and not rig._patch_stuck.visible, "Поза до ремонта")
	var applied := false
	for i in 101:
		rig.set_action_anim(PlayerModelRig.ActionAnim.PATCH_SUIT, i / 100.0)
		rig.set_equipped_tool(PlayerModelRig.EquippedTool.PICKAXE)
		rig.update_animation_v2(0.04, Vector3.ZERO, Vector3.FORWARD, false, true, 0.0)
		await get_tree().process_frame
		ck(rig._held_item_node.visible and not rig._pickaxe_node.visible, "Комплект виден весь ремонт")
		ck(not applied or rig._patch_stuck.visible, "Заплатка остаётся до завершения")
		applied = rig._patch_stuck.visible
		var palm := _free_palm(rig, left)
		var pack := rig._held_item_node.to_global(Vector3(0.0, 0.03, -0.08))
		var distance := palm.distance_to(pack)
		var to_suit := palm.distance_to(rig._patch_stuck.global_position)
		ck(palm.is_finite() and pack.is_finite(), "Координаты кисти и комплекта конечны")
		if i == 31:
			ck(not applied and distance < 0.10, "Захват из комплекта, расстояние %.3f" % distance)
			ck(rig._head.rotation.x < -0.1, "Взгляд на руки")
		if i == 46:
			ck(not applied and distance > 0.18, "Руки разошлись после захвата")
		if i in [62, 71, 80]:
			ck(applied and to_suit < 0.09, "Прижатие к костюму, расстояние %.3f" % to_suit)
		if i == 98:
			ck(to_suit > 0.2, "Кисть отведена от костюма")

	rig.set_action_anim(PlayerModelRig.ActionAnim.NONE)
	ck(rig._pickaxe_node.visible and not rig._held_item_node.visible, "Инструмент возвращён")
	ck(not rig._patch_stuck.visible, "Заплатка скрыта после ремонта")
	rig.set_action_anim(PlayerModelRig.ActionAnim.PATCH_TEAMMATE, 0.64)
	for i in 12:
		rig.update_animation_v2(0.05, Vector3.ZERO, Vector3.FORWARD, false, true, 0.0)
		await get_tree().process_frame
	var reach_z: float = _free_palm(rig, left).z
	ck(reach_z < -0.35, "Рука вытянута к напарнику, z=%.3f" % reach_z)
	ck(not rig._patch_stuck.visible, "При помощи заплатка не появляется на своей груди")
	rig.set_action_anim(PlayerModelRig.ActionAnim.PATCH_SUIT, 0.7)
	rig.update_animation_v2(0.05, Vector3.ZERO, Vector3.FORWARD, false, true, 0.0)
	rig.set_action_anim(PlayerModelRig.ActionAnim.NONE)
	rig.set_equipped_tool(PlayerModelRig.EquippedTool.NONE)
	for i in 20:
		rig.update_animation_v2(0.05, Vector3.ZERO, Vector3.FORWARD, false, true, 0.0)
	ck(absf(rig._head.rotation.x) < 0.03, "Голова поднялась после отмены")
	ck(absf(rig._forearm_l.rotation.y) < 0.01 and absf(rig._forearm_r.rotation.y) < 0.01,
		"Разворот предплечий сброшен после отмены")
	rig.queue_free()
