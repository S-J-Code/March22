extends SceneTree
# Headless проверка экономики руды: каталог, канистра, сортировщик, зарядник, сундук и их окна.

var _checks: int = 0
var _fails: int = 0

# фаза 1
var inv: InventoryComponent
var sorter: BaseStationsImpl.OreSorterStation
var charger: BaseStationsImpl.BatteryChargerStation
var chest: BaseStationsImpl.BaseChest
var sorter_meta: Dictionary
var chest_signal_hits: int = 0
var chest_ui_hits: int = 0

# фаза 2
var chest_window: BaseChestWindowUI
var sorter_window: OreSorterWindowUI
var charger_window: BatteryChargerWindowUI
var tooltip: ItemTooltipUI
var tick: int = 0


func ck(cond: bool, label: String) -> void:
	_checks += 1
	if cond:
		print("  OK   ", label)
	else:
		_fails += 1
		print("  FAIL ", label)


func _initialize() -> void:
	# Порядок предзагрузки важен: class_name-скрипты должны быть известны до тех, кто их использует
	var CD = preload("res://scripts/world/chunk_data.gd")
	var ID = preload("res://scripts/inventory/item_data.gd")
	var OC = preload("res://scripts/inventory/ore_catalog.gd")
	var INV = preload("res://scripts/inventory/inventory_component.gd")
	var SS = preload("res://scripts/player/suit_survival_component.gd")
	var BS = preload("res://scripts/base/base_station.gd")
	var BSI = preload("res://scripts/base/base_stations_impl.gd")
	var DW = preload("res://scripts/ui/draggable_window.gd")
	var ISU = preload("res://scripts/ui/inventory_slot_ui.gd")
	var CHW = preload("res://scripts/ui/character_window_ui.gd")
	var TT = preload("res://scripts/ui/item_tooltip_ui.gd")
	var CM = preload("res://scripts/ui/item_context_menu_ui.gd")
	var CW = preload("res://scripts/ui/base_chest_window_ui.gd")
	var SW = preload("res://scripts/ui/ore_sorter_window_ui.gd")
	var BW = preload("res://scripts/ui/battery_charger_window_ui.gd")
	var MN = preload("res://scripts/main.gd")
	print("PARSE: все изменённые скрипты загружены")

	# ── A. Каталог руды ──
	var ore_ids: Array[int] = [
		CD.MaterialType.ORE_LUMIT, CD.MaterialType.ORE_VYAZNIK, CD.MaterialType.ORE_AURIT,
		CD.MaterialType.ORE_KORIT, CD.MaterialType.ORE_VALF, CD.MaterialType.ORE_PIROKLAST,
		CD.MaterialType.ORE_KRIOLIT, CD.MaterialType.ORE_NEKRIT, CD.MaterialType.ORE_SINGULIT,
	]
	var all_ok: bool = true
	var ids_seen: Dictionary = {}
	for m in ore_ids:
		var it: ItemData = OC.make_ore_item(m)
		if it.id.is_empty() or it.display_name.is_empty() or it.item_type != ID.ItemType.ORE_CHUNK \
			or it.max_stack != 50 or ids_seen.has(it.id):
			all_ok = false
			print("     bad ore def for mat=", m, " -> ", it.id)
		ids_seen[it.id] = true
	ck(all_ok, "9 руд -> ItemData ORE_CHUNK с уникальными id")
	ck(ids_seen.size() == 9, "уникальных id ровно 9 (got %d)" % ids_seen.size())
	ck(OC.get_ore_name(CD.MaterialType.ORE_LUMIT) == "Люмит", "get_ore_name(Люмит)")
	ck(OC.get_ore_name(CD.MaterialType.ORE_NEKRIT) == "Некрит", "get_ore_name(Некрит)")
	ck(OC.format_ore_breakdown({}) == "Внутри пусто", "пустой состав")
	var fb: String = OC.format_ore_breakdown({CD.MaterialType.ORE_LUMIT: 12.5, CD.MaterialType.ORE_KORIT: 3.26})
	ck(fb.contains("Люмит: 12.5") and fb.contains("Корит: 3.3"), "формат состава: %s" % fb.replace("\n", " | "))

	# ── B. Канистра руды в инвентаре ──
	# Стартовый набор теперь строго из GameDB: в _initialize автолоад ещё не прогрелся
	var gdb: Node = root.get_node_or_null("GameDB")
	if gdb != null and (gdb.items_db as Dictionary).is_empty():
		gdb.reload_all()
	inv = INV.new()
	inv._ready()
	ck(inv.ore_canister_slot.item != null, "стартовый набор: канистра руды экипирована")
	inv.add_ore(CD.MaterialType.ORE_LUMIT, 40.0)
	inv.add_ore(CD.MaterialType.ORE_KORIT, 25.5)
	var fill: Vector2 = inv.get_ore_fill()
	ck(is_equal_approx(fill.x, 65.5), "канистра заполнена 65.5 (got %.2f)" % fill.x)
	ck(inv.get_ore_breakdown().size() == 2, "разложение по 2 видам руды")
	var txt: String = OC.format_ore_breakdown(inv.get_ore_breakdown())
	ck(txt.contains("Люмит: 40.0") and txt.contains("Корит: 25.5"), "текст состава канистры: %s" % txt.replace("\n", " | "))

	# ── C. Рудный сортировщик ──
	sorter = BSI.OreSorterStation.new()
	ck(sorter.get_loot_slot_count() == 10, "сортировщик: 10 ячеек (2 вход + 8 выход)")
	var can_item: ItemData = inv.ore_canister_slot.item
	var chunk_item: ItemData = OC.make_ore_item(CD.MaterialType.ORE_LUMIT)
	ck(sorter.can_accept_loot_slot(0, can_item), "во входную ячейку можно положить канистру")
	ck(not sorter.can_accept_loot_slot(0, chunk_item), "во входную ячейку нельзя положить руду")
	ck(not sorter.can_accept_loot_slot(3, chunk_item), "в выходную ячейку вручную класть нельзя")

	sorter_meta = inv.ore_canister_slot.meta.duplicate(true)
	sorter.set_loot_slot(0, {"item": can_item, "count": 1, "meta": sorter_meta})
	sorter.is_running = true
	for i in 20:
		sorter._process(0.1)
	var out_total: int = 0
	var out_ids: Dictionary = {}
	for i in range(BSI.OreSorterStation.INPUT_SLOTS, BSI.OreSorterStation.TOTAL_SLOTS):
		var s: Dictionary = sorter.get_loot_slot(i)
		if s.get("item") != null:
			out_total += int(s.get("count", 0))
			out_ids[(s["item"] as ItemData).id] = true
	ck(out_total == 24, "за 2 сек при 12 ед/сек отсортировано 24 ед (got %d)" % out_total)
	ck(out_ids.has("ore_lumit"), "в выходе появился Люмит: %s" % str(out_ids.keys()))
	ck(is_equal_approx(float(sorter_meta.get("total", -1.0)), 41.5), "остаток в канистре 41.5 (got %.2f)" % float(sorter_meta.get("total", -1.0)))

	for i in 100:
		sorter._process(0.1)
	var out_total2: int = 0
	var out_ids2: Dictionary = {}
	for i in range(BSI.OreSorterStation.INPUT_SLOTS, BSI.OreSorterStation.TOTAL_SLOTS):
		var s2: Dictionary = sorter.get_loot_slot(i)
		if s2.get("item") != null:
			out_total2 += int(s2.get("count", 0))
			out_ids2[(s2["item"] as ItemData).id] = true
	ck(out_total2 == 65, "вся канистра (65.5) разобрана в 65 целых ед (got %d)" % out_total2)
	ck(out_ids2.has("ore_lumit") and out_ids2.has("ore_korit"), "в выходе обе руды: %s" % str(out_ids2.keys()))
	ck(is_equal_approx(float(sorter_meta.get("total", -1.0)), 0.0), "канистра пуста (total=%.2f)" % float(sorter_meta.get("total", -1.0)))
	ck((sorter_meta.get("ores", {}) as Dictionary).is_empty(), "словарь ores очищен")
	ck(not sorter.is_running, "сортировщик сам остановился на пустой канистре")

	# ── D. Зарядник аккумуляторов ──
	charger = BSI.BatteryChargerStation.new()
	ck(charger.get_loot_slot_count() == 6, "зарядник: 6 ячеек (4 батареи + 2 топливо)")
	var bat: ItemData = inv.battery_slot.item
	ck(charger.can_accept_loot_slot(0, bat), "в ячейку батарей можно положить аккумулятор")
	ck(not charger.can_accept_loot_slot(0, chunk_item), "в ячейку батарей нельзя положить руду")
	var lumit: ItemData = OC.make_ore_item(CD.MaterialType.ORE_LUMIT)
	ck(charger.can_accept_loot_slot(4, lumit), "в топливо можно положить Люмит")
	ck(not charger.can_accept_loot_slot(4, OC.make_ore_item(CD.MaterialType.ORE_KORIT)), "в топливо нельзя Корит")

	var bat_meta: Dictionary = {"charge": 20.0, "max_charge": 100.0}
	charger.set_loot_slot(0, {"item": bat, "count": 1, "meta": bat_meta})
	charger.set_loot_slot(4, {"item": lumit, "count": 3, "meta": {}})
	var msg1: String = charger.charge_all_batteries()
	ck(is_equal_approx(float(bat_meta.get("charge", 0.0)), 95.0), "3 Люмита зарядили 20%% -> 95%% (got %.0f)" % float(bat_meta.get("charge", 0.0)))
	ck(charger.get_loot_slot(4).get("item") == null, "топливо израсходовано полностью")
	ck(msg1.contains("Частично"), "сообщение о частичной зарядке: %s" % msg1)
	charger.set_loot_slot(4, {"item": lumit, "count": 1, "meta": {}})
	var msg2: String = charger.charge_all_batteries()
	ck(is_equal_approx(float(bat_meta.get("charge", 0.0)), 100.0), "дозарядка до 100%% (got %.0f)" % float(bat_meta.get("charge", 0.0)))
	ck(msg2.contains("завершена"), "сообщение о завершении: %s" % msg2)
	ck(charger.charge_all_batteries().contains("Нет разряженных"), "повторная зарядка не тратит Люмит")

	# ── E. Сундук ──
	chest = BSI.BaseChest.new()
	chest.loot_changed.connect(func(): chest_signal_hits += 1)
	ck(chest.get_loot_slot_count() == 24, "сундук: 24 ячейки")
	chest.set_loot_slot(0, {"item": OC.make_ore_item(CD.MaterialType.ORE_AURIT), "count": 10, "meta": {}})
	ck(int(chest.get_loot_slot(0).get("count", 0)) == 10, "set/get_loot_slot")
	ck(chest_signal_hits == 1, "set_loot_slot эмитит loot_changed")
	ck(chest.can_accept_loot_slot(0, bat), "сундук принимает любой предмет")
	ck(chest.get_loot_slot(99).get("item") == null, "запрос за пределами -> пустой слот")
	chest.open_ui_requested.connect(func(_c): chest_ui_hits += 1)
	chest.interact(null)
	ck(chest_ui_hits == 1, "interact() открывает окно сундука (open_ui_requested)")

	var inv2: InventoryComponent = INV.new()   # пустой рюкзак без стартового набора
	inv2.backpack_slots.resize(10)            # рюкзак item-driven: ячейки создаём вручную
	for i in range(inv2.backpack_slots.size()):
		inv2.backpack_slots[i] = inv2._empty_slot()
	inv2.add_item(OC.make_ore_item(CD.MaterialType.ORE_VYAZNIK), 7, {})
	var moved: int = chest.deposit_all_from_inventory(inv2)
	ck(moved == 7, "«Сложить руду»: перенесено 7 ед (got %d)" % moved)
	var in_chest: bool = false
	for i in range(chest.get_loot_slot_count()):
		var s3: Dictionary = chest.get_loot_slot(i)
		if s3.get("item") != null and (s3["item"] as ItemData).id == "ore_vyaznik":
			in_chest = true
	ck(in_chest, "Вязник оказался в сундуке")
	var back: int = chest.withdraw_all_to_inventory(inv2)
	ck(back == 17, "«Забрать всё»: вернулось 17 ед (10 Аурит + 7 Вязник, got %d)" % back)
	var leftover: int = 0
	for i in range(chest.get_loot_slot_count()):
		if chest.get_loot_slot(i).get("item") != null:
			leftover += 1
	ck(leftover == 0, "сундук пуст после «Забрать всё» (занятых ячеек %d)" % leftover)

	# ── F. Окна (фаза 2) ──
	chest_window = CW.new()
	sorter_window = SW.new()
	charger_window = BW.new()
	tooltip = TT.new()
	root.add_child(chest_window)
	root.add_child(sorter_window)
	root.add_child(charger_window)
	root.add_child(tooltip)


