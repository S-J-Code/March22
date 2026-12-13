extends SceneTree
# Анимация заклеивания пробоины: 3D-заплатка в правой руке, левая тянется к ней,
# обе прижимают к животу — цикл повторяется до конца действия.
# Запуск: godot --headless --path <proj> --script res://tests/patch_anim_check.gd

var checks: int = 0
var fails: int = 0

# Геометрия рига (сверена с деревом узлов: погрешность 0.0000) — позволяет
# считать положение кисти по фактическим углам без пересчёта глобальных трансформов.
const ARM_OFF_L := Vector3(-0.30, 0.40, 0.0)
const ARM_OFF_R := Vector3(0.30, 0.40, 0.0)
const FORE_OFF_L := Vector3(-0.03, -0.26, 0.0)
const FORE_OFF_R := Vector3(0.03, -0.26, 0.0)
const HAND_OFF := Vector3(0.0, -0.25, 0.0)


func _hand(arm: Node3D, fore: Node3D, arm_off: Vector3, fore_off: Vector3) -> Vector3:
	var b_arm := Basis.from_euler(arm.rotation)
	var b_fore := Basis.from_euler(fore.rotation)
	var elbow: Vector3 = arm_off + b_arm * fore_off
	return elbow + b_arm * b_fore * HAND_OFF


func _hand_r(rig: PlayerModelRig) -> Vector3:
	return _hand(rig._arm_r, rig._forearm_r, ARM_OFF_R, FORE_OFF_R)


func _hand_l(rig: PlayerModelRig) -> Vector3:
	return _hand(rig._arm_l, rig._forearm_l, ARM_OFF_L, FORE_OFF_L)


