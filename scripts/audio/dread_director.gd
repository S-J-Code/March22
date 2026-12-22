class_name DreadDirector extends Node
# Режиссёр страха: оценивает напряжение 0..1 и «подбрасывает» фантомные события.
#
# Инварианты проекта:
#   * ни одного intersect_ray — только has_grid_los()/is_cell_walkable_cached();
#   * «реальная вспышка» сначала ищет ближайшего живого IDLE-врага в радиусе 24 м и
#     посылает ему шум в точку фантома, и только если вокруг пусто (и ring >= 1) может
#     вызвать world_manager.spawn_enemy_at() — без собственных лимитов чанков;
#   * в ближнем кольце спит, в дальнем молчит первые first_deep_grace_sec.

const DEFAULT_EVENTS: Array[String] = [
	"phantom_step_behind", "phantom_wall_scratch", "phantom_whisper_count",
	"phantom_drag", "distant_rockfall", "phantom_echo_answer",
]
const DistantLamp = preload("res://scripts/world/distant_lamp.gd")

var world_manager: WorldManager = null
var enabled: bool = true
var tension: float = 0.0
var cooldown_left: float = 0.0
var silence_elapsed: float = 0.0
var _visited_events: Dictionary = {}
var events_fired: int = 0
var last_event_id: String = ""
var last_event_pos: Vector3 = Vector3.ZERO
var real_triggers: int = 0
var spawned_enemies: int = 0
var deep_elapsed: float = 0.0
var rng := RandomNumberGenerator.new()
var _distant_lamp: DistantLamp


func _ready() -> void:
	if rng.seed == 0:
		rng.randomize()
	cooldown_left = 12.0


func _db() -> Variant:
	var loop := Engine.get_main_loop()
	if loop is SceneTree and (loop as SceneTree).root != null:
		return (loop as SceneTree).root.get_node_or_null("GameDB")
	return null


func config() -> Dictionary:
	var db: Variant = _db()
	if db != null and db.has_method("get_dread_config"):
		var cfg: Variant = db.call("get_dread_config")
		if cfg is Dictionary and not (cfg as Dictionary).is_empty():
			return cfg as Dictionary
	return {
		"tension_weights": {"ring": 0.30, "darkness": 0.18, "low_oxygen": 0.16,
			"low_integrity": 0.14, "silence": 0.12, "low_light": 0.10},
		"ring_tension": [0.0, 0.45, 1.0],
		"low_oxygen_threshold": 35.0,
		"low_integrity_threshold": 40.0,
		"silence_threshold_sec": 40.0,
		"first_deep_grace_sec": 90.0,
		"ring_cooldown_scale": [0.0, 1.6, 1.0],
		"cooldown_sec_min": 25.0,
		"cooldown_sec_max": 60.0,
		"real_trigger_chance": 0.30,
		"real_trigger_lure_radius": 24.0,
		"spawn_enemy_chance": 0.5,
		"spawn_enemy_min_ring": 1,
		"min_trigger_tension": 0.12,
		"combat_lockout_radius": 12.0,
		"point_distance_min": 8.0,
		"point_distance_max": 14.0,
		"point_tries": 26,
		"events": {},
	}


# ─── Оценка напряжения ────────────────────────────────────────
func evaluate_tension() -> float:
	var cfg: Dictionary = config()
	var w: Dictionary = cfg.get("tension_weights", {})
	var player := _player_node()
	if player == null:
		return 0.0

	var ring: int = BiomeConfig.get_ring_index(player.global_position.x, player.global_position.z)
	var ring_steps: Array = cfg.get("ring_tension", [0.0, 0.45, 1.0])
	var ring_t: float = float(ring_steps[clampi(ring, 0, ring_steps.size() - 1)])

	var surv := player.get("survival") as SuitSurvivalComponent
	var oxygen_t: float = 0.0
	var integrity_t: float = 0.0
	var dark_t: float = 0.0
	if surv != null:
		var o2_thr: float = maxf(1.0, float(cfg.get("low_oxygen_threshold", 35.0)))
		oxygen_t = clampf(1.0 - surv.oxygen / o2_thr, 0.0, 1.0)
		var int_thr: float = maxf(1.0, float(cfg.get("low_integrity_threshold", 40.0)))
		integrity_t = clampf(1.0 - surv.integrity / int_thr, 0.0, 1.0)

	var flashlight_on: bool = bool(player.get("is_flashlight_on")) if "is_flashlight_on" in player else false
	var lit: bool = flashlight_on and (surv == null or surv.battery > 0.0)
	if player.has_method("get_light_exposure"):
		lit = float(player.call("get_light_exposure", player.global_position)) > 0.0
	var flare_lit: bool = _near_flare(player.global_position, 10.0)
	if not lit and not flare_lit:
		dark_t = 1.0
	elif not lit:
		dark_t = 0.5
	else:
		dark_t = 0.0
	var low_light_t: float = 0.0 if flare_lit else 0.6

	var silence_thr: float = maxf(1.0, float(cfg.get("silence_threshold_sec", 40.0)))
	var silence_t: float = clampf(silence_elapsed / silence_thr, 0.0, 1.0)

	var total: float = ring_t * float(w.get("ring", 0.30)) \
		+ dark_t * float(w.get("darkness", 0.18)) \
		+ oxygen_t * float(w.get("low_oxygen", 0.16)) \
		+ integrity_t * float(w.get("low_integrity", 0.14)) \
		+ silence_t * float(w.get("silence", 0.12)) \
		+ low_light_t * float(w.get("low_light", 0.10))
	# Нормируем сумму весов: в дальнем кольце при полной тьме и низком O2 напряжение
	# должно упираться в 1.0, а не плавать в зависимости от набора факторов.
	var weight_sum: float = 0.0
	for k in w.keys():
		weight_sum += maxf(0.0, float(w[k]))
	if weight_sum > 0.001:
		total = total / weight_sum
	tension = clampf(total, 0.0, 1.0)
	return tension


# ─── Тик режиссёра ───────────────────────────────────────────
func _process(delta: float) -> void:
	if not enabled:
		return
	if _player_node() == null:
		return
	if _ring_of_player() >= 2:
		deep_elapsed += delta
	silence_elapsed += delta
	cooldown_left = maxf(cooldown_left - delta, 0.0)
	evaluate_tension()
	if cooldown_left > 0.0:
		return
	if not can_fire_now():
		# В ближнем кольце/бою таймер не копим: выстрелит сразу, как только можно.
		cooldown_left = maxf(cooldown_left, 1.0 if _ring_of_player() == 0 else 2.5)
		return
	cooldown_left = next_cooldown()
	fire_event(null)


func _ring_of_player() -> int:
	var player := _player_node()
	if player == null:
		return 0
	return BiomeConfig.get_ring_index(player.global_position.x, player.global_position.z)


func _grace_active() -> bool:
	var cfg: Dictionary = config()
	if _ring_of_player() < 2:
		return false
	return deep_elapsed < float(cfg.get("first_deep_grace_sec", 90.0))


func in_combat() -> bool:
	var player := _player_node()
	if player == null:
		return false
	var cfg: Dictionary = config()
	var radius: float = float(cfg.get("combat_lockout_radius", 12.0))
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or tree.root == null:
		return false
	for n in tree.root.get_tree().get_nodes_in_group("enemies"):
		var e := n as EnemyBase
		if e == null or not is_instance_valid(e) or e.is_dead():
			continue
		if e.state != EnemyBase.State.CHASE and e.state != EnemyBase.State.ATTACK:
			continue
		if e.global_position.distance_to(player.global_position) <= radius:
			return true
	return false


# Может ли режиссёр стрелять прямо сейчас (кольцо, грейс, бой, минимальное напряжение).
func can_fire_now() -> bool:
	var cfg: Dictionary = config()
	var ring: int = _ring_of_player()
	if ring <= 0:
		return false
	var scales: Array = cfg.get("ring_cooldown_scale", [0.0, 1.6, 1.0])
	if ring < scales.size() and float(scales[ring]) <= 0.0:
		return false
	if _grace_active():
		return false
	if in_combat():
		return false
	if evaluate_tension() < float(cfg.get("min_trigger_tension", 0.12)):
		return false
	return true


# Глобальный кулдаун 25..60 с, интерполируется по напряжению и масштабу кольца.
func next_cooldown() -> float:
	var cfg: Dictionary = config()
	var lo: float = float(cfg.get("cooldown_sec_min", 25.0))
	var hi: float = maxf(lo, float(cfg.get("cooldown_sec_max", 60.0)))
	var base: float = lerpf(hi, lo, clampf(evaluate_tension(), 0.0, 1.0))
	var ring: int = _ring_of_player()
	var scales: Array = cfg.get("ring_cooldown_scale", [0.0, 1.6, 1.0])
	var scale: float = float(scales[clampi(ring, 0, scales.size() - 1)])
	if scale <= 0.0:
		return hi
	return clampf(base * scale, 1.0, hi * 2.0)


# Публичный вход (тесты и ручной вызов): проиграть событие. event_id = null -> случайное.
func fire_event(event_id: Variant = null) -> String:
	var player := _player_node()
	if player == null:
		return ""
	var cfg: Dictionary = config()
	var events: Dictionary = cfg.get("events", {})
	if events.is_empty():
		return ""
	if event_id == null and events.has(DistantLamp.EVENT_ID) \
			and not _can_select_lamp(player as PlayerController, events[DistantLamp.EVENT_ID]):
		events = events.duplicate()
		events.erase(DistantLamp.EVENT_ID)
	var id: String = str(event_id) if event_id != null else _pick_event(events)
	if not events.has(id):
		return ""
	var spec: Dictionary = events.get(id, {})
	match String(spec.get("type", "audio")):
		"distant_lamp":
			return _fire_distant_lamp(player as PlayerController, spec, int(cfg.get("point_tries", 26)))
		"audio":
			pass
		_:
			return ""
	var point_cfg: Dictionary = cfg.duplicate()
	if not _visited_events.has(id):
		var distance_mult: float = clampf(float(spec.get("first_visit_distance_mult", 1.0)), 0.25, 1.0)
		point_cfg["point_distance_min"] = float(cfg.get("point_distance_min", 8.0)) * distance_mult
		point_cfg["point_distance_max"] = float(cfg.get("point_distance_max", 14.0)) * distance_mult
	var pos: Vector3 = _pick_phantom_point(player.global_position, point_cfg)
	var sm := SoundManager.instance
	if sm != null:
		if id == "phantom_silence_sting":
			# Стингер-«провал» звучит сам, и сразу после него гасим фон на duck_sec,
			# чтобы тишина читалась как событие, а не как пропавший звук.
			sm.duck_ambient(float(spec.get("duck_sec", 3.0)), -18.0)
			sm.play_3d_ex(id, pos, {
				"bus": str(spec.get("bus", SoundManager.BUS_DREAD)),
				"max_distance": 40.0,
				"unit_size": 9.0,
				"volume_db": float(spec.get("volume_db", -7.0)),
				"priority": SoundManager.PRIO_PHANTOM,
				"cooldown_ms": 350,
			})
		else:
			var bonus: float = float(spec.get("first_visit_bonus_db", 0.0))
			var vol: float = float(spec.get("volume_db", -7.0)) + (bonus if not _visited_events.has(id) else 0.0)
			sm.play_3d_ex(id, pos, {
				"bus": str(spec.get("bus", SoundManager.BUS_DREAD)),
				"max_distance": 40.0,
				"unit_size": 9.0,
				"volume_db": vol,
				"priority": SoundManager.PRIO_PHANTOM,
				"cooldown_ms": 350,
			})
	_record_event(id, pos)

	# «Реальная вспышка»: фантом иногда приманивает настоящего моба в эту точку.
	# Only authority may affect AI or spawn world entities; client phantom audio stays local.
	if NetUtil.is_authority() and rng.randf() < float(cfg.get("real_trigger_chance", 0.3)):
		if not lure_idle_enemy(pos, cfg):
			_maybe_spawn(pos, cfg)
		real_triggers += 1
	return id


func _can_select_lamp(player: PlayerController, spec: Dictionary) -> bool:
	return DisplayServer.get_name() != "headless" and is_instance_valid(world_manager) \
		and world_manager.current_level == int(spec["level"]) and _ring_of_player() == 2 \
		and is_instance_valid(player) and not player.is_dead and player.survival != null \
		and player.survival.oxygen >= player.survival.max_oxygen * float(spec["min_oxygen_fraction"]) \
		and not is_instance_valid(_distant_lamp)


func _fire_distant_lamp(player: PlayerController, spec: Dictionary, tries: int) -> String:
	if not _can_select_lamp(player, spec) or not can_fire_now():
		return ""
	var pos := DistantLamp.find_position(world_manager, player, spec, rng, tries)
	if not pos.is_finite():
		return ""
	_distant_lamp = DistantLamp.new(float(spec["duration_sec"]))
	add_child(_distant_lamp)
	_distant_lamp.global_position = pos
	_record_event(DistantLamp.EVENT_ID, pos)
	return DistantLamp.EVENT_ID


