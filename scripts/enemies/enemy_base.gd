class_name EnemyBase extends CharacterBody3D
# Хост врага: владеет компонентами и общей state-машиной
#   IDLE -> CHASE -> ATTACK -> CHASE ... ; CHASE -> FLEE -> CHASE ; любое -> DEAD.
# Конкретный враг (наследник) только строит модель и собирает набор компонентов.
#
# Обязательные компоненты: health, movement, perception.
# Необязательные: attack (нет — враг не атакует), light_fear (нет — света не боится).

signal died(spawn_key: String)
signal state_changed(old_state: int, new_state: int)
signal loot_changed()

enum State { IDLE, CHASE, ATTACK, FLEE, DEAD }

const LOOT_SLOT_COUNT: int = 8

@export var enemy_id: String = ""
@export var corpse_display_name: String = "Труп существа"
@export var match_player_speed: bool = true   # скорость как у игрока
@export var move_speed_factor: float = 1.0
@export var base_move_speed: float = 5.0      # если match_player_speed = false
@export var direct_chase_range: float = 7.0   # ближе и с LOS — идёт напрямую, без A*
@export var hit_knockback: float = 3.0        # отбрасывание от попадания (лазер и т.п.)
@export var center_offset: float = 0.35       # высота «центра тела» над origin (LOS, свет)
@export var spawn_height: float = 0.1         # высота origin при спавне
@export var xp_reward: int = 25               # опыт диггеру за убийство
@export var death_sound_id: String = ""      # звук смерти (mite_die / bat_die / ...)

var world_manager: WorldManager
var spawn_key: String = ""
var state: State = State.IDLE
var visual: Node3D        # поворачивается по Y в сторону движения
var loot_slots: Array[Dictionary] = []

var health: HealthComponent
var movement: MovementComponent
var perception: PerceptionComponent
var attack: AttackComponent
var light_fear: LightFearComponent

var _model: Node3D        # сюда строится меш; на нём играют твины (замах/удар/попадание)
var _fx_tween: Tween
var _hit_tween: Tween
var _flee_left: float = 0.0
var _burn_left: float = 0.0      # остаток горения от огнемёта
var _burn_dps: float = 0.0
var _burn_tick: float = 0.0
const BURN_TICK_INTERVAL: float = 0.5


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


# Эффекты (по умолчанию — наклон/выпад модели). Можно переопределять и звать super().
func _play_windup_fx(duration: float) -> Tween:
	var tw := _new_fx_tween().set_parallel(true)
	tw.tween_property(_model, "position:z", 0.18, duration)   # отклоняется назад
	return tw


func _play_strike_fx(_hit: bool) -> void:
	var tw := _new_fx_tween()
	tw.tween_property(_model, "position:z", -0.35, 0.06)   # выпад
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


func _play_death_fx() -> void:
	if _hit_tween and _hit_tween.is_valid():
		_hit_tween.kill()
	var tw := _new_fx_tween().set_parallel(true)
	tw.tween_property(self, "rotation:z", deg_to_rad(88.0), 0.35).set_trans(Tween.TRANS_BOUNCE)
	tw.tween_property(self, "global_position:y", 0.18, 0.35)


# ═══════════════════════════════════════════════════════════════
#  Сборка
# ═══════════════════════════════════════════════════════════════
func _ready() -> void:
	collision_layer = 16   # Enemies
	collision_mask = 3     # WorldWalls + Floor
	add_to_group("enemies")

	visual = Node3D.new()
	visual.name = "Visual"
	add_child(visual)
	_model = Node3D.new()
	_model.name = "Model"
	visual.add_child(_model)

	_build_collision()
	_build_model(_model)
	_create_components()

	if health == null or movement == null or perception == null:
		push_error("%s: нужны компоненты health, movement и perception" % name)
		set_physics_process(false)
		return
	_wire_components()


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
		attack.finished.connect(_on_attack_finished)
	if light_fear:
		light_fear.scared.connect(_on_scared)


func _new_fx_tween() -> Tween:
	if _fx_tween and _fx_tween.is_valid():
		_fx_tween.kill()
	_fx_tween = create_tween()
	return _fx_tween


# ═══════════════════════════════════════════════════════════════
#  Публичный API (его зовут оружие, взрывы, вода и т.д.)
# ═══════════════════════════════════════════════════════════════
func take_damage(amount: float, dir: Vector3 = Vector3.ZERO, hit_pos: Vector3 = Vector3.ZERO,
		type: int = HealthComponent.DamageType.GENERIC, crit: bool = false) -> float:
	return health.take_damage(amount, dir, hit_pos, type, crit)


# LaserBolt вызывает именно этот метод.
func take_laser_hit(amount: float, dir: Vector3, hit_pos: Vector3, crit: bool = false) -> void:
	health.take_damage(amount, dir, hit_pos, HealthComponent.DamageType.LASER, crit)


func apply_knockback(impulse: Vector3) -> void:
	movement.add_knockback(impulse)


func is_dead() -> bool:
	return state == State.DEAD


func get_move_speed() -> float:
	var s: float = base_move_speed
	if match_player_speed and perception.target:
		s = perception.target.move_speed
	return s * move_speed_factor


func has_los_between(from: Vector3, to: Vector3) -> bool:
	var q := PhysicsRayQueryParameters3D.create(from, to)
	q.collision_mask = 1   # только стены
	return get_world_3d().direct_space_state.intersect_ray(q).is_empty()


func has_los_to(to: Vector3) -> bool:
	return has_los_between(global_position + Vector3(0.0, center_offset, 0.0), to)


# ═══════════════════════════════════════════════════════════════
#  Лут трупа
# ═══════════════════════════════════════════════════════════════
func _generate_corpse_loot() -> void:
	loot_slots.clear()
	for i in range(LOOT_SLOT_COUNT):
		loot_slots.append({ "item": null, "count": 0, "meta": {} })

	var drops: Array[Dictionary] = get_loot_table()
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
	if state == State.DEAD:
		return
	_tick_burn(delta)
	if state == State.DEAD:
		return
	if not perception.update(delta):
		_set_state(State.IDLE)
		movement.stop(delta)
		return
	match state:
		State.IDLE:
			_state_idle(delta)
		State.CHASE:
			_state_chase(delta)
		State.ATTACK:
			_state_attack(delta)
		State.FLEE:
			_state_flee(delta)


# Поджог от огнемёта: DoT тикает порциями, обновление продлевает горение.
func apply_burn(duration: float, dps: float) -> void:
	if state == State.DEAD:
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
	if old == State.ATTACK and attack:
		attack.cancel()
	if new_state == State.CHASE:
		movement.clear_path()
	state_changed.emit(old, new_state)
	_on_state_changed_fx(old, new_state)


# Переопределяется наследниками: звук/эффект на смену состояния (агро, атака).
func _on_state_changed_fx(_old_state: State, _new_state: State) -> void:
	pass


func _state_idle(delta: float) -> void:
	movement.stop(delta)
	if perception.should_aggro():
		_set_state(State.CHASE)


func _state_chase(delta: float) -> void:
	var p := perception
	if p.is_lost():
		_set_state(State.IDLE)
		return

	if attack and p.distance <= attack.attack_range:
		movement.stop(delta)
		movement.face(p.to_target, delta)
		if p.has_los and attack.can_attack():
			_set_state(State.ATTACK)
			attack.start(p.target)
		return

	var tp: Vector3 = p.target.global_position
	if p.has_los and p.distance < direct_chase_range:
		movement.steer_to(tp, get_move_speed(), delta)
	else:
		movement.navigate_to(tp, get_move_speed(), delta)


func _state_attack(delta: float) -> void:
	movement.stop(delta)
	movement.face(perception.to_target, delta)


func _state_flee(delta: float) -> void:
	_flee_left -= delta
	if _flee_left <= 0.0 or movement.is_path_finished():
		_on_flee_ended()
		_set_state(State.CHASE)
		return
	if movement.has_path():
		movement.follow_path(get_move_speed(), delta)
	else:
		movement.steer_away_from(perception.target.global_position, get_move_speed(), delta)


func _enter_flee(duration: float) -> void:
	if perception.target == null:
		return
	_set_state(State.FLEE)
	_flee_left = duration
	movement.set_path_to(movement.pick_point_away_from(perception.target.global_position))


func _on_flee_ended() -> void:
	if light_fear:
		light_fear.make_brave()   # вернулся — теперь нападает, не пугаясь


# ═══════════════════════════════════════════════════════════════
#  Реакции на компоненты
# ═══════════════════════════════════════════════════════════════
func _on_scared() -> void:
	if state == State.CHASE:
		_enter_flee(light_fear.flee_time)


func _on_attack_finished() -> void:
	if state == State.ATTACK:
		_set_state(State.CHASE)


func _on_damaged(amount: float, dir: Vector3, hit_pos: Vector3, type: int, crit: bool = false) -> void:
	if health.is_dead:
		return
	if hit_knockback > 0.0 and dir.length_squared() > 0.001:
		movement.add_knockback(dir.normalized() * hit_knockback)
	if state == State.IDLE:
		_set_state(State.CHASE)   # получил урон из темноты — заметил обидчика
	_play_hit_fx()
	_spawn_damage_number(amount, hit_pos, type, crit)


# Летящая цифра урона: огнемёт — оранжевая (BURN), взрыв — красная (EXPLOSION),
# крит — жёлтая с «!», прочее — белая.
# (Kind передаётся как int: enum-параметр принимает его без приведения.)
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


# Гасит эмиссию (глаза/свечение) у модели и всех её потомков — труп больше не светится.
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
	for ch in start.get_children():
		_extinguish_corpse_glow(ch)


# Восстановление трупа из сейва: без ИИ и физики, с сохранённым лутом.
func restore_as_corpse(pos: Vector3, yaw: float, saved_slots: Array[Dictionary]) -> void:
	if state == State.DEAD:
		return
	state = State.DEAD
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
	global_position = Vector3(pos.x, 0.18, pos.z)
	rotation = Vector3(0.0, yaw, deg_to_rad(88.0))
	loot_slots = saved_slots
	loot_changed.emit()


func _on_died() -> void:
	if state == State.DEAD:
		return
	_set_state(State.DEAD)

	# Останавливаем ИИ и компоненты
	set_physics_process(false)
	for ch in get_children():
		if ch is EnemyComponent:
			ch.set_process(false)
			ch.set_physics_process(false)

	# Переводим на слой 4 (Pickups/Interactables), чтобы не мешать ходьбе, но ловить луч мыши
	remove_from_group("enemies")
	add_to_group("lootable_corpses")
	collision_layer = 8
	collision_mask = 3

	if death_sound_id != "" and SoundManager.instance != null:
		SoundManager.instance.play_3d(death_sound_id, global_position, -3.0)
	died.emit(spawn_key)
	_drop_loot()
	_play_death_fx()
	_extinguish_corpse_glow(_model)