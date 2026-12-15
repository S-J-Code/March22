class_name EnemyVoiceComponent extends EnemyComponent
# Голос монстра: таймеры idle/move-звуков и реакции на фазы боя.
#
# Тикается ТОЛЬКО из EnemyAudioScheduler (WorldManager._process), поэтому работает
# и у врагов, спрятанных FogVisibility (visible = false, set_process(false)).
# Проверка LOS — по таймеру 0.35 с через world_manager.has_grid_los():
#   без LOS -> шина OccludedSFX (+ unseen_bonus: короче интервал, выше шанс);
#   с LOS   -> шина Voice, звук резко «открывается»; в луче фонарика — тише.

const LOS_INTERVAL: float = 0.35

var idle_sound: String = ""
var idle_alternate: String = ""
var alert_alternate: String = ""
var move_sound: String = ""
var alert_sound: String = ""
var windup_sound: String = ""
var pain_sound: String = ""
var death_sound: String = ""
var silence_before_attack: float = 0.3

var next_voice_in: float = 0.0
var last_voice_reason: String = ""
var voice_triggers: int = 0
var last_used_bus: String = ""
var has_los: bool = false
var config_loaded: bool = false

var _los_cd: float = 0.0
var _move_accum: float = 0.0
var _last_pos: Vector3 = Vector3.ZERO
var _has_last_pos: bool = false


func _init() -> void:
	next_voice_in = randf_range(1.5, 5.0)


func setup(h: EnemyBase) -> void:
	host = h
	_load_config()
	next_voice_in = randf_range(1.5, 5.0)
	if h != null:
		_last_pos = h.global_position
		_has_last_pos = true
	var sched := _scheduler()
	if sched != null:
		sched.register(self)


func _scheduler() -> EnemyAudioScheduler:
	if host == null:
		return null
	var wm: WorldManager = host.world_manager
	if wm == null or not is_instance_valid(wm):
		return null
	return wm.enemy_audio_scheduler


func _load_config() -> void:
	if config_loaded or host == null:
		return
	config_loaded = true
	var db: Variant = EnemyBase._db()
	if db == null or host.enemy_id.is_empty():
		return
	var d: Dictionary = db.get_enemy_def(host.enemy_id)
	var ad: Variant = d.get("audio", {})
	if not (ad is Dictionary) or (ad as Dictionary).is_empty():
		return
	var a: Dictionary = ad
	idle_sound = str(a.get("idle", idle_sound))
	idle_alternate = str(a.get("idle_alternate", ""))
	alert_alternate = str(a.get("alert_alternate", ""))
	move_sound = str(a.get("move", move_sound))
	alert_sound = str(a.get("alert", alert_sound))
	windup_sound = str(a.get("attack_windup", windup_sound))
	pain_sound = str(a.get("pain", pain_sound))
	death_sound = str(a.get("death", death_sound))
	silence_before_attack = float(a.get("silence_before_attack", silence_before_attack))


