class_name EnemyBase extends CharacterBody3D
# Хост врага: владеет компонентами и общей state-машиной
#   IDLE -> CHASE -> ATTACK -> CHASE ... ; CHASE -> FLEE -> CHASE ;
#   CHASE/FLEE -> RETURN -> IDLE ; любое -> DEAD.
# Параметры и лут подтягиваются из GameDB (res://data/enemies.json).

signal died(spawn_key: String)
signal state_changed(old_state: int, new_state: int)
signal loot_changed()

enum State { IDLE, CHASE, ATTACK, FLEE, RETURN, INVESTIGATE, DEAD }
enum IdleAction { STAND, LOOK, WALK }

const NpcTrace = preload("res://scripts/world/mine_s0_trace.gd")
const LOOT_SLOT_COUNT: int = 8

@export var enemy_id: String = ""
@export var corpse_display_name: String = "Труп существа"
@export var match_player_speed: bool = true
@export var move_speed_factor: float = 1.0
@export var base_move_speed: float = 3.5
@export var direct_chase_range: float = 7.0
@export var hit_knockback: float = 3.0
@export var center_offset: float = 0.35
@export var spawn_height: float = 0.1
@export var xp_reward: int = 25
var mine_ring_multiplier := 1.0
var is_debug_spawn: bool = false
@export var death_sound_id: String = ""

@export var leash_range: float = 22.0
@export var return_speed_factor: float = 1.15
@export var return_arrive_dist: float = 1.6
@export var wander_enabled: bool = true
@export var wander_radius: float = 4.5
@export var wander_speed_factor: float = 0.35
@export var idle_pause_min: float = 1.8
@export var idle_pause_max: float = 4.8
@export var idle_turn_speed: float = 2.6
@export var investigate_arrive_dist: float = 1.5

# Боевое маневрирование в ближнем бою
@export var cooldown_strafe_speed_factor: float = 0.50   # доля скорости при стрейфе на кулдауне
@export var cooldown_preferred_dist_mult: float = 1.05   # желаемая дистанция в долях attack_range
@export var windup_lunge_speed_factor: float = 0.25      # дошагивание к игроку во время замаха

var world_manager: WorldManager
# Host-issued identity for network replication; zero means this node is not replicated.
var net_id: int = 0
var last_attacker_peer_id: int = 1
var network_death_broadcasted: bool = false
var is_network_puppet: bool = false
var visual_warmup_only: bool = false
var _network_snapshot_buffer := preload("res://scripts/networking/net_motion_buffer.gd").new()
var _network_attack_winding_up: bool = false
var spawn_key: String = ""
var home_position: Vector3 = Vector3.ZERO
var _home_set: bool = false
var state: State = State.IDLE
var visual: Node3D
var loot_slots: Array[Dictionary] = []

var health: HealthComponent
var entity_possessed: bool = false
var _entity_shell: MeshInstance3D
var _entity_base_health: float = 0.0
var _entity_base_windup: float = -1.0
var movement: MovementComponent
var perception: PerceptionComponent
var attack: AttackComponent
var light_fear: LightFearComponent

var hearing: HearingComponent
var voice: EnemyVoiceComponent

var _model: Node3D
var _fx_tween: Tween
var _hit_tween: Tween
var _flee_left: float = 0.0
var _burn_left: float = 0.0
var _burn_dps: float = 0.0
var _burn_tick: float = 0.0
# Расчленение: данные последнего удара (для ветки MELEE в _on_died)
var _last_damage_type: int = HealthComponent.DamageType.GENERIC
var _last_hit_mark_ms: int = -1000
var _last_hit_dir: Vector3 = Vector3.ZERO
var _last_hit_pos: Vector3 = Vector3.ZERO
var _last_hit_crit: bool = false
var is_dismembered: bool = false
const BURN_TICK_INTERVAL: float = 0.5

var _idle_action: IdleAction = IdleAction.STAND
var _idle_timer: float = 0.0
var _idle_look_yaw: float = 0.0
var _idle_target: Vector3 = Vector3.ZERO

var _return_stuck_timer: float = 0.0
var _return_best_dist: float = INF

var _strafe_dir: float = 1.0
var _strafe_switch_cd: float = 0.0


static func _db() -> Variant:
	var loop := Engine.get_main_loop()
	if loop is SceneTree and (loop as SceneTree).root != null:
		return (loop as SceneTree).root.get_node_or_null("GameDB")
	return null


# ═══════════════════════════════════════════════════════════════
#  Переопределяется в наследниках
# ═══════════════════════════════════════════════════════════════
func _build_collision() -> void:
	_add_capsule_collision(0.3, 0.7, 0.35)


func _build_model(_root: Node3D) -> void:
	pass


func _create_components() -> void:
	push_error("%s: _create_components() не переопределён" % name)


func get_loot_table() -> Array[Dictionary]:
	return []


func _drop_loot() -> void:
	_generate_corpse_loot()


func _play_windup_fx(duration: float) -> Tween:
	var tw := _new_fx_tween().set_parallel(true)
	tw.tween_property(_model, "position:z", 0.18, duration)
	return tw


func _play_strike_fx(_hit: bool) -> void:
	var tw := _new_fx_tween()
	tw.tween_property(_model, "position:z", -0.35, 0.06)
	tw.tween_property(_model, "position:z", 0.0, 0.2)


func _play_cancel_fx() -> void:
	var tw := _new_fx_tween()
	tw.tween_property(_model, "position:z", 0.0, 0.1)


func _play_hit_fx() -> void:
	if _hit_tween and _hit_tween.is_valid():
		_hit_tween.kill()
	_hit_tween = create_tween()
	_hit_tween.tween_property(_model, "scale", Vector3.ONE * 1.18, 0.04)
	_hit_tween.tween_property(_model, "scale", Vector3.ONE, 0.12)


func _get_corpse_floor_y(pos: Vector3) -> float:
	if world_manager != null and world_manager.has_method("get_floor_height_at"):
		return float(world_manager.call("get_floor_height_at", pos)) + 0.18
	return 0.18


func _play_death_fx() -> void:
	if _hit_tween and _hit_tween.is_valid():
		_hit_tween.kill()
	var tw := _new_fx_tween().set_parallel(true)
	tw.tween_property(self, "rotation:z", deg_to_rad(88.0), 0.35).set_trans(Tween.TRANS_BOUNCE)
	tw.tween_property(self, "global_position:y", _get_corpse_floor_y(global_position), 0.35)


# ═══════════════════════════════════════════════════════════════
#  Сборка + применение настроек из GameDB
# ═══════════════════════════════════════════════════════════════
func _ready() -> void:
	if visual_warmup_only:
		collision_layer = 0
		collision_mask = 0
		_create_visual_root()
		_build_model(_model)
		return
	collision_layer = 16
	collision_mask = 3
	add_to_group("enemies")
	var fog := get_tree().get_first_node_in_group("mine_visibility_controller")
	if fog != null:
		fog.call("hide_until_cull", self)

	_create_visual_root()
	visual.rotation.y = randf() * TAU

	if not _home_set:
		home_position = global_position
		_home_set = true

	_idle_action = IdleAction.STAND
	_idle_timer = randf_range(0.6, idle_pause_max)
	_idle_look_yaw = visual.rotation.y

	_strafe_dir = 1.0 if randf() < 0.5 else -1.0
	_strafe_switch_cd = randf_range(0.0, 1.0)

	_build_collision()
	var model_started: int = NpcTrace.start()
	_build_model(_model)
	if model_started >= 0:
		NpcTrace.span(&"npc_model", model_started, {"species": enemy_id, "id": net_id, "key": spawn_key})
	_create_components()

	if health == null or movement == null or perception == null:
		push_error("%s: нужны компоненты health, movement и perception" % name)
		set_physics_process(false)
		return

	_apply_db_config()
	health.max_health *= mine_ring_multiplier
	health.health = health.max_health
	if attack is MeleeAttackComponent:
		var melee := attack as MeleeAttackComponent
		melee.integrity_damage *= mine_ring_multiplier
		melee.breach_chance = clampf(melee.breach_chance * mine_ring_multiplier, 0.0, 1.0)
	_wire_components()
	_attach_audio_components()


func _create_visual_root() -> void:
	visual = Node3D.new()
	visual.name = "Visual"
	add_child(visual)
	_model = Node3D.new()
	_model.name = "Model"
	visual.add_child(_model)


func _apply_db_config() -> void:
	if enemy_id.is_empty():
		return
	var db: Variant = _db()
	if db == null:
		return
	var d: Dictionary = db.get_enemy_def(enemy_id)
	if d.is_empty():
		return
	# Select balance at the original spawn point, before applying the global ring multiplier.
	if world_manager != null:
		var by_level: Dictionary = d.get("level_ring_overrides", {})
		var by_ring: Dictionary = by_level.get(str(world_manager.current_level), {})
		var ring := BiomeConfig.get_ring_index(home_position.x, home_position.z)
		var overrides: Dictionary = by_ring.get(str(ring), {})
		if not overrides.is_empty():
			d = d.merged(overrides, true)

	corpse_display_name = db.get_enemy_display_name(enemy_id)
	xp_reward = int(d.get("xp_reward", xp_reward))
	move_speed_factor = float(d.get("move_speed_factor", move_speed_factor))
	base_move_speed = float(d.get("base_move_speed", base_move_speed))
	direct_chase_range = float(d.get("direct_chase_range", direct_chase_range))
	hit_knockback = float(d.get("hit_knockback", hit_knockback))
	leash_range = float(d.get("leash_range", leash_range))
	wander_radius = float(d.get("wander_radius", wander_radius))
	wander_speed_factor = float(d.get("wander_speed_factor", wander_speed_factor))
	if d.has("death_sound_id"):
		death_sound_id = str(d["death_sound_id"])

	if health:
		health.max_health = float(d.get("max_health", health.max_health))
		health.health = health.max_health
	if perception:
		perception.aggro_range = float(d.get("aggro_range", perception.aggro_range))
		perception.lose_range = float(d.get("lose_range", perception.lose_range))
		perception.close_sense_range = float(d.get("close_sense_range", perception.close_sense_range))
	if attack is MeleeAttackComponent:
		var m := attack as MeleeAttackComponent
		m.attack_range = float(d.get("attack_range", m.attack_range))
		m.cooldown = float(d.get("attack_cooldown", m.cooldown))
		m.windup_time = float(d.get("windup_time", m.windup_time))
		m.integrity_damage = float(d.get("integrity_damage", m.integrity_damage))
		m.breach_chance = float(d.get("breach_chance", m.breach_chance))
		m.knockback_force = float(d.get("knockback_force", m.knockback_force))
	if light_fear:
		if not bool(d.get("light_fear_enabled", true)):
			light_fear.fear_chance = 0.0
		else:
			light_fear.fear_chance = float(d.get("fear_chance", light_fear.fear_chance))
			light_fear.flee_time = float(d.get("flee_time", light_fear.flee_time))
			light_fear.brave_time = float(d.get("brave_time", light_fear.brave_time))
	_apply_species_db_config(d)


func _apply_species_db_config(_config: Dictionary) -> void:
	pass


func set_home_position(pos: Vector3) -> void:
	home_position = pos
	_home_set = true


func _add_component(comp: Node, node_name: String) -> void:
	comp.name = node_name
	add_child(comp)
	if comp is EnemyComponent:
		(comp as EnemyComponent).setup(self)


func _add_capsule_collision(radius: float, height: float, y: float) -> void:
	var col := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = radius
	cap.height = height
	col.shape = cap
	col.position = Vector3(0.0, y, 0.0)
	add_child(col)


func _wire_components() -> void:
	health.damaged.connect(_on_damaged)
	health.died.connect(_on_died)
	if attack:
		attack.windup_started.connect(_play_windup_fx)
		attack.strike_performed.connect(_play_strike_fx)
		attack.cancelled.connect(_play_cancel_fx)
		attack.cancelled.connect(_on_attack_finished)
		attack.finished.connect(_on_attack_finished)
	if light_fear:
		light_fear.scared.connect(_on_scared)


# Слух и голос добавляются всем врагам автоматически (параметры из enemies.json).
func _attach_audio_components() -> void:
	if hearing == null:
		hearing = HearingComponent.new()
		_add_component(hearing, "Hearing")
	if voice == null:
		voice = EnemyVoiceComponent.new()
		_add_component(voice, "Voice")
	if attack != null and not attack.windup_started.is_connected(_on_windup_audio):
		attack.windup_started.connect(_on_windup_audio)


func _on_windup_audio(_duration: float) -> void:
	if voice != null and is_instance_valid(voice):
		voice.on_windup()


# Клиентская реплика: отключает игровую логику и столкновения, сохраняя
# кадровую анимацию конкретного вида врага.
func set_network_puppet(enabled: bool) -> void:
	is_network_puppet = enabled
	if not enabled:
		return
	# Keep the root capsule queryable on clients (layer 16) for laser targeting.
	# No local physical response: puppet mask stays zero and components remain disabled.
	collision_layer = 16
	collision_mask = 0
	if health != null:
		health.invulnerable = true
	if hearing != null and is_instance_valid(hearing):
		hearing.remove_from_group(NoiseBus.GROUP)
	for child in get_children():
		if child is EnemyComponent:
			_set_puppet_component_disabled(child)
	_disable_puppet_collisions(self)
	# The root capsule is a query-only hit target for client-side aiming.
	for child in get_children():
		if child is CollisionShape3D:
			(child as CollisionShape3D).set_deferred("disabled", false)


func _set_puppet_component_disabled(node: Node) -> void:
	node.set_process(false)
	node.set_physics_process(false)
	for child in node.get_children():
		_set_puppet_component_disabled(child)


func _disable_puppet_collisions(node: Node) -> void:
	if node is CollisionShape3D:
		(node as CollisionShape3D).set_deferred("disabled", true)
	elif node is CollisionPolygon3D:
		(node as CollisionPolygon3D).set_deferred("disabled", true)
	elif node is Area3D:
		(node as Area3D).monitoring = false
		(node as Area3D).monitorable = false
	for child in node.get_children():
		_disable_puppet_collisions(child)


# Принимает только авторитетный transform/animation state. Самостоятельно
# рассчитывать движение, perception, cooldown или урон эта копия не может.
func receive_network_snapshot(record: Dictionary) -> void:
	if not is_network_puppet or state == State.DEAD:
		return
	set_entity_possessed(bool(record.get("entity_possessed", false)), false)
	var position_raw: Variant = record.get("position", null)
	var velocity_raw: Variant = record.get("velocity", null)
	if not (position_raw is Vector3) or not (velocity_raw is Vector3):
		return
	var snapshot_position: Vector3 = position_raw
	var snapshot_velocity: Vector3 = velocity_raw
	var yaw: float = float(record.get("yaw", 0.0))
	if not is_finite(snapshot_position.x) or not is_finite(snapshot_position.y) or not is_finite(snapshot_position.z):
		return
	if not is_finite(snapshot_velocity.x) or not is_finite(snapshot_velocity.y) or not is_finite(snapshot_velocity.z) or not is_finite(yaw):
		return
	var raw_state: int = int(record.get("state", State.IDLE))
	if raw_state < State.IDLE or raw_state >= State.DEAD:
		return
	if not _network_snapshot_buffer.push(int(record["stamp"]), Time.get_ticks_msec(),
			snapshot_position, yaw, snapshot_velocity):
		return
	var next_state: State = State.IDLE
	match raw_state:
		State.CHASE:
			next_state = State.CHASE
		State.ATTACK:
			next_state = State.ATTACK
		State.FLEE:
			next_state = State.FLEE
		State.RETURN:
			next_state = State.RETURN
		State.INVESTIGATE:
			next_state = State.INVESTIGATE
	if health != null:
		health.apply_network_state(float(record.get("health", health.health)),
			float(record.get("max_health", health.max_health)))
	var attack_winding: bool = bool(record.get("attack_winding_up", false))
	_apply_network_visual_state(next_state, attack_winding)


func _apply_network_visual_state(state_value: State, attack_winding: bool) -> void:
	if state_value == State.DEAD:
		# Смерть оформляется отдельным enemy_died событием в T-52.
		return
	if state != state_value:
		var old_state: State = state
		state = state_value
		state_changed.emit(old_state, state)
		_on_state_changed_fx(old_state, state)
		if voice != null and is_instance_valid(voice) \
				and (state == State.INVESTIGATE or (old_state == State.INVESTIGATE and state == State.CHASE)):
			voice.on_alert()
	if attack != null:
		attack.is_winding_up = attack_winding
	if attack_winding and not _network_attack_winding_up:
		_play_windup_fx(attack.windup_time if attack != null else 0.25)
		if voice != null and is_instance_valid(voice):
			voice.on_windup()
	elif not attack_winding and _network_attack_winding_up:
		_play_strike_fx(true)
	_network_attack_winding_up = attack_winding


func tick_network_interpolation() -> void:
	if not is_network_puppet or state == State.DEAD:
		return
	var pose: Dictionary = _network_snapshot_buffer.sample(Time.get_ticks_msec())
	if pose.is_empty():
		return
	global_position = pose["position"]
	velocity = pose["velocity"]
	if visual != null:
		visual.rotation.y = pose["yaw"]


# Внешний «пинг» (режиссёр страха приманивает моба в точку фантома).
func host_noise_ping(pos: Vector3) -> void:
	if hearing != null and is_instance_valid(hearing):
		hearing.on_noise_heard(pos, 0.85, "phantom_lure")


func _new_fx_tween() -> Tween:
	if _fx_tween and _fx_tween.is_valid():
		_fx_tween.kill()
	_fx_tween = create_tween()
	return _fx_tween


# ═══════════════════════════════════════════════════════════════
#  Публичный API
# ═══════════════════════════════════════════════════════════════
func take_damage(amount: float, dir: Vector3 = Vector3.ZERO, hit_pos: Vector3 = Vector3.ZERO,
		type: int = HealthComponent.DamageType.GENERIC, crit: bool = false) -> float:
	if is_network_puppet:
		return 0.0
	return health.take_damage(amount, dir, hit_pos, type, crit)


