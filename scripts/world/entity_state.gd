class_name EntityState extends RefCounted

const VERSION: int = 1
const MAX_POWER: int = 100


static func validate(cfg: Dictionary) -> String:
	var minimums: Variant = cfg.get("depth_minimums")
	var streak: Variant = cfg.get("death_streak_percent")
	if not minimums is Array or not streak is Array or minimums.size() != 5 or streak.is_empty():
		return "invalid depth minimums or death streak"
	var previous: int = -1
	for value in minimums:
		if int(value) < 0 or int(value) > MAX_POWER or int(value) < previous:
			return "depth minimums must be ordered and within 0–100"
		previous = int(value)
	previous = 100
	for value in streak:
		if int(value) <= 0 or int(value) > previous:
			return "invalid death streak multiplier"
		previous = int(value)
	for key in ["stage_step", "free_xp_per_bonus", "raid_death_cap", "qualified_raid_seconds",
			"death_grace_seconds", "journal_limit", "kills_per_power", "raid_kill_power_cap"]:
		if int(cfg.get(key, 0)) <= 0:
			return "invalid " + key
	for key in ["mine_death", "surface_death", "max_xp_bonus", "stage_hysteresis",
			"doppelganger_refund_percent"]:
		if int(cfg.get(key, -1)) < 0 or int(cfg[key]) > MAX_POWER:
			return "invalid " + key
	if int(cfg.stage_step) > MAX_POWER or int(cfg.stage_hysteresis) >= int(cfg.stage_step):
		return "invalid stage thresholds"
	var finale: Variant = cfg.get("finale", {})
	if not finale is Dictionary:
		return "invalid finale settings"
	var thresholds: Variant = finale.get("repeat_thresholds", [])
	if not thresholds is Array or thresholds.size() != 3:
		return "invalid finale repeat thresholds"
	previous = 0
	for threshold: Variant in thresholds:
		if int(threshold) <= previous or int(threshold) > MAX_POWER:
			return "invalid finale repeat thresholds"
		previous = int(threshold)
	if int(finale.get("required_depth", 0)) != 5 or int(finale.get("reaper_heal_power", -1)) < 0 \
			or int(finale.reaper_heal_power) > MAX_POWER:
		return "invalid finale entry or Reaper threshold"
	var multiplier := float(finale.get("health_multiplier", 0.0))
	var limit := float(finale.get("health_multiplier_limit", 0.0))
	if not is_finite(multiplier) or not is_finite(limit) or multiplier < 1.0 or multiplier > limit or limit > 1.6:
		return "invalid finale health multiplier"
	var sounds: Variant = cfg.get("wake_sounds", [])
	if not sounds is Array:
		return "wake_sounds must be an array"
	for sound in sounds:
		if not sound is String:
			return "wake_sounds must contain resource paths"
	return ""


static func migrate(world: Dictionary) -> Dictionary:
	var stored: Variant = world.get("entity")
	if stored is Dictionary and int(stored.get("version", 0)) == VERSION:
		return stored
	var legacy := clampi(int(world.get("entity_resonance", 0)), 0, 5)
	var depth := int(world.get("max_unlocked_level", 1))
	var power := maxi(legacy * 20, minimum_for(depth))
	var state := {
		"version": VERSION, "revision": 0, "power": power, "stage": stage_for(power, 0),
		"minimum": minimum_for(depth), "deepest_unlocked": depth, "journal": [],
		"reached_maximum": false, "participants": {}, "raid": {}, "raid_number": 0,
		"grace_pending": false, "surface_generation_resonance": legacy,
	}
	world["entity"] = state
	world.erase("entity_resonance")
	return state


static func minimum_for(depth: int) -> int:
	var minimums: Array = GameDB.entity_db.get("depth_minimums", [0])
	return int(minimums[clampi(depth - 1, 0, minimums.size() - 1)])


