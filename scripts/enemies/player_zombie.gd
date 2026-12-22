class_name PlayerZombie extends EnemyBase
# Оживший труп погибшего диггера: носит вещи игрока по гуманоидной карте слотов,
# мигает фонариком, окружён объёмным облаком заражения и умеет рывок на стамине.

const INFECTED_RADIUS: float = 6.0
const DOUBLE_LOOT_SLOTS: int = 24
const MINE_EVENT_PREFIX: String = "trapped_miner_"

# ── Фиксированная гуманоидная карта слотов трупа ──
const SLOT_ORE: int = 0
const SLOT_SLAG: int = 1
const SLOT_O2: int = 2
const SLOT_BATTERY: int = 3
const SLOT_BACKPACK_EQUIP: int = 4
const SLOT_HAND_RIGHT: int = 5
const SLOT_HAND_LEFT: int = 6
const SLOT_CHEST_START: int = 7   # 2 слота: 7..8
const SLOT_BELT_START: int = 9    # 4 слота: 9..12
const SLOT_BP_START: int = 13     # динамически: 13 .. 13 + bp_cap - 1

const INFECTED_SHADER: Shader = preload("res://shaders/infected_zone.gdshader")
const PLAYER_MODEL_SCENE: PackedScene = preload("res://scenes/player_model_rig.tscn")

var infected_radius: float = INFECTED_RADIUS
var infected_o2_drain: float = 3.5

# ── Рывок на стамине ──
var _base_speed_factor: float = 0.42
var _sprint_speed_mult: float = 2.15
var _sprint_stamina: float = 100.0
var _sprint_stamina_max: float = 100.0
var _sprint_drain: float = 40.0
var _sprint_regen: float = 20.0
var _is_sprinting: bool = false
var _sprint_exhausted: bool = false
var _sprint_blend: float = 0.0
var _strike_anim_t: float = 0.0

var _rig: PlayerModelRig
var _flash: SpotLight3D
var _zone_decal: MeshInstance3D
var _zone_mat: ShaderMaterial
static var _gas_draw_mesh: QuadMesh
static var _gas_process_template: ParticleProcessMaterial
var _gas_particles: GPUParticles3D
var _blink_t: float = 0.0
var _zone_active: bool = true
var _waiting_for_ground: bool = false
var _ground_retry_timer: float = 0.0

signal doppelganger_killed(level_num: int)
var _ambient_glow: OmniLight3D


func _init() -> void:
	enemy_id = "player_zombie"
	corpse_display_name = "Твой оживший труп"
	xp_reward = 60
	center_offset = 0.85
	# Даём капсуле запас над неровным полом; физика опустит зомби на поверхность.
	spawn_height = 0.45
	move_speed_factor = 0.42
	direct_chase_range = 10.0
	hit_knockback = 1.0
	cooldown_strafe_speed_factor = 0.25
	cooldown_preferred_dist_mult = 0.90
	windup_lunge_speed_factor = 0.45


