class_name ExplosionFX extends Node3D
# Многослойный ПК-взрыв динамита (с поддержкой тиров high/medium/low и headless-безопасностью).

const FIREBALL_SHADER: Shader = preload("res://shaders/explosion_fireball.gdshader")
const SHOCKWAVE_SHADER: Shader = preload("res://shaders/explosion_shockwave.gdshader")
const SCORCH_SHADER: Shader = preload("res://shaders/explosion_scorch.gdshader")

const MAX_DEBRIS: int = 32
const MAX_SCORCHES: int = 20

static var _active_debris: Array[RigidBody3D] = []
static var _active_scorches: Array[Node3D] = []
static var _blast_slot_cursor: int = 0
static var _warmed_up: bool = false
static var _cached_fireball_mesh: SphereMesh = null
static var _cached_shockwave_mesh: SphereMesh = null
static var _cached_debris_mesh: BoxMesh = null


static func _get_fireball_mesh() -> SphereMesh:
	# 10x6 вместо 14x8: тот же силуэт при вдвое меньшем овердроу на кадре детонации.
	if _cached_fireball_mesh == null:
		_cached_fireball_mesh = SphereMesh.new()
		_cached_fireball_mesh.radius = 0.52
		_cached_fireball_mesh.height = 1.04
		_cached_fireball_mesh.radial_segments = 10
		_cached_fireball_mesh.rings = 6
	return _cached_fireball_mesh


static func _get_shockwave_mesh() -> SphereMesh:
	if _cached_shockwave_mesh == null:
		_cached_shockwave_mesh = SphereMesh.new()
		_cached_shockwave_mesh.radius = 0.5
		_cached_shockwave_mesh.height = 1.0
		_cached_shockwave_mesh.radial_segments = 24
		_cached_shockwave_mesh.rings = 12
	return _cached_shockwave_mesh


static func _get_debris_mesh() -> BoxMesh:
	if _cached_debris_mesh == null:
		_cached_debris_mesh = BoxMesh.new()
		_cached_debris_mesh.size = Vector3(0.16, 0.13, 0.16)
	return _cached_debris_mesh


# Прогрев PSO трёх шейдеров взрыва и пайплайнов GPUParticles3D под экраном загрузки:
# первый динамит в сессии не должен фризить на компиляции пайплайнов.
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
	root.name = "ExplosionWarmup"
	host.add_child(root)
	if camera != null and is_instance_valid(camera):
		root.global_position = camera.global_position - camera.global_transform.basis.z * 2.5
	else:
		root.global_position = Vector3(0.0, 1.0, 0.0)
	root.scale = Vector3.ONE * 0.002

	# 1. Fireball и shockwave — оба сферами, но с разными шейдерами.
	var fb := MeshInstance3D.new()
	fb.mesh = _get_fireball_mesh()
	fb.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	fb.extra_cull_margin = 16384.0
	var fb_mat := ShaderMaterial.new()
	fb_mat.shader = FIREBALL_SHADER
	fb_mat.set_shader_parameter("progress", 0.35)
	fb_mat.set_shader_parameter("seed", 12.0)
	fb_mat.set_shader_parameter("displace_amp", 0.3)
	fb_mat.set_shader_parameter("tint_color", Color(1.0, 0.55, 0.15))
	fb.material_override = fb_mat
	root.add_child(fb)

	var sw := MeshInstance3D.new()
	sw.mesh = _get_shockwave_mesh()
	sw.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	sw.extra_cull_margin = 16384.0
	var sw_mat := ShaderMaterial.new()
	sw_mat.shader = SHOCKWAVE_SHADER
	sw_mat.set_shader_parameter("strength", 0.02)
	sw_mat.set_shader_parameter("fade", 0.5)
	sw_mat.set_shader_parameter("rim_color", Color(1.0, 0.55, 0.15))
	sw.material_override = sw_mat
	root.add_child(sw)

	# 2. Скорч на полу — PlaneMesh со своим шейдером.
	var sc := MeshInstance3D.new()
	var spm := PlaneMesh.new()
	spm.size = Vector2(0.4, 0.4)
	sc.mesh = spm
	sc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	sc.extra_cull_margin = 16384.0
	var sc_mat := ShaderMaterial.new()
	sc_mat.shader = SCORCH_SHADER
	sc_mat.set_shader_parameter("heat", 0.5)
	sc_mat.set_shader_parameter("seed", 7.0)
	sc_mat.set_shader_parameter("fade", 0.5)
	sc.material_override = sc_mat
	root.add_child(sc)

	# 3. GPUParticles3D с одним прогоном всех трёх draw-pass (sparks/smoke/embers/steam).
	for pass_mesh: Mesh in [_sparks_mesh(), _smoke_mesh(), _steam_mesh()]:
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
		pm.emission_sphere_radius = 0.05
		gp.process_material = pm
		gp.draw_pass_1 = pass_mesh
		root.add_child(gp)
		gp.emitting = true

	tree.create_timer(0.18, true, false, true).timeout.connect(func() -> void:
		if is_instance_valid(root):
			root.queue_free()
	)


static func _sparks_mesh() -> BoxMesh:
	var bm := BoxMesh.new()
	bm.size = Vector3(0.025, 0.26, 0.025)
	var sm := StandardMaterial3D.new()
	sm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	sm.albedo_color = Color(2.5, 2.4, 2.0)
	bm.material = sm
	return bm


static func _smoke_mesh() -> SphereMesh:
	var s_mesh := SphereMesh.new()
	s_mesh.radius = 0.34
	s_mesh.height = 0.68
	s_mesh.radial_segments = 7
	s_mesh.rings = 5
	var s_mat := StandardMaterial3D.new()
	s_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	s_mat.vertex_color_use_as_albedo = true
	s_mat.roughness = 1.0
	s_mesh.material = s_mat
	return s_mesh


static func _steam_mesh() -> SphereMesh:
	var sm := SphereMesh.new()
	sm.radius = 0.35
	sm.height = 0.70
	sm.radial_segments = 7
	sm.rings = 5
	var mat := StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(0.85, 0.90, 0.95, 0.42)
	mat.roughness = 1.0
	sm.material = mat
	return sm


static func spawn(
	parent: Node,
	blast_pos: Vector3,
	blast_radius: float = 3.2,
	rock_color: Color = Color(0.45, 0.38, 0.32),
	tint_color: Color = Color(1.0, 0.55, 0.15),
	world_manager: Node = null,
	ore_collected: Dictionary = {},
	fx_tier: String = "high"
) -> ExplosionFX:
	if parent == null or not is_instance_valid(parent):
		return null
	var fx := ExplosionFX.new()
	fx.name = "ExplosionFX"
	parent.add_child(fx)
	fx.global_position = blast_pos
	fx._start(parent, blast_pos, blast_radius, rock_color, tint_color, world_manager, ore_collected, fx_tier)
	return fx


func _start(
	parent: Node,
	blast_pos: Vector3,
	blast_radius: float,
	rock_color: Color,
	tint_color: Color,
	world_manager: Node,
	ore_collected: Dictionary,
	fx_tier: String
) -> void:
	# В headless не создаём GPU-шейдеры и частицы, но корректно завершаем жизненный цикл.
	if DisplayServer.get_name() == "headless":
		get_tree().create_timer(0.05).timeout.connect(queue_free)
		return

	var is_high: bool = (fx_tier == "high")
	var is_med_plus: bool = (fx_tier != "low")
	var mine: Node = null
	if is_instance_valid(world_manager) and world_manager.has_method("emit_rock_impact_dust"):
		mine = world_manager
		var dust_pos := blast_pos
		dust_pos.y = maxf(dust_pos.y, float(mine.call("get_floor_height_at", dust_pos)) + 0.16)
		mine.call("emit_rock_impact_dust", dust_pos, 20 if is_high else (14 if is_med_plus else 8))

	# Проверяем, был ли Люмит в зоне взрыва — даёт голубоватый оттенок вспышки
	var eff_tint: Color = tint_color
	if ore_collected.has(ChunkData.MaterialType.ORE_LUMIT):
		eff_tint = Color(0.35, 0.85, 1.0)

	_spawn_flash_light(blast_radius, eff_tint, is_high)
	_spawn_fireball_cluster(blast_radius, eff_tint, 4 if is_high else (3 if is_med_plus else 2))
	_spawn_sparks_particles(eff_tint, 75 if is_high else (45 if is_med_plus else 25))

	if is_med_plus:
		_spawn_ground_ring(blast_radius, eff_tint)
		_spawn_smoke_and_embers(is_high)
		_spawn_scorch_mark(parent, blast_pos, blast_radius)
		_push_wall_heat(blast_pos, blast_radius)

	if is_high:
		_spawn_shockwave_refraction(blast_radius, eff_tint)
		_spawn_physical_debris(parent, blast_pos, rock_color, 6, mine)
		_spawn_world_reactions(blast_pos, world_manager, ore_collected)
		_trigger_hitstop(blast_pos)

	get_tree().create_timer(4.0, true, false, true).timeout.connect(queue_free)


func _spawn_flash_light(blast_radius: float, tint: Color, with_shadows: bool) -> void:
	var light := OmniLight3D.new()
	light.position = Vector3(0.0, 0.95, 0.0)
	light.light_color = Color(1.0, 0.94, 0.78).lerp(tint, 0.25)
	light.light_energy = 18.0 if with_shadows else 10.0
	light.omni_range = maxf(18.0, blast_radius * 5.5)
	# Тени вспышки отключены всегда: в Forward+ OmniLight3D с shadow_enabled
	# рендерит 6 карт за кадр, а кадр детонации и без того самый тяжёлый.
	light.shadow_enabled = false
	add_child(light)

	var tw := create_tween()
	tw.tween_interval(0.06)
	tw.set_parallel(true)
	tw.tween_property(light, "light_energy", 0.0, 0.44).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_QUAD)
	tw.tween_property(light, "light_color", tint.darkened(0.4), 0.44)
	tw.chain().tween_callback(func():
		if is_instance_valid(light):
			light.shadow_enabled = false
			light.visible = false
	)


func _spawn_fireball_cluster(blast_radius: float, tint: Color, count: int) -> void:
	var base_sph := _get_fireball_mesh()

	for i in range(count):
		var mi := MeshInstance3D.new()
		mi.mesh = base_sph
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

		var mat := ShaderMaterial.new()
		mat.shader = FIREBALL_SHADER
		mat.set_shader_parameter("progress", 0.0)
		mat.set_shader_parameter("seed", randf_range(0.0, 100.0))
		mat.set_shader_parameter("displace_amp", randf_range(0.28, 0.46))
		mat.set_shader_parameter("tint_color", tint)
		mi.material_override = mat

		if i == 0:
			mi.position = Vector3(0.0, 0.55, 0.0)
		else:
			var ang: float = (TAU * float(i - 1) / float(maxi(1, count - 1))) + randf_range(-0.35, 0.35)
			var r_off: float = randf_range(0.35, 1.05)
			mi.position = Vector3(cos(ang) * r_off, randf_range(0.25, 0.95), sin(ang) * r_off)

		mi.scale = Vector3.ONE * 0.2
		add_child(mi)

		var delay: float = 0.0 if i == 0 else randf_range(0.02, 0.09)
		var target_sc: float = blast_radius * (0.95 if i == 0 else randf_range(0.48, 0.80))
		var dur: float = randf_range(0.62, 0.92)

		var tw := create_tween()
		if delay > 0.0:
			tw.tween_interval(delay)
		tw.set_parallel(true)
		tw.tween_property(mi, "scale", Vector3.ONE * target_sc, 0.16).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
		tw.tween_property(mi, "position:y", mi.position.y + randf_range(0.45, 1.05), dur)
		tw.tween_method(func(v: float): mat.set_shader_parameter("progress", v), 0.0, 1.0, dur)
		tw.chain().tween_callback(func():
			if is_instance_valid(mi):
				mi.visible = false
		)


func _spawn_shockwave_refraction(blast_radius: float, tint: Color) -> void:
	var mi := MeshInstance3D.new()
	mi.mesh = _get_shockwave_mesh()
	mi.position = Vector3(0.0, 0.5, 0.0)
	mi.scale = Vector3.ONE * 0.45
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	var mat := ShaderMaterial.new()
	mat.shader = SHOCKWAVE_SHADER
	mat.set_shader_parameter("strength", 0.045)
	mat.set_shader_parameter("fade", 1.0)
	mat.set_shader_parameter("rim_color", tint)
	mi.material_override = mat
	add_child(mi)

	var tw := create_tween().set_parallel(true)
	tw.tween_property(mi, "scale", Vector3.ONE * (blast_radius * 3.1), 0.24).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_method(func(v: float): mat.set_shader_parameter("fade", v), 1.0, 0.0, 0.24)
	tw.chain().tween_callback(func():
		if is_instance_valid(mi):
			mi.visible = false
	)


func _spawn_ground_ring(blast_radius: float, tint: Color) -> void:
	var mi := MeshInstance3D.new()
	var tor := TorusMesh.new()
	tor.inner_radius = 0.82
	tor.outer_radius = 1.0
	tor.rings = 28
	tor.ring_segments = 8
	mi.mesh = tor
	mi.position = Vector3(0.0, 0.06, 0.0)
	mi.scale = Vector3(0.35, 0.08, 0.35)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mat.albedo_color = Color(tint.r * 1.4, tint.g * 1.4, tint.b * 1.4, 0.85)
	mi.material_override = mat
	add_child(mi)

	var end_r: float = blast_radius * 1.35
	var tw := create_tween().set_parallel(true)
	tw.tween_property(mi, "scale", Vector3(end_r, 0.04, end_r), 0.24).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_property(mat, "albedo_color:a", 0.0, 0.24)
	tw.chain().tween_callback(func():
		if is_instance_valid(mi):
			mi.visible = false
	)


func _spawn_sparks_particles(tint: Color, amount_cnt: int) -> void:
	var gp := GPUParticles3D.new()
	gp.position = Vector3(0.0, 0.45, 0.0)
	gp.one_shot = true
	gp.explosiveness = 0.96
	gp.amount = amount_cnt
	gp.lifetime = 0.58
	gp.local_coords = false
	gp.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = 0.35
	pm.direction = Vector3(0.0, 0.65, 0.0)
	pm.spread = 82.0
	pm.initial_velocity_min = 8.5
	pm.initial_velocity_max = 17.5
	pm.gravity = Vector3(0.0, -15.0, 0.0)
	pm.damping_min = 1.5
	pm.damping_max = 3.0
	pm.scale_min = 0.6
	pm.scale_max = 1.4
	pm.particle_flag_align_y = true
	gp.process_material = pm

	var bm := BoxMesh.new()
	bm.size = Vector3(0.025, 0.26, 0.025)
	var sm := StandardMaterial3D.new()
	sm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	sm.albedo_color = Color(1.0, 0.95, 0.80).lerp(tint, 0.4) * 2.5
	bm.material = sm
	gp.draw_pass_1 = bm

	add_child(gp)
	gp.emitting = true


func _spawn_smoke_and_embers(is_high: bool) -> void:
	# 1. Густой дым и каменная пыль
	var smoke := GPUParticles3D.new()
	smoke.position = Vector3(0.0, 0.55, 0.0)
	smoke.one_shot = true
	smoke.explosiveness = 0.86
	smoke.amount = 34 if is_high else 18
	smoke.lifetime = 2.4
	smoke.local_coords = false
	smoke.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	var spm := ParticleProcessMaterial.new()
	spm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	spm.emission_sphere_radius = 0.75
	spm.direction = Vector3(0.0, 0.8, 0.0)
	spm.spread = 78.0
	spm.initial_velocity_min = 2.0
	spm.initial_velocity_max = 5.8
	spm.gravity = Vector3(0.0, 0.55, 0.0)
	spm.damping_min = 2.2
	spm.damping_max = 3.6
	spm.scale_min = 0.55
	spm.scale_max = 1.55
	var grad := Gradient.new()
	grad.set_color(0, Color(0.22, 0.19, 0.17, 0.65))
	grad.set_color(1, Color(0.08, 0.08, 0.09, 0.0))
	var gtex := GradientTexture1D.new()
	gtex.gradient = grad
	spm.color_ramp = gtex
	smoke.process_material = spm

	var s_mesh := SphereMesh.new()
	s_mesh.radius = 0.34
	s_mesh.height = 0.68
	s_mesh.radial_segments = 7
	s_mesh.rings = 5
	var s_mat := StandardMaterial3D.new()
	s_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	s_mat.vertex_color_use_as_albedo = true
	s_mat.roughness = 1.0
	s_mesh.material = s_mat
	smoke.draw_pass_1 = s_mesh
	add_child(smoke)
	smoke.emitting = true

	# 2. Медленно парящие угольки
	var emb := GPUParticles3D.new()
	emb.position = Vector3(0.0, 0.4, 0.0)
	emb.one_shot = true
	emb.explosiveness = 0.65
	emb.amount = 28 if is_high else 14
	emb.lifetime = 3.1
	emb.local_coords = false
	emb.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	var epm := ParticleProcessMaterial.new()
	epm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	epm.emission_sphere_radius = 1.1
	epm.direction = Vector3(0.0, 1.0, 0.0)
	epm.spread = 65.0
	epm.initial_velocity_min = 1.0
	epm.initial_velocity_max = 3.2
	epm.gravity = Vector3(0.0, 0.35, 0.0)
	epm.damping_min = 0.6
	epm.damping_max = 1.4
	epm.scale_min = 0.5
	epm.scale_max = 1.2
	emb.process_material = epm

	var e_mesh := BoxMesh.new()
	e_mesh.size = Vector3(0.04, 0.04, 0.04)
	var e_mat := StandardMaterial3D.new()
	e_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	e_mat.albedo_color = Color(2.6, 0.85, 0.16)
	e_mesh.material = e_mat
	emb.draw_pass_1 = e_mesh
	add_child(emb)
	emb.emitting = true


