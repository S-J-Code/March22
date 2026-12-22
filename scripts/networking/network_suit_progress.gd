class_name NetworkSuitProgress extends RefCounted

const FIELDS := ["suit_ranks", "suit_owned", "suit_equipped", "suit_lost"]


static func read(source: Dictionary) -> Dictionary:
	var state := {"suit_revision": int(source.get("suit_revision", 0))}
	for field: String in FIELDS:
		var value: Variant = source.get(field, {})
		state[field] = value.duplicate(true) if value is Dictionary else {}
	return state


static func host_state(main, uuid: String) -> Dictionary:
	var profile: Dictionary = main.save_manager.guest_profiles.get(uuid, {})
	var state := read(profile.get("player_survival", {}))
	for entries: Dictionary in Net._base_chest_host_operation_status.values():
		for record: Dictionary in entries.values():
			var recorded: Dictionary = record.get("guest_suit", {})
			if recorded.get("uuid", "") == uuid:
				var candidate: Dictionary = recorded["state"]
				if int(candidate["suit_revision"]) > int(state["suit_revision"]):
					state = read(candidate)
	return state


static func store(main, uuid: String, state: Dictionary) -> void:
	var profile: Dictionary = main.save_manager.guest_profiles.get_or_add(uuid, {})
	var survival: Dictionary = profile.get_or_add("player_survival", {})
	survival.merge(state.duplicate(true), true)


static func total_ranks(state: Dictionary) -> int:
	var total := 0
	for id: String in GameDB.suit_db.get("branches", {}):
		total += clampi(int(state["suit_ranks"].get(id, 0)), 0, 4)
	return total


# Mutates a private candidate. The caller commits it together with the payment.
static func apply_action(state: Dictionary, operation: Dictionary) -> bool:
	if operation.get("suit_revision", -1) != state["suit_revision"]:
		return false
	var id := str(operation.get("suit_id", ""))
	var action := str(operation.get("suit_action", ""))
	if action == "rank":
		var branch: Dictionary = GameDB.suit_db.get("branches", {}).get(id, {})
		var rank := int(state["suit_ranks"].get(id, 0))
		if branch.is_empty() or rank < 0 or rank >= branch.get("values", []).size() or rank >= GameDB.suit_db.get("prices", []).size():
			return false
		state["suit_ranks"][id] = rank + 1
	else:
		var module: Dictionary = GameDB.suit_db.get("modules", {}).get(id, {})
		if module.is_empty():
			return false
		var slot: String = module["slot"]
		if total_ranks(state) < int(GameDB.suit_db.get("slots", {}).get(slot, 0)):
			return false
		var owned: Dictionary = state["suit_owned"]
		var equipped: Dictionary = state["suit_equipped"]
		var lost: Dictionary = state["suit_lost"]
		match action:
			"craft":
				if id == "helmet_filter" or owned.has(id) or lost.has(id):
					return false
				owned[id] = true
			"equip":
				if not owned.has(id) or lost.has(id):
					return false
				equipped[slot] = id
			"remove":
				if equipped.get(slot, "") != id:
					return false
				equipped.erase(slot)
			"abandon":
				if not lost.has(id):
					return false
				lost.erase(id)
			_:
				return false
	state["suit_revision"] += 1
	return true
