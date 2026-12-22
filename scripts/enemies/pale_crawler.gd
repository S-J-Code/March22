class_name PaleCrawler extends EnemyBase
# Слепыш-ползун (уровень -1, дальнее кольцо): слепой падальщик, который идёт
# ТОЛЬКО на звук. В покое лежит распластанным, как труп; услышав шум от бура,
# спринта, лазера, динамита или упавшего файера — ползёт по find_path() к точке
# шума, обнюхивает её sniff_time секунд и уползает домой. Прямой луч фонаря
# даёт короткий мини-стан (не бегство), а вплотную он бьёт рывком-прыжком.
#
# Инварианты: никаких raycast'ов для сенсоров (слух — события NoiseBus, LOS
# фонаря — has_grid_los), смерть только через HealthComponent, VFX — только
# вне headless.

signal codex_hint_reached()

const SKIN_SHADER: Shader = preload("res://shaders/pale_crawler_skin.gdshader")
const SCUTTLE_SOUND_ID: String = "crawler_scuttle"
const DEFAULT_SCUTTLE_CADENCE: float = 0.28
const TRAIL_MAX: int = 8
const TRAIL_SPACING: float = 0.9
const TRAIL_LIFETIME: float = 20.0
const LIGHT_CHECK_INTERVAL: float = 0.15
const CRIT_HEAD_SHARE: float = 0.5
const GAIT_PERIOD: float = 0.56
const GAIT_GRIP: float = 0.42

@export var light_flinch_time: float = 0.6
@export var light_flinch_cooldown: float = 4.5
@export var leap_range: float = 2.0
@export var leap_speed: float = 10.5
@export var scuttle_cadence: float = DEFAULT_SCUTTLE_CADENCE
@export var codex_hint: String = "Что-то ползёт на звук..."
@export var trail_enabled: bool = true

# ─── Материалы ────────────────────────────────────────────────
var _skin_mat: ShaderMaterial
var _bone_mat: StandardMaterial3D
var _mouth_mat: StandardMaterial3D
var _mucus_mat: StandardMaterial3D
var _cloth_mat: StandardMaterial3D
var _metal_mat: StandardMaterial3D
var _reflect_mat: StandardMaterial3D

# ─── Модель ───────────────────────────────────────────────────
var _torso_pivot: Node3D
var _torso_mesh: MeshInstance3D
var _head_pivot: Node3D
var _jaw: Node3D
var _second_mouth: Node3D
var _helmet_shard: Node3D
var _spine_bones: Array[Node3D] = []
var _ribs: Array[Node3D] = []
var _legs: Array[Node3D] = []
var _hands: Array[Node3D] = []
var _fingers: Array[Node3D] = []
var _cloth_scraps: Array[Node3D] = []
var _drool_strings: Array[Node3D] = []
var _leg_rest: Array[float] = []

# ─── Анимация ─────────────────────────────────────────────────
var _anim_t: float = 0.0
var _gait_phase: float = 0.0
var _gait_burst: float = 0.0
var _breath_phase: float = 0.0
var _last_step_sfx: float = 0.0
var _twitch_timer: float = 2.0
var _sniff_t: float = 0.0
var _leap_pose_tween: Tween
var _windup_pose: float = 0.0
var _landing_pose: float = 0.0
var _hit_pose: float = 0.0

# ─── Реакция на свет ──────────────────────────────────────────
var _flinch_left: float = 0.0
var _flinch_cd: float = 0.0
var _light_check_cd: float = 0.0
var light_flinches: int = 0

# ─── Следы ползания ───────────────────────────────────────────
var _trail_pool: Array[MeshInstance3D] = []
var _trail_idx: int = 0
var _trail_life: PackedFloat32Array = PackedFloat32Array()
var _last_trail_pos: Vector3 = Vector3.ZERO

# ─── UX ───────────────────────────────────────────────────────
var _encounter_announced: bool = false


func _init() -> void:
	enemy_id = "pale_crawler"
	death_sound_id = "crawler_death_rattle"
	corpse_display_name = "Слепыш-ползун"
	xp_reward = 45
	center_offset = 0.28
	spawn_height = 0.02
	# В покое лежит — бродить не нужно (тишина тоже часть хоррора).
	wander_enabled = false
	cooldown_strafe_speed_factor = 0.45
	cooldown_preferred_dist_mult = 1.10
	windup_lunge_speed_factor = 0.0
	investigate_arrive_dist = 1.3


func _build_collision() -> void:
	_add_capsule_collision(0.32, 0.44, 0.24)


# ═══════════════════════════════════════════════════════════════
#  Модель: приземистый торс, вывернутая голова, 4 «паучьи» конечности
# ═══════════════════════════════════════════════════════════════
func _build_model(root: Node3D) -> void:
	_make_materials()
	_build_torso(root)
	_build_head()
	_build_legs()
	_build_clothes()
	_build_trail_pool(root)
	_apply_idle_pose()


func _make_materials() -> void:
	_skin_mat = ShaderMaterial.new()
	_skin_mat.shader = SKIN_SHADER
	_skin_mat.set_shader_parameter("albedo_pale", Color(0.70, 0.67, 0.59))
	_skin_mat.set_shader_parameter("albedo_bruise", Color(0.36, 0.31, 0.34))
	_skin_mat.set_shader_parameter("blood_tint", Color(0.28, 0.05, 0.06))
	_skin_mat.set_shader_parameter("wetness", 0.62)
	_skin_mat.set_shader_parameter("pulse_speed", 1.8)

	_bone_mat = _std_mat(Color(0.82, 0.78, 0.68), 0.42, 0.0)
	_mouth_mat = _std_mat(Color(0.17, 0.02, 0.03), 0.10, 0.0)
	_mouth_mat.emission_enabled = true
	_mouth_mat.emission = Color(0.55, 0.06, 0.07)
	_mouth_mat.emission_energy_multiplier = 0.15
	_mucus_mat = _std_mat(Color(0.34, 0.19, 0.16), 0.12, 0.0)
	_mucus_mat.clearcoat_enabled = true
	_mucus_mat.clearcoat = 0.65
	_mucus_mat.clearcoat_roughness = 0.12
	_cloth_mat = _std_mat(Color(0.49, 0.31, 0.18), 0.90, 0.0)
	_metal_mat = _std_mat(Color(0.24, 0.26, 0.28), 0.45, 0.72)
	_reflect_mat = _std_mat(Color(0.78, 0.86, 0.94), 0.35, 0.1)
	_reflect_mat.emission_enabled = true
	_reflect_mat.emission = Color(0.72, 0.82, 0.94)
	_reflect_mat.emission_energy_multiplier = 0.12


