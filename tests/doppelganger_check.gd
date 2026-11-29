
extends SceneTree
# Проверка цены смерти: потеря снаряжения, оживший двойник, Резонанс Сущности
# и зашивание дальних тоннелей рубцовой породой.
# Запуск: godot --headless --path <proj> --script res://tests/doppelganger_check.gd

const TEST_SLOT: String = "__doppelganger_test"
const DEATH_POS: Vector3 = Vector3(30.0, 0.8, 10.0)

var checks: int = 0
var fails: int = 0

var main: Node = null
var phase: String = "boot"
var started_ms: int = 0

var _zombie: PlayerZombie = null
var _deltas_before: int = 0
var _xp_before: int = 0
var _heal_seen: bool = false


func ck(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  OK   ", label)
	else:
		fails += 1
		print("  FAIL ", label)


func _initialize() -> void:
	print("── Цена смерти: двойник, резонанс, зашивание тоннелей ──")
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	started_ms = Time.get_ticks_msec()


func _physics_process(_delta: float) -> bool:
	if Time.get_ticks_msec() - started_ms > 180000:
		ck(false, "таймаут, фаза=%s lvl=%d" % [phase, main.current_level if main else -1])
		_finish()
		return true
	if main == null:
		return false

	match phase:
		"boot":
			main.save_manager.create_new_game(TEST_SLOT, 777001)
			main.save_menu.visible = false
			main._enter_level_session(0)
			phase = "base_wait"
		"base_wait":
			if main._is_transitioning:
				return false
			phase = "to_mine"
		"to_mine":
			main._on_elevator_descend_requested(1)
			phase = "mine_wait"
		"mine_wait":
			if main._is_transitioning:
				return false
			ck(main.current_level == 1, "игрок спустился на уровень -1")
			_setup_death()
			phase = "death_wait"
		"death_wait":
			if main._is_transitioning or main.current_level != 0:
				return false
			_death_checks()
			phase = "back_to_mine"
		"back_to_mine":
			main._on_elevator_descend_requested(1)
			phase = "back_wait"
		"back_wait":
			if main._is_transitioning:
				return false
			_doppel_checks()
			phase = "kill"
		"kill":
			_zombie = main._live_doppelganger
			if _zombie == null or not is_instance_valid(_zombie):
				ck(false, "двойник существует перед убийством")
				phase = "done"
				return false
			_zombie.take_damage(1000.0, Vector3.ZERO, _zombie.global_position)
			phase = "kill_wait"
		"kill_wait":
			_kill_checks()
			phase = "done"
		"done":
			_finish()
			return true
	return false


func _finish() -> void:
	DirAccess.remove_absolute("user://saves/%s.json" % TEST_SLOT)
	print("")
	print("RESULT checks=%d fails=%d" % [checks, fails])


# ── Подготовка: лут в рюкзаке, XP и дальние дельты, затем смерть ──
func _setup_death() -> void:
	var inv: InventoryComponent = main.player.inventory
	ck(inv != null, "у игрока есть инвентарь")

	inv.add_item(OreCatalog.make_ore_item(ChunkData.MaterialType.ORE_KORIT), 5, {})
	var flare := ItemData.new()
	flare.id = "flare"
	flare.display_name = "Файер"
	flare.item_type = ItemData.ItemType.FLARE
	flare.max_stack = 16
	flare.weight = 0.06
	flare.icon_color = Color(1.0, 0.6, 0.1)
	flare.short_label = "FLR"
	inv.add_item(flare, 4, {})

	main.player.stats.add_xp(120, "test")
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
	# Реальная цепочка смерти: пустой баллон -> удушье -> player_died -> координатор
	inv.o2_tank_slot.meta["charge"] = 0.0
	main.player.survival.oxygen = 0.0
	main.player.survival.suffocation_timer = SuitSurvivalComponent.SUFFOCATION_GRACE + 0.1
	main.player.survival._process(0.02)


# ── Проверки сразу после смерти ───────────────────────────────
func _death_checks() -> void:
	var inv: InventoryComponent = main.player.inventory
	ck(main.player.survival.is_dead == false, "костюм восстановлен после смерти")
	ck(main.player.stats.xp == _xp_before, "опыт сохранён при смерти (%d)" % main.player.stats.xp)
	ck(main.save_manager.get_resonance() == 1, "Резонанс Сущности вырос до 1")

	var left_ore: int = 0
	var left_flare: int = 0
	for s in inv.backpack_slots:
		var it: ItemData = s.get("item") as ItemData
		if it == null:
			continue
		if it.id == "ore_korit":
			left_ore += int(s.get("count", 0))
		elif it.id == "flare":
			left_flare += int(s.get("count", 0))
	ck(left_ore == 0, "руда из рюкзака потеряна")
	ck(left_flare == 0, "файеры из рюкзака потеряны")

	var has_drill: bool = false
	for s in inv.backpack_slots:
		var it: ItemData = s.get("item") as ItemData
		if it != null and it.id == "tool_drill":
			has_drill = true
	ck(has_drill, "невыбрасываемый бур остался у игрока")

	ck(inv.ore_canister_slot.get("item") != null and inv.slag_canister_slot.get("item") != null, "выдан аварийный комплект канистр")
	# Баллон продолжает тихо травить O2, пока идёт переход на базу — допускаем просадку
	var o2_charge: float = float(inv.o2_tank_slot.meta.get("charge", 0.0))
	ck(inv.o2_tank_slot.get("item") != null and o2_charge > 40.0 and o2_charge <= 50.0, "аварийный баллон O2 примерно на 50% (%.1f)" % o2_charge)
	var bat_charge: float = float(inv.battery_slot.meta.get("charge", 0.0))
	ck(inv.battery_slot.get("item") != null and bat_charge > 40.0 and bat_charge <= 50.0, "аварийный аккумулятор примерно на 50% (%.1f)" % bat_charge)

	ck(main.save_manager.has_doppelganger(), "запись двойника создана")
	var rec: Dictionary = main.save_manager.get_doppelganger()
	ck(int(rec.get("level", 0)) == 1, "двойник привязан к уровню -1")
	ck(absf(float(rec.get("x", 0.0)) - DEATH_POS.x) < 0.5 and absf(float(rec.get("z", 0.0)) - DEATH_POS.z) < 0.5,
		"двойник записан в точке смерти (%.1f, %.1f)" % [float(rec.get("x", 0.0)), float(rec.get("z", 0.0))])
	ck((rec.get("slots", []) as Array).size() > 0, "вещи игрока упакованы в запись двойника")


# ── Проверки после повторного спуска ──────────────────────────
func _doppel_checks() -> void:
	var after: int = main.save_manager.get_level_delta_count(1)
	ck(after < _deltas_before, "Сущность зашила часть тоннелей (%d -> %d)" % [_deltas_before, after])

	_zombie = main._live_doppelganger
	ck(_zombie != null and is_instance_valid(_zombie), "двойник заспавнен на уровне")
	if _zombie == null:
		return
	ck(absf(_zombie.global_position.x - DEATH_POS.x) < 1.5 and absf(_zombie.global_position.z - DEATH_POS.z) < 1.5,
		"двойник стоит в точке смерти (%.1f, %.1f)" % [_zombie.global_position.x, _zombie.global_position.z])
	ck(_zombie.loot_slots.size() == PlayerZombie.DOUBLE_LOOT_SLOTS, "у двойника 24 слота под вещи игрока")

	var carried_ore: bool = false
	var carried_flare: bool = false
	for s in _zombie.loot_slots:
		var it: ItemData = s.get("item") as ItemData
		if it == null:
			continue
		if it.id == "ore_korit":
			carried_ore = true
		elif it.id == "flare":
			carried_flare = true
	ck(carried_ore, "двойник несёт потерянную руду")
	ck(carried_flare, "двойник несёт потерянные файеры")
	ck(_zombie.health.max_health == 45.0, "у двойника 45 HP")
	ck(_zombie.enemy_id == "player_zombie", "id врага — player_zombie")
	ck(_zombie.xp_reward == 60, "за двойника дают 60 XP")


# ── Проверки после убийства ───────────────────────────────────
func _kill_checks() -> void:
	ck(main._live_doppelganger == null, "координатор сбросил ссылку на двойника")
	ck(not main.save_manager.has_doppelganger(), "запись двойника очищена из сейва")
	ck(main.save_manager.get_resonance() == 0, "Резонанс Сущности вернулся к 0")
	if _zombie == null or not is_instance_valid(_zombie):
		ck(false, "труп двойника существует")
		return
	ck(_zombie.is_in_group("lootable_corpses"), "двойник стал облутаемым трупом")
	ck(_zombie.has_any_loot(), "вещи игрока остались в трупе")
	ck(main.player.stats.xp >= _xp_before + 60, "за убийство двойника начислено 60 XP (всего %d)" % main.player.stats.xp)