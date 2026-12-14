# Client-local inventory checkpoint for crash-safe base chest withdrawal recovery.
extends RefCounted
class_name ClientChestInventoryRecovery

const PATH: String = "user://client_chest_inventory_recovery.json"
const TEMP_PATH: String = PATH + ".tmp"
const BACKUP_PATH: String = PATH + ".bak"

static func load_checkpoint(world_id: String = "") -> Dictionary:
	# A valid primary checkpoint for another world must not hide a matching
	# backup from the requested world. Validate world identity per candidate.
	var parsed := _read_json(PATH)
	if not parsed.is_empty() and (world_id.is_empty() or str(parsed.get("world_id", "")) == world_id):
		return parsed
	parsed = _read_json(BACKUP_PATH)
	if not parsed.is_empty() and (world_id.is_empty() or str(parsed.get("world_id", "")) == world_id):
		return parsed
	return {}

static func has_applied(checkpoint: Dictionary, operation_id: String) -> bool:
	var applied: Array = checkpoint.get("applied_operations", [])
	return operation_id in applied

static func save_inventory_snapshot(save_manager: SaveManager, inventory: InventoryComponent, world_id: String) -> bool:
	if save_manager == null or inventory == null or world_id.is_empty():
		return false
	save_manager.capture_player_inventory(inventory)
	var checkpoint := load_checkpoint(world_id)
	return _write_checkpoint({
		"schema": 1,
		"world_id": world_id,
		"player_inventory": (save_manager.data.get("player_inventory", {}) as Dictionary).duplicate(true),
		"applied_operations": checkpoint.get("applied_operations", []).duplicate(),
		"updated_unix": int(Time.get_unix_time_from_system())
	})

static func commit_inventory(save_manager: SaveManager, inventory: InventoryComponent, operation_id: String, world_id: String) -> bool:
	if save_manager == null or inventory == null or operation_id.is_empty():
		return false
	save_manager.capture_player_inventory(inventory)
	var checkpoint := load_checkpoint(world_id)
	var applied: Array = checkpoint.get("applied_operations", []).duplicate()
	if operation_id not in applied:
		applied.append(operation_id)
	checkpoint = {
		"schema": 1,
		"world_id": world_id,
		"player_inventory": (save_manager.data.get("player_inventory", {}) as Dictionary).duplicate(true),
		"applied_operations": applied,
		"updated_unix": int(Time.get_unix_time_from_system())
	}
	return _write_checkpoint(checkpoint)

static func _read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {}
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	file.close()
	if not parsed is Dictionary:
		return {}
	var checkpoint: Dictionary = parsed as Dictionary
	if int(checkpoint.get("schema", 0)) != 1 or str(checkpoint.get("world_id", "")).is_empty():
		return {}
	if not (checkpoint.get("player_inventory", null) is Dictionary) \\
		or not (checkpoint.get("applied_operations", null) is Array):
		return {}
	return checkpoint.duplicate(true)

static func _write_checkpoint(data: Dictionary) -> bool:
	var file := FileAccess.open(TEMP_PATH, FileAccess.WRITE)
	if file == null:
		push_error("Client chest recovery: failed to open checkpoint temp")
		return false
	file.store_string(JSON.stringify(data, "\t"))
	file.flush()
	file.close()
	var target_abs := ProjectSettings.globalize_path(PATH)
	var temp_abs := ProjectSettings.globalize_path(TEMP_PATH)
	var backup_abs := ProjectSettings.globalize_path(BACKUP_PATH)
	if FileAccess.file_exists(PATH):
		if FileAccess.file_exists(BACKUP_PATH):
			DirAccess.remove_absolute(backup_abs)
		var backup_err := DirAccess.rename_absolute(target_abs, backup_abs)
		if backup_err != OK:
			DirAccess.remove_absolute(temp_abs)
			push_error("Client chest recovery: backup failed (%d)" % backup_err)
			return false
	var replace_err := DirAccess.rename_absolute(temp_abs, target_abs)
	if replace_err != OK:
		if FileAccess.file_exists(BACKUP_PATH):
			DirAccess.rename_absolute(backup_abs, target_abs)
		DirAccess.remove_absolute(temp_abs)
		push_error("Client chest recovery: replace failed (%d)" % replace_err)
		return false
	return true
