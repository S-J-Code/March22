class_name DynamiteEntity extends RigidBody3D
# Брошенный динамит: фитиль горит ~2.2 с, затем взрыв — вырезает породу,
# бьёт врагов в радиусе и задевает игрока, если тот слишком близко.

@export var fuse_time: float = 2.2
@export var blast_radius: float = 3.2
@export var blast_strength: float = 340.0     # сила вырезания породы (в сейв пишется дельта)
@export var damage: float = 45.0
@export var damage_radius: float = 4.5
@export var knockback: float = 7.0
@export var self_damage: float = 25.0
@export var self_radius: float = 3.5
@export var self_breach_chance: float = 0.4

var world_manager: WorldManager = null

var _fuse_left: float = 2.2
var _exploded: bool = false
var _was_airborne: bool = false
var _landing_done: bool = false
var _light: OmniLight3D
var _body_mat: StandardMaterial3D

signal exploded(pos: Vector3)


func _init() -> void:
	collision_layer = 8    # Pickups / Interactables
	collision_mask = 3     # WorldWalls + Floor
	linear_damp = 1.0
	angular_damp = 1.2
	mass = 0.6


func _ready() -> void:
	_fuse_left = fuse_time

	contact_monitor = true
	max_contacts_reported = 2
	body_entered.connect(_on_body_entered)

	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.22, 0.22, 0.34)
	col.shape = box
	add_child(col)

	var mi := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = Vector3(0.22, 0.22, 0.34)
	mi.mesh = mesh
	_body_mat = StandardMaterial3D.new()
	_body_mat.albedo_color = Color(0.85, 0.22, 0.14)
	_body_mat.roughness = 0.6
	mi.material_override = _body_mat
	add_child(mi)

	_light = OmniLight3D.new()
	_light.light_color = Color(1.0, 0.35, 0.2)
	_light.light_energy = 2.0
	_light.omni_range = 4.0
	_light.shadow_enabled = false
	add_child(_light)


func _on_body_entered(_body: Node) -> void:
	if not _was_airborne or _landing_done or _exploded:
		return
	_landing_done = true
	_was_airborne = false
	GroundSurface.announce_landing(self, world_manager)


func _process(delta: float) -> void:
	if _exploded:
		return
	if not _landing_done and absf(linear_velocity.y) > 1.2:
		_was_airborne = true
	_fuse_left -= delta
	# Мигание фитиля ускоряется к концу
	var t: float = clampf(_fuse_left / maxf(fuse_time, 0.01), 0.0, 1.0)
	var freq: float = 8.0 + (1.0 - t) * 40.0
	var flicker: float = 0.6 + 0.4 * sin(Time.get_ticks_msec() * 0.001 * freq)
	if _light:
		_light.light_energy = (1.0 + (1.0 - t) * 4.0) * flicker
	if _body_mat:
		_body_mat.emission_enabled = true
		_body_mat.emission = Color(1.0, 0.4, 0.15)
		_body_mat.emission_energy_multiplier = (0.5 + (1.0 - t) * 3.0) * flicker

	if _fuse_left <= 0.0:
		explode()


func explode() -> void:
	if _exploded:
		return
	_exploded = true

	var blast_pos: Vector3 = global_position

	# 1. Порода: apply_brush сам запишет дельту в сейв и разбудит карманы воды/лавы.
	# Взрыв не подчиняется «медленной простой породе» — он рвёт её как раньше.
	if world_manager != null and is_instance_valid(world_manager):
		world_manager.apply_brush(blast_pos, blast_radius, -blast_strength, -1, true, true, true, 1.0)

	# 2. Враги в радиусе
	for n in get_tree().get_nodes_in_group("enemies"):
		var e := n as Node3D
		if e == null or not is_instance_valid(e):
			continue
		if e.has_method("is_dead") and bool(e.call("is_dead")):
			continue
		var to_e: Vector3 = e.global_position - blast_pos
		var dist: float = to_e.length()
		if dist > damage_radius:
			continue
		var falloff: float = 1.0 - clampf(dist / damage_radius, 0.0, 1.0) * 0.5
		var dir: Vector3 = to_e.normalized() if dist > 0.01 else Vector3.UP
		if e.has_method("take_damage"):
			e.call("take_damage", damage * falloff, dir * knockback, e.global_position, HealthComponent.DamageType.EXPLOSION)
		if e.has_method("apply_knockback"):
			e.call("apply_knockback", dir * knockback)

	# 3. Игрок рядом — по костюму
	var player := get_tree().get_first_node_in_group("player") as Node3D
	if player != null and is_instance_valid(player):
		var to_p: Vector3 = player.global_position - blast_pos
		if to_p.length() <= self_radius:
			var surv = player.get("survival")
			if surv != null:
				var breach: bool = randf() < self_breach_chance
				surv.call("take_suit_hit", self_damage, breach)

	if SoundManager.instance != null:
		SoundManager.instance.play_3d("dynamite_boom", blast_pos, 2.0)
	_spawn_blast_fx()
	exploded.emit(blast_pos)
	queue_free()


func _spawn_blast_fx() -> void:
	var parent: Node = get_parent()
	if parent == null:
		return
	var fx := Node3D.new()
	fx.name = "BlastFX"
	fx.position = global_position
	parent.add_child(fx)

	var mi := MeshInstance3D.new()
	var sph := SphereMesh.new()
	sph.radius = 0.5
	sph.height = 1.0
	mi.mesh = sph
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(1.0, 0.62, 0.22, 0.55)
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.emission_enabled = true
	m.emission = Color(1.0, 0.5, 0.15)
	mi.material_override = m
	fx.add_child(mi)

	var light := OmniLight3D.new()
	light.light_color = Color(1.0, 0.6, 0.25)
	light.light_energy = 7.0
	light.omni_range = 14.0
	light.shadow_enabled = false
	fx.add_child(light)

	var tw := fx.create_tween()
	tw.set_parallel(true)
	tw.tween_property(mi, "scale", Vector3.ONE * (blast_radius * 2.0 / 0.5), 0.35)
	tw.tween_property(m, "albedo_color:a", 0.0, 0.35)
	tw.tween_property(light, "light_energy", 0.0, 0.35)
	tw.chain().tween_callback(fx.queue_free)
