class_name CaveBat extends EnemyBase
# Пещерный нетопырь (уровень -1): летающий, быстрее клеща, света не боится,
# удар сильно отталкивает игрока.

const BAT_SKIN_SHADER: Shader = preload("res://shaders/cave_bat_skin.gdshader")

var _body_mat: ShaderMaterial
var _membrane_mat: ShaderMaterial
var _body_pivot: Node3D
var _wing_l: Node3D
var _wing_r: Node3D
var _wing_l_tip: Node3D
var _wing_r_tip: Node3D
var _ear_l: Node3D
var _ear_r: Node3D
var _flap_t: float = 0.0
var _ear_t: float = 0.0
var _bank_roll: float = 0.0
var _dive_pitch: float = 0.0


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


# ─── Визуал под ПК: двусуставные перепончатые крылья, уши-локаторы, эхо-железа ───
func _build_model(root: Node3D) -> void:
	_flap_t = randf() * TAU
	_ear_t = randf() * TAU

	_body_mat = ShaderMaterial.new()
	_body_mat.shader = BAT_SKIN_SHADER
	_body_mat.set_shader_parameter("is_membrane", 0.0)
	_body_mat.set_shader_parameter("dead_factor", 0.0)

	_membrane_mat = ShaderMaterial.new()
	_membrane_mat.shader = BAT_SKIN_SHADER
	_membrane_mat.set_shader_parameter("is_membrane", 1.0)
	_membrane_mat.set_shader_parameter("dead_factor", 0.0)

	var bone_mat := StandardMaterial3D.new()
	bone_mat.albedo_color = Color(0.24, 0.19, 0.24)
	bone_mat.roughness = 0.55

	var eye_mat := StandardMaterial3D.new()
	eye_mat.albedo_color = Color(1.0, 0.72, 0.12)
	eye_mat.roughness = 0.15
	eye_mat.emission_enabled = true
	eye_mat.emission = Color(1.0, 0.72, 0.12)
	eye_mat.emission_energy_multiplier = 2.2

	var gland_mat := StandardMaterial3D.new()
	gland_mat.albedo_color = Color(0.32, 0.76, 0.96)
	gland_mat.roughness = 0.2
	gland_mat.emission_enabled = true
	gland_mat.emission = Color(0.32, 0.76, 0.96)
	gland_mat.emission_energy_multiplier = 0.75

	var sph := SphereMesh.new()
	sph.radial_segments = 14
	sph.rings = 8

	var ear_mesh := CylinderMesh.new()
	ear_mesh.top_radius = 0.004
	ear_mesh.bottom_radius = 0.042
	ear_mesh.height = 0.17
	ear_mesh.radial_segments = 6

	var claw_mesh := CylinderMesh.new()
	claw_mesh.top_radius = 0.003
	claw_mesh.bottom_radius = 0.012
	claw_mesh.height = 0.10
	claw_mesh.radial_segments = 6

	_body_pivot = Node3D.new()
	_body_pivot.name = "BodyPivot"
	root.add_child(_body_pivot)

	# Торс + сутулая спина
	var torso := MeshInstance3D.new()
	torso.mesh = sph
	torso.material_override = _body_mat
	torso.scale = Vector3(0.18, 0.15, 0.28)
	_body_pivot.add_child(torso)

	var chest := MeshInstance3D.new()
	chest.mesh = sph
	chest.material_override = _body_mat
	chest.scale = Vector3(0.20, 0.16, 0.16)
	chest.position = Vector3(0.0, 0.02, -0.10)
	_body_pivot.add_child(chest)

	# Эхо-железа на горле (связь с лутом bat_echo_gland)
	var gland := MeshInstance3D.new()
	gland.mesh = sph
	gland.material_override = gland_mat
	gland.scale = Vector3(0.065, 0.048, 0.065)
	gland.position = Vector3(0.0, -0.08, -0.17)
	_body_pivot.add_child(gland)

	# Голова и вытянутая морда
	var head := MeshInstance3D.new()
	head.mesh = sph
	head.material_override = _body_mat
	head.scale = Vector3(0.12, 0.10, 0.12)
	head.position = Vector3(0.0, 0.04, -0.27)
	_body_pivot.add_child(head)

	var snout := MeshInstance3D.new()
	snout.mesh = sph
	snout.material_override = _body_mat
	snout.scale = Vector3(0.065, 0.055, 0.09)
	snout.position = Vector3(0.0, 0.02, -0.35)
	_body_pivot.add_child(snout)

	# Глаза, клыки и острые уши-локаторы
	var fang_mat := StandardMaterial3D.new()
	fang_mat.albedo_color = Color(0.86, 0.83, 0.78)
	fang_mat.roughness = 0.25

	for sx in [-1.0, 1.0]:
		var eye := MeshInstance3D.new()
		eye.mesh = sph
		eye.material_override = eye_mat
		eye.scale = Vector3(0.028, 0.026, 0.026)
		eye.position = Vector3(sx * 0.052, 0.065, -0.35)
		_body_pivot.add_child(eye)

		var fang := MeshInstance3D.new()
		fang.mesh = claw_mesh
		fang.material_override = fang_mat
		fang.scale = Vector3(0.65, 0.48, 0.65)
		fang.position = Vector3(sx * 0.026, -0.02, -0.39)
		fang.rotation.x = deg_to_rad(170.0)
		_body_pivot.add_child(fang)

		var ear_piv := Node3D.new()
		ear_piv.position = Vector3(sx * 0.065, 0.11, -0.25)
		ear_piv.rotation = Vector3(deg_to_rad(14.0), 0.0, -sx * deg_to_rad(26.0))
		var ear := MeshInstance3D.new()
		ear.mesh = ear_mesh
		ear.material_override = _body_mat
		ear.position = Vector3(0.0, 0.07, 0.0)
		ear_piv.add_child(ear)
		_body_pivot.add_child(ear_piv)
		if sx < 0.0:
			_ear_l = ear_piv
		else:
			_ear_r = ear_piv

		# Задние лапки-когти
		var foot := MeshInstance3D.new()
		foot.mesh = claw_mesh
		foot.material_override = bone_mat
		foot.position = Vector3(sx * 0.065, -0.05, 0.28)
		foot.rotation.x = deg_to_rad(75.0)
		_body_pivot.add_child(foot)

	# Двусуставные перепончатые крылья (отрываются киркой)
	var wing_l_data: Dictionary = _build_wing(-1.0, bone_mat, claw_mesh)
	_wing_l = wing_l_data["shoulder"]
	_wing_l_tip = wing_l_data["tip"]
	_body_pivot.add_child(_wing_l)

	var wing_r_data: Dictionary = _build_wing(1.0, bone_mat, claw_mesh)
	_wing_r = wing_r_data["shoulder"]
	_wing_r_tip = wing_r_data["tip"]
	_body_pivot.add_child(_wing_r)


