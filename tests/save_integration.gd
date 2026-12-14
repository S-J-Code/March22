extends SceneTree
# Сквозная проверка сохранения через main.tscn: база -> шахта -> база.
# Сундук, сортировщик (с досчётом простоя), зарядник, инвентарь игрока и выбранный уровень.
# Использует отдельный слот, реальные сейвы игрока не трогает.

var main: Node = null
var t: int = 0
var checks: int = 0
var fails: int = 0
var phase: String = ""
var sorter_total_before: float = 0.0

const TEST_SLOT: String = "__save_integration"
const ID = preload("res://scripts/inventory/item_data.gd")
const CD = preload("res://scripts/world/chunk_data.gd")
const OC = preload("res://scripts/inventory/ore_catalog.gd")


func ck(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  OK   ", label)
	else:
		fails += 1
		print("  FAIL ", label)


func _initialize() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _make_canister() -> ItemData:
	var can := ID.new()
	can.id = "ore_canister"
	can.display_name = "Канистра руды"
	can.item_type = ID.ItemType.ORE_CANISTER
	can.max_stack = 1
	can.icon_color = Color(0.2, 0.6, 0.9, 1.0)
	can.short_label = "ORE"
	can.weight = 0.8
	return can


func _physics_process(_delta: float) -> bool:
	t += 1
	if t < 5:
		return false

	# ── Фаза 1: новая игра, база ──
	if t == 5:
		main.save_manager.create_new_game(TEST_SLOT)
		# Реальный вход ставит флаг сессии в _on_start_new_game; тест входит напрямую.
		main._session_active = true
		main._enter_level_session(0)
		phase = "base"
		return false

	if main._is_transitioning:
		return false

	if phase == "base" and main.current_level == 0 and main.base_world != null:
		var bw = main.base_world
		# Зарядник по прогрессии строится игроком — ставим его для проверки сохранения.
		bw.spawn_built_entry({"bp_id": "bp_battery_charger", "x": 1.8, "z": 2.2, "rot_steps": 0})
		var inv = main.player.inventory

		# Правка В: уровни строго 1..5
		for i in range(12):
			main._on_elevator_step_requested(1)
		ck(main.selected_mine_level == 5, "шаг лифта вверх упирается в уровень 5 (got %d)" % main.selected_mine_level)
		for i in range(12):
			main._on_elevator_step_requested(-1)
		ck(main.selected_mine_level == 1, "шаг лифта вниз упирается в уровень 1 (got %d)" % main.selected_mine_level)
		main._on_elevator_step_requested(1)
		main._on_elevator_step_requested(1)
		ck(main.selected_mine_level == 3, "выбран уровень 3")

		# Правка Г на базе: панель только у площадки
		main.player.global_position = bw.elevator_pad.global_position + Vector3(6.0, 0.0, 6.0)
		main._sync_elevator_ui()
		ck(not main.elevator_panel.visible, "на базе панель лифта скрыта, когда игрок отошёл")
		main.player.global_position = bw.elevator_pad.global_position + Vector3(1.0, 0.0, 1.0)
		main._sync_elevator_ui()
		ck(main.elevator_panel.visible, "на базе панель лифта видна у площадки")

		# Готовим состояние на базе
		bw.chest.set_loot_slot(0, {"item": OC.make_ore_item(CD.MaterialType.ORE_AURIT), "count": 5, "meta": {}})
		var can := _make_canister()
		var can_meta: Dictionary = {"capacity": 100.0, "total": 60.0, "ores": {CD.MaterialType.ORE_LUMIT: 60.0}}
		bw.ore_sorter.set_loot_slot(0, {"item": can, "count": 1, "meta": can_meta})
		bw.ore_sorter.is_running = true
		sorter_total_before = float(can_meta["total"])
		bw.battery_charger.set_loot_slot(0, {"item": inv.battery_slot.item, "count": 1, "meta": {"charge": 12.0, "max_charge": 100.0}})
		bw.battery_charger.set_loot_slot(5, {"item": OC.make_ore_item(CD.MaterialType.ORE_LUMIT), "count": 4, "meta": {}})
		# Стартовый рюкзак — 10 ячеек (data/items.json), поэтому берём последнюю.
		var bp_idx: int = inv.backpack_slots.size() - 1
		inv.backpack_slots[bp_idx] = {"item": OC.make_ore_item(CD.MaterialType.ORE_NEKRIT), "count": 9, "meta": {}}

		main._save_all_state()
		var saved: Dictionary = main.save_manager.data
		var st: Dictionary = saved.get("base_stations", {})
		ck(st.has("base_chest") and st.has("ore_sorter") and st.has("battery_charger"),
			"в сейв попали все три станка (%s)" % str(st.keys()))
		var pinv: Dictionary = main.save_manager.player_profile.get("player_inventory", {})
		ck(pinv.has("backpack") and pinv.has("hand_right") and pinv.has("o2_tank"),
			"в сейв попал инвентарь игрока (%s)" % str(pinv.keys()))
		ck(int(saved.get("selected_level", 0)) == 3, "в сейв попал выбранный уровень 3")
		ck(FileAccess.file_exists(main.save_manager.get_slot_path(TEST_SLOT)), "файл сейва создан на диске")

		# Прогрессия гейтит спуск — этот тест про сейв, поэтому открываем все уровни
		main.progression.max_unlocked_level = 5
		# Правка В: прямой запрос уровня 9 прижимается к 5 и запускает спуск
		phase = "to_mine"
		main._on_elevator_descend_requested(9)
		ck(main.selected_mine_level == 5, "запрос уровня 9 прижат к 5 (got %d)" % main.selected_mine_level)
		return false

	# ── Фаза 2: шахта ──
	if phase == "to_mine" and main.current_level == 5 and main.mine_level != null:
		ck(main.base_world == null, "база выгружена при спуске")
		ck(main.mine_return_pad != null, "ссылка на площадку возврата в шахте получена")

		# Игрок «ушёл в шахту» на 5 секунд: сдвигаем метку времени в сохранённом сортировщике
		var sr: Dictionary = (main.save_manager.data.get("base_stations", {}) as Dictionary)["ore_sorter"]
		sorter_total_before = float((sr["slots"][0] as Dictionary)["meta"]["total"])
		sr["saved_at_unix"] = Time.get_unix_time_from_system() - 5.0

		main.player.global_position = main.mine_return_pad.global_position + Vector3(7.0, 0.0, 7.0)
		main._sync_elevator_ui()
		ck(not main.elevator_panel.visible, "в шахте панель скрыта, когда игрок отошёл от площадки")
		main.player.global_position = main.mine_return_pad.global_position + Vector3(1.0, 0.0, 1.0)
		main._sync_elevator_ui()
		ck(main.elevator_panel.visible and main.elevator_panel.is_in_mine,
			"в шахте панель видна у площадки возврата и предлагает «На базу»")

		phase = "back_to_base"
		main._enter_level_session(0)
		return false

	# ── Фаза 3: возврат на базу — всё на месте ──
	if phase == "back_to_base" and main.current_level == 0 and main.base_world != null:
		var bw = main.base_world
		var inv = main.player.inventory

		var chest_sd: Dictionary = bw.chest.get_loot_slot(0)
		ck(chest_sd.get("item") != null and (chest_sd["item"] as ItemData).id == "ore_aurit" and int(chest_sd["count"]) == 5,
			"сундук после возврата: 5 Аурита на месте")

		var produced: int = 0
		for i in range(BaseStationsImpl.OreSorterStation.INPUT_SLOTS, BaseStationsImpl.OreSorterStation.TOTAL_SLOTS):
			var s: Dictionary = bw.ore_sorter.get_loot_slot(i)
			if s.get("item") != null:
				produced += int(s.get("count", 0))
		ck(produced >= int(sorter_total_before) and produced <= int(sorter_total_before) + 1,
			"сортировщик досчитал ~%.0f ед за 5 сек простоя игрока в шахте (got %d)" % [sorter_total_before, produced])
		ck(not bw.ore_sorter.is_running, "сортировщик остановился, разобрав канистру")
		ck(is_equal_approx(float(bw.ore_sorter.get_loot_slot(0)["meta"].get("total", -1.0)), 0.0),
			"входная канистра сортировщика пуста")

		var bat_sd: Dictionary = bw.battery_charger.get_loot_slot(0)
		ck(bat_sd.get("item") != null and is_equal_approx(float(bat_sd["meta"].get("charge", 0.0)), 12.0),
			"зарядник после возврата: батарея на 12% на месте")
		ck(int(bw.battery_charger.get_loot_slot(5).get("count", 0)) == 4, "зарядник: 4 Люмита на месте")

		var bp_idx: int = inv.backpack_slots.size() - 1
		ck(inv.backpack_slots[bp_idx].get("item") != null and (inv.backpack_slots[bp_idx]["item"] as ItemData).id == "ore_nekrit" \
			and int(inv.backpack_slots[bp_idx]["count"]) == 9, "инвентарь игрока пережил спуск и возврат (9 Некрита)")
		ck(bw.elevator_pad.selected_level == 3, "выбранный уровень 3 восстановлен на площадке (got %d)" % bw.elevator_pad.selected_level)

		# Повторный сейв -> новый SaveManager -> сверка файла на диске
		main._save_all_state()
		var sm2 = load("res://scripts/save/save_manager.gd").new()
		ck(sm2.load_game(TEST_SLOT), "сейв читается заново")
		var st2: Dictionary = sm2.data.get("base_stations", {})
		ck(st2.has("base_chest") and not (st2["base_chest"] as Dictionary).get("slots", []).is_empty(),
			"в файле лежат слоты сундука")

		# Закрытие окна игры сохраняет состояние
		DirAccess.remove_absolute("user://saves/%s.json" % TEST_SLOT)
		ck(not FileAccess.file_exists(main.save_manager.get_slot_path(TEST_SLOT)), "файл удалён перед проверкой выхода")
		main._notification(Node.NOTIFICATION_WM_CLOSE_REQUEST)
		ck(FileAccess.file_exists(main.save_manager.get_slot_path(TEST_SLOT)),
			"закрытие окна игры (_notification WM_CLOSE_REQUEST) сохраняет базу и инвентарь")
		var sm3 = load("res://scripts/save/save_manager.gd").new()
		sm3.load_game(TEST_SLOT)
		var pinv3: Dictionary = sm3.player_profile.get("player_inventory", {})
		ck(pinv3.has("backpack") and pinv3.has("hotbar_links") \
			and (sm3.data.get("base_stations", {}) as Dictionary).has("ore_sorter"),
			"сейв по закрытию окна содержит инвентарь и станки")

		DirAccess.remove_absolute("user://saves/%s.json" % TEST_SLOT)
		print("RESULT checks=%d fails=%d" % [checks, fails])
		return true

	if t > 4000:
		ck(false, "таймаут, фаза=%s lvl=%d" % [phase, main.current_level])
		print("RESULT checks=%d fails=%d" % [checks, fails])
		return true

	return false