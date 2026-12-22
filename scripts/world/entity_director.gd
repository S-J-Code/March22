extends RefCounted

const THREAT_NOISE_SECONDS: float = 12.0

var _clock: float = 0.0
var _window: float = 0.0
var _last_loud: float = -INF
var _peaks: Dictionary = {}
var _boring: Dictionary = {}
var _episode: Dictionary = {}
var _cut: Vector3 = Vector3.INF
var _cut_at: float = -INF
var _threat_noise_at: float = -INF
var _threat_noise_position: Vector3 = Vector3.INF
var _threat_noise_depth: int = 0


func clear_wall_reply() -> void:
	_boring.clear()
	_episode.clear()
	_cut = Vector3.INF
	_cut_at = -INF


func threat_noise_position(depth: int) -> Vector3:
	return _threat_noise_position if depth == _threat_noise_depth else Vector3.INF


func has_recent_threat_noise(depth: int) -> bool:
	return depth == _threat_noise_depth and _clock - _threat_noise_at <= THREAT_NOISE_SECONDS


func cut(position: Vector3) -> void:
	_cut = position
	_cut_at = _clock


func hear(position: Vector3, noise: String, multiplier: float, peer: int, depth: int = 1) -> void:
	var rules: Dictionary = GameDB.entity_db.get("attention", {})
	var weights: Dictionary = rules.get("noise", {})
	var amount := float(weights.get(noise, 0.0)) * multiplier
	if amount <= 0.0:
		return
	if noise in ["drill_rock", "drill_ore", "pickaxe_hit", "laser", "dynamite"]:
		_threat_noise_at = _clock
		_threat_noise_position = position
		_threat_noise_depth = depth
	peer = maxi(1, peer)
	_peaks[peer] = maxf(amount, float(_peaks.get(peer, 0.0)))
	if noise != "step_walk":
		_last_loud = _clock
	if not noise in ["drill_rock", "drill_ore"]:
		return
	var cfg: Dictionary = GameDB.entity_db.get("first_reply", {})
	var trace: Dictionary = _boring.get(peer, {})
	if _clock - float(trace.get("last", -INF)) > float(cfg.max_drill_gap) \
			or position.distance_squared_to(trace.get("position", position)) > 16.0:
		trace = {"start": _clock}
	trace.last = _clock
	trace.position = position
	if _clock - _cut_at <= 1.0 and position.distance_squared_to(_cut) <= 9.0:
		trace.cut = _cut
	_boring[peer] = trace


func tick(main, raid: Dictionary, delta: float) -> bool:
	_clock += delta
	_window += delta
	var changed := false
	if _window >= 1.0:
		_window -= 1.0
		var rules: Dictionary = GameDB.entity_db.get("attention", {})
		var peak := 0.0
		var total := 0.0
		for value: float in _peaks.values():
			peak = maxf(peak, value)
			total += value
		_peaks.clear()
		var before := float(raid.get("attention_precise", raid.attention))
		var gain := minf(float(rules.window_cap), peak + (total - peak) * float(rules.team_share))
		if _clock - _last_loud >= float(rules.quiet_delay):
			gain -= float(rules.quiet_decay)
		var after := clampf(before + gain, 0.0, 100.0)
		var rounded := floori(after)
		changed = rounded != int(raid.attention)
		raid.attention = rounded
		raid.attention_precise = after
	if main.current_level == 1:
		_tick_reply(main, raid)
	return changed


func _tick_reply(main, raid: Dictionary) -> void:
	var cfg: Dictionary = GameDB.entity_db.first_reply
	if _episode.is_empty():
		if bool(raid.get("first_reply_seen", false)):
			return
		var peers := _boring.keys()
		peers.sort()
		for peer: int in peers:
			var trace: Dictionary = _boring[peer]
			var quiet := _clock - float(trace.last)
			if quiet < float(cfg.reply_delay):
				continue
			_boring.erase(peer)
			if quiet > float(cfg.gravel_delay) or float(trace.last) - float(trace.start) < float(cfg.drill_seconds) \
					or not trace.has("cut") or not main._entity_can_show_reply(trace.cut, float(cfg.witness_radius)):
				continue
			_episode = {"position": trace.cut, "start": trace.last, "gravel": false, "peer": peer}
			main._emit_entity_episode("ent_wall_reply", trace.cut)
			break
		return
	var position: Vector3 = _episode.position
	var age := _clock - float(_episode.start)
	var trace: Dictionary = _boring.get(int(_episode.peer), {})
	if not bool(_episode.gravel):
		if not trace.is_empty() or not main._entity_can_show_reply(position, float(cfg.witness_radius)):
			_episode.clear()
		elif age >= float(cfg.gravel_delay):
			_episode.gravel = true
			raid.first_reply_seen = true
			main._entity_record_reply()
			if main._entity_flare_near(position, float(cfg.flare_radius)):
				main._emit_entity_episode("ent_backfill_stop", position)
				_episode.clear()
			else:
				main._emit_entity_episode("ent_gravel_flow", position)
	elif main._entity_flare_near(position, float(cfg.flare_radius)):
		main._emit_entity_episode("ent_backfill_stop", position)
		_episode.clear()
	elif age >= float(cfg.gravel_delay) + float(cfg.gravel_seconds):
		if main._entity_can_show_reply(position, float(cfg.witness_radius)):
			main._try_entity_reply_fill(position)
		_episode.clear()
