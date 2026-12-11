class_name LaserBolt extends Node3D
# Снаряд лазерного пистолета: летит до касания, рисует синий болт,
# след из частиц, вспышку и искры при попадании.

const SPEED: float = 38.0
const MAX_DISTANCE: float = 45.0
# Слои: 1 = WorldWalls, 2 = Floor (рельеф чанка / MineFloor), 16 = (5-й слой) мобы
const COLLISION_MASK: int = 1 | 2 | 16

const COLOR_CORE := Color(0.85, 0.95, 1.0)
const COLOR_GLOW := Color(0.20, 0.55, 1.00)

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
	_build_visual()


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
	if damage_enabled and collider and collider.has_method("take_laser_hit"):
		if collider is EnemyBase:
			(collider as EnemyBase).last_attacker_peer_id = 1
		collider.take_laser_hit(damage, _dir, pos, is_crit)
	elif NetUtil.is_client() and collider is EnemyBase:
		var enemy := collider as EnemyBase
		if enemy.net_id > 0 and not enemy.is_dead():
			network_target_hit.emit(enemy.net_id)
	spawn_impact(get_parent(), pos + normal * 0.05, normal)
	global_position = pos
	_finish()


func _finish() -> void:
	_alive = false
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
	if parent == null:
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


static func spawn_impact(parent: Node, pos: Vector3, normal: Vector3) -> void:
	if parent == null:
		return
	if normal.length_squared() < 0.01:
		normal = Vector3.UP

	var root := Node3D.new()
	parent.add_child(root)
	root.global_position = pos

	# Искры
	var sparks := GPUParticles3D.new()
	sparks.one_shot = true
	sparks.explosiveness = 1.0
	sparks.amount = 22
	sparks.lifetime = 0.4
	sparks.local_coords = false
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
	pm.color_ramp = _get_glow_tex()
	pm.scale_curve = _get_shrink_tex()
	sparks.process_material = pm
	var sq := QuadMesh.new()
	sq.size = Vector2(0.08, 0.08)
	sq.material = _get_quad_mat()
	sparks.draw_pass_1 = sq
	root.add_child(sparks)
	sparks.emitting = true

	# Расширяющаяся вспышка
	var flash := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 0.25
	sm.height = 0.5
	sm.radial_segments = 8
	sm.rings = 4
	var fmat := _make_additive_mat(Color(0.5, 0.8, 1.0), 0.9)
	sm.material = fmat
	flash.mesh = sm
	flash.scale = Vector3.ONE * 0.4
	flash.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(flash)

	# Свет вспышки
	var light := OmniLight3D.new()
	light.light_color = Color(0.3, 0.6, 1.0)
	light.light_energy = 4.5
	light.omni_range = 5.5
	light.shadow_enabled = false
	root.add_child(light)

	var tw := root.create_tween().set_parallel(true)
	tw.tween_property(flash, "scale", Vector3.ONE * 1.5, 0.16)
	tw.tween_property(fmat, "albedo_color:a", 0.0, 0.16)
	tw.tween_property(light, "light_energy", 0.0, 0.28)

	root.get_tree().create_timer(0.8).timeout.connect(root.queue_free)
