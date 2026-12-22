# Client-local inventory checkpoint for crash-safe base chest withdrawal recovery.
extends RefCounted
class_name ClientChestInventoryRecovery

const PATH: String = "user://client_chest_inventory_recovery.json"
const BACKUP_PATH: String = PATH + ".bak"

static func _world_path(world_id: String) -> String:
	return "user://client_chest_inventory_%s.json" % world_id.sha256_text()


static func load_checkpoint(world_id: String = "") -> Dictionary:
	if not world_id.is_empty():
		for path in [_world_path(world_id), _world_path(world_id) + ".bak"]:
			var world_checkpoint: Dictionary = _read_json(path)
			if str(world_checkpoint.get("world_id", "")) == world_id:
				return world_checkpoint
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

static func save_inventory_snapshot(save_manager: SaveManager, inventory: InventoryComponent, world_id: String, survival: SuitSurvivalComponent = null) -> bool:
	if save_manager == null or inventory == null or world_id.is_empty():
		return false
	save_manager.capture_player_inventory(inventory)
	if survival != null:
		save_manager.capture_player_survival(survival)
	var checkpoint := load_checkpoint(world_id)
	var saved_inventory: Dictionary = save_manager.player_profile.get("player_inventory", {})
	var saved_survival: Dictionary = save_manager.player_profile.get("player_survival", {})
	var optics := _flashlight_profile(save_manager)
	if checkpoint.get("flashlight_profile") == optics and checkpoint.get("player_inventory") == saved_inventory and (survival == null or checkpoint.get("player_survival") == saved_survival):
		return true
	return _write_checkpoint({
		"schema": 1,
		"world_id": world_id,
		"flashlight_profile": _flashlight_profile(save_manager),
		"player_inventory": saved_inventory.duplicate(true),
		"player_survival": (saved_survival if survival != null else checkpoint.get("player_survival", {})).duplicate(true),
		"applied_operations": checkpoint.get("applied_operations", []).duplicate(),
		"withdrawal_remaining": checkpoint.get("withdrawal_remaining", {}).duplicate(),
		"updated_unix": int(Time.get_unix_time_from_system())
	})

static func commit_inventory(save_manager: SaveManager, inventory: InventoryComponent, operation_id: String, world_id: String, remaining: int = 0, survival: SuitSurvivalComponent = null) -> bool:
	if save_manager == null or inventory == null or operation_id.is_empty() or world_id.is_empty() or remaining < 0:
		return false
	save_manager.capture_player_inventory(inventory)
	if survival != null:
		save_manager.capture_player_survival(survival)
	var checkpoint := load_checkpoint(world_id)
	var applied: Array = checkpoint.get("applied_operations", []).duplicate()
	var withdrawal_remaining: Dictionary = checkpoint.get("withdrawal_remaining", {}).duplicate()
	if remaining > 0:
		withdrawal_remaining[operation_id] = remaining
	else:
		withdrawal_remaining.erase(operation_id)
		if operation_id not in applied:
			applied.append(operation_id)
	checkpoint = {
		"schema": 1,
		"world_id": world_id,
		"flashlight_profile": _flashlight_profile(save_manager),
		"player_inventory": (save_manager.player_profile.get("player_inventory", {}) as Dictionary).duplicate(true),
		"player_survival": (save_manager.player_profile.get("player_survival", {}) if survival != null else checkpoint.get("player_survival", {})).duplicate(true),
		"applied_operations": applied,
		"withdrawal_remaining": withdrawal_remaining,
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
	if not (checkpoint.get("player_inventory", null) is Dictionary) \
		or not (checkpoint.get("applied_operations", null) is Array) \
		or not (checkpoint.get("withdrawal_remaining", {}) is Dictionary):
		return {}
	return checkpoint.duplicate(true)

static func _write_checkpoint(data: Dictionary) -> bool:
	var world_id: String = str(data.get("world_id", ""))
	if world_id.is_empty():
		return false
	var target_path: String = _world_path(world_id)
	var temp_path: String = target_path + ".tmp"
	var backup_path: String = target_path + ".bak"
	var file := FileAccess.open(temp_path, FileAccess.WRITE)
	if file == null:
		push_error("Client chest recovery: failed to open checkpoint temp")
		return false
	var serialized: String = JSON.stringify(data, "\t")
	file.store_string(serialized)
	file.flush()
	file.close()
	var target_abs := ProjectSettings.globalize_path(target_path)
	var temp_abs := ProjectSettings.globalize_path(temp_path)
	var backup_abs := ProjectSettings.globalize_path(backup_path)
	if FileAccess.get_file_as_string(temp_path) != serialized:
		DirAccess.remove_absolute(temp_abs)
		push_error("Client chest recovery: incomplete checkpoint write")
		return false
	if FileAccess.file_exists(target_path):
		var backup_err: Error
		if str(_read_json(target_path).get("world_id", "")) == world_id:
			if FileAccess.file_exists(backup_path):
				DirAccess.remove_absolute(backup_abs)
			backup_err = DirAccess.rename_absolute(target_abs, backup_abs)
		else:
			backup_err = DirAccess.remove_absolute(target_abs)
		if backup_err != OK:
			DirAccess.remove_absolute(temp_abs)
			push_error("Client chest recovery: backup failed (%d)" % backup_err)
			return false
	var replace_err := DirAccess.rename_absolute(temp_abs, target_abs)
	if replace_err != OK:
		DirAccess.remove_absolute(temp_abs)
		push_error("Client chest recovery: replace failed (%d)" % replace_err)
		return false
	return true

static func _flashlight_profile(save_manager: SaveManager) -> Dictionary:
	return {
		"flashlight_equipped": save_manager.player_profile.get("flashlight_equipped", {}),
		"flashlight_owned": save_manager.player_profile.get("flashlight_owned", []),
	}
