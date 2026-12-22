extends Node

func _ready() -> void:
	var failures: int = 0
	var battery: ItemData = GameDB.make_item_data("battery")
	for id: String in ["laser_pistol", "flamethrower"]:
		var item: ItemData = GameDB.make_item_data(id)
		if item == null or battery == null:
			failures += 1
			continue
		var loaded: float = InventoryComponent.compute_item_weight(item, 1, {"has_battery": true, "charge": 0.0})
		var empty: float = InventoryComponent.compute_item_weight(item, 1, {"has_battery": false})
		if not is_equal_approx(loaded, item.weight + battery.weight) or not is_equal_approx(empty, item.weight):
			failures += 1
		var inv := InventoryComponent.new()
		add_child(inv)
		inv.clear_all_slots()
		inv.set_slot_direct("belt", 0, {"item": item, "count": 1, "meta": {"has_battery": true, "charge": 0.0}})
		if not is_equal_approx(inv.get_total_weight(), loaded):
			failures += 1
		inv.queue_free()
	print("Embedded item weight failures: %d" % failures)
	get_tree().quit(1 if failures > 0 else 0)