func _apply_db_config() -> void:
	super._apply_db_config()
	var db: Variant = _db()
	if db == null:
		return
	var d: Dictionary = db.get_enemy_def(enemy_id)
	if is_trapped_miner():
		corpse_display_name = db.t("ENEMY_TRAPPED_MINER_NAME", "Пропавший шахтёр")
		var melee := attack as MeleeAttackComponent
		melee.hit_text = db.t("TRAPPED_MINER_HIT", "Шахтёр бьёт по скафандру!")
		melee.breach_text = db.t("TRAPPED_MINER_BREACH", "Шахтёр пробил обшивку скафандра!")
	infected_radius = float(d.get("infected_radius", INFECTED_RADIUS))
	infected_o2_drain = float(d.get("infected_o2_drain", 3.5))

	_base_speed_factor = float(d.get("move_speed_factor", move_speed_factor))
	_sprint_speed_mult = float(d.get("sprint_speed_mult", 2.15))
	_sprint_stamina_max = maxf(1.0, float(d.get("sprint_stamina_max", 100.0)))
	_sprint_drain = float(d.get("sprint_drain_per_sec", 40.0))
	_sprint_regen = float(d.get("sprint_regen_per_sec", 20.0))
	_sprint_stamina = _sprint_stamina_max
	_sprint_exhausted = false
	_is_sprinting = false
	_sprint_blend = 0.0
	move_speed_factor = _base_speed_factor

	if _zone_decal and _zone_decal.mesh is QuadMesh:
		(_zone_decal.mesh as QuadMesh).size = Vector2(infected_radius * 2.1, infected_radius * 2.1)
	if _gas_particles and _gas_particles.process_material is ParticleProcessMaterial:
		(_gas_particles.process_material as ParticleProcessMaterial).emission_box_extents = Vector3(
			infected_radius * 0.72, 0.15, infected_radius * 0.72
		)
		_gas_particles.visibility_aabb = AABB(
			Vector3(-infected_radius, -0.5, -infected_radius),
			Vector3(infected_radius * 2.0, 3.0, infected_radius * 2.0)
		)


func _build_collision() -> void:
	_add_capsule_collision(0.38, 1.5, 0.75)


func _build_model(root: Node3D) -> void:
	var rig_started: int = NpcTrace.start()
	var rig := PLAYER_MODEL_SCENE.instantiate() as PlayerModelRigGLB
	rig.use_custom_idle = false
	rig.use_custom_walk = false
	_rig = rig
	root.add_child(_rig)
	if rig_started >= 0:
		NpcTrace.span(&"npc_zombie_rig", rig_started, {"key": spawn_key})
	call_deferred("_apply_zombie_visuals")

	_flash = SpotLight3D.new()
	_flash.position = Vector3(0.0, 1.45, -0.20)
	_flash.light_color = Color(0.72, 0.45, 1.0)
	_flash.light_energy = 4.2
	_flash.spot_range = 10.0
	_flash.spot_angle = 32.0
	_flash.shadow_enabled = false
	root.add_child(_flash)

	# Мягкий фиолетовый маячок, чтобы зомби и его труп были видны без фонарика на ближней/средней дистанции
	if DisplayServer.get_name() != "headless":
		_ambient_glow = OmniLight3D.new()
		_ambient_glow.name = "ZombieAmbientGlow"
		_ambient_glow.position = Vector3(0.0, 0.95, 0.0)
		_ambient_glow.light_color = Color(0.62, 0.28, 0.95)
		_ambient_glow.light_energy = 1.15
		_ambient_glow.omni_range = 4.5
		_ambient_glow.omni_attenuation = 2.2
		_ambient_glow.shadow_enabled = false
		root.add_child(_ambient_glow)

	_build_infected_zone(root)
	_build_gas_particles(root)
	_sync_back_gear_visuals()

func _snap_to_floor(pos: Vector3, extra_y: float = 0.04) -> Vector3:
	var snapped := pos
	if world_manager != null and is_instance_valid(world_manager) and world_manager.has_method("get_floor_height_at"):
		var fy: float = float(world_manager.call("get_floor_height_at", pos))
		snapped.y = fy + extra_y
	return snapped

func _build_infected_zone(root: Node3D) -> void:
	_zone_decal = MeshInstance3D.new()
	_zone_decal.name = "InfectedZone"
	var quad := QuadMesh.new()
	quad.size = Vector2(infected_radius * 2.1, infected_radius * 2.1)
	quad.orientation = PlaneMesh.FACE_Y
	_zone_decal.mesh = quad
	_zone_decal.position = Vector3(0.0, 0.04, 0.0)
	_zone_mat = ShaderMaterial.new()
	_zone_mat.shader = INFECTED_SHADER
	_zone_mat.set_shader_parameter("fade", 1.0)
	_zone_decal.material_override = _zone_mat
	root.add_child(_zone_decal)


func _build_gas_particles(root: Node3D) -> void:
	if DisplayServer.get_name() == "headless":
		return

	_gas_particles = _make_gas_emitter(infected_radius)
	root.add_child(_gas_particles)


