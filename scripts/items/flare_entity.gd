class_name FlareEntity extends RigidBody3D
# Бросаемый файер: после затухания гасит OmniLight3D (бюджет источников света),
# замораживает физику и остаётся лежать на полу как маркер пройденного тоннеля.
# Слой 4 (Pickups), коллизия только с WorldWalls + Floor.

@export var min_lifetime: float = 120.0  # 2 минуты
@export var max_lifetime: float = 180.0  # 3 минуты
@export var fade_duration: float = 10.0

var is_burning: bool = true
var _time_left: float = 45.0
var _base_energy: float = 3.5   # совпадает с нормализацией в FogVisibility
var start_extinguished: bool = false   # маркер, восстановленный из сохранения: сразу погасший и замороженный

var _light: OmniLight3D
var _body_mesh: MeshInstance3D
var _body_mat: StandardMaterial3D
var _marker_ring: MeshInstance3D
var _marker_mat: StandardMaterial3D

# Звук падения на поверхность (один раз, по покрытию под точкой падения)
var _was_airborne: bool = false
var _landing_done: bool = false

signal flare_extinguished(flare)


# ─── Инициализация ────────────────────────────────────────────

func _on_body_entered(_body: Node) -> void:
	if not _was_airborne or _landing_done:
		return
	_landing_done = true
	_was_airborne = false
	GroundSurface.announce_landing(self, get_parent())


func _init() -> void:
	collision_layer = 8   # Pickups (бит 3)
	collision_mask = 3    # WorldWalls + Floor (биты 0, 1)
	linear_damp = 1.2
	angular_damp = 1.5
	mass = 0.5


func _ready() -> void:
	_time_left = randf_range(min_lifetime, max_lifetime)
	add_to_group("flares")

	contact_monitor = true
	max_contacts_reported = 2
	body_entered.connect(_on_body_entered)

	# Коллизия
	var shape := CylinderShape3D.new()
	shape.radius = 0.08
	shape.height = 0.3
	var col := CollisionShape3D.new()
	col.shape = shape
	col.name = "Collision"
	add_child(col)
	col.owner = self

	# Корпус ракеты (светится, пока горит)
	var mesh := CylinderMesh.new()
	mesh.top_radius = 0.075
	mesh.bottom_radius = 0.075
	mesh.height = 0.3
	_body_mesh = MeshInstance3D.new()
	_body_mesh.mesh = mesh
	_body_mesh.name = "Mesh"
	_body_mat = StandardMaterial3D.new()
	_body_mat.albedo_color = Color(0.85, 0.20, 0.12)
	_body_mat.roughness = 0.5
	_body_mat.emission_enabled = true
	_body_mat.emission = Color(1.0, 0.25, 0.1)
	_body_mat.emission_energy_multiplier = 4.0
	_body_mesh.material_override = _body_mat
	add_child(_body_mesh)
	_body_mesh.owner = self

	# Светоотражающее кольцо-маркер (видно после затухания)
	var ring_mesh := CylinderMesh.new()
	ring_mesh.top_radius = 0.082
	ring_mesh.bottom_radius = 0.082
	ring_mesh.height = 0.06
	_marker_ring = MeshInstance3D.new()
	_marker_ring.mesh = ring_mesh
	_marker_ring.name = "MarkerRing"
	_marker_ring.position = Vector3(0.0, 0.05, 0.0)
	_marker_mat = StandardMaterial3D.new()
	_marker_mat.albedo_color = Color(0.95, 0.45, 0.18)
	_marker_mat.roughness = 0.35
	_marker_mat.emission_enabled = true
	_marker_mat.emission = Color(0.85, 0.32, 0.12)
	_marker_mat.emission_energy_multiplier = 0.55
	_marker_ring.material_override = _marker_mat
	add_child(_marker_ring)
	_marker_ring.owner = self

	# Свет: имя FlareLight читает FogVisibility (подсветка тумана войны)
	_light = OmniLight3D.new()
	_light.name = "FlareLight"
	_light.light_color = Color(1.0, 0.35, 0.2)
	_light.light_energy = _base_energy
	_light.omni_range = 10.0
	_light.omni_attenuation = 1.5
	_light.shadow_enabled = false
	add_child(_light)
	_light.owner = self

	# Восстановленный из сейва маркер: сразу обгоревший, без света и физики
	if start_extinguished:
		_become_spent_marker(false)
		freeze = true


# ─── Жизненный цикл ───────────────────────────────────────────

func _process(delta: float) -> void:
	if not is_burning:
		# Как только погасший файер остановился на полу — замораживаем физику ради FPS
		if not freeze and linear_velocity.length_squared() < 0.01:
			freeze = true
		return

	_time_left -= delta
	if _time_left <= 0.0:
		_become_spent_marker()
		return

	if _time_left < fade_duration:
		var t: float = clampf(_time_left / fade_duration, 0.0, 1.0)
		var flicker: float = 0.8 + 0.2 * sin(Time.get_ticks_msec() * 0.04)
		_light.light_energy = _base_energy * t * flicker
		_body_mat.emission_energy_multiplier = 4.0 * t * flicker


# ─── Погасший маркер ──────────────────────────────────────────

func _become_spent_marker(emit_sig: bool = true) -> void:
	is_burning = false
	if _light:
		_light.light_energy = 0.0
		_light.visible = false

	# Обгоревший корпус вместо бесконечного свечения + тусклый маркер пути
	_body_mat.albedo_color = Color(0.18, 0.17, 0.17)
	_body_mat.emission_enabled = false
	_body_mat.roughness = 0.9

	_marker_mat.emission_energy_multiplier = 0.35
	if emit_sig:
		flare_extinguished.emit(self)


# Позиция/поворот для сохранения маркера пройденного тоннеля.
func get_marker_save_data() -> Dictionary:
	return {
		"x": snappedf(global_position.x, 0.02),
		"y": snappedf(global_position.y, 0.02),
		"z": snappedf(global_position.z, 0.02),
		"rx": snappedf(global_rotation.x, 0.02),
		"ry": snappedf(global_rotation.y, 0.02),
		"rz": snappedf(global_rotation.z, 0.02),
	}


# ─── Внешнее гашение ──────────────────────────────────────────

# Досрочное гашение (переполнение бюджета активных файеров): гаснет быстро, но остаётся лежать.
func extinguish_fast() -> void:
	if is_burning and _time_left > 1.5:
		_time_left = 1.5
		fade_duration = 1.5