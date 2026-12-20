class_name LaserBolt extends Node3D
# Снаряд лазерного пистолета: летит до касания, рисует синий болт,
# след из частиц, вспышку и искры при попадании.

const SPEED: float = 38.0
const MAX_DISTANCE: float = 45.0
# Слои: 1 = WorldWalls, 2 = Floor (рельеф чанка / MineFloor), 16 = (5-й слой) мобы
const COLLISION_MASK: int = 1 | 2 | 16

const COLOR_CORE := Color(0.85, 0.95, 1.0)
const COLOR_GLOW := Color(0.20, 0.55, 1.00)

enum ImpactSurface { GENERIC, STONE, METAL, ORGANIC }

signal network_target_hit(net_id: int)

var damage: float = 5.0   # урон лазерного пистолета по врагу
var damage_enabled: bool = true
var is_crit: bool = false # критический выстрел (Ловкость): врагу уходит метка крита

var _dir: Vector3 = Vector3.FORWARD
var _prev: Vector3 = Vector3.ZERO
var _travelled: float = 0.0
var _alive: bool = true
var _visual: Node3D
var _trail: GPUParticles3D
var _light: OmniLight3D
var _t: float = 0.0

static var _glow_tex: GradientTexture1D = null
static var _shrink_tex: CurveTexture = null
static var _quad_mat: StandardMaterial3D = null
static var _stone_chip_mesh: PrismMesh
static var _metal_spark_mesh: PrismMesh
static var _metal_spark_ramp: GradientTexture1D
static var _muzzle_vapor_mesh: QuadMesh
static var _muzzle_vapor_motion: ParticleProcessMaterial
static var _impact_marks: Array[MeshInstance3D] = []
static var _impact_mark_mesh: QuadMesh
static var _warmed_up: bool = false


static func warmup(host: Node3D, camera: Camera3D) -> void:
	if _warmed_up or DisplayServer.get_name() == "headless":
		return
	if not is_instance_valid(host) or not host.is_inside_tree() or not is_instance_valid(camera):
		return
	_warmed_up = true
	var sample := Node3D.new()
	sample.name = "LaserVisualWarmup"
	host.add_child(sample)
	sample.global_position = camera.to_global(Vector3(0.0, -0.15, -2.5))
	sample.scale = Vector3.ONE * 0.002
	var low_count := {"metal_impact_sparks": 1, "stone_impact_chips": 1}
	_spawn_impact_particles(sample, Vector3.UP, ImpactSurface.STONE, Vector3.ZERO, low_count, true)
	_spawn_impact_particles(sample, Vector3.UP, ImpactSurface.METAL, Vector3.DOWN, low_count, true)
	_spawn_muzzle_vapor(sample, sample.global_position, 1, true)
	sample.get_tree().create_timer(0.50).timeout.connect(sample.queue_free)


# ─── Запуск ───────────────────────────────────────────────────
# origin — центр игрока на высоте дула (чтобы луч поймал стену,
# если дуло оказалось внутри неё), muzzle — точка появления болта.
func launch(origin: Vector3, muzzle: Vector3, dir: Vector3) -> void:
	_dir = dir.normalized()
	_prev = origin
	global_position = muzzle
	look_at(muzzle + _dir, Vector3.UP)
	spawn_muzzle_flash(get_parent(), muzzle)


func _ready() -> void:
	if DisplayServer.get_name() != "headless":
		_build_visual()
	else:
		set_process(false)


func _build_visual() -> void:
	_visual = Node3D.new()
	add_child(_visual)

	# Яркое ядро
	var core := MeshInstance3D.new()
	var core_mesh := CapsuleMesh.new()
	core_mesh.radius = 0.018
	core_mesh.height = 0.85
	core_mesh.radial_segments = 8
	core_mesh.rings = 2
	core_mesh.material = _make_additive_mat(COLOR_CORE, 1.0)
	core.mesh = core_mesh
	core.rotation_degrees.x = 90.0
	core.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_visual.add_child(core)

	# Мягкое свечение вокруг
	var glow := MeshInstance3D.new()
	var glow_mesh := CapsuleMesh.new()
	glow_mesh.radius = 0.045
	glow_mesh.height = 1.15
	glow_mesh.radial_segments = 8
	glow_mesh.rings = 2
	glow_mesh.material = _make_additive_mat(COLOR_GLOW, 0.32)
	glow.mesh = glow_mesh
	glow.rotation_degrees.x = 90.0
	glow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_visual.add_child(glow)

	# Свет, освещающий стены по пути
	_light = OmniLight3D.new()
	_light.light_color = Color(0.3, 0.6, 1.0)
	_light.light_energy = 2.6
	_light.omni_range = 4.5
	_light.shadow_enabled = false
	add_child(_light)

	# Шлейф
	_trail = GPUParticles3D.new()
	_trail.local_coords = false
	_trail.amount = 40
	_trail.lifetime = 0.3
	_trail.fixed_fps = 60
	_trail.process_material = _make_trail_process()
	var q := QuadMesh.new()
	q.size = Vector2(0.075, 0.075)
	q.material = _get_quad_mat()
	_trail.draw_pass_1 = q
	_trail.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_trail)
	_trail.emitting = true


func _process(delta: float) -> void:
	if not _alive:
		return
	_t += delta
	# лёгкая пульсация
	var p: float = 1.0 + sin(_t * 70.0) * 0.12
	_visual.scale = Vector3(p, p, 1.0)
	_light.light_energy = 2.6 * p


func _physics_process(delta: float) -> void:
	if not _alive:
		return
	var step: float = SPEED * delta
	var to: Vector3 = global_position + _dir * step

	var q := PhysicsRayQueryParameters3D.create(_prev, to)
	q.collision_mask = COLLISION_MASK
	var hit: Dictionary = get_world_3d().direct_space_state.intersect_ray(q)
	if not hit.is_empty():
		_on_hit(hit.position, hit.normal, hit.collider)
		return

	global_position = to
	_prev = to
	_travelled += step
	if _travelled >= MAX_DISTANCE:
		_finish()


func _on_hit(pos: Vector3, normal: Vector3, collider: Object) -> void:
	var parent := get_parent()
	var surface := _impact_surface(collider, parent as WorldManager, pos, normal)
	if damage_enabled and collider and collider.has_method("take_laser_hit"):
		if collider is EnemyBase:
			(collider as EnemyBase).last_attacker_peer_id = 1
		collider.take_laser_hit(damage, _dir, pos, is_crit)
	elif NetUtil.is_client() and collider is EnemyBase:
		var enemy := collider as EnemyBase
		if enemy.net_id > 0 and not enemy.is_dead():
			network_target_hit.emit(enemy.net_id)
	spawn_impact(parent, pos + normal * 0.05, normal, surface, _dir)
	if surface == ImpactSurface.STONE or surface == ImpactSurface.METAL:
		_spawn_impact_mark(collider as StaticBody3D, pos, normal)
	global_position = pos
	_finish()


static func _impact_surface(collider: Object, world: WorldManager, pos: Vector3, normal: Vector3) -> ImpactSurface:
	var node := collider as Node
	if node == null:
		return ImpactSurface.GENERIC
	if node.get_meta(&"laser_impact_metal", false) == true:
		return ImpactSurface.METAL
	if node is EnemyBase:
		return ImpactSurface.ORGANIC
	if node is ChunkNode:
		if world != null:
			var material := world.get_material_at(pos)
			# The collision face lies between grid nodes. Probe inward when it rounds to air.
			if material == ChunkData.MaterialType.EMPTY:
				material = world.get_material_at(pos - normal * 0.65)
			var ore := GameDB.get_ore_by_material(material)
			if int(ore.get("archetype", -1)) == ChunkNode.ARCH_METALS:
				return ImpactSurface.METAL
		return ImpactSurface.STONE
	if node is StaticBody3D and node.get_parent() is ChunkNode:
		return ImpactSurface.STONE
	return ImpactSurface.GENERIC


func _finish() -> void:
	_alive = false
	if _visual != null:
		_visual.visible = false
		_light.visible = false
		_trail.emitting = false
	get_tree().create_timer(0.45).timeout.connect(queue_free)


# ─── Материалы и эффекты ──────────────────────────────────────

static func _make_additive_mat(c: Color, alpha: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.albedo_color = Color(c.r, c.g, c.b, alpha)
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m


static func _get_quad_mat() -> StandardMaterial3D:
	if _quad_mat == null:
		_quad_mat = StandardMaterial3D.new()
		_quad_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_quad_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_quad_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		_quad_mat.vertex_color_use_as_albedo = true
		_quad_mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
		_quad_mat.disable_receive_shadows = true
	return _quad_mat


static func _get_glow_tex() -> GradientTexture1D:
	if _glow_tex == null:
		var g := Gradient.new()
		g.offsets = PackedFloat32Array([0.0, 0.4, 1.0])
		g.colors = PackedColorArray([
			Color(0.85, 0.95, 1.0, 0.95),
			Color(0.25, 0.55, 1.0, 0.55),
			Color(0.10, 0.30, 1.0, 0.0),
		])
		_glow_tex = GradientTexture1D.new()
		_glow_tex.gradient = g
	return _glow_tex


static func _get_shrink_tex() -> CurveTexture:
	if _shrink_tex == null:
		var c := Curve.new()
		c.add_point(Vector2(0.0, 1.0))
		c.add_point(Vector2(1.0, 0.0))
		_shrink_tex = CurveTexture.new()
		_shrink_tex.curve = c
	return _shrink_tex


static func _make_trail_process() -> ParticleProcessMaterial:
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = 0.03
	pm.gravity = Vector3.ZERO
	pm.initial_velocity_min = 0.0
	pm.initial_velocity_max = 0.15
	pm.color_ramp = _get_glow_tex()
	pm.scale_curve = _get_shrink_tex()
	return pm


static func spawn_muzzle_flash(parent: Node, pos: Vector3) -> void:
	if parent == null or DisplayServer.get_name() == "headless":
		return
	var l := OmniLight3D.new()
	l.light_color = Color(0.35, 0.65, 1.0)
	l.light_energy = 4.0
	l.omni_range = 5.0
	l.shadow_enabled = false
	parent.add_child(l)
	l.global_position = pos
	var tw := l.create_tween()
	tw.tween_property(l, "light_energy", 0.0, 0.09)
	tw.finished.connect(l.queue_free)
	var profile := GameDB.get_weapon("laser_pistol")
	var vapor_count := clampi(int(profile.get("muzzle_vapor_particles", 3)), 0, 6)
	if vapor_count > 0:
		_spawn_muzzle_vapor(parent, pos, vapor_count)


static func _spawn_muzzle_vapor(parent: Node, pos: Vector3, amount: int, warmup_only: bool = false) -> void:
	if _muzzle_vapor_mesh == null:
		_muzzle_vapor_mesh = QuadMesh.new()
		_muzzle_vapor_mesh.size = Vector2(0.16, 0.16)
		var material := ShaderMaterial.new()
		material.shader = preload("res://shaders/cave_air_particles.gdshader")
		material.set_shader_parameter("dust_texture", AtmosphereController._build_dust_texture())
		material.set_shader_parameter("dust_color", Color(0.55, 0.64, 0.72, 0.38))
		material.set_shader_parameter("cluster_strength", 0.0)
		_muzzle_vapor_mesh.material = material
		_muzzle_vapor_motion = ParticleProcessMaterial.new()
		_muzzle_vapor_motion.direction = Vector3.UP
		_muzzle_vapor_motion.spread = 35.0
		_muzzle_vapor_motion.initial_velocity_min = 0.22
		_muzzle_vapor_motion.initial_velocity_max = 0.55
		_muzzle_vapor_motion.gravity = Vector3.ZERO
		var growth := CurveTexture.new()
		growth.curve = Curve.new()
		growth.curve.add_point(Vector2(0.0, 0.30))
		growth.curve.add_point(Vector2(1.0, 1.0))
		_muzzle_vapor_motion.scale_curve = growth
	var vapor := GPUParticles3D.new()
	vapor.emitting = false
	vapor.one_shot = true
	vapor.explosiveness = 0.9
	vapor.amount = amount
	vapor.local_coords = warmup_only
	vapor.lifetime = 0.35
	vapor.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	vapor.process_material = _muzzle_vapor_motion
	vapor.draw_pass_1 = _muzzle_vapor_mesh
	parent.add_child(vapor)
	vapor.global_position = pos
	vapor.finished.connect(vapor.queue_free)
	vapor.emitting = true


static func _get_stone_chip_mesh() -> PrismMesh:
	if _stone_chip_mesh == null:
		_stone_chip_mesh = PrismMesh.new()
		_stone_chip_mesh.size = Vector3(0.065, 0.040, 0.050)
		var material := ShaderMaterial.new()
		material.shader = preload("res://shaders/laser_stone_chip.gdshader")
		_stone_chip_mesh.material = material
	return _stone_chip_mesh


static func _get_metal_spark_mesh() -> PrismMesh:
	if _metal_spark_mesh == null:
		_metal_spark_mesh = PrismMesh.new()
		_metal_spark_mesh.size = Vector3(0.016, 0.185, 0.016)
		var material := ShaderMaterial.new()
		material.shader = preload("res://shaders/laser_metal_spark.gdshader")
		_metal_spark_mesh.material = material
	return _metal_spark_mesh


static func _spawn_impact_mark(body: StaticBody3D, pos: Vector3, normal: Vector3) -> void:
	if DisplayServer.get_name() == "headless" or not is_instance_valid(body):
		return
	if not body.is_inside_tree() or normal.length_squared() < 0.01:
		return
	for index in range(_impact_marks.size() - 1, -1, -1):
		if not is_instance_valid(_impact_marks[index]):
			_impact_marks.remove_at(index)
	if _impact_marks.size() >= 24:
		_impact_marks.pop_front().queue_free()
	if _impact_mark_mesh == null:
		_impact_mark_mesh = QuadMesh.new()
		_impact_mark_mesh.size = Vector2(0.28, 0.28)
	var mark := MeshInstance3D.new()
	mark.mesh = _impact_mark_mesh
	mark.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var material := ShaderMaterial.new()
	material.shader = preload("res://shaders/explosion_scorch.gdshader")
	material.set_shader_parameter("heat", 0.18)
	material.set_shader_parameter("seed", randf() * 100.0)
	mark.material_override = material
	body.add_child(mark)
	var outward := normal.normalized()
	mark.global_position = pos + outward * 0.014
	mark.look_at(mark.global_position - outward, Vector3.RIGHT if absf(outward.y) > 0.95 else Vector3.UP)
	_impact_marks.append(mark)
	if body is ChunkNode:
		(body as ChunkNode).wall_geometry_rebuilt.connect(mark.queue_free, CONNECT_ONE_SHOT)
	var tween := mark.create_tween().set_parallel(true)
	tween.tween_method(func(value: float) -> void:
		material.set_shader_parameter("heat", value)
	, 0.18, 0.0, 0.35)
	tween.tween_method(func(value: float) -> void:
		material.set_shader_parameter("fade", value)
	, 1.0, 0.0, 2.0).set_delay(5.0)
	tween.chain().tween_callback(mark.queue_free)


static func _get_metal_spark_ramp() -> GradientTexture1D:
	if _metal_spark_ramp == null:
		var gradient := Gradient.new()
		gradient.offsets = PackedFloat32Array([0.0, 0.25, 0.70, 1.0])
		gradient.colors = PackedColorArray([Color(1.7, 1.25, 0.66, 1.0),
			Color(1.4, 0.57, 0.16, 1.0), Color(0.85, 0.19, 0.035, 0.65), Color(0.30, 0.05, 0.01, 0.0)])
		_metal_spark_ramp = GradientTexture1D.new()
		_metal_spark_ramp.gradient = gradient
		_metal_spark_ramp.use_hdr = true
	return _metal_spark_ramp


static func spawn_impact(parent: Node, pos: Vector3, normal: Vector3,
		surface: ImpactSurface = ImpactSurface.GENERIC, incoming: Vector3 = Vector3.ZERO) -> void:
	if parent == null or DisplayServer.get_name() == "headless":
		return
	if normal.length_squared() < 0.01:
		normal = Vector3.UP

	var root := Node3D.new()
	parent.add_child(root)
	root.global_position = pos

	var stone := surface == ImpactSurface.STONE
	var metal := surface == ImpactSurface.METAL
	var organic := surface == ImpactSurface.ORGANIC
	var profile: Dictionary = GameDB.get_weapon("laser_pistol") if stone or metal else {}
	if stone and parent is WorldManager:
		(parent as WorldManager).emit_rock_impact_dust(pos, int(profile.get("stone_impact_dust", 5)))

	if not organic:
		_spawn_impact_particles(root, normal, surface, incoming, profile)

	# Расширяющаяся вспышка
	var flash := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 0.25
	sm.height = 0.5
	sm.radial_segments = 8
	sm.rings = 4
	var tint := Color(1.0, 0.64, 0.25) if metal else Color(0.5, 0.8, 1.0)
	var fmat := _make_additive_mat(tint, 0.55 if organic else 0.9)
	sm.material = fmat
	flash.mesh = sm
	flash.scale = Vector3.ONE * 0.4
	flash.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(flash)

	var light := OmniLight3D.new()
	light.light_color = tint
	light.light_energy = 2.0 if organic else 4.5
	light.omni_range = 3.0 if organic else 5.5
	light.shadow_enabled = false
	root.add_child(light)

	var tw := root.create_tween().set_parallel(true)
	var duration := 0.12 if organic else 0.16
	tw.tween_property(flash, "scale", Vector3.ONE * (0.75 if organic else 1.5), duration)
	tw.tween_property(fmat, "albedo_color:a", 0.0, duration)
	tw.tween_property(light, "light_energy", 0.0, 0.28)

	root.get_tree().create_timer(0.8).timeout.connect(root.queue_free)


static func _spawn_impact_particles(root: Node3D, normal: Vector3, surface: ImpactSurface,
		incoming: Vector3, profile: Dictionary, warmup_only: bool = false) -> void:
	var sparks := GPUParticles3D.new()
	sparks.one_shot = true
	sparks.explosiveness = 1.0
	sparks.amount = 22
	sparks.lifetime = 0.4
	sparks.local_coords = warmup_only
	sparks.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var pm := ParticleProcessMaterial.new()
	pm.direction = normal
	pm.spread = 70.0
	pm.initial_velocity_min = 2.5
	pm.initial_velocity_max = 6.0
	pm.gravity = Vector3(0, -5.0, 0)
	pm.damping_min = 2.0
	pm.damping_max = 4.0
	pm.scale_min = 0.5
	pm.scale_max = 1.0
	pm.scale_curve = _get_shrink_tex()
	sparks.process_material = pm
	if surface == ImpactSurface.STONE:
		sparks.amount = clampi(int(profile.get("stone_impact_chips", 9)), 1, 16)
		pm.angle_min = -180.0
		pm.angle_max = 180.0
		pm.angular_velocity_min = -260.0
		pm.angular_velocity_max = 260.0
		sparks.draw_pass_1 = _get_stone_chip_mesh()
	elif surface == ImpactSurface.METAL:
		sparks.amount = clampi(int(profile.get("metal_impact_sparks", 14)), 1, 20)
		sparks.lifetime = 0.27
		sparks.transform_align = GPUParticles3D.TRANSFORM_ALIGN_Y_TO_VELOCITY
		if incoming.length_squared() > 0.01:
			pm.direction = (incoming.normalized().bounce(normal) + normal * 0.8).normalized()
		pm.spread = 32.0
		pm.initial_velocity_min = 5.0
		pm.initial_velocity_max = 10.0
		pm.color_ramp = _get_metal_spark_ramp()
		sparks.draw_pass_1 = _get_metal_spark_mesh()
	else:
		pm.color_ramp = _get_glow_tex()
		var sq := QuadMesh.new()
		sq.size = Vector2(0.08, 0.08)
		sq.material = _get_quad_mat()
		sparks.draw_pass_1 = sq
	root.add_child(sparks)
	sparks.emitting = true