static func _make_gas_emitter(radius: float) -> GPUParticles3D:
	if _gas_draw_mesh == null:
		_prepare_gas_resources()
	var particles := GPUParticles3D.new()
	particles.name = "InfectedGas"
	particles.amount = 44
	particles.lifetime = 2.6
	particles.preprocess = 1.2
	particles.emitting = true
	particles.visibility_aabb = AABB(Vector3(-radius, -0.5, -radius), Vector3(radius * 2.0, 3.0, radius * 2.0))
	var pm := _gas_process_template.duplicate() as ParticleProcessMaterial
	pm.emission_box_extents = Vector3(radius * 0.72, 0.15, radius * 0.72)
	particles.process_material = pm
	particles.draw_pass_1 = _gas_draw_mesh
	return particles


static func _prepare_gas_resources() -> void:
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(1.0, 0.15, 1.0)
	pm.direction = Vector3(0.0, 1.0, 0.0)
	pm.spread = 180.0
	pm.gravity = Vector3(0.0, 0.35, 0.0)
	pm.initial_velocity_min = 0.2
	pm.initial_velocity_max = 0.55
	pm.scale_min = 0.9
	pm.scale_max = 2.1

	var grad := Gradient.new()
	grad.set_color(0, Color(0.42, 0.14, 0.68, 0.0))
	grad.set_color(1, Color(0.20, 0.06, 0.34, 0.0))
	grad.add_point(0.45, Color(0.56, 0.20, 0.86, 0.34))
	var ramp := GradientTexture1D.new()
	ramp.gradient = grad
	pm.color_ramp = ramp
	_gas_process_template = pm
	var draw_mesh := QuadMesh.new()
	draw_mesh.size = Vector2(1.4, 1.4)
	var dm := StandardMaterial3D.new()
	dm.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	dm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	dm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	dm.vertex_color_use_as_albedo = true
	dm.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	dm.albedo_texture = _make_soft_particle_texture()
	dm.albedo_color = Color.WHITE
	draw_mesh.material = dm
	_gas_draw_mesh = draw_mesh


static func _make_soft_particle_texture() -> GradientTexture2D:
	var grad := Gradient.new()
	grad.set_color(0, Color(1.0, 1.0, 1.0, 0.85))
	grad.set_color(1, Color(1.0, 1.0, 1.0, 0.0))
	var tex := GradientTexture2D.new()
	tex.gradient = grad
	tex.width = 64
	tex.height = 64
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(1.0, 0.5)
	return tex


func _apply_zombie_visuals() -> void:
	if _rig == null:
		return
	var started: int = NpcTrace.start()
	_rig.apply_zombie_visuals()
	if started >= 0:
		NpcTrace.span(&"npc_deferred_visuals", started, {"species": enemy_id, "key": spawn_key})


# Рюкзак и колбы на спине отражают то, что реально осталось в слотах трупа
func _sync_back_gear_visuals() -> void:
	if _rig == null:
		return
	var ore_sd: Dictionary = get_loot_slot(SLOT_ORE)
	var slag_sd: Dictionary = get_loot_slot(SLOT_SLAG)
	var bp_sd: Dictionary = get_loot_slot(SLOT_BACKPACK_EQUIP)

	var ore_meta: Dictionary = ore_sd.get("meta", {}) as Dictionary
	var slag_meta: Dictionary = slag_sd.get("meta", {}) as Dictionary

	var has_ore: bool = ore_sd.get("item") != null
	var ore_ratio: float = float(ore_meta.get("total", 0.0)) / maxf(float(ore_meta.get("capacity", 100.0)), 1.0)
	var has_slag: bool = slag_sd.get("item") != null
	var slag_ratio: float = float(slag_meta.get("slag", 0.0)) / maxf(float(slag_meta.get("capacity", 100.0)), 1.0)
	var has_bp: bool = bp_sd.get("item") != null

	_rig.set_back_containers(has_ore, ore_ratio, has_slag, slag_ratio, has_bp)