func ck(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  OK   ", label)
	else:
		fails += 1
		print("  FAIL ", label)


func _initialize() -> void:
	_run()


func _make_rig() -> PlayerModelRig:
	var rig := PlayerModelRig.new()
	root.add_child(rig)
	return rig


func _trace(rig: PlayerModelRig, seconds: float, step: float = 0.05) -> Array[Dictionary]:
	var frames: Array[Dictionary] = []
	var total: int = int(seconds / step)
	for i in range(total):
		rig.update_animation_v2(step, Vector3.ZERO, Vector3(0.0, 0.0, -1.0), false, true, 0.0)
		var hr: Vector3 = _hand_r(rig)
		var hl: Vector3 = _hand_l(rig)
		frames.append({
			"t": i * step,
			"hand_r": hr,
			"hand_l": hl,
			"dist": hr.distance_to(hl),
			"arm_l_x": rig._arm_l.rotation.x,
			"arm_l_z": rig._arm_l.rotation.z,
			"arm_r_x": rig._arm_r.rotation.x,
			"arm_r_z": rig._arm_r.rotation.z,
			"fore_l_x": rig._forearm_l.rotation.x,
			"hand_patch": rig._patch_node.visible,
			"stuck": rig._patch_stuck.visible,
		})
	return frames


func _run() -> void:
	await process_frame
	_test_parts()
	await _test_visibility_api()
	_test_cycle_phases()
	await _test_hands_converge()
	await _test_reset_after_action()
	print("RESULT checks=%d fails=%d" % [checks, fails])
	quit()


func _test_parts() -> void:
	var rig := _make_rig()
	await process_frame
	ck(rig._patch_node != null, "построена заплатка в руке")
	ck(rig._patch_stuck != null, "построена прилепленная заплатка")
	if rig._patch_node == null or rig._patch_stuck == null:
		return
	ck(rig._patch_node.get_parent() == rig._forearm_r, "заплатка держится в правой руке")
	ck(rig._patch_stuck.get_parent() == rig._torso, "прилепленная заплатка сидит на торсе (живот)")
	ck(rig._patch_node.get_child_count() >= 4, "лоскут не плоский: кайма, резина, клипсы и усилитель (%d)" % rig._patch_node.get_child_count())
	ck(rig._patch_stuck.get_child_count() >= 3, "прилепленная заплатка собрана из нескольких деталей (%d)" % rig._patch_stuck.get_child_count())
	ck(not rig._patch_node.visible and not rig._patch_stuck.visible, "в покое обеих заплаток не видно")
	rig.queue_free()


func _test_visibility_api() -> void:
	var rig := _make_rig()
	await process_frame
	rig.set_equipped_tool(PlayerModelRig.EquippedTool.PICKAXE)
	ck(rig._pickaxe_node.visible, "кирка видна, пока игрок без предмета в руках")

	rig.set_action_anim(PlayerModelRig.ActionAnim.PATCH_SUIT)
	ck(rig._patch_node.visible, "с анимацией ремонта лоскут появился в правой руке")
	ck(not rig._patch_stuck.visible, "сразу прилепленной заплатки нет")
	ck(not rig._pickaxe_node.visible, "на время заклеивания инструмент убран из руки")

	rig.set_action_anim(PlayerModelRig.ActionAnim.FIST_BUMP)
	ck(not rig._patch_node.visible, "в другой анимации заплатка не мешает")

	rig.set_action_anim(PlayerModelRig.ActionAnim.PATCH_SUIT)
	rig.set_action_anim(PlayerModelRig.ActionAnim.NONE)
	ck(not rig._patch_node.visible and not rig._patch_stuck.visible, "после отмены обе заплатки убраны")
	ck(rig._pickaxe_node.visible, "инструмент вернулся в руку")
	rig.queue_free()


func _test_cycle_phases() -> void:
	var rig := _make_rig()
	await process_frame
	rig.set_action_anim(PlayerModelRig.ActionAnim.PATCH_SUIT)
	var frames: Array[Dictionary] = _trace(rig, PlayerModelRig.PATCH_CYCLE * 2.0 + 0.1)

	var arm_min: float = 99.0
	var arm_max: float = -99.0
	var arm_z_max: float = -99.0
	var stuck_frames: int = 0
	var hand_hidden_frames: int = 0
	var hand_was_hidden: bool = false
	var hand_back: bool = false
	var nan_found: bool = false
	for f in frames:
		arm_min = minf(arm_min, float(f["arm_l_x"]))
		arm_max = maxf(arm_max, float(f["arm_l_x"]))
		arm_z_max = maxf(arm_z_max, float(f["arm_l_z"]))
		if bool(f["stuck"]):
			stuck_frames += 1
		if not bool(f["hand_patch"]):
			hand_hidden_frames += 1
			hand_was_hidden = true
		elif hand_was_hidden:
			hand_back = true
		for key in ["arm_l_x", "arm_l_z", "arm_r_x", "fore_l_x"]:
			if not is_finite(float(f[key])):
				nan_found = true

	ck(not nan_found, "углы рук конечны во всех кадрах цикла")
	ck(arm_min < 0.25, "в начале цикла левая рука опущена у корпуса (%.2f)" % arm_min)
	ck(arm_max > 0.45, "левая рука поднимается к заплатке (%.2f)" % arm_max)
	ck(arm_z_max > 0.80, "левая рука тянется к средней линии, к правой ладони (%.2f)" % arm_z_max)

	# Правая рука с лоскутом поднимается на уровень груди (y в системе торса)
	var right_high: float = -99.0
	for f in frames:
		right_high = maxf(right_high, (f["hand_r"] as Vector3).y)
	ck(right_high > 0.25, "правая рука с заплаткой поднята к груди (y=%.2f)" % right_high)

	ck(stuck_frames > 0, "лоскут прилепляется на торс (есть кадры с прилепленной заплаткой)")
	ck(hand_hidden_frames > 0, "после приклейки лоскут в правой руке исчезает")
	ck(hand_back, "к концу цикла правая рука снова держит лоскут — цикл повторяется")

	# Прилепленная заплатка не остаётся навсегда: в покое её нет
	rig.set_action_anim(PlayerModelRig.ActionAnim.NONE)
	ck(not rig._patch_stuck.visible, "после окончания ремонта заплатка с торса снята")
	rig.queue_free()


# ── 4. Кинематика: руки действительно сходятся и работают у точки приклейки ──
func _test_hands_converge() -> void:
	var rig := _make_rig()
	await process_frame
	rig.set_action_anim(PlayerModelRig.ActionAnim.PATCH_SUIT)
	var frames: Array[Dictionary] = _trace(rig, PlayerModelRig.PATCH_CYCLE + 0.1)
	var max_arm_x: float = 0.0
	var max_arm_z: float = 0.0
	var max_fore_x: float = 0.0
	var patch_on_body: bool = false
	var patch_in_hand: bool = false
	for f in frames:
		max_arm_x = maxf(max_arm_x, absf(float(f["arm_l_x"])))
		max_arm_z = maxf(max_arm_z, absf(float(f["arm_l_z"])))
		max_fore_x = maxf(max_fore_x, absf(float(f["fore_l_x"])))
		patch_on_body = patch_on_body or bool(f["stuck"])
		patch_in_hand = patch_in_hand or bool(f["hand_patch"])
	ck(max_arm_x < 0.45, "левое плечо не уходит в экстремальный подъём (%.2f)" % max_arm_x)
	ck(max_arm_z < 0.40, "левая рука не выворачивается поперёк корпуса (%.2f)" % max_arm_z)
	ck(max_fore_x < 0.75, "левый локоть сохраняет естественный сгиб (%.2f)" % max_fore_x)
	ck(patch_on_body, "заплатка прикладывается к костюму")
	ck(patch_in_hand, "в цикле есть фаза удержания заплатки в руке")
	rig.queue_free()

func _test_reset_after_action() -> void:
	var rig := _make_rig()
	await process_frame
	rig.set_action_anim(PlayerModelRig.ActionAnim.PATCH_SUIT)
	for i in range(int(1.3 / 0.05)):
		rig.update_animation_v2(0.05, Vector3.ZERO, Vector3(0.0, 0.0, -1.0), false, true, 0.0)
	ck(rig._head.rotation.x < -0.1, "во время ремонта шахтёр смотрит на руки (%.2f)" % rig._head.rotation.x)

	rig.set_action_anim(PlayerModelRig.ActionAnim.NONE)
	for i in range(int(1.0 / 0.05)):
		rig.update_animation_v2(0.05, Vector3.ZERO, Vector3(0.0, 0.0, -1.0), false, true, 0.0)
	ck(absf(rig._head.rotation.x) < 0.03, "после ремонта голова поднялась (%.3f)" % rig._head.rotation.x)
	ck(absf(rig._arm_l.rotation.x) < 0.2 and absf(rig._arm_r.rotation.x) < 0.2,
		"руки вернулись в свободную стойку (%.2f / %.2f)" % [rig._arm_l.rotation.x, rig._arm_r.rotation.x])
	rig.queue_free()