func _spawn_physical_debris(parent: Node, blast_pos: Vector3, rock_color: Color, count: int, mine: Node) -> void:
	for i in range(count):
		while _active_debris.size() >= MAX_DEBRIS:
			var old: RigidBody3D = _active_debris.pop_front()
			if is_instance_valid(old):
				old.queue_free()

		var rb := RigidBody3D.new()
		rb.collision_layer = 0
		rb.collision_mask = 3
		rb.mass = 0.45
		rb.linear_damp = 0.6
		rb.angular_damp = 0.9
		if is_instance_valid(mine):
			rb.contact_monitor = true
			rb.max_contacts_reported = 2
			rb.body_entered.connect(_on_debris_contact.bind(rb, mine))
		# Даём камням уснуть, как только они остановились: спящее тело не
		# пересчитывает контакты с только что перезапечёнными ConcavePolygonShape3D.
		rb.can_sleep = true

		var col := CollisionShape3D.new()
		var shp := SphereShape3D.new()
		shp.radius = 0.09
		col.shape = shp
		rb.add_child(col)

		var mi := MeshInstance3D.new()
		mi.mesh = _get_debris_mesh()
		mi.scale = Vector3(randf_range(0.62, 1.38), randf_range(0.62, 1.38), randf_range(0.62, 1.38))
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var mat := StandardMaterial3D.new()
		mat.albedo_color = rock_color.darkened(randf_range(0.0, 0.32))
		mat.roughness = 0.9
		mi.material_override = mat
		rb.add_child(mi)

		parent.add_child(rb)
		var ang: float = randf_range(0.0, TAU)
		rb.global_position = blast_pos + Vector3(cos(ang) * 0.35, randf_range(0.25, 0.85), sin(ang) * 0.35)
		var spd: float = randf_range(5.2, 11.2)
		rb.linear_velocity = Vector3(cos(ang) * spd, randf_range(3.5, 7.2), sin(ang) * spd)
		rb.angular_velocity = Vector3(randf_range(-16.0, 16.0), randf_range(-16.0, 16.0), randf_range(-16.0, 16.0))

		_active_debris.append(rb)
		rb.get_tree().create_timer(1.8).timeout.connect(func():
			if is_instance_valid(rb):
				rb.freeze = true
		)
		rb.get_tree().create_timer(11.0).timeout.connect(func():
			if is_instance_valid(rb):
				_active_debris.erase(rb)
				rb.queue_free()
		)


static func _on_debris_contact(body: Node, stone: RigidBody3D, mine: Node) -> void:
	if not body is StaticBody3D or not is_instance_valid(mine) or stone.has_meta("dust_landed"):
		return
	var at := stone.global_position
	var floor_y := float(mine.call("get_floor_height_at", at))
	if absf(at.y - floor_y) > 0.25:
		return
	stone.set_meta("dust_landed", true)
	stone.set_deferred("contact_monitor", false)
	mine.call_deferred("emit_rock_impact_dust", Vector3(at.x, floor_y + 0.12, at.z), 5)


