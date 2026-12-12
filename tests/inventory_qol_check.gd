extends SceneTree
# QoL-инвентарь: стакание при перетаскивании в сундук и внутри сундука,
# установка аккумулятора перетаскиванием на оружие, быстрый перенос Shift+ЛКМ.
# Всё проверяется на уровне данных — дерево сцены не нужно.

const INV = preload("res://scripts/inventory/inventory_component.gd")
const SI = preload("res://scripts/base/base_stations_impl.gd")

var checks: int = 0
var fails: int = 0


func ck(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  OK   ", label)
	else:
		fails += 1
		print("  FAIL ", label)


func _make_item(id: String, itype: int, stack: int, charge: float = 100.0) -> ItemData:
	var it := ItemData.new()
	it.id = id
	it.display_name = id
	it.item_type = itype
	it.max_stack = stack
	it.max_charge = charge
	it.can_drop = true
	return it


func _slot(container: String, idx: int, inv) -> InventorySlotUI:
	var s := InventorySlotUI.new()
	s.container_id = container
	s.slot_index = idx
	s.inventory = inv
	return s


func _count_loot(owner: Node, id: String) -> int:
	var n: int = 0
	for i in range(owner.get_loot_slot_count()):
		var s: Dictionary = owner.get_loot_slot(i)
		var it: ItemData = s.get("item") as ItemData
		if it != null and it.id == id:
			n += int(s.get("count", 0))
	return n


func _count_bp(inv, id: String) -> int:
	var n: int = 0
	for i in range(inv.backpack_slots.size()):
		var s: Dictionary = inv.backpack_slots[i]
		var it: ItemData = s.get("item") as ItemData
		if it != null and it.id == id:
			n += int(s.get("count", 0))
	return n


func _initialize() -> void:
	var inv = INV.new()   # без add_child -> _ready не сеет стартовый набор
	inv.backpack_slots.resize(16)   # рюкзак item-driven: ячейки создаём вручную
	for i in range(inv.backpack_slots.size()):
		inv.backpack_slots[i] = inv._empty_slot()

	var chest = SI.BaseChest.new()

	# ══════ A. Стакание при перетаскивании рюкзак -> сундук ══════
	var flare := _make_item("flare", ItemData.ItemType.FLARE, 16)
	inv.backpack_slots[0] = {"item": flare, "count": 6, "meta": {}}
	chest.slots[0] = {"item": flare, "count": 4, "meta": {}}
	var bp0 := _slot("backpack", 0, inv)
	var loot0 := _slot("loot", 0, inv)
	loot0.loot_owner = chest
	loot0._drop_data(Vector2.ZERO, {"from_container": "backpack", "from_index": 0, "item": flare, "loot_owner": null})
	ck(int(chest.get_loot_slot(0).get("count", 0)) == 10, "рюкзак->сундук: 6+4=10 файеров в одном стаке")
	ck(inv.backpack_slots[0].get("item") == null, "рюкзак->сундук: исходный слот опустел")

	# ══════ A2. Переполнение max_stack: остаток остаётся в рюкзаке ══════
	inv.backpack_slots[1] = {"item": flare, "count": 20, "meta": {}}
	chest.slots[1] = {"item": flare, "count": 12, "meta": {}}
	var bp1 := _slot("backpack", 1, inv)
	var loot1 := _slot("loot", 1, inv)
	loot1.loot_owner = chest
	loot1._drop_data(Vector2.ZERO, {"from_container": "backpack", "from_index": 1, "item": flare, "loot_owner": null})
	ck(int(chest.get_loot_slot(1).get("count", 0)) == 16, "переполнение: сундук добрал до max_stack (16)")
	ck(inv.backpack_slots[1].get("item") != null and int(inv.backpack_slots[1].get("count", 0)) == 16,
		"переполнение: остаток (16 из 20) остался в рюкзаке")

	# ══════ A3. Стакание ВНУТРИ сундука ══════
	chest.slots[2] = {"item": flare, "count": 5, "meta": {}}
	chest.slots[3] = {"item": flare, "count": 9, "meta": {}}
	var loot2 := _slot("loot", 2, inv)
	loot2.loot_owner = chest
	var loot3 := _slot("loot", 3, inv)
	loot3.loot_owner = chest
	loot3._drop_data(Vector2.ZERO, {"from_container": "loot", "from_index": 2, "item": flare, "loot_owner": chest})
	ck(int(chest.get_loot_slot(3).get("count", 0)) == 14, "внутри сундука: 5+9=14 в одном стаке")
	ck(chest.get_loot_slot(2).get("item") == null, "внутри сундука: исходный слот опустел")

	# ══════ B. Аккумулятор перетаскиванием на оружие ══════
	var pistol := _make_item("laser_pistol", ItemData.ItemType.LASER_PISTOL, 1)
	var bat := _make_item("battery", ItemData.ItemType.BATTERY, 1)
	inv.backpack_slots[4] = {"item": pistol, "count": 1, "meta": {"charge": 20.0, "max_charge": 100.0}}
	inv.backpack_slots[5] = {"item": bat, "count": 1, "meta": {"charge": 80.0, "max_charge": 100.0}}
	var pistol_slot := _slot("backpack", 4, inv)
	ck(pistol_slot._can_drop_data(Vector2.ZERO, {"from_container": "backpack", "from_index": 5, "item": bat, "loot_owner": null}),
		"_can_drop_data: батарея принимается слотом пистолета")
	pistol_slot._drop_data(Vector2.ZERO, {"from_container": "backpack", "from_index": 5, "item": bat, "loot_owner": null})
	ck(is_equal_approx(float(inv.backpack_slots[4]["meta"].get("charge", -1.0)), 80.0), "пистолет зарядился до 80%")
	ck(is_equal_approx(float(inv.backpack_slots[5]["meta"].get("charge", -1.0)), 20.0), "батарея получила старый заряд 20%")
	ck(inv.backpack_slots[4]["item"].id == "laser_pistol" and inv.backpack_slots[5]["item"].id == "battery",
		"слоты не поменялись местами (пистолет остался пистолетом)")

	# ══════ B2. Аккумулятор на огнемёт ══════
	var flame := _make_item("flamethrower", ItemData.ItemType.FLAMETHROWER, 1)
	inv.backpack_slots[6] = {"item": flame, "count": 1, "meta": {"charge": 30.0, "max_charge": 100.0}}
	inv.backpack_slots[7] = {"item": bat, "count": 1, "meta": {"charge": 90.0, "max_charge": 100.0}}
	var flame_slot := _slot("backpack", 6, inv)
	flame_slot._drop_data(Vector2.ZERO, {"from_container": "backpack", "from_index": 7, "item": bat, "loot_owner": null})
	ck(is_equal_approx(float(inv.backpack_slots[6]["meta"].get("charge", -1.0)), 90.0), "огнемёт принял заряд 90%")
	ck(is_equal_approx(float(inv.backpack_slots[7]["meta"].get("charge", -1.0)), 30.0), "батарея получила заряд огнемёта 30%")

	# ══════ C. Быстрый перенос Shift+ЛКМ (обобщённый) ══════
	var chest2 = SI.BaseChest.new()
	var ration := _make_item("ration", ItemData.ItemType.RATION, 8)
	inv.backpack_slots[8] = {"item": ration, "count": 3, "meta": {}}
	ck(inv.move_backpack_slot_to_loot(chest2, 8), "Shift: рюкзак->сундук вернул true")
	ck(_count_loot(chest2, "ration") == 3, "Shift: 3 пайка в сундуке")
	ck(inv.backpack_slots[8].get("item") == null, "Shift: слот рюкзака пуст")
	ck(inv.move_loot_slot_to_backpack(chest2, 0), "Shift: сундук->рюкзак вернул true")
	ck(_count_loot(chest2, "ration") == 0, "Shift: сундук опустел")
	ck(_count_bp(inv, "ration") == 3, "Shift: 3 пайка вернулись в рюкзак")
	ck(not inv.move_backpack_slot_to_loot(chest2, 9), "Shift: перенос пустого слота -> false")
	ck(not inv.move_loot_slot_to_backpack(chest2, 0), "Shift: забор из пустого слота -> false")

	# ══════ D. Сортировщик: принимает только канистры, и только во вход ══════
	var sorter = SI.OreSorterStation.new()
	var ore_can := _make_item("ore_canister", ItemData.ItemType.ORE_CANISTER, 1)
	var junk := _make_item("patch_kit", ItemData.ItemType.PATCH_KIT, 8)
	inv.backpack_slots[10] = {"item": ore_can, "count": 1, "meta": {"capacity": 100.0, "total": 0.0, "ores": {}}}
	inv.backpack_slots[11] = {"item": junk, "count": 2, "meta": {}}
	ck(inv.move_backpack_slot_to_loot(sorter, 10), "Shift: канистра руды ушла во вход сортировщика")
	ck(sorter.get_loot_slot(0).get("item") != null, "сортировщик: входной слот заполнен")
	ck(not inv.move_backpack_slot_to_loot(sorter, 11), "сортировщик: пластырь не принят (нет подходящего слота)")

	# ══════ E. Стакание в рюкзаке при переносе из сундука ══════
	var chest3 = SI.BaseChest.new()
	inv.backpack_slots[12] = {"item": flare, "count": 6, "meta": {}}
	chest3.slots[0] = {"item": flare, "count": 4, "meta": {}}
	var loot0c := _slot("loot", 0, inv)
	loot0c.loot_owner = chest3
	var bp12 := _slot("backpack", 12, inv)
	bp12._drop_data(Vector2.ZERO, {"from_container": "loot", "from_index": 0, "item": flare, "loot_owner": chest3})
	ck(_count_bp(inv, "flare") == 26, "сундук->рюкзак: стаки слились (16+6+4 = 26 файеров всего)")
	ck(int(chest3.get_loot_slot(0).get("count", 0)) == 0 and chest3.get_loot_slot(0).get("item") == null,
		"сундук->рюкзак: исходный слот сундука опустел")

	# ══════ F. Точное разделение стака в свободный слот ══════
	var split_item := _make_item("ore_chunk", ItemData.ItemType.ORE_CHUNK, 16)
	inv.backpack_slots[13] = {"item": split_item, "count": 12, "meta": {}}
	var split_result: Dictionary = inv.split_stack("backpack", 13, 5)
	ck(bool(split_result.get("ok", false)), "split: 12 руды разделены на 7+5")
	ck(int(inv.backpack_slots[13].get("count", 0)) == 7, "split: исходный стак уменьшился на точное количество")
	ck(int(inv.backpack_slots[int(split_result.get("destination_index", -1))].get("count", 0)) == 5,
		"split: новый слот содержит ровно 5")
	ck(not bool(inv.split_stack("backpack", 13, 7).get("ok", false)), "split: нельзя разделить весь остаток или нулевой стак")
	ck(not bool(inv.split_stack("backpack", 13, 0).get("ok", false)), "split: нулевое количество отклоняется")
	ck(not bool(inv.split_stack("backpack", 13, 99).get("ok", false)), "split: количество больше стака отклоняется")
	inv.backpack_slots[14] = {"item": split_item, "count": 4, "meta": {"quality": 1}}
	ck(not bool(inv.split_stack("backpack", 14, 2).get("ok", false)), "split: предметы с индивидуальной meta не дробятся")
	inv.backpack_slots[15] = {"item": split_item, "count": 4, "meta": {}}
	for i in range(inv.belt_slots.size()):
		inv.belt_slots[i] = {"item": split_item, "count": 16, "meta": {}}
	for i in range(inv.chest_slots.size()):
		inv.chest_slots[i] = {"item": split_item, "count": 16, "meta": {}}
	for i in range(inv.backpack_slots.size()):
		if i != 15:
			inv.backpack_slots[i] = {"item": split_item, "count": 16, "meta": {}}
	ck(not bool(inv.split_stack("backpack", 15, 2).get("ok", false)), "split: без свободного слота стак не меняется")
	ck(int(inv.backpack_slots[15].get("count", 0)) == 4, "split: отказ из-за места оставляет исходный стак целым")
	var single_item := _make_item("tool_drill", ItemData.ItemType.TOOL_DRILL, 1)
	inv.backpack_slots[15] = {"item": single_item, "count": 1, "meta": {}}
	ck(not bool(inv.split_stack("backpack", 15, 1).get("ok", false)), "split: нестакуемый предмет нельзя разделить")

	print("Проверок: %d, провалов: %d" % [checks, fails])
	print("RESULT checks=%d fails=%d" % [checks, fails])
	quit()