func _create_components() -> void:
	health = HealthComponent.new()
	health.max_health = 50.0
	_add_component(health, "Health")

	movement = GroundMovementComponent.new()
	_add_component(movement, "Movement")

	perception = PerceptionComponent.new()
	perception.aggro_range = 13.0
	perception.lose_range = 24.0
	perception.close_sense_range = 6.0
	_add_component(perception, "Perception")

	var melee := MeleeAttackComponent.new()
	melee.attack_range = 1.85
	melee.cooldown = 0.95
	melee.windup_time = 0.24
	melee.hit_tolerance = 0.75
	melee.integrity_damage = 12.0
	melee.breach_chance = 0.45
	melee.knockback_force = 5.0
	melee.hit_text = "Твой двойник бьёт по скафандру!"
	melee.breach_text = "Двойник разорвал обшивку: ПРОБОИНА!"
	attack = melee
	_add_component(attack, "Attack")


# ═══════════════════════════════════════════════════════════════
#  Гуманоидная карта слотов трупа
# ═══════════════════════════════════════════════════════════════
func is_humanoid_corpse() -> bool:
	return true


func is_trapped_miner() -> bool:
	return spawn_key.begins_with(MINE_EVENT_PREFIX)


static func make_empty_loot_slots(bp_cap: int = 0) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var n: int = SLOT_BP_START + maxi(bp_cap, 0)
	out.resize(n)
	for i in range(n):
		out[i] = {"item": null, "count": 0, "meta": {}}
	return out


static func backpack_capacity_from_slot(sd: Dictionary) -> int:
	var item: ItemData = sd.get("item") as ItemData
	if item == null or item.item_type != ItemData.ItemType.BACKPACK:
		return 0
	var meta: Dictionary = sd.get("meta", {}) as Dictionary
	return maxi(1, int(round(item.max_capacity))) + int(meta.get("bonus_slots", 0)) + maxi(0, int(meta.get("legacy_extra_slots", 0)))


func get_zombie_backpack_capacity() -> int:
	if loot_slots.size() <= SLOT_BACKPACK_EQUIP:
		return 0
	return backpack_capacity_from_slot(loot_slots[SLOT_BACKPACK_EQUIP])


func _looks_like_humanoid_layout(items: Array[Dictionary]) -> bool:
	if items.size() < SLOT_BP_START:
		return false
	for slot in items:
		var module_item := slot.get("item") as ItemData
		if module_item != null and module_item.id.begins_with("suit_module_"):
			return true
	if is_trapped_miner():
		return true
	var expected := {
		SLOT_ORE: ItemData.ItemType.ORE_CANISTER,
		SLOT_SLAG: ItemData.ItemType.SLAG_CANISTER,
		SLOT_O2: ItemData.ItemType.O2_TANK,
		SLOT_BATTERY: ItemData.ItemType.BATTERY,
		SLOT_BACKPACK_EQUIP: ItemData.ItemType.BACKPACK,
	}
	for idx in expected.keys():
		var item: ItemData = items[int(idx)].get("item") as ItemData
		if item != null and item.item_type == expected[idx]:
			return true
	return false


func set_carried_loot(items: Array[Dictionary]) -> void:
	var humanoid: bool = _looks_like_humanoid_layout(items)
	var bp_cap: int = 0
	if humanoid and items.size() > SLOT_BACKPACK_EQUIP:
		bp_cap = backpack_capacity_from_slot(items[SLOT_BACKPACK_EQUIP])

	var target: int = SLOT_BP_START + bp_cap
	if humanoid:
		target = maxi(target, items.size())
	else:
		target = maxi(target, SLOT_BP_START + maxi(0, items.size() - 5))

	loot_slots = make_empty_loot_slots(0)
	while loot_slots.size() < target:
		loot_slots.append({"item": null, "count": 0, "meta": {}})

	if humanoid:
		for i in range(mini(items.size(), loot_slots.size())):
			loot_slots[i] = items[i]
	else:
		# Старый плоский массив: экипировка в 0..4, остальное в рюкзак 13..
		var eq_count: int = mini(5, items.size())
		for i in range(eq_count):
			loot_slots[i] = items[i]
		var j: int = 0
		for i in range(eq_count, items.size()):
			var idx: int = SLOT_BP_START + j
			if idx >= loot_slots.size():
				break
			loot_slots[idx] = items[i]
			j += 1
	_sync_back_gear_visuals()
	loot_changed.emit()


