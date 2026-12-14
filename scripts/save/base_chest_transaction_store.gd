# Versioned two-generation durable store for host-authoritative base chest transactions.
# The selected envelope keeps chest snapshot and operation journal in one commit unit.
extends RefCounted
class_name BaseChestTransactionStore

const SCHEMA_VERSION: int = 1
const STORE_DIR: String = "user://base_chest_transactions"
const SLOT_A: String = "a"
const SLOT_B: String = "b"


static func get_slot_path(world_id: String, slot: String) -> String:
	if not SaveManager.is_valid_world_id(world_id):
		return ""
	if slot not in [SLOT_A, SLOT_B]:
		return ""
	return "%s/%s.%s.json" % [STORE_DIR, world_id, slot]


static func load_latest(world_id: String) -> Dictionary:
	if not SaveManager.is_valid_world_id(world_id):
		return {}
	var candidates: Array[Dictionary] = []
	for slot in [SLOT_A, SLOT_B]:
		var path: String = get_slot_path(world_id, slot)
		if path.is_empty() or not FileAccess.file_exists(path):
			continue
		var file := FileAccess.open(path, FileAccess.READ)
		if file == null:
			continue
		var parsed: Variant = JSON.parse_string(file.get_as_text())
		file.close()
		if parsed is Dictionary and _is_valid_envelope(parsed, world_id):
			candidates.append((parsed as Dictionary).duplicate(true))
	if candidates.is_empty():
		return {}
	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a.get("generation", 0)) > int(b.get("generation", 0))
	)
	return candidates[0]


static func write_generation(envelope: Dictionary) -> bool:
	var world_id: String = str(envelope.get("world_id", ""))
	if not _is_valid_envelope(envelope, world_id):
		push_error("BaseChestTransactionStore: refusing invalid envelope")
		return false
	var generation: int = int(envelope.get("generation", 0))
	var slot: String = SLOT_A if generation % 2 == 0 else SLOT_B
	var target_path: String = get_slot_path(world_id, slot)
	var tmp_path: String = target_path + ".tmp"
	if target_path.is_empty():
		return false
	var dir_error: Error = DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(STORE_DIR))
	if dir_error != OK:
		push_error("BaseChestTransactionStore: cannot create store directory (%d)" % dir_error)
		return false
	var file := FileAccess.open(tmp_path, FileAccess.WRITE)
	if file == null:
		push_error("BaseChestTransactionStore: cannot open temporary generation")
		return false
	file.store_string(JSON.stringify(envelope, "\t"))
	file.flush()
	var write_error: Error = file.get_error()
	file.close()
	if write_error != OK:
		DirAccess.remove_absolute(tmp_path)
		push_error("BaseChestTransactionStore: temporary generation write failed (%d)" % write_error)
		return false
	# Validate the bytes on disk before replacing the inactive generation.
	var verify := FileAccess.open(tmp_path, FileAccess.READ)
	if verify == null:
		DirAccess.remove_absolute(tmp_path)
		return false
	var parsed: Variant = JSON.parse_string(verify.get_as_text())
	verify.close()
	if not (parsed is Dictionary) or not _is_valid_envelope(parsed, world_id) or int((parsed as Dictionary).get("generation", -1)) != generation:
		DirAccess.remove_absolute(tmp_path)
		push_error("BaseChestTransactionStore: temporary generation validation failed")
		return false
	# The other generation remains untouched throughout this replacement.
	if FileAccess.file_exists(target_path):
		var remove_error: Error = DirAccess.remove_absolute(target_path)
		if remove_error != OK:
			DirAccess.remove_absolute(tmp_path)
			push_error("BaseChestTransactionStore: cannot replace inactive generation (%d)" % remove_error)
			return false
	var rename_error: Error = DirAccess.rename_absolute(tmp_path, target_path)
	if rename_error != OK:
		DirAccess.remove_absolute(tmp_path)
		push_error("BaseChestTransactionStore: generation install failed (%d)" % rename_error)
		return false
	return true


static func make_envelope(world_id: String, generation: int, chest_revision: int, chest_snapshot: Dictionary, operation_journal: Dictionary) -> Dictionary:
	return {
		"schema_version": SCHEMA_VERSION,
		"world_id": world_id,
		"generation": generation,
		"chest_revision": chest_revision,
		"chest_snapshot": chest_snapshot.duplicate(true),
		"operation_journal": operation_journal.duplicate(true),
	}


static func _is_valid_envelope(raw: Dictionary, expected_world_id: String) -> bool:
	if int(raw.get("schema_version", -1)) != SCHEMA_VERSION:
		return false
	if str(raw.get("world_id", "")) != expected_world_id or not SaveManager.is_valid_world_id(expected_world_id):
		return false
	if int(raw.get("generation", 0)) <= 0 or int(raw.get("chest_revision", -1)) < 0:
		return false
	if not (raw.get("chest_snapshot", null) is Dictionary):
		return false
	if not (raw.get("operation_journal", null) is Dictionary):
		return false
	return true


static func save_state(world_id: String, chest_revision: int, chest_snapshot: Dictionary, operation_journal: Dictionary) -> bool:
	if not SaveManager.is_valid_world_id(world_id) or chest_revision < 0:
		return false
	var previous: Dictionary = load_latest(world_id)
	var previous_snapshot: Dictionary = previous.get("chest_snapshot", {})
	for key in ["built_entries", "station_states"]:
		if previous_snapshot.has(key) and not chest_snapshot.has(key):
			chest_snapshot = chest_snapshot.duplicate(true)
			chest_snapshot[key] = previous_snapshot[key]
	var next_generation: int = int(previous.get("generation", 0)) + 1
	var envelope: Dictionary = make_envelope(world_id, next_generation, chest_revision, chest_snapshot, operation_journal)
	return write_generation(envelope)


static func has_valid_state(world_id: String) -> bool:
	return not load_latest(world_id).is_empty()