static func stage_for(power: int, previous: int) -> int:
	var step := int(GameDB.entity_db.get("stage_step", 20))
	var top := ceili(float(MAX_POWER) / step) - 1
	var rising := mini(top, floori(float(power) / step))
	var falling := mini(top, floori(float(power + int(GameDB.entity_db.get("stage_hysteresis", 3)) - 1) / step))
	return clampi(previous, rising, maxi(rising, falling))


static func unlock(state: Dictionary, depth: int) -> void:
	if depth <= int(state.deepest_unlocked):
		return
	state.deepest_unlocked = depth
	state.minimum = minimum_for(depth)
	_apply(state, 0, "unlock", depth)


static func enter_raid(state: Dictionary) -> void:
	if not state.raid.is_empty():
		return
	state.raid_number = int(state.raid_number) + 1
	state.raid = {"number": state.raid_number, "death_gain": 0, "attention": 0,
		"active_seconds": {}, "dead": {}, "entered_mine": false,
		"grace": float(GameDB.entity_db.get("death_grace_seconds", 0)) if state.grace_pending else 0.0}
	state.grace_pending = false
	if not state.has("tide"):
		state.tide = {"phase": "idle", "cooldown": 0, "warning_raid": 0}
	var tide: Dictionary = state.tide
	if str(tide.phase) == "warned" and int(state.raid_number) > int(tide.warning_raid):
		tide.phase = "armed" if int(state.power) >= int(GameDB.entity_db.get("tide", {}).get("cancel_power", 85)) else "idle"
	elif str(tide.phase) == "armed" and int(state.power) < int(GameDB.entity_db.get("tide", {}).get("cancel_power", 85)):
		tide.phase = "idle"
	state.revision = int(state.revision) + 1


static func return_to_base(state: Dictionary) -> void:
	var raid: Dictionary = state.raid
	if raid.is_empty():
		return
	for actor: String in raid.active_seconds:
		if not raid.dead.has(actor) and float(raid.active_seconds[actor]) >= float(GameDB.entity_db.get("qualified_raid_seconds", INF)):
			if state.participants.has(actor):
				state.participants[actor].streak = 0
	if not bool(raid.entered_mine) and float(raid.grace) > 0.0:
		state.grace_pending = true
	var qualified := false
	for seconds: Variant in raid.active_seconds.values():
		qualified = qualified or float(seconds) >= float(GameDB.entity_db.qualified_raid_seconds)
	var tide: Dictionary = state.get_or_add("tide", {"phase": "idle", "cooldown": 0, "warning_raid": 0})
	if qualified:
		if str(tide.phase) == "idle" and int(tide.cooldown) > 0 and int(tide.get("discharged_raid", -1)) != int(raid.number):
			tide.cooldown = int(tide.cooldown) - 1
	elif str(tide.phase) == "warned":
		tide.phase = "idle"
	state.raid = {}
	state.revision = int(state.revision) + 1


static func tide_warning(state: Dictionary) -> bool:
	var tide: Dictionary = state.get_or_add("tide", {"phase": "idle", "cooldown": 0, "warning_raid": 0})
	var raid: Dictionary = state.raid
	if raid.is_empty() or str(tide.phase) != "idle" or int(tide.cooldown) > 0 \
			or (state.get("seals", {}) as Dictionary).has("strata") \
			or int(state.power) < int(GameDB.entity_db.get("tide", {}).get("warning_power", 90)):
		return false
	tide.phase = "warned"
	tide.warning_raid = int(raid.number)
	state.revision = int(state.revision) + 1
	return true


static func tide_ready(state: Dictionary) -> bool:
	var tide: Dictionary = state.get("tide", {})
	if str(tide.get("phase", "")) != "armed":
		return false
	if int(state.power) < int(GameDB.entity_db.get("tide", {}).get("cancel_power", 85)):
		tide.phase = "idle"
		state.revision = int(state.revision) + 1
		return false
	return float(state.raid.get("grace", 0.0)) <= 0.0