func _physics_process(_delta: float) -> bool:
	tick += 1
	if tick < 3:
		return false

	chest_window.bind_player_inventory(inv)
	chest_window.open_for_chest(chest)
	ck(chest_window.visible, "окно сундука открылось")
	ck(chest_window._slots_ui.size() == 24, "окно сундука: 24 слота UI (got %d)" % chest_window._slots_ui.size())

	sorter_window.bind_player_inventory(inv)
	sorter_window.open_for_sorter(sorter)
	ck(sorter_window.visible, "окно сортировщика открылось")
	ck(sorter_window._slots_ui.size() == 10, "окно сортировщика: 10 слотов UI (got %d)" % sorter_window._slots_ui.size())
	ck(sorter_window._input_row.get_child_count() == 2 and sorter_window._output_grid.get_child_count() == 8,
		"сортировщик: 2 входных + 8 выходных ячеек в UI")

	charger_window.bind_player_inventory(inv)
	charger_window.open_for_charger(charger)
	ck(charger_window.visible, "окно зарядника открылось")
	ck(charger_window._slots_ui.size() == 6, "окно зарядника: 6 слотов UI (got %d)" % charger_window._slots_ui.size())

	# тултип канистры со всеми рудами
	var can_sd: Dictionary = {"item": inv.ore_canister_slot.item, "count": 1,
		"meta": {"capacity": 100.0, "total": 30.0, "ores": {ChunkData.MaterialType.ORE_LUMIT: 20.5, ChunkData.MaterialType.ORE_NEKRIT: 9.5}}}
	tooltip.show_for_slot(can_sd, true)
	var tt: String = tooltip._stats_label.text
	ck(tt.contains("Состав:") and tt.contains("Люмит: 20.5") and tt.contains("Некрит: 9.5"),
		"тултип канистры печатает состав: %s" % tt.replace("\n", " | "))
	tooltip.hide_tooltip()

	# ── G. Drag&drop: фильтры и реальный перенос ──
	var can_item: ItemData = inv.ore_canister_slot.item
	var chunk_item: ItemData = OreCatalog.make_ore_item(ChunkData.MaterialType.ORE_LUMIT)

	var sorter_in := InventorySlotUI.new()
	sorter_in.container_id = "loot"
	sorter_in.slot_index = 0
	sorter_in.inventory = inv
	sorter_in.loot_owner = sorter
	ck(sorter_in._can_drop_data(Vector2.ZERO, {"from_container": "backpack", "from_index": 5, "item": can_item}),
		"входная ячейка сортировщика принимает канистру из рюкзака")
	ck(not sorter_in._can_drop_data(Vector2.ZERO, {"from_container": "backpack", "from_index": 5, "item": chunk_item}),
		"входная ячейка сортировщика отклоняет руду")

	var sorter_out := InventorySlotUI.new()
	sorter_out.container_id = "loot"
	sorter_out.slot_index = 5
	sorter_out.inventory = inv
	sorter_out.loot_owner = sorter
	ck(not sorter_out._can_drop_data(Vector2.ZERO, {"from_container": "backpack", "from_index": 5, "item": can_item}),
		"выходная ячейка сортировщика отклоняет предметы")

	var charger_in := InventorySlotUI.new()
	charger_in.container_id = "loot"
	charger_in.slot_index = 0
	charger_in.inventory = inv
	charger_in.loot_owner = charger
	ck(charger_in._can_drop_data(Vector2.ZERO, {"from_container": "backpack", "from_index": 4, "item": inv.battery_slot.item}),
		"ячейка батарей принимает аккумулятор")
	ck(not charger_in._can_drop_data(Vector2.ZERO, {"from_container": "backpack", "from_index": 5, "item": chunk_item}),
		"ячейка батарей отклоняет руду")

	# перенос: слот экипировки канистры -> пустой вход сортировщика
	sorter.set_loot_slot(0, {"item": null, "count": 0, "meta": {}})
	sorter_in._drop_data(Vector2.ZERO, {"from_container": "ore_canister", "from_index": 0, "item": can_item, "loot_owner": null})
	ck(inv.ore_canister_slot.get("item") == null, "канистра ушла из слота экипировки")
	ck(sorter.get_loot_slot(0).get("item") != null, "канистра оказалась во входе сортировщика")

	# обратно: из сортировщика -> слот экипировки
	var eq_slot := InventorySlotUI.new()
	eq_slot.container_id = "ore_canister"
	eq_slot.slot_index = 0
	eq_slot.inventory = inv
	ck(eq_slot._can_drop_data(Vector2.ZERO, {"from_container": "loot", "from_index": 0, "item": can_item, "loot_owner": sorter}),
		"слот канистры принимает канистру из сортировщика")
	eq_slot._drop_data(Vector2.ZERO, {"from_container": "loot", "from_index": 0, "item": can_item, "loot_owner": sorter})
	ck(inv.ore_canister_slot.get("item") != null, "канистра вернулась в слот экипировки")
	ck(sorter.get_loot_slot(0).get("item") == null, "вход сортировщика освободился")

	# перенос руды из первой непустой выходной ячейки в рюкзак
	var out_idx: int = -1
	for i in range(BaseStationsImpl.OreSorterStation.INPUT_SLOTS, BaseStationsImpl.OreSorterStation.TOTAL_SLOTS):
		if sorter.get_loot_slot(i).get("item") != null:
			out_idx = i
			break
	ck(out_idx != -1, "в сортировщике есть отсортированная руда")
	if out_idx != -1:
		var out_sd: Dictionary = sorter.get_loot_slot(out_idx)
		var out_item: ItemData = out_sd.get("item") as ItemData
		var out_cnt: int = int(out_sd.get("count", 0))
		# ёмкость рюкзака теперь задаётся предметом (10 ячеек у стартового) — ищем свободную
		var bp_idx: int = -1
		for i in range(inv.backpack_slots.size()):
			if inv.backpack_slots[i].get("item") == null:
				bp_idx = i
				break
		ck(bp_idx != -1, "в рюкзаке есть свободная ячейка (ёмкость %d)" % inv.backpack_slots.size())
		if bp_idx == -1:
			bp_idx = inv.backpack_slots.size() - 1
		var bp_target := InventorySlotUI.new()
		bp_target.container_id = "backpack"
		bp_target.slot_index = bp_idx
		bp_target.inventory = inv
		ck(bp_target._can_drop_data(Vector2.ZERO, {"from_container": "loot", "from_index": out_idx, "item": out_item, "loot_owner": sorter}),
			"рюкзак принимает отсортированную руду")
		bp_target._drop_data(Vector2.ZERO, {"from_container": "loot", "from_index": out_idx, "item": out_item, "loot_owner": sorter})
		var bp_item: ItemData = inv.backpack_slots[bp_idx].get("item") as ItemData
		ck(bp_item != null and bp_item.item_type == ItemData.ItemType.ORE_CHUNK and int(inv.backpack_slots[bp_idx].get("count", 0)) == out_cnt,
			"руда (%d шт. %s) лежит в рюкзаке игрока (ячейка %d)" % [out_cnt, out_item.id, bp_idx])
		ck(sorter.get_loot_slot(out_idx).get("item") == null, "выходная ячейка освободилась")

	print("RESULT checks=%d fails=%d" % [_checks, _fails])
	return true