func _build_wing(side: float, bone_mat: Material, claw_mesh: CylinderMesh) -> Dictionary:
	var shoulder := Node3D.new()
	shoulder.name = "Wing_%s" % ("R" if side > 0.0 else "L")
	shoulder.position = Vector3(side * 0.12, 0.05, -0.04)
	shoulder.set_meta("detachable_limb", true)

	# Плечевая кость (внутренний сегмент)
	var arm_mesh := CylinderMesh.new()
	arm_mesh.top_radius = 0.014
	arm_mesh.bottom_radius = 0.018
	arm_mesh.height = 0.34
	arm_mesh.radial_segments = 6

	var arm := MeshInstance3D.new()
	arm.mesh = arm_mesh
	arm.material_override = bone_mat
	arm.position = Vector3(side * 0.17, 0.0, -0.03)
	arm.rotation.z = -side * deg_to_rad(90.0)
	arm.rotation.y = side * deg_to_rad(10.0)
	shoulder.add_child(arm)

	# Внутренняя перепонка
	var inner_mem := MeshInstance3D.new()
	inner_mem.mesh = _build_wing_membrane_mesh(side, true)
	inner_mem.material_override = _membrane_mat
	shoulder.add_child(inner_mem)

	# Внешний сустав (кисть крыла)
	var tip := Node3D.new()
	tip.name = "WingTip"
	tip.position = Vector3(side * 0.34, 0.0, -0.06)
	shoulder.add_child(tip)

	# Коготь-шпора на сгибе крыла
	var spur := MeshInstance3D.new()
	spur.mesh = claw_mesh
	spur.material_override = bone_mat
	spur.scale = Vector3(0.75, 0.65, 0.75)
	spur.position = Vector3(0.0, 0.02, -0.04)
	spur.rotation.x = deg_to_rad(-55.0)
	tip.add_child(spur)

	# Костяные лучи-пальцы крыла
	var finger_specs: Array = [
		[Vector3(side * 0.22, 0.0, -0.03), 0.44, -side * 90.0, side * 8.0],
		[Vector3(side * 0.16, 0.0, 0.09), 0.38, -side * 90.0, -side * 28.0],
		[Vector3(side * 0.08, 0.0, 0.15), 0.32, -side * 90.0, -side * 58.0],
	]
	for spec in finger_specs:
		var fmesh := CylinderMesh.new()
		fmesh.top_radius = 0.005
		fmesh.bottom_radius = 0.011
		fmesh.height = float(spec[1])
		fmesh.radial_segments = 5
		var f := MeshInstance3D.new()
		f.mesh = fmesh
		f.material_override = bone_mat
		f.position = spec[0]
		f.rotation = Vector3(0.0, deg_to_rad(float(spec[3])), deg_to_rad(float(spec[2])))
		tip.add_child(f)

	# Внешняя зубчатая перепонка
	var outer_mem := MeshInstance3D.new()
	outer_mem.mesh = _build_wing_membrane_mesh(side, false)
	outer_mem.material_override = _membrane_mat
	tip.add_child(outer_mem)

	return { "shoulder": shoulder, "tip": tip }


