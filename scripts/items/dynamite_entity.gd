class_name DynamiteEntity extends RigidBody3D
# Брошенный динамит: фитиль горит ~2.2 с, затем взрыв — вырезает породу,
# бьёт врагов в радиусе и задевает игрока, если тот слишком близко.

@export var fuse_time: float = 2.2
@export var blast_radius: float = 3.2
@export var blast_strength: float = 340.0
@export var damage: float = 45.0
@export var damage_radius: float = 4.5
@export var knockback: float = 7.0
@export var self_damage: float = 25.0
@export var self_radius: float = 3.5
@export var self_breach_chance: float = 0.4

var world_manager: WorldManager = null
var owner_peer_id: int = 1
var net_id: int = 0
var _network_sync_elapsed: float = 0.0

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
	add_to_group("dynamite_entities")
	# Defer until spawn/replica code has assigned the authoritative transform.
	call_deferred("_play_fuse_audio")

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

	if DisplayServer.get_name() != "headless":
		_spawn_fuse_particles()


# Искры фитиля на верхней грани шашки (только на ПК, в headless — без частиц).
func _play_fuse_audio() -> void:
	if not is_inside_tree() or _exploded or SoundManager.instance == null:
		return
	SoundManager.instance.play_3d("dynamite_fuse", global_position, -6.0, 0.02, 0, true)


func _spawn_fuse_particles() -> void:
	var gp := GPUParticles3D.new()
	gp.position = Vector3(0.0, 0.22, 0.0)
	gp.amount = 18
	gp.lifetime = 0.28
	gp.local_coords = false
	gp.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	var pm := ParticleProcessMaterial.new()
	pm.direction = Vector3(0.0, 1.0, 0.0)
	pm.spread = 55.0
	pm.initial_velocity_min = 1.5
	pm.initial_velocity_max = 3.2
	pm.gravity = Vector3(0.0, -9.0, 0.0)
	gp.process_material = pm

	var bm := BoxMesh.new()
	bm.size = Vector3(0.025, 0.025, 0.025)
	var sm := StandardMaterial3D.new()
	sm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	sm.albedo_color = Color(2.8, 1.5, 0.3)
	bm.material = sm
	gp.draw_pass_1 = bm

	add_child(gp)
	gp.emitting = true


func _on_body_entered(_body: Node) -> void:
	if not _was_airborne or _landing_done or _exploded:
		return
	_landing_done = true
	_was_airborne = false
	GroundSurface.announce_landing(self, world_manager)