func _generate_corpse_loot() -> void:
	if loot_slots.is_empty():
		set_carried_loot([])


func can_accept_loot_slot(idx: int, item: ItemData) -> bool:
	if item == null:
		return true
	match idx:
		SLOT_ORE:
			return item.item_type == ItemData.ItemType.ORE_CANISTER
		SLOT_SLAG:
			return item.item_type == ItemData.ItemType.SLAG_CANISTER
		SLOT_O2:
			return item.item_type == ItemData.ItemType.O2_TANK
		SLOT_BATTERY:
			return item.item_type == ItemData.ItemType.BATTERY
		SLOT_BACKPACK_EQUIP:
			return item.item_type == ItemData.ItemType.BACKPACK
		SLOT_HAND_RIGHT, SLOT_HAND_LEFT:
			return InventoryComponent.is_hand_weapon_type(item.item_type)
	return true


func set_loot_slot(idx: int, data: Dictionary) -> void:
	var removed_backpack: bool = idx == SLOT_BACKPACK_EQUIP \
		and loot_slots.size() > idx \
		and loot_slots[idx].get("item") != null \
		and data.get("item") == null
	super.set_loot_slot(idx, data)
	if removed_backpack:
		_drop_orphan_backpack_items()
	_sync_back_gear_visuals()


# Страховка от «висящих в пустоте» вещей, если рюкзак забрали не через окно обыска.
func _drop_orphan_backpack_items() -> void:
	var spawn_parent: Node = world_manager if (world_manager != null and is_instance_valid(world_manager)) else get_parent()
	if spawn_parent == null:
		return
	var WorldPickupCls = load("res://scripts/items/world_pickup.gd")
	var any: bool = false
	for i in range(SLOT_BP_START, mini(loot_slots.size(), SLOT_BP_START + get_zombie_backpack_capacity())):
		var sd: Dictionary = loot_slots[i]
		var item: ItemData = sd.get("item") as ItemData
		if item == null:
			continue
		var ang: float = randf() * TAU
		var r: float = randf_range(0.4, 0.9)
		var pos: Vector3 = global_position + Vector3(cos(ang) * r, 0.35, sin(ang) * r)
		var meta_copy: Dictionary = (sd.get("meta", {}) as Dictionary).duplicate(true)
		if world_manager != null and is_instance_valid(world_manager):
			world_manager.spawn_pickup(item, int(sd.get("count", 1)), pos, Vector3(0.0, 1.2, 0.0), meta_copy)
		else:
			var p = WorldPickupCls.new()
			p.item_data = item
			p.count = int(sd.get("count", 1))
			p.meta_data = meta_copy
			p.position = pos
			p.linear_velocity = Vector3(0.0, 1.2, 0.0)
			spawn_parent.add_child(p)
		loot_slots[i] = {"item": null, "count": 0, "meta": {}}
		any = true
	if any:
		loot_changed.emit()


# ═══════════════════════════════════════════════════════════════
#  Рывок на стамине
# ═══════════════════════════════════════════════════════════════
func prepare_ground_spawn() -> void:
	_waiting_for_ground = true
	_ground_retry_timer = 0.0
	if _model != null:
		_model.visible = false
	_try_align_to_ground()


func is_waiting_for_ground() -> bool:
	return _waiting_for_ground