func _record_event(id: String, pos: Vector3) -> void:
	_visited_events[id] = true
	events_fired += 1
	last_event_id = id
	last_event_pos = pos
	silence_elapsed = 0.0


# Ищет ближайшего живого IDLE-врага в радиусе real_trigger_lure_radius и посылает
# ему шум в точку фантома (его собственный hearing переведёт моба в INVESTIGATE).
func lure_idle_enemy(pos: Vector3, cfg: Dictionary) -> bool:
	var radius: float = float(cfg.get("real_trigger_lure_radius", 24.0))
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or tree.root == null:
		return false
	var best: EnemyBase = null
	var best_d: float = radius * radius
	for n in tree.root.get_tree().get_nodes_in_group("enemies"):
		var e := n as EnemyBase
		if e == null or not is_instance_valid(e) or e.is_dead():
			continue
		if e.state != EnemyBase.State.IDLE:
			continue
		var d: float = e.global_position.distance_squared_to(pos)
		if d <= best_d:
			best_d = d
			best = e
	if best == null:
		return false
	best.host_noise_ping(pos)
	return true


func _maybe_spawn(pos: Vector3, cfg: Dictionary) -> void:
	if world_manager == null or not is_instance_valid(world_manager):
		return
	var ring: int = _ring_of_player()
	if ring < int(cfg.get("spawn_enemy_min_ring", 1)):
		return
	if rng.randf() > float(cfg.get("spawn_enemy_chance", 0.5)):
		return
	if not world_manager.is_cell_walkable_cached(roundi(pos.x), roundi(pos.z)):
		return
	var enemy: EnemyBase = world_manager.spawn_enemy_at(pos, "", "cave_mite")
	if enemy != null:
		spawned_enemies += 1
		world_manager._publish_enemy_spawn(enemy)


func _pick_event(events: Dictionary) -> String:
	var total: float = 0.0
	for k in events.keys():
		var ev: Dictionary = events[k]
		total += maxf(0.0, float(ev.get("weight", 0.0)))
	if total <= 0.0:
		return ""
	var roll: float = rng.randf() * total
	for k in events.keys():
		var ev: Dictionary = events[k]
		roll -= maxf(0.0, float(ev.get("weight", 0.0)))
		if roll <= 0.0:
			return str(k)
	return str(events.keys()[0])


# Случайная проходимая клетка без LOS на дистанции 8..14 м от игрока.
func _pick_phantom_point(from: Vector3, cfg: Dictionary) -> Vector3:
	var dmin: float = float(cfg.get("point_distance_min", 8.0))
	var dmax: float = float(cfg.get("point_distance_max", 14.0))
	var tries: int = maxi(4, int(cfg.get("point_tries", 26)))
	var fallback: Vector3 = from + Vector3(0.0, 0.0, -dmin)
	for _i in range(tries):
		var ang: float = rng.randf() * TAU
		var dist: float = rng.randf_range(dmin, dmax)
		var cand := Vector3(from.x + cos(ang) * dist, 0.0, from.z + sin(ang) * dist)
		cand.y = from.y
		if world_manager != null and is_instance_valid(world_manager):
			if not world_manager.is_cell_walkable_cached(roundi(cand.x), roundi(cand.z)):
				continue
			if world_manager.has_grid_los(from, cand):
				continue
		return cand
	return fallback


func _near_flare(pos: Vector3, radius: float) -> bool:
	if world_manager == null or not is_instance_valid(world_manager):
		return false
	for f in world_manager.active_flares:
		if not is_instance_valid(f):
			continue
		if (f as Node3D).global_position.distance_to(pos) <= radius:
			return true
	return false


# В кооперативе первым в группе player может оказаться аватар напарника.
# Группу оставляем как запасной источник для сцен без зарегистрированного игрока.
func _player_node() -> Node3D:
	var local := NetUtil.local_player()
	if is_instance_valid(local):
		return local
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or tree.root == null:
		return null
	for n in tree.root.get_tree().get_nodes_in_group("player"):
		var n3 := n as Node3D
		if n3 != null and is_instance_valid(n3):
			return n3
	return null


func _player() -> PlayerController:
	return _player_node() as PlayerController
