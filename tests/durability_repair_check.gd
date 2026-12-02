extends SceneTree

# Механика «падение эффективности при износе + ремонт на Верстаке»:
# кривая эффективности, влияние износа на аккумулятор/канистры/рюкзак,
# список повреждённых предметов, стоимость и сам ремонт.

var inv
var tick: int = 0
var checks: int = 0
var fails: int = 0
var broke_count: int = 0
var broke_name: String = ""


func ck(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  OK   ", label)
	else:
		fails += 1
		print("  FAIL ", label)


func _initialize() -> void:
	var gdb: Node = root.get_node_or_null("GameDB")
	if gdb != null and (gdb.items_db as Dictionary).is_empty():
		gdb.reload_all()
	inv = InventoryComponent.new()
	root.add_child(inv)


func _process(_delta: float) -> bool:
	tick += 1
	if tick == 2:
		_fixture()
		return false
	if tick == 3:
		_run()
		print("RESULT checks=%d fails=%d" % [checks, fails])
		return true
	return false


func _db() -> Node:
	return root.get_node_or_null("GameDB")


func _fixture() -> void:
	for i in range(inv.backpack_slots.size()):
		inv.set_slot_direct("backpack", i, inv._empty_slot())
	inv.item_broken.connect(func(item_name: String):
		broke_count += 1
		broke_name = item_name
	)


func _slot_with(it: ItemData, dur: float) -> Dictionary:
	return {"item": it, "count": 1, "meta": {"max_durability": 100.0, "durability": dur}}


func _run() -> void:
	var drill: ItemData = inv.hand_right_slot.get("item") as ItemData
	ck(drill != null and drill.item_type == ItemData.ItemType.TOOL_DRILL, "стартовый дезинтегратор на месте")
	if drill == null:
		return

	# ── 1. Кривая эффективности ──────────────────────────────
	ck(is_equal_approx(InventoryComponent.get_efficiency_mult(_slot_with(drill, 100.0)), 1.0),
		"прочность 100%% -> эффективность 1.0")
	ck(is_equal_approx(InventoryComponent.get_efficiency_mult(_slot_with(drill, 70.0)), 1.0),
		"прочность 70%% -> эффективность 1.0")
	var e50: float = InventoryComponent.get_efficiency_mult(_slot_with(drill, 50.0))
	ck(absf(e50 - 0.875) < 0.0001, "прочность 50%% -> эффективность 0.875 (%.4f)" % e50)
	var e30: float = InventoryComponent.get_efficiency_mult(_slot_with(drill, 30.0))
	ck(absf(e30 - 0.75) < 0.0001, "прочность 30%% -> эффективность 0.75 (%.4f)" % e30)
	var e0: float = InventoryComponent.get_efficiency_mult(_slot_with(drill, 0.0))
	ck(absf(e0 - 0.50) < 0.0001, "прочность 0%% -> эффективность 0.50 (%.4f)" % e0)

	ck(InventoryComponent.get_durability_state_label(_slot_with(drill, 100.0)) == "Исправен",
		"метка состояния: Исправен")
	ck(InventoryComponent.get_durability_state_label(_slot_with(drill, 50.0)) == "Поношен",
		"метка состояния: Поношен")
	ck(InventoryComponent.get_durability_state_label(_slot_with(drill, 10.0)) == "Критичный износ",
		"метка состояния: Критичный износ")

	# ── 2. Износ аккумулятора ────────────────────────────────
	if inv.battery_slot.get("item") != null:
		var bm: Dictionary = inv.battery_slot.get("meta", {})
		bm["max_durability"] = 100.0
		bm["durability"] = 100.0
		bm["charge"] = 100.0
		bm["max_charge"] = 100.0
		inv.battery_slot["meta"] = bm
		inv.drain_equipped_battery(10.0)
		var new_delta: float = 100.0 - float(inv.battery_slot.meta.get("charge", 0.0))

		bm = inv.battery_slot.get("meta", {})
		bm["durability"] = 10.0
		bm["charge"] = 100.0
		inv.battery_slot["meta"] = bm
		inv.drain_equipped_battery(10.0)
		var worn_delta: float = 100.0 - float(inv.battery_slot.meta.get("charge", 0.0))

		ck(worn_delta > new_delta + 0.1,
			"изношенный аккумулятор тратит больше заряда (%.2f > %.2f)" % [worn_delta, new_delta])
		bm = inv.battery_slot.get("meta", {})
		bm["durability"] = 100.0
		inv.battery_slot["meta"] = bm
	else:
		ck(false, "стартовый аккумулятор не найден")

	# ── 3. Износ канистр ────────────────────────────────────
	if inv.ore_canister_slot.get("item") != null:
		inv.ore_canister_slot["meta"] = {
			"capacity": 100.0, "total": 0.0, "ores": {},
			"max_durability": 100.0, "durability": 100.0,
		}
		var got_new: float = inv.add_ore(1, 20.0)

		inv.ore_canister_slot["meta"] = {
			"capacity": 100.0, "total": 0.0, "ores": {},
			"max_durability": 100.0, "durability": 10.0,
		}
		var got_worn: float = inv.add_ore(1, 20.0)
		ck(got_worn < got_new - 0.1,
			"изношенная канистра руды принимает меньше (%.2f < %.2f)" % [got_worn, got_new])
		inv.ore_canister_slot["meta"] = {
			"capacity": 100.0, "total": 0.0, "ores": {},
			"max_durability": 100.0, "durability": 100.0,
		}
	else:
		ck(false, "стартовая канистра руды не найдена")

	if inv.slag_canister_slot.get("item") != null:
		inv.slag_canister_slot["meta"] = {
			"capacity": 100.0, "slag": 0.0,
			"max_durability": 100.0, "durability": 100.0,
		}
		var slag_new: float = inv.add_slag(20.0)
		inv.slag_canister_slot["meta"] = {
			"capacity": 100.0, "slag": 0.0,
			"max_durability": 100.0, "durability": 10.0,
		}
		var slag_worn: float = inv.add_slag(20.0)
		ck(slag_worn < slag_new - 0.1,
			"изношенный бак шлака принимает меньше (%.2f < %.2f)" % [slag_worn, slag_new])
		inv.slag_canister_slot["meta"] = {
			"capacity": 100.0, "slag": 0.0,
			"max_durability": 100.0, "durability": 100.0,
		}
	else:
		ck(false, "стартовый бак шлака не найден")

	# ── 4. Износ рюкзака ────────────────────────────────────
	if inv.backpack_equip_slot.get("item") != null:
		var pm: Dictionary = inv.backpack_equip_slot.get("meta", {})
		pm["max_durability"] = 100.0
		pm["durability"] = 100.0
		inv.backpack_equip_slot["meta"] = pm
		var w_fresh: float = inv.get_total_weight()
		var cap_fresh: int = inv.get_backpack_capacity()

		pm = inv.backpack_equip_slot.get("meta", {})
		pm["durability"] = 10.0
		inv.backpack_equip_slot["meta"] = pm
		var w_worn: float = inv.get_total_weight()
		var cap_worn: int = inv.get_backpack_capacity()

		ck(w_worn > w_fresh + 0.01, "изношенный рюкзак тяжелее (%.2f > %.2f кг)" % [w_worn, w_fresh])
		ck(cap_worn == cap_fresh, "изношенный рюкзак не теряет ячейки (%d == %d)" % [cap_worn, cap_fresh])

		pm = inv.backpack_equip_slot.get("meta", {})
		pm["durability"] = 100.0
		inv.backpack_equip_slot["meta"] = pm
	else:
		ck(false, "стартовый рюкзак не надет")

	# ── 5. Список повреждённых предметов и стоимость ────────
	var laser: ItemData = inv.hand_left_slot.get("item") as ItemData
	if laser != null:
		inv.damage_item_durability("hand_left", 0, 40.0)
	# Кирка в стартовом поясе (slot 2)
	var pickaxe_idx: int = -1
	for i in range(inv.belt_slots.size()):
		var pit: ItemData = inv.belt_slots[i].get("item") as ItemData
		if pit != null and pit.item_type == ItemData.ItemType.MELEE_PICKAXE:
			pickaxe_idx = i
			break
	if pickaxe_idx >= 0:
		inv.damage_item_durability("belt", pickaxe_idx, 20.0)
	else:
		ck(false, "кирка в стартовом поясе не найдена")

	var damaged: Array[Dictionary] = inv.get_damaged_items()
	var found_containers: PackedStringArray = []
	for e in damaged:
		found_containers.append(str(e["container"]))
	ck("hand_left" in found_containers, "get_damaged_items находит предмет в руке (%s)" % str(found_containers))
	ck("belt" in found_containers, "get_damaged_items находит предмет в поясе (%s)" % str(found_containers))

	var fresh_slot: Dictionary = _slot_with(drill, 100.0)
	ck(InventoryComponent.get_repair_cost(fresh_slot).is_empty(), "для 100%% предмета рецепт ремонта пуст")
	var worn_slot: Dictionary = _slot_with(drill, 40.0)
	var worn_cost: Array = InventoryComponent.get_repair_cost(worn_slot)
	ck(not worn_cost.is_empty(), "для изношенного предмета рецепт ремонта непуст (%d поз.)" % worn_cost.size())

	# ── 6. Ремонт: списание ресурсов + восстановление ───────
	var db: Node = _db()
	if db != null and laser != null:
		# Стоимость ремонта — ore_korit (база) + ore_lumit (инструменты/оружие).
		# Добираем по актуальной формуле get_repair_cost(), а не фиксированным числом.
		var laser_cost: Array = InventoryComponent.get_repair_cost(inv.get_slot("hand_left", 0))
		var need: Dictionary = {}
		for ing in laser_cost:
			need[str(ing["item_id"])] = int(ing["count"])
		for item_id in ["ore_lumit", "ore_vyaznik", "ore_korit"]:
			var have_n: int = inv.count_item_id(item_id)
			var want_n: int = int(need.get(item_id, 0)) + 10
			if want_n > have_n:
				var stack: ItemData = db.call("make_item_data", item_id)
				if stack != null:
					inv.add_item(stack, want_n - have_n, {})

		var affordable: bool = true
		for ing in laser_cost:
			if inv.count_item_id(str(ing["item_id"])) < int(ing["count"]):
				affordable = false
		ck(affordable, "ресурсов на ремонт пистолета достаточно")
		if affordable:
			for ing in laser_cost:
				CraftRecipes.consume_item(str(ing["item_id"]), int(ing["count"]), inv, null)
			var ok: bool = inv.repair_item_in_slot("hand_left", 0)
			ck(ok, "repair_item_in_slot вернул true")
			var meta2: Dictionary = inv.get_slot("hand_left", 0).get("meta", {})
			ck(is_equal_approx(float(meta2.get("durability", 0.0)), float(meta2.get("max_durability", 100.0))),
				"прочность восстановлена до 100 (%.1f)" % float(meta2.get("durability", 0.0)))
			ck(is_equal_approx(InventoryComponent.get_efficiency_mult(inv.get_slot("hand_left", 0)), 1.0),
				"эффективность после ремонта 1.0")

	# ── 7. Поломка: удаление, очистка хотбара, сигнал ───────
	var old_name: String = drill.display_name
	var broke: bool = inv.damage_item_durability("hand_right", 0, 200.0)
	ck(broke, "износ сверх остатка ломает предмет")
	ck(inv.hand_right_slot.get("item") == null, "сломанный предмет удалён из слота")
	var link: Dictionary = inv.hotbar_links[0]
	ck(str(link.get("container", "")).is_empty(), "ссылка хотбара очищена (%s)" % str(link))
	ck(broke_count == 1 and broke_name == old_name,
		"сигнал item_broken сработал (%s)" % broke_name)