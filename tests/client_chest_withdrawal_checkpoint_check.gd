extends Node


func _ready() -> void:
	call_deferred("_run")


func _run() -> void:
	var inventory := InventoryComponent.new()
	var saves := SaveManager.new()
	var world_a: String = Crypto.new().generate_random_bytes(16).hex_encode()
	var world_b: String = Crypto.new().generate_random_bytes(16).hex_encode()
	var operation_id: String = "test-withdrawal"
	var item: ItemData = GameDB.make_item_data("flare")
	var passed: bool = item != null
	if passed:
		inventory.set_slot_direct("hand_right", 0, {"item": item, "count": 1, "meta": {}})
		passed = ClientChestInventoryRecovery.commit_inventory(saves, inventory, operation_id, world_a, 2)
		passed = ClientChestInventoryRecovery.save_inventory_snapshot(saves, inventory, world_b) and passed
		var checkpoint: Dictionary = ClientChestInventoryRecovery.load_checkpoint(world_a)
		passed = int(checkpoint.get("withdrawal_remaining", {}).get(operation_id, -1)) == 2 and passed
		passed = not ClientChestInventoryRecovery.has_applied(checkpoint, operation_id) and passed
		var restored: Dictionary = checkpoint.get("player_inventory", {}).get("hand_right", {})
		passed = int(restored.get("count", 0)) == 1 and passed
		passed = ClientChestInventoryRecovery.load_checkpoint(world_b).get("withdrawal_remaining", {}).is_empty() and passed
		var blocked_temp: String = ProjectSettings.globalize_path(ClientChestInventoryRecovery._world_path(world_a) + ".tmp")
		if DirAccess.make_dir_absolute(blocked_temp) == OK:
			# The expected write error must leave the previous receipt intact.
			passed = not ClientChestInventoryRecovery.commit_inventory(saves, inventory, operation_id, world_a) and passed
			DirAccess.remove_absolute(blocked_temp)
			checkpoint = ClientChestInventoryRecovery.load_checkpoint(world_a)
			passed = int(checkpoint.get("withdrawal_remaining", {}).get(operation_id, -1)) == 2 and passed
		else:
			passed = false
		passed = ClientChestInventoryRecovery.commit_inventory(saves, inventory, operation_id, world_a) and passed
		checkpoint = ClientChestInventoryRecovery.load_checkpoint(world_a)
		passed = ClientChestInventoryRecovery.has_applied(checkpoint, operation_id) and passed
		passed = checkpoint.get("withdrawal_remaining", {}).is_empty() and passed
	for world_id in [world_a, world_b]:
		var path: String = ClientChestInventoryRecovery._world_path(world_id)
		for suffix in ["", ".bak", ".tmp"]:
			if FileAccess.file_exists(path + suffix):
				DirAccess.remove_absolute(ProjectSettings.globalize_path(path + suffix))
	inventory.free()
	saves.free()
	print("Chest withdrawal checkpoint: ", "PASS" if passed else "FAIL")
	get_tree().quit(0 if passed else 1)
