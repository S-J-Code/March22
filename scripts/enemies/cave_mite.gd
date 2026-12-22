class_name CaveMite extends EnemyBase
# Стайный клещ (уровень -1): наземный, скорость как у игрока, резкий прыжок-укус,
# боится света (иногда), потом нападает без страха.

const CHITIN_SHADER: Shader = preload("res://shaders/cave_mite_chitin.gdshader")

var _body_mat: ShaderMaterial
var _venom_mat: StandardMaterial3D
var _body_pivot: Node3D
var _abdomen_pivot: Node3D
var _head_pivot: Node3D
var _mandible_l: Node3D
var _mandible_r: Node3D
var _legs: Array[Dictionary] = []

var _leap_damage_mult: float = 1.25
var _leap_breach_bonus: float = 0.12

var _walk_t: float = 0.0
var _idle_t: float = 0.0
var _mandible_open: float = 0.0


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


# ─── Визуал под ПК: сегментированный хитин, жвалы, 4 глаза, 6 двусуставных лап ───
func _build_model(root: Node3D) -> void:
	_idle_t = randf() * TAU

	_body_mat = ShaderMaterial.new()
	_body_mat.shader = CHITIN_SHADER
	_body_mat.set_shader_parameter("windup_glow", 0.0)
	_body_mat.set_shader_parameter("dead_factor", 0.0)

	var dark_chitin := StandardMaterial3D.new()
	dark_chitin.albedo_color = Color(0.11, 0.06, 0.05)
	dark_chitin.roughness = 0.34
	dark_chitin.metallic = 0.12

	var eye_mat := StandardMaterial3D.new()
	eye_mat.albedo_color = Color(1.0, 0.14, 0.08)
	eye_mat.roughness = 0.15
	eye_mat.emission_enabled = true
	eye_mat.emission = Color(1.0, 0.14, 0.08)
	eye_mat.emission_energy_multiplier = 2.2

	_venom_mat = StandardMaterial3D.new()
	_venom_mat.albedo_color = Color(0.24, 0.82, 0.18)
	_venom_mat.roughness = 0.18
	_venom_mat.emission_enabled = true
	_venom_mat.emission = Color(0.22, 0.85, 0.16)
	_venom_mat.emission_energy_multiplier = 0.85

	var sph := SphereMesh.new()
	sph.radial_segments = 14
	sph.rings = 8

	var cap := CapsuleMesh.new()
	cap.radial_segments = 10
	cap.rings = 4

	var spike_mesh := CylinderMesh.new()
	spike_mesh.top_radius = 0.004
	spike_mesh.bottom_radius = 0.028
	spike_mesh.height = 0.14
	spike_mesh.radial_segments = 6

	_body_pivot = Node3D.new()
	_body_pivot.name = "BodyPivot"
	_body_pivot.position = Vector3(0.0, 0.28, 0.0)
	root.add_child(_body_pivot)

	# Головогрудь (передний панцирь)
	var thorax := MeshInstance3D.new()
	thorax.mesh = sph
	thorax.material_override = _body_mat
	thorax.scale = Vector3(0.32, 0.19, 0.34)
	thorax.position = Vector3(0.0, 0.02, -0.14)
	_body_pivot.add_child(thorax)

	# Спинной гребень на головогруди
	for i in range(3):
		var sp := MeshInstance3D.new()
		sp.mesh = spike_mesh
		sp.material_override = dark_chitin
		sp.position = Vector3(0.0, 0.16 - i * 0.015, -0.24 + i * 0.11)
		sp.rotation.x = deg_to_rad(-28.0 - i * 8.0)
		_body_pivot.add_child(sp)

	# Сегментированное брюшко + ядовитый мешочек
	_abdomen_pivot = Node3D.new()
	_abdomen_pivot.name = "AbdomenPivot"
	_abdomen_pivot.position = Vector3(0.0, 0.03, 0.06)
	_body_pivot.add_child(_abdomen_pivot)

	var abd_main := MeshInstance3D.new()
	abd_main.mesh = sph
	abd_main.material_override = _body_mat
	abd_main.scale = Vector3(0.36, 0.22, 0.44)
	abd_main.position = Vector3(0.0, 0.02, 0.20)
	abd_main.rotation.x = deg_to_rad(-8.0)
	_abdomen_pivot.add_child(abd_main)

	# Нахлёст второй хитиновой пластины на брюшке
	var plate := MeshInstance3D.new()
	plate.mesh = sph
	plate.material_override = _body_mat
	plate.scale = Vector3(0.33, 0.14, 0.26)
	plate.position = Vector3(0.0, 0.09, 0.12)
	plate.rotation.x = deg_to_rad(10.0)
	_abdomen_pivot.add_child(plate)

	# Пульсирующая ядовитая железа снизу/сзади брюшка
	var venom_sac := MeshInstance3D.new()
	venom_sac.mesh = sph
	venom_sac.material_override = _venom_mat
	venom_sac.scale = Vector3(0.20, 0.13, 0.24)
	venom_sac.position = Vector3(0.0, -0.05, 0.34)
	_abdomen_pivot.add_child(venom_sac)

	# Голова
	_head_pivot = Node3D.new()
	_head_pivot.name = "HeadPivot"
	_head_pivot.position = Vector3(0.0, -0.01, -0.36)
	_body_pivot.add_child(_head_pivot)

	var head := MeshInstance3D.new()
	head.mesh = sph
	head.material_override = _body_mat
	head.scale = Vector3(0.20, 0.15, 0.18)
	_head_pivot.add_child(head)

	# 4 глаза (2 крупных главных + 2 мелких боковых)
	for sx in [-1.0, 1.0]:
		var eye_main := MeshInstance3D.new()
		eye_main.mesh = sph
		eye_main.material_override = eye_mat
		eye_main.scale = Vector3(0.036, 0.032, 0.032)
		eye_main.position = Vector3(sx * 0.068, 0.045, -0.14)
		_head_pivot.add_child(eye_main)

		var eye_side := MeshInstance3D.new()
		eye_side.mesh = sph
		eye_side.material_override = eye_mat
		eye_side.scale = Vector3(0.022, 0.022, 0.022)
		eye_side.position = Vector3(sx * 0.125, 0.032, -0.09)
		_head_pivot.add_child(eye_side)

	# Подвижные жвалы-хелицеры
	var fang_mesh := CylinderMesh.new()
	fang_mesh.top_radius = 0.004
	fang_mesh.bottom_radius = 0.024
	fang_mesh.height = 0.17
	fang_mesh.radial_segments = 8

	_mandible_l = _make_mandible(-1.0, fang_mesh, dark_chitin)
	_mandible_r = _make_mandible(1.0, fang_mesh, dark_chitin)
	_head_pivot.add_child(_mandible_l)
	_head_pivot.add_child(_mandible_r)

	# 6 двусуставных лап (бедро + голень с когтем) — отрываются киркой
	_legs.clear()
	var leg_z_offsets: Array[float] = [-0.24, -0.03, 0.18]
	var leg_yaws: Array[float] = [0.46, 0.05, -0.44]
	for side in [-1.0, 1.0]:
		for i in range(3):
			var leg_pivot := Node3D.new()
			leg_pivot.name = "Leg_%s_%d" % ["R" if side > 0.0 else "L", i]
			leg_pivot.position = Vector3(side * 0.22, -0.03, leg_z_offsets[i])
			leg_pivot.rotation.y = side * leg_yaws[i]
			leg_pivot.set_meta("detachable_limb", true)
			_body_pivot.add_child(leg_pivot)

			# Бедро (вверх и в сторону)
			var femur := MeshInstance3D.new()
			femur.mesh = cap
			femur.material_override = _body_mat
			femur.scale = Vector3(0.045, 0.14, 0.045)
			femur.position = Vector3(side * 0.11, 0.06, 0.0)
			femur.rotation.z = -side * deg_to_rad(62.0)
			leg_pivot.add_child(femur)

			# Колено-сустав
			var knee := MeshInstance3D.new()
			knee.mesh = sph
			knee.material_override = dark_chitin
			knee.scale = Vector3(0.038, 0.038, 0.038)
			knee.position = Vector3(side * 0.22, 0.11, 0.0)
			leg_pivot.add_child(knee)

			# Голень-коготь (резко вниз к полу)
			var tibia := MeshInstance3D.new()
			tibia.mesh = fang_mesh
			tibia.material_override = dark_chitin
			tibia.scale = Vector3(0.95, 2.1, 0.95)
			tibia.position = Vector3(side * 0.29, -0.05, 0.0)
			tibia.rotation.z = side * deg_to_rad(158.0)
			leg_pivot.add_child(tibia)

			_legs.append({
				"pivot": leg_pivot,
				"side": side,
				"index": i,
				"base_rot_y": side * leg_yaws[i],
			})