func _try_align_to_ground() -> bool:
	if world_manager == null or not is_instance_valid(world_manager):
		return false
	var point: Variant = world_manager.find_active_ground_spawn(global_position, 0.38)
	if not (point is Vector3):
		return false
	var ground: Vector3 = point
	global_position = ground + Vector3.UP * spawn_height
	home_position = global_position
	velocity = Vector3.ZERO
	_waiting_for_ground = false
	if _model != null:
		_model.visible = true
	return true


func _physics_process(delta: float) -> void:
	if state == State.DEAD:
		return
	if not is_network_puppet and world_manager != null and is_instance_valid(world_manager):
		if not world_manager.has_active_floor_at(global_position):
			_waiting_for_ground = true
			if _model != null:
				_model.visible = false
		if _waiting_for_ground:
			_ground_retry_timer -= delta
			if _ground_retry_timer <= 0.0:
				_ground_retry_timer = 0.5
				if _try_align_to_ground() and net_id <= 0:
					world_manager._publish_enemy_spawn(self)
			return
	if state != State.DEAD:
		_update_sprint_state(delta)
	super._physics_process(delta)


func _update_sprint_state(delta: float) -> void:
	var dist: float = perception.distance if perception != null else 999.0
	var winding: bool = attack != null and attack.is_winding_up
	# Разные границы входа и выхода удерживают режим при колебаниях дистанции.
	var in_range: bool = dist >= (2.4 if _is_sprinting else 3.5) \
		and dist <= (12.0 if _is_sprinting else 10.5)
	var can_sprint: bool = state == State.CHASE \
		and in_range \
		and not _sprint_exhausted \
		and not winding

	if can_sprint:
		_is_sprinting = true
		_sprint_stamina = maxf(0.0, _sprint_stamina - _sprint_drain * delta)
		if _sprint_stamina <= 0.0:
			_sprint_exhausted = true
			_is_sprinting = false
	else:
		_is_sprinting = false
		_sprint_stamina = minf(_sprint_stamina_max, _sprint_stamina + _sprint_regen * delta)

	if _sprint_exhausted and _sprint_stamina >= _sprint_stamina_max * 0.80:
		_sprint_exhausted = false

	_sprint_blend = move_toward(_sprint_blend, 1.0 if _is_sprinting else 0.0, delta * 3.0)
	move_speed_factor = _base_speed_factor * lerpf(1.0, _sprint_speed_mult, _sprint_blend)


func _play_strike_fx(hit: bool) -> void:
	_strike_anim_t = 0.28
	super._play_strike_fx(hit)


# ═══════════════════════════════════════════════════════════════
#  Кадровая логика: фонарик, анимация, заражённая зона
# ═══════════════════════════════════════════════════════════════
func _process(delta: float) -> void:
	if state == State.DEAD or _waiting_for_ground:
		return
	_strike_anim_t = maxf(0.0, _strike_anim_t - delta)
	_blink_t += delta
	if _flash:
		var flick: float = sin(_blink_t * 17.0) * sin(_blink_t * 3.7)
		_flash.visible = flick > -0.25
		_flash.light_energy = 4.5 if flick > 0.2 else 1.4

	if _rig:
		var spd: float = Vector2(velocity.x, velocity.z).length()
		var winding: bool = attack != null and attack.is_winding_up
		_rig.update_zombie_animation(delta, spd, _is_sprinting, winding, _strike_anim_t)

	if _zone_active:
		var players := get_tree().get_nodes_in_group("player")
		if not players.is_empty():
			var p := players[0] as Node3D
			if p and global_position.distance_to(p.global_position) <= infected_radius:
				if "survival" in p and p.survival and p.survival.breaches > 0:
					if is_trapped_miner() and world_manager != null \
						and not world_manager.has_grid_los(global_position, p.global_position):
						return
					var drain: float = infected_o2_drain * delta
					if "inventory" in p and p.inventory:
						p.inventory.drain_equipped_o2(drain)
					p.survival.oxygen = maxf(0.0, p.survival.oxygen - drain)
					p.survival.stats_changed.emit()


