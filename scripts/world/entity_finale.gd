extends RefCounted

const Nodes = preload("res://scripts/world/entity_nodes.gd")


static func preview(state: Dictionary) -> Dictionary:
	var cfg: Dictionary = GameDB.entity_db.finale
	var power := clampi(int(state.get("power", 0)), 0, EntityState.MAX_POWER)
	var seals: Dictionary = state.get("seals", {})
	var sealed: Array[String] = []
	var threats: Array[String] = []
	for aspect: String in Nodes.ASPECTS:
		if bool(seals.get(aspect, false)):
			sealed.append(aspect)
		else:
			threats.append(aspect)
	var repeats := 0
	for threshold: Variant in cfg.repeat_thresholds:
		if power >= int(threshold):
			repeats += 1
	if threats.is_empty():
		repeats = 0
	return {
		"power": power, "seals": sealed, "threats": threats, "repeat_budget": repeats,
		"reaper_heal": threats.has("reaper") and power >= int(cfg.reaper_heal_power),
		"base_task": true,
		"health_multiplier": clampf(float(cfg.health_multiplier), 1.0, float(cfg.health_multiplier_limit))
	}


static func begin(state: Dictionary) -> bool:
	if int(state.get("deepest_unlocked", 1)) < int(GameDB.entity_db.finale.required_depth) \
			or not (state.get("final_attempt", {}) as Dictionary).is_empty():
		return false
	var serial := int(state.get("final_attempt_serial", 0)) + 1
	var snapshot := preview(state)
	snapshot["id"] = serial
	state["final_attempt_serial"] = serial
	state["final_attempt"] = snapshot
	state.revision = int(state.revision) + 1
	return true


static func retreat(state: Dictionary) -> bool:
	if (state.get("final_attempt", {}) as Dictionary).is_empty():
		return false
	state["final_attempt"] = {}
	state.revision = int(state.revision) + 1
	return true


static func new_runtime(snapshot: Dictionary) -> Dictionary:
	if snapshot.is_empty():
		return {}
	return {"snapshot": snapshot.duplicate(true), "shown": [], "repeats_used": 0, "cursor": 0, "closed": false}


static func close_runtime(runtime: Dictionary) -> void:
	if not runtime.is_empty():
		runtime.closed = true


static func can_reaper_heal(runtime: Dictionary) -> bool:
	return not runtime.is_empty() and not bool(runtime.get("closed", false)) \
		and bool((runtime.snapshot as Dictionary).get("reaper_heal", false))


# Consumes one opportunity in the isolated combat copy. The caller chooses when to ask.
static func next_aspect(runtime: Dictionary) -> String:
	if runtime.is_empty() or bool(runtime.get("closed", false)):
		return ""
	var snapshot: Dictionary = runtime.snapshot
	var threats: Array = snapshot.threats
	var shown: Array = runtime.shown
	if threats.is_empty():
		return ""
	var is_repeat := shown.size() >= threats.size()
	if is_repeat and int(runtime.repeats_used) >= int(snapshot.repeat_budget):
		return ""
	for offset in threats.size():
		var index := (int(runtime.cursor) + offset) % threats.size()
		var aspect := str(threats[index])
		if not is_repeat and shown.has(aspect):
			continue
		if is_repeat:
			runtime.repeats_used = int(runtime.repeats_used) + 1
		else:
			shown.append(aspect)
		runtime.cursor = (index + 1) % threats.size()
		return aspect
	return ""