func _make_mandible(side: float, fang_mesh: CylinderMesh, mat: Material) -> Node3D:
	var piv := Node3D.new()
	piv.position = Vector3(side * 0.075, -0.03, -0.14)
	var fang := MeshInstance3D.new()
	fang.mesh = fang_mesh
	fang.material_override = mat
	fang.position = Vector3(-side * 0.02, -0.02, -0.08)
	fang.rotation = Vector3(deg_to_rad(-82.0), side * deg_to_rad(24.0), 0.0)
	piv.add_child(fang)
	return piv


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


# ─── Процедурная анимация лап, жвал и брюшка ──────────────────
func _process(delta: float) -> void:
	if state == State.DEAD or _body_pivot == null:
		return
	if not visible and state == State.IDLE:
		return

	_idle_t += delta
	var horiz_spd: float = Vector2(velocity.x, velocity.z).length()

	# Дыхание брюшка и пульсация ядовитой железы
	if _abdomen_pivot:
		var breath: float = sin(_idle_t * (5.5 if state == State.CHASE else 2.4))
		_abdomen_pivot.rotation.x = deg_to_rad(-4.0) + breath * 0.06
		_abdomen_pivot.scale = Vector3(1.0 + breath * 0.03, 1.0 - breath * 0.02, 1.0)

	# Анимация жвал
	var target_open: float = 0.0
	if _leap_phase == LeapPhase.WINDUP or _leap_phase == LeapPhase.AIR:
		target_open = 0.58
	elif state == State.ATTACK:
		target_open = 0.45
	elif state == State.CHASE:
		target_open = 0.14 + 0.08 * sin(_idle_t * 11.0)
	else:
		target_open = 0.04 * maxf(0.0, sin(_idle_t * 3.5))
	_mandible_open = lerpf(_mandible_open, target_open, minf(delta * 14.0, 1.0))
	if _mandible_l and _mandible_r:
		_mandible_l.rotation.y = _mandible_open
		_mandible_r.rotation.y = -_mandible_open

	# Позы тела и лап в прыжке vs бег по земле
	if _leap_phase == LeapPhase.WINDUP:
		_body_pivot.rotation.x = lerpf(_body_pivot.rotation.x, deg_to_rad(14.0), minf(delta * 16.0, 1.0))
		for leg in _legs:
			var piv: Node3D = leg["pivot"]
			var side: float = leg["side"]
			piv.rotation.z = lerpf(piv.rotation.z, side * 0.34, minf(delta * 16.0, 1.0))
			piv.rotation.y = lerpf(piv.rotation.y, float(leg["base_rot_y"]) - side * 0.22, minf(delta * 16.0, 1.0))
		return

	if _leap_phase == LeapPhase.AIR:
		var t: float = 1.0 - clampf(_leap_timer / LEAP_DURATION, 0.0, 1.0)
		_body_pivot.rotation.x = lerpf(deg_to_rad(22.0), deg_to_rad(-24.0), t)
		for leg in _legs:
			var piv: Node3D = leg["pivot"]
			var side: float = leg["side"]
			var idx: int = leg["index"]
			var spread: float = 0.55 if idx == 0 else (-0.25 if idx == 2 else 0.15)
			piv.rotation.y = lerpf(piv.rotation.y, float(leg["base_rot_y"]) + side * spread, minf(delta * 18.0, 1.0))
			piv.rotation.z = lerpf(piv.rotation.z, -side * 0.22, minf(delta * 18.0, 1.0))
		return

	# Наземная трипод-походка (чередование двух троек лап)
	_body_pivot.rotation.x = lerpf(_body_pivot.rotation.x, 0.0, minf(delta * 12.0, 1.0))
	if horiz_spd > 0.25:
		_walk_t += delta * clampf(horiz_spd * 4.4, 7.0, 22.0)
		var amp: float = clampf(horiz_spd / 4.2, 0.35, 1.0)
		_body_pivot.position.y = 0.28 + absf(sin(_walk_t)) * 0.03 * amp
		_body_pivot.rotation.z = sin(_walk_t) * 0.055 * amp
		for leg in _legs:
			var piv: Node3D = leg["pivot"]
			var side: float = leg["side"]
			var idx: int = leg["index"]
			var tripod_phase: float = PI if ((idx + (1 if side > 0.0 else 0)) % 2 == 1) else 0.0
			var ph: float = _walk_t + tripod_phase
			var stride: float = sin(ph) * 0.32 * amp
			var lift: float = maxf(0.0, cos(ph)) * 0.34 * amp
			piv.rotation.y = float(leg["base_rot_y"]) + stride * side
			piv.rotation.z = side * lift
	else:
		_body_pivot.position.y = lerpf(_body_pivot.position.y, 0.28 + sin(_idle_t * 2.4) * 0.01, minf(delta * 8.0, 1.0))
		_body_pivot.rotation.z = lerpf(_body_pivot.rotation.z, 0.0, minf(delta * 8.0, 1.0))
		for leg in _legs:
			var piv: Node3D = leg["pivot"]
			piv.rotation.y = lerpf(piv.rotation.y, float(leg["base_rot_y"]), minf(delta * 10.0, 1.0))
			piv.rotation.z = lerpf(piv.rotation.z, 0.0, minf(delta * 10.0, 1.0))


