class_name GoreFX extends RefCounted
# Расчленение мобов киркой-топориком: оторванные части (EnemyGib), фонтан жижи
# (GPUParticles3D), лужи на полу (шейдер gore_splat). В headless-режиме частицы
# и шейдерные лужи пропускаются, чтобы тесты были мгновенными и без ошибок.

const SPLAT_SHADER: Shader = preload("res://shaders/gore_splat.gdshader")
const MAX_ACTIVE_SPLATS: int = 36
const CHUNK_MIN: float = 0.07
const CHUNK_MAX: float = 0.14

static var _active_splats: Array[Node3D] = []
static var _warmed_up: bool = false
static var _cached_splat_mesh: PlaneMesh = null
static var _cached_drop_mesh: SphereMesh = null


static func default_gore_spec() -> Dictionary:
	return {
		"blood_color": Color(0.52, 0.07, 0.10),
		"emit_color": Color.BLACK,
		"emit_energy": 0.0,
		"flesh_color": Color(0.35, 0.12, 0.12),
		"chunk_count": 3,
	}


static func _get_splat_mesh() -> PlaneMesh:
	if _cached_splat_mesh == null:
		_cached_splat_mesh = PlaneMesh.new()
		_cached_splat_mesh.orientation = PlaneMesh.FACE_Y
		_cached_splat_mesh.size = Vector2(1.0, 1.0)
	return _cached_splat_mesh


static func _get_drop_mesh() -> SphereMesh:
	if _cached_drop_mesh == null:
		_cached_drop_mesh = SphereMesh.new()
		_cached_drop_mesh.radius = 0.045
		_cached_drop_mesh.height = 0.09
		_cached_drop_mesh.radial_segments = 6
		_cached_drop_mesh.rings = 4
	return _cached_drop_mesh


# Статический прогрев шейдера луж и обоих пайплайнов GPUParticles3D (с emission и
# без), пока экран загрузки ещё закрывает картинку. Убирает микрофриз на первом
# расчленении: Vulkan компилирует PSO заранее, а не в кадре убийства.
static func warmup(host: Node, camera: Camera3D = null) -> void:
	if _warmed_up or host == null or not is_instance_valid(host):
		return
	if DisplayServer.get_name() == "headless":
		return
	var tree: SceneTree = host.get_tree()
	if tree == null:
		return
	_warmed_up = true

	var root := Node3D.new()
	root.name = "GoreWarmup"
	host.add_child(root)

	# Ставим перед камерой в микро-масштабе: глазом не видно, но PSO компилируется.
	if camera != null and is_instance_valid(camera):
		root.global_position = camera.global_position - camera.global_transform.basis.z * 2.5
	else:
		root.global_position = Vector3(0.0, 1.0, 0.0)
	root.scale = Vector3.ONE * 0.002

	# 1. Шейдер луж (gore_splat.gdshader)
	var splat_mi := MeshInstance3D.new()
	splat_mi.mesh = _get_splat_mesh()
	splat_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	splat_mi.extra_cull_margin = 16384.0
	var smat := ShaderMaterial.new()
	smat.shader = SPLAT_SHADER
	smat.set_shader_parameter("splat_color", Color(0.3, 0.8, 0.2))
	smat.set_shader_parameter("emit_color", Color(0.3, 0.8, 0.2))
	smat.set_shader_parameter("emit_energy", 0.45)
	smat.set_shader_parameter("fade", 1.0)
	splat_mi.material_override = smat
	root.add_child(splat_mi)

	# 2. Оба варианта GPUParticles3D (кровь без emission, кислота/фиолетовая с ним)
	for use_emit in [false, true]:
		var gp := GPUParticles3D.new()
		gp.one_shot = true
		gp.explosiveness = 1.0
		gp.amount = 1
		gp.lifetime = 0.08
		gp.local_coords = false
		gp.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		gp.extra_cull_margin = 16384.0

		var pm := ParticleProcessMaterial.new()
		pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
		pm.emission_sphere_radius = 0.16
		pm.gravity = Vector3(0.0, -14.5, 0.0)
		gp.process_material = pm

		var dm := _get_drop_mesh().duplicate() as SphereMesh
		var dmat := StandardMaterial3D.new()
		dmat.albedo_color = Color(0.5, 0.1, 0.15)
		dmat.roughness = 0.12
		dmat.emission_enabled = use_emit
		if use_emit:
			dmat.emission = Color(0.3, 0.8, 0.2)
			dmat.emission_energy_multiplier = 0.45
		dm.material = dmat
		gp.draw_pass_1 = dm

		root.add_child(gp)
		gp.emitting = true

	tree.create_timer(0.18, true, false, true).timeout.connect(func() -> void:
		if is_instance_valid(root):
			root.queue_free()
	)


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

	# Кэшированный меш дублируем только ради материала: геометрия переиспользуется.
	var mesh := _get_drop_mesh().duplicate() as SphereMesh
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


