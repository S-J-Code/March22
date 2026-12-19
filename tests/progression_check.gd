
extends SceneTree
# Проверка прогрессии: гейтинг уровней бур-лифта, пробитие за тировую руду,
# постоянные апгрейды Бура/Костюма/Сортировщика и их сохранение.
# Запуск: godot --headless --path <proj> --script res://tests/progression_check.gd

const TEST_SLOT: String = "__progression_test"

var checks: int = 0
var fails: int = 0

var main: Node = null
var phase: String = "boot"
var started_ms: int = 0

var _pm: ProgressionManager = null
var _inv: InventoryComponent = null
var _chest: BaseStationsImpl.BaseChest = null


func ck(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  OK   ", label)
	else:
		fails += 1
		print("  FAIL ", label)


func _initialize() -> void:
	print("── Прогрессия: бур-лифт и апгрейды ──")
	_pm = ProgressionManager.new()
	root.add_child(_pm)
	_inv = InventoryComponent.new()
	root.add_child(_inv)
	_chest = BaseStationsImpl.BaseChest.new()
	root.add_child(_chest)

	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	started_ms = Time.get_ticks_msec()


func _physics_process(_delta: float) -> bool:
	if Time.get_ticks_msec() - started_ms > 120000:
		ck(false, "таймаут, фаза=%s" % phase)
		_finish()
		return true
	if main == null:
		return false

	match phase:
		"boot":
			phase = "unit"
		"unit":
			_unit_checks()
			phase = "new_game"
		"new_game":
			main.save_manager.create_new_game(TEST_SLOT, 777001)
			main.save_menu.visible = false
			main._enter_level_session(0)
			phase = "base_wait"
		"base_wait":
			if main._is_transitioning:
				return false
			phase = "gate"
		"gate":
			_gate_checks()
			phase = "descend_closed"
		"descend_closed":
			main._on_elevator_descend_requested(2)
			phase = "descend_closed_wait"
		"descend_closed_wait":
			if main._is_transitioning:
				return false
			ck(main.current_level == 0, "спуск на закрытый уровень -2 заблокирован")
			phase = "descend_open"
		"descend_open":
			main._on_elevator_descend_requested(1)
			phase = "descend_open_wait"
		"descend_open_wait":
			if main._is_transitioning:
				return false
			ck(main.current_level == 1, "на открытый уровень -1 спуск работает")
			phase = "done"
		"done":
			_finish()
			return true
	return false


func _finish() -> void:
	DirAccess.remove_absolute("user://saves/%s.json" % TEST_SLOT)
	print("")
	print("RESULT checks=%d fails=%d" % [checks, fails])


# ── Юнит-уровень: рецепты, апгрейды, бонусы, сохранение ──────
func _unit_checks() -> void:
	ck(_pm.max_unlocked_level == 1, "на старте открыт только уровень 1")
	ck(_pm.get_next_unlock_level() == 2, "следующий к пробитию — уровень 2")
	ck(not _pm.can_unlock_next_level(_inv, _chest), "без руды пробитие невозможно")
	ck(not _pm.unlock_next_level(_inv, _chest), "пробитие без ресурсов отклонено")
	ck(_pm.max_unlocked_level == 1, "уровень остался закрытым")
	ck(_pm.is_level_unlocked(1) and not _pm.is_level_unlocked(2), "is_level_unlocked различает уровни")

	# Складываем ровно нужный набор в сундук базы
	_chest._add_to_chest(OreCatalog.make_ore_item(ChunkData.MaterialType.ORE_KORIT), 12, {})
	_chest._add_to_chest(OreCatalog.make_ore_item(ChunkData.MaterialType.ORE_LUMIT), 6, {})
	_chest._add_to_chest(OreCatalog.make_ore_item(ChunkData.MaterialType.ORE_VALF), 2, {})
	ck(_pm.can_unlock_next_level(_inv, _chest), "с нужной рудой пробитие доступно")
	ck(_pm.unlock_next_level(_inv, _chest), "бур-лифт пробит")
	ck(_pm.max_unlocked_level == 2, "открыт уровень 2")
	ck(CraftRecipes.count_item_available("ore_korit", _inv, _chest) == 0, "Корит списан из сундука")
	ck(CraftRecipes.count_item_available("ore_valf", _inv, _chest) == 0, "Вальф списан из сундука")
	ck(_pm.get_elevator_unlock_recipe(3).size() == 3, "рецепт уровня 3 содержит 3 ресурса")
	ck(_pm.get_elevator_unlock_recipe(99).is_empty(), "для несуществующего уровня рецепта нет")

	# ── Апгрейд Бура ──
	var speed0: float = _pm.get_drill_speed_mult()
	_chest._add_to_chest(OreCatalog.make_ore_item(ChunkData.MaterialType.ORE_KORIT), 10, {})
	_chest._add_to_chest(OreCatalog.make_ore_item(ChunkData.MaterialType.ORE_LUMIT), 6, {})
	ck(_pm.get_upgrade_tier("drill") == 1, "бур на тире 1")
	ck(_pm.can_buy_upgrade("drill", _inv, _chest), "апгрейд бура доступен")
	ck(_pm.buy_upgrade("drill", _inv, _chest), "апгрейд бура куплен")
	ck(_pm.drill_tier == 2, "бур перешёл на тир 2")
	ck(_pm.get_drill_speed_mult() > speed0, "скорость бурения выросла (%.2f -> %.2f)" % [speed0, _pm.get_drill_speed_mult()])
	ck(_pm.get_drill_battery_mult() < 1.0, "расход батареи бура упал (%.2f)" % _pm.get_drill_battery_mult())
	ck(not _pm.can_buy_upgrade("drill", _inv, _chest), "второй апгрейд без ресурсов недоступен")

	# ── Апгрейд Костюма ──
	_chest._add_to_chest(OreCatalog.make_ore_item(ChunkData.MaterialType.ORE_KORIT), 8, {})
	_chest._add_to_chest(InventoryComponent.make_loot_item("mite_chitin", "Хитин клеща", "CHT", Color(0.5, 0.4, 0.3), 0.14, "", "", ""), 4, {})
	_chest._add_to_chest(OreCatalog.make_ore_item(ChunkData.MaterialType.ORE_VYAZNIK), 6, {})
	ck(_pm.buy_upgrade("suit", _inv, _chest), "апгрейд костюма куплен")
	ck(_pm.suit_tier == 2, "костюм на тире 2")
	ck(is_equal_approx(_pm.get_suit_max_integrity(), 125.0), "макс. целостность 125")
	# player_rpg.json: suit_breach_reduction_per_tier = 0.05 -> на тире 2 множитель 0.95
	ck(is_equal_approx(_pm.get_breach_chance_mult(), 0.95), "шанс пробоины x0.95")
	ck(is_equal_approx(_pm.get_lava_damage_mult(), 1.0), "броня не меняет урон лавы — это отдельный модуль ботинок")

	# ── Отдельные модули фонаря и ботинок ──
	_chest._add_to_chest(OreCatalog.make_ore_item(ChunkData.MaterialType.ORE_KORIT), 6, {})
	_chest._add_to_chest(OreCatalog.make_ore_item(ChunkData.MaterialType.ORE_LUMIT), 8, {})
	ck(_pm.buy_upgrade("flashlight", _inv, _chest), "апгрейд фонаря куплен")
	ck(_pm.flashlight_tier == 2, "фонарь перешёл на тир 2")
	ck(is_equal_approx(_pm.get_flashlight_range_mult(), 1.12), "дальность фонаря выросла на 12%")
	ck(is_equal_approx(_pm.get_flashlight_energy_mult(), 1.15), "сила свечения выросла на 15%")
	ck(is_equal_approx(_pm.get_flashlight_width_mult(), 1.06), "ширина луча выросла на 6%")

	_chest._add_to_chest(OreCatalog.make_ore_item(ChunkData.MaterialType.ORE_KORIT), 6, {})
	_chest._add_to_chest(OreCatalog.make_ore_item(ChunkData.MaterialType.ORE_VYAZNIK), 8, {})
	ck(_pm.buy_upgrade("boots", _inv, _chest), "апгрейд ботинок куплен")
	ck(_pm.boots_tier == 2, "ботинки перешли на тир 2")
	ck(is_equal_approx(_pm.get_lava_damage_mult(), 0.82), "ботинки уменьшают урон лавы на 18%")

	# ── Апгрейд Сортировщика ──
	_chest._add_to_chest(OreCatalog.make_ore_item(ChunkData.MaterialType.ORE_KORIT), 8, {})
	_chest._add_to_chest(OreCatalog.make_ore_item(ChunkData.MaterialType.ORE_LUMIT), 4, {})
	ck(_pm.buy_upgrade("sorter", _inv, _chest), "апгрейд сортировщика куплен")
	ck(is_equal_approx(_pm.get_sorter_speed(), 18.0), "скорость сортировщика 18 ед/с")

	ck(_pm.get_upgrade_tier("nonsense") == 1, "неизвестный апгрейд читается как тир 1")
	ck(not _pm.buy_upgrade("nonsense", _inv, _chest), "неизвестный апгрейд не покупается")

	# ── Бонусы костюма от прогрессии ──
	var surv := SuitSurvivalComponent.new()
	root.add_child(surv)
	surv.set_process(false)
	surv.bind_progression(_pm)
	ck(is_equal_approx(surv.max_integrity, 125.0), "SuitSurvivalComponent берёт целостность из тира")
	ck(surv.breach_chance_mult < 1.0 and is_equal_approx(surv.lava_damage_mult, 0.82), "броня снижает пробоины, а ботинки отдельно снижают урон лавы")
	surv.breach_chance_mult = 0.0
	var any_breach: bool = false
	for i in range(50):
		if surv.roll_breach(1.0):
			any_breach = true
	ck(not any_breach, "roll_breach при множителе 0 не даёт пробоин")
	surv.breach_chance_mult = 1.0
	var all_breach: bool = true
	for i in range(50):
		if not surv.roll_breach(1.0):
			all_breach = false
	ck(all_breach, "roll_breach при шансе 1.0 всегда даёт пробоину")
	surv.bind_progression(null)
	ck(is_equal_approx(surv.max_integrity, 100.0), "без прогрессии костюм возвращается к 100")

	# ── Сохранение / загрузка ──
	var sm := SaveManager.new()
	root.add_child(sm)
	sm.create_new_game(TEST_SLOT, 777001)
	sm.capture_progression(_pm)
	sm.save_game()
	ck(int(sm.data.get("max_unlocked_level", 0)) == 2, "max_unlocked_level синхронизирован в сейв")

	var pm2 := ProgressionManager.new()
	root.add_child(pm2)
	ck(sm.load_game(TEST_SLOT), "тестовый слот читается")
	sm.restore_progression(pm2)
	ck(pm2.max_unlocked_level == 2, "открытые уровни пережили сохранение")
	ck(pm2.drill_tier == 2 and pm2.suit_tier == 2 and pm2.sorter_tier == 2, "тиры старых апгрейдов пережили сохранение")
	ck(pm2.flashlight_tier == 2 and pm2.boots_tier == 2, "тиры фонаря и ботинок пережили сохранение")

	# Старый сейв знал только max_unlocked_level
	sm.data.erase("progression")
	sm.data["max_unlocked_level"] = 4
	sm.save_game()
	sm.load_game(TEST_SLOT)
	var pm3 := ProgressionManager.new()
	root.add_child(pm3)
	sm.restore_progression(pm3)
	ck(pm3.max_unlocked_level == 4, "старый сейв с max_unlocked_level не теряет прогресс")
	ck(pm3.drill_tier == 1, "без данных прогрессии тиры стартуют с 1")
	ck(pm3.flashlight_tier == 1 and pm3.boots_tier == 1, "новые модули старого сейва стартуют с 1")
	DirAccess.remove_absolute("user://saves/%s.json" % TEST_SLOT)


func _gate_checks() -> void:
	ck(main.progression != null, "у координатора есть ProgressionManager")
	ck(main.progression.max_unlocked_level == 1, "новая игра открывает только уровень 1")
	ck(main.player.progression == main.progression, "игрок знает о прогрессии")
	ck(main.player.survival.progression == main.progression, "костюм знает о прогрессе")
	ck(main.base_world != null and main.base_world.ore_sorter != null, "база с сортировщиком загружена")
	ck(is_equal_approx(main.base_world.ore_sorter.sort_speed, 12.0), "сортировщик на базовой скорости 12 ед/с")
	ck(int(main.save_manager.data.get("max_unlocked_level", 0)) == 1, "сейв знает про единственный открытый уровень")
	ck(main.elevator_panel != null and not main.elevator_panel._action_btn.disabled, "для уровня 1 кнопка спуска активна")
	main.elevator_panel.update_state(2, false, 1)
	ck(main.elevator_panel._action_btn.disabled, "для закрытого уровня 2 кнопка спуска заблокирована")
	ck(str(main.elevator_panel._lvl_label.text).contains("ЗАКРЫТ"), "закрытый уровень подписан")