static func _std_mat(col: Color, rough: float, metal: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.roughness = rough
	m.metallic = metal
	return m


static func _sphere_mesh(radius: float, height: float, segs: int = 16, rings: int = 8) -> SphereMesh:
	var m := SphereMesh.new()
	m.radius = radius
	m.height = height
	m.radial_segments = segs
	m.rings = rings
	return m


static func _cyl_mesh(top_r: float, bottom_r: float, height: float, segs: int = 12) -> CylinderMesh:
	var m := CylinderMesh.new()
	m.top_radius = top_r
	m.bottom_radius = bottom_r
	m.height = height
	m.radial_segments = segs
	m.rings = 1
	return m


static func _box_mesh(size: Vector3) -> BoxMesh:
	var m := BoxMesh.new()
	m.size = size
	return m


func _mesh(parent: Node3D, mesh: Mesh, mat: Material, pos: Vector3 = Vector3.ZERO,
		rot: Vector3 = Vector3.ZERO, scl: Vector3 = Vector3.ONE) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	mi.rotation = rot
	mi.scale = scl
	parent.add_child(mi)
	return mi


func _build_torso(root: Node3D) -> void:
	_torso_pivot = Node3D.new()
	_torso_pivot.name = "TorsoPivot"
	root.add_child(_torso_pivot)

	# Вытянутый торс вдоль оси Z (модель смотрит в -Z), чуть вогнутый снизу.
	_torso_mesh = _mesh(_torso_pivot, _sphere_mesh(0.5, 1.0), _skin_mat,
		Vector3(0.0, 0.30, 0.02), Vector3.ZERO, Vector3(0.30, 0.18, 0.52))
	_mesh(_torso_pivot, _sphere_mesh(0.5, 1.0), _skin_mat,
		Vector3(0.0, 0.222, -0.02), Vector3.ZERO, Vector3(0.24, 0.11, 0.40))

	# Позвоночник: 6 выступающих позвонков вдоль спины (ссылки нужны GoreFX).
	var spine := Node3D.new()
	spine.name = "SpineRidge"
	_torso_pivot.add_child(spine)
	for i in range(6):
		var t: float = float(i) / 5.0
		var bone := Node3D.new()
		bone.name = "Spine%d" % i
		bone.position = Vector3(0.0, 0.392 + sin(t * PI) * 0.018, -0.20 + t * 0.42)
		bone.rotation.x = -0.35
		bone.set_meta("detachable_limb", true)
		spine.add_child(bone)
		_mesh(bone, _sphere_mesh(0.5, 1.0, 10, 6), _bone_mat, Vector3.ZERO, Vector3.ZERO,
			Vector3(0.042, 0.028, 0.050))
		_spine_bones.append(bone)

	# Рёбра: 3 пары тонких костей, проступающих сквозь кожу по бокам.
	for i in range(3):
		for side in [-1.0, 1.0]:
			var rib := Node3D.new()
			rib.name = "Rib%d_%s" % [i, "L" if side < 0.0 else "R"]
			rib.position = Vector3(side * 0.135, 0.285, -0.13 + float(i) * 0.13)
			rib.rotation = Vector3(0.25, 0.0, side * 1.25)
			_torso_pivot.add_child(rib)
			_mesh(rib, _cyl_mesh(0.009, 0.013, 0.20, 8), _bone_mat, Vector3(0.0, 0.10, 0.0))
			_ribs.append(rib)


func _build_head() -> void:
	# Голова посажена низко и спереди, вывернута на 180° (крабья посадка).
	_head_pivot = Node3D.new()
	_head_pivot.name = "HeadPivot"
	_head_pivot.position = Vector3(0.0, 0.265, -0.33)
	_head_pivot.rotation = Vector3(-0.15, PI, 0.0)
	_head_pivot.set_meta("detachable_limb", true)
	_torso_pivot.add_child(_head_pivot)

	_mesh(_head_pivot, _sphere_mesh(0.5, 1.0), _skin_mat, Vector3.ZERO, Vector3.ZERO,
		Vector3(0.17, 0.13, 0.20))

	# Гладкое лицо без глаз — лишь две тёмные вмятины.
	for side in [-1.0, 1.0]:
		_mesh(_head_pivot, _sphere_mesh(0.5, 1.0, 10, 6), _mouth_mat,
			Vector3(side * 0.055, 0.012, 0.168), Vector3.ZERO, Vector3(0.036, 0.024, 0.016))

	# Пасть: поперечная щель + отвисшая нижняя челюсть.
	_mesh(_head_pivot, _box_mesh(Vector3(0.15, 0.016, 0.045)), _mouth_mat,
		Vector3(0.0, -0.026, 0.172), Vector3(0.20, 0.0, 0.0))
	_jaw = Node3D.new()
	_jaw.name = "Jaw"
	_jaw.position = Vector3(0.0, -0.044, 0.16)
	_jaw.rotation.x = 0.35
	_head_pivot.add_child(_jaw)
	_mesh(_jaw, _sphere_mesh(0.5, 1.0, 12, 6), _skin_mat, Vector3(0.0, -0.014, 0.022),
		Vector3.ZERO, Vector3(0.125, 0.036, 0.080))
	for i in range(4):
		_mesh(_jaw, _cyl_mesh(0.002, 0.005, 0.024, 6), _bone_mat,
			Vector3(-0.045 + float(i) * 0.03, 0.014, 0.082), Vector3(0.25, 0.0, 0.0))

	# Две глянцевые нити слюны между пастью и челюстью.
	for i in range(2):
		var drool := _mesh(_head_pivot, _cyl_mesh(0.0035, 0.0022, 0.06, 5), _mucus_mat,
			Vector3(-0.03 + float(i) * 0.06, -0.05, 0.185), Vector3.ZERO, Vector3(0.9, 1.0, 0.9))
		_drool_strings.append(drool)

	# Вторая пасть: вертикальная щель на затылке/шее — главный акцент.
	_second_mouth = Node3D.new()
	_second_mouth.name = "SecondMouth"
	_second_mouth.position = Vector3(0.0, 0.005, -0.175)
	_torso_pivot.add_child(_second_mouth)
	_mesh(_second_mouth, _sphere_mesh(0.5, 1.0, 12, 6), _skin_mat, Vector3.ZERO, Vector3.ZERO,
		Vector3(0.055, 0.090, 0.045))
	_mesh(_second_mouth, _box_mesh(Vector3(0.012, 0.135, 0.03)), _mouth_mat,
		Vector3(0.0, 0.0, -0.020), Vector3.ZERO)
	for i in range(3):
		_mesh(_second_mouth, _cyl_mesh(0.002, 0.004, 0.02, 6), _bone_mat,
			Vector3(-0.012 + float(i) * 0.012, 0.05 - float(i) * 0.045, -0.032),
			Vector3(-1.3, 0.0, 0.0))
	if not _headless():
		_build_mouth_steam()


func _build_mouth_steam() -> void:
	var fx := GPUParticles3D.new()
	fx.name = "MouthSteam"
	fx.amount = 6
	fx.lifetime = 1.1
	fx.local_coords = false
	fx.emitting = true
	fx.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	fx.visibility_aabb = AABB(Vector3(-1.0, -1.0, -2.0), Vector3(2.0, 2.0, 4.0))

	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = 0.02
	pm.direction = Vector3(0.0, 0.6, -1.0)
	pm.spread = 35.0
	pm.initial_velocity_min = 0.05
	pm.initial_velocity_max = 0.18
	pm.gravity = Vector3(0.0, 0.12, 0.0)
	pm.scale_min = 0.5
	pm.scale_max = 1.4
	fx.process_material = pm

	var quad := QuadMesh.new()
	quad.size = Vector2(0.07, 0.07)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.62, 0.64, 0.66, 0.14)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	quad.material = mat
	fx.draw_pass_1 = quad
	_second_mouth.add_child(fx)