func _process(delta: float) -> void:
	if Net.mode == Net.MODE_CLIENT:
		return
	if Net.mode == Net.MODE_HOST and net_id > 0 and not _exploded:
		_network_sync_elapsed += delta
		if _network_sync_elapsed >= 0.10:
			_network_sync_elapsed = 0.0
			Net.broadcast_prop_state({"net_id": net_id, "position": global_position, "rotation": global_rotation, "velocity": linear_velocity})
	if _exploded:
		return
	if not _landing_done and absf(linear_velocity.y) > 1.2:
		_was_airborne = true
	_fuse_left -= delta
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

	var brush_res: Dictionary = {}
	if world_manager != null and is_instance_valid(world_manager):
		if Net.mode == Net.MODE_OFFLINE:
			brush_res = world_manager.apply_brush(blast_pos, blast_radius, -blast_strength, -1, true, true, true, 1.0)
		elif Net.mode == Net.MODE_HOST or Net.mode == Net.MODE_CLIENT:
			# Terrain crater is authority-committed; clients only apply the resulting brush_commit.
			Net.request_brush({
				"kind": "explosion",
				"pos": blast_pos,
				"radius": blast_radius,
				"strength": -blast_strength
			}, owner_peer_id)
	var ore_col: Dictionary = brush_res.get("ore_collected", {})
	var rock_col: Color = Color(0.45, 0.38, 0.32)
	if world_manager != null and is_instance_valid(world_manager) and world_manager.biome != null:
		rock_col = world_manager.biome.rock_color
	var fx_tier: String = "high"
	var db: Variant = _db()
	if db != null:
		fx_tier = str(db.get_weapon("dynamite").get("fx_tier", "high"))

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
			if e is EnemyBase:
				(e as EnemyBase).last_attacker_peer_id = owner_peer_id
			e.call("take_damage", damage * falloff, dir * knockback, e.global_position, HealthComponent.DamageType.EXPLOSION)
		if e.has_method("apply_knockback"):
			e.call("apply_knockback", dir * knockback)

	var player := Net.local_player as Node3D
	if Net.mode == Net.MODE_HOST:
		for raw_player in get_tree().get_nodes_in_group("player"):
			var avatar := raw_player as Node3D
			if avatar == null or not is_instance_valid(avatar) or not ("peer_id" in avatar) \
					or bool(avatar.get("is_network_dead")):
				continue
			var avatar_offset: Vector3 = (avatar.get("target_position") as Vector3) - blast_pos
			if avatar_offset.length() <= self_radius:
				var avatar_dir: Vector3 = avatar_offset.normalized() if avatar_offset.length_squared() > 0.001 else Vector3.UP
				Net.send_player_hit(int(avatar.get("peer_id")), self_damage, self_breach_chance,
					avatar_dir * knockback, "Игрок получил урон от взрыва", "Костюм пробит взрывом")
	if player != null and is_instance_valid(player):
		var to_p: Vector3 = player.global_position - blast_pos
		if to_p.length() <= self_radius:
			var surv = player.get("survival")
			if surv != null:
				var breach: bool = bool(surv.call("roll_breach", self_breach_chance)) if surv.has_method("roll_breach") else (randf() < self_breach_chance)
				surv.call("take_suit_hit", self_damage, breach)

	# Тряска камеры: сила падает линейно к 18 м от эпицентра.
	if player != null and is_instance_valid(player) and player.has_method("add_camera_shake"):
		var dist_p: float = player.global_position.distance_to(blast_pos)
		if dist_p < 18.0:
			var intensity: float = clampf(1.0 - (dist_p / 18.0), 0.15, 1.0) * 0.60
			player.call("add_camera_shake", intensity, 0.48)

	# Разлёт предметов/шашек и цепная детонация соседних фитилей.
	var push_r: float = damage_radius * 1.25
	for grp in ["world_pickups", "dynamite_entities"]:
		for obj in get_tree().get_nodes_in_group(grp):
			var rb := obj as RigidBody3D
			if rb == null or rb == self or not is_instance_valid(rb):
				continue
			var delta_v: Vector3 = rb.global_position - blast_pos
			var d: float = delta_v.length()
			if d > push_r:
				continue
			var pdir: Vector3 = Vector3(delta_v.x, 0.0, delta_v.z).normalized() if d > 0.01 else Vector3.FORWARD
			var k: float = 1.0 - clampf(d / push_r, 0.0, 1.0)
			rb.freeze = false
			rb.apply_central_impulse(pdir * (k * 6.5) + Vector3(0.0, 3.6 * k + 1.2, 0.0))
			if grp == "dynamite_entities" and d <= blast_radius * 1.15 and "_fuse_left" in rb:
				rb.set("_fuse_left", minf(float(rb.get("_fuse_left")), 0.14))

	if SoundManager.instance != null:
		SoundManager.instance.play_3d("dynamite_boom", blast_pos, 2.0)
	NoiseBus.emit_noise(blast_pos, "dynamite", 1.0, self)
	ExplosionFX.spawn(get_parent(), blast_pos, blast_radius, rock_col, Color(1.0, 0.55, 0.15), world_manager, ore_col, fx_tier)
	if Net.mode == Net.MODE_HOST:
		Net.broadcast_dynamite_explosion(blast_pos, blast_radius, rock_col, fx_tier)
	# Вспышка в тумане войны (канал G fog_tex) — короткая подсветка вокруг эпицентра.
	if world_manager != null and is_instance_valid(world_manager):
		var fog := world_manager.get_node_or_null("FogVisibility")
		if fog != null and fog.has_method("add_temp_light"):
			fog.call("add_temp_light", blast_pos, 15.0, 0.45)
	exploded.emit(blast_pos)
	if Net.mode == Net.MODE_HOST and net_id > 0:
		Net.broadcast_prop_remove(net_id)
	queue_free()


static func _db() -> Variant:
	var loop := Engine.get_main_loop()
	if loop is SceneTree and (loop as SceneTree).root != null:
		return (loop as SceneTree).root.get_node_or_null("GameDB")
	return null
