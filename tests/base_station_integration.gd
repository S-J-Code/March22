extends SceneTree
# Интеграционная проверка: main.tscn -> база -> станки -> окна -> спуск в шахту.
# Использует отдельный слот сохранения, чтобы не тронуть реальные сейвы игрока.
#
# Отдельного станка/окна зарядника больше нет: зарядка аккумуляторов перенесена
# в Верстак (WorkbenchStation, слоты 8..9 + Люмит в слоте 10), поэтому сценарий
# зарядки идёт через workbench_window.

var main: Node = null
var t: int = 0
var checks: int = 0
var fails: int = 0
var base_checked: bool = false
var descend_started: bool = false

const TEST_SLOT: String = "__econ_test"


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


func _physics_process(_delta: float) -> bool:
	t += 1
	if t < 5:
		return false

	# ── Фаза A: окна созданы и привязаны к инвентарю ──
	if t == 5:
		ck(main.chest_window != null and main.sorter_window != null and main.workbench_window != null,
			"main.gd создал окна станков (сундук, сортировщик, верстак)")
		var inv = main.player.inventory
		ck(inv != null, "инвентарь игрока доступен")
		ck(main.chest_window._player_inventory == inv and main.sorter_window._player_inventory == inv,
			"окна сундука и сортировщика привязаны к инвентарю игрока")
		main.save_manager.create_new_game(TEST_SLOT)
		main._enter_level_session(0)
		return false

	if main._is_transitioning:
		return false

	# ── Фаза B: база загружена, станки на месте и открывают окна ──
	if main.current_level == 0 and main.base_world != null and not base_checked:
		base_checked = true
		var bw = main.base_world
		# Верстак по прогрессии строится игроком — ставим его для проверки интеграции.
		bw.spawn_built_entry({"bp_id": "bp_workbench", "x": 1.8, "z": 2.2, "rot_steps": 0})
		ck(bw.chest != null and bw.ore_sorter != null and bw.workbench != null,
			"на базе есть сундук, рудный сортировщик и верстак")
		ck(bw.ore_sorter.global_position.distance_to(Vector3(-1.8, 0.0, 2.2)) < 0.01,
			"сортировщик стоит на позиции (-1.8, 0, 2.2)")
		ck(bw.workbench.global_position.distance_to(Vector3(1.8, 0.0, 2.2)) < 0.01,
			"верстак стоит на позиции (1.8, 0, 2.2)")
		ck(bw.chest.open_ui_requested.get_connections().size() > 0 \
			and bw.ore_sorter.open_ui_requested.get_connections().size() > 0 \
			and bw.workbench.open_ui_requested.get_connections().size() > 0,
			"сигналы open_ui_requested подключены в main.gd")

		bw.chest.interact(main.player)
		ck(main.chest_window.visible and main.chest_window.current_chest == bw.chest,
			"ЛКМ по сундуку открывает окно сундука")
		ck(main.character_window.visible, "вместе с сундуком открылось окно персонажа")
		ck(main.tooltip_ui != null and main.chest_window.slot_hovered.get_connections().size() > 0,
			"тултип подключён к слотам окна сундука")

		bw.ore_sorter.interact(main.player)
		ck(main.sorter_window.visible and main.sorter_window.current_sorter == bw.ore_sorter,
			"ЛКМ по сортировщику открывает окно сортировщика")
		bw.workbench.interact(main.player)
		ck(main.workbench_window.visible and main.workbench_window._station == bw.workbench,
			"ЛКМ по верстаку открывает окно верстака")
		ck(main.workbench_window._inv == main.player.inventory and main.workbench_window._chest == bw.chest,
			"окно верстака привязано к инвентарю игрока и сундуку базы")

		# сквозной сценарий: руда из канистры -> сортировщик -> сундук
		var inv = main.player.inventory
		inv.add_ore(ChunkData.MaterialType.ORE_LUMIT, 30.0)
		var can: ItemData = inv.ore_canister_slot.item
		main.sorter_window._on_slot_double_clicked(0)   # пустая ячейка — ничего не делаем
		bw.ore_sorter.set_loot_slot(0, {"item": can, "count": 1, "meta": inv.ore_canister_slot.meta.duplicate(true)})
		bw.ore_sorter.is_running = true
		for i in 60:
			bw.ore_sorter._process(0.1)
		var produced: int = 0
		for i in range(BaseStationsImpl.OreSorterStation.INPUT_SLOTS, BaseStationsImpl.OreSorterStation.TOTAL_SLOTS):
			var s: Dictionary = bw.ore_sorter.get_loot_slot(i)
			if s.get("item") != null:
				produced += int(s.get("count", 0))
		ck(produced == 30, "на базе сортировщик выдал 30 ед очищенного Люмита (got %d)" % produced)
		main.sorter_window._on_take_all_ores()
		var in_backpack: bool = false
		for i in range(inv.backpack_slots.size()):
			var s2: Dictionary = inv.backpack_slots[i]
			if s2.get("item") != null and (s2["item"] as ItemData).id == "ore_lumit":
				in_backpack = true
		ck(in_backpack, "кнопка «Забрать всю руду» переложила руду в рюкзак")
		main.chest_window._on_deposit_ores()
		var in_chest: bool = false
		for i in range(bw.chest.get_loot_slot_count()):
			var s3: Dictionary = bw.chest.get_loot_slot(i)
			if s3.get("item") != null and (s3["item"] as ItemData).id == "ore_lumit":
				in_chest = true
		ck(in_chest, "кнопка «Сложить руду» переложила руду в сундук")

		# зарядка аккумулятора костюма Люмитом через верстак (слоты 8..9 + ускоритель 10)
		var WB = BaseStationsImpl.WorkbenchStation
		var lumit_from_chest: ItemData = null
		for i in range(bw.chest.get_loot_slot_count()):
			var s4: Dictionary = bw.chest.get_loot_slot(i)
			if s4.get("item") != null and (s4["item"] as ItemData).id == "ore_lumit":
				lumit_from_chest = s4["item"]
				break
		ck(lumit_from_chest != null, "в сундуке есть Люмит для зарядки")
		ck(bw.workbench.can_accept_loot_slot(WB.BAT_SLOTS_START, inv.battery_slot.item),
			"верстак принимает аккумулятор в слот зарядки")
		ck(bw.workbench.can_accept_loot_slot(WB.BAT_BOOST_IDX, lumit_from_chest),
			"верстак принимает Люмит в слот ускорителя зарядки")

		inv.battery_slot.meta["charge"] = 10.0
		bw.workbench.set_loot_slot(WB.BAT_SLOTS_START,
			{"item": inv.battery_slot.item, "count": 1, "meta": inv.battery_slot.meta})
		bw.workbench.set_loot_slot(WB.BAT_BOOST_IDX, {"item": lumit_from_chest, "count": 5, "meta": {}})
		main.workbench_window.refresh()
		bw.workbench._step_processes(10.0)
		var bat_ch: float = float(bw.workbench.get_loot_slot(WB.BAT_SLOTS_START)["meta"].get("charge", 0.0))
		ck(is_equal_approx(bat_ch, 100.0),
			"аккумулятор заряжен Люмитом до 100%% (got %.0f)" % bat_ch)
		var lumit_left: int = int(bw.workbench.get_loot_slot(WB.BAT_BOOST_IDX).get("count", 0))
		ck(lumit_left == 4, "на зарядку израсходован один Люмит (got %d)" % lumit_left)

		descend_started = true
		main._enter_level_session(1)
		return false

	# ── Фаза C: спуск в шахту закрывает окна и выгружает базу ──
	if descend_started and main.current_level == 1 and main.mine_level != null:
		ck(main.base_world == null, "база выгружена при спуске в шахту")
		ck(not main.chest_window.visible and not main.sorter_window.visible and not main.workbench_window.visible,
			"окна станков закрыты при спуске в шахту")
		ck(main.world_manager != null, "менеджер мира шахты активен")
		DirAccess.remove_absolute("user://saves/%s.json" % TEST_SLOT)
		print("RESULT checks=%d fails=%d" % [checks, fails])
		return true

	if t > 3000:
		ck(false, "таймаут: переход в шахту не завершился")
		print("RESULT checks=%d fails=%d" % [checks, fails])
		return true

	return false