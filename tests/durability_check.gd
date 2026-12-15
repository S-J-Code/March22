extends Node
# Запуск: godot --headless --path . res://tests/durability_check.tscn

# Регрессия системы прочности предметов: износ, поломка с удалением предмета,
# полоска прочности в слоте, строка прочности в тултипе, номера клавиш хотбара.

var inv
var tick: int = 0
var checks: int = 0
var fails: int = 0
var broke_count: int = 0
var broke_name: String = ""
var drill_idx: int = -1
var drill_container: String = ""

var slot_ui
var tooltip
var hud


func ck(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  OK   ", label)
	else:
		fails += 1
		print("  FAIL ", label)


func _ready() -> void:
	var gdb: Node = get_tree().root.get_node_or_null("GameDB")
	if gdb != null and (gdb.items_db as Dictionary).is_empty():
		gdb.reload_all()
	inv = InventoryComponent.new()
	add_child(inv)


func _process(_delta: float) -> void:
	tick += 1
	if tick == 2:
		_fixture()
		return
	if tick == 3:
		_run()
		print("RESULT checks=%d fails=%d" % [checks, fails])
		get_tree().quit(1 if fails else 0)
		return
	return


func _fixture() -> void:
	# Пустой рюкзак, чтобы инструмент однозначно лёг в слот 0
	for i in range(inv.backpack_slots.size()):
		inv.set_slot_direct("backpack", i, inv._empty_slot())
	var db: Node = get_tree().root.get_node_or_null("GameDB")
	var drill: ItemData = null
	if db != null:
		for id in (db.items_db.get("items", {}) as Dictionary):
			var it: ItemData = db.make_item_data(str(id))
			if it != null and it.item_type == ItemData.ItemType.TOOL_DRILL:
				drill = it
				break
	if drill == null:
		return
	inv.add_item(drill, 1, {})
	for i in range(inv.backpack_slots.size()):
		if inv.backpack_slots[i].get("item") != null:
			drill_idx = i
			drill_container = "backpack"
			break
	inv.item_broken.connect(func(item_name: String):
		broke_count += 1
		broke_name = item_name
	)


func _run() -> void:
	ck(drill_idx >= 0, "инструмент положен в рюкзак (слот %d)" % drill_idx)
	if drill_idx < 0:
		return
	var slot: Dictionary = inv.get_slot(drill_container, drill_idx)
	var meta: Dictionary = slot.get("meta", {})
	ck(meta.has("durability") and is_equal_approx(float(meta["durability"]), InventoryComponent.DEFAULT_MAX_DURABILITY),
		"новый инструмент получает полную прочность (%.1f)" % float(meta.get("durability", -1.0)))
	ck(is_equal_approx(InventoryComponent.get_durability_ratio(slot), 1.0), "отношение прочности 1.0")

	# Износ: 30 из 100
	var broke: bool = inv.damage_item_durability(drill_container, drill_idx, 30.0)
	ck(not broke, "износ на 30 не ломает предмет")
	slot = inv.get_slot(drill_container, drill_idx)
	ck(is_equal_approx(InventoryComponent.get_durability_ratio(slot), 0.7),
		"остаток 70%% (ratio %.2f)" % InventoryComponent.get_durability_ratio(slot))
	ck(broke_count == 0, "сигнал поломки не срабатывал")

	# Тултип печатает прочность
	tooltip = ItemTooltipUI.new()
	add_child(tooltip)
	tooltip.show_for_slot(inv.get_slot(drill_container, drill_idx))
	ck(tooltip._stats_label.text.contains("Прочность: 70 / 100 (70%)"),
		"тултип печатает прочность (%s)" % tooltip._stats_label.text.replace("\n", " | "))

	# Полоска в слоте инвентаря
	slot_ui = InventorySlotUI.new()
	add_child(slot_ui)
	slot_ui.setup(drill_container, drill_idx, inv)
	slot_ui.refresh()
	ck(slot_ui.dur_bar_fill.visible and slot_ui.dur_bar_bg.visible, "полоска прочности видна в слоте")
	ck(absf(slot_ui.dur_bar_fill.size.x - 46.0 * 0.7) < 1.5,
		"длина полоски = 70%% ячейки (%.1f px)" % slot_ui.dur_bar_fill.size.x)
	ck(slot_ui.dur_bar_fill.color.g > slot_ui.dur_bar_fill.color.r, "на 70%% полоска зелёная")

	# Добиваем до поломки
	broke = inv.damage_item_durability(drill_container, drill_idx, 80.0)
	ck(broke, "износ сверх остатка ломает предмет")
	ck(inv.get_slot(drill_container, drill_idx).get("item") == null, "сломанный предмет удалён из слота")
	ck(broke_count == 1 and not broke_name.is_empty(), "сигнал item_broken сработал (%s)" % broke_name)
	slot_ui.refresh()
	ck(not slot_ui.dur_bar_fill.visible, "в пустом слоте полоска скрыта")

	# Номер хотбара и подпись количества
	hud = HotbarUI.new()
	add_child(hud)
	hud.bind_inventory(inv)
	ck(hud._slot_key_labels.size() == InventoryComponent.HOTBAR_SIZE, "у всех слотов хотбара есть номер клавиши")
	ck(hud._slot_key_labels[0].text == "1" and hud._slot_key_labels[4].text == "5",
		"номера клавиш 1..5 (%s..%s)" % [hud._slot_key_labels[0].text, hud._slot_key_labels[4].text])
	inv.clear_hotbar_link(4)
	hud._refresh()
	ck(hud._slot_buttons[4].text == "—", "пустой слот хотбара подписан только тире (%s)" % hud._slot_buttons[4].text)

	# Износ баллона O2 при расходе
	if inv.o2_tank_slot.get("item") != null:
		var d0: float = float(inv.o2_tank_slot.meta.get("durability", 100.0))
		inv.drain_equipped_o2(20.0)
		var d1: float = float(inv.o2_tank_slot.meta.get("durability", 100.0))
		ck(d1 < d0, "расход O2 изнашивает баллон (%.2f -> %.2f)" % [d0, d1])
	else:
		ck(false, "стартовый баллон O2 не найден")

	# Износ аккумулятора
	if inv.battery_slot.get("item") != null:
		var b0: float = float(inv.battery_slot.meta.get("durability", 100.0))
		inv.drain_equipped_battery(10.0)
		var b1: float = float(inv.battery_slot.meta.get("durability", 100.0))
		ck(b1 < b0, "расход энергии изнашивает аккумулятор (%.2f -> %.2f)" % [b0, b1])
	else:
		ck(false, "стартовый аккумулятор не найден")