static func tide_discharge(state: Dictionary) -> void:
	var tide: Dictionary = state.get("tide", {})
	if str(tide.get("phase", "")) != "armed":
		return
	tide.phase = "idle"
	tide.cooldown = int(GameDB.entity_db.get("tide", {}).get("cooldown_raids", 3))
	tide.discharged_raid = int(state.raid_number)
	state.revision = int(state.revision) + 1


static func death_batch(state: Dictionary, deaths: Array[Dictionary]) -> void:
	var cfg: Dictionary = GameDB.entity_db
	if deaths.is_empty() or cfg.is_empty():
		return
	deaths.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a.actor) < str(b.actor))
	var raid: Dictionary = state.raid
	var total: int = 0
	var claims: Array[int] = []
	var weights: Array = cfg.death_streak_percent
	for death in deaths:
		var participant: Dictionary = state.participants.get_or_add(death.actor, {"life": 1, "streak": 0})
		var claim: int = 0
		if int(death.life) == int(participant.life):
			death["gain"] = 0
			death["first_mine_death"] = false
			participant.life = int(participant.life) + 1
			if death.kind != "base":
				var streak := clampi(int(participant.streak), 0, weights.size() - 1)
				participant.streak = mini(streak + 1, weights.size() - 1)
				state.grace_pending = true
				raid.get_or_add("dead", {})[death.actor] = true
				var base := int(cfg.surface_death)
				if death.kind == "mine":
					var xp_steps := floori(float(death.lost_free) / (int(cfg.free_xp_per_bonus) * 1000))
					base = int(cfg.mine_death) + clampi(xp_steps, 0, int(cfg.max_xp_bonus))
					death.first_mine_death = not bool(participant.get("died_in_mine", false))
					participant.died_in_mine = true
				claim = floori(float(base * int(weights[streak])) / 100.0)
		claims.append(claim)
		total += claim
	var budget := mini(MAX_POWER - int(state.power), int(cfg.raid_death_cap) - int(raid.get("death_gain", 0)))
	var granted := mini(total, maxi(0, budget))
	var remainder := granted
	if total > 0:
		for i in deaths.size():
			if claims[i] == 0:
				continue
			var share := floori(float(granted * claims[i]) / total)
			deaths[i].gain = share
			remainder -= share
	for i in deaths.size():
		if claims[i] == 0:
			continue
		var death := deaths[i]
		if remainder > 0 and int(death.gain) < claims[i]:
			death.gain = int(death.gain) + 1
			remainder -= 1
		_apply(state, int(death.gain), "death", int(death.depth))
	if granted > 0:
		raid.death_gain = int(raid.get("death_gain", 0)) + granted


static func record_mine_kill(state: Dictionary, depth: int) -> bool:
	var raid: Dictionary = state.raid
	if raid.is_empty() or depth < 1:
		return false
	var cfg: Dictionary = GameDB.entity_db
	var kills_per_power := int(cfg.kills_per_power)
	var kills := int(raid.get("ordinary_kills", 0))
	if kills >= kills_per_power * int(cfg.raid_kill_power_cap):
		return false
	kills += 1
	raid.ordinary_kills = kills
	if kills % kills_per_power != 0 or int(state.power) >= MAX_POWER:
		return false
	return _apply(state, 1, "mine_kills", depth) > 0


static func refund(state: Dictionary, recorded_gain: int, depth: int) -> int:
	var amount := floori(float(recorded_gain * int(GameDB.entity_db.get("doppelganger_refund_percent", 0))) / 100.0)
	return -_apply(state, -amount, "doppelganger", depth)


static func _apply(state: Dictionary, delta: int, reason: String, depth: int) -> int:
	var before := int(state.power)
	var after := clampi(before + delta, int(state.minimum), MAX_POWER)
	state.power = after
	state.stage = stage_for(after, int(state.stage))
	if before < MAX_POWER and after == MAX_POWER:
		state.reached_maximum = true
	state.revision = int(state.revision) + 1
	var journal: Array = state.journal
	journal.append({"reason": reason, "depth": depth, "change": after - before, "power": after})
	if journal.size() > int(GameDB.entity_db.get("journal_limit", 20)):
		journal.pop_front()
	return after - before
