extends RefCounted

const ASPECTS: Array[String] = ["strata", "parasite", "reaper", "darkness"]


static func records(state: Dictionary) -> Dictionary:
	return state.get_or_add("nodes", {})


static func seals(state: Dictionary) -> Dictionary:
	return state.get_or_add("seals", {})


static func key(depth: int, aspect: String) -> String:
	return "%d:%s" % [depth, aspect]


static func can_place(state: Dictionary, aspect: String, depth: int) -> bool:
	if not ASPECTS.has(aspect) or depth < 2 or depth > 4 or seals(state).has(aspect):
		return false
	for record: Dictionary in records(state).values():
		if str(record.aspect) == aspect:
			if str(record.status) in ["available", "extracted"] or int(record.depth) >= depth:
				return false
	return true


static func place(state: Dictionary, aspect: String, depth: int, position: Vector3) -> bool:
	if not position.is_finite() or not can_place(state, aspect, depth):
		return false
	records(state)[key(depth, aspect)] = {
		"aspect": aspect, "depth": depth, "x": position.x, "y": position.y, "z": position.z,
		"status": "available", "generation": 0, "rewarded": false
	}
	state.revision = int(state.revision) + 1
	return true


static func position_of(record: Dictionary) -> Vector3:
	return Vector3(float(record.x), float(record.y), float(record.z))


static func reward_preview(state: Dictionary, record: Dictionary, action: String) -> int:
	if record.is_empty() or action not in ["destroy", "burn"]:
		return 0
	if (state.get("node_rewards", {}) as Dictionary).has(str(record.aspect)):
		return 0
	var reward := int(GameDB.entity_db.nodes.destroy_reward) if action == "destroy" else int(GameDB.entity_db.nodes.burn_reward)
	return mini(reward, maxi(0, int(state.power) - int(state.minimum)))


static func choose(state: Dictionary, node_key: String, action: String) -> Dictionary:
	var record: Dictionary = records(state).get(node_key, {})
	if record.is_empty() or str(record.status) != "available":
		return {}
	var aspect := str(record.aspect)
	if seals(state).has(aspect):
		return {}
	if action == "destroy":
		record.status = "destroyed"
		var rewarded: Dictionary = state.get_or_add("node_rewards", {})
		var reward := 0 if rewarded.has(aspect) else int(GameDB.entity_db.nodes.destroy_reward)
		record.rewarded = true
		# Carry the first decision across deeper occurrences of the same aspect.
		rewarded[aspect] = true
		EntityState._apply(state, -reward, "node_destroy", int(record.depth))
		return {"action": action, "reward": reward}
	if action == "extract":
		record.status = "extracted"
		record.generation = int(record.generation) + 1
		record.cargo_id = "%s:%s" % [str(state.get("world_token", "node")), node_key]
		state.revision = int(state.revision) + 1
		return {"action": action, "cargo_id": record.cargo_id, "generation": record.generation,
			"node_key": node_key, "aspect": aspect}
	return {}


static func valid_cargo(state: Dictionary, meta: Dictionary) -> bool:
	var record: Dictionary = records(state).get(str(meta.get("node_key", "")), {})
	return not record.is_empty() and str(record.status) == "extracted" \
		and str(record.get("cargo_id", "")) == str(meta.get("cargo_id", "")) \
		and int(record.generation) == int(meta.get("generation", -1)) \
		and str(record.aspect) == str(meta.get("aspect", "")) and not seals(state).has(str(record.aspect))


static func recover(state: Dictionary, node_key: String) -> Dictionary:
	var record: Dictionary = records(state).get(node_key, {})
	if record.is_empty() or str(record.status) != "extracted" or record.has("holder"):
		return {}
	# The caller must first establish that no accessible copy exists.
	record.generation = int(record.generation) + 1
	state.revision = int(state.revision) + 1
	return {"node_key": node_key, "aspect": record.aspect, "cargo_id": record.cargo_id,
		"generation": record.generation}


static func burn(state: Dictionary, meta: Dictionary) -> bool:
	if not valid_cargo(state, meta):
		return false
	var record: Dictionary = records(state)[str(meta.node_key)]
	var aspect := str(record.aspect)
	var rewarded: Dictionary = state.get_or_add("node_rewards", {})
	var reward := 0 if rewarded.has(aspect) else int(GameDB.entity_db.nodes.burn_reward)
	rewarded[aspect] = true
	record.status = "sealed"
	seals(state)[aspect] = true
	if aspect == "strata" and state.has("tide"):
		(state.tide as Dictionary)["phase"] = "idle"
	EntityState._apply(state, -reward, "node_burn", int(record.depth))
	return true