func _build_legs() -> void:
	# 4 «паучьи» конечности: задние на 25% длиннее передних, колени выгнуты вверх.
	var mounts: Array = [
		{"pos": Vector3(0.17, 0.28, -0.14), "len": 1.0},   # передняя правая
		{"pos": Vector3(-0.17, 0.28, -0.14), "len": 1.0},  # передняя левая
		{"pos": Vector3(0.16, 0.28, 0.16), "len": 1.25},   # задняя правая
		{"pos": Vector3(-0.16, 0.28, 0.16), "len": 1.25},  # задняя левая
	]
	_legs.clear()
	_hands.clear()
	_fingers.clear()
	_leg_rest.clear()
	for i in range(mounts.size()):
		var mnt: Dictionary = mounts[i]
		var mpos: Vector3 = mnt["pos"]
		var side: float = 1.0 if mpos.x > 0.0 else -1.0
		var len_mult: float = float(mnt["len"])

		var pivot := Node3D.new()
		pivot.name = "Leg%d" % i
		pivot.position = mpos
		pivot.set_meta("detachable_limb", true)
		_torso_pivot.add_child(pivot)
		_legs.append(pivot)
		_leg_rest.append(side * 0.62)

		var upper_len: float = 0.19 * len_mult
		var lower_len: float = 0.22 * len_mult

		# Верхнее «бедро» отходит наружу и вверх: колено поднимается выше торса.
		var upper := Node3D.new()
		upper.name = "Thigh"
		upper.rotation = Vector3(0.0, 0.0, -side * 0.85)
		pivot.add_child(upper)
		_mesh(upper, _cyl_mesh(0.030, 0.042, upper_len, 10), _skin_mat,
			Vector3(0.0, upper_len * 0.5, 0.0))

		var knee := Node3D.new()
		knee.name = "Knee"
		knee.position = Vector3(0.0, upper_len, 0.0)
		upper.add_child(knee)
		_mesh(knee, _sphere_mesh(0.034, 0.068, 12, 6), _skin_mat)

		# Голень уходит вниз к полу (суммарная длина даёт высоту ~0.5 м).
		var lower := Node3D.new()
		lower.name = "Shin"
		lower.rotation = Vector3(0.0, 0.0, side * 1.35)
		knee.add_child(lower)
		_mesh(lower, _cyl_mesh(0.020, 0.032, lower_len, 10), _skin_mat,
			Vector3(0.0, -lower_len * 0.5, 0.0))

		# Кисть на конце ноги: 5 удлинённых пальцев с тёмными кончиками.
		var hand := Node3D.new()
		hand.name = "Hand"
		hand.position = Vector3(0.0, -lower_len, 0.0)
		lower.add_child(hand)
		_hands.append(hand)
		_mesh(hand, _sphere_mesh(0.030, 0.06, 10, 6), _skin_mat, Vector3.ZERO, Vector3.ZERO,
			Vector3(1.0, 0.7, 1.3))
		for f in range(5):
			var fang: float = (float(f) - 2.0) / 2.0
			var finger := Node3D.new()
			finger.name = "Finger%d" % f
			finger.position = Vector3(fang * 0.022, -0.008, 0.012)
			finger.rotation = Vector3(1.35, fang * 0.18, fang * 0.30)
			hand.add_child(finger)
			_fingers.append(finger)
			_mesh(finger, _cyl_mesh(0.004, 0.008, 0.095, 6), _skin_mat,
				Vector3(0.0, 0.030, 0.0))
			_mesh(finger, _cyl_mesh(0.002, 0.005, 0.028, 6), _mouth_mat,
				Vector3(0.0, 0.085, 0.0))


func _build_clothes() -> void:
	# Рваные лоскуты комбинезона на спине + обрывок светоотражающей полосы.
	var scraps_root := Node3D.new()
	scraps_root.name = "TornSuit"
	_torso_pivot.add_child(scraps_root)
	var spots: Array = [
		{"pos": Vector3(0.05, 0.385, 0.05), "rot": Vector3(-0.9, 0.3, 0.2), "size": Vector3(0.20, 0.012, 0.16)},
		{"pos": Vector3(-0.08, 0.382, 0.15), "rot": Vector3(-1.1, -0.5, -0.15), "size": Vector3(0.15, 0.010, 0.13)},
		{"pos": Vector3(0.09, 0.380, 0.24), "rot": Vector3(-0.7, 0.9, 0.35), "size": Vector3(0.13, 0.010, 0.11)},
	]
	for i in range(spots.size()):
		var sp: Dictionary = spots[i]
		var scrap := Node3D.new()
		scrap.name = "Scrap%d" % i
		scrap.position = sp["pos"]
		scrap.rotation = sp["rot"]
		scrap.set_meta("detachable_limb", true)
		scraps_root.add_child(scrap)
		_mesh(scrap, _box_mesh(sp["size"]), _cloth_mat)
		_cloth_scraps.append(scrap)
	_mesh(_cloth_scraps[0], _box_mesh(Vector3(0.18, 0.013, 0.028)), _reflect_mat,
		Vector3(0.0, 0.002, 0.02))

	# Расколотая половина диггерского шлема на боку головы.
	_helmet_shard = Node3D.new()
	_helmet_shard.name = "DeadHelmet"
	_helmet_shard.position = Vector3(0.11, 0.06, 0.0)
	_helmet_shard.rotation = Vector3(0.2, 0.0, -0.55)
	_helmet_shard.set_meta("detachable_limb", true)
	_head_pivot.add_child(_helmet_shard)
	_mesh(_helmet_shard, _sphere_mesh(0.5, 0.5, 16, 8), _metal_mat, Vector3.ZERO, Vector3.ZERO,
		Vector3(0.15, 0.13, 0.17))
	# Треснувший кусок визора.
	_mesh(_helmet_shard, _box_mesh(Vector3(0.02, 0.10, 0.12)), _reflect_mat,
		Vector3(0.078, 0.005, -0.03), Vector3(0.0, 0.0, 0.35))