# ─── Эффекты замаха и удара через шейдер ──────────────────────
func _set_windup_glow(val: float) -> void:
	if _body_mat:
		_body_mat.set_shader_parameter("windup_glow", val)


func _play_windup_fx(duration: float) -> Tween:
	var tw := super(duration)
	tw.tween_method(_set_windup_glow, 0.0, 1.0, duration)
	return tw


func _play_strike_fx(hit: bool) -> void:
	_set_windup_glow(0.0)
	_mandible_open = 0.0
	super(hit)


func _play_cancel_fx() -> void:
	_set_windup_glow(0.0)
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


var _blind_left: float


func blind_by_flashlight(duration: float) -> void:
	if not NetUtil.is_authority() or is_network_puppet or state == State.DEAD:
		return
	_blind_left = maxf(_blind_left, duration)
	_leap_phase = LeapPhase.NONE
	if attack:
		attack.cancel()
	state = State.IDLE


func _physics_process(delta: float) -> void:
	if is_network_puppet or state == State.DEAD:
		return
	if _blind_left > 0.0:
		_blind_left = maxf(_blind_left - delta, 0.0)
		velocity.x = 0.0
		velocity.z = 0.0
		if not is_on_floor():
			velocity.y -= get_gravity().length() * delta
		move_and_slide()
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
		var target: Node3D = _get_target_player()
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
					_set_windup_glow(0.85)
					if _model:
						_model.scale = Vector3(1.18, 0.70, 1.16)