static func _build_wing_membrane_mesh(side: float, inner: bool) -> ArrayMesh:
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()
	var idx := PackedInt32Array()

	if inner:
		# Трапеция с выгнутой задней кромкой между телом и сгибом крыла
		verts = PackedVector3Array([
			Vector3(0.0, 0.0, -0.02),
			Vector3(side * 0.34, 0.0, -0.06),
			Vector3(side * 0.30, -0.01, 0.24),
			Vector3(side * 0.14, 0.01, 0.18),
			Vector3(0.0, -0.01, 0.24),
		])
		uvs = PackedVector2Array([
			Vector2(0.0, 0.0), Vector2(1.0, 0.0),
			Vector2(1.0, 1.0), Vector2(0.5, 0.8), Vector2(0.0, 1.0),
		])
		idx = PackedInt32Array([0, 1, 3, 1, 2, 3, 0, 3, 4])
	else:
		# Зубчатый веер внешней части крыла (3 лопасти между пальцами)
		verts = PackedVector3Array([
			Vector3(0.0, 0.0, 0.0),
			Vector3(side * 0.44, 0.0, -0.07),
			Vector3(side * 0.32, -0.01, 0.19),
			Vector3(side * 0.20, 0.01, 0.16),
			Vector3(side * 0.16, -0.01, 0.30),
			Vector3(side * 0.04, 0.01, 0.22),
			Vector3(-side * 0.04, -0.01, 0.30),
		])
		uvs = PackedVector2Array([
			Vector2(0.0, 0.0), Vector2(1.0, 0.0), Vector2(0.8, 0.7),
			Vector2(0.5, 0.55), Vector2(0.4, 1.0), Vector2(0.2, 0.75), Vector2(0.0, 1.0),
		])
		idx = PackedInt32Array([0, 1, 2, 0, 2, 3, 0, 3, 4, 0, 4, 5, 0, 5, 6])

	for _i in range(verts.size()):
		norms.append(Vector3.UP)

	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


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


# Пикирование при атаке (опускается чуть ниже к визору игрока)
func _on_state_changed_fx(_old_state: State, new_state: State) -> void:
	if movement is FlyingMovementComponent:
		var fly := movement as FlyingMovementComponent
		fly.height_offset = -0.18 if new_state == State.ATTACK else 0.0


func _process(delta: float) -> void:
	if state == State.DEAD or _wing_l == null:
		return
	if not visible and state == State.IDLE:
		return

	# Двухфазный взмах: внешняя часть крыла запаздывает, имитируя взмах перепонки
	var flap_speed: float = 16.0 if state == State.IDLE else (30.0 if state == State.ATTACK else 24.0)
	_flap_t += delta * flap_speed
	var a_shoulder: float = sin(_flap_t) * 0.68
	var a_tip: float = sin(_flap_t - 0.75) * 0.58 - 0.12
	_wing_l.rotation.z = -a_shoulder
	_wing_r.rotation.z = a_shoulder
	if entity_possessed and state == State.ATTACK:
		_wing_l.rotation.z = -0.9
		_wing_r.rotation.z = 0.15
	if _wing_l_tip and _wing_r_tip:
		_wing_l_tip.rotation.z = -a_tip
		_wing_r_tip.rotation.z = a_tip

	# Крен в поворотах/стрейфе и тангаж при погоне/пикировании
	if _body_pivot and visual:
		var local_vel: Vector3 = visual.global_transform.basis.inverse() * velocity
		var target_bank: float = clampf(-local_vel.x * 0.14, -0.52, 0.52)
		var target_pitch: float = -0.28 if state == State.ATTACK else clampf(local_vel.z * 0.06, -0.24, 0.18)
		_bank_roll = lerpf(_bank_roll, target_bank, minf(delta * 10.0, 1.0))
		_dive_pitch = lerpf(_dive_pitch, target_pitch, minf(delta * 10.0, 1.0))
		_body_pivot.rotation.z = _bank_roll
		_body_pivot.rotation.x = _dive_pitch
		# Лёгкая противофазная качка корпуса от взмахов
		_body_pivot.position.y = -sin(_flap_t) * 0.035

	# Подёргивание ушей-локаторов
	_ear_t += delta * (4.5 if state == State.IDLE else 9.0)
	if _ear_l and _ear_r:
		var tw_l: float = sin(_ear_t) * 0.14
		var tw_r: float = cos(_ear_t * 1.17) * 0.14
		_ear_l.rotation.x = deg_to_rad(14.0) + tw_l
		_ear_r.rotation.x = deg_to_rad(14.0) + tw_r


func _on_died() -> void:
	if _body_mat:
		_body_mat.set_shader_parameter("dead_factor", 1.0)
	if _membrane_mat:
		_membrane_mat.set_shader_parameter("dead_factor", 1.0)
	# Складываем крылья при падении
	if _wing_l and _wing_r:
		_wing_l.rotation.z = 0.45
		_wing_r.rotation.z = -0.45
	if _wing_l_tip and _wing_r_tip:
		_wing_l_tip.rotation.z = 0.85
		_wing_r_tip.rotation.z = -0.85
	super._on_died()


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

