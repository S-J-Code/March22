class_name GoreFX extends RefCounted
# Расчленение мобов киркой-топориком: оторванные части (EnemyGib), фонтан жижи
# (GPUParticles3D), лужи на полу (шейдер gore_splat). В headless-режиме частицы
# и шейдерные лужи пропускаются, чтобы тесты были мгновенными и без ошибок.

const SPLAT_SHADER: Shader = preload("res://shaders/gore_splat.gdshader")
const MAX_ACTIVE_SPLATS: int = 36
const CHUNK_MIN: float = 0.07
const CHUNK_MAX: float = 0.14

static var _active_splats: Array[Node3D] = []


static func default_gore_spec() -> Dictionary:
	return {
		"blood_color": Color(0.52, 0.07, 0.10),
		"emit_color": Color.BLACK,
		"emit_energy": 0.0,
		"flesh_color": Color(0.35, 0.12, 0.12),
		"chunk_count": 3,
	}


static func spawn_dismemberment(
	parent: Node,
	origin: Vector3,
	hit_dir: Vector3,
	gore_spec: Dictionary,
	detached_meshes: Array[Node3D],
	is_crit: bool = false
) -> void:
	var headless: bool = DisplayServer.get_name() == "headless"
	var spec: Dictionary = gore_spec if not gore_spec.is_empty() else default_gore_spec()

	var dir := Vector3(hit_dir.x, 0.0, hit_dir.z)
	if dir.length_squared() < 0.0001:
		var a: float = randf() * TAU
		dir = Vector3(cos(a), 0.0, sin(a))
	dir = dir.normalized()

	if parent == null:
		for part in detached_meshes:
			if is_instance_valid(part):
				part.queue_free()
		return

	# 1) Оторванные конечности
	for part in detached_meshes:
		if not is_instance_valid(part):
			continue
		var gib := EnemyGib.new()
		gib.gore_spec = spec
		parent.add_child(gib)
		EnemyGib.register_gib(gib)
		if part.has_meta("world_xform"):
			gib.global_transform = Transform3D(Basis(), (part.get_meta("world_xform") as Transform3D).origin)
		else:
			gib.global_position = part.global_position if part.is_inside_tree() else origin + Vector3(0.0, 0.45, 0.0)
		# визуал переносим внутрь gib, сохраняя scale/rotation
		var keep_scale: Vector3 = part.scale
		var keep_rot: Vector3 = part.rotation
		if part.get_parent() != null:
			part.get_parent().remove_child(part)
		gib.add_child(part)
		part.position = Vector3.ZERO
		part.scale = keep_scale
		part.rotation = keep_rot
		part.visible = true
		_launch(gib, dir, is_crit, 1.0)

	# 2) Дополнительные ошмётки
	var chunks: int = int(spec.get("chunk_count", 3)) + (2 if is_crit else 0)
	var flesh_col: Color = spec.get("flesh_color", Color(0.35, 0.12, 0.12))
	var blood_col: Color = spec.get("blood_color", Color(0.52, 0.07, 0.10))
	for i in range(chunks):
		var gib := EnemyGib.new()
		gib.gore_spec = spec
		parent.add_child(gib)
		EnemyGib.register_gib(gib)
		var size: float = randf_range(CHUNK_MIN, CHUNK_MAX)
		var mi := MeshInstance3D.new()
		var mesh := SphereMesh.new()
		mesh.radius = size * 0.5
		mesh.height = size
		mesh.radial_segments = 6
		mesh.rings = 4
		mi.mesh = mesh
		var m := StandardMaterial3D.new()
		m.albedo_color = flesh_col if randf() < 0.6 else blood_col
		m.roughness = 0.25
		mi.material_override = m
		gib.add_child(mi)
		gib.global_position = origin + Vector3(0.0, 0.5, 0.0)
		_launch(gib, dir, is_crit, 0.85)

	# 3) Фонтан жижи (GPUParticles3D — в headless пропускаем)
	if not headless:
		_spawn_fountain(parent, origin, dir, spec, is_crit)

	# 4) Лужи (шейдерные квады — в headless пропускаем)
	if not headless:
		var main_r: float = randf_range(1.15, 1.55)
		if is_crit:
			main_r = randf_range(1.5, 1.85)
		spawn_splat_decal(parent, origin, spec, main_r)
		var extra: int = randi_range(2, 3)
		for i in range(extra):
			var d: float = randf_range(0.6, 2.0)
			var jitter: float = randf_range(-0.35, 0.35)
			var side_dir: Vector3 = dir.rotated(Vector3.UP, jitter)
			var p: Vector3 = origin + side_dir * d
			spawn_splat_decal(parent, p, spec, randf_range(0.45, 0.85))


static func _launch(gib: EnemyGib, dir: Vector3, is_crit: bool, power: float) -> void:
	var spread: float = deg_to_rad(randf_range(-42.0, 42.0))
	var h_dir: Vector3 = dir.rotated(Vector3.UP, spread)
	var h_speed: float = randf_range(3.2, 5.8) * (1.35 if is_crit else 1.0) * power
	var v_speed: float = randf_range(3.0, 5.2) * power
	gib.linear_velocity = h_dir * h_speed + Vector3(0.0, v_speed, 0.0)
	gib.angular_velocity = Vector3(
		randf_range(-14.0, 14.0), randf_range(-14.0, 14.0), randf_range(-14.0, 14.0)
	)


static func _spawn_fountain(parent: Node, origin: Vector3, dir: Vector3, spec: Dictionary, is_crit: bool) -> void:
	var blood_col: Color = spec.get("blood_color", Color(0.52, 0.07, 0.10))
	var emit_col: Color = spec.get("emit_color", Color.BLACK)
	var emit_e: float = float(spec.get("emit_energy", 0.0))

	var fx := GPUParticles3D.new()
	fx.one_shot = true
	fx.explosiveness = 0.90
	fx.amount = 58 if is_crit else 38
	fx.lifetime = 0.65
	fx.local_coords = false

	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = 0.16
	pm.direction = Vector3(dir.x, 0.55, dir.z).normalized()
	pm.spread = 52.0
	pm.initial_velocity_min = 2.6
	pm.initial_velocity_max = 8.2 if is_crit else 6.4
	pm.gravity = Vector3(0.0, -14.5, 0.0)
	pm.scale_min = 0.5
	pm.scale_max = 1.6
	fx.process_material = pm

	var mesh := SphereMesh.new()
	mesh.radius = 0.045
	mesh.height = 0.09
	mesh.radial_segments = 6
	mesh.rings = 4
	var mat := StandardMaterial3D.new()
	mat.albedo_color = blood_col
	mat.roughness = 0.12
	mat.emission_enabled = emit_e > 0.0
	mat.emission = emit_col
	mat.emission_energy_multiplier = emit_e
	mesh.material = mat
	fx.draw_pass_1 = mesh

	parent.add_child(fx)
	fx.global_position = origin + Vector3(0.0, 0.45, 0.0)
	fx.emitting = true
	var tree := parent.get_tree()
	if tree != null:
		tree.create_timer(1.2).timeout.connect(func() -> void:
			if is_instance_valid(fx):
				fx.queue_free()
		)


static func spawn_splat_decal(parent: Node, pos: Vector3, spec: Dictionary, radius: float) -> void:
	if parent == null or DisplayServer.get_name() == "headless":
		return
	var blood_col: Color = spec.get("blood_color", Color(0.52, 0.07, 0.10))
	var emit_col: Color = spec.get("emit_color", Color.BLACK)
	var emit_e: float = float(spec.get("emit_energy", 0.0))

	var mi := MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.orientation = PlaneMesh.FACE_Y
	quad.size = Vector2(radius * 2.0, radius * 2.0)
	mi.mesh = quad
	var mat := ShaderMaterial.new()
	mat.shader = SPLAT_SHADER
	mat.set_shader_parameter("splat_color", Vector3(blood_col.r, blood_col.g, blood_col.b))
	mat.set_shader_parameter("emit_color", Vector3(emit_col.r, emit_col.g, emit_col.b))
	mat.set_shader_parameter("emit_energy", emit_e)
	mat.set_shader_parameter("seed", randf() * 10.0)
	mat.set_shader_parameter("fade", 1.0)
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.position = Vector3(pos.x, 0.032, pos.z)
	mi.scale = Vector3(0.18, 1.0, 0.18)
	parent.add_child(mi)

	_active_splats.append(mi)
	# Ручной проход вместо filter(): см. комментарий в enemy_gib.gd._prune_dead()
	var live_splats: Array[Node3D] = []
	for n in _active_splats:
		if is_instance_valid(n):
			live_splats.append(n)
	_active_splats = live_splats
	while _active_splats.size() > MAX_ACTIVE_SPLATS:
		var old: Node3D = _active_splats.pop_front()
		if is_instance_valid(old):
			old.queue_free()

	var tw := mi.create_tween()
	tw.tween_property(mi, "scale", Vector3.ONE, 0.26).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