func _is_leap_cell_walkable(pos: Vector3) -> bool:
	if world_manager == null:
		return true
	var cx: int = roundi(pos.x)
	var cz: int = roundi(pos.z)
	if world_manager.has_method("is_cell_walkable_cached"):
		return world_manager.is_cell_walkable_cached(cx, cz, false)
	return world_manager.is_cell_walkable(cx, cz, false)


func _tick_leap(delta: float) -> void:
	_leap_timer -= delta
	var target: Node3D = _get_target_player()

	match _leap_phase:
		LeapPhase.WINDUP:
			velocity = Vector3.ZERO
			if target:
				var lead_pos: Vector3 = target.global_position + Vector3(_get_target_velocity(target).x, 0.0, _get_target_velocity(target).z) * 0.15
				var to_lead: Vector3 = lead_pos - global_position
				to_lead.y = 0.0
				if to_lead.length_squared() > 0.01:
					_leap_dir = to_lead.normalized()
					if visual:
						visual.rotation.y = atan2(-_leap_dir.x, -_leap_dir.z)

			if _leap_timer <= 0.0:
				var desired_dist: float = 4.0
				if target:
					var lead_pos: Vector3 = target.global_position + Vector3(_get_target_velocity(target).x, 0.0, _get_target_velocity(target).z) * 0.15
					var flat_vec := Vector2(lead_pos.x - global_position.x, lead_pos.z - global_position.z)
					desired_dist = maxf(flat_vec.length() - 0.35, 1.2)
				_leap_speed = clampf(desired_dist / LEAP_DURATION, LEAP_MIN_SPEED, LEAP_MAX_SPEED)
				_leap_phase = LeapPhase.AIR
				_leap_timer = LEAP_DURATION
				if SoundManager.instance != null:
					SoundManager.instance.play_3d("mite_leap", global_position, -2.0)
				if _model:
					_model.scale = Vector3(0.88, 1.15, 1.26)

		LeapPhase.AIR:
			var next_pos: Vector3 = global_position + _leap_dir * _leap_speed * delta
			if not _is_leap_cell_walkable(next_pos):
				_try_leap_bite(target, LEAP_LAND_HIT_RADIUS)
				_finish_leap_to_recovery()
				return

			# Отслеживаем высоту неровного пола под дугой прыжка
			var vy: float = 0.0
			if world_manager != null and world_manager.has_method("get_floor_height_at"):
				var floor_y: float = float(world_manager.call("get_floor_height_at", next_pos)) + spawn_height
				vy = clampf((floor_y - global_position.y) * 14.0, -8.0, 8.0)

			velocity = Vector3(_leap_dir.x * _leap_speed, vy, _leap_dir.z * _leap_speed)
			move_and_slide()

			var t: float = 1.0 - clampf(_leap_timer / LEAP_DURATION, 0.0, 1.0)
			if _model:
				_model.position.y = sin(t * PI) * 0.72

			if _try_leap_bite(target, LEAP_HIT_RADIUS):
				_finish_leap_to_recovery()
				return

			if _leap_timer <= 0.0:
				_try_leap_bite(target, LEAP_LAND_HIT_RADIUS)
				_finish_leap_to_recovery()

		LeapPhase.RECOVERY:
			velocity = Vector3.ZERO
			if _leap_timer <= 0.0:
				_leap_phase = LeapPhase.NONE
				_leap_cd = LEAP_COOLDOWN