func get_gore_spec() -> Dictionary:
	return {
		"blood_color": Color(0.46, 0.12, 0.68),
		"emit_color": Color(0.58, 0.20, 0.88),
		"emit_energy": 0.55,
		"flesh_color": Color(0.20, 0.13, 0.26),
		"chunk_count": 4,
	}


# Зомби: 1 рука + 1–2 био-нароста (при крите ещё и голова). Оригиналы на _rig
# прячутся (не null → анимация не падает), визуальные копии летят в EnemyGib.
func detach_limbs_for_gib(is_crit: bool) -> Array[Node3D]:
	var out: Array[Node3D] = []
	if _rig == null:
		return out
	var parts: Array[Node3D] = _rig.get_dismemberable_parts()
	if parts.is_empty():
		return out
	var arms: Array[Node3D] = []
	var growths: Array[Node3D] = []
	var heads: Array[Node3D] = []
	for p in parts:
		if p == _rig._arm_l or p == _rig._arm_r:
			arms.append(p)
		elif p == _rig._head:
			heads.append(p)
		else:
			growths.append(p)
	var picks: Array[Node3D] = []
	if not arms.is_empty():
		picks.append(arms.pick_random())
	growths.shuffle()
	for i in range(mini(randi_range(1, 2), growths.size())):
		picks.append(growths[i])
	if is_crit and not heads.is_empty():
		picks.append(heads[0])
	for part in picks:
		# Нарост мог уже уехать вместе с отрезанной рукой или головой.
		if not is_instance_valid(part) or not part.is_inside_tree() or not part.visible:
			continue
		var copy: Node3D
		if _rig is PlayerModelRigGLB and (_rig as PlayerModelRigGLB).is_glb \
				and (part == _rig._arm_l or part == _rig._arm_r or part == _rig._head):
			copy = (_rig as PlayerModelRigGLB).cut_limb(part)
		else:
			copy = part.duplicate() as Node3D
			copy.visible = true
			copy.set_meta("world_xform", part.global_transform)
		part.visible = false
		if copy != null:
			out.append(copy)
	_sync_back_gear_visuals()
	return out


# После перезагрузки уровня: скрываем отцепленные части на рига трупа,
# чтобы зомби не выглядел целым (визуал восстанавливается из is_dismembered).
func apply_dismembered_corpse_visuals() -> void:
	if _rig == null:
		return
	for p in _rig.get_dismemberable_parts():
		p.visible = false
	_sync_back_gear_visuals()


func restore_as_corpse(pos: Vector3, yaw: float, slots: Array[Dictionary]) -> void:
	_waiting_for_ground = false
	if _model != null:
		_model.visible = true
	_zone_active = false
	visible = true
	if _rig:
		_rig.visible = true
	if _flash:
		_flash.visible = false
	if _gas_particles:
		_gas_particles.emitting = false
		_gas_particles.visible = false
	if _zone_decal:
		_zone_decal.visible = false
	if _ambient_glow:
		_ambient_glow.visible = true
		_ambient_glow.light_energy = 0.55
		_ambient_glow.omni_range = 3.0

	var snapped_pos: Vector3 = _snap_to_floor(pos, 0.04)
	set_carried_loot(slots)
	super.restore_as_corpse(snapped_pos, yaw, loot_slots)
	_sync_back_gear_visuals()
	if _rig is PlayerModelRigGLB:
		(_rig as PlayerModelRigGLB).freeze_corpse()


func _on_died() -> void:
	_zone_active = false
	if _flash:
		_flash.visible = false
	if _gas_particles:
		_gas_particles.emitting = false
		_gas_particles.visible = false
	if _zone_decal:
		_zone_decal.visible = false
	if _ambient_glow:
		_ambient_glow.visible = true
		_ambient_glow.light_energy = 0.55
		_ambient_glow.omni_range = 3.0
	super._on_died()
	if _rig is PlayerModelRigGLB:
		(_rig as PlayerModelRigGLB).freeze_corpse()
	if not is_network_puppet and not is_trapped_miner():
		doppelganger_killed.emit(world_manager.current_level if world_manager else 1)