func _build_trail_pool(root: Node3D) -> void:
	if not trail_enabled or _headless():
		return
	var pool := Node3D.new()
	pool.name = "TrailPool"
	root.add_child(pool)
	var quad := QuadMesh.new()
	quad.orientation = PlaneMesh.FACE_Y
	quad.size = Vector2(0.34, 0.12)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.07, 0.055, 0.05, 0.55)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	quad.material = mat
	_trail_life.resize(TRAIL_MAX)
	for i in range(TRAIL_MAX):
		var mi := MeshInstance3D.new()
		mi.name = "Trail%d" % i
		mi.mesh = quad
		mi.visible = false
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		pool.add_child(mi)
		_trail_pool.append(mi)
		_trail_life[i] = 0.0
	_last_trail_pos = global_position


# Поза покоя: ползун распластан на полу, как тушка.
func _apply_idle_pose() -> void:
	if _torso_pivot == null:
		return
	_torso_pivot.position.y = -0.05
	_torso_pivot.rotation.x = 0.16
	_torso_mesh.scale = Vector3(0.30, 0.15, 0.52)
	for i in range(_legs.size()):
		_legs[i].rotation.z = _leg_rest[i] * 1.25
		_legs[i].rotation.x = 0.45


# ═══════════════════════════════════════════════════════════════
#  Компоненты
# ═══════════════════════════════════════════════════════════════
func _create_components() -> void:
	health = HealthComponent.new()
	health.max_health = 38.0
	_add_component(health, "Health")

	movement = GroundMovementComponent.new()
	_add_component(movement, "Movement")

	# Зрения почти нет: замечает только вплотную, основной сенсор — слух.
	perception = PerceptionComponent.new()
	perception.aggro_range = 3.0
	perception.lose_range = 24.0
	perception.close_sense_range = 2.5
	_add_component(perception, "Perception")

	var leap := LeapAttackComponent.new()
	leap.attack_range = 2.0
	leap.cooldown = 1.6
	leap.windup_time = 0.35
	leap.integrity_damage = 5.0
	leap.breach_chance = 0.45
	leap.knockback_force = 4.0
	leap.leap_range = leap_range
	leap.leap_speed = leap_speed
	leap.hit_text = "Слепыш вцепился в скафандр!"
	leap.breach_text = "Слепыш прокусил скафандр: ПРОБОИНА!"
	attack = leap
	_add_component(attack, "Attack")


func _ready() -> void:
	super._ready()
	_apply_crawler_db_config()
	if hearing != null and is_instance_valid(hearing):
		# Слух настраивается из enemies.json.hearing (EnemyBase достраивает его после
		# _create_components(), поэтому один проход настроек нужен здесь).
		hearing.apply_config()
	if attack is LeapAttackComponent and attack != null:
		var leap := attack as LeapAttackComponent
		if not leap.leap_landed.is_connected(_on_leap_landed):
			leap.leap_landed.connect(_on_leap_landed)
		if not leap.leap_started.is_connected(_on_leap_started):
			leap.leap_started.connect(_on_leap_started)


func _apply_crawler_db_config() -> void:
	# Поля, которых нет в EnemyBase._apply_db_config(): свет, прыжок, темп шага.
	if enemy_id.is_empty():
		return
	var db: Variant = _db()
	if db == null:
		return
	var d: Dictionary = db.get_enemy_def(enemy_id)
	if d.is_empty():
		return
	light_flinch_time = float(d.get("light_flinch_time", light_flinch_time))
	light_flinch_cooldown = float(d.get("light_flinch_cooldown", light_flinch_cooldown))
	leap_range = float(d.get("leap_range", leap_range))
	leap_speed = float(d.get("leap_speed", leap_speed))
	if attack is LeapAttackComponent and attack != null:
		var leap := attack as LeapAttackComponent
		leap.leap_range = leap_range
		leap.leap_speed = leap_speed
	var audio: Variant = d.get("audio", {})
	if audio is Dictionary:
		var move_list: Variant = (audio as Dictionary).get("move", [])
		if move_list is Array:
			for raw in (move_list as Array):
				if raw is Dictionary and str((raw as Dictionary).get("id", "")) == SCUTTLE_SOUND_ID:
					scuttle_cadence = float((raw as Dictionary).get("cadence", scuttle_cadence))
					break


# ═══════════════════════════════════════════════════════════════
#  Тик: свет -> стан -> state-машина EnemyBase -> анимация -> следы
# ═══════════════════════════════════════════════════════════════
func _physics_process(delta: float) -> void:
	if is_network_puppet:
		_animate(delta)
		return
	if state == State.DEAD:
		return
	_tick_light_flinch(delta)
	if _flinch_left > 0.0:
		# Мини-стан: замирает и отворачивается — обычные реакции на шум приглушены.
		if movement != null:
			movement.stop(delta)
		_animate(delta)
		_update_trail(delta)
		return
	super._physics_process(delta)
	_animate(delta)
	_update_trail(delta)
	_tick_encounter_ux()


func _set_state(new_state: State) -> void:
	var previous := state
	super._set_state(new_state)
	if previous != new_state and new_state == State.ATTACK and entity_possessed and not is_network_puppet:
		_entity_second_click()
	if new_state == State.ATTACK and voice != null and is_instance_valid(voice):
		# Тишина за 0.8 с до прыжка (LeapAttackComponent тоже обрывает голос).
		voice.cut_voice()


func _entity_second_click() -> void:
	if attack == null or not is_inside_tree():
		return
	await get_tree().create_timer(attack.windup_time * 0.55, false).timeout
	if not is_inside_tree() or not entity_possessed or attack == null or not attack.is_winding_up:
		return
	var sound := SoundManager.instance
	if sound != null:
		sound.play_3d("crawler_leap_click", global_position, -5.0, 0.0, 24)
	Net.broadcast_entity_episode("crawler_leap_click", global_position)


func _state_attack(delta: float) -> void:
	# Во время рывка позицией управляет LeapAttackComponent, а не движение.
	if attack is LeapAttackComponent and attack != null and (attack as LeapAttackComponent).is_leaping:
		if movement != null:
			movement.face(perception.to_target, delta)
		return
	super._state_attack(delta)


# ═══════════════════════════════════════════════════════════════
#  Мини-стан от прямого луча фонаря (не бегство)
# ═══════════════════════════════════════════════════════════════
func _tick_light_flinch(delta: float) -> void:
	_flinch_left = maxf(_flinch_left - delta, 0.0)
	_flinch_cd = maxf(_flinch_cd - delta, 0.0)
	_light_check_cd -= delta
	if _light_check_cd > 0.0:
		return
	_light_check_cd = LIGHT_CHECK_INTERVAL
	if _flinch_left > 0.0 or _flinch_cd > 0.0:
		return
	var spot := _player_flashlight()
	if spot == null:
		return
	if not _flashlight_hits(spot):
		return
	trigger_light_flinch()


# Луч попал, если точка тела лежит в конусе фонаря и до неё есть LOS по сетке.
func _flashlight_hits(spot: SpotLight3D) -> bool:
	if not spot.is_inside_tree() or not spot.is_visible_in_tree():
		return false
	var origin: Vector3 = spot.global_position
	var target: Vector3 = _body_point()
	var to_body: Vector3 = target - origin
	var dist: float = to_body.length()
	if dist < 0.01 or dist > spot.spot_range:
		return false
	var fwd: Vector3 = -spot.global_transform.basis.z
	if fwd.angle_to(to_body / dist) > deg_to_rad(spot.spot_angle * 0.5):
		return false
	if world_manager != null and is_instance_valid(world_manager):
		return world_manager.has_grid_los(origin, target)
	return true


func _body_point() -> Vector3:
	if _torso_pivot != null and is_instance_valid(_torso_pivot):
		return _torso_pivot.global_position + Vector3(0.0, 0.24, 0.0)
	if _model != null and is_instance_valid(_model):
		return _model.global_position + Vector3(0.0, 0.28, 0.0)
	return global_position + Vector3(0.0, 0.28, 0.0)


# Публичный триггер: игра вызывает из _tick_light_flinch(), тесты — напрямую.
func trigger_light_flinch() -> void:
	_flinch_left = light_flinch_time
	_flinch_cd = light_flinch_cooldown
	light_flinches += 1
	if movement != null:
		movement.clear_path()
	if attack != null and attack.is_winding_up:
		attack.cancel()
	_play_flinch_sound()


func is_flinching() -> bool:
	return _flinch_left > 0.0


func _play_flinch_sound() -> void:
	var snd: String = "crawler_hiss"
	var db: Variant = _db()
	if db != null and not enemy_id.is_empty():
		var d: Dictionary = db.get_enemy_def(enemy_id)
		var audio: Variant = d.get("audio", {})
		if audio is Dictionary:
			snd = str((audio as Dictionary).get("flinch", snd))
	var sm := SoundManager.instance
	if sm == null:
		return
	if not sm.has_sound(snd):
		snd = "crawler_hiss"
	if sm.has_sound(snd):
		sm.play_3d(snd, global_position, -3.0, 0.1, 220)


func _player_flashlight() -> SpotLight3D:
	var tree := get_tree()
	if tree == null:
		return null
	for n in tree.get_nodes_in_group("player"):
		var pc := n as PlayerController
		if pc == null or not is_instance_valid(pc) or not pc.is_flashlight_on:
			continue
		if pc.survival != null and pc.survival.battery <= 0.0:
			continue
		var spot := pc.get_node_or_null("Visuals/Flashlight") as SpotLight3D
		if spot != null:
			return spot
	return null


