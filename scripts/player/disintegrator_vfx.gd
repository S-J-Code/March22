class_name DisintegratorVFX extends Node3D
# Эффект пылесоса-дезинтегратора: осколки породы и руды отрываются от стены
# и по спирали затягиваются прямо внутрь сопла инструмента (1 draw call через MultiMesh).

const MAX_PARTICLES: int = 36

var _mm_inst: MultiMeshInstance3D
var _mm: MultiMesh
var _flow: MultiMeshInstance3D
var _flow_mm: MultiMesh
var _field: MeshInstance3D
var _field_mat: ShaderMaterial
var _impact_ring: MeshInstance3D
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


func _ready() -> void:
	top_level = true  # работает в мировых координатах независимо от поворота игрока
	global_transform = Transform3D.IDENTITY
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
	var box := PrismMesh.new()
	box.size = Vector3(0.10, 0.08, 0.13)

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

	# Узкие световые штрихи показывают направление потока, не закрывая стену.
	var flow_mat := StandardMaterial3D.new()
	flow_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	flow_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	flow_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	flow_mat.vertex_color_use_as_albedo = true
	var streak := BoxMesh.new()
	streak.size = Vector3(1.0, 1.0, 1.0)
	streak.surface_set_material(0, flow_mat)
	_flow_mm = MultiMesh.new()
	_flow_mm.transform_format = MultiMesh.TRANSFORM_3D
	_flow_mm.use_colors = true
	_flow_mm.instance_count = 18
	_flow_mm.mesh = streak
	_flow = MultiMeshInstance3D.new()
	_flow.name = "SuctionFlow"
	_flow.multimesh = _flow_mm
	_flow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_flow.visible = false
	add_child(_flow)

	var shell := CylinderMesh.new()
	shell.top_radius = 0.038
	shell.bottom_radius = 0.21
	shell.height = 1.0
	shell.radial_segments = 16
	shell.cap_top = false
	shell.cap_bottom = false
	_field_mat = ShaderMaterial.new()
	_field_mat.shader = preload("res://shaders/disintegrator_flow.gdshader")
	_field = MeshInstance3D.new()
	_field.mesh = shell
	_field.material_override = _field_mat
	_field.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_field.visible = false
	add_child(_field)

	# Кольцо обозначает область разрушения; его плоскость перпендикулярна потоку.
	var ring_mesh := TorusMesh.new()
	ring_mesh.inner_radius = 0.20
	ring_mesh.outer_radius = 0.215
	ring_mesh.rings = 12
	ring_mesh.ring_segments = 4
	var ring_mat := StandardMaterial3D.new()
	ring_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	ring_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	ring_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ring_mat.albedo_color = Color(0.35, 0.8, 1.0, 0.30)
	_impact_ring = MeshInstance3D.new()
	_impact_ring.name = "ImpactRing"
	_impact_ring.mesh = ring_mesh
	_impact_ring.material_override = ring_mat
	_impact_ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_impact_ring.visible = false
	add_child(_impact_ring)

	# 3. Компактный мягкий отблеск дезинтеграции (не просвечивает сквозь стены)
	_impact_light = OmniLight3D.new()
	_impact_light.name = "DisintegratorLight"
	_impact_light.light_color = Color(0.55, 0.88, 1.0)
	_impact_light.light_energy = 0.42
	_impact_light.omni_range = 1.7
	_impact_light.omni_attenuation = 2.4
	_impact_light.shadow_enabled = false
	_impact_light.visible = false
	add_child(_impact_light)

	_hide_all_particles()


func set_suction_state(
	active: bool,
	nozzle_world_pos: Vector3 = Vector3.ZERO,
	impact_world_pos: Vector3 = Vector3.ZERO,
	chunk_color: Color = Color(0.68, 0.54, 0.38),
	is_ore: bool = false
) -> void:
	_is_active = active
	if active:
		_nozzle_pos = nozzle_world_pos
		_impact_pos = impact_world_pos
		_current_color = chunk_color
		_current_is_ore = is_ore
	else:
		_spawn_accum = 0.0
		if nozzle_world_pos != Vector3.ZERO:
			_nozzle_pos = nozzle_world_pos