# Тик из EnemyAudioScheduler. Возвращает true, если в этом кадре проигран звук.
func tick(delta: float, allow_sound: bool = true) -> bool:
	if host == null or not is_instance_valid(host) or host.is_dead():
		return false

	if host.state == EnemyBase.State.DEAD:
		return false

	var pos_now: Vector3 = host.global_position
	var moved: float = 0.0

	if _has_last_pos:
		moved = Vector2(
			pos_now.x - _last_pos.x,
			pos_now.z - _last_pos.z
		).length()

	_last_pos = pos_now
	_has_last_pos = true

	# Реальное движение, а не телепортация или дрожание координат.
	var is_moving: bool = moved > 0.02

	_los_cd -= delta

	if _los_cd <= 0.0:
		_los_cd = LOS_INTERVAL
		_refresh_los()

	var sm := SoundManager.instance

	if sm == null:
		return false

	var st: int = int(host.state)

	# Звуки движения во время преследования и расследования шума.
	if st == EnemyBase.State.CHASE \
			or st == EnemyBase.State.INVESTIGATE:

		if not has_los and move_sound != "":
			if not is_moving:
				_move_accum = 0.0
				return false

			_move_accum += delta

			var speed: float = maxf(host.get_move_speed(), 0.1)
			var interval: float = clampf(1.6 / speed, 0.22, 1.2)

			if _move_accum >= interval:
				_move_accum = 0.0
				
				if not allow_sound:
					return false
				
				if _play(move_sound, SoundManager.PRIO_MOVE):
					last_voice_reason = "move"
					return true

		return false

	# В спокойных состояниях не допускаем сохранения таймера
	# звуков движения.
	_move_accum = 0.0

	if st == EnemyBase.State.IDLE \
			or st == EnemyBase.State.RETURN:

		next_voice_in -= delta

		if next_voice_in > 0.0:
			return false

		var unseen: float = 1.6 if not has_los else 1.0

		next_voice_in = randf_range(5.0, 12.0) * unseen

		if idle_sound == "":
			return false

		if not has_los and randf() > 0.85:
			return false
		if not allow_sound:
			return false
		var chosen: String = idle_alternate if not idle_alternate.is_empty() and randf() < 0.20 else idle_sound
		if _play(chosen, SoundManager.PRIO_IDLE):
			last_voice_reason = "idle"
			return true

	return false


# Одиночные реакции на фазы боя (вызываются из EnemyBase).
func on_alert() -> void:
	if alert_sound != "":
		var chosen: String = alert_alternate if not alert_alternate.is_empty() and randf() < 0.35 else alert_sound
		_play(chosen, SoundManager.PRIO_ATTACK)
		last_voice_reason = "alert"


func on_pain() -> void:
	if pain_sound != "":
		_play(pain_sound, SoundManager.PRIO_ATTACK)
		last_voice_reason = "pain"


func on_windup() -> void:
	# Тишина перед атакой: обрыв голоса + приглушение Ambient.
	if silence_before_attack > 0.0:
		var sm := SoundManager.instance
		if sm != null:
			sm.duck_ambient(silence_before_attack + 0.2)
	if windup_sound != "":
		_play(windup_sound, SoundManager.PRIO_ATTACK)
		last_voice_reason = "windup"


# Обрыв голоса перед прыжком (LeapAttackComponent): короткая тишина вместо рыка.
func cut_voice() -> void:
	next_voice_in = randf_range(2.5, 5.0)
	_move_accum = 0.0
	last_voice_reason = "silenced"


func on_death() -> void:
	if death_sound != "":
		_play(death_sound, SoundManager.PRIO_DEATH)
		last_voice_reason = "death"


func get_audio_bus() -> String:
	return SoundManager.BUS_VOICE if has_los else SoundManager.BUS_OCCLUDED


func _refresh_los() -> void:
	if host == null:
		return
	var wm: WorldManager = host.world_manager
	var listener := _listener()
	if wm == null or listener == null:
		has_los = false
		return
	has_los = bool(wm.has_grid_los(host.global_position, listener.global_position))


func _listener() -> Node3D:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or tree.root == null:
		return null
	for n in tree.root.get_tree().get_nodes_in_group("player"):
		var n3 := n as Node3D
		if n3 != null and is_instance_valid(n3):
			return n3
	return null


func _play(sound_id: String, priority: int) -> bool:
	var sm := SoundManager.instance
	if sm == null or sound_id.is_empty() or not sm.has_sound(sound_id):
		return false
	var bus: String = get_audio_bus()
	var vol: float = -4.0
	if bus == SoundManager.BUS_OCCLUDED:
		vol = -10.0
	var pos: Vector3 = host.global_position + Vector3(0.0, host.center_offset, 0.0)
	var player := sm.play_3d_ex(sound_id, pos, {
		"bus": bus,
		"max_distance": 30.0 if bus == SoundManager.BUS_VOICE else 34.0,
		"unit_size": 7.0,
		"volume_db": vol,
		"priority": priority,
		"pitch_jitter": 0.06,
	})
	if player == null:
		return false
	voice_triggers += 1
	last_used_bus = bus
	return true
