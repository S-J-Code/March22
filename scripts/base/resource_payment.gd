class_name ResourcePayment extends RefCounted


static func cost(recipe: Dictionary) -> Dictionary:
	var amounts: Dictionary = {}
	for ingredient in recipe.get("ingredients", []):
		var item_id: String = str(ingredient.get("item_id", ""))
		var count: int = int(ingredient.get("count", 0))
		if item_id.is_empty() or count <= 0:
			return {}
		amounts[item_id] = int(amounts.get(item_id, 0)) + count
	return amounts


static func personal_share(amounts: Dictionary, inventory: InventoryComponent) -> Dictionary:
	var share: Dictionary = {}
	for item_id in amounts:
		var count: int = 0
		for slots in [inventory.backpack_slots, inventory.belt_slots, inventory.chest_slots]:
			for slot in slots:
				var item: ItemData = slot.get("item") as ItemData
				if item != null and item.id == item_id and (slot.get("meta", {}) as Dictionary).is_empty():
					count += int(slot.get("count", 0))
		if count > 0:
			share[item_id] = mini(count, int(amounts[item_id]))
	return share


static func shared_share(amounts: Dictionary, personal: Dictionary) -> Variant:
	var share: Dictionary = amounts.duplicate()
	for item_id in personal:
		var count: Variant = personal[item_id]
		if not amounts.has(item_id) or not (count is int) or count <= 0 or count > int(amounts[item_id]):
			return null
		share[item_id] = int(amounts[item_id]) - count
	return share


static func plan(amounts: Dictionary, inventory: InventoryComponent, chest: BaseStationsImpl.BaseChest) -> Variant:
	var remaining: Dictionary = amounts.duplicate()
	var steps: Array[Dictionary] = []
	var sources: Dictionary = {}
	if inventory != null:
		sources = {"backpack": inventory.backpack_slots, "belt": inventory.belt_slots, "chest": inventory.chest_slots}
	if chest != null:
		sources["base"] = chest.slots
	for source in sources:
		var slots: Array = sources[source]
		for index in range(slots.size()):
			var slot: Dictionary = slots[index]
			var item: ItemData = slot.get("item") as ItemData
			if item == null or not (slot.get("meta", {}) as Dictionary).is_empty():
				continue
			var take: int = mini(int(remaining.get(item.id, 0)), int(slot.get("count", 0)))
			if take > 0:
				remaining[item.id] = int(remaining[item.id]) - take
				steps.append({"source": source, "index": index, "count": take})
	for count in remaining.values():
		if int(count) != 0:
			return null
	return steps


static func apply(steps: Array, inventory: InventoryComponent, chest: BaseStationsImpl.BaseChest) -> void:
	for step in steps:
		var source: String = step["source"]
		var index: int = step["index"]
		var count: int = step["count"]
		if source == "base":
			var slot: Dictionary = chest.slots[index]
			var left: int = int(slot["count"]) - count
			if left == 0:
				chest.slots[index] = {"item": null, "count": 0, "meta": {}}
			else:
				slot["count"] = left
		else:
			inventory.consume_from_slot(source, index, count)