func _get_target_velocity(target: Node3D) -> Vector3:
	if target != null and "velocity" in target:
		var raw_velocity: Variant = target.get("velocity")
		if raw_velocity is Vector3:
			return raw_velocity
	return Vector3.ZERO


func _apply_species_db_config(config: Dictionary) -> void:
	_leap_damage_mult = float(config.get("leap_damage_mult", 1.25))
	_leap_breach_bonus = float(config.get("leap_breach_bonus", 0.12))


func _leap_integrity_damage() -> float:
	var melee := attack as MeleeAttackComponent
	return melee.integrity_damage * _leap_damage_mult if melee != null else 9.0


func _leap_breach_chance() -> float:
	var melee := attack as MeleeAttackComponent
	return minf(melee.breach_chance + _leap_breach_bonus, 0.85) if melee != null else 0.35


func _try_leap_bite(target: Node3D, radius: float) -> bool:
	if _leap_hit_done or target == null or not is_instance_valid(target):
		return false
	var flat_dist: float = Vector2(
		target.global_position.x - global_position.x,
		target.global_position.z - global_position.z
	).length()
	if flat_dist > radius:
		return false

	var dmg: float = _leap_integrity_damage()
	var breach_ch: float = _leap_breach_chance()
	var kb: float = 3.5
	if attack is MeleeAttackComponent:
		var m := attack as MeleeAttackComponent
		kb = maxf(m.knockback_force, 3.0)

	var local_player: PlayerController = target as PlayerController
	if local_player != null:
		if kb > 0.0:
			local_player.apply_knockback(_leap_dir * kb)
		if local_player.survival != null:
			var breached: bool = local_player.survival.roll_breach(breach_ch)
			local_player.survival.take_suit_hit(dmg, breached)
			local_player.status_message.emit(
				"Клещ в прыжке прокусил скафандр: ПРОБОИНА!" if breached else "Клещ вцепился в скафандр в прыжке!",
				1.6
			)
	elif target.has_method("is_network_target_valid") and bool(target.call("is_network_target_valid")):
		var target_peer_id: int = int(target.get("peer_id")) if "peer_id" in target else 0
		if target_peer_id <= 1 or not NetUtil.is_authority() or NetUtil.is_offline():
			return false
		Net.send_player_hit(target_peer_id, dmg, breach_ch, _leap_dir * kb,
			"Клещ вцепился в скафандр в прыжке!",
			"Клещ в прыжке прокусил скафандр: ПРОБОИНА!")
	else:
		return false

	_leap_hit_done = true
	_play_strike_fx(true)
	return true


func _finish_leap_to_recovery() -> void:
	_leap_phase = LeapPhase.RECOVERY
	_leap_timer = LEAP_RECOVERY_HIT if _leap_hit_done else LEAP_RECOVERY_MISS
	_set_windup_glow(0.0)
	if _model:
		_model.scale = Vector3.ONE
		_model.position.y = 0.0


func _on_died() -> void:
	_leap_phase = LeapPhase.NONE
	if _model:
		_model.scale = Vector3.ONE
		_model.position.y = 0.0
	_set_windup_glow(0.0)
	if _body_mat:
		_body_mat.set_shader_parameter("dead_factor", 1.0)
	# Поджимаем лапы внутрь (поза мёртвого членистоногого)
	for leg in _legs:
		var piv: Node3D = leg["pivot"]
		var side: float = leg["side"]
		piv.rotation.z = -side * 0.65
	super._on_died()


func _get_target_player() -> Node3D:
	if perception != null and perception.target != null and is_instance_valid(perception.target):
		return perception.target
	return null

