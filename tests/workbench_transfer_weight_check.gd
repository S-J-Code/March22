extends Node


func _ready() -> void:
	call_deferred("_check")


func _check() -> void:
	var failures := 0
	var station := BaseStationsImpl.WorkbenchStation.new()
	add_child(station)
	var inv := InventoryComponent.new()
	add_child(inv)
	var tank: ItemData = GameDB.make_item_data("o2_tank")
	var battery: ItemData = GameDB.make_item_data("battery")
	station.quick_transfer_tab = "O2Tab"
	if station.get_quick_transfer_slot(tank) != 0 or station.get_quick_transfer_slot(battery) != BaseStationsImpl.WorkbenchStation.BAT_SLOTS_START:
		failures += 1
	inv.set_slot_direct("backpack", 0, {"item": tank, "count": 1, "meta": {}})
	if not inv.move_slot_to_loot(station, "backpack", 0, -1, station.get_quick_transfer_slot(tank)):
		failures += 1
	if station.get_loot_slot(BaseStationsImpl.WorkbenchStation.REPAIR_SLOT_IDX).get("item") != null:
		failures += 1
	station.quick_transfer_tab = "RepairTab"
	if station.get_quick_transfer_slot(tank) != BaseStationsImpl.WorkbenchStation.REPAIR_SLOT_IDX:
		failures += 1
	for id: String in ["o2_tank", "ore_canister", "slag_canister"]:
		var item: ItemData = GameDB.make_item_data(id)
		var empty_weight := InventoryComponent.compute_item_weight(item, 1, {})
		var upgraded := InventoryComponent.compute_item_weight(item, 1, {"upgrade_lvl": 1})
		if not is_equal_approx(upgraded, empty_weight * 0.9):
			failures += 1
	var window := WorkbenchWindowUI.new()
	if window._tabs.get_tab_count() != 5 or window._filter_buttons.has("Все"):
		failures += 1
	window.free()
	print("Workbench transfer and weight failures: %d" % failures)
	get_tree().quit(1 if failures > 0 else 0)
