extends Node

func _ready() -> void:
	var failures: int = 0
	for entry: Array in [["ore_canister", "total"], ["slag_canister", "slag"]]:
		var item: ItemData = GameDB.make_item_data(str(entry[0]))
		if item == null:
			failures += 1
			continue
		var key: String = str(entry[1])
		var capacity: float = maxf(item.max_capacity, 1.0)
		var empty: Dictionary = InventoryComponent.get_weight_breakdown(item, {"capacity": capacity, key: 0.0})
		var half: Dictionary = InventoryComponent.get_weight_breakdown(item, {"capacity": capacity, key: capacity * 0.5})
		var full: Dictionary = InventoryComponent.get_weight_breakdown(item, {"capacity": capacity, key: capacity})
		if not (float(empty.total) < float(half.total) and float(half.total) < float(full.total)):
			failures += 1
		if not is_equal_approx(float(full.base) + float(full.extra), float(full.total)):
			failures += 1
		if not is_equal_approx(float(half.extra) * 2.0, float(full.extra)):
			failures += 1
	print("Canister weight breakdown failures: %d" % failures)
	get_tree().quit(1 if failures > 0 else 0)