# ═══════════════════════════════════════════════════════════════
#  Анимация (в DEAD не вызывается — труп уже в позе смерти)
# ═══════════════════════════════════════════════════════════════
func _animate(delta: float) -> void:
	if state == State.DEAD or _legs.is_empty() or _torso_pivot == null:
		return
	_anim_t += delta
	_breath_phase += delta * (6.2 if _flinch_left > 0.0 else 2.0)
	var moving: bool = _is_crawling()
	var pose_blend: float = 1.0 - exp(-9.0 * delta)
	var leap := attack as LeapAttackComponent
	var airborne: bool = leap != null and leap.is_leaping
	var leap_controls_torso: bool = airborne \
		or (_leap_pose_tween != null and _leap_pose_tween.is_running())
	var winding: bool = attack != null and attack.is_winding_up
	_windup_pose = move_toward(_windup_pose, 1.0 if winding else 0.0,
		delta / maxf(attack.windup_time if winding else 0.10, 0.01))
	_landing_pose = move_toward(_landing_pose, 0.0, delta / 0.20)
	_hit_pose = move_toward(_hit_pose, 0.0, delta / 0.22)
	var recoil: float = sin(_hit_pose * PI)
	var torso_drop: float = 0.028 * _windup_pose

	if moving:
		# Рваный ритм: 0.42 с гребка, 0.14 с замирания.
		_gait_burst = fmod(_gait_burst + delta, GAIT_PERIOD)
		var active: bool = _gait_burst < GAIT_GRIP
		if active:
			_gait_phase += delta * 2.9
		var amp: float = 0.55 if active else 0.10
		for i in range(_legs.size()):
			var diag: float = 1.0 if (i == 0 or i == 3) else -1.0
			var sw: float = sin(_gait_phase + (0.0 if diag > 0.0 else PI)) * amp
			_legs[i].rotation.x = lerpf(_legs[i].rotation.x, 0.18 + sw * 0.55, pose_blend)
			_legs[i].rotation.z = lerpf(_legs[i].rotation.z, _leg_rest[i] * 0.92 + sw * diag * 0.10, pose_blend)
			if i < _hands.size():
				_hands[i].rotation.x = lerpf(_hands[i].rotation.x, sw * 0.35, pose_blend)
		if not leap_controls_torso:
			var torso_y: float = -0.05 + absf(sin(_gait_phase)) * 0.02 - torso_drop
			_torso_pivot.position.y = lerpf(_torso_pivot.position.y, torso_y, pose_blend)
		_torso_pivot.rotation.z = lerpf(_torso_pivot.rotation.z, sin(_gait_phase * 0.5) * 0.055, pose_blend)
		_torso_pivot.rotation.x = lerpf(_torso_pivot.rotation.x, 0.10 - 0.18 * recoil, pose_blend)
		if active:
			_tick_step_sound(delta)
	else:
		# Покой: лежит распластанным как труп, только редкие судороги пальцев.
		_gait_burst = 0.0
		if not leap_controls_torso:
			_torso_pivot.position.y = lerpf(_torso_pivot.position.y, -0.05 - torso_drop, pose_blend)
		_torso_pivot.rotation.x = lerpf(_torso_pivot.rotation.x, 0.16 - 0.18 * recoil, pose_blend)
		_torso_pivot.rotation.z = lerpf(_torso_pivot.rotation.z, 0.0, minf(delta * 3.0, 1.0))
		for i in range(_legs.size()):
			_legs[i].rotation.x = lerpf(_legs[i].rotation.x, 0.45, minf(delta * 4.0, 1.0))
			_legs[i].rotation.z = lerpf(_legs[i].rotation.z, _leg_rest[i] * 1.25, minf(delta * 4.0, 1.0))
		for hand in _hands:
			hand.rotation.x = lerpf(hand.rotation.x, 0.0, pose_blend)
		_tick_twitches(delta)

	var chest_breath: float = sin(_breath_phase) * (0.003 if moving else 0.007)
	if not leap_controls_torso:
		var chest_height: float = (0.18 if moving else 0.15) + chest_breath
		var chest_pose := Vector3(0.30, chest_height, 0.52)
		chest_pose += Vector3(0.025, -0.035, -0.06) * _windup_pose
		_torso_mesh.scale = _torso_mesh.scale.lerp(chest_pose, pose_blend)

	# Передние лапы подбираются в замахе и выставляются перед приземлением.
	var brace: float = maxf(_windup_pose, _landing_pose)
	if airborne:
		brace = 1.0
	for i in range(2):
		var reach: float = -0.38 if airborne else 0.72
		_legs[i].rotation.x = lerpf(_legs[i].rotation.x, reach, brace * pose_blend)
	for rib in _ribs:
		var side: float = signf(rib.position.x)
		rib.rotation.z = lerpf(rib.rotation.z, side * (1.25 + chest_breath * 6.0), pose_blend)

	# Асинхронное «дыхание» второй пасти.
	if _second_mouth != null and is_instance_valid(_second_mouth):
		var rate: float = 2.4 if _flinch_left > 0.0 else (2.0 if _sniff_t > 0.0 else 1.0)
		var breath: float = sin(_breath_phase * rate) * 0.06
		_second_mouth.scale = Vector3(1.0 + breath * 0.5, 1.0 + breath, 1.0 + breath * 0.5)
		_second_mouth.rotation.x = sin(_breath_phase * rate * 0.5) * 0.10

	# Обнюхивание у точки шума: резкие повороты головы влево-вправо.
	_sniff_t = maxf(_sniff_t - delta, 0.0)
	if _head_pivot != null and is_instance_valid(_head_pivot):
		var head_yaw: float = 0.0
		var head_pitch: float = 0.0
		if _flinch_left > 0.0:
			head_yaw = 0.75 * signf(sin(_anim_t * 3.0) + 0.001)
			head_pitch = -0.35
		elif _sniff_t > 0.0:
			head_yaw = sin(_anim_t * 7.5) * 0.55
			head_pitch = -0.10 + sin(_anim_t * 3.1) * 0.08
		elif not moving:
			head_yaw = sin(_anim_t * 1.1) * sin(_anim_t * 0.67) * 0.06
			head_pitch = sin(_breath_phase - 0.6) * 0.025
		_head_pivot.rotation.y = lerp_angle(_head_pivot.rotation.y, PI + head_yaw, minf(delta * 9.0, 1.0))
		head_pitch += 0.28 * _windup_pose - 0.22 * float(airborne) + 0.20 * _landing_pose - 0.32 * recoil
		_head_pivot.rotation.x = lerpf(_head_pivot.rotation.x, -0.15 + head_pitch, pose_blend)

	# Челюсть: приоткрыта в покое, распахивается при замахе и стане.
	if _jaw != null and is_instance_valid(_jaw):
		var jaw_open: float = 0.35
		if _flinch_left > 0.0:
			jaw_open = 0.95
		elif airborne:
			jaw_open = 1.12
		else:
			jaw_open += 0.55 * _windup_pose
			jaw_open = lerpf(jaw_open, 0.12, maxf(_landing_pose, recoil))
		_jaw.rotation.x = lerpf(_jaw.rotation.x, jaw_open, minf(delta * 8.0, 1.0))

	# Свет в лицо: передние конечности вскидываются к голове.
	if _flinch_left > 0.0 and _legs.size() >= 2:
		_legs[0].rotation.x = 1.35
		_legs[1].rotation.x = 1.35

	# Нити слюны покачиваются.
	if not _drool_strings.is_empty():
		var sway: float = sin(_anim_t * 2.7) * 0.22
		for d in _drool_strings:
			if is_instance_valid(d):
				(d as Node3D).rotation.z = sway


func _is_crawling() -> bool:
	if movement == null:
		return false
	return Vector2(velocity.x, velocity.z).length() > 0.22


func _tick_step_sound(delta: float) -> void:
	_last_step_sfx -= delta
	if _last_step_sfx > 0.0:
		return
	_last_step_sfx = maxf(scuttle_cadence, 0.08) * randf_range(0.85, 1.2)
	var sm := SoundManager.instance
	if sm != null and sm.has_sound(SCUTTLE_SOUND_ID):
		sm.play_3d(SCUTTLE_SOUND_ID, global_position, -16.0, 0.14, 140, true)


# Редкая судорога пальцев — «труп», который всё-таки жив.
func _tick_twitches(delta: float) -> void:
	_twitch_timer -= delta
	if _twitch_timer > 0.0 or _fingers.is_empty():
		return
	_twitch_timer = randf_range(1.6, 4.5)
	var a: int = randi_range(0, _fingers.size() - 1)
	var b: int = (a + 6) % _fingers.size()
	_pulse_finger(_fingers[a], 0.0)
	_pulse_finger(_fingers[b], 0.09 + 0.08 * (0.5 + 0.5 * sin(_anim_t)))


func _pulse_finger(finger: Node3D, delay: float) -> void:
	if not is_instance_valid(finger):
		return
	var tw := create_tween()
	if delay > 0.0:
		tw.tween_interval(delay)
	tw.tween_property(finger, "rotation:x", 1.95, 0.07).set_trans(Tween.TRANS_SINE)
	tw.tween_property(finger, "rotation:x", 1.35, 0.20).set_trans(Tween.TRANS_SINE)


# ═══════════════════════════════════════════════════════════════
#  Следы ползания: тёмные царапины пальцев по рельефу (пул из 8)
# ═══════════════════════════════════════════════════════════════
func _update_trail(delta: float) -> void:
	if _trail_pool.is_empty():
		return
	for i in range(_trail_pool.size()):
		if _trail_life[i] <= 0.0:
			continue
		_trail_life[i] = maxf(_trail_life[i] - delta / TRAIL_LIFETIME, 0.0)
		if _trail_life[i] <= 0.0:
			var mi := _trail_pool[i]
			if is_instance_valid(mi):
				mi.visible = false

	if state == State.DEAD or not _is_crawling():
		return
	var flat := Vector3(global_position.x, 0.0, global_position.z)
	if Vector2(flat.x - _last_trail_pos.x, flat.z - _last_trail_pos.z).length() < TRAIL_SPACING:
		return
	_last_trail_pos = flat
	_stamp_trail(flat)


func _stamp_trail(pos: Vector3) -> void:
	var slot: int = _trail_idx
	_trail_idx = (_trail_idx + 1) % _trail_pool.size()
	var mi := _trail_pool[slot]
	if not is_instance_valid(mi):
		return
	# Высота берётся из рельефа: след ложится на склон, а не висит в воздухе.
	var y: float = 0.025
	if world_manager != null and is_instance_valid(world_manager):
		y = world_manager.get_floor_height_at(pos) - global_position.y + 0.025
	mi.position = Vector3(0.0, y, 0.0)
	mi.rotation = Vector3(0.0, visual.rotation.y + randf_range(-0.35, 0.35), 0.0)
	mi.visible = true
	_trail_life[slot] = 1.0


func get_trail_count() -> int:
	var n: int = 0
	for i in range(_trail_life.size()):
		if _trail_life[i] > 0.0:
			n += 1
	return n


# ═══════════════════════════════════════════════════════════════
#  Прыжок: поза замаха, пыль при приземлении
# ═══════════════════════════════════════════════════════════════
func _on_leap_started(_from_pos: Vector3, to_pos: Vector3) -> void:
	if _torso_mesh == null or not is_instance_valid(_torso_mesh):
		return
	# Удар не проходит сквозь стену: прыжок отменяется, ползём по пути.
	if world_manager != null and is_instance_valid(world_manager):
		var cell := Vector2i(roundi(to_pos.x), roundi(to_pos.z))
		if not world_manager.is_cell_walkable_cached(cell.x, cell.y, false):
			attack.cancel()
			return
	if _leap_pose_tween != null and _leap_pose_tween.is_valid():
		_leap_pose_tween.kill()
	# Ноги подбираются, торс вытягивается по Z.
	_leap_pose_tween = create_tween().set_parallel(true)
	_leap_pose_tween.tween_property(_torso_mesh, "scale", Vector3(0.27, 0.13, 0.60), 0.10)
	_leap_pose_tween.tween_property(_torso_pivot, "position:y", 0.06, 0.10)


func _on_leap_landed(hit: bool) -> void:
	if _torso_mesh == null or not is_instance_valid(_torso_mesh):
		return
	if _leap_pose_tween != null and _leap_pose_tween.is_valid():
		_leap_pose_tween.kill()
	_landing_pose = 0.7 if hit else 1.0
	_leap_pose_tween = create_tween().set_trans(Tween.TRANS_SINE)
	_leap_pose_tween.tween_property(_torso_mesh, "scale", Vector3(0.34, 0.11, 0.49), 0.07)
	_leap_pose_tween.parallel().tween_property(_torso_pivot, "position:y", -0.075, 0.07)
	_leap_pose_tween.tween_property(_torso_mesh, "scale", Vector3(0.30, 0.15, 0.52), 0.15)
	_leap_pose_tween.parallel().tween_property(_torso_pivot, "position:y", -0.05, 0.15)
	_spawn_land_dust()


func _play_hit_fx() -> void:
	# Вызывается как для локального урона, так и для сетевого события попадания.
	if state != State.DEAD:
		_hit_pose = 1.0


func _spawn_land_dust() -> void:
	if _headless():
		return
	var parent: Node = world_manager if (world_manager != null and is_instance_valid(world_manager)) else get_parent()
	if parent == null:
		return
	var fx := GPUParticles3D.new()
	fx.amount = 10
	fx.lifetime = 0.7
	fx.one_shot = true
	fx.explosiveness = 1.0
	fx.local_coords = false
	fx.emitting = true
	fx.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	fx.visibility_aabb = AABB(Vector3(-1.5, -1.0, -1.5), Vector3(3.0, 2.5, 3.0))
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = 0.22
	pm.direction = Vector3(0.0, 0.35, 0.0)
	pm.spread = 80.0
	pm.initial_velocity_min = 0.6
	pm.initial_velocity_max = 1.8
	pm.gravity = Vector3(0.0, -1.6, 0.0)
	pm.scale_min = 0.4
	pm.scale_max = 1.1
	fx.process_material = pm
	var quad := QuadMesh.new()
	quad.size = Vector2(0.16, 0.16)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.42, 0.38, 0.33, 0.35)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	quad.material = mat
	fx.draw_pass_1 = quad
	parent.add_child(fx)
	fx.global_position = global_position + Vector3(0.0, 0.05, 0.0)
	var tree := get_tree()
	if tree != null:
		tree.create_timer(1.2).timeout.connect(func() -> void:
			if is_instance_valid(fx):
				fx.queue_free()
		)


# В INVESTIGATE у точки шума — крутим голову, чтобы «обнюхивание» было видно.
func _state_investigate(delta: float, has_target: bool) -> void:
	super._state_investigate(delta, has_target)
	if hearing != null and is_instance_valid(hearing) and hearing.is_sniffing():
		_sniff_t = 0.35


# ═══════════════════════════════════════════════════════════════
#  UX: первая встреча за сессию
# ═══════════════════════════════════════════════════════════════
func _tick_encounter_ux() -> void:
	if _encounter_announced:
		return
	if state != State.CHASE and state != State.ATTACK:
		return
	_encounter_announced = true
	announce_encounter()


func announce_encounter() -> void:
	var tree := get_tree()
	if tree != null:
		for n in tree.get_nodes_in_group("notification_feed"):
			var feed := n as NotificationFeedUI
			if feed != null:
				feed.push_message(codex_hint, 4.0, Color(0.78, 0.82, 0.9))
				break
	# Кодекс пока статичен (справочник руд и уровней), динамического открытия
	# записей о врагах в нём нет — сигнал оставлен для будущих систем.
	codex_hint_reached.emit()


# ═══════════════════════════════════════════════════════════════
#  Расчленение (GoreFX)
# ═══════════════════════════════════════════════════════════════
func get_gore_spec() -> Dictionary:
	return {
		"blood_color": Color(0.24, 0.05, 0.07),
		"emit_color": Color.BLACK,
		"emit_energy": 0.0,
		"flesh_color": Color(0.62, 0.58, 0.50),
		"chunk_count": 4,
	}


func detach_limbs_for_gib(is_crit: bool) -> Array[Node3D]:
	var out: Array[Node3D] = []
	if _torso_pivot == null:
		return out
	var explosion: bool = _last_damage_type == HealthComponent.DamageType.EXPLOSION
	var picks: Array[Node3D] = []

	# Конечности: взрыв рвёт все четыре, удар — 2–3 (при крите — 3).
	var legs: Array[Node3D] = []
	for leg in _legs:
		if is_instance_valid(leg):
			legs.append(leg)
	legs.shuffle()
	var want_legs: int = legs.size() if explosion else (3 if is_crit else 2)
	for i in range(mini(want_legs, legs.size())):
		picks.append(legs[i])

	# Голова: при взрыве и крите всегда, иначе 50%.
	if explosion or is_crit or randf() < CRIT_HEAD_SHARE:
		if _head_pivot != null and is_instance_valid(_head_pivot):
			picks.append(_head_pivot)

	# Шлем отлетает почти всегда.
	if _helmet_shard != null and is_instance_valid(_helmet_shard):
		picks.append(_helmet_shard)

	if explosion:
		for b in _spine_bones:
			if is_instance_valid(b):
				picks.append(b)
		for c in _cloth_scraps:
			if is_instance_valid(c):
				picks.append(c)

	var head_detached: bool = false
	var hands_detached: Array[Node3D] = []
	for part in picks:
		if not is_instance_valid(part) or not part.is_inside_tree():
			continue
		part.set_meta("world_xform", part.global_transform)
		var copy := part.duplicate() as Node3D
		copy.visible = true
		part.visible = false
		out.append(copy)
		if part == _head_pivot:
			head_detached = true
		if _hands.has(part):
			hands_detached.append(part)
		if _cloth_scraps.has(part):
			# Лоскуты комбинезона должны планировать вниз, а не падать камнем.
			copy.set_meta("gib_gravity_scale", 0.25)
			copy.set_meta("gib_linear_damp", 2.5)
		if part == _helmet_shard:
			copy.set_meta("gib_metal_sound", true)

	if head_detached:
		_pulse_second_mouth_after_death()
	for hand in hands_detached:
		_twitch_detached_hand(hand)
	return out


# Отлетевшая голова: короткая пульсация второй пасти, затем замирает.
func _pulse_second_mouth_after_death() -> void:
	if _second_mouth == null or not is_instance_valid(_second_mouth):
		return
	var tw := create_tween()
	for i in range(4):
		tw.tween_property(_second_mouth, "scale", Vector3(1.0, 1.16, 1.0), 0.12)
		tw.tween_property(_second_mouth, "scale", Vector3(1.0, 0.96, 1.0), 0.12)
	tw.tween_property(_second_mouth, "scale", Vector3.ONE, 0.06)


# Отлетевшая кисть: короткая судорога пальцев.
func _twitch_detached_hand(hand: Node3D) -> void:
	var fingers: Array[Node3D] = []
	for ch in hand.get_children():
		if ch is Node3D and (ch as Node3D).name.begins_with("Finger"):
			fingers.append(ch as Node3D)
	if fingers.is_empty():
		return
	var tw := create_tween()
	for i in range(3):
		var f := fingers[i % fingers.size()]
		tw.tween_property(f, "rotation:x", 1.9, 0.10)
		tw.tween_property(f, "rotation:x", 1.35, 0.14)


# После перезагрузки уровня: на трупе скрыты отцепленные части, тушка видна.
func apply_dismembered_corpse_visuals() -> void:
	if _torso_pivot == null or not is_instance_valid(_torso_pivot):
		return
	_torso_pivot.visible = true
	for leg in _legs:
		if is_instance_valid(leg):
			leg.visible = false
	if _head_pivot != null and is_instance_valid(_head_pivot):
		_head_pivot.visible = false
	if _helmet_shard != null and is_instance_valid(_helmet_shard):
		_helmet_shard.visible = false
	if _last_damage_type == HealthComponent.DamageType.EXPLOSION:
		for b in _spine_bones:
			if is_instance_valid(b):
				b.visible = false
		for c in _cloth_scraps:
			if is_instance_valid(c):
				c.visible = false


func _on_died() -> void:
	if _leap_pose_tween != null and _leap_pose_tween.is_valid():
		_leap_pose_tween.kill()
	_stop_all_vfx()
	super._on_died()
	# Тушка — тёмная лежащая масса: гасим шейдерный отклик кожи.
	if _skin_mat != null:
		_skin_mat.set_shader_parameter("wetness", 0.10)
		_skin_mat.set_shader_parameter("pulse_strength", 0.05)
		_skin_mat.set_shader_parameter("bioluminescence", 0.0)
	if _second_mouth != null and is_instance_valid(_second_mouth):
		var fx := _second_mouth.get_node_or_null("MouthSteam") as GPUParticles3D
		if fx != null:
			fx.emitting = false


func _stop_all_vfx() -> void:
	for mi in _trail_pool:
		if is_instance_valid(mi):
			mi.visible = false
	for i in range(_trail_life.size()):
		_trail_life[i] = 0.0


static func _headless() -> bool:
	return DisplayServer.get_name() == "headless"
