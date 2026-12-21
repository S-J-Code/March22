extends Node
# Проверка цены смерти: потеря снаряжения, оживший двойник, гуманоидный обыск,
# объёмное облако заражения, рывок на стамине и зашивание дальних тоннелей.
# Запуск: godot --headless --path <proj> res://tests/doppelganger_check.tscn

const TEST_SLOT: String = "__doppelganger_test"
const DEATH_POS: Vector3 = Vector3(30.0, 0.8, 10.0)

var checks: int = 0
var fails: int = 0

var main: Node = null
var phase: String = "boot"
var started_ms: int = 0
var kill_ms: int = 0

var _zombie: PlayerZombie = null
var _deltas_before: int = 0
var _xp_before: int = 0
var _capacity: int
var _saved_slots: Array
var _equip_expected: Dictionary = {}


func ck(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  OK   ", label)
	else:
		fails += 1
		print("  FAIL ", label)


func _ready() -> void:
	print("── Цена смерти: двойник, гуманоидный обыск, заражение ──")
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	started_ms = Time.get_ticks_msec()


func _physics_process(_delta: float) -> void:
	if Time.get_ticks_msec() - started_ms > 180000:
		ck(false, "таймаут, фаза=%s lvl=%d" % [phase, main.current_level if main else -1])
		_finish()
		return
	if main == null:
		return

	match phase:
		"boot":
			main.save_manager.create_new_game(TEST_SLOT, 777001)
			main.save_menu.visible = false
			main._enter_level_session(0)
			phase = "base_wait"
		"base_wait":
			if main._is_transitioning:
				return
			phase = "to_mine"
		"to_mine":
			main._on_elevator_descend_requested(1)
			phase = "mine_wait"
		"mine_wait":
			if main._is_transitioning:
				return
			ck(main.current_level == 1, "игрок спустился на уровень -1")
			_setup_death()
			phase = "death_wait"
		"death_wait":
			if main._is_transitioning or main.current_level != 0:
				return
			_death_checks()
			phase = "back_to_mine"
		"back_to_mine":
			main._on_elevator_descend_requested(1)
			phase = "back_wait"
		"back_wait":
			if main._is_transitioning:
				return
			_doppel_checks()
			phase = "kill"
		"kill":
			_zombie = main._live_doppelgangers.front() if not main._live_doppelgangers.is_empty() else null
			if _zombie == null or not is_instance_valid(_zombie):
				ck(false, "двойник существует перед убийством")
				phase = "done"
				return
			kill_ms = Time.get_ticks_msec()
			_zombie.take_damage(1000.0, Vector3.ZERO, _zombie.global_position)
			phase = "kill_wait"
		"kill_wait":
			_kill_checks()
			phase = "loot_window"
		"loot_window":
			_loot_window_checks()
			phase = "fade_wait"
		"fade_wait":
			if Time.get_ticks_msec() - kill_ms < 1600:
				return
			_fade_checks()
			phase = "done"
		"done":
			_finish()
			return
	return


func _finish() -> void:
	DirAccess.remove_absolute("user://saves/%s.json" % TEST_SLOT)
	print("")
	print("RESULT checks=%d fails=%d" % [checks, fails])
	get_tree().quit(1 if fails else 0)


func _count_items(inv: InventoryComponent) -> int:
	if inv == null:
		return 0
	var n: int = 0
	for arr in [inv.backpack_slots, inv.chest_slots, inv.belt_slots]:
		for s in arr:
			if s.get("item") != null:
				n += 1
	for cid in ["ore_canister", "slag_canister", "o2_tank", "battery", "backpack_equip", "hand_right", "hand_left"]:
		if inv.get_slot(cid, 0).get("item") != null:
			n += 1
	return n


# ── Подготовка: лут в рюкзаке, XP и дальние дельты, затем смерть ──
func _setup_death() -> void:
	var inv: InventoryComponent = main.player.inventory
	var test_inv := InventoryComponent.new()
	var tank: ItemData = GameDB.make_item_data("o2_tank")
	ck(not main._should_grant_respawn_tank(test_inv, main.Location.MINE), "без баллона в шахте набор без баллона")
	ck(not main._should_grant_respawn_tank(test_inv, main.Location.SURFACE), "без баллона на поверхности набор без баллона")
	test_inv.set_slot_direct("chest", 0, {"item": tank, "count": 1, "meta": {"charge": 100.0}})
	ck(not main._should_grant_respawn_tank(test_inv, main.Location.MINE), "запасной баллон не считается надетым")
	test_inv.set_slot_direct("o2_tank", 0, {"item": tank, "count": 1, "meta": {"charge": 0.0}})
	ck(main._should_grant_respawn_tank(test_inv, main.Location.MINE), "пустой надетый баллон считается")
	test_inv.clear_all_slots()
	main._grant_respawn_kit(test_inv, false)
	ck(test_inv.o2_tank_slot.get("item") == null and test_inv.hand_right_slot.get("item") != null, "аварийный набор содержит только кирку")
	test_inv.free()
	ck(inv != null, "у игрока есть инвентарь")
	ck(inv.get_backpack_capacity() == 5, "стартовый рюкзак на 5 слотов")

	var ore := OreCatalog.make_ore_item(ChunkData.MaterialType.ORE_KORIT)
	inv.set_slot_direct("backpack", 0, {"item": ore, "count": 5, "meta": {}})

	var flare: ItemData = GameDB.make_item_data("flare")
	inv.set_slot_direct("backpack", 1, {"item": flare, "count": 4, "meta": {}})
	inv.inventory_changed.emit()

	ck(inv.hand_right_slot.get("item") != null and inv.hand_left_slot.get("item") != null, "в руках есть инструмент и пистолет")

	# Рюкзак и пустые слоты рук сохраняются при любой случайной потере содержимого.
	var slots_50: Array = main._build_zombie_loot(inv, 0.50)
	_capacity = inv.get_backpack_capacity()
	ck((slots_50[PlayerZombie.SLOT_BACKPACK_EQUIP] as Dictionary).get("item") != null, "рюкзак-контейнер остаётся при 50%%")
	var bp_meta: Dictionary = (slots_50[PlayerZombie.SLOT_BACKPACK_EQUIP] as Dictionary).get("meta", {}) as Dictionary
	ck(bp_meta.get("slots") is Array and (bp_meta.get("slots") as Array).is_empty(), "содержимое рюкзака вынесено из meta при 50%%")
	ck((slots_50[PlayerZombie.SLOT_HAND_RIGHT] as Dictionary).get("item") == null, "правая рука в карте трупа пуста")
	ck((slots_50[PlayerZombie.SLOT_HAND_LEFT] as Dictionary).get("item") == null, "левая рука в карте трупа пуста")

	main.player.stats.load_save_data({"xp":120})
	_xp_before = main.player.stats.xp
	ck(_xp_before == 120, "опыт набран перед смертью (120)")

	# Дальние прокопанные ходы — их и будет зашивать Сущность
	for i in range(60):
		var ang: float = float(i) * 0.37
		var r: float = 20.0 + float(i) * 0.6
		main.save_manager.record_dig_event(1, Vector3(cos(ang) * r, 0.0, sin(ang) * r), 1.5, -400.0, -1)
	_deltas_before = main.save_manager.get_level_delta_count(1)
	ck(_deltas_before >= 40, "записано дальних дельт: %d" % _deltas_before)

	main.player.global_position = DEATH_POS
	seed(39)
	# Реальная цепочка смерти: пустой баллон -> удушье -> player_died -> координатор
	inv.o2_tank_slot.meta["charge"] = 0.0
	main.player.survival.oxygen = 0.0
	main.player.survival.suffocation_timer = SuitSurvivalComponent.SUFFOCATION_GRACE + 0.1
	main.player.survival._process(0.02)

	# Смерть теперь сначала показывает экран смерти и ждёт решения игрока —
	# жмём «Возрождение» ровно как кнопка экрана.
	main._on_death_respawn_requested()


# ── Проверки сразу после смерти ───────────────────────────────
func _death_checks() -> void:
	var inv: InventoryComponent = main.player.inventory
	ck(main.current_level == 0, "игрок вернулся на базу")
	ck(main.player.survival.is_dead == false, "костюм восстановлен после смерти")
	ck(main.player.survival.safe_zone, "на базе включена безопасная атмосфера")
	ck(main.player.stats.xp == 0, "свободный опыт сброшен при смерти (%d)" % main.player.stats.xp)
	ck(int(main.save_manager.data.entity.power) == 15, "Сила выросла на 15 с учётом потерянных 120 XP")

	# Аварийный набор: кирка в правой руке + полный баллон O2, всё остальное потеряно.
	ck(_count_items(inv) == 2, "воскрешение: только аварийный набор (%d слота)" % _count_items(inv))
	var kit_tool: ItemData = inv.hand_right_slot.get("item") as ItemData
	ck(kit_tool != null and kit_tool.id == "pickaxe_hatchet", "в правой руке кирка-топорик")
	ck(inv.hand_left_slot.get("item") == null, "левая рука пуста")
	ck(str(inv.hotbar_links[0].get("container", "")) == "hand_right" and int(inv.hotbar_links[0].get("index", -1)) == 0,
		"кирка привязана к 1-му слоту хотбара")
	ck(inv.selected_index == 0, "выбран 1-й слот хотбара")
	var kit_tank: ItemData = inv.o2_tank_slot.get("item") as ItemData
	ck(kit_tank != null and kit_tank.id == "o2_tank", "баллон O2 надет в слот костюма")
	var kit_o2: Vector2 = inv.get_o2_fill()
	ck(kit_o2.x >= kit_o2.y - 0.01 and kit_o2.x > 0.0, "баллон O2 заправлен полностью (%.0f/%.0f)" % [kit_o2.x, kit_o2.y])
	ck(inv.get_slot("hotbar", 0).get("item") == kit_tool, "слот хотбара 1 отдаёт кирку")

	# Удушье на базе невозможно даже с пустым баллоном.
	main.player.survival.oxygen = 0.0
	main.player.survival.suffocation_timer = SuitSurvivalComponent.SUFFOCATION_GRACE + 1.0
	main.player.survival._process(0.05)
	ck(main.player.survival.is_dead == false, "на базе нет удушья без O2")
	ck(main.player.survival.oxygen > 0.0, "на базе O2 восстанавливается (%.0f)" % main.player.survival.oxygen)

	# Предметы из рук упали рядом и попали в сейв уровня.
	var ents: Dictionary = main.save_manager.data.get("level_entities", {})
	var lvl_ent: Dictionary = ents.get("1", {})
	var pickups: Array = lvl_ent.get("pickups", [])
	var dropped_ids: Dictionary = {}
	for p in pickups:
		var pslot: Dictionary = (p as Dictionary).get("slot", {}) as Dictionary
		var pitem: Dictionary = pslot.get("item", {}) as Dictionary
		var pid: String = str(pitem.get("id", ""))
		if pid.is_empty():
			continue
		dropped_ids[pid] = true
		var px: float = float((p as Dictionary).get("x", 0.0))
		var pz: float = float((p as Dictionary).get("z", 0.0))
		var d: float = Vector2(px - DEATH_POS.x, pz - DEATH_POS.z).length()
		ck(d < 2.5, "предмет %s лежит рядом с трупом (%.1f м)" % [pid, d])
	ck(dropped_ids.has("tool_drill"), "бур из правой руки стал WorldPickup")
	ck(dropped_ids.has("laser_pistol"), "пистолет из левой руки стал WorldPickup")

	ck(not main.save_manager.get_doppelgangers_for_level(1).is_empty(), "запись двойника создана")
	var rec: Dictionary = main.save_manager.get_doppelgangers_for_level(1).front()
	ck(int(rec.get("level", 0)) == 1, "двойник привязан к уровню -1")
	ck(absf(float(rec.get("x", 0.0)) - DEATH_POS.x) < 0.5 and absf(float(rec.get("z", 0.0)) - DEATH_POS.z) < 0.5,
		"двойник записан в точке смерти (%.1f, %.1f)" % [float(rec.get("x", 0.0)), float(rec.get("z", 0.0))])
	var raw_slots: Array = rec.get("slots", [])
	_saved_slots = raw_slots.duplicate(true)
	ck(raw_slots.size() == PlayerZombie.SLOT_BP_START + _capacity, "в сейве слоты гуманоидной карты (%d)" % raw_slots.size())


# ── Проверки после повторного спуска ──────────────────────────
func _doppel_checks() -> void:
	var after: int = main.save_manager.get_level_delta_count(1)
	ck(after < _deltas_before, "Сущность зашила часть тоннелей (%d -> %d)" % [_deltas_before, after])

	_zombie = main._live_doppelgangers.front() if not main._live_doppelgangers.is_empty() else null
	ck(_zombie != null and is_instance_valid(_zombie), "двойник заспавнен на уровне")
	if _zombie == null:
		return
	ck(_zombie.global_position.distance_to(Vector3(DEATH_POS.x, _zombie.global_position.y, DEATH_POS.z)) < 3.0,
		"двойник стоит в точке смерти (%.1f, %.1f)" % [_zombie.global_position.x, _zombie.global_position.z])
	ck(_zombie.enemy_id == "player_zombie", "id врага — player_zombie")
	ck(_zombie.health.max_health == 50.0, "у двойника 50 HP")
	ck(_zombie.xp_reward == 60, "за двойника дают 60 XP")
	var zombie_config := GameDB.get_enemy_def("player_zombie")
	var base_speed := float(zombie_config["move_speed_factor"])
	var sprint_multiplier := float(zombie_config["sprint_speed_mult"])
	ck(is_equal_approx(_zombie.move_speed_factor, base_speed), "базовая скорость соответствует GameDB")
	var melee := _zombie.attack as MeleeAttackComponent
	ck(melee != null and absf(melee.windup_time - 0.24) < 0.001, "замах 0.24 с")
	ck(melee != null and absf(melee.attack_range - 1.85) < 0.001, "дистанция атаки 1.85 м")
	ck(melee != null and absf(melee.cooldown - 0.95) < 0.001, "откат атаки 0.95 с")
	ck(melee != null and absf(melee.hit_tolerance - 0.75) < 0.001, "допуск попадания 0.75 м")
	ck(_zombie.is_humanoid_corpse(), "труп считается гуманоидным")
	ck(_zombie.loot_slots.size() == PlayerZombie.SLOT_BP_START + _capacity, "у двойника слоты под вещи (%d)" % _zombie.loot_slots.size())

	var expected := SaveManager.deserialize_slot_array(_saved_slots, _saved_slots.size())
	ck(SaveManager.serialize_slot_array(_zombie.loot_slots) == SaveManager.serialize_slot_array(expected), "все слоты двойника восстановлены из сейва")

	var bp_sd: Dictionary = _zombie.loot_slots[PlayerZombie.SLOT_BACKPACK_EQUIP]
	var bp_item: ItemData = bp_sd.get("item") as ItemData
	ck(bp_item != null and bp_item.id == "backpack_basic", "рюкзак-контейнер сохранён на трупе")
	var zbp_meta: Dictionary = bp_sd.get("meta", {}) as Dictionary
	ck(zbp_meta.get("slots") is Array and (zbp_meta.get("slots") as Array).is_empty(), "содержимое рюкзака лежит отдельными слотами")
	ck(_zombie.loot_slots[PlayerZombie.SLOT_HAND_RIGHT].get("item") == null, "правая рука трупа пуста")
	ck(_zombie.loot_slots[PlayerZombie.SLOT_HAND_LEFT].get("item") == null, "левая рука трупа пуста")

	for idx in [PlayerZombie.SLOT_ORE, PlayerZombie.SLOT_SLAG, PlayerZombie.SLOT_O2, PlayerZombie.SLOT_BATTERY]:
		var eq_item: ItemData = _zombie.loot_slots[idx].get("item") as ItemData
		if eq_item != null:
			_equip_expected[idx] = eq_item.id

	# ── Рывок на стамине ──
	_zombie.attack.is_winding_up = false
	_zombie.state = EnemyBase.State.CHASE
	_zombie.perception.distance = 6.0
	_zombie._sprint_stamina = 100.0
	_zombie._sprint_exhausted = false
	_zombie._update_sprint_state(1.0)
	ck(_zombie._is_sprinting, "на дистанции 6 м двойник переходит в рывок")
	ck(is_equal_approx(_zombie.move_speed_factor, base_speed * sprint_multiplier), "скорость рывка соответствует GameDB")
	ck(_zombie._sprint_stamina < 100.0, "стамина тратится в рывке (%.0f)" % _zombie._sprint_stamina)
	var stamina_mid: float = _zombie._sprint_stamina
	_zombie.perception.distance = 30.0
	_zombie._update_sprint_state(1.0)
	ck(not _zombie._is_sprinting, "вне дистанции рывок прекращается")
	ck(_zombie._sprint_stamina > stamina_mid, "стамина восстанавливается (%.0f)" % _zombie._sprint_stamina)
	ck(is_equal_approx(_zombie.move_speed_factor, base_speed), "после рывка скорость возвращается к базовой")

	# ── Заражённая зона и зомби-вид ──
	ck(_zombie._zone_decal != null and _zombie._zone_mat != null, "заражённая зона построена")
	if _zombie._zone_decal != null:
		var qm := _zombie._zone_decal.mesh as QuadMesh
		ck(qm != null and absf(qm.size.x - PlayerZombie.INFECTED_RADIUS * 2.1) < 0.01, "радиус зоны x2.1 (%.1f)" % (qm.size.x if qm else -1.0))
		ck(absf(_zombie._zone_decal.position.y - 0.04) < 0.001, "зона лежит на полу (y=0.04)")
		ck(_zombie._zone_mat.shader == PlayerZombie.INFECTED_SHADER, "материал зоны — infected_zone.gdshader")
	if DisplayServer.get_name() == "headless":
		ck(_zombie._gas_particles == null, "частицы газа отключены в headless")
	else:
		ck(_zombie._gas_particles != null, "частицы газа созданы")

	ck(_zombie._rig != null, "риг двойника существует")
	if _zombie._rig != null:
		ck(_zombie._rig._bio_growths.size() == 6, "на теле 6 био-наростов (%d)" % _zombie._rig._bio_growths.size())

		# Спина отражает РЕАЛЬНЫЙ лут трупа, а не жёстко надетый рюкзак
		var ore_on: bool = _zombie.loot_slots[PlayerZombie.SLOT_ORE].get("item") != null
		var slag_on: bool = _zombie.loot_slots[PlayerZombie.SLOT_SLAG].get("item") != null
		var bp_on: bool = _zombie.loot_slots[PlayerZombie.SLOT_BACKPACK_EQUIP].get("item") != null
		ck(_zombie._rig._backpack_node.visible == bp_on, "рюкзак на спине = слот рюкзака (%s)" % str(bp_on))
		ck(_zombie._rig._ore_canister_node.visible == ore_on, "колба руды на спине = слот канистры (%s)" % str(ore_on))
		ck(_zombie._rig._slag_canister_node.visible == slag_on, "бак шлака на спине = слот бака (%s)" % str(slag_on))

		var vc: Color = _zombie._rig._mat_visor.emission
		ck(_zombie._rig._mat_visor.emission_enabled and vc.b > vc.g and vc.r > vc.g,
			"визор двойника светится фиолетовым")

	# Старая заглушка-канистра за спиной удалена: под моделью нет цилиндров-баллонов
	# (декаль заражения — QuadMesh на полу, её не считаем)
	if _zombie._model != null:
		var stub_meshes: int = 0
		for c in _zombie._model.get_children():
			if c is MeshInstance3D and (c as MeshInstance3D).mesh is CylinderMesh:
				stub_meshes += 1
		ck(stub_meshes == 0, "за спиной нет лишней заглушки-баллона (%d цилиндров)" % stub_meshes)

	# Предметы из рук восстановлены в мире.
	var pickups: Array = get_tree().get_nodes_in_group("world_pickups")
	var restored: Dictionary = {}
	for p in pickups:
		if p is WorldPickup and (p as WorldPickup).item_data != null:
			restored[(p as WorldPickup).item_data.id] = true
	ck(restored.has("tool_drill") and restored.has("laser_pistol"), "упавшие из рук вещи восстановлены на уровне")


# ── Проверки после убийства ───────────────────────────────────
func _kill_checks() -> void:
	ck(main._live_doppelgangers.is_empty(), "координатор сбросил ссылку на двойника")
	ck(main.save_manager.get_doppelgangers_for_level(1).is_empty(), "запись двойника очищена из сейва")
	ck(int(main.save_manager.data.entity.power) == 5, "Двойник вернул 10 из 15 Силы")
	main._on_doppelganger_killed(_zombie, _zombie.spawn_key)
	ck(int(main.save_manager.data.entity.power) == 5, "Повтор гибели двойника не возвращает Силу")
	ck(main.player.stats.xp == 0, "за убийство двойника нет XP (всего %d)" % main.player.stats.xp)
	if _zombie == null or not is_instance_valid(_zombie):
		ck(false, "труп двойника существует")
		return
	ck(_zombie.is_in_group("lootable_corpses"), "двойник стал облутаемым трупом")
	ck(_zombie.has_any_loot(), "вещи игрока остались в трупе")


# ── Гуманоидное окно обыска ──────────────────────────────────
func _loot_window_checks() -> void:
	var win: HumanoidLootWindowUI = main.humanoid_loot_window
	ck(win != null, "окно обыска двойника создано")
	if win == null:
		return
	main._on_corpse_loot_requested(_zombie)
	ck(win.visible, "окно обыска открылось")
	ck(win.current_corpse == _zombie, "окно привязано к трупу двойника")
	ck(win.window_title.contains("Обыск двойника"), "заголовок окна — обыск двойника")

	var inv: InventoryComponent = main.player.inventory
	ck(inv.backpack_equip_slot.get("item") == null, "у игрока пустой слот рюкзака перед обыском")
	ck(win._bp_slot_uis.size() == _capacity, "в окне слотов рюкзака трупа (%d)" % win._bp_slot_uis.size())

	var expected_counts: Dictionary = {}
	for slot in _zombie.loot_slots:
		var item := slot.get("item") as ItemData
		if item != null:
			expected_counts[item.id] = int(expected_counts.get(item.id, 0)) + int(slot.count)
	var before := _inventory_counts(inv)
	win._on_take_all_pressed()

	ck(not _zombie.has_any_loot(), "«Забрать всё» опустошило труп")
	ck(inv.backpack_equip_slot.get("item") != null and (inv.backpack_equip_slot.get("item") as ItemData).id == "backpack_basic",
		"рюкзак умно надет в пустой слот игрока")
	var smart_ok: bool = true
	for idx in _equip_expected.keys():
		var target: String = ""
		match int(idx):
			PlayerZombie.SLOT_ORE: target = "ore_canister"
			PlayerZombie.SLOT_SLAG: target = "slag_canister"
			PlayerZombie.SLOT_O2: target = "o2_tank"
			PlayerZombie.SLOT_BATTERY: target = "battery"
		if target.is_empty():
			continue
		var got: ItemData = inv.get_slot(target, 0).get("item") as ItemData
		if got == null or got.id != str(_equip_expected[idx]):
			smart_ok = false
	ck(smart_ok, "снаряжение заняло свои пустые слоты (%d поз.)" % _equip_expected.size())
	var after := _inventory_counts(inv)
	for id in expected_counts:
		ck(int(after.get(id, 0)) - int(before.get(id, 0)) == int(expected_counts[id]),
			"возвращено точное количество %s" % id)

	# Опустевший труп больше ничего не держит за спиной
	if _zombie._rig != null:
		ck(not _zombie._rig._backpack_node.visible, "после обыска ранец исчез со спины трупа")
		ck(not _zombie._rig._ore_canister_node.visible and not _zombie._rig._slag_canister_node.visible,
			"после обыска колбы исчезли со спины трупа")
	ck(not win.visible, "окно закрылось после полного обыска")


func _fade_checks() -> void:
	if _zombie == null or not is_instance_valid(_zombie):
		ck(false, "труп доступен для проверки затухания")
		return
	if _zombie._zone_decal != null:
		ck(not _zombie._zone_decal.visible, "декаль заражения скрыта после смерти")

func _inventory_counts(inv: InventoryComponent) -> Dictionary:
	var counts := {}
	var slots: Array = inv.backpack_slots + inv.belt_slots + inv.chest_slots
	for id in InventoryComponent.SINGLE_EQUIP_CONTAINERS:
		slots.append(inv.get_slot(id, 0))
	for slot in slots:
		var item := slot.get("item") as ItemData
		if item != null:
			counts[item.id] = int(counts.get(item.id, 0)) + int(slot.count)
	return counts