func _process(delta: float) -> void:
	_beam_t += delta

	# 1. Спавн новых втягиваемых осколков в точке контакта со стеной
	if _is_active:
		_spawn_accum += delta * 54.0
		while _spawn_accum >= 1.0:
			_spawn_accum -= 1.0
			_spawn_one()
		_update_beam()
	else:
		_flow.visible = false
		_field.visible = false
		_impact_ring.visible = false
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
		var lin_t: float = 1.0 - clampf(_life[i] / maxf(_max_life[i], 0.01), 0.0, 1.0)
		var ease_t: float = lin_t * lin_t

		var pos: Vector3 = _start_pos[i].lerp(_nozzle_pos, ease_t)
		var spiral_r: float = _spiral_amp[i] * 0.55 * (1.0 - ease_t) * sin(lin_t * PI)
		var ang: float = _spiral_phase[i] + lin_t * 9.0
		pos += (side * cos(ang) + up_v * sin(ang)) * spiral_r

		var sc: float = _base_scale[i] * (1.0 - ease_t * 0.85)
		var rot := Basis.from_euler(Vector3(ang * 0.7, ang, lin_t * 4.0))
		var xf := Transform3D(rot.scaled(Vector3(sc, sc, sc * (1.0 + ease_t * 1.4))), pos)
		_mm.set_instance_transform(i, xf)
		_mm.set_instance_color(i, _colors[i])

	_mm_inst.visible = any_alive


func _spawn_one() -> void:
	for i in range(MAX_PARTICLES):
		if _life[i] <= 0.0:
			var dur: float = randf_range(0.28, 0.52)
			_max_life[i] = dur
			_life[i] = dur
			var jitter := Vector3(
				randf_range(-0.18, 0.18),
				randf_range(-0.18, 0.18),
				randf_range(-0.18, 0.18)
			)
			_start_pos[i] = _impact_pos + jitter
			_spiral_phase[i] = randf() * TAU
			_spiral_amp[i] = randf_range(0.08, 0.24)

			var is_ore_shard: bool = _current_is_ore and (i % 2 == 0)
			_base_scale[i] = randf_range(0.65, 1.05) if is_ore_shard else randf_range(0.30, 0.80)
			if is_ore_shard:
				_colors[i] = _current_color.lightened(randf_range(0.20, 0.45))
			elif _current_is_ore:
				_colors[i] = _current_color.lerp(Color(0.55, 0.62, 0.72), 0.35)
			else:
				var shade: float = randf_range(0.75, 1.15)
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
		_flow.visible = false
		_field.visible = false
		_impact_ring.visible = false
		_impact_light.visible = false
		return

	_flow.visible = true
	_field.visible = true
	_impact_ring.visible = true
	var up_dir: Vector3 = diff / dist
	var basis_y: Vector3 = -up_dir
	var basis_x: Vector3 = basis_y.cross(Vector3.UP)
	if basis_x.length_squared() < 0.001:
		basis_x = Vector3.RIGHT
	basis_x = basis_x.normalized()
	var basis_z: Vector3 = basis_x.cross(basis_y).normalized()
	var b := Basis(basis_x, basis_y, basis_z)
	var tint: Color = _current_color.lightened(0.18) if _current_is_ore else Color(0.45, 0.80, 1.0)
	_field.global_transform = Transform3D(b.scaled_local(Vector3(1.0, dist, 1.0)), (_nozzle_pos + _impact_pos) * 0.5)
	_field_mat.set_shader_parameter("tint", tint)
	_field_mat.set_shader_parameter("elapsed", _beam_t)
	for i in range(_flow_mm.instance_count):
		var phase: float = fposmod(-_beam_t * (1.5 + float(i % 3) * 0.2) + float(i) / 18.0, 1.0)
		var angle: float = float(i) * 2.4 + phase * 4.0
		var radius: float = (0.035 + 0.17 * phase) * (0.65 + 0.35 * sin(float(i) * 3.0))
		var pos: Vector3 = _nozzle_pos.lerp(_impact_pos, phase)
		pos += (basis_x * cos(angle) + basis_z * sin(angle)) * radius
		var length: float = minf(dist * 0.12, 0.20) * sin(phase * PI)
		_flow_mm.set_instance_transform(i, Transform3D(b.scaled_local(Vector3(0.008, length, 0.008)), pos))
		_flow_mm.set_instance_color(i, Color(tint.r, tint.g, tint.b, 0.55 * sin(phase * PI)))
	var pulse: float = 0.94 + 0.06 * sin(_beam_t * 9.0)
	_impact_ring.global_transform = Transform3D(b.scaled_local(Vector3(pulse, 1.0, pulse)), _impact_pos - up_dir * 0.06)

	# Ставим свет со стороны игрока (перед стеной, а не внутри породы), чтобы не просвечивал сквозь стену
	_impact_light.visible = true
	_impact_light.global_position = _impact_pos - up_dir * 0.22
	_impact_light.light_color = tint
	_impact_light.light_energy = 0.42 + 0.10 * sin(_beam_t * 30.0)


func _hide_all_particles() -> void:
	var zero_xf := Transform3D(Basis.IDENTITY.scaled(Vector3.ZERO), Vector3(0.0, -50.0, 0.0))
	for i in range(MAX_PARTICLES):
		_mm.set_instance_transform(i, zero_xf)
	_mm_inst.visible = false
