
class_name DisintegratorVFX extends Node3D
# Эффект пылесоса-дезинтегратора: осколки породы и руды отрываются от стены
# и по спирали затягиваются прямо внутрь сопла инструмента (1 draw call через MultiMesh).

const MAX_PARTICLES: int = 36

var _mm_inst: MultiMeshInstance3D
var _mm: MultiMesh
var _beam_mesh: MeshInstance3D
var _beam_mat: StandardMaterial3D
var _impact_light: OmniLight3D

# Состояние частиц (плоские массивы без лишних аллокаций)
var _life: PackedFloat32Array = PackedFloat32Array()
var _max_life: PackedFloat32Array = PackedFloat32Array()
var _start_pos: PackedVector3Array = PackedVector3Array()
var _spiral_phase: PackedFloat32Array = PackedFloat32Array()
var _spiral_amp: PackedFloat32Array = PackedFloat32Array()
var _base_scale: PackedFloat32Array = PackedFloat32Array()
var _colors: PackedColorArray = PackedColorArray()

var _is_active: bool = false
var _nozzle_pos: Vector3 = Vector3.ZERO
var _impact_pos: Vector3 = Vector3.ZERO
var _spawn_accum: float = 0.0
var _beam_t: float = 0.0
var _current_color: Color = Color(0.72, 0.58, 0.42)
var _current_is_ore: bool = false
var _spawn_count: int = 0   # порядковый номер спавна: чётные — крупные сгустки руды


func _ready() -> void:
	top_level = true  # работает в мировых координатах независимо от поворота игрока
	_life.resize(MAX_PARTICLES)
	_max_life.resize(MAX_PARTICLES)
	_start_pos.resize(MAX_PARTICLES)
	_spiral_phase.resize(MAX_PARTICLES)
	_spiral_amp.resize(MAX_PARTICLES)
	_base_scale.resize(MAX_PARTICLES)
	_colors.resize(MAX_PARTICLES)

	for i in range(MAX_PARTICLES):
		_life[i] = 0.0
		_max_life[i] = 0.25
		_colors[i] = Color.WHITE

	# 1. MultiMesh осколков породы/руды
	var box := BoxMesh.new()
	box.size = Vector3(0.11, 0.09, 0.13)

	var pmat := StandardMaterial3D.new()
	pmat.vertex_color_use_as_albedo = true
	pmat.roughness = 0.45
	pmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	box.surface_set_material(0, pmat)

	_mm = MultiMesh.new()
	_mm.transform_format = MultiMesh.TRANSFORM_3D
	_mm.use_colors = true
	_mm.instance_count = MAX_PARTICLES
	_mm.mesh = box

	_mm_inst = MultiMeshInstance3D.new()
	_mm_inst.name = "SuctionChunks"
	_mm_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_mm_inst.multimesh = _mm
	add_child(_mm_inst)

	# 2. Полупрозрачный конус вакуумной тяги между соплом и стеной
	_beam_mesh = MeshInstance3D.new()
	_beam_mesh.name = "SuctionCone"
	_beam_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var cone := CylinderMesh.new()
	cone.top_radius = 0.05     # узкий конец у сопла
	cone.bottom_radius = 0.42  # широкий раструб у стены
	cone.height = 1.0
	cone.radial_segments = 10
	_beam_mesh.mesh = cone

	_beam_mat = StandardMaterial3D.new()
	_beam_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_beam_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	_beam_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_beam_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_beam_mat.albedo_color = Color(0.45, 0.85, 1.0, 0.18)
	_beam_mesh.material_override = _beam_mat
	_beam_mesh.visible = false
	add_child(_beam_mesh)

	# 3. Свет дезинтеграции в точке контакта (без теней)
	_impact_light = OmniLight3D.new()
	_impact_light.name = "DisintegratorLight"
	_impact_light.light_color = Color(0.55, 0.88, 1.0)
	_impact_light.light_energy = 2.0
	_impact_light.omni_range = 4.2
	_impact_light.shadow_enabled = false
	_impact_light.visible = false
	add_child(_impact_light)

	_hide_all_particles()


func set_suction_state(
	active: bool,
	nozzle_world_pos: Vector3,
	impact_world_pos: Vector3,
	chunk_color: Color = Color(0.68, 0.54, 0.38),
	is_ore: bool = false
) -> void:
	_is_active = active
	_nozzle_pos = nozzle_world_pos
	_impact_pos = impact_world_pos
	_current_color = chunk_color
	_current_is_ore = is_ore


func _process(delta: float) -> void:
	_beam_t += delta

	# 1. Спавн новых втягиваемых осколков в точке контакта со стеной
	if _is_active:
		_spawn_accum += delta * 58.0
		while _spawn_accum >= 1.0:
			_spawn_accum -= 1.0
			_spawn_one()
		_update_beam()
	else:
		_beam_mesh.visible = false
		_impact_light.visible = false

	# 2. Обновление полёта всех частиц строго ОТ стены В сопло
	var any_alive: bool = false
	var axis: Vector3 = _nozzle_pos - _impact_pos
	var axis_len: float = maxf(axis.length(), 0.05)
	var fwd: Vector3 = axis / axis_len
	var side: Vector3 = fwd.cross(Vector3.UP)
	if side.length_squared() < 0.001:
		side = Vector3.RIGHT
	side = side.normalized()
	var up_v: Vector3 = side.cross(fwd).normalized()

	var zero_xf := Transform3D(Basis.IDENTITY.scaled(Vector3.ZERO), Vector3(0.0, -50.0, 0.0))

	for i in range(MAX_PARTICLES):
		if _life[i] <= 0.0:
			_mm.set_instance_transform(i, zero_xf)
			continue

		_life[i] -= delta
		if _life[i] <= 0.0:
			_mm.set_instance_transform(i, zero_xf)
			continue

		any_alive = true
		# t: 0.0 у стены -> 1.0 в момент засасывания в сопло (ускорение по квадрату)
		var lin_t: float = 1.0 - clampf(_life[i] / maxf(_max_life[i], 0.01), 0.0, 1.0)
		var ease_t: float = lin_t * lin_t

		var pos: Vector3 = _start_pos[i].lerp(_nozzle_pos, ease_t)
		# Сужающаяся спираль втягивания
		var spiral_r: float = _spiral_amp[i] * 0.55 * (1.0 - ease_t) * sin(lin_t * PI)
		var ang: float = _spiral_phase[i] + lin_t * 9.0
		pos += (side * cos(ang) + up_v * sin(ang)) * spiral_r

		# Частица вытягивается вдоль потока и сжимается до 0 на входе в сопло
		var sc: float = _base_scale[i] * (1.0 - ease_t * 0.85)
		var rot := Basis.from_euler(Vector3(ang * 0.7, ang, lin_t * 4.0))
		var xf := Transform3D(rot.scaled(Vector3(sc, sc, sc * (1.0 + ease_t * 1.4))), pos)
		_mm.set_instance_transform(i, xf)
		_mm.set_instance_color(i, _colors[i])

	_mm_inst.visible = any_alive


func _spawn_one() -> void:
	_spawn_count += 1
	for i in range(MAX_PARTICLES):
		if _life[i] <= 0.0:
			# Медленнее втягивание: осколок идёт от стены к соплу ~0.27-0.5 с (было 0.18-0.34)
			var dur: float = randf_range(0.27, 0.50)
			_max_life[i] = dur
			_life[i] = dur
			var jitter := Vector3(
				randf_range(-0.45, 0.45),
				randf_range(-0.35, 0.55),
				randf_range(-0.45, 0.45)
			)
			_start_pos[i] = _impact_pos + jitter
			_spiral_phase[i] = randf() * TAU
			_spiral_amp[i] = randf_range(0.08, 0.26)
			# Каждая вторая частица руды — крупное яркое зерно, остальные — мелкая крошка
			var is_ore_shard: bool = _current_is_ore and (_spawn_count % 2 == 0)
			_base_scale[i] = randf_range(1.05, 1.65) if is_ore_shard else randf_range(0.60, 1.15)
			if is_ore_shard:
				_colors[i] = _current_color.lightened(randf_range(0.25, 0.55))
			elif _current_is_ore:
				_colors[i] = _current_color.lerp(Color(0.55, 0.62, 0.72), 0.35)
			else:
				var shade: float = randf_range(0.75, 1.20)
				_colors[i] = Color(
					clampf(_current_color.r * shade, 0.0, 1.0),
					clampf(_current_color.g * shade, 0.0, 1.0),
					clampf(_current_color.b * shade, 0.0, 1.0),
					1.0
				)
			return


func _update_beam() -> void:
	var diff: Vector3 = _impact_pos - _nozzle_pos
	var dist: float = diff.length()
	if dist < 0.15:
		_beam_mesh.visible = false
		_impact_light.visible = false
		return

	_beam_mesh.visible = true
	var mid: Vector3 = (_nozzle_pos + _impact_pos) * 0.5
	var up_dir: Vector3 = diff / dist
	# Выравниваем ось Y цилиндра вдоль вектора от сопла к стене
	var basis_y: Vector3 = -up_dir
	var basis_x: Vector3 = basis_y.cross(Vector3.UP)
	if basis_x.length_squared() < 0.001:
		basis_x = Vector3.RIGHT
	basis_x = basis_x.normalized()
	var basis_z: Vector3 = basis_x.cross(basis_y).normalized()
	# Basis.scaled() в Godot 4 масштабирует СТРОКИ матрицы, а не локальные оси —
	# поэтому растягиваем оси явно: локальный Y конуса должен стать равным dist.
	var pulse: float = 0.88 + 0.14 * sin(_beam_t * 36.0)
	var b := Basis(basis_x * pulse, basis_y * dist, basis_z * pulse)
	_beam_mesh.global_transform = Transform3D(b, mid)

	var tint: Color = _current_color.lightened(0.25) if _current_is_ore else Color(0.45, 0.82, 1.0)
	_beam_mat.albedo_color = Color(tint.r, tint.g, tint.b, 0.15 + 0.06 * sin(_beam_t * 28.0))

	_impact_light.visible = true
	_impact_light.global_position = _impact_pos + Vector3(0.0, 0.25, 0.0)
	_impact_light.light_color = tint
	_impact_light.light_energy = 1.8 + 0.6 * sin(_beam_t * 32.0)


func _hide_all_particles() -> void:
	var zero_xf := Transform3D(Basis.IDENTITY.scaled(Vector3.ZERO), Vector3(0.0, -50.0, 0.0))
	for i in range(MAX_PARTICLES):
		_mm.set_instance_transform(i, zero_xf)
	_mm_inst.visible = false