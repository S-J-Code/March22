class_name CaveBat extends EnemyBase
# Пещерный нетопырь (уровень -1): летающий, быстрее клеща, света не боится,
# удар сильно отталкивает игрока.

var _wing_l: Node3D
var _wing_r: Node3D
var _flap_t: float = 0.0


func _init() -> void:
	death_sound_id = "bat_die"
	enemy_id = "cave_bat"
	corpse_display_name = "Пещерный нетопырь"
	xp_reward = 35
	center_offset = 0.0
	spawn_height = 0.7
	move_speed_factor = 1.40
	direct_chase_range = 9.0
	hit_knockback = 4.0
	cooldown_strafe_speed_factor = 0.80
	cooldown_preferred_dist_mult = 1.35
	windup_lunge_speed_factor = 0.35


func _build_collision() -> void:
	_add_capsule_collision(0.35, 0.9, 0.0)


func get_gore_spec() -> Dictionary:
	return {
		"blood_color": Color(0.58, 0.07, 0.14),
		"emit_color": Color.BLACK,
		"emit_energy": 0.0,
		"flesh_color": Color(0.32, 0.22, 0.36),
		"chunk_count": 3,
	}


func _build_model(root: Node3D) -> void:
	_flap_t = randf() * TAU
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.16, 0.12, 0.15)
	mat.roughness = 0.9

	var sph := SphereMesh.new()
	sph.radial_segments = 8
	sph.rings = 4

	var body := MeshInstance3D.new()
	body.mesh = sph
	body.material_override = mat
	body.scale = Vector3(0.22, 0.18, 0.3)
	root.add_child(body)

	var head := MeshInstance3D.new()
	head.mesh = sph
	head.material_override = mat
	head.scale = Vector3(0.14, 0.12, 0.13)
	head.position = Vector3(0, 0.03, -0.3)
	root.add_child(head)

	var eye_mat := StandardMaterial3D.new()
	eye_mat.albedo_color = Color(1.0, 0.7, 0.1)
	eye_mat.emission_enabled = true
	eye_mat.emission = Color(1.0, 0.7, 0.1)
	eye_mat.emission_energy_multiplier = 2.0
	for sx in [-1.0, 1.0]:
		var eye := MeshInstance3D.new()
		eye.mesh = sph
		eye.material_override = eye_mat
		eye.scale = Vector3(0.035, 0.035, 0.035)
		eye.position = Vector3(sx * 0.05, 0.06, -0.39)
		root.add_child(eye)

	var wing_mesh := BoxMesh.new()
	wing_mesh.size = Vector3(0.55, 0.02, 0.32)
	_wing_l = Node3D.new()
	_wing_l.position = Vector3(-0.12, 0.05, 0.0)
	_wing_l.set_meta("detachable_limb", true)
	root.add_child(_wing_l)
	_wing_r = Node3D.new()
	_wing_r.position = Vector3(0.12, 0.05, 0.0)
	_wing_r.set_meta("detachable_limb", true)
	root.add_child(_wing_r)
	for pair in [[_wing_l, -0.28], [_wing_r, 0.28]]:
		var w := MeshInstance3D.new()
		w.mesh = wing_mesh
		w.material_override = mat
		w.position = Vector3(pair[1], 0.0, 0.0)
		(pair[0] as Node3D).add_child(w)


func _create_components() -> void:
	health = HealthComponent.new()
	health.max_health = 12.0
	_add_component(health, "Health")

	var fly := FlyingMovementComponent.new()
	fly.hover_height = 0.7
	fly.turn_speed = 16.0
	movement = fly
	_add_component(movement, "Movement")

	perception = PerceptionComponent.new()
	perception.aggro_range = 14.0
	perception.lose_range = 28.0
	perception.close_sense_range = 8.0
	_add_component(perception, "Perception")

	var melee := MeleeAttackComponent.new()
	melee.attack_range = 1.4
	melee.cooldown = 1.6
	melee.windup_time = 0.3
	melee.integrity_damage = 4.0
	melee.breach_chance = 0.15
	melee.knockback_force = 6.0
	melee.hit_text = "Нетопырь бьёт по скафандру!"
	melee.breach_text = "Нетопырь пробил скафандр: ПРОБОИНА!"
	attack = melee
	_add_component(attack, "Attack")


func _on_state_changed_fx(_old_state: State, new_state: State) -> void:
	if new_state == State.CHASE or new_state == State.ATTACK:
		if SoundManager.instance != null:
			SoundManager.instance.play_3d("bat_chirp", global_position, -4.0, 0.12, 900)


func _process(delta: float) -> void:
	if state == State.DEAD or _wing_l == null:
		return
	if not visible and state == State.IDLE:
		return
	_flap_t += delta * (20.0 if state == State.IDLE else 28.0)
	var a: float = sin(_flap_t) * 0.7
	_wing_l.rotation.z = -a
	_wing_r.rotation.z = a


func get_loot_table() -> Array[Dictionary]:
	var wing := InventoryComponent.make_loot_item(
		"bat_wing", "Перепонка крыла", "WNG", Color(0.38, 0.30, 0.45), 0.06,
		"Эластичная кожаная мембрана летучей твари.",
		"Очень тонкая, но герметичная ткань, способная удерживать перепад давления.",
		"Подходит для изготовления герметизирующих заплаток."
	)
	var gland := InventoryComponent.make_loot_item(
		"bat_echo_gland", "Эхо-железа", "ECH", Color(0.4, 0.75, 0.95), 0.10,
		"Орган ультразвуковой навигации.",
		"Тёплая биолюминесцентная железа, реагирующая на вибрации породы.",
		"Компонент для инъектора «Био-эхолокатор»."
	)
	return [
		{ "item": wing, "min": 1, "max": 1, "chance": 0.50 },
		{ "item": gland, "min": 1, "max": 1, "chance": 0.25 },
	]