func take_laser_hit(amount: float, dir: Vector3, hit_pos: Vector3, crit: bool = false) -> void:
	if is_network_puppet:
		return
	health.take_damage(amount, dir, hit_pos, HealthComponent.DamageType.LASER, crit)


func apply_network_hit_feedback(amount: float, direction: Vector3, hit_position: Vector3,
		damage_type: int, crit: bool, current_health: float, max_health: float) -> void:
	if not is_network_puppet or state == State.DEAD:
		return
	if health != null:
		health.apply_network_state(current_health, max_health)
	_spawn_damage_number(amount, hit_position, damage_type, crit)
	if current_health > 0.0:
		_spawn_hit_mark(hit_position, damage_type, crit)
	_play_hit_fx()
	if voice != null and is_instance_valid(voice):
		voice.on_pain()


func apply_knockback(impulse: Vector3) -> void:
	if is_network_puppet:
		return
	movement.add_knockback(impulse)


func is_dead() -> bool:
	return state == State.DEAD


func get_move_speed() -> float:
	var s: float = base_move_speed
	if match_player_speed and perception.target != null and "move_speed" in perception.target:
		s = float(perception.target.get("move_speed"))
	return s * move_speed_factor


func has_los_between(from: Vector3, to: Vector3) -> bool:
	var q := PhysicsRayQueryParameters3D.create(from, to)
	q.collision_mask = 1
	return get_world_3d().direct_space_state.intersect_ray(q).is_empty()


func has_los_to(to: Vector3) -> bool:
	return has_los_between(global_position + Vector3(0.0, center_offset, 0.0), to)


func _dist_to_home() -> float:
	return Vector2(global_position.x - home_position.x, global_position.z - home_position.z).length()


# ═══════════════════════════════════════════════════════════════
#  Лут трупа (с приоритетом таблицы из GameDB)
# ═══════════════════════════════════════════════════════════════
func _get_db_loot_table() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var db: Variant = _db()
	if db == null or enemy_id.is_empty():
		return out
	var d: Dictionary = db.get_enemy_def(enemy_id)
	var raw_list: Variant = d.get("loot_table", [])
	if not (raw_list is Array):
		return out
	for entry in (raw_list as Array):
		if not (entry is Dictionary):
			continue
		var iid: String = str(entry.get("item_id", ""))
		var item: ItemData = db.make_item_data(iid)
		if item == null:
			continue
		out.append({
			"item": item,
			"min": int(entry.get("min", 1)),
			"max": int(entry.get("max", 1)),
			"chance": float(entry.get("chance", 1.0)),
		})
	return out


func _generate_corpse_loot() -> void:
	loot_slots.clear()
	for i in range(LOOT_SLOT_COUNT):
		loot_slots.append({ "item": null, "count": 0, "meta": {} })

	var drops: Array[Dictionary] = _get_db_loot_table()
	if drops.is_empty():
		drops = get_loot_table()
	var idx: int = 0
	for entry in drops:
		if idx >= LOOT_SLOT_COUNT:
			break
		if randf() <= float(entry.get("chance", 1.0)):
			var qty: int = randi_range(int(entry.get("min", 1)), int(entry.get("max", 1)))
			loot_slots[idx] = { "item": entry["item"], "count": qty, "meta": {} }
			idx += 1
	loot_changed.emit()


func get_loot_slot_count() -> int:
	return loot_slots.size()


func get_loot_slot(idx: int) -> Dictionary:
	if idx >= 0 and idx < loot_slots.size():
		return loot_slots[idx]
	return { "item": null, "count": 0, "meta": {} }


func set_loot_slot(idx: int, data: Dictionary) -> void:
	if idx >= 0 and idx < loot_slots.size():
		loot_slots[idx] = data
		loot_changed.emit()


func has_any_loot() -> bool:
	for s in loot_slots:
		if s.get("item") != null:
			return true
	return false


# ═══════════════════════════════════════════════════════════════
#  Состояния
# ═══════════════════════════════════════════════════════════════
func _physics_process(delta: float) -> void:
	if is_network_puppet or state == State.DEAD:
		return
	_tick_burn(delta)
	if state == State.DEAD:
		return

	# Шум (NoiseBus) раньше зрения: монстр может пойти на звук, никого не видя.
	var heard_noise: bool = _check_hearing()
	if heard_noise and (state == State.IDLE or state == State.RETURN):
		_set_state(State.INVESTIGATE)

	var has_target: bool = perception.update(delta)
	if not has_target:
		if state != State.IDLE and state != State.RETURN and state != State.INVESTIGATE:
			if _dist_to_home() > return_arrive_dist + 1.0:
				_set_state(State.RETURN)
			else:
				_set_state(State.IDLE)

	match state:
		State.IDLE:
			_state_idle(delta, has_target)
		State.CHASE:
			if not has_target:
				_enter_return_or_idle()
			else:
				_state_chase(delta)
		State.ATTACK:
			if not has_target:
				_enter_return_or_idle()
			else:
				_state_attack(delta)
		State.FLEE:
			if not has_target:
				_enter_return_or_idle()
			else:
				_state_flee(delta)
		State.RETURN:
			_state_return(delta, has_target)
		State.INVESTIGATE:
			_state_investigate(delta, has_target)


# true, если слух сработал прямо сейчас (новый шум перевёл моба в INVESTIGATE).
func _check_hearing() -> bool:
	if hearing == null or not is_instance_valid(hearing):
		return false
	return hearing.has_noise()


func apply_burn(duration: float, dps: float) -> void:
	if is_network_puppet or state == State.DEAD:
		return
	_burn_left = maxf(_burn_left, duration)
	_burn_dps = maxf(_burn_dps, dps)


func is_burning_body() -> bool:
	return _burn_left > 0.0


func _tick_burn(delta: float) -> void:
	if _burn_left <= 0.0:
		return
	_burn_left -= delta
	_burn_tick += delta
	if _burn_tick >= BURN_TICK_INTERVAL:
		_burn_tick -= BURN_TICK_INTERVAL
		take_damage(_burn_dps * BURN_TICK_INTERVAL, Vector3.ZERO, global_position, HealthComponent.DamageType.FIRE)
	if _burn_left <= 0.0:
		_burn_left = 0.0
		_burn_dps = 0.0
		_burn_tick = 0.0


