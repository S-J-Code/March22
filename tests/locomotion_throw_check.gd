
extends SceneTree
# Проверка мувмента и иконок: инерция веса, тактический отскок, дальность броска
# от Силы и массы, разделение таза/торса в модели, запекание 3D-иконок и fallback слотов.
# Запуск: godot --headless --path <proj> --script res://tests/locomotion_throw_check.gd

var checks: int = 0
var fails: int = 0

var _stage: int = 0
var _inv: InventoryComponent = null
var _stats: PlayerStatsComponent = null
var _surv: SuitSurvivalComponent = null
var _player: PlayerController = null
var _rig: PlayerModelRig = null


func ck(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  OK   ", label)
	else:
		fails += 1
		print("  FAIL ", label)


func _initialize() -> void:
	print("── Мувмент, отскок, бросок, модели и иконки ──")
	_inv = InventoryComponent.new()
	_inv.name = "TestInventory"
	root.add_child(_inv)

	_stats = PlayerStatsComponent.new()
	_stats.name = "TestStats"
	root.add_child(_stats)

	_surv = SuitSurvivalComponent.new()
	_surv.name = "TestSurvival"
	root.add_child(_surv)
	_surv.set_process(false)
	_surv.bind_inventory(_inv)
	_surv.bind_stats(_stats)

	_rig = PlayerModelRig.new()
	_rig.name = "TestRig"
	root.add_child(_rig)

	var pscene: PackedScene = load("res://scenes/player.tscn")
	_player = pscene.instantiate() as PlayerController
	_player.name = "TestPlayer"
	root.add_child(_player)
	_player.inventory = _inv

	_stage = 1


func _physics_process(_delta: float) -> bool:
	if _stage == 1:
		_stage = 2
		_locomotion_checks()
		_dodge_checks()
		_throw_checks()
		_weight_checks()
		_rig_checks()
		_icon_checks()
		_player_checks()
		print("")
		print("RESULT checks=%d fails=%d" % [checks, fails])
		return true
	return true


# ── Инерция, трение, жидкости, перегруз ───────────────────────
func _locomotion_checks() -> void:
	var loc := PlayerLocomotion.new()
	var dt: float = 1.0 / 60.0

	var v: Vector3 = loc.compute_horizontal_velocity(Vector3.ZERO, Vector3.FORWARD, 5.0, 0, 0, dt)
	ck(v.length() > 0.0 and v.length() < 5.0, "разгон не мгновенный (за кадр %.2f из 5.0)" % v.length())

	for i in range(120):
		v = loc.compute_horizontal_velocity(v, Vector3.FORWARD, 5.0, 0, 0, dt)
	ck(absf(v.length() - 5.0) < 0.01, "через 2 с скорость выходит на целевую (%.2f)" % v.length())

	var vw: Vector3 = Vector3.ZERO
	for i in range(120):
		vw = loc.compute_horizontal_velocity(vw, Vector3.FORWARD, 5.0, 0, ChunkData.LiquidType.WATER, dt)
	ck(vw.length() < v.length() - 0.5, "в воде скорость ниже, чем на суше (%.2f vs %.2f)" % [vw.length(), v.length()])

	var vl: Vector3 = Vector3.ZERO
	for i in range(120):
		vl = loc.compute_horizontal_velocity(vl, Vector3.FORWARD, 5.0, 0, ChunkData.LiquidType.LAVA, dt)
	ck(vl.length() < vw.length(), "в лаве ещё медленнее, чем в воде (%.2f)" % vl.length())

	var vf := Vector3(5.0, 0.0, 0.0)
	for i in range(60):
		vf = loc.compute_horizontal_velocity(vf, Vector3.ZERO, 5.0, 0, 0, dt)
	ck(vf.length() < 0.05, "без ввода скорость гасится трением (%.3f)" % vf.length())

	var v0 := Vector3.ZERO
	var v4 := Vector3.ZERO
	for i in range(10):
		v0 = loc.compute_horizontal_velocity(v0, Vector3.FORWARD, 5.0, 0, 0, dt)
		v4 = loc.compute_horizontal_velocity(v4, Vector3.FORWARD, 5.0, 4, 0, dt)
	ck(v4.length() < v0.length(), "tier 4 разгоняется медленнее tier 0 (%.2f vs %.2f)" % [v4.length(), v0.length()])


# ── Тактический отскок ────────────────────────────────────────
func _dodge_checks() -> void:
	var dt: float = 1.0 / 60.0
	_surv.stamina = 100.0
	_surv.is_exhausted = false

	var loc := PlayerLocomotion.new()
	ck(loc.try_start_dodge(Vector3.FORWARD, Vector3.FORWARD, _surv, true), "отскок стартует при полной стамине")
	ck(loc.is_dodging(), "фаза отскока активна")
	ck(absf(_surv.stamina - 78.0) < 0.01, "отскок стоит 22 стамины (осталось %.1f)" % _surv.stamina)
	ck(not loc.try_start_dodge(Vector3.FORWARD, Vector3.FORWARD, _surv, true), "повторный отскок заблокирован кулдауном")

	var dv: Vector3 = loc.compute_horizontal_velocity(Vector3.ZERO, Vector3.ZERO, 5.0, 0, 0, dt)
	ck(dv.length() > 5.0, "во время отскока скорость выше обычной (%.1f)" % dv.length())
	ck(dv.dot(Vector3.FORWARD) > 0.9, "отскок направлен по вектору движения")

	for i in range(30):
		loc.compute_horizontal_velocity(Vector3.ZERO, Vector3.ZERO, 5.0, 0, 0, dt)
	ck(not loc.is_dodging(), "через 0.2 с фаза отскока заканчивается")
	_surv.stamina = 100.0
	ck(not loc.try_start_dodge(Vector3.FORWARD, Vector3.FORWARD, _surv, true), "кулдаун 0.95 с ещё держит отскок")

	var loc2 := PlayerLocomotion.new()
	_surv.stamina = 100.0
	_surv.is_exhausted = false
	ck(not loc2.try_start_dodge(Vector3.FORWARD, Vector3.FORWARD, _surv, false), "тяжёлый перегруз (tier >= 3) запрещает отскок")

	_surv.stamina = 10.0
	ck(not loc2.try_start_dodge(Vector3.FORWARD, Vector3.FORWARD, _surv, true), "нехватка стамины запрещает отскок")

	_surv.stamina = 100.0
	_surv.is_exhausted = true
	ck(not loc2.try_start_dodge(Vector3.FORWARD, Vector3.FORWARD, _surv, true), "истощение запрещает отскок")
	_surv.is_exhausted = false

	ck(loc2.try_start_dodge(Vector3.ZERO, Vector3.FORWARD, _surv, true), "без ввода отскок всё равно доступен")
	ck(loc2.dodge_dir.dot(Vector3.FORWARD) < -0.9, "без ввода отскок уводит назад от прицела")
	ck(loc2.try_start_dodge(Vector3.FORWARD, Vector3.FORWARD, null, true) == false, "без компонента выживания отскок невозможен")


# ── Дальность броска от Силы и массы ──────────────────────────
func _throw_checks() -> void:
	var st := PlayerStatsComponent.new()
	root.add_child(st)

	var d_fire: float = st.get_max_throw_distance(7.0, 0.06)
	ck(absf(d_fire - 7.0) < 0.01, "Сила 1, файер 0.06 кг -> 7.0 м (%.2f)" % d_fire)
	ck(absf(st.get_max_throw_distance(7.0, 0.25) - 7.0) < 0.01, "динамит 0.25 кг не теряет дальность")
	ck(absf(st.get_max_throw_distance(7.0, 0.3) - 7.0) < 0.01, "порог 0.3 кг ещё без штрафа")

	# player_rpg.json: str_throw_bonus_per_lvl = 0.05 -> Сила 5 даёт +20%
	st.load_save_data({"strength": 5})
	var d_strong: float = st.get_max_throw_distance(7.0, 0.06)
	ck(absf(d_strong - 8.4) < 0.05, "Сила 5 -> 8.4 м (+20%%) (%.2f)" % d_strong)

	st.load_save_data({"strength": 1})
	var d_can: float = st.get_max_throw_distance(7.0, 6.0)
	var d_bat: float = st.get_max_throw_distance(7.0, 1.0)
	ck(d_can < d_fire / 2.5, "полная канистра 6 кг летит в ~3 раза ближе файера (%.2f м)" % d_can)
	ck(d_bat < d_fire and d_bat > d_can, "1 кг летит между файером и канистрой (%.2f м)" % d_bat)
	ck(st.get_max_throw_distance(1.0, 8.0) >= 1.0, "дальность не падает ниже 1 м")


# ── Масса предмета с содержимым канистры ──────────────────────
func _weight_checks() -> void:
	var can := ItemData.new()
	can.id = "ore_canister"
	can.item_type = ItemData.ItemType.ORE_CANISTER
	can.weight = 1.0

	ck(absf(InventoryComponent.compute_item_weight(can, 1, {"capacity": 100.0, "total": 0.0}) - 1.0) < 0.001, "пустая канистра = вес тары (1.0 кг)")
	ck(absf(InventoryComponent.compute_item_weight(can, 1, {"capacity": 100.0, "total": 50.0}) - 3.5) < 0.001, "половина канистры = 3.5 кг")
	ck(absf(InventoryComponent.compute_item_weight(can, 1, {"capacity": 100.0, "total": 100.0}) - 6.0) < 0.001, "полная канистра = 6.0 кг")

	var slag := ItemData.new()
	slag.item_type = ItemData.ItemType.SLAG_CANISTER
	slag.weight = 0.9
	ck(absf(InventoryComponent.compute_item_weight(slag, 1, {"capacity": 100.0, "slag": 100.0}) - 5.9) < 0.001, "полный бак шлака = 5.9 кг")

	var flare := ItemData.new()
	flare.item_type = ItemData.ItemType.FLARE
	flare.weight = 0.06
	ck(absf(InventoryComponent.compute_item_weight(flare, 4, {}) - 0.24) < 0.001, "4 файера = 0.24 кг")
	ck(InventoryComponent.compute_item_weight(null, 1, {}) > 0.0, "пустой предмет не даёт нулевую массу")


# ── Модель: инструменты в руках и разделение таза/торса ───────
func _rig_checks() -> void:
	_rig.set_equipped_tool(PlayerModelRig.EquippedTool.DRILL)
	ck(_rig._drill_node.visible and not _rig._pistol_node.visible and not _rig._flamer_node.visible, "DRILL: виден только бур")
	_rig.set_equipped_tool(PlayerModelRig.EquippedTool.PISTOL)
	ck(_rig._pistol_node.visible and not _rig._drill_node.visible and not _rig._flamer_node.visible, "PISTOL: виден только пистолет")
	_rig.set_equipped_tool(PlayerModelRig.EquippedTool.FLAMETHROWER)
	ck(_rig._flamer_node.visible and not _rig._drill_node.visible and not _rig._pistol_node.visible, "FLAMETHROWER: виден только огнемёт")
	_rig.set_equipped_tool(PlayerModelRig.EquippedTool.NONE)
	ck(not _rig._drill_node.visible and not _rig._pistol_node.visible and not _rig._flamer_node.visible, "NONE: руки пусты")
	ck(_rig.get_pistol_muzzle_world_pos().distance_to(_rig.get_flamer_muzzle_world_pos()) > 0.1, "сопла пистолета и огнемёта разнесены")

	var dt: float = 1.0 / 60.0
	var aim := Vector3(0.0, 0.0, -1.0)

	_rig.set_equipped_tool(PlayerModelRig.EquippedTool.DRILL)
	for i in range(45):
		_rig.update_animation_v2(dt, Vector3(4.0, 0.0, 0.0), aim, false, true, 0.0, true)
	var hips_yaw: float = _rig._hips.rotation.y
	ck(absf(hips_yaw) > 0.35, "движение вбок разворачивает таз (%.0f°)" % rad_to_deg(hips_yaw))
	ck(absf(hips_yaw) <= deg_to_rad(72.0) + 0.02, "таз не выкручивается сверх 72° (%.0f°)" % rad_to_deg(hips_yaw))
	ck(_rig._torso.rotation.y * hips_yaw < 0.0, "торс компенсирует разворот таза обратно на курсор")
	ck(_rig._torso.rotation.x < -0.02, "двигаясь вперёд, корпус наклонён вперёд (%.3f)" % _rig._torso.rotation.x)
	ck(absf(_rig._drill_bit.rotation.z) > 0.1, "бур вращается при бурении (%.1f рад)" % _rig._drill_bit.rotation.z)
	ck(_rig._drill_glow_mat.emission_energy_multiplier > 2.0, "кольцо нагрева бура разгорается (%.2f)" % _rig._drill_glow_mat.emission_energy_multiplier)

	for i in range(60):
		_rig.update_animation_v2(dt, Vector3(0.0, 0.0, 4.0), aim, false, true, 0.0, false)
	ck(absf(_rig._hips.rotation.y) <= deg_to_rad(55.0) + 0.02, "пятясь, таз развёрнут не более 55° (%.0f°)" % rad_to_deg(_rig._hips.rotation.y))
	ck(_rig._torso.rotation.x > 0.02, "пятясь, корпус отклоняется назад (%.3f)" % _rig._torso.rotation.x)

	for i in range(45):
		_rig.update_animation_v2(dt, Vector3.ZERO, aim, false, true, 0.0, false, false, true)
	ck(absf(_rig._hips.position.y - 0.70) < 0.03, "в отскоке таз приседает (%.2f)" % _rig._hips.position.y)
	ck(_rig._torso.rotation.x < -0.25, "в отскоке корпус наклонён вперёд (%.2f)" % _rig._torso.rotation.x)

	for i in range(90):
		_rig.update_animation_v2(dt, Vector3.ZERO, aim, false, true, 0.0, false, false, false, true)
	ck(absf(_rig._hips.position.y - 0.78) < 0.05, "в покое таз возвращается на базовую высоту (%.2f)" % _rig._hips.position.y)


# ── Запекание иконок и fallback слотов ────────────────────────
func _icon_checks() -> void:
	var baker := ItemIconBaker.new()
	root.add_child(baker)
	ck(DisplayServer.get_name() == "headless", "тест идёт в headless-режиме")
	ck(ItemIconBaker.get_icon("tool_drill") == null, "в headless иконки не пекутся — слоты на цветном fallback")

	var slot_ui := InventorySlotUI.new()
	root.add_child(slot_ui)
	# Стартовый рюкзак: батарея лежит в слоте 4 (data/items.json -> starter_backpack).
	slot_ui.setup("backpack", 4, _inv)
	slot_ui.refresh()
	var drill: ItemData = _inv.backpack_slots[4].get("item") as ItemData
	ck(drill != null, "в стартовом рюкзаке есть предмет для проверки подписи (%s)" % (drill.id if drill else "—"))
	ck(slot_ui.icon_tex != null, "в слоте инвентаря есть TextureRect под 3D-иконку")
	ck(not slot_ui.icon_tex.visible, "без запечённой иконки TextureRect скрыт")
	ck(drill != null and slot_ui.label.text == drill.short_label, "цветной фон и подпись предмета на месте (%s)" % slot_ui.label.text)

	var hud := HotbarUI.new()
	root.add_child(hud)
	hud.bind_inventory(_inv)
	ck(hud._slot_icons.size() == InventoryComponent.HOTBAR_SIZE, "в хотбаре %d слотов с TextureRect" % hud._slot_icons.size())
	ck(hud._slot_meta_labels.size() == InventoryComponent.HOTBAR_SIZE, "у слотов хотбара есть подпись количества")
	ck(not hud._slot_icons[0].visible and not hud._slot_meta_labels[0].visible, "без иконки слот хотбара остаётся текстовым")
	ck(hud._slot_buttons[0].text.contains("BUR"), "текстовый режим слота сохранён (%s)" % hud._slot_buttons[0].text.replace("\n", " / "))

	root.remove_child(slot_ui)
	slot_ui.free()
	root.remove_child(hud)
	hud.free()
	root.remove_child(baker)
	baker.free()


# ── Интеграция с игроком ──────────────────────────────────────
func _player_checks() -> void:
	ck(_player.locomotion != null, "у игрока есть PlayerLocomotion")
	ck(is_zero_approx(_player.wall_min_slide_angle), "wall_min_slide_angle = 0 (скольжение по стенам)")
	ck(InputMap.has_action("action_dodge"), "действие отскока зарегистрировано")
	ck(InputMap.has_action("move_jump"), "прыжок на Space сохранён")

	_inv.select_slot(0)
	ck(_player._resolve_equipped_tool() == PlayerModelRig.EquippedTool.DRILL, "дезинтегратор в руках -> стойка DRILL")
	_inv.select_slot(3)
	ck(_player._resolve_equipped_tool() == PlayerModelRig.EquippedTool.NONE, "патч-кит в руках -> стойка NONE")
	# Пистолет стартует в левой руке (starter_equipment.hand_left), а не в рюкзаке.
	_inv.set_hotbar_link_ref(4, "hand_left", 0)
	_inv.select_slot(4)
	ck(_player._resolve_equipped_tool() == PlayerModelRig.EquippedTool.PISTOL, "лазерный пистолет -> стойка PISTOL")
	_inv.select_slot(0)

	var drill: ItemData = _inv.hand_right_slot.get("item") as ItemData
	ck(absf(_player._get_throw_item_weight(drill, 1, {}) - 1.4) < 0.001, "масса бура для броска 1.4 кг")
	# Вес тары берётся из data/items.json (ore_canister 2.5 кг), надбавка за полную — из player_rpg.json.
	var can_item: ItemData = _inv.ore_canister_slot.item
	var db: Variant = PlayerController._db()
	var extra_w: float = float(db.get_rpg_section("throw_ballistics").get("canister_full_extra_weight_kg", 5.0)) if db != null else 5.0
	var full_w: float = _player._get_throw_item_weight(can_item, 1, {"capacity": 100.0, "total": 100.0})
	ck(can_item != null and absf(full_w - (float(can_item.weight) + extra_w)) < 0.001,
		"полная канистра для броска = тара + %.1f кг (%.2f кг)" % [extra_w, full_w])
	ck(_player._get_throw_item_weight(null, 1, {}) > 0.0, "нулевой предмет для броска безопасен")
