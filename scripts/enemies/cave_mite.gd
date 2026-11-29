class_name CaveMite extends EnemyBase
# Стайный клещ (уровень -1): наземный, скорость как у игрока, бьёт раз в 2 сек,
# боится света (иногда), потом нападает без страха.

var _body_mat: StandardMaterial3D


func _init() -> void:
	death_sound_id = "mite_die"
	enemy_id = "cave_mite"
	corpse_display_name = "Пещерный клещ"
	xp_reward = 25
	center_offset = 0.35
	spawn_height = 0.1


func _build_collision() -> void:
	_add_capsule_collision(0.3, 0.7, 0.35)


# ─── Визуал (low-poly, из примитивов) ─────────────────────────
func _build_model(root: Node3D) -> void:
	_body_mat = StandardMaterial3D.new()
	_body_mat.albedo_color = Color(0.26, 0.13, 0.09)
	_body_mat.roughness = 0.8
	_body_mat.emission = Color(0.9, 0.1, 0.05)
	_body_mat.emission_enabled = false

	var sph := SphereMesh.new()
	sph.radial_segments = 8
	sph.rings = 4

	var body := MeshInstance3D.new()
	body.mesh = sph
	body.material_override = _body_mat
	body.scale = Vector3(0.6, 0.34, 0.85)
	body.position = Vector3(0, 0.3, 0)
	root.add_child(body)

	var head := MeshInstance3D.new()
	head.mesh = sph
	head.material_override = _body_mat
	head.scale = Vector3(0.36, 0.28, 0.3)
	head.position = Vector3(0, 0.28, -0.42)
	root.add_child(head)

	var eye_mat := StandardMaterial3D.new()
	eye_mat.albedo_color = Color(1.0, 0.15, 0.1)
	eye_mat.emission_enabled = true
	eye_mat.emission = Color(1.0, 0.15, 0.1)
	eye_mat.emission_energy_multiplier = 2.0
	for sx in [-1.0, 1.0]:
		var eye := MeshInstance3D.new()
		eye.mesh = sph
		eye.material_override = eye_mat
		eye.scale = Vector3(0.06, 0.06, 0.06)
		eye.position = Vector3(sx * 0.08, 0.32, -0.56)
		root.add_child(eye)

	var leg_mesh := BoxMesh.new()
	leg_mesh.size = Vector3(0.4, 0.04, 0.04)
	for side in [-1.0, 1.0]:
		for i in range(3):
			var leg := MeshInstance3D.new()
			leg.mesh = leg_mesh
			leg.material_override = _body_mat
			leg.position = Vector3(side * 0.28, 0.16, -0.22 + i * 0.22)
			leg.rotation.z = -side * 0.6
			root.add_child(leg)


# ─── Набор компонентов ────────────────────────────────────────
func _create_components() -> void:
	health = HealthComponent.new()
	health.max_health = 30.0
	_add_component(health, "Health")

	movement = GroundMovementComponent.new()
	_add_component(movement, "Movement")

	perception = PerceptionComponent.new()
	perception.aggro_range = 12.0
	perception.lose_range = 26.0
	perception.close_sense_range = 5.0
	_add_component(perception, "Perception")

	var melee := MeleeAttackComponent.new()
	melee.attack_range = 1.5
	melee.cooldown = 2.0
	melee.windup_time = 0.35
	melee.integrity_damage = 7.0
	melee.breach_chance = 0.25
	melee.hit_text = "Клещ атакует скафандр!"
	melee.breach_text = "Клещ прокусил скафандр: ПРОБОИНА!"
	attack = melee
	_add_component(attack, "Attack")

	light_fear = LightFearComponent.new()
	light_fear.fear_chance = 0.5
	light_fear.exposure_needed = 0.25
	light_fear.flee_time = 4.0
	light_fear.brave_time = 8.0
	light_fear.flare_radius = 5.0
	_add_component(light_fear, "LightFear")


# ─── Эффекты: добавляем красное свечение на замахе ────────────
func _play_windup_fx(duration: float) -> Tween:
	var tw := super(duration)
	_body_mat.emission_enabled = true
	_body_mat.emission_energy_multiplier = 0.0
	tw.tween_property(_body_mat, "emission_energy_multiplier", 2.0, duration)
	return tw


func _play_strike_fx(hit: bool) -> void:
	_body_mat.emission_enabled = false
	super(hit)


func _play_cancel_fx() -> void:
	_body_mat.emission_enabled = false
	super()


func get_loot_table() -> Array[Dictionary]:
	var chitin := InventoryComponent.make_loot_item(
		"mite_chitin", "Хитин клеща", "CHT", Color(0.55, 0.42, 0.28), 0.14,
		"Прочная панцирная пластина пещерного клеща.",
		"Плотный многослойный хитин, устойчивый к кислоте и мелким осколкам породы.",
		"Материал для укрепления костюма и крафта заплаток на базе."
	)
	var venom := InventoryComponent.make_loot_item(
		"mite_venom", "Ядовитая железа", "VNM", Color(0.35, 0.9, 0.25), 0.10,
		"Пульсирующий мешочек с едким подземным токсином.",
		"Содержит концентрированный нейротоксин. При переработке служит основой для био-стимуляторов.",
		"Используется в синтезе инъекторов на базе."
	)
	var legs := InventoryComponent.make_loot_item(
		"mite_legs", "Лапки клеща", "LEG", Color(0.45, 0.32, 0.24), 0.06,
		"Острые сегментированные конечности.",
		"Гибкие и прочные хитиновые отростки, богатые биомассой.",
		"Можно сдать в анализатор или переработать в органику."
	)
	return [
		{ "item": chitin, "min": 1, "max": 1, "chance": 0.55 },
		{ "item": venom, "min": 1, "max": 1, "chance": 0.30 },
		{ "item": legs, "min": 1, "max": 2, "chance": 0.45 },
	]