func _set_state(new_state: State) -> void:
	if state == new_state or state == State.DEAD:
		return
	var old: State = state
	state = new_state
	# Флаг «нового шума» живёт ровно один переход: иначе моб зациклится в INVESTIGATE.
	if hearing != null and is_instance_valid(hearing) and new_state != State.INVESTIGATE:
		if new_state != State.IDLE and new_state != State.RETURN:
			hearing.clear()
	if new_state == State.INVESTIGATE and voice != null and is_instance_valid(voice):
		# Услышал и идёт проверять: негромкий рык на шине OccludedSFX (LOS нет по определению).
		voice.on_alert()
	if old == State.ATTACK and attack:
		attack.cancel()
	if new_state == State.CHASE or new_state == State.RETURN or new_state == State.IDLE:
		movement.clear_path()
	if new_state == State.RETURN:
		_return_stuck_timer = 0.0
		_return_best_dist = _dist_to_home()
	elif new_state == State.IDLE:
		_idle_action = IdleAction.STAND
		_idle_timer = randf_range(idle_pause_min, idle_pause_max)
	state_changed.emit(old, new_state)
	_on_state_changed_fx(old, new_state)


func _enter_return_or_idle() -> void:
	if _dist_to_home() > return_arrive_dist + 1.0:
		_set_state(State.RETURN)
	else:
		_set_state(State.IDLE)


func _on_state_changed_fx(_old_state: State, _new_state: State) -> void:
	pass


func _state_idle(delta: float, has_target: bool) -> void:
	if has_target and perception.should_aggro():
		_set_state(State.CHASE)
		return

	# Perception selects a live player across all peers. Local fog only controls rendering.
	if not wander_enabled or not has_target or not perception.nearby_player:
		movement.stop(delta)
		return

	_idle_timer -= delta

	match _idle_action:
		IdleAction.STAND:
			movement.stop(delta)
			if _idle_timer <= 0.0:
				_pick_next_idle_action()

		IdleAction.LOOK:
			movement.stop(delta)
			var done: bool = movement.face_angle(_idle_look_yaw, delta, idle_turn_speed)
			if done or _idle_timer <= 0.0:
				_idle_action = IdleAction.STAND
				_idle_timer = randf_range(idle_pause_min * 0.6, idle_pause_max * 0.85)

		IdleAction.WALK:
			var dist: float = Vector2(_idle_target.x - global_position.x, _idle_target.z - global_position.z).length()
			if dist <= 0.65 or _idle_timer <= 0.0:
				movement.clear_path()
				movement.stop(delta)
				if randf() < 0.45:
					_start_idle_look()
				else:
					_idle_action = IdleAction.STAND
					_idle_timer = randf_range(idle_pause_min, idle_pause_max)
				return

			var walk_speed: float = get_move_speed() * wander_speed_factor
			var target_eye := Vector3(_idle_target.x, center_offset, _idle_target.z)
			if has_los_to(target_eye):
				movement.steer_to(_idle_target, walk_speed, delta)
			else:
				movement.navigate_to(_idle_target, walk_speed, delta)


func _pick_next_idle_action() -> void:
	var roll: float = randf()
	if roll < 0.42:
		var pt: Vector3 = movement.pick_point_around(home_position, 1.3, wander_radius, 8)
		if Vector2(pt.x - global_position.x, pt.z - global_position.z).length() >= 0.9:
			_idle_target = pt
			_idle_action = IdleAction.WALK
			_idle_timer = randf_range(2.8, 5.5)
			movement.clear_path()
			return
	if roll < 0.82:
		_start_idle_look()
	else:
		_idle_action = IdleAction.STAND
		_idle_timer = randf_range(idle_pause_min, idle_pause_max)


func _start_idle_look() -> void:
	var base_yaw: float = visual.rotation.y if visual else 0.0
	var offset: float = randf_range(0.6, 2.3) * (1.0 if randf() < 0.5 else -1.0)
	_idle_look_yaw = wrapf(base_yaw + offset, -PI, PI)
	_idle_action = IdleAction.LOOK
	_idle_timer = randf_range(0.9, 2.2)


func _state_chase(delta: float) -> void:
	var p := perception
	if p.is_lost() or _dist_to_home() > leash_range:
		_enter_return_or_idle()
		return

	# Достаём цель и готовы бить — начинаем замах.
	if attack and p.has_los and p.distance <= attack.attack_range and attack.can_attack():
		movement.stop(delta)
		movement.face(p.to_target, delta)
		_set_state(State.ATTACK)
		attack.start(p.target)
		return

	# Идёт кулдаун: не замираем, а держим дистанцию и смещаемся вокруг цели.
	if attack and p.has_los and not attack.can_attack():
		var engage_dist: float = attack.attack_range * maxf(cooldown_preferred_dist_mult + 0.35, 1.35)
		if p.distance <= engage_dist:
			_cooldown_maneuver(delta)
			return

	# Преследование (в том числе обход угла, когда прямой видимости нет).
	var tp: Vector3 = p.target.global_position
	if p.has_los and p.distance < direct_chase_range:
		movement.steer_to(tp, get_move_speed(), delta)
	else:
		movement.navigate_to(tp, get_move_speed(), delta)


# Кружение вокруг цели на время кулдауна: стрейф + мягкое удержание дистанции.
func _cooldown_maneuver(delta: float) -> void:
	var p := perception
	if p.target == null or not is_instance_valid(p.target):
		movement.stop(delta)
		return

	_strafe_switch_cd -= delta
	if _strafe_switch_cd <= 0.0:
		_strafe_dir = -_strafe_dir
		_strafe_switch_cd = randf_range(1.2, 2.4)

	var to_dir: Vector3 = p.to_target
	if to_dir.length_squared() < 0.0001:
		movement.stop(delta)
		return
	to_dir = to_dir.normalized()

	var pref_dist: float = attack.attack_range * cooldown_preferred_dist_mult
	var radial: float = 0.0
	if p.distance < pref_dist * 0.72:
		radial = -0.65
	elif p.distance > pref_dist * 1.15:
		radial = 0.55

	var move_dir: Vector3 = _strafe_tangent(to_dir) + to_dir * radial
	if move_dir.length_squared() > 0.0004 and not _is_probe_walkable(move_dir.normalized()):
		_strafe_dir = -_strafe_dir
		move_dir = _strafe_tangent(to_dir) + to_dir * radial
		if move_dir.length_squared() > 0.0004 and not _is_probe_walkable(move_dir.normalized()):
			# Узкий тоннель: не долбимся в стену, двигаемся только радиально.
			if absf(radial) > 0.01 and _is_probe_walkable(to_dir * signf(radial)):
				move_dir = to_dir * signf(radial)
			else:
				movement.stop(delta)
				movement.face(p.to_target, delta)
				return

	movement.move_in_dir(move_dir, get_move_speed() * cooldown_strafe_speed_factor, delta)
	movement.face(p.to_target, delta)


func _strafe_tangent(to_dir: Vector3) -> Vector3:
	return Vector3(-to_dir.z, 0.0, to_dir.x) * _strafe_dir


# Проверка точки на шаг вперёд (кэшированно, без генерации чанков).
func _is_probe_walkable(dir: Vector3) -> bool:
	if world_manager == null or movement == null:
		return true
	var probe: Vector3 = global_position + dir * 0.85
	return world_manager.is_cell_walkable_cached(roundi(probe.x), roundi(probe.z), movement.can_cross_liquids)


func _state_attack(delta: float) -> void:
	movement.face(perception.to_target, delta)
	# Лёгкое дошагивание во время замаха: отход назад пешком не спасает от удара,
	# но рывок и спринт по-прежнему разрывают дистанцию.
	if attack and windup_lunge_speed_factor > 0.0 and perception.has_los \
			and perception.distance > attack.attack_range * 0.75:
		movement.move_in_dir(perception.to_target, get_move_speed() * windup_lunge_speed_factor, delta)
	else:
		movement.stop(delta)


func _state_flee(delta: float) -> void:
	_flee_left -= delta
	if _flee_left <= 0.0 or movement.is_path_finished():
		_on_flee_ended()
		if _dist_to_home() > leash_range:
			_set_state(State.RETURN)
		else:
			_set_state(State.CHASE)
		return
	if movement.has_path():
		movement.follow_path(get_move_speed(), delta)
	else:
		movement.steer_away_from(perception.target.global_position, get_move_speed(), delta)


func _state_return(delta: float, has_target: bool) -> void:
	var dist: float = _dist_to_home()
	if dist <= return_arrive_dist:
		movement.clear_path()
		movement.stop(delta)
		_set_state(State.IDLE)
		return

	if has_target and dist <= leash_range * 0.65 and perception.should_aggro():
		_set_state(State.CHASE)
		return

	if dist < _return_best_dist - 0.4:
		_return_best_dist = dist
		_return_stuck_timer = 0.0
	else:
		_return_stuck_timer += delta
		if _return_stuck_timer >= 3.5:
			home_position = global_position
			movement.clear_path()
			movement.stop(delta)
			_set_state(State.IDLE)
			return

	var speed: float = get_move_speed() * return_speed_factor
	var home_eye := Vector3(home_position.x, center_offset, home_position.z)
	if dist < direct_chase_range and has_los_to(home_eye):
		movement.steer_to(home_position, speed, delta)
	else:
		movement.navigate_to(home_position, speed, delta)


func _enter_flee(duration: float) -> void:
	if perception.target == null:
		return
	_set_state(State.FLEE)
	_flee_left = duration
	movement.set_path_to(movement.pick_point_away_from(perception.target.global_position))


func _on_flee_ended() -> void:
	if light_fear:
		light_fear.make_brave()


# ═══════════════════════════════════════════════════════════════
#  INVESTIGATE: моб идёт к точке шума, обнюхивает её sniff_time секунд
#  и возвращается (RETURN/IDLE). Шум во время поиска продлевает его.
# ═══════════════════════════════════════════════════════════════
func _state_investigate(delta: float, has_target: bool) -> void:
	if hearing == null or not is_instance_valid(hearing):
		_enter_return_or_idle()
		return

	# Увидел игрока — обычная погоня (сообщить соседям не забываем).
	if has_target and perception.should_aggro():
		_alert_neighbours(hearing.last_noise_pos)
		_set_state(State.CHASE)
		if voice != null and is_instance_valid(voice):
			voice.on_alert()
		return

	var target: Vector3 = hearing.last_noise_pos
	var dist: float = Vector2(target.x - global_position.x, target.z - global_position.z).length()
	if dist > investigate_arrive_dist:
		var speed: float = get_move_speed() * maxf(0.1, hearing.investigate_speed_mult)
		var eye := Vector3(target.x, center_offset, target.z)
		if dist < direct_chase_range and has_los_to(eye):
			movement.steer_to(target, speed, delta)
		else:
			movement.navigate_to(target, speed, delta)
		hearing.tick_sniff(delta)
		return

	# Дошёл: осматриваемся (обнюхиваем) ровно sniff_time секунд.
	movement.clear_path()
	movement.stop(delta)
	if not hearing.is_sniffing():
		hearing.start_sniff()
		_start_idle_look()
	hearing.tick_sniff(delta)
	if movement.face_angle(_idle_look_yaw, delta, idle_turn_speed):
		_start_idle_look()
	if hearing.is_sniffing():
		return
	hearing.clear()
	_enter_return_or_idle()


# Переполох: соседние IDLE-враги узнают о шуме и идут проверять.
func _alert_neighbours(pos: Vector3) -> void:
	if hearing == null or not is_instance_valid(hearing) or hearing.alert_others_radius <= 0.0:
		return
	var tree := get_tree()
	if tree == null:
		return
	for n in tree.get_nodes_in_group("enemies"):
		var other := n as EnemyBase
		if other == null or other == self or not is_instance_valid(other) or other.is_dead():
			continue
		if other.global_position.distance_to(global_position) > hearing.alert_others_radius:
			continue
		if other.hearing == null or not is_instance_valid(other.hearing):
			continue
		if other.global_position.distance_to(pos) > hearing.alert_others_radius * 2.5:
			continue
		other.hearing.on_noise_heard(pos, 0.55, "alert_others")


# ═══════════════════════════════════════════════════════════════
#  Реакции на компоненты
# ═══════════════════════════════════════════════════════════════
func _on_scared() -> void:
	if state == State.CHASE and not entity_possessed:
		_enter_flee(light_fear.flee_time)


func set_entity_possessed(active: bool, change_health: bool = true) -> void:
	if entity_possessed == active:
		return
	entity_possessed = active
	if attack != null and change_health:
		if active:
			_entity_base_windup = attack.windup_time
			if enemy_id == "pale_crawler":
				attack.windup_time *= float(GameDB.entity_db.possession.crawler_windup_multiplier)
			elif enemy_id == "cave_bat":
				attack.windup_time *= float(GameDB.entity_db.possession.bat_windup_multiplier)
		elif _entity_base_windup >= 0.0:
			attack.windup_time = _entity_base_windup
			_entity_base_windup = -1.0
	if health != null and change_health:
		var ratio := health.get_ratio()
		if active:
			_entity_base_health = health.max_health
			health.max_health *= float(GameDB.entity_db.possession.health_multiplier)
		elif _entity_base_health > 0.0:
			health.max_health = _entity_base_health
		health.health = ratio * health.max_health
		health.health_changed.emit(health.health, health.max_health)
	if active and visual != null and DisplayServer.get_name() != "headless":
		_entity_shell = MeshInstance3D.new()
		var shell := SphereMesh.new()
		shell.radius = 0.12
		shell.height = 0.24
		var material := StandardMaterial3D.new()
		material.albedo_color = Color("#9c284e")
		material.emission_enabled = true
		material.emission = Color("#ff857a")
		material.emission_energy_multiplier = 1.4
		shell.material = material
		_entity_shell.mesh = shell
		visual.add_child(_entity_shell)
		_entity_shell.position.y = center_offset + 0.12
	elif not active and is_instance_valid(_entity_shell):
		_entity_shell.queue_free()
		_entity_shell = null


func _on_attack_finished() -> void:
	if state == State.ATTACK:
		if randf() < 0.5:
			_strafe_dir = -_strafe_dir
		_strafe_switch_cd = randf_range(1.2, 2.4)
		_set_state(State.CHASE)


func _on_damaged(amount: float, dir: Vector3, hit_pos: Vector3, type: int, crit: bool = false) -> void:
	_last_damage_type = type
	_last_hit_dir = dir
	_last_hit_pos = hit_pos
	_last_hit_crit = crit
	_spawn_damage_number(amount, hit_pos, type, crit)
	if net_id > 0 and NetUtil.is_authority() and not NetUtil.is_offline():
		Net.broadcast_enemy_damaged(net_id, amount, dir, hit_pos, type, crit,
			health.health, health.max_health)
	if health.is_dead:
		return
	_spawn_hit_mark(hit_pos, type, crit)
	if last_attacker_peer_id > 0 and perception != null:
		perception.prefer_target_peer(last_attacker_peer_id, 8.0)
	if hit_knockback > 0.0 and dir.length_squared() > 0.001:
		movement.add_knockback(dir.normalized() * hit_knockback)
	if state == State.IDLE:
		_set_state(State.CHASE)
		if voice != null and is_instance_valid(voice):
			voice.on_pain()
	elif state == State.RETURN and _dist_to_home() <= leash_range * 0.85:
		_set_state(State.CHASE)
	_play_hit_fx()


func _spawn_hit_mark(hit_pos: Vector3, type: int, crit: bool) -> void:
	if DisplayServer.get_name() == "headless" or not is_instance_valid(world_manager):
		return
	if type not in [HealthComponent.DamageType.MELEE, HealthComponent.DamageType.LASER, HealthComponent.DamageType.DRILL]:
		return
	var now := Time.get_ticks_msec()
	if now - _last_hit_mark_ms < 400:
		return
	var at := global_position
	if hit_pos != Vector3.ZERO and hit_pos.is_finite():
		var offset := Vector2(hit_pos.x - at.x, hit_pos.z - at.z).limit_length(0.30)
		at += Vector3(offset.x, 0.0, offset.y)
	if float(world_manager.peek_liquid_at(at).get("level", 0.0)) > 0.06:
		return
	_last_hit_mark_ms = now
	GoreFX.spawn_splat_decal(world_manager, at, get_gore_spec(), 0.22 if crit else 0.15, 7.0)


func _spawn_damage_number(amount: float, hit_pos: Vector3, type: int, crit: bool = false) -> void:
	var kind: int = DamageNumber.Kind.NORMAL
	match type:
		HealthComponent.DamageType.FIRE:
			kind = DamageNumber.Kind.BURN
		HealthComponent.DamageType.EXPLOSION:
			kind = DamageNumber.Kind.EXPLOSION
	if crit:
		kind = DamageNumber.Kind.CRIT
	var pos: Vector3 = hit_pos if hit_pos.length_squared() > 0.0001 else global_position + Vector3(0.0, center_offset, 0.0)
	var host: Node = get_parent()
	if host == null:
		host = self
	DamageNumber.spawn(host, pos, amount, kind)


func _extinguish_corpse_glow(node: Node = null) -> void:
	var start: Node = node if node != null else _model
	if start == null:
		return
	if start is MeshInstance3D:
		var mi := start as MeshInstance3D
		if mi.material_override is StandardMaterial3D:
			var orig := mi.material_override as StandardMaterial3D
			if orig.emission_enabled:
				var dead_mat := orig.duplicate() as StandardMaterial3D
				dead_mat.emission_enabled = false
				dead_mat.albedo_color = Color(0.08, 0.08, 0.09)
				dead_mat.roughness = 0.85
				mi.material_override = dead_mat
		elif mi.material_override is ShaderMaterial:
			var orig_s := mi.material_override as ShaderMaterial
			var dead_s := orig_s.duplicate() as ShaderMaterial
			dead_s.set_shader_parameter("dead_factor", 1.0)
			dead_s.set_shader_parameter("windup_glow", 0.0)
			mi.material_override = dead_s
	for ch in start.get_children():
		_extinguish_corpse_glow(ch)


func restore_as_corpse(pos: Vector3, yaw: float, saved_slots: Array[Dictionary]) -> void:
	if state == State.DEAD:
		return
	state = State.DEAD
	_burn_left = 0.0
	if health:
		health.health = 0.0
		health.is_dead = true
	set_physics_process(false)
	set_process(false)
	for ch in get_children():
		if ch is EnemyComponent:
			ch.set_process(false)
			ch.set_physics_process(false)

	remove_from_group("enemies")
	add_to_group("lootable_corpses")
	collision_layer = 8
	collision_mask = 3

	_extinguish_corpse_glow(_model)
	global_position = Vector3(pos.x, _get_corpse_floor_y(pos), pos.z)
	rotation = Vector3(0.0, yaw, deg_to_rad(88.0))
	if is_dismembered:
		apply_dismembered_corpse_visuals()
	loot_slots = saved_slots
	loot_changed.emit()


func apply_network_death(death_position: Vector3, yaw: float, dismembered: bool,
		animate: bool = true) -> void:
	if not is_network_puppet or state == State.DEAD:
		return
	_network_snapshot_buffer.clear()
	_network_attack_winding_up = false
	is_dismembered = dismembered
	if animate:
		global_position = death_position
		visual.rotation.y = yaw
		health.apply_network_state(0.0, health.max_health)
		health.is_dead = true
		_on_died()
	else:
		var empty_loot: Array[Dictionary] = []
		restore_as_corpse(death_position, yaw, empty_loot)
		visual.rotation.y = 0.0


func _on_died() -> void:
	if state == State.DEAD:
		return
	# Голос смерти — на шине Voice/OccludedSFX с высоким приоритетом, до глушения.
	if voice != null and is_instance_valid(voice):
		voice.on_death()
	_set_state(State.DEAD)
	_burn_left = 0.0

	set_physics_process(false)
	set_process(false)
	for ch in get_children():
		if ch is EnemyComponent:
			ch.set_process(false)
			ch.set_physics_process(false)

	remove_from_group("enemies")
	add_to_group("lootable_corpses")
	collision_layer = 8
	collision_mask = 3

	if death_sound_id != "" and (voice == null or voice.death_sound != death_sound_id) and SoundManager.instance != null:
		SoundManager.instance.play_3d(death_sound_id, global_position, -3.0)
	if not is_network_puppet:
		_drop_loot()
		died.emit(spawn_key)
	_play_death_fx()
	_extinguish_corpse_glow(_model)
	if is_network_puppet:
		if is_dismembered:
			_trigger_melee_dismemberment()
		return
	if _last_damage_type == HealthComponent.DamageType.MELEE:
		is_dismembered = true
		_trigger_melee_dismemberment()
	elif _last_damage_type == HealthComponent.DamageType.EXPLOSION:
		# Взрыв отрывает части так же, как кирка, но всегда по «критическому» шаблону.
		is_dismembered = true
		_trigger_melee_dismemberment(true)


# ═══════════════════════════════════════════════════════════════
#  Расчленение киркой (MELEE): части тела + фонтан + лужи, тушка остаётся лутом
# ═══════════════════════════════════════════════════════════════
# Виртуальный: спец брызг/жижи конкретного моба (переопределяется в наследниках).
func get_gore_spec() -> Dictionary:
	return GoreFX.default_gore_spec()


# Отцепляет части с метой detachable_limb: оригинал прячется на трупе, возвращается
# визуальная копия (duplicate) для EnemyGib. Без меты — пустой массив.
func detach_limbs_for_gib(is_crit: bool) -> Array[Node3D]:
	var out: Array[Node3D] = []
	if _model == null:
		return out
	var candidates: Array[Node3D] = []
	_collect_detachable(_model, candidates)
	if candidates.is_empty():
		return out
	candidates.shuffle()
	var want: int = 3 if is_crit else 2
	for i in range(mini(want, candidates.size())):
		var part: Node3D = candidates[i]
		var copy := part.duplicate() as Node3D
		if part.is_inside_tree():
			copy.set_meta("world_xform", part.global_transform)
		part.visible = false
		out.append(copy)
	return out


func _collect_detachable(node: Node, acc: Array[Node3D]) -> void:
	if node is Node3D and node.has_meta("detachable_limb") and (node as Node3D).visible:
		acc.append(node as Node3D)
	for ch in node.get_children():
		_collect_detachable(ch, acc)


# Скрывает detachable_limb узлы на трупе (после расчленения или restore_as_corpse).
func apply_dismembered_corpse_visuals() -> void:
	if _model == null:
		return
	_hide_detachable(_model)


func _hide_detachable(node: Node) -> void:
	if node is Node3D and node.has_meta("detachable_limb"):
		(node as Node3D).visible = false
	for ch in node.get_children():
		_hide_detachable(ch)


func _trigger_melee_dismemberment(force_crit: bool = false) -> void:
	var is_crit: bool = _last_hit_crit or force_crit
	var limbs: Array[Node3D] = detach_limbs_for_gib(is_crit)
	var fx_parent: Node = world_manager if (world_manager != null and is_instance_valid(world_manager)) else get_parent()
	if fx_parent != null:
		GoreFX.spawn_dismemberment(fx_parent, global_position, _last_hit_dir, get_gore_spec(), limbs, is_crit)
	if SoundManager.instance != null:
		SoundManager.instance.play_3d("pickaxe_hit_flesh", global_position, 0.0, 0.18, 80)
	# Сочный рывок тушки: короткий наклон + сдвиг по удару, только если впереди нет стены
	var push: Vector3 = Vector3(_last_hit_dir.x, 0.0, _last_hit_dir.z)
	if push.length_squared() > 0.0001 and _is_clear_ahead(push.normalized(), 0.25):
		var tw := create_tween()
		tw.tween_property(self, "global_position", global_position + push.normalized() * 0.25, 0.22) \
			.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)


func _is_clear_ahead(dir: Vector3, dist: float) -> bool:
	var space := get_world_3d().direct_space_state
	if space == null:
		return true
	var q := PhysicsRayQueryParameters3D.create(global_position + Vector3(0, 0.2, 0), global_position + Vector3(0, 0.2, 0) + dir * (dist + 0.2), 1)
	q.exclude = [get_rid()]
	return space.intersect_ray(q).is_empty()
