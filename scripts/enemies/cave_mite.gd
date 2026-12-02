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
	cooldown_strafe_speed_factor = 0.60
	cooldown_preferred_dist_mult = 1.05
	windup_lunge_speed_factor = 0.30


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
			leg.set_meta("detachable_limb", true)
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


func get_gore_spec() -> Dictionary:
	return {
		"blood_color": Color(0.28, 0.86, 0.20),
		"emit_color": Color(0.25, 0.85, 0.18),
		"emit_energy": 0.45,
		"flesh_color": Color(0.45, 0.34, 0.22),
		"chunk_count": 4,
	}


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
const LEAP_MIN_DIST: float = 2.4
const LEAP_MAX_DIST: float = 6.0
const LEAP_COOLDOWN: float = 3.8
const LEAP_WINDUP: float = 0.20
const LEAP_DURATION: float = 0.28
const LEAP_MIN_SPEED: float = 10.5
const LEAP_MAX_SPEED: float = 20.5
const LEAP_HIT_RADIUS: float = 1.35
const LEAP_LAND_HIT_RADIUS: float = 1.55
const LEAP_RECOVERY_HIT: float = 0.22
const LEAP_RECOVERY_MISS: float = 0.35

enum LeapPhase { NONE, WINDUP, AIR, RECOVERY }
var _leap_phase: LeapPhase = LeapPhase.NONE
var _leap_timer: float = 0.0
var _leap_cd: float = 1.2
var _step_sfx_timer: float = 0.0
var _leap_dir: Vector3 = Vector3.ZERO
var _leap_speed: float = 14.0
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

	# Тихий хитиновый перебор лапок по полу: чаще в погоне, реже при блуждании
	var horiz_spd: float = Vector2(velocity.x, velocity.z).length()
	if horiz_spd > 0.45:
		_step_sfx_timer -= delta
		if _step_sfx_timer <= 0.0:
			var cadence: float = clampf(0.42 / maxf(horiz_spd * 0.55, 1.0), 0.14, 0.28)
			_step_sfx_timer = cadence * randf_range(0.88, 1.15)
			if SoundManager.instance != null:
				SoundManager.instance.play_3d("mite_step", global_position, -18.0, 0.16, 120, true)
	else:
		_step_sfx_timer = minf(_step_sfx_timer, 0.06)

	if state == State.CHASE and _leap_cd <= 0.0:
		var target: PlayerController = _get_target_player()
		if target:
			var to_p: Vector3 = target.global_position - global_position
			to_p.y = 0.0
			var dist: float = to_p.length()
			if dist >= LEAP_MIN_DIST and dist <= LEAP_MAX_DIST:
				if world_manager == null or not world_manager.has_method("has_grid_los") \
						or world_manager.has_grid_los(global_position, target.global_position):
					_leap_phase = LeapPhase.WINDUP
					_leap_timer = LEAP_WINDUP
					_leap_dir = to_p.normalized()
					_leap_hit_done = false
					if _model:
						_model.scale = Vector3(1.20, 0.68, 1.18)


func _tick_leap(delta: float) -> void:
	_leap_timer -= delta
	var target: PlayerController = _get_target_player()

	match _leap_phase:
		LeapPhase.WINDUP:
			velocity = Vector3.ZERO
			# Доворачиваемся на игрока с небольшим упреждением во время приседа
			if target:
				var lead_pos: Vector3 = target.global_position + Vector3(target.velocity.x, 0.0, target.velocity.z) * 0.15
				var to_lead: Vector3 = lead_pos - global_position
				to_lead.y = 0.0
				if to_lead.length_squared() > 0.01:
					_leap_dir = to_lead.normalized()
					if visual:
						visual.rotation.y = atan2(-_leap_dir.x, -_leap_dir.z)

			if _leap_timer <= 0.0:
				# Рассчитываем точную скорость, чтобы приземлиться вплотную к игроку
				var desired_dist: float = 4.0
				if target:
					var lead_pos: Vector3 = target.global_position + Vector3(target.velocity.x, 0.0, target.velocity.z) * 0.15
					var flat_vec := Vector2(lead_pos.x - global_position.x, lead_pos.z - global_position.z)
					desired_dist = maxf(flat_vec.length() - 0.35, 1.2)
				_leap_speed = clampf(desired_dist / LEAP_DURATION, LEAP_MIN_SPEED, LEAP_MAX_SPEED)
				_leap_phase = LeapPhase.AIR
				_leap_timer = LEAP_DURATION
				if SoundManager.instance != null:
					SoundManager.instance.play_3d("mite_leap", global_position, -2.0)
				if _model:
					_model.scale = Vector3(0.88, 1.18, 1.30)

		LeapPhase.AIR:
			var next_pos: Vector3 = global_position + _leap_dir * _leap_speed * delta
			if world_manager and not world_manager.is_cell_walkable(roundi(next_pos.x), roundi(next_pos.z), false):
				_try_leap_bite(target, LEAP_LAND_HIT_RADIUS)
				_finish_leap_to_recovery()
				return

			velocity = Vector3(_leap_dir.x * _leap_speed, 0.0, _leap_dir.z * _leap_speed)
			move_and_slide()

			var t: float = 1.0 - clampf(_leap_timer / LEAP_DURATION, 0.0, 1.0)
			if _model:
				_model.position.y = sin(t * PI) * 0.72

			# Мгновенный укус, как только долетели вплотную
			if _try_leap_bite(target, LEAP_HIT_RADIUS):
				_finish_leap_to_recovery()
				return

			if _leap_timer <= 0.0:
				# Финальная проверка укуса прямо в момент приземления (без паузы)
				_try_leap_bite(target, LEAP_LAND_HIT_RADIUS)
				_finish_leap_to_recovery()

		LeapPhase.RECOVERY:
			velocity = Vector3.ZERO
			if _leap_timer <= 0.0:
				_leap_phase = LeapPhase.NONE
				_leap_cd = LEAP_COOLDOWN


func _try_leap_bite(target: PlayerController, radius: float) -> bool:
	if _leap_hit_done or target == null or not is_instance_valid(target):
		return false
	var flat_dist: float = Vector2(
		target.global_position.x - global_position.x,
		target.global_position.z - global_position.z
	).length()
	if flat_dist > radius:
		return false

	_leap_hit_done = true
	var dmg: float = 9.0
	var breach_ch: float = 0.35
	var kb: float = 3.5
	if attack is MeleeAttackComponent:
		var m := attack as MeleeAttackComponent
		dmg = m.integrity_damage * 1.25
		breach_ch = minf(m.breach_chance + 0.12, 0.85)
		kb = maxf(m.knockback_force, 3.0)

	if target.has_method("apply_knockback"):
		target.call("apply_knockback", _leap_dir * kb)
	if target.survival:
		var breached: bool = target.survival.roll_breach(breach_ch)
		target.survival.take_suit_hit(dmg, breached)
		target.status_message.emit(
			"Клещ в прыжке прокусил скафандр: ПРОБОИНА!" if breached else "Клещ вцепился в скафандр в прыжке!",
			1.6
		)
	_play_strike_fx(true)
	return true


func _finish_leap_to_recovery() -> void:
	_leap_phase = LeapPhase.RECOVERY
	_leap_timer = LEAP_RECOVERY_HIT if _leap_hit_done else LEAP_RECOVERY_MISS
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


func _get_target_player() -> PlayerController:
	if perception and perception.target and is_instance_valid(perception.target):
		return perception.target
	var list := get_tree().get_nodes_in_group("player")
	return list[0] as PlayerController if not list.is_empty() else null