static func spawn_splat_decal(parent: Node, pos: Vector3, spec: Dictionary, radius: float,
		lifetime: float = 0.0) -> void:
	if parent == null or DisplayServer.get_name() == "headless":
		return
	var blood_col: Color = spec.get("blood_color", Color(0.52, 0.07, 0.10))
	var emit_col: Color = spec.get("emit_color", Color.BLACK)
	var emit_e: float = float(spec.get("emit_energy", 0.0))

	# В шахте parent — WorldManager с рельефом пола: лужа строится микро-сеткой,
	# вершины которой обтягивают склон и не висят в воздухе и не уходят в грунт.
	var draped: bool = parent.has_method("get_floor_height_at")
	var dropped_mesh: ArrayMesh = null
	var center_y: float = pos.y
	if draped:
		center_y = float(parent.call("get_floor_height_at", Vector3(pos.x, 0.0, pos.z)))
		dropped_mesh = _build_draped_splat_mesh(parent, pos, radius, center_y)

	var mi := MeshInstance3D.new()
	# Один кэшированный меш на все плоские лужи: размер задаётся через scale (ниже).
	mi.mesh = dropped_mesh if dropped_mesh != null else _get_splat_mesh()
	var mat := ShaderMaterial.new()
	mat.shader = SPLAT_SHADER
	mat.set_shader_parameter("splat_color", Vector3(blood_col.r, blood_col.g, blood_col.b))
	mat.set_shader_parameter("emit_color", Vector3(emit_col.r, emit_col.g, emit_col.b))
	mat.set_shader_parameter("emit_energy", emit_e)
	mat.set_shader_parameter("seed", randf() * 10.0)
	mat.set_shader_parameter("fade", 1.0)
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if draped:
		# Сетка уже в метрах и с мировой высотой относительно central: масштабируем
		# только «расползание» пятна к Vector3.ONE, высоту оставляем как есть.
		mi.position = Vector3(pos.x, center_y, pos.z)
		mi.scale = Vector3(0.18, 1.0, 0.18)
	else:
		mi.position = Vector3(pos.x, 0.032, pos.z)
		mi.scale = Vector3(0.18 * radius * 2.0, 1.0, 0.18 * radius * 2.0)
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

	# Расползание: плоская лужа масштабируется от 0.18 диаметра до полного,
	# обтягивающая — от 0.18 к Vector3.ONE (её геометрия уже в метрах).
	var tw := mi.create_tween()
	var full_scale := Vector3.ONE if draped else Vector3.ONE * radius * 2.0
	tw.tween_property(mi, "scale", full_scale, 0.26).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	if lifetime > 0.0:
		tw.tween_interval(lifetime)
		tw.tween_method(func(value: float) -> void:
			mat.set_shader_parameter("fade", value)
		, 1.0, 0.0, 2.0)
		tw.tween_callback(mi.queue_free)


# Компактная сетка 3x3 (16 вершин, 18 треугольников) в локальных [-radius..+radius]:
# каждая вершина сидит на рельефе пола, UV в [0..1] для шейдера gore_splat.
static func _build_draped_splat_mesh(parent: Node, pos: Vector3, radius: float, center_y: float) -> ArrayMesh:
	const STEPS: int = 3
	var verts: PackedVector3Array = PackedVector3Array()
	var normals: PackedVector3Array = PackedVector3Array()
	var uvs: PackedVector2Array = PackedVector2Array()
	var side: float = radius * 2.0
	for iz in range(STEPS + 1):
		for ix in range(STEPS + 1):
			var u: float = float(ix) / float(STEPS)
			var v: float = float(iz) / float(STEPS)
			var lx: float = -radius + u * side
			var lz: float = -radius + v * side
			var wy: float = float(parent.call("get_floor_height_at", Vector3(pos.x + lx, 0.0, pos.z + lz)))
			verts.append(Vector3(lx, wy - center_y + 0.035, lz))
			normals.append(Vector3.UP)
			uvs.append(Vector2(u, v))

	var indices: PackedInt32Array = PackedInt32Array()
	var row: int = STEPS + 1
	for iz in range(STEPS):
		for ix in range(STEPS):
			var a: int = iz * row + ix
			var b: int = a + 1
			var c: int = a + row + 1
			var d: int = a + row
			indices.append_array(PackedInt32Array([a, d, c, a, c, b]))

	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
