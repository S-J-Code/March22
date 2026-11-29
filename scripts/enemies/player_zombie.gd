class_name PlayerZombie extends EnemyBase
# Оживший труп погибшего диггера: носит вещи игрока, мигает фонариком,
# окружён заражённой зоной. Убийство снимает заражение и снижает Резонанс.

const INFECTED_RADIUS: float = 6.0
const DOUBLE_LOOT_SLOTS: int = 24

var infected_radius: float = INFECTED_RADIUS
var infected_o2_drain: float = 3.5

var _rig: PlayerModelRig
var _flash: SpotLight3D
var _zone_decal: MeshInstance3D
var _blink_t: float = 0.0
var _zone_active: bool = true

signal doppelganger_killed(level_num: int)


func _init() -> void:
	enemy_id = "player_zombie"
	corpse_display_name = "Твой оживший труп"
	xp_reward = 60
	center_offset = 0.85
	spawn_height = 0.0
	move_speed_factor = 0.78
	direct_chase_range = 10.0
	hit_knockback = 1.8


func _apply_db_config() -> void:
	super._apply_db_config()
	var db: Variant = _db()
	if db == null:
		return
	var d: Dictionary = db.get_enemy_def(enemy_id)
	infected_radius = float(d.get("infected_radius", INFECTED_RADIUS))
	infected_o2_drain = float(d.get("infected_o2_drain", 3.5))
	if _zone_decal and _zone_decal.mesh is CylinderMesh:
		var disc := _zone_decal.mesh as CylinderMesh
		disc.top_radius = infected_radius
		disc.bottom_radius = infected_radius


func _build_collision() -> void:
	_add_capsule_collision(0.38, 1.5, 0.75)


func _build_model(root: Node3D) -> void:
	_rig = PlayerModelRig.new()
	root.add_child(_rig)

	call_deferred("_apply_zombie_tint")

	_flash = SpotLight3D.new()
	_flash.position = Vector3(0.0, 1.45, -0.20)
	_flash.light_color = Color(0.75, 0.98, 0.62)
	_flash.light_energy = 4.2
	_flash.spot_range = 10.0
	_flash.spot_angle = 32.0
	_flash.shadow_enabled = false
	root.add_child(_flash)

	var can := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.12
	cyl.bottom_radius = 0.12
	cyl.height = 0.44
	can.mesh = cyl
	can.position = Vector3(0.0, 1.05, 0.24)
	var cmat := StandardMaterial3D.new()
	cmat.albedo_color = Color(0.25, 0.90, 0.65)
	cmat.emission_enabled = true
	cmat.emission = Color(0.25, 0.95, 0.55)
	cmat.emission_energy_multiplier = 2.0
	can.material_override = cmat
	root.add_child(can)

	_zone_decal = MeshInstance3D.new()
	var disc := CylinderMesh.new()
	disc.top_radius = infected_radius
	disc.bottom_radius = infected_radius
	disc.height = 0.02
	disc.radial_segments = 24
	_zone_decal.mesh = disc
	_zone_decal.position = Vector3(0.0, 0.02, 0.0)
	var zmat := StandardMaterial3D.new()
	zmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	zmat.albedo_color = Color(0.28, 0.58, 0.20, 0.22)
	zmat.emission_enabled = true
	zmat.emission = Color(0.22, 0.52, 0.18)
	zmat.emission_energy_multiplier = 0.7
	zmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_zone_decal.material_override = zmat
	root.add_child(_zone_decal)


func _apply_zombie_tint() -> void:
	if _rig == null:
		return
	for n in _rig.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi and mi.material_override is StandardMaterial3D:
			var dup := (mi.material_override as StandardMaterial3D).duplicate() as StandardMaterial3D
			dup.albedo_color = dup.albedo_color.lerp(Color(0.22, 0.34, 0.18), 0.55)
			mi.material_override = dup


func _create_components() -> void:
	health = HealthComponent.new()
	health.max_health = 45.0
	_add_component(health, "Health")

	movement = GroundMovementComponent.new()
	_add_component(movement, "Movement")

	perception = PerceptionComponent.new()
	perception.aggro_range = 13.0
	perception.lose_range = 24.0
	perception.close_sense_range = 6.0
	_add_component(perception, "Perception")

	var melee := MeleeAttackComponent.new()
	melee.attack_range = 1.65
	melee.cooldown = 1.45
	melee.windup_time = 0.35
	melee.integrity_damage = 12.0
	melee.breach_chance = 0.45
	melee.knockback_force = 5.0
	melee.hit_text = "Твой двойник бьёт по скафандру!"
	melee.breach_text = "Двойник разорвал обшивку: ПРОБОИНА!"
	attack = melee
	_add_component(attack, "Attack")


func set_carried_loot(items: Array[Dictionary]) -> void:
	loot_slots.clear()
	for i in range(DOUBLE_LOOT_SLOTS):
		if i < items.size():
			loot_slots.append(items[i])
		else:
			loot_slots.append({"item": null, "count": 0, "meta": {}})
	loot_changed.emit()


func _generate_corpse_loot() -> void:
	if loot_slots.is_empty():
		set_carried_loot([])


func _process(delta: float) -> void:
	if state == State.DEAD:
		return
	_blink_t += delta
	if _flash:
		var flick: float = sin(_blink_t * 17.0) * sin(_blink_t * 3.7)
		_flash.visible = flick > -0.25
		_flash.light_energy = 4.5 if flick > 0.2 else 1.4

	if _rig:
		var spd: float = Vector2(velocity.x, velocity.z).length()
		_rig.update_animation(delta, spd, false, true, 0.0)

	if _zone_active:
		var players := get_tree().get_nodes_in_group("player")
		if not players.is_empty():
			var p := players[0] as Node3D
			if p and global_position.distance_to(p.global_position) <= infected_radius:
				if "survival" in p and p.survival and p.survival.breaches > 0:
					if not p.survival.active_buffs.has("coagulant"):
						var drain: float = infected_o2_drain * delta
						if "inventory" in p and p.inventory:
							p.inventory.drain_equipped_o2(drain)
						p.survival.oxygen = maxf(0.0, p.survival.oxygen - drain)
						p.survival.stats_changed.emit()


func _on_died() -> void:
	_zone_active = false
	if _flash:
		_flash.visible = false
	if _zone_decal:
		_zone_decal.visible = false
	super._on_died()
	doppelganger_killed.emit(world_manager.current_level if world_manager else 1)