func _spawn_scorch_mark(parent: Node, blast_pos: Vector3, blast_radius: float) -> void:
	if parent == null or not is_instance_valid(parent) or not parent.is_inside_tree():
		return

	# Чистим уже освобождённые ссылки и соблюдаем лимит
	for i in range(_active_scorches.size() - 1, -1, -1):
		if not is_instance_valid(_active_scorches[i]):
			_active_scorches.remove_at(i)

	while _active_scorches.size() >= MAX_SCORCHES:
		var old: Node3D = _active_scorches.pop_front()
		if is_instance_valid(old):
			old.queue_free()

	var mi := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	var sz: float = blast_radius * 2.15
	pm.size = Vector2(sz, sz)
	mi.mesh = pm
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	var mat := ShaderMaterial.new()
	mat.shader = SCORCH_SHADER
	mat.set_shader_parameter("heat", 1.0)
	mat.set_shader_parameter("seed", randf_range(0.0, 100.0))
	mat.set_shader_parameter("fade", 1.0)
	mi.material_override = mat

	parent.add_child(mi)
	if not is_instance_valid(mi) or not mi.is_inside_tree():
		return

	mi.global_position = Vector3(blast_pos.x, 0.026, blast_pos.z)
	mi.rotation.y = randf_range(0.0, TAU)
	_active_scorches.append(mi)

	var tw := mi.create_tween()
	tw.tween_method(func(v: float):
		if is_instance_valid(mi) and is_instance_valid(mat):
			mat.set_shader_parameter("heat", v)
	, 1.0, 0.0, 5.2).set_ease(Tween.EASE_OUT)

func _push_wall_heat(blast_pos: Vector3, blast_radius: float) -> void:
	var slot_name: String = "blast_0" if (_blast_slot_cursor % 2 == 0) else "blast_1"
	_blast_slot_cursor += 1
	var r: float = blast_radius * 1.9
	RenderingServer.global_shader_parameter_set(slot_name, Vector4(blast_pos.x, blast_pos.z, r, 1.0))
	var tw := create_tween()
	tw.tween_method(func(h: float):
		RenderingServer.global_shader_parameter_set(slot_name, Vector4(blast_pos.x, blast_pos.z, r, h))
	, 1.0, 0.0, 4.2).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_QUAD)


func _spawn_world_reactions(blast_pos: Vector3, world_manager: Node, ore_collected: Dictionary) -> void:
	# 1. Пар от воды или брызги от лавы рядом с эпицентром
	if world_manager != null and is_instance_valid(world_manager) and world_manager.has_method("get_liquid_at"):
		var found_water: bool = false
		var found_lava: bool = false
		for off in [Vector3.ZERO, Vector3(1.6, 0, 0), Vector3(-1.6, 0, 0), Vector3(0, 0, 1.6), Vector3(0, 0, -1.6)]:
			var liq: Dictionary = world_manager.call("get_liquid_at", blast_pos + off)
			var ltype: int = int(liq.get("type", 0))
			if float(liq.get("level", 0.0)) > 0.08:
				if ltype == ChunkData.LiquidType.WATER:
					found_water = true
				elif ltype == ChunkData.LiquidType.LAVA:
					found_lava = true
		if found_water:
			_spawn_steam_burst()
		if found_lava:
			_spawn_sparks_particles(Color(1.0, 0.18, 0.04), 35)

	# 2. Цветные искры руды, если динамит зацепил жилу
	for raw_k in ore_collected.keys():
		var m_id: int = int(raw_k)
		if OreCatalog.ORE_DEFS.has(m_id):
			var oc: Color = OreCatalog.ORE_DEFS[m_id].get("color", Color(0.4, 0.85, 1.0))
			_spawn_sparks_particles(oc, 28)
			break


func _spawn_steam_burst() -> void:
	var gp := GPUParticles3D.new()
	gp.position = Vector3(0.0, 0.35, 0.0)
	gp.one_shot = true
	gp.explosiveness = 0.78
	gp.amount = 28
	gp.lifetime = 2.0
	gp.local_coords = false
	gp.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = 1.0
	pm.direction = Vector3(0.0, 1.0, 0.0)
	pm.spread = 45.0
	pm.initial_velocity_min = 2.2
	pm.initial_velocity_max = 4.5
	pm.gravity = Vector3(0.0, 1.2, 0.0)
	pm.damping_min = 1.5
	pm.damping_max = 2.5
	gp.process_material = pm

	var sm := SphereMesh.new()
	sm.radius = 0.35
	sm.height = 0.70
	sm.radial_segments = 7
	sm.rings = 5
	var mat := StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(0.85, 0.90, 0.95, 0.42)
	mat.roughness = 1.0
	sm.material = mat
	gp.draw_pass_1 = sm
	add_child(gp)
	gp.emitting = true


func _trigger_hitstop(blast_pos: Vector3) -> void:
	var player := Net.local_player as Node3D
	if player == null or not is_instance_valid(player):
		return
	if player.global_position.distance_to(blast_pos) > 9.0:
		return
	Engine.time_scale = 0.12
	get_tree().create_timer(0.045, true, false, true).timeout.connect(func():
		Engine.time_scale = 1.0
	)