# ═══════════════════════════════════════════════════════════════
#  Прыжок клеща: подготовка -> дуга вперёд -> удар -> восстановление
# ═══════════════════════════════════════════════════════════════
const LEAP_MIN_DIST: float = 2.8
const LEAP_MAX_DIST: float = 5.5
const LEAP_COOLDOWN: float = 4.5
const LEAP_WINDUP: float = 0.28
const LEAP_DURATION: float = 0.34
const LEAP_SPEED: float = 11.0
const LEAP_RECOVERY: float = 0.45

enum LeapPhase { NONE, WINDUP, AIR, RECOVERY }
var _leap_phase: LeapPhase = LeapPhase.NONE
var _leap_timer: float = 0.0
var _leap_cd: float = 1.5
var _leap_dir: Vector3 = Vector3.ZERO
var _leap_hit_done: bool = false


func _physics_process(delta: float) -> void:
	if state == State.DEAD:
		return
	if _leap_cd > 0.0:
		_leap_cd -= delta

	if _leap_phase != LeapPhase.NONE:
		_tick_leap(delta)
		return

	super._physics_process(delta)

	if state == State.CHASE and _leap_cd <= 0.0:
		var target: Node3D = _get_target_player()
		if target:
			var to_p: Vector3 = target.global_position - global_position
			to_p.y = 0.0
			var dist: float = to_p.length()
			if dist >= LEAP_MIN_DIST and dist <= LEAP_MAX_DIST:
				if world_manager == null or not world_manager.has_method("has_grid_los") or world_manager.has_grid_los(global_position, target.global_position):
					_leap_phase = LeapPhase.WINDUP
					_leap_timer = LEAP_WINDUP
					_leap_dir = to_p.normalized()
					_leap_hit_done = false
					if visual:
						visual.rotation.y = atan2(-_leap_dir.x, -_leap_dir.z)
					if _model:
						_model.scale = Vector3(1.15, 0.72, 1.15)


func _tick_leap(delta: float) -> void:
	_leap_timer -= delta
	match _leap_phase:
		LeapPhase.WINDUP:
			velocity = Vector3.ZERO
			if _leap_timer <= 0.0:
				_leap_phase = LeapPhase.AIR
				_leap_timer = LEAP_DURATION
				if SoundManager.instance != null:
					SoundManager.instance.play_3d("mite_leap", global_position, -2.0)
				if _model:
					_model.scale = Vector3(0.9, 1.15, 1.25)
		LeapPhase.AIR:
			var next_pos: Vector3 = global_position + _leap_dir * LEAP_SPEED * delta
			if world_manager and not world_manager.is_cell_walkable(roundi(next_pos.x), roundi(next_pos.z), false):
				_finish_leap_to_recovery()
				return
			velocity = _leap_dir * LEAP_SPEED
			move_and_slide()
			var t: float = 1.0 - clampf(_leap_timer / LEAP_DURATION, 0.0, 1.0)
			if _model:
				_model.position.y = sin(t * PI) * 0.85

			if not _leap_hit_done:
				var target: Node3D = _get_target_player()
				if target and global_position.distance_to(target.global_position) <= 1.25:
					_leap_hit_done = true
					if target.has_method("apply_knockback"):
						target.call("apply_knockback", _leap_dir * 4.5)
					if "survival" in target and target.survival:
						var before: int = target.survival.breaches
						target.survival.take_suit_hit(10.0, target.survival.roll_breach(0.45))
						if target.has_signal("status_message"):
							if target.survival.breaches > before:
								target.status_message.emit("Клещ в прыжке пробил скафандр: ПРОБОИНА!", 2.0)
							else:
								target.status_message.emit("Клещ сбил вас с ног в прыжке!", 1.5)
					_finish_leap_to_recovery()
					return

			if _leap_timer <= 0.0:
				_finish_leap_to_recovery()
		LeapPhase.RECOVERY:
			velocity = Vector3.ZERO
			if _leap_timer <= 0.0:
				_leap_phase = LeapPhase.NONE
				_leap_cd = LEAP_COOLDOWN


func _finish_leap_to_recovery() -> void:
	_leap_phase = LeapPhase.RECOVERY
	_leap_timer = LEAP_RECOVERY
	if _model:
		_model.scale = Vector3.ONE
		_model.position.y = 0.0


func _on_died() -> void:
	# Сбрасываем позу прыжка, чтобы убитый в воздухе клещ не застыл над полом
	_leap_phase = LeapPhase.NONE
	if _model:
		_model.scale = Vector3.ONE
		_model.position.y = 0.0
	if _body_mat:
		_body_mat.emission_enabled = false
	super._on_died()


func _get_target_player() -> Node3D:
	var list := get_tree().get_nodes_in_group("player")
	return list[0] as Node3D if not list.is_empty() else null
