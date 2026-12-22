class_name PlayerController extends CharacterBody3D
const ThrowPlacement = preload("res://scripts/player/throw_placement.gd")
# Управление персонажем: движение, камера 360°, наведение, копание/шлак.

@export var move_speed: float = 3.5
@export var sprint_multiplier: float = 1.55
@export var jump_velocity: float = 5.6
var _jump_stamina_cost: float = 8.0
var _jump_min_stamina_mult: float = 0.18
var _jump_weight_start: float = 0.85
var _jump_weight_min: float = 1.75
var _jump_min_weight_mult: float = 0.18
@export var gravity_force: float = 16.0
@export var cam_rotate_speed: float = 5.5
@export var cam_mouse_sensitivity: float = 0.005
@export var visuals_turn_speed: float = 5.5

@export var dig_radius: float = 1.2
@export var dig_strength: float = 75.0
@export var dig_range: float = 1.2
const ORE_INTAKE_RATE: float = 0.06
# Троттлинг подсказок «контейнер не установлен / полон» при бурении.
const DIG_WARN_THROTTLE_MS: int = 1750
const STEP_VOLUME_DB: float = -20.0

@export var slag_radius: float = 1.2
@export var slag_strength: float = 260.0
@export var slag_min_distance: float = 1.1
@export var slag_fill_mult: float = 0.012
@export var slag_dump_speed: float = 50.0

@export var zoom_min: float = 4.5
@export var zoom_max: float = 17.5
const BUILD_ZOOM_EXTRA: float = 3.5  # отдаление камеры в режиме строительства
@export var zoom_step: float = 1.25
@export var zoom_smooth: float = 10.0
# Динамический наклон: вблизи камера спускается за спину и смотрит вглубь тоннеля,
# издалека поднимается в тактический вид сверху.
@export var zoom_pitch_close_deg: float = 30.0   # угол при максимальном приближении
@export var zoom_pitch_far_deg: float = 52.0     # угол при отдалении
@export var cam_look_height_close: float = 1.10  # точка фокуса на уровне плеч вблизи
@export var cam_look_height_far: float = 0.25    # точка фокуса ближе к полу издалека

@export var min_throw_distance: float = 0.8
@export var max_throw_distance: float = 6.4
const FLARE_THROW_WEIGHT: float = 0.06

@export var laser_cooldown: float = 0.75
@export var laser_cost_percent: float = 1.0
@export var laser_combat_height: float = 0.5
@export var laser_muzzle_forward: float = 0.7
var _laser_cd: float = 0.0

# ── Зажжённый файер в руке ──
var _flare_lit: bool = false
var _flare_time_left: float = 0.0
var _flare_container: String = ""
var _flare_index: int = -1
var _flare_sel: int = -1

# ── Кирка-топорик (ближний бой + медленное копание мягкой породы) ──
var _melee_cd: float = 0.0
var _pickaxe_damage: float = 8.0
var _pickaxe_damage_step: float = 1.5
var _pickaxe_cooldown: float = 0.55
var _pickaxe_exhausted_cd_mult: float = 1.35
var _pickaxe_exhausted_dmg_mult: float = 0.65
var _pickaxe_range: float = 1.85
var _pickaxe_arc_deg: float = 50.0
var _pickaxe_knockback: float = 4.2
var _pickaxe_stamina_cost: float = 10.0
var _pickaxe_dig_radius: float = 0.95
var _pickaxe_dig_strength: float = 42.0
var _pickaxe_dig_range: float = 1.55
var _pickaxe_allowed_mats: Array[int] = [1, 5]
var _pickaxe_allowed_ore_mats: Array[int] = [3, 7, 9]
var _pickaxe_ore_dig_mult: float = 0.35
var _pickaxe_ore_drop_threshold: float = 180.0
var _pickaxe_ore_accum: Dictionary = {}
var _network_brush_pending_id: int = 0
var _network_drill_elapsed: float = 0.0
var _network_slag_elapsed: float = 0.0
var _pickaxe_particles_timer: float = 0.0
# Выразительные осколки породы/руды и искры отскока от твёрдой стены.
var _pickaxe_chip_particles: GPUParticles3D = null
var _pickaxe_chip_mat: StandardMaterial3D = null
var _pickaxe_chip_proc: ParticleProcessMaterial = null

@export var flame_range: float = 5.5
@export var flame_half_angle_deg: float = 15.0
@export var flame_fuel_per_sec: float = 14.0
@export var flame_dps: float = 10.0
@export var flame_burn_duration: float = 3.5
@export var flame_burn_dps: float = 4.0
@export var flame_refuel_amount: float = 35.0
var _flame_particles: GPUParticles3D
var _flame_light: OmniLight3D
var _network_flame_request_timer: float = 0.0
var _network_tool_loop_state: Dictionary = {"drill": false, "flamer": false}
var _network_tool_loop_refresh_timer: float = 0.0
var _network_dynamite_pending_id: int = 0
var _network_dynamite_container: String = ""
var _network_dynamite_index: int = -1

@export var interact_distance: float = 2.8

var world_manager: WorldManager
# true — смерть вне шахты (Покров) идёт через общий экран смерти и труп, а не молчаливым респавном.
var report_death_without_world: bool = false
var inventory: InventoryComponent:
	set(value):
		if is_instance_valid(inventory) and inventory.oxygen_slot_action == _request_oxygen_slot_action:
			inventory.oxygen_slot_action = Callable()
		if is_instance_valid(inventory) and inventory.flashlight_changed.is_connected(_sync_flashlight):
			inventory.flashlight_changed.disconnect(_sync_flashlight)
		inventory = value
		if inventory != null:
			inventory.flashlight_changed.connect(_sync_flashlight)
			inventory.oxygen_slot_action = _request_oxygen_slot_action
		_sync_flashlight()
var _pending_network_drops: Dictionary = {}
var survival: SuitSurvivalComponent
var stats: PlayerStatsComponent
var locomotion: PlayerLocomotion = PlayerLocomotion.new()
var progression: ProgressionManager = null
var _liquid_type: int = 0
var _jump_throw_active: bool = false
var _water_drift := Vector3.ZERO
var _model_rig: PlayerModelRig
var _contact_shadow: Decal
var _lava_damage_timer: float = 0.0
var _camera_pivot: Node3D
var _camera: Camera3D
var _visuals: Node3D
var _last_warning_time: float = 0.0
var _dig_particles: GPUParticles3D
var _disintegrator_vfx: DisintegratorVFX
var _disin_active: bool = false
var _disin_pos: Vector3 = Vector3.ZERO
var _disin_color: Color = Color(0.68, 0.54, 0.38)
var _disin_is_ore: bool = false
var _leak_particles: GPUParticles3D
var _target_zoom: float = 0.0
var _cam_shake_trauma: float = 0.0
var _cam_shake_decay: float = 2.2
var _cam_shake_max_offset: float = 0.48
var build_mode_active: bool = false   # режим строительства глушит ЛКМ-инструменты
var _build_zoom_extra: float = 0.0
var _current_zoom: float = 0.0
var _aim_world_pos: Vector3 = Vector3.ZERO
var is_inventory_open: bool = false
var is_dead: bool = false
var is_flashlight_on: bool = true
var _echolocator_light: OmniLight3D = null
var _echolocator_was_active: bool = false
var is_sneaking: bool = false
var flashlight := preload("res://scripts/player/flashlight_component.gd").new()
var _action_timer: float = 0.0
var _action_duration: float = 0.0
var _action_label: String = ""
var _action_anim: PlayerModelRig.ActionAnim = PlayerModelRig.ActionAnim.NONE
var _action_data: Dictionary = {}   # {kind, container, index, item_id, from_hotbar}
var _step_progress: float = 0.5
var _last_battery_state: float = 100.0
var _knockback: Vector3 = Vector3.ZERO
var _loco_vel: Vector3 = Vector3.ZERO
var _hovered_world_target: Node = null
var _hovered_in_range: bool = false

# Кэшируемые настройки из GameDB
var _dig_battery_per_sec: float = 0.65
var _ore_intake_rate: float = ORE_INTAKE_RATE
var _laser_damage: float = 5.0
var _flame_light_energy: float = 4.5
var _flare_throw_weight: float = FLARE_THROW_WEIGHT
var _sneak_speed_mult: float = 0.52
var _sneak_aggro_mult: float = 0.65
var _sneak_close_sense_mult: float = 0.40
var _sneak_dark_aggro_mult: float = 0.75
var _sneak_footstep_db: float = -8.0
var _walk_step_distance: float = 1.2
var _sprint_step_distance: float = 1.25
var _sneak_step_distance: float = 0.9

signal inventory_toggled(is_open: bool)
signal status_message(text: String, duration: float)
signal action_progress(progress: float, label: String)
signal world_hover_changed(target: Node, in_range: bool)
signal corpse_loot_requested(corpse: Node)
signal player_died_in_mine(death_pos: Vector3)


static func _db() -> Variant:
	var loop := Engine.get_main_loop()
	if loop is SceneTree and (loop as SceneTree).root != null:
		return (loop as SceneTree).root.get_node_or_null("GameDB")
	return null

func _selected_item() -> ItemData:
	if inventory == null:
		return null
	return inventory.get_selected_slot().get("item") as ItemData


func _is_flare_selected() -> bool:
	var it: ItemData = _selected_item()
	return it != null and it.item_type == ItemData.ItemType.FLARE


# Курсор над UI, над предметом/станком/трупом в мире или открыт инвентарь: клик в мир не идёт
func _pointer_blocks_world_click() -> bool:
	if is_inventory_open or build_mode_active:
		return true
	if get_viewport().gui_get_hovered_control() != null:
		return true
	if _hovered_world_target != null and is_instance_valid(_hovered_world_target):
		return true
	return false


func _is_holdable_item(it: ItemData) -> bool:
	if it == null:
		return false
	match it.item_type:
		ItemData.ItemType.ORE_CANISTER, ItemData.ItemType.SLAG_CANISTER, ItemData.ItemType.BACKPACK, \
		ItemData.ItemType.TOOL_DRILL, ItemData.ItemType.LASER_PISTOL, \
		ItemData.ItemType.FLAMETHROWER, ItemData.ItemType.MELEE_PICKAXE:
			return false
	return true


func _flare_burn_total() -> float:
	var db: Variant = _db()
	var base: float = 150.0
	if db != null:
		base = float(db.get_weapon("flare").get("burn_time_sec", base))
	return base * ProgressionManager.flare_multiplier("burn_time", progression.flare_upgrade if progression != null else 0)


func _slot_is_flare() -> bool:
	if inventory == null or _flare_container.is_empty():
		return false
	var it: ItemData = inventory.get_slot(_flare_container, _flare_index).get("item") as ItemData
	return it != null and it.item_type == ItemData.ItemType.FLARE


func _clear_held_flare() -> void:
	_flare_lit = false
	_flare_time_left = 0.0
	_flare_container = ""
	_flare_index = -1
	_flare_sel = -1


func _light_held_flare() -> void:
	if _flare_lit or inventory == null or not _is_flare_selected():
		return
	var t: Dictionary = inventory.get_selected_target()
	_flare_container = str(t.get("container", ""))
	_flare_index = int(t.get("index", -1))
	if _flare_container.is_empty() or _flare_index < 0:
		return
	_flare_sel = inventory.selected_index
	_flare_lit = true
	_flare_time_left = _flare_burn_total()
	if SoundManager.instance != null:
		SoundManager.instance.play_3d("flare_ignite", global_position, -4.0)
	status_message.emit("Файер зажжён", 1.2)


func _tick_held_flare(delta: float) -> void:
	if not _flare_lit:
		return
	if not _slot_is_flare():
		_clear_held_flare()          # файер убрали из слота руками (drag&drop и т.п.)
		return
	if inventory.selected_index != _flare_sel:
		_put_down_held_flare()       # переключили слот: кладём горящий файер на пол
		return
	_flare_time_left -= delta
	if _flare_time_left <= 0.0:
		_burn_out_held_flare()


# Горящий файер кладётся под ноги с остатком горения
func _put_down_held_flare() -> void:
	var left: float = _flare_time_left
	var c: String = _flare_container
	var i: int = _flare_index
	_clear_held_flare()
	if world_manager == null:
		return
	if inventory.consume_from_slot(c, i, 1):
		var fwd: Vector3 = -_visuals.global_transform.basis.z
		fwd.y = 0.0
		var pos: Vector3 = global_position + fwd.normalized() * 0.5 + Vector3(0, 0.3, 0)
		world_manager.spawn_flare(pos, fwd.normalized() * 0.6, left)
		status_message.emit("Файер оставлен на полу", 1.2)


# Таймер вышел: файер гаснет, персонаж бросает его на пол как отработанный
func _burn_out_held_flare() -> void:
	var c: String = _flare_container
	var i: int = _flare_index
	_clear_held_flare()
	if not inventory.consume_from_slot(c, i, 1):
		return
	if world_manager != null:
		var fwd: Vector3 = -_visuals.global_transform.basis.z
		fwd.y = 0.0
		var pos: Vector3 = global_position + fwd.normalized() * 0.55
		world_manager.spawn_spent_flare(pos, randf() * TAU)
		if _model_rig:
			_model_rig.play_throw_swing()
	status_message.emit("Файер догорел", 1.5)


func _timed_action_item() -> ItemData:
	if inventory == null or _action_data.is_empty():
		return null
	var slot: Dictionary = inventory.get_slot(_action_data["container"], _action_data["index"])
	var item := slot.get("item") as ItemData
	return item if item != null and item.id == _action_data["item_id"] else null


func _sync_held_item_visual() -> void:
	if _model_rig == null:
		return
	var use_action_item := _action_anim in [PlayerModelRig.ActionAnim.PATCH_SUIT, PlayerModelRig.ActionAnim.PATCH_TEAMMATE, PlayerModelRig.ActionAnim.INJECT]
	var it := _timed_action_item() if use_action_item else _selected_item()
	_model_rig.set_held_item(it if _is_holdable_item(it) else null, _flare_lit, _flare_time_left)
	_model_rig.set_held_flare_upgrade(progression.flare_upgrade if progression != null else 0)

func _ready() -> void:
	_camera_pivot = $CameraPivot as Node3D
	_camera = $CameraPivot/Camera3D as Camera3D
	_visuals = $Visuals as Node3D
	up_direction = Vector3.UP
	safe_margin = 0.001
	floor_stop_on_slope = true
	floor_constant_speed = false
	floor_block_on_wall = false
	max_slides = 12
	wall_min_slide_angle = deg_to_rad(15.0)

	_ensure_input_actions()
	if not Net.drop_result_received.is_connected(_on_network_drop_result_received):
		Net.drop_result_received.connect(_on_network_drop_result_received)
	if not Net.session_ended.is_connected(_on_network_drop_session_ended):
		Net.session_ended.connect(_on_network_drop_session_ended)

	_dig_particles = GPUParticles3D.new()
	_dig_particles.name = "DigParticles"
	_dig_particles.local_coords = false
	_dig_particles.emitting = false
	_dig_particles.amount = 10
	_dig_particles.lifetime = 0.30
	_dig_particles.one_shot = false

	var pmat := ParticleProcessMaterial.new()
	pmat.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pmat.emission_sphere_radius = 0.25
	pmat.direction = Vector3(0, 1, 0)
	pmat.spread = 65.0
	pmat.initial_velocity_min = 0.8
	pmat.initial_velocity_max = 1.8
	pmat.gravity = Vector3(0, -14.0, 0)
	pmat.scale_min = 0.6
	pmat.scale_max = 1.4
	_dig_particles.process_material = pmat

	var box := BoxMesh.new()
	box.size = Vector3(0.09, 0.09, 0.09)
	var box_mat := StandardMaterial3D.new()
	box_mat.vertex_color_use_as_albedo = true
	box_mat.roughness = 0.85
	box.surface_set_material(0, box_mat)
	_dig_particles.draw_pass_1 = box
	add_child(_dig_particles)

	# Осколки кирки: летят в мировых координатах, без теней и тяжёлых эффектов (Mobile renderer).
	if DisplayServer.get_name() != "headless":
		_pickaxe_chip_particles = GPUParticles3D.new()
		_pickaxe_chip_particles.name = "PickaxeChipParticles"
		_pickaxe_chip_particles.local_coords = false
		_pickaxe_chip_particles.one_shot = true
		_pickaxe_chip_particles.explosiveness = 0.92
		_pickaxe_chip_particles.amount = 18
		_pickaxe_chip_particles.lifetime = 0.55
		_pickaxe_chip_particles.emitting = false
		_pickaxe_chip_particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

		_pickaxe_chip_proc = ParticleProcessMaterial.new()
		_pickaxe_chip_proc.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
		_pickaxe_chip_proc.emission_sphere_radius = 0.18
		_pickaxe_chip_proc.direction = Vector3(0.0, 0.65, 1.0)
		_pickaxe_chip_proc.spread = 48.0
		_pickaxe_chip_proc.initial_velocity_min = 2.4
		_pickaxe_chip_proc.initial_velocity_max = 5.2
		_pickaxe_chip_proc.gravity = Vector3(0.0, -15.0, 0.0)
		_pickaxe_chip_proc.angular_velocity_min = -320.0
		_pickaxe_chip_proc.angular_velocity_max = 320.0
		_pickaxe_chip_proc.scale_min = 0.55
		_pickaxe_chip_proc.scale_max = 1.35
		_pickaxe_chip_proc.damping_min = 0.8
		_pickaxe_chip_proc.damping_max = 1.6
		_pickaxe_chip_particles.process_material = _pickaxe_chip_proc

		_pickaxe_chip_mat = StandardMaterial3D.new()
		_pickaxe_chip_mat.albedo_color = Color(0.55, 0.48, 0.40)
		_pickaxe_chip_mat.roughness = 0.85
		_pickaxe_chip_mat.metallic = 0.1
		var chip_mesh := BoxMesh.new()
		chip_mesh.size = Vector3(0.085, 0.065, 0.075)
		chip_mesh.surface_set_material(0, _pickaxe_chip_mat)
		_pickaxe_chip_particles.draw_pass_1 = chip_mesh
		add_child(_pickaxe_chip_particles)

	_flame_particles = GPUParticles3D.new()
	_flame_particles.name = "FlameJet"
	_flame_particles.local_coords = false
	_flame_particles.emitting = false
	_flame_particles.amount = 90
	_flame_particles.lifetime = 0.5
	var fmat := ParticleProcessMaterial.new()
	fmat.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	fmat.emission_sphere_radius = 0.12
	fmat.direction = Vector3(0, 0, -1)
	fmat.spread = 18.0
	fmat.initial_velocity_min = 9.0
	fmat.initial_velocity_max = 13.0
	fmat.gravity = Vector3(0, 1.0, 0)
	fmat.scale_min = 0.5
	fmat.scale_max = 1.4
	fmat.color = Color(1.0, 0.55, 0.15, 0.85)
	_flame_particles.process_material = fmat
	var flame_mesh := BoxMesh.new()
	flame_mesh.size = Vector3(0.22, 0.22, 0.22)
	var flame_mat := StandardMaterial3D.new()
	flame_mat.albedo_color = Color(1.0, 0.5, 0.12)
	flame_mat.emission_enabled = true
	flame_mat.emission = Color(1.0, 0.45, 0.1)
	flame_mat.emission_energy_multiplier = 3.0
	flame_mesh.surface_set_material(0, flame_mat)
	_flame_particles.draw_pass_1 = flame_mesh
	_flame_particles.position = Vector3(0.0, 0.5, -0.7)
	_visuals.add_child(_flame_particles)

	_flame_light = OmniLight3D.new()
	_flame_light.name = "FlameLight"
	_flame_light.light_color = Color(1.0, 0.55, 0.2)
	_flame_light.light_energy = 0.0
	_flame_light.omni_range = 7.0
	_flame_light.shadow_enabled = false
	_flame_light.position = Vector3(0.0, 0.5, -1.2)
	_visuals.add_child(_flame_light)

	survival = load("res://scripts/player/suit_survival_component.gd").new()
	survival.name = "SuitSurvivalComponent"
	add_child(survival)
	survival.player_died.connect(_on_player_died)
	survival.breaches_changed.connect(_on_breaches_changed)
	survival.stats_changed.connect(_check_battery_empty)

	stats = load("res://scripts/player/player_stats_component.gd").new()
	stats.name = "PlayerStatsComponent"
	add_child(stats)
	survival.bind_stats(stats)

	_leak_particles = preload("res://scripts/player/suit_leak_vfx.gd").create()
	_leak_particles.emitting = survival.breaches > 0
	_visuals.add_child(_leak_particles)

	# Стартовое расстояние берём из позиции камеры в player.tscn (~15.6 м), ближайший
	# ракурс целиком задаётся zoom_min / углами наклона.
	_target_zoom = clampf(_camera.position.length(), zoom_min, zoom_max)
	_current_zoom = _target_zoom
	_update_camera_transform()

	flashlight.name = "FlashlightComponent"
	add_child(flashlight)
	flashlight.bind_lights(_visuals.get_node_or_null("Flashlight"), _visuals.get_node_or_null("FlashlightSpill"))

	_model_rig = $Visuals/PlayerModelRig as PlayerModelRigGLB
	_model_rig.position = Vector3(0.0, -_get_half_height(), 0.0)
	# Модель отбрасывает реальные тени от файеров/солнца и живёт на визуальном
	# слое 2, чтобы контактная тень под ногами (cull_mask = 1) не затемняла ботинки.
	_setup_player_shadow_layers(_model_rig)
	if DisplayServer.get_name() != "headless":
		(_model_rig as PlayerModelRigGLB).setup_local_suit_fill()
		_create_contact_shadow()

	_disintegrator_vfx = DisintegratorVFX.new()
	_disintegrator_vfx.name = "DisintegratorVFX"
	add_child(_disintegrator_vfx)

	_apply_db_config()


func _sync_flashlight() -> void:
	flashlight.select_lens(inventory.flashlight_id("lens") if inventory else "")
	flashlight.select_emitter(inventory.flashlight_id("emitter") if inventory else "")
	flashlight.select_filter(inventory.flashlight_id("filter") if inventory else "")


var _filter_change_left: float = 0.0
var _filter_target: String = ""
var _filter_restore_light: bool = false


func get_filter_change_left() -> float:
	return maxf(_filter_change_left, 0.0)


func get_filter_target() -> String:
	return _filter_target


func _start_filter_change() -> void:
	if not inventory or not world_manager or _filter_change_left > 0.0:
		return
	var db: Variant = _db()
	if db == null:
		return
	var spec: Dictionary = db.get_weapon("flashlight").get("module_slots", {}).get("filter", {})
	var choices: Array[String] = [""]
	var filters: Dictionary = db.get_weapon("flashlight").get("filters", {})
	for id: String in filters:
		if inventory.flashlight_owned.has(id):
			choices.append(id)
	if choices.size() < 2:
		return
	var required := int(spec.get("tier", 999))
	if progression == null or progression.flashlight_tier < required:
		return
	_filter_target = choices[(choices.find(flashlight.filter_id) + 1) % choices.size()]
	_filter_restore_light = is_flashlight_on
	_filter_change_left = float(spec.get("change_sec", 1.5))
	is_flashlight_on = false


func _tick_filter_change(delta: float) -> void:
	if _filter_change_left <= 0.0:
		return
	_filter_change_left -= delta
	if _filter_change_left <= 0.0:
		flashlight.select_filter(_filter_target)
		is_flashlight_on = _filter_restore_light


func get_light_exposure(point: Vector3) -> float:
	if not is_flashlight_on or is_dead:
		return 0.0
	var origin := flashlight.main.global_position if flashlight.main else global_position
	var forward := -flashlight.main.global_basis.z if flashlight.main else -global_basis.z
	var sample := origin if point.is_equal_approx(global_position) else point
	return flashlight.get_light_exposure(sample, origin, forward, world_manager)


func _try_flashlight_flash() -> void:
	if world_manager == null or is_inventory_open or is_dead:
		return
	var duration := flashlight.try_flash(survival, is_flashlight_on,
		flashlight.filter_id)
	if duration <= 0.0:
		return
	if Net.is_client():
		Net.request_flashlight_flash()
		return
	if Net.mode == Net.MODE_HOST:
		Net.broadcast_flashlight_flash(1)
	for enemy: Node in get_tree().get_nodes_in_group("enemies"):
		if enemy is CaveMite and enemy.world_manager == world_manager:
			if get_light_exposure(enemy.global_position) > 0.0:
				enemy.blind_by_flashlight(duration)


func get_flashlight_fear_mult() -> float:
	return flashlight.fear_mult


func _apply_db_config() -> void:
	var db: Variant = _db()
	if db == null:
		return

	var mov: Dictionary = db.get_rpg_section("movement")
	move_speed = float(mov.get("move_speed", move_speed))
	jump_velocity = float(mov.get("jump_velocity", jump_velocity))
	_jump_stamina_cost = maxf(0.0, float(mov.get("jump_stamina_cost", _jump_stamina_cost)))
	_jump_min_stamina_mult = clampf(float(mov.get("jump_min_stamina_velocity_mult", _jump_min_stamina_mult)), 0.0, 1.0)
	_jump_weight_start = float(mov.get("jump_weight_start_ratio", _jump_weight_start))
	_jump_weight_min = maxf(_jump_weight_start + 0.01, float(mov.get("jump_weight_min_ratio", _jump_weight_min)))
	_jump_min_weight_mult = clampf(float(mov.get("jump_min_weight_velocity_mult", _jump_min_weight_mult)), 0.0, 1.0)
	gravity_force = float(mov.get("gravity_force", gravity_force))
	interact_distance = float(mov.get("interact_distance", interact_distance))
	_walk_step_distance = maxf(0.1, float(mov.get("walk_step_distance", _walk_step_distance)))
	_sprint_step_distance = maxf(0.1, float(mov.get("sprint_step_distance", _sprint_step_distance)))
	_sneak_step_distance = maxf(0.1, float(mov.get("sneak_step_distance", _sneak_step_distance)))

	var sd: Dictionary = db.get_rpg_section("sprint_and_dodge")
	sprint_multiplier = 1.0 + float(sd.get("sprint_speed_bonus", 0.55))
	var sneak: Dictionary = db.get_rpg_section("sneak")
	_sneak_speed_mult = float(sneak.get("speed_mult", _sneak_speed_mult))
	_sneak_aggro_mult = float(sneak.get("aggro_range_mult", _sneak_aggro_mult))
	_sneak_close_sense_mult = float(sneak.get("close_sense_mult", _sneak_close_sense_mult))
	_sneak_dark_aggro_mult = float(sneak.get("flashlight_off_aggro_mult", _sneak_dark_aggro_mult))
	_sneak_footstep_db = float(sneak.get("footstep_db_offset", _sneak_footstep_db))

	var tb: Dictionary = db.get_rpg_section("throw_ballistics")
	min_throw_distance = float(tb.get("min_throw_distance", min_throw_distance))
	max_throw_distance = float(tb.get("max_throw_distance", max_throw_distance))


	# Фонарик
	flashlight.configure(db.get_weapon("flashlight"), progression)
	_sync_flashlight()

	# Дезинтегратор
	var dg: Dictionary = db.get_weapon("disintegrator")
	if not dg.is_empty():
		dig_radius = float(dg.get("dig_radius", dig_radius))
		dig_strength = float(dg.get("dig_strength", dig_strength))
		dig_range = float(dg.get("dig_range", dig_range))
		_dig_battery_per_sec = float(dg.get("battery_drain_per_sec", _dig_battery_per_sec))
		_ore_intake_rate = float(dg.get("ore_intake_rate", _ore_intake_rate))
		slag_radius = float(dg.get("slag_radius", slag_radius))
		slag_strength = float(dg.get("slag_strength", slag_strength))
		slag_min_distance = float(dg.get("slag_min_distance", slag_min_distance))
		slag_fill_mult = float(dg.get("slag_fill_mult", slag_fill_mult))
		slag_dump_speed = float(dg.get("slag_dump_speed", slag_dump_speed))

	# Лазерный пистолет
	var lp: Dictionary = db.get_weapon("laser_pistol")
	if not lp.is_empty():
		laser_cooldown = float(lp.get("cooldown", laser_cooldown))
		laser_cost_percent = float(lp.get("cost_percent", laser_cost_percent))
		_laser_damage = float(lp.get("damage", _laser_damage))
		laser_combat_height = float(lp.get("combat_height", laser_combat_height))
		laser_muzzle_forward = float(lp.get("muzzle_forward", laser_muzzle_forward))

	# Огнемёт
	var ft: Dictionary = db.get_weapon("flamethrower")
	if not ft.is_empty():
		flame_range = float(ft.get("range", flame_range))
		flame_half_angle_deg = float(ft.get("half_angle_deg", flame_half_angle_deg))
		flame_fuel_per_sec = float(ft.get("fuel_per_sec", flame_fuel_per_sec))
		flame_dps = float(ft.get("dps", flame_dps))
		flame_burn_duration = float(ft.get("burn_duration", flame_burn_duration))
		flame_burn_dps = float(ft.get("burn_dps", flame_burn_dps))
		flame_refuel_amount = float(ft.get("refuel_amount", flame_refuel_amount))
		_flame_light_energy = float(ft.get("light_energy", _flame_light_energy))

	var fr: Dictionary = db.get_weapon("flare")
	if not fr.is_empty():
		_flare_throw_weight = float(fr.get("throw_weight_kg", _flare_throw_weight))

	# Кирка-топорик
	var px: Dictionary = db.get_weapon("pickaxe_hatchet")
	if not px.is_empty():
		_pickaxe_damage = float(px.get("damage", _pickaxe_damage))
		_pickaxe_damage_step = float(px.get("damage_per_upgrade", _pickaxe_damage_step))
		_pickaxe_cooldown = float(px.get("cooldown", _pickaxe_cooldown))
		_pickaxe_exhausted_cd_mult = float(px.get("exhausted_cooldown_mult", _pickaxe_exhausted_cd_mult))
		_pickaxe_exhausted_dmg_mult = float(px.get("exhausted_damage_mult", _pickaxe_exhausted_dmg_mult))
		_pickaxe_range = float(px.get("range", _pickaxe_range))
		_pickaxe_arc_deg = float(px.get("arc_half_angle_deg", _pickaxe_arc_deg))
		_pickaxe_knockback = float(px.get("knockback", _pickaxe_knockback))
		_pickaxe_stamina_cost = float(px.get("stamina_cost", _pickaxe_stamina_cost))
		_pickaxe_dig_radius = float(px.get("dig_radius", _pickaxe_dig_radius))
		_pickaxe_dig_strength = float(px.get("dig_strength", _pickaxe_dig_strength))
		_pickaxe_dig_range = float(px.get("dig_range", _pickaxe_dig_range))
		_pickaxe_ore_dig_mult = float(px.get("ore_dig_mult", _pickaxe_ore_dig_mult))
		_pickaxe_ore_drop_threshold = maxf(0.001, float(px.get("ore_drop_threshold", _pickaxe_ore_drop_threshold)))
		_pickaxe_allowed_mats.clear()
		# Кэш разрешённых материалов для текущего инструмента; реальный набор
		# пересчитывается по upgrade_lvl в _try_swing_pickaxe().
		for raw_mat in InventoryComponent.get_pickaxe_allowed_materials(0):
			_pickaxe_allowed_mats.append(int(raw_mat))
		_pickaxe_allowed_ore_mats.clear()
		for raw_mat in _pickaxe_allowed_mats:
			if ChunkData.is_ore(int(raw_mat)):
				_pickaxe_allowed_ore_mats.append(int(raw_mat))


func _input(event: InputEvent) -> void:
	if is_dead:
		return
	# Apply drag directly to the camera so rendering, movement and aim use the same yaw.
	if event is InputEventMouseMotion and _camera_pivot != null and Input.is_action_pressed("cam_rotate_drag"):
		_camera_pivot.rotate_y(-event.relative.x * cam_mouse_sensitivity)

	if event is InputEventKey and event.pressed and not event.echo:
		if event.physical_keycode == KEY_TAB:
			is_inventory_open = not is_inventory_open
			inventory_toggled.emit(is_inventory_open)
			get_viewport().set_input_as_handled()


func drop_from_drag_data(drag_data: Dictionary) -> void:
	var from_c: String = str(drag_data.get("from_container", ""))
	var from_i: int = int(drag_data.get("from_index", -1))
	if from_c == "hotbar":
		inventory.clear_hotbar_link(from_i)
		return
	if from_c == "loot":
		return
	drop_specific_slot(from_c, from_i)


func drop_specific_slot(container_id: String, idx: int, service_complete: bool = false) -> void:
	if inventory == null or world_manager == null:
		return
	if container_id == "o2_tank" and not service_complete:
		var tank: ItemData = inventory.get_slot(container_id, idx).get("item") as ItemData
		if tank != null:
			_start_timed_action("o2_drop", 1.5, "Снятие баллона O2...", PlayerModelRig.ActionAnim.O2_REMOVE, container_id, idx, tank.id)
		return
	var requested_pos: Vector3 = _item_release_position()
	if not _has_item_release_clearance(requested_pos):
		status_message.emit("Недостаточно места для броска", 1.2)
		return
	var extracted: Dictionary = inventory.extract_slot_for_drop(container_id, idx)
	if extracted.is_empty():
		return
	var spawn_pos: Vector3 = requested_pos
	var vel: Vector3 = _compute_throw_velocity(spawn_pos, 2.0,
		_get_throw_item_weight(extracted["item"], extracted["count"], extracted["meta"]))
	if Net.mode == Net.MODE_CLIENT:
		var drop_item: ItemData = extracted["item"] as ItemData
		var request_id: int = Net.request_drop(drop_item.id, int(extracted["count"]), extracted["meta"], spawn_pos, vel)
		if request_id > 0:
			_pending_network_drops[request_id] = extracted.duplicate(true)
		else:
			inventory.add_item(drop_item, int(extracted["count"]), (extracted["meta"] as Dictionary).duplicate(true))
			status_message.emit("Сетевой сброс не отправлен — предмет возвращён", 1.5)
	else:
		world_manager.spawn_pickup(extracted["item"], extracted["count"], spawn_pos, vel, extracted["meta"])
	if _model_rig: _model_rig.play_throw_swing()


func _on_network_drop_session_ended() -> void:
	if _pending_network_drops.is_empty():
		return
	for extracted in _pending_network_drops.values():
		if inventory == null:
			continue
		var item: ItemData = extracted.get("item") as ItemData
		if item != null:
			inventory.add_item(item, int(extracted.get("count", 1)), (extracted.get("meta", {}) as Dictionary).duplicate(true))
	_pending_network_drops.clear()


func _on_network_drop_result_received(request_id: int, accepted: bool) -> void:
	if not _pending_network_drops.has(request_id):
		return
	var extracted: Dictionary = _pending_network_drops[request_id]
	_pending_network_drops.erase(request_id)
	if accepted:
		return
	if inventory != null:
		var item: ItemData = extracted.get("item") as ItemData
		if item != null:
			inventory.add_item(item, int(extracted.get("count", 1)), (extracted.get("meta", {}) as Dictionary).duplicate(true))
	status_message.emit("Хост отклонил сброс — предмет возвращён", 1.8)


func _get_item_restore(item_id: String, def_food: float, def_water: float) -> Vector2:
	var db: Variant = _db()
	if db != null:
		var d: Dictionary = db.get_item_def(item_id)
		return Vector2(float(d.get("food_restore", def_food)), float(d.get("water_restore", def_water)))
	return Vector2(def_food, def_water)


func _get_buff_dur(key: String, fallback: float) -> float:
	var db: Variant = _db()
	if db != null:
		return float(db.get_rpg_section("buffs").get(key, fallback))
	return fallback


# ═══════════════════════════════════════════════════════════════
#  Универсальные действия применения предметов (с таймером на ходу)
# ═══════════════════════════════════════════════════════════════
func is_patching_teammate() -> bool:
	return _action_anim == PlayerModelRig.ActionAnim.PATCH_TEAMMATE


func get_network_patch_progress() -> float:
	if (_action_anim != PlayerModelRig.ActionAnim.PATCH_SUIT and not is_patching_teammate()) or _action_timer <= 0.0 or _action_duration <= 0.0:
		return -1.0
	return clampf(1.0 - _action_timer / _action_duration, 0.0, 1.0)


func get_oxygen_service_pose() -> Dictionary:
	if _action_anim not in [PlayerModelRig.ActionAnim.O2_SWAP, PlayerModelRig.ActionAnim.O2_REMOVE,
			PlayerModelRig.ActionAnim.O2_INSTALL] or _action_timer <= 0.0:
		return {}
	return {"animation": _action_anim, "progress": 1.0 - _action_timer / _action_duration}


func _request_oxygen_slot_action(from_c: String, from_i: int, to_c: String, to_i: int, from_hotbar: bool = false) -> bool:
	if _action_timer > 0.0 or survival == null or survival.is_dead:
		return false
	if from_c == to_c and from_i == to_i:
		return false
	var source_slot: Dictionary = inventory.get_slot(from_c, from_i)
	var target_slot: Dictionary = inventory.get_slot(to_c, to_i)
	var src: ItemData = source_slot.get("item") as ItemData
	var dst: ItemData = target_slot.get("item") as ItemData
	if src == null:
		return false
	var removing: bool = from_c == "o2_tank" and dst == null
	var replacing: bool = dst != null
	var duration: float = 3.0 if replacing else 1.5
	var anim := PlayerModelRig.ActionAnim.O2_SWAP
	var label: String = "Замена баллона O2..."
	if not replacing:
		anim = PlayerModelRig.ActionAnim.O2_REMOVE if removing else PlayerModelRig.ActionAnim.O2_INSTALL
		label = "Снятие баллона O2..." if removing else "Установка баллона O2..."
	_start_timed_action("o2_slot_move", duration, label, anim, from_c, from_i, src.id, from_hotbar)
	_action_data["to_container"] = to_c
	_action_data["to_index"] = to_i
	_action_data["source_slot"] = source_slot
	_action_data["target_slot"] = target_slot
	return true


func _start_timed_action(
	kind: String,
	duration: float,
	label: String,
	anim: PlayerModelRig.ActionAnim,
	container_id: String,
	idx: int,
	item_id: String,
	from_hotbar: bool = false
) -> void:
	if _action_timer > 0.0:
		return
	_action_duration = maxf(duration, 0.15)
	_action_timer = _action_duration
	_action_label = label
	_action_anim = anim
	_action_data = {
		"kind": kind,
		"container": container_id,
		"index": idx,
		"item_id": item_id,
		"from_hotbar": from_hotbar,
	}
	action_progress.emit(0.01, _action_label)


func _cancel_timed_action(msg: String = "") -> void:
	if is_patching_teammate():
		Net.patch_help.cancel()
		if _model_rig != null:
			_model_rig.set_action_anim(PlayerModelRig.ActionAnim.NONE)
	_action_timer = 0.0
	_action_duration = 0.0
	_action_label = ""
	_action_anim = PlayerModelRig.ActionAnim.NONE
	_action_data.clear()
	action_progress.emit(0.0, "")
	if not msg.is_empty():
		status_message.emit(msg, 1.1)


func _tick_timed_action(delta: float) -> void:
	if _action_timer <= 0.0:
		return
	if is_patching_teammate() and not Net.patch_help.still_valid(self):
		_cancel_timed_action(GameDB.t("PATCH_HELP_CANCEL"))
		return
	var previous_time := _action_timer
	_action_timer -= delta
	if _action_anim == PlayerModelRig.ActionAnim.INJECT:
		var contact_time := _action_duration * (1.0 - PlayerModelRig.INJECT_CONTACT)
		if previous_time > contact_time and _action_timer <= contact_time:
			if SoundManager.instance != null and _timed_action_item() != null:
				SoundManager.instance.play_2d("injector_use", -5.0, 0.05, 120)
	var progress: float = clampf(1.0 - _action_timer / maxf(_action_duration, 0.01), 0.0, 1.0)
	action_progress.emit(progress, _action_label)
	if _action_timer <= 0.0:
		if is_patching_teammate():
			Net.patch_help.finish(self)
			_cancel_timed_action()
			return
		var data: Dictionary = _action_data.duplicate()
		_cancel_timed_action()
		_complete_timed_action(data)


func _complete_timed_action(data: Dictionary) -> void:
	if inventory == null or survival == null:
		return
	var kind: String = str(data.get("kind", ""))
	var c_id: String = str(data.get("container", ""))
	var c_idx: int = int(data.get("index", -1))
	var expected_id: String = str(data.get("item_id", ""))

	var sd: Dictionary = inventory.get_slot(c_id, c_idx)
	var it: ItemData = sd.get("item") as ItemData
	if it == null or (not expected_id.is_empty() and it.id != expected_id):
		status_message.emit("Предмет перемещён — действие отменено", 1.2)
		return

	match kind:
		"patch":
			if survival.breaches > 0 and inventory.consume_from_slot(c_id, c_idx, 1):
				survival.patch_breach()
				if SoundManager.instance != null:
					SoundManager.instance.play_2d("patch_apply", -5.0, 0.05, 120)
				var seconds: int = ceili(survival.get_patch_duration())
				status_message.emit(GameDB.t("HUD_PATCH_APPLIED") % [seconds / 60, seconds % 60], 1.8)
			else:
				status_message.emit("Нет пробоин для ремонта", 1.2)
		"ration":
			if inventory.consume_from_slot(c_id, c_idx, 1):
				var rv: Vector2 = _get_item_restore(it.id, 45.0, 5.0)
				survival.restore_food_water(rv.x, rv.y)
				var db: Variant = _db()
				var buff_id: String = str(db.get_item_def(it.id).get("buff_id", "")) if db != null else ""
				if survival.try_apply_effect(buff_id):
					status_message.emit(GameDB.t("FOOD_EFFECT_ACTIVE"), 2.0)
				else:
					status_message.emit(GameDB.t("FOOD_EATEN"), 1.5)
		"water":
			if inventory.consume_from_slot(c_id, c_idx, 1):
				var rv: Vector2 = _get_item_restore(it.id, 0.0, 50.0)
				survival.restore_food_water(rv.x, rv.y)
				status_message.emit("Вода выпита", 1.5)
		"adrenaline", "echolocator", "coagulant":
			if kind == "coagulant" and not survival.can_use_coagulant():
				status_message.emit("Коагулянт нужен только при удушье", 1.5)
				return
			if not inventory.consume_from_slot(c_id, c_idx, 1):
				return
			if _model_rig:
				var spent := _model_rig.discard_injector(c_id == "hand_left")
				if spent != null:
					spent.body_entered.connect(_on_injector_landed.bind(spent), CONNECT_ONE_SHOT)
			match kind:
				"adrenaline":
					survival.try_apply_effect("adrenaline")
					status_message.emit("Адреналин: скорость и бурение усилены", 2.0)
				"echolocator":
					survival.try_apply_effect("echolocator")
					status_message.emit("Био-эхолокатор: слабое ночное зрение активировано", 2.5)
				"coagulant":
					survival.try_apply_effect("coagulant")
					status_message.emit("Коагулянт: отсчёт удушья приостановлен", 2.0)
		"o2_drop":
			drop_specific_slot(c_id, c_idx, true)
		"o2_slot_move":
			var target_c: String = str(data["to_container"])
			var target_i: int = int(data["to_index"])
			var target: ItemData = inventory.get_slot(target_c, target_i).get("item") as ItemData
			if not is_same(sd, data["source_slot"]) or not is_same(inventory.get_slot(target_c, target_i), data["target_slot"]):
				status_message.emit("Слот изменён — действие отменено", 1.2)
				return
			if inventory.swap_slots(c_id, c_idx, target_c, target_i, true):
				_play_battery_click()
				var result: String = "Баллон O2 снят"
				if target_c == "o2_tank" or target != null:
					result = "Баллон O2 заменён" if target != null else "Баллон O2 установлен"
				status_message.emit(result, 1.5)
			else:
				status_message.emit("Не удалось переместить баллон O2", 1.5)
		"battery_swap":
			if inventory.quick_swap_equipment_from(c_id, c_idx):
				_play_battery_click()
				status_message.emit("Аккумулятор заменён!", 1.5)
			else:
				status_message.emit("Не удалось заменить аккумулятор", 1.5)
		"reload_laser":
			if inventory.reload_pistol_ref(c_id, c_idx):
				_play_battery_click()
				status_message.emit("Аккумулятор пистолета заменён", 1.5)
			else:
				status_message.emit("Нет более заряженного аккумулятора", 1.5)
		"reload_flamer":
			var meta: Dictionary = sd.get("meta", {})
			var max_fuel: float = float(meta.get("max_charge", 100.0))
			var cur_fuel: float = float(meta.get("charge", 0.0))
			if inventory.consume_item_id("ore_vyaznik", 1) == 0:
				_play_battery_click()
				meta["charge"] = minf(max_fuel, cur_fuel + flame_refuel_amount)
				sd["meta"] = meta
				inventory.inventory_changed.emit()
				status_message.emit("Огнемёт заправлен Вязником (+%d%%)" % int(flame_refuel_amount), 1.6)
			else:
				status_message.emit("Нужен Вязник в инвентаре", 1.5)


func _on_injector_landed(_body: Node, spent: RigidBody3D) -> void:
	if SoundManager.instance != null:
		SoundManager.instance.play_3d("drop_rock", spent.global_position, -18.0)


func use_slot_item(container_id: String, idx: int, from_hotbar: bool = false) -> void:
	if inventory == null or survival == null:
		return
	var c_id: String = container_id
	var c_idx: int = idx
	if c_id == "hotbar":
		var t: Dictionary = inventory.get_hotbar_target(idx)
		c_id = str(t.get("container", ""))
		c_idx = int(t.get("index", -1))
		from_hotbar = true
		if c_id.is_empty() or c_idx < 0:
			return

	var sd: Dictionary = inventory.get_slot(c_id, c_idx)
	var item: ItemData = sd.get("item") as ItemData
	if item == null:
		return

	match item.item_type:
		ItemData.ItemType.FLARE:
			if world_manager == null:
				status_message.emit("Здесь нельзя бросить файер", 1.2)
				return
			if not _has_item_release_clearance(_item_release_position()):
				status_message.emit("Недостаточно места для броска", 1.2)
				return
			var lit_here: bool = _flare_lit and c_id == _flare_container and c_idx == _flare_index
			var left: float = _flare_time_left if lit_here else -1.0
			if inventory.consume_from_slot(c_id, c_idx, 1):
				if lit_here:
					_clear_held_flare()
				_drop_flare(left)
		ItemData.ItemType.DYNAMITE:
			_throw_dynamite(c_id, c_idx)
		ItemData.ItemType.RATION:
			_start_timed_action("ration", 1.8, GameDB.t("FOOD_EATING"), PlayerModelRig.ActionAnim.DRINK_EAT, c_id, c_idx, item.id, from_hotbar)
		ItemData.ItemType.WATER_PACK:
			_start_timed_action("water", 1.4, "Пьём воду...", PlayerModelRig.ActionAnim.DRINK_EAT, c_id, c_idx, item.id, from_hotbar)
		ItemData.ItemType.INJECTOR_ADRENALINE:
			_start_timed_action("adrenaline", 0.9, "Вводим Адреналин...", PlayerModelRig.ActionAnim.INJECT, c_id, c_idx, item.id, from_hotbar)
		ItemData.ItemType.INJECTOR_COAGULANT:
			var injector_action: String = "echolocator" if item.id == "injector_echolocator" else "coagulant"
			if injector_action == "coagulant" and not survival.can_use_coagulant():
				status_message.emit("Коагулянт нужен только при удушье", 1.5)
				return
			var injector_label: String = "Вводим Био-эхолокатор..." if injector_action == "echolocator" else "Вводим Коагулянт..."
			_start_timed_action(injector_action, 0.9, injector_label, PlayerModelRig.ActionAnim.INJECT, c_id, c_idx, item.id, from_hotbar)
		ItemData.ItemType.PATCH_KIT:
			if survival.breaches <= 0:
				status_message.emit("Нет пробоин для ремонта", 1.2)
				return
			var db: Variant = _db()
			var dur: float = float(db.get_rpg_section("survival").get("patch_duration_sec", 1.5)) if db != null else 1.5
			_start_timed_action("patch", dur, "Заклеивание пробоины...", PlayerModelRig.ActionAnim.PATCH_SUIT, c_id, c_idx, item.id, from_hotbar)
		ItemData.ItemType.O2_TANK:
			_request_oxygen_slot_action(c_id, c_idx, "o2_tank", 0, from_hotbar)
		ItemData.ItemType.BATTERY:
			_start_timed_action("battery_swap", 1.3, "Замена аккумулятора...", PlayerModelRig.ActionAnim.FIST_BUMP, c_id, c_idx, item.id, from_hotbar)
		ItemData.ItemType.ORE_CANISTER, ItemData.ItemType.SLAG_CANISTER, ItemData.ItemType.BACKPACK:
			inventory.quick_swap_equipment_from(c_id, c_idx)


func use_backpack_item(bp_idx: int) -> void:
	use_slot_item("backpack", bp_idx)


func _open_pickup_amount_dialog(pickup: WorldPickup) -> void:
	if pickup == null or not is_instance_valid(pickup) or pickup.count <= 1:
		return
	var dialog := ConfirmationDialog.new()
	dialog.title = "Подобрать: %s" % pickup.item_data.display_name
	dialog.dialog_text = "Сколько предметов забрать? (1–%d)" % pickup.count
	dialog.ok_button_text = "Подобрать"
	dialog.cancel_button_text = "Отмена"
	var amount_input := SpinBox.new()
	amount_input.min_value = 1
	amount_input.max_value = pickup.count
	amount_input.step = 1
	amount_input.value = pickup.count
	amount_input.custom_minimum_size = Vector2(260, 32)
	dialog.add_child(amount_input)
	get_tree().root.add_child(dialog)
	dialog.confirmed.connect(func() -> void:
		if not is_instance_valid(pickup):
			status_message.emit("Предмет уже исчез", 1.5)
		elif pickup.try_pickup(inventory, int(amount_input.value)):
			status_message.emit("Предмет подобран", 1.2)
		elif NetUtil.is_client():
			if not pickup.pickup_request_pending:
				status_message.emit("Подбор недоступен", 1.5)
		else:
			status_message.emit("Нет места в рюкзаке!", 1.5)
		dialog.queue_free()
	)
	dialog.canceled.connect(func() -> void: dialog.queue_free())
	dialog.popup_centered()



func _unhandled_input(event: InputEvent) -> void:
	if is_dead:
		return
	# World mouse actions belong to BaseBuildController while building.
	if build_mode_active and event is InputEventMouseButton:
		return

	# Файер: ЛКМ — бросок, ПКМ — зажечь в руке. Через unhandled_input клик, съеденный
	# окном UI, сюда не приходит; плюс явно не бросаем, если курсор над предметом в мире.
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_LEFT:
			if _hovered_world_target != null and is_instance_valid(_hovered_world_target):
				if _hovered_in_range:
					if _hovered_world_target.is_in_group("base_stations"):
						if _hovered_world_target.has_method("interact"):
							_hovered_world_target.call("interact", self)
						get_viewport().set_input_as_handled()
						return
					elif _hovered_world_target.is_in_group("world_pickups"):
						var pickup := _hovered_world_target as WorldPickup
						if pickup != null and pickup.count > 1:
							_open_pickup_amount_dialog(pickup)
						elif pickup != null:
							if pickup.try_pickup(inventory):
								status_message.emit("Предмет подобран", 1.2)
							elif NetUtil.is_client() and not pickup.pickup_request_pending:
								status_message.emit("Подбор недоступен", 1.5)
							elif not NetUtil.is_client():
								status_message.emit("Нет места в рюкзаке!", 1.5)
						get_viewport().set_input_as_handled()
						return
					elif _hovered_world_target.is_in_group("lootable_corpses"):
						corpse_loot_requested.emit(_hovered_world_target)
						get_viewport().set_input_as_handled()
						return
				else:
					status_message.emit("Подойдите ближе!", 1.0)
					get_viewport().set_input_as_handled()
					return

			if not _pointer_blocks_world_click() and _action_timer <= 0.0 and _is_flare_selected():
				use_slot_item("hotbar", inventory.selected_index, true)
				get_viewport().set_input_as_handled()
				return
		elif event.button_index == MOUSE_BUTTON_WHEEL_UP or event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			if is_inventory_open or get_viewport().gui_get_hovered_control() != null:
				return
			var step: int = -1 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1
			if Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT):
				_target_zoom = clampf(_target_zoom + step * zoom_step, zoom_min, zoom_max + _build_zoom_extra)
			elif inventory != null:
				inventory.cycle_slot(step)
				if _action_timer > 0.0 and bool(_action_data.get("from_hotbar", false)):
					_cancel_timed_action("Действие прервано!")
			get_viewport().set_input_as_handled()
			return

	if event is InputEventKey and event.is_pressed() and not event.echo:
		if event.is_action_pressed("talent_ability") and not is_inventory_open and stats:
			stats.ability_requested.emit()
			get_viewport().set_input_as_handled()
			return
		if event.physical_keycode == KEY_E:
			if not Net.is_offline() and not is_inventory_open and not build_mode_active and _action_timer <= 0.0:
				var selected := _selected_item()
				if selected != null and selected.id == "patch_kit":
					Net.patch_help.start(self)
					get_viewport().set_input_as_handled()
					return
			if not _pointer_blocks_world_click() and _action_timer <= 0.0 and _is_flare_selected() and not _flare_lit:
				_light_held_flare()
				get_viewport().set_input_as_handled()
				return
		match event.physical_keycode:
			KEY_6:
				if inventory != null: inventory.select_slot(5)
			KEY_7:
				if inventory != null: inventory.select_slot(6)
			KEY_8:
				if inventory != null: inventory.select_slot(7)
			KEY_9:
				if inventory != null: inventory.select_slot(8)
			KEY_Y:
				if OS.is_debug_build() and OS.get_cmdline_user_args().has("--debug-lenses"):
					flashlight.cycle_lens()
					print("Flashlight: ", flashlight.lens_id if flashlight.lens_id else "stock")
					get_viewport().set_input_as_handled()
			KEY_H:
				_start_filter_change()
			KEY_G:
				_try_flashlight_flash()
				get_viewport().set_input_as_handled()
			KEY_F:
				if _filter_change_left > 0.0:
					return
				is_flashlight_on = not is_flashlight_on
				status_message.emit("Фонарь включён" if is_flashlight_on else "Фонарь выключен", 1.2)
				get_viewport().set_input_as_handled()
			KEY_J:
				_debug_spawn_enemy("cave_mite")
			KEY_U:
				_debug_spawn_enemy("cave_bat")
			KEY_K:
				if survival:
					survival.take_suit_hit(18.0, true)
					status_message.emit("ТЕСТ: Пробоина костюма! Утечка O2!", 3.0)



func get_camera() -> Camera3D:
	return _camera


# ── Скрытность: множители для PerceptionComponent ──────────────
# Крадущегося видно с 0.65 дистанции, а без фонаря — ещё в 0.75 раза (0.4875).
func get_stealth_aggro_mult() -> float:
	var m: float = _sneak_aggro_mult if is_sneaking else 1.0
	if not is_flashlight_on:
		m *= _sneak_dark_aggro_mult
	return m


# Чутьё сквозь стены (close_sense_range) при приседе падает на 60%.
func get_stealth_close_sense_mult() -> float:
	return _sneak_close_sense_mult if is_sneaking else 1.0


# Режим строительства: отдалить камеру на +3.5 м и заглушить ЛКМ-инструменты.
func set_build_zoom(active: bool) -> void:
	build_mode_active = active
	var extra: float = BUILD_ZOOM_EXTRA if active else 0.0
	if is_equal_approx(extra, _build_zoom_extra):
		return
	_build_zoom_extra = extra
	var delta_zoom: float = BUILD_ZOOM_EXTRA if active else -BUILD_ZOOM_EXTRA
	_target_zoom = clampf(_target_zoom + delta_zoom, zoom_min, zoom_max + _build_zoom_extra)


func _process(delta: float) -> void:
	RenderingServer.global_shader_parameter_set("player_world_pos", global_position)
	_current_zoom = lerpf(_current_zoom, _target_zoom, clampf(zoom_smooth * delta, 0.0, 1.0))
	_update_camera_transform()
	if _camera:
		if _cam_shake_trauma > 0.0:
			_cam_shake_trauma = maxf(_cam_shake_trauma - _cam_shake_decay * delta, 0.0)
			var sh: float = _cam_shake_trauma * _cam_shake_trauma * _cam_shake_max_offset
			_camera.h_offset = randf_range(-sh, sh)
			_camera.v_offset = randf_range(-sh, sh)
		elif _camera.h_offset != 0.0 or _camera.v_offset != 0.0:
			_camera.h_offset = 0.0
			_camera.v_offset = 0.0


# Ставит камеру по текущей дистанции зума: чем ближе, тем ниже наклон и выше точка
# фокуса (взгляд на уровне плеч), чем дальше — тем выше тактический вид сверху.
# Тряска (h_offset/v_offset) накатывается отдельно в _process и с этим не конфликтует.
func _update_camera_transform() -> void:
	if _camera == null:
		return
	var z_t: float = clampf((_current_zoom - zoom_min) / maxf(zoom_max - zoom_min, 0.01), 0.0, 1.0)
	# Плавная кривая: вблизи угол быстрее уходит в горизонтальный «коридорный» ракурс.
	var pitch_t: float = pow(z_t, 0.72)
	var pitch_rad: float = deg_to_rad(lerpf(zoom_pitch_close_deg, zoom_pitch_far_deg, pitch_t))
	var focus_y: float = lerpf(cam_look_height_close, cam_look_height_far, pitch_t)

	var horiz: float = cos(pitch_rad) * _current_zoom
	var vert: float = sin(pitch_rad) * _current_zoom
	_camera.position = Vector3(0.0, focus_y + vert, horiz)
	_camera.rotation = Vector3(-pitch_rad, 0.0, 0.0)


# Внешний импульс тряски (взрыв динамита): trauma копится до 1.2, затухает за duration.
func add_camera_shake(intensity: float, duration: float = 0.45) -> void:
	_cam_shake_trauma = clampf(maxf(_cam_shake_trauma, intensity), 0.0, 1.2)
	_cam_shake_decay = maxf(0.8, 1.0 / maxf(duration, 0.1))

func _physics_process(delta: float) -> void:
	if is_dead:
		_step_progress = 0.5
		velocity.x = 0.0
		velocity.z = 0.0
		if not is_on_floor():
			velocity.y -= gravity_force * delta
		move_and_slide()
		return
	var liq: Dictionary = world_manager.peek_liquid_at(global_position) if world_manager else {}
	var l_type: int = liq.get("type", 0)
	var l_lvl: float = liq.get("level", 0.0)
	var ground_water: bool = l_type == ChunkData.LiquidType.WATER and l_lvl > 0.12
	if is_on_floor():
		_jump_throw_active = false
	if not is_on_floor():
		velocity.y -= gravity_force * delta
	elif not is_inventory_open and Input.is_action_just_pressed("move_jump"):
		var stamina_ratio: float = 1.0
		if survival != null:
			stamina_ratio = clampf(survival.stamina / maxf(survival.max_stamina, 1.0), 0.0, 1.0)
		var stamina_mult: float = lerpf(_jump_min_stamina_mult, 1.0, stamina_ratio)
		var weight_t: float = inverse_lerp(_jump_weight_start, _jump_weight_min, _weight_ratio())
		var weight_mult: float = lerpf(1.0, _jump_min_weight_mult, clampf(weight_t, 0.0, 1.0))
		velocity.y = jump_velocity * stamina_mult * weight_mult
		if survival != null:
			survival.consume_stamina(_jump_stamina_cost)
		_jump_throw_active = true
	velocity.y = clampf(velocity.y, -40.0, jump_velocity)
	var input_dir: Vector2 = Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	var touching_liquid: bool = false
	if world_manager != null and l_lvl > 0.12:
		var liquid_surface: float = world_manager.get_liquid_surface_height(global_position, l_type, l_lvl)
		touching_liquid = global_position.y - _get_half_height() <= liquid_surface + 0.03
	var in_water: bool = ground_water and touching_liquid
	var sprint_intent: bool = not is_inventory_open and Input.is_action_pressed("move_sprint") \
		and input_dir.length_squared() > 0.01 and _action_timer <= 0.0 and not in_water

	var oxygen_starved: bool = survival != null and survival.can_use_coagulant()
	if oxygen_starved:
		sprint_intent = false

	# Скрытность на Ctrl: спринт выводит из приседа, в воздухе присед не активен.
	var sneak_pressed: bool = not is_inventory_open and not build_mode_active \
		and Input.is_action_pressed("move_sneak")
	is_sneaking = sneak_pressed and not sprint_intent and is_on_floor()

	var horiz_speed: float = Vector2(velocity.x, velocity.z).length()
	var weight_ratio: float = _weight_ratio()
	if survival:
		survival.set_external_factors(weight_ratio, horiz_speed > 0.2, sprint_intent)
		if in_water:
			survival.is_sprinting = false

	var is_sprinting: bool = survival.is_sprinting if survival else sprint_intent

	var db: Variant = _db()
	var mov_cfg: Dictionary = db.get_rpg_section("movement") if db != null else {}
	var surv_cfg: Dictionary = db.get_rpg_section("survival") if db != null else {}

	var effective_speed: float = move_speed
	if survival:
		effective_speed *= survival.get_speed_multiplier(weight_ratio)
		if is_sprinting:
			effective_speed *= survival.suit_module("legs_soft", "sprint", 1.0)
	elif sprint_intent:
		effective_speed *= sprint_multiplier
	if oxygen_starved:
		effective_speed *= 0.70
	if _action_timer > 0.0:
		effective_speed *= float(mov_cfg.get("patch_walk_speed_mult", 0.78))
	if is_sneaking:
		# Тяжёлый скафандр: тихий шаг вдвое медленнее, стамину не тратит.
		effective_speed *= _sneak_speed_mult

	_liquid_type = 0
	var current := Vector3.ZERO
	if world_manager:
		if in_water:
			_liquid_type = ChunkData.LiquidType.WATER
			var water_current: Vector3 = world_manager.water_current_at(global_position)
			current = water_current * float(mov_cfg.get("water_current_speed", 5.5))
			if survival and survival.breaches > 0:
				effective_speed *= float(mov_cfg.get("water_breach_speed_mult", 0.52))
			else:
				effective_speed *= float(mov_cfg.get("water_no_breach_speed_mult", 0.70))
		elif touching_liquid and l_type != ChunkData.LiquidType.WATER:
			_liquid_type = l_type
			if l_type == ChunkData.LiquidType.LAVA:
				effective_speed *= float(mov_cfg.get("lava_walk_speed_mult", 0.60))
				_lava_damage_timer -= delta
				if _lava_damage_timer <= 0.0:
					_lava_damage_timer = float(surv_cfg.get("lava_tick_interval", 0.45))
					var l_dmg: float = float(surv_cfg.get("lava_integrity_damage", 9.0))
					var l_br: float = float(surv_cfg.get("lava_breach_chance", 0.35))
					if survival:
						var thermal_mult := (1.0 - survival.suit_bonus("thermal")) * survival.suit_module("legs_thermal", "lava", 1.0)
						survival.take_suit_hit(l_dmg * survival.lava_damage_mult, survival.roll_breach(l_br), thermal_mult)
					if Time.get_ticks_msec() - _last_warning_time > 1400:
						status_message.emit("ОПАСНОСТЬ: Лава плавит костюм!", 1.5)
						_last_warning_time = Time.get_ticks_msec()
		else:
			_lava_damage_timer = 0.0

	# Keyboard rotation also precedes the camera-relative movement and aim calculation.
	var key_rot: float = Input.get_axis("cam_rotate_left", "cam_rotate_right")
	if abs(key_rot) > 0.01:
		_camera_pivot.rotate_y(-key_rot * cam_rotate_speed * delta)
	var cam_basis: Basis = _camera_pivot.global_transform.basis
	var forward: Vector3 = -cam_basis.z
	var right: Vector3 = cam_basis.x
	var direction: Vector3 = (forward * (-input_dir.y) + right * input_dir.x).normalized()

	var enc: Dictionary = stats.get_encumbrance_info(inventory.get_total_weight()) if (stats and inventory) else {}
	var enc_tier: int = int(enc.get("tier", 0))

	var wall_n: Vector3 = get_wall_normal() if is_on_wall() else Vector3.ZERO
	if _knockback.length_squared() < 0.001 and _water_drift.is_zero_approx():
		_loco_vel = Vector3(velocity.x, 0.0, velocity.z)
	_loco_vel = locomotion.compute_horizontal_velocity(
		_loco_vel, direction, effective_speed, enc_tier, _liquid_type, delta, is_sneaking, wall_n, stats != null and stats.frame_active())

	# Если упёрлись в стену и есть ввод — гарантируем плавное скольжение вдоль плоскости стены
	if is_on_wall() and direction.length_squared() > 0.01:
		var wn := Vector3(wall_n.x, 0.0, wall_n.z)
		if wn.length_squared() > 0.0001:
			wn = wn.normalized()
			var slide_dir: Vector3 = direction.slide(wn)
			if slide_dir.length_squared() > 0.001:
				slide_dir = slide_dir.normalized()
				var target_slide_vel: Vector3 = slide_dir * _loco_vel.length()
				if _loco_vel.length() < target_slide_vel.length() * 0.8:
					_loco_vel = _loco_vel.move_toward(target_slide_vel, effective_speed * 8.0 * delta)

	_water_drift = _water_drift.move_toward(current, float(mov_cfg.get("water_current_response", 24.0)) * delta)
	velocity.x = _loco_vel.x + _knockback.x + _water_drift.x
	velocity.z = _loco_vel.z + _knockback.z + _water_drift.z
	move_and_slide()
	_knockback = _knockback.move_toward(Vector3.ZERO, 14.0 * delta)
	var anim_vel: Vector3 = get_real_velocity()
	if in_water:
		world_manager.record_water_wake(global_position, Vector2(anim_vel.x, anim_vel.z))

	_update_footsteps(delta, not input_dir.is_zero_approx(), is_sprinting)

	var slot_changed: bool = false
	if not is_inventory_open:
		for i in range(InventoryComponent.HOTBAR_SIZE):
			if Input.is_action_just_pressed("hotbar_" + str(i + 1)):
				if inventory:
					inventory.select_slot(i)
					slot_changed = true
	if slot_changed and _action_timer > 0.0 and bool(_action_data.get("from_hotbar", false)):
		_cancel_timed_action("Действие прервано!")

	_tick_echolocator(delta)
	_tick_filter_change(delta)
	flashlight.tick(delta, is_flashlight_on, survival, progression, _battery_mult())
	if _model_rig != null:
		_model_rig.sync_headlamp(flashlight.main, flashlight.base_energy)

	_update_world_hover()
	var target_point: Vector3 = _get_target_point()
	if is_patching_teammate() and is_instance_valid(_action_data.get("target")):
		target_point = _action_data.target.global_position
	if target_point != Vector3.ZERO:
		_rotate_visuals_toward(target_point, delta)

	var hovering_interactable: bool = _hovered_world_target != null and is_instance_valid(_hovered_world_target)
	var pointer_over_ui: bool = get_viewport().gui_get_hovered_control() != null
	var can_use_world_lmb: bool = not is_inventory_open and not build_mode_active and not pointer_over_ui \
		and not hovering_interactable and _action_timer <= 0.0

	var lmb_pressed: bool = can_use_world_lmb and Input.is_action_just_pressed("action_dig")
	if lmb_pressed and inventory and survival and not _is_flare_selected():
		_use_selected_item()

	var is_digging: bool = can_use_world_lmb and Input.is_action_pressed("action_dig") \
		and world_manager != null and inventory \
		and inventory.get_selected_slot().get("item") \
		and inventory.get_selected_slot().item.item_type == 0
	var is_slagging: bool = not is_inventory_open and not build_mode_active and not pointer_over_ui and Input.is_action_pressed("action_slag") \
		and world_manager != null and inventory \
		and inventory.slag_canister_slot.get("item") != null
	if is_slagging:
		if NetUtil.is_offline():
			is_slagging = inventory.consume_slag(delta * slag_dump_speed)
		else:
			is_slagging = inventory.get_slag_fill().x >= delta * slag_dump_speed

	var was_digging: bool = _disin_active
	if is_digging:
		_dig_particles.emitting = false
		if NetUtil.is_offline():
			var drill_eff: float = InventoryComponent.get_efficiency_mult(inventory.get_selected_slot())
			var drill_wear_bat_mult: float = 1.0 / maxf(drill_eff, 0.55)
			if survival and not survival.consume_battery(_dig_battery_per_sec * _battery_mult() * _drill_battery_mult() * drill_wear_bat_mult * delta):
				if _last_warning_time + 2000 < Time.get_ticks_msec():
					status_message.emit("Батарея разряжена! Используй аккумулятор", 2.0)
					_last_warning_time = Time.get_ticks_msec()
				_dig_particles.emitting = false
				world_manager.flush_brush_queue()
			else:
				var dig_target: Vector3 = _get_dig_target()
				var can_rock: bool = inventory.can_mine_rock()
				var can_ore: bool = inventory.can_mine_ore()
				var has_ore: bool = inventory.ore_canister_slot.get("item") != null
				var has_slag: bool = inventory.slag_canister_slot.get("item") != null
				# Бур блокируется целиком, только если недоступны ОБА контейнера.
				if not can_rock and not can_ore:
					if Time.get_ticks_msec() - _last_warning_time > DIG_WARN_THROTTLE_MS:
						status_message.emit(_disintegrator_blocked_text(has_ore, has_slag), 2.0)
						_last_warning_time = Time.get_ticks_msec()
					_dig_particles.emitting = false
					world_manager.flush_brush_queue()
				else:
					var dig_power: float = -dig_strength * drill_eff * delta
					if survival:
						dig_power *= survival.get_dig_multiplier() * _drill_speed_mult()
					world_manager.queue_brush(dig_target, dig_radius, dig_power, -1, can_rock, can_ore)
					var batch_results: Array[Dictionary] = world_manager.flush_brush_queue()
					var rock_units: float = 0.0
					var ore_d: Dictionary = {}
					var blocked_ore: bool = false
					var blocked_rock: bool = false
					for res: Dictionary in batch_results:
						rock_units += float(res.get("rock_removed", 0))
						var res_ore: Dictionary = res.get("ore_collected", {})
						for k in res_ore:
							ore_d[k] = ore_d.get(k, 0.0) + float(res_ore[k])
						if bool(res.get("blocked_ore", false)):
							blocked_ore = true
						if bool(res.get("blocked_rock", false)):
							blocked_rock = true
	
					inventory.damage_item_durability("hotbar", inventory.selected_index, 0.275 * delta)
					var rock_amt: float = rock_units * slag_fill_mult if can_rock else 0.0
					if not can_ore:
						ore_d.clear()
					_award_dig_xp(rock_units, ore_d)
					if rock_amt > 0.0:
						inventory.add_slag(rock_amt)
					if not ore_d.is_empty():
						for k in ore_d:
							inventory.add_ore(k, ore_d[k] * _ore_intake_rate)
					if not ore_d.is_empty() and SoundManager.instance != null:
						SoundManager.instance.play_2d("ore_ping", -16.0, 0.10, 260)
					# Бур гудит на весь тоннель: непрерывный шум (троттлится в NoiseBus).
					if world_manager != null:
						var drill_noise: String = "drill_ore" if not ore_d.is_empty() else "drill_rock"
						if rock_units <= 0.0 and ore_d.is_empty():
							drill_noise = "drill_idle"
						NoiseBus.emit_continuous("player_drill", dig_target, drill_noise, 1.0)
					# Подсказка — только когда бур реально упёрся в заблокированный
					# материал. На стыке породы и жилы что-то одно копается — молчим.
					if rock_units <= 0.0 and ore_d.is_empty() \
							and (blocked_ore or blocked_rock) \
							and Time.get_ticks_msec() - _last_warning_time > DIG_WARN_THROTTLE_MS:
						status_message.emit(_disintegrator_blocked_text(
							has_ore, has_slag, blocked_ore, blocked_rock), 2.0)
						_last_warning_time = Time.get_ticks_msec()
					if rock_units > 0.0 or ore_d.size() > 0:
						if not ore_d.is_empty():
							_disin_is_ore = true
							_disin_color = _dig_chunk_color(ore_d)
						elif rock_units > 0.0:
							_disin_is_ore = false
							_disin_color = _dig_chunk_color({})
					_disin_active = rock_units > 0.0 or not ore_d.is_empty()
					_disin_pos = dig_target
	
		else:
			_tick_network_drill(delta)
	elif is_slagging:
		var slag_target: Vector3 = _get_dig_target()
		var h_dist: float = Vector2(
			slag_target.x - global_position.x,
			slag_target.z - global_position.z).length()
		if h_dist >= slag_min_distance:
			if NetUtil.is_offline():
				world_manager.apply_brush(slag_target, slag_radius, slag_strength * delta, ChunkData.MaterialType.SLAG)
				_dig_particles.global_position = Vector3(slag_target.x, 0.7, slag_target.z)
				_dig_particles.emitting = true
			else:
				_tick_network_slag(delta, slag_target)
	else:
		if was_digging and world_manager != null:
			world_manager.flush_brush_queue()
		_dig_particles.emitting = false

	_laser_cd = maxf(_laser_cd - delta, 0.0)
	if not is_inventory_open and _is_laser_selected():
		if can_use_world_lmb and Input.is_action_pressed("action_dig"):
			_try_fire_laser()
		if Input.is_action_just_pressed("weapon_reload"):
			_reload_laser()

	if not is_inventory_open and _is_flamethrower_selected():
		if can_use_world_lmb and Input.is_action_pressed("action_dig"):
			_tick_flamethrower(delta)
		else:
			_set_flame_active(false)
		if Input.is_action_just_pressed("weapon_reload"):
			_reload_flamethrower()
	elif _flame_particles != null and _flame_particles.emitting:
		_set_flame_active(false)

	# ── Кирка-топорик: кулдаун взмаха, гашение частиц и сам удар ──
	_melee_cd = maxf(_melee_cd - delta, 0.0)
	if _pickaxe_particles_timer > 0.0:
		_pickaxe_particles_timer -= delta
		if _pickaxe_particles_timer <= 0.0 and not is_digging and not is_slagging:
			_dig_particles.emitting = false

	if not is_inventory_open and _is_pickaxe_selected():
		if can_use_world_lmb and Input.is_action_pressed("action_dig"):
			_try_swing_pickaxe()

	# ══ Тикаем таймер применения предмета ══
	_tick_timed_action(delta)

	_tick_held_flare(delta)
	_sync_held_item_visual()
	if _model_rig:
		var action_progress_ratio := 1.0 - _action_timer / _action_duration if _action_duration > 0.0 else 0.0
		_model_rig.set_action_anim(_action_anim, action_progress_ratio)
		if _model_rig is PlayerModelRigGLB and inventory != null:
			var hand: String = inventory.get_selected_target().get("container", "")
			if _action_anim == PlayerModelRig.ActionAnim.INJECT:
				hand = _action_data["container"]
			(_model_rig as PlayerModelRigGLB).set_left_hand(hand == "hand_left")
		_model_rig.set_equipped_tool(_resolve_equipped_tool())
		_model_rig.set_pistol_battery_visible(has_selected_pistol_battery())
		if _model_rig is PlayerModelRigGLB:
			(_model_rig as PlayerModelRigGLB).oxygen_starved = oxygen_starved
		_model_rig.update_animation_v2(
			delta,
			anim_vel,
			-_visuals.global_transform.basis.z,
			is_sprinting,
			is_on_floor(),
			velocity.y,
			is_digging,
			_flame_particles != null and _flame_particles.emitting,
			is_sneaking,
			(survival.is_exhausted or oxygen_starved) if survival else false
		)

	if _disintegrator_vfx:
		var nozzle: Vector3 = _model_rig.get_drill_nozzle_world_pos() if _model_rig else Vector3.ZERO
		if _disin_active and _model_rig:
			var target := Vector3(_disin_pos.x, nozzle.y, _disin_pos.z)
			var suction_direction: Vector3 = (target - nozzle).normalized()
			var ray := PhysicsRayQueryParameters3D.create(nozzle, target + suction_direction * dig_radius, 1)
			var hit: Dictionary = get_world_3d().direct_space_state.intersect_ray(ray)
			if not hit.is_empty():
				target = hit["position"]
			_disintegrator_vfx.set_suction_state(true, nozzle, target, _disin_color, _disin_is_ore)
		else:
			_disintegrator_vfx.set_suction_state(false, nozzle)
	_disin_active = false

	if _model_rig and inventory:
		var ore_fill: Vector2 = inventory.get_ore_fill()
		var slag_fill: Vector2 = inventory.get_slag_fill()
		_model_rig.set_back_containers(
			inventory.ore_canister_slot.get("item") != null,
			ore_fill.x / maxf(ore_fill.y, 1.0),
			inventory.slag_canister_slot.get("item") != null,
			slag_fill.x / maxf(slag_fill.y, 1.0),
			inventory.backpack_equip_slot.get("item") != null
		)
	if _model_rig:
		var has_power: bool = inventory != null and inventory.get_battery_fill().x > 0.0
		_model_rig.set_suit_powered(has_power)
		var glb_rig := _model_rig as PlayerModelRigGLB
		if glb_rig != null:
			glb_rig.set_local_suit_fill_enabled(world_manager != null and has_power and not is_dead)
			var suit_damage: float = 0.0
			if survival != null:
				suit_damage = maxf(1.0 - survival.integrity / maxf(survival.max_integrity, 1.0),
					minf(0.51, float(survival.breaches) * 0.17))
			glb_rig.update_local_suit_wear(delta, world_manager != null, ground_water and is_on_floor(), suit_damage)

	_update_contact_shadow()

	if SoundManager.instance != null:
		SoundManager.instance.set_loop_active("drill", is_digging, 1.0)
		SoundManager.instance.set_loop_active("flamer", _flame_particles != null and _flame_particles.emitting, 1.0)
	_sync_network_tool_loop("drill", is_digging)
	_sync_network_tool_loop("flamer", _flame_particles != null and _flame_particles.emitting)
	_tick_network_tool_loop_refresh(delta)


func _setup_player_shadow_layers(node: Node) -> void:
	if node == null:
		return
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		mi.layers = 2
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	for ch in node.get_children():
		_setup_player_shadow_layers(ch)


func _create_contact_shadow() -> void:
	var grad := Gradient.new()
	grad.offsets = PackedFloat32Array([0.0, 0.45, 1.0])
	grad.colors = PackedColorArray([
		Color(0.0, 0.0, 0.0, 0.78),
		Color(0.0, 0.0, 0.0, 0.36),
		Color(0.0, 0.0, 0.0, 0.0),
	])
	var tex := GradientTexture2D.new()
	tex.gradient = grad
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(1.0, 0.5)
	tex.width = 64
	tex.height = 64

	_contact_shadow = Decal.new()
	_contact_shadow.name = "ContactShadow"
	_contact_shadow.texture_albedo = tex
	_contact_shadow.size = Vector3(1.15, 1.4, 1.15)
	# Проецируется только на пол/окружение (слой 1), не на ботинки (слой 2).
	_contact_shadow.cull_mask = 1
	# Градиент затемняет альбедо пола как множитель: alpha 0.78 в центре, 0 по краю,
	# а не подменяет цвет пола чёрным пятном.
	_contact_shadow.albedo_mix = 0.78
	_contact_shadow.upper_fade = 0.35
	_contact_shadow.lower_fade = 0.45
	_contact_shadow.position = Vector3(0.0, -_get_half_height(), 0.0)
	add_child(_contact_shadow)


# Контактная тень: на земле — плотное пятно под пятками, в прыжке расплывается
# и бледнеет, поэтому отрыв от рельефа читается по объёму, а не по «плаванию».
func _update_contact_shadow() -> void:
	if _contact_shadow == null:
		return
	var floor_y: float = global_position.y - _get_half_height()
	if world_manager != null and world_manager.has_method("get_floor_height_at"):
		floor_y = float(world_manager.call("get_floor_height_at", global_position))
	var air_h: float = maxf(0.0, (global_position.y - _get_half_height()) - floor_y)
	var t: float = clampf(air_h / 1.4, 0.0, 1.0)
	# Даже в прыжке альбедо остается затемнением (<= 1.0), а не подменой цвета.
	_contact_shadow.albedo_mix = lerpf(1.0, 0.45, t)
	var s: float = lerpf(1.15, 1.55, t)
	_contact_shadow.size = Vector3(s, 1.4 + air_h, s)
	_contact_shadow.position.y = -_get_half_height() - air_h * 0.5


func _play_battery_click() -> void:
	if SoundManager.instance != null:
		SoundManager.instance.play_2d("battery_click_sequence", -3.0, 0.04, 150)


func _update_footsteps(delta: float, has_move_input: bool, sprinting: bool) -> void:
	var motion: Vector3 = get_position_delta()
	var distance: float = Vector2(motion.x, motion.z).length()
	if not is_on_floor() or not has_move_input or distance < 0.15 * delta:
		_step_progress = 0.5
		return
	var sneaking: bool = is_sneaking and not sprinting
	var step_distance: float = _sprint_step_distance if sprinting else _walk_step_distance
	if sneaking:
		step_distance = _sneak_step_distance
	_step_progress += distance / step_distance
	if _step_progress < 1.0:
		return
	_step_progress = fposmod(_step_progress, 1.0)
	var surf: GroundSurface.SurfaceType = GroundSurface.detect_surface(global_position, world_manager)
	if world_manager != null and surf == GroundSurface.SurfaceType.WATER:
		world_manager.emit_water_impact(global_position, 0.40 if is_sneaking else 0.65)
	if world_manager != null and surf == GroundSurface.SurfaceType.DIRT_DUST and (sprinting or not is_sneaking):
		world_manager.emit_step_dust(global_position, 6 if sprinting else 3)
		var glb_rig := _model_rig as PlayerModelRigGLB
		if glb_rig != null:
			glb_rig.add_suit_step_dirt(sprinting)
	# Крадучись — шаг приглушён и в 3 раза тише по шине слуха.
	var step_db: float = STEP_VOLUME_DB
	if sneaking:
		step_db += _sneak_footstep_db
	var step_sound_id: String = GroundSurface.get_step_sound_id(surf)
	if SoundManager.instance != null:
		SoundManager.instance.play_3d(
			step_sound_id, global_position, step_db, 0.08, 120, world_manager != null)
	if NetUtil.is_client():
		Net.request_sound_event(global_position, step_sound_id, sneaking)
	elif NetUtil.is_authority() and not NetUtil.is_offline():
		Net.broadcast_sound_event(global_position, step_sound_id, 0, sneaking)
	# Радиус слуха врагов зависит от покрытия и режима движения.
	if world_manager != null:
		var noise_id: String = "step_walk"
		if sprinting:
			noise_id = "step_sprint"
		elif sneaking:
			noise_id = "step_sneak"
		NoiseBus.emit_surface_noise(
			global_position,
			noise_id,
			int(surf),
			_encumbrance_tier(),
			self,
			(survival.suit_module("legs_soft", "noise", 1.0) * survival.suit_module("back_harness", "noise", 1.0)) if survival else 1.0
		)


func _encumbrance_tier() -> int:
	if stats == null or inventory == null:
		return 0
	var enc: Dictionary = stats.get_encumbrance_info(inventory.get_total_weight())
	return int(enc.get("tier", 0))


func _get_target_point() -> Vector3:
	var space: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
	var mouse_pos: Vector2 = get_viewport().get_mouse_position()
	var from: Vector3 = _camera.project_ray_origin(mouse_pos)
	var dir: Vector3 = _camera.project_ray_normal(mouse_pos)
	var to: Vector3 = from + dir * 200.0

	var query := PhysicsRayQueryParameters3D.create(from, to)
	query.collision_mask = 2
	var result: Dictionary = space.intersect_ray(query)
	if result:
		_aim_world_pos = result.position
		return result.position

	if dir.y >= -1e-8:
		var cam_dir: Vector3 = -_camera.global_transform.basis.z
		cam_dir.y = 0.0
		_aim_world_pos = global_position + cam_dir.normalized() * dig_range
		return _aim_world_pos
	# Фолбэк: горизонтальная плоскость на высоте ступней игрока, а не y = 0 —
	# на неровном полу курсор не уезжает вглубь склона.
	var plane := Plane(Vector3.UP, global_position.y)
	var hit: Variant = plane.intersects_ray(from, dir)
	if hit != null:
		_aim_world_pos = hit as Vector3
		return _aim_world_pos
	_aim_world_pos = from + dir * 100.0
	return _aim_world_pos


func _update_world_hover() -> void:
	if _camera == null:
		return
	if get_viewport().gui_get_hovered_control() != null:
		if _hovered_world_target != null:
			_release_hover_highlight()
			_hovered_world_target = null
			_hovered_in_range = false
			world_hover_changed.emit(null, false)
		return

	var mpos: Vector2 = get_viewport().get_mouse_position()
	var from: Vector3 = _camera.project_ray_origin(mpos)
	var to: Vector3 = from + _camera.project_ray_normal(mpos) * 60.0

	var query := PhysicsRayQueryParameters3D.create(from, to, 8)
	var hit: Dictionary = get_world_3d().direct_space_state.intersect_ray(query)

	var found: Node = null
	var in_range: bool = false
	if not hit.is_empty():
		var col: Object = hit["collider"]
		if col is Node and (
			col.is_in_group("lootable_corpses")
			or col.is_in_group("world_pickups")
			or col.is_in_group("base_stations")
		):
			found = col as Node
			var dist: float = global_position.distance_to((found as Node3D).global_position)
			var max_dist: float = interact_distance
			if "interact_range" in found:
				max_dist = maxf(max_dist, float(found.interact_range))
			in_range = dist <= max_dist

	if found != _hovered_world_target:
		if _hovered_world_target != null and is_instance_valid(_hovered_world_target) and _hovered_world_target.has_method("set_hover_state"):
			_hovered_world_target.call("set_hover_state", false, false)
		if found != null and found.has_method("set_hover_state"):
			found.call("set_hover_state", true, in_range)
	elif found != null and in_range != _hovered_in_range and found.has_method("set_hover_state"):
		# Радиус стал доступен/недоступен, пока курсор стоит на том же предмете.
		found.call("set_hover_state", true, in_range)

	_hovered_world_target = found
	_hovered_in_range = in_range
	world_hover_changed.emit(found, in_range)


# Гасим контур на предмете, с которого увели курсор (окно UI перекрыло мир).
func _release_hover_highlight() -> void:
	if _hovered_world_target != null and is_instance_valid(_hovered_world_target) and _hovered_world_target.has_method("set_hover_state"):
		_hovered_world_target.call("set_hover_state", false, false)


func _get_dig_target() -> Vector3:
	var forward_dir: Vector3 = -_visuals.global_transform.basis.z
	var pos: Vector3 = global_position + forward_dir * dig_range
	pos.y = 0.0
	return pos


func _rotate_visuals_toward(target: Vector3, delta: float) -> void:
	var dir: Vector3 = target - _visuals.global_position
	dir.y = 0.0
	if dir.length_squared() < 0.01:
		return
	dir = dir.normalized()
	var target_angle: float = atan2(-dir.x, -dir.z)
	_visuals.global_rotation.y = lerp_angle(
		_visuals.global_rotation.y,
		target_angle,
		visuals_turn_speed * delta
	)


func drop_selected_item() -> void:
	if _model_rig != null and not _model_rig.is_held_item_clear():
		status_message.emit("Предмет упирается в стену", 1.2)
		return
	if inventory == null or world_manager == null:
		return

	var target: Dictionary = inventory.get_selected_target()
	var tc: String = str(target.get("container", ""))
	var ti: int = int(target.get("index", -1))
	if tc.is_empty() or ti < 0:
		return

	var slot: Dictionary = inventory.get_slot(tc, ti)
	var item: ItemData = slot.get("item") as ItemData
	if item == null or not item.can_drop or int(slot.get("count", 0)) <= 0:
		return

	var slot_meta: Dictionary = (slot.get("meta", {}) as Dictionary).duplicate(true)

	var spawn_pos: Vector3 = _item_release_position()
	if not _has_item_release_clearance(spawn_pos):
		status_message.emit("Недостаточно места для броска", 1.2)
		return

	if item.item_type == ItemData.ItemType.FLARE:
		var is_spent: bool = bool(slot_meta.get("spent", false)) or bool(slot_meta.get("burned", false))
		if slot_meta.has("burn_left") and float(slot_meta.get("burn_left", 0.0)) <= 0.0:
			is_spent = true
		if is_spent:
			status_message.emit("Перегоревший файер нельзя сбросить", 1.2)
			return

		var lit_here: bool = _flare_lit and tc == _flare_container and ti == _flare_index and _flare_time_left > 0.0
		if lit_here:
			var left: float = _flare_time_left
			var flare_vel: Vector3 = _compute_throw_velocity(spawn_pos, 1.2, _flare_throw_weight)
			if inventory.consume_from_slot(tc, ti, 1):
				_clear_held_flare()
				if _model_rig:
					_model_rig.play_throw_swing()
				world_manager.spawn_flare(spawn_pos, flare_vel, left)
				if SoundManager.instance != null:
					SoundManager.instance.play_3d("flare_ignite", spawn_pos, -4.0)
			return

		var clean_meta: Dictionary = slot_meta.duplicate(true)
		clean_meta.erase("lit")
		clean_meta.erase("burn_left")
		clean_meta.erase("spent")
		clean_meta.erase("burned")
		var pickup_vel: Vector3 = _compute_throw_velocity(spawn_pos, 2.0, _get_throw_item_weight(item, 1, clean_meta))
		if inventory.consume_from_slot(tc, ti, 1):
			if _model_rig:
				_model_rig.play_throw_swing()
			world_manager.spawn_pickup(item, 1, spawn_pos, pickup_vel, clean_meta)
		return

	var drop_vel: Vector3 = _compute_throw_velocity(spawn_pos, 2.0, _get_throw_item_weight(item, 1, slot_meta))
	if inventory.consume_from_slot(tc, ti, 1):
		if _model_rig:
			_model_rig.play_throw_swing()
		world_manager.spawn_pickup(item, 1, spawn_pos, drop_vel, slot_meta)


func _item_release_position() -> Vector3:
	var forward: Vector3 = -_visuals.global_transform.basis.z
	forward.y = 0.0
	if forward.length_squared() < 0.0001:
		forward = Vector3.FORWARD
	return ThrowPlacement.shoulder_release(self, forward, _get_half_height())


func _has_item_release_clearance(position: Vector3) -> bool:
	var direction: Vector3 = _aim_world_pos - position
	if Vector2(direction.x, direction.z).length_squared() < 0.0001:
		direction = -_visuals.global_transform.basis.z
	return ThrowPlacement.has_release_clearance(self, position, global_position, direction)


func _drop_flare(burn_left: float = -1.0) -> void:
	if not world_manager: return
	var spawn_pos: Vector3 = _item_release_position()
	var vel: Vector3 = _compute_throw_velocity(spawn_pos, 1.2, _flare_throw_weight)
	world_manager.spawn_flare(spawn_pos, vel, burn_left)
	if _model_rig: _model_rig.play_throw_swing()
	if SoundManager.instance != null:
		SoundManager.instance.play_3d("flare_ignite", spawn_pos, -4.0)


func _get_half_height() -> float:
	var cs := get_node_or_null("CollisionShape3D") as CollisionShape3D
	if cs and cs.shape is CapsuleShape3D:
		return (cs.shape as CapsuleShape3D).height * 0.5
	return 0.8


func _is_laser_selected() -> bool:
	if not inventory: return false
	var slot = inventory.get_selected_slot()
	var it = slot.get("item")
	return it != null and it.item_type == ItemData.ItemType.LASER_PISTOL


func has_selected_pistol_battery() -> bool:
	if not _is_laser_selected():
		return false
	return InventoryComponent.has_weapon_battery(inventory.get_selected_slot())


func _try_fire_laser() -> void:
	if _laser_cd > 0.0 or _action_timer > 0.0: return
	if not inventory or not world_manager: return

	var t: Dictionary = inventory.get_selected_target()
	var tc: String = str(t.get("container", ""))
	var ti: int = int(t.get("index", -1))
	if tc.is_empty() or ti < 0: return

	var pistol_eff: float = InventoryComponent.get_efficiency_mult(inventory.get_slot(tc, ti))
	if not inventory.drain_pistol_shot_ref(tc, ti, laser_cost_percent * _battery_mult()):
		_laser_cd = 0.4
		if Time.get_ticks_msec() - _last_warning_time > 1200:
			status_message.emit("Аккумулятор пистолета пуст! (R — перезарядка)", 1.5)
			_last_warning_time = Time.get_ticks_msec()
		return

	var cd_mult: float = 1.0 + (1.0 - pistol_eff) * 0.70  # до +35% к задержке выстрела
	_laser_cd = laser_cooldown * cd_mult

	var feet_y: float = global_position.y - _get_half_height()
	var combat_y: float = feet_y + laser_combat_height

	var muzzle: Vector3 = Vector3(global_position.x, combat_y, global_position.z)
	if _model_rig:
		muzzle = _model_rig.get_pistol_muzzle_world_pos()
		_model_rig.play_pistol_recoil()

	var shot_dir: Vector3 = Vector3.ZERO
	var target_node: Node3D = _get_aimed_enemy_target()

	if target_node != null:
		var aim_pos: Vector3 = target_node.global_position
		if target_node.is_in_group("enemies") and "center_offset" in target_node:
			aim_pos.y = target_node.global_position.y + float(target_node.center_offset)
		else:
			aim_pos.y += 0.35

		var to_enemy: Vector3 = aim_pos - muzzle
		if to_enemy.length_squared() > 0.001:
			shot_dir = to_enemy.normalized()
	else:
		# Высота цели — от рельефа под курсором, а не от ног игрока: иначе на
		# склоне луч уходил вниз, под пол.
		var aim_y: float = _aim_world_pos.y + laser_combat_height
		var aim_target := Vector3(_aim_world_pos.x, aim_y, _aim_world_pos.z)
		var to_aim: Vector3 = aim_target - muzzle
		if to_aim.length_squared() > 0.01:
			shot_dir = to_aim.normalized()
		else:
			var flat_dir := Vector3(-_visuals.global_transform.basis.z.x, 0.0, -_visuals.global_transform.basis.z.z)
			shot_dir = flat_dir.normalized()

	var bolt := LaserBolt.new()
	bolt.damage = _laser_damage * pistol_eff
	bolt.damage_enabled = not NetUtil.is_client()
	var is_crit: bool = stats != null and stats.roll_crit()
	if is_crit:
		bolt.damage *= stats.get_crit_damage_mult()
	bolt.is_crit = is_crit
	if NetUtil.is_client():
		bolt.network_target_hit.connect(_on_client_laser_target_hit.bind(shot_dir, muzzle, pistol_eff))
		Net.request_laser_shot(muzzle, shot_dir)
	elif NetUtil.is_authority() and not NetUtil.is_offline():
		Net.broadcast_laser_shot(muzzle, shot_dir)
	world_manager.add_child(bolt)
	bolt.launch(muzzle, muzzle, shot_dir)
	inventory.damage_item_durability(tc, ti, 0.5)
	if SoundManager.instance != null:
		SoundManager.instance.play_3d("laser_shot", muzzle, -11.0)
	if NetUtil.is_client():
		Net.request_sound_event(muzzle, "laser_shot")
	elif NetUtil.is_authority() and not NetUtil.is_offline():
		Net.broadcast_sound_event(muzzle, "laser_shot")
	NoiseBus.emit_noise(muzzle, "laser", 1.0, self)


func _on_client_laser_target_hit(net_id: int, direction: Vector3, origin: Vector3, efficiency: float) -> void:
	if not NetUtil.is_client() or net_id <= 0:
		return
	Net.request_enemy_combat("laser", {
		"direction": direction,
		"target_net_id": net_id,
		"origin": origin,
		"efficiency": efficiency,
	})


func _get_aimed_enemy_target() -> Node3D:
	if _hovered_world_target != null and is_instance_valid(_hovered_world_target):
		if _hovered_world_target is Node3D and not _hovered_world_target.is_in_group("lootable_corpses"):
			if _hovered_world_target.is_in_group("enemies") or _hovered_world_target is EnemyBase:
				return _hovered_world_target as Node3D

	if _camera == null:
		return null

	var mpos: Vector2 = get_viewport().get_mouse_position()
	var from: Vector3 = _camera.project_ray_origin(mpos)
	var to: Vector3 = from + _camera.project_ray_normal(mpos) * 120.0

	var query := PhysicsRayQueryParameters3D.create(from, to, 16)
	var hit: Dictionary = get_world_3d().direct_space_state.intersect_ray(query)
	if not hit.is_empty():
		var col: Object = hit["collider"]
		if col is Node3D and ((col as Node).is_in_group("enemies") or col is EnemyBase):
			var enemy_node := col as Node3D
			if "is_dead" in enemy_node and enemy_node.call("is_dead"):
				return null
			return enemy_node

	return null


func _reload_laser() -> void:
	if not inventory or _action_timer > 0.0:
		return
	var t: Dictionary = inventory.get_selected_target()
	var tc: String = str(t.get("container", ""))
	var ti: int = int(t.get("index", -1))
	if tc.is_empty() or ti < 0:
		return
	var it: ItemData = inventory.get_slot(tc, ti).get("item") as ItemData
	if it != null:
		_start_timed_action("reload_laser", 1.0, "Перезарядка лазера...", PlayerModelRig.ActionAnim.FIST_BUMP, tc, ti, it.id, true)


func _is_dynamite_selected() -> bool:
	if not inventory: return false
	var slot = inventory.get_selected_slot()
	var it = slot.get("item")
	return it != null and it.item_type == ItemData.ItemType.DYNAMITE


func _throw_dynamite(container_id: String = "", idx: int = -1) -> void:
	if not world_manager or not inventory: return
	var c_id: String = container_id
	var c_idx: int = idx
	if c_id.is_empty() or c_idx < 0:
		var t: Dictionary = inventory.get_selected_target()
		c_id = str(t.get("container", ""))
		c_idx = int(t.get("index", -1))
	if c_id.is_empty() or c_idx < 0: return
	var slot: Dictionary = inventory.get_slot(c_id, c_idx)
	if not slot.get("item"): return
	if NetUtil.is_client():
		if _network_dynamite_pending_id > 0:
			return
		var request_id: int = Net.request_enemy_combat("dynamite", {"aim_position": _aim_world_pos})
		if request_id > 0:
			_network_dynamite_pending_id = request_id
			_network_dynamite_container = c_id
			_network_dynamite_index = c_idx
		else:
			status_message.emit("Не удалось отправить запрос на бросок динамита", 1.5)
		return
	var dir: Vector3 = -_visuals.global_transform.basis.z
	dir.y = 0.0
	dir = dir.normalized()
	var spawn_pos: Vector3 = global_position + dir * 0.65 + Vector3(0.0, 0.45, 0.0)
	var vel: Vector3 = _compute_throw_velocity(spawn_pos, 1.0,
		_get_throw_item_weight(slot.get("item") as ItemData, 1, slot.get("meta", {}) as Dictionary))
	if inventory.consume_from_slot(c_id, c_idx, 1):
		world_manager.spawn_dynamite(spawn_pos, vel)
		if _model_rig: _model_rig.play_throw_swing()
		# DynamiteEntity owns the spatial fuse loop; avoid a thrower-only duplicate.
		status_message.emit("Динамит брошен!", 1.3)


func _is_pickaxe_selected() -> bool:
	if not inventory:
		return false
	var it: ItemData = inventory.get_selected_slot().get("item") as ItemData
	return it != null and it.item_type == ItemData.ItemType.MELEE_PICKAXE


func _try_swing_pickaxe() -> void:
	if _melee_cd > 0.0 or _action_timer > 0.0 or not inventory:
		return
	var slot: Dictionary = inventory.get_selected_slot()
	var it: ItemData = slot.get("item") as ItemData
	if it == null or it.item_type != ItemData.ItemType.MELEE_PICKAXE:
		return
	if not NetUtil.is_offline() and _network_brush_pending_id > 0:
		return

	var exhausted: bool = survival != null and survival.is_exhausted
	var network_brush_mode: bool = not NetUtil.is_offline()
	_melee_cd = _pickaxe_cooldown * (_pickaxe_exhausted_cd_mult if exhausted else 1.0)
	if survival != null and not network_brush_mode:
		survival.consume_stamina(_pickaxe_stamina_cost)
	if _model_rig:
		_model_rig.play_melee_swing()
	if SoundManager.instance != null:
		SoundManager.instance.play_3d("pickaxe_swing", global_position, -4.0, 0.08, 120)
	if NetUtil.is_client():
		Net.request_sound_event(global_position, "pickaxe_swing")
	elif NetUtil.is_authority() and not NetUtil.is_offline():
		Net.broadcast_sound_event(global_position, "pickaxe_swing")

	var forward: Vector3 = -_visuals.global_transform.basis.z
	forward.y = 0.0
	forward = forward.normalized() if forward.length_squared() > 0.001 else Vector3.FORWARD
	var cos_limit: float = cos(deg_to_rad(_pickaxe_arc_deg))

	var meta: Dictionary = slot.get("meta", {}) as Dictionary
	var upg_lvl: int = maxi(0, int(meta.get("upgrade_lvl", 0)))
	var pick_eff: float = InventoryComponent.get_efficiency_mult(slot)
	var base_dmg: float = (_pickaxe_damage + float(upg_lvl) * _pickaxe_damage_step) \
		* (_pickaxe_exhausted_dmg_mult if exhausted else 1.0) * pick_eff

	var hit_any_enemy: bool = false
	for n in get_tree().get_nodes_in_group("enemies"):
		var e := n as Node3D
		if e == null or not is_instance_valid(e):
			continue
		if e.has_method("is_dead") and e.call("is_dead"):
			continue
		var to_e: Vector3 = e.global_position - global_position
		to_e.y = 0.0
		var dist: float = to_e.length()
		if dist > _pickaxe_range or dist < 0.05:
			continue
		var dir_e: Vector3 = to_e / dist
		if forward.dot(dir_e) < cos_limit:
			continue
		var dmg: float = base_dmg
		var is_crit: bool = stats != null and stats.roll_crit()
		if is_crit:
			dmg *= stats.get_crit_damage_mult()
		if e.has_method("take_damage") and not NetUtil.is_client():
			if e is EnemyBase:
				(e as EnemyBase).last_attacker_peer_id = 1
			e.call("take_damage", dmg, dir_e, e.global_position, HealthComponent.DamageType.MELEE, is_crit)
		if e.has_method("apply_knockback") and not NetUtil.is_client():
			e.call("apply_knockback", dir_e * _pickaxe_knockback)
		hit_any_enemy = true

	if hit_any_enemy:
		if NetUtil.is_client():
			Net.request_enemy_combat("melee", {"direction": forward, "efficiency": pick_eff})
		if survival != null and network_brush_mode:
			survival.consume_stamina(_pickaxe_stamina_cost)
		inventory.damage_item_durability("hotbar", inventory.selected_index, 1.2)
		var flesh_hit_pos: Vector3 = global_position + forward * 1.0
		if SoundManager.instance != null:
			SoundManager.instance.play_3d("pickaxe_hit_flesh", flesh_hit_pos, -3.0, 0.10, 120)
		_broadcast_pickaxe_sound(flesh_hit_pos, "pickaxe_hit_flesh")
		NoiseBus.emit_noise(global_position, "pickaxe_hit", 1.0, self)
		return

	if world_manager == null:
		return
	var dig_pos: Vector3 = global_position + forward * _pickaxe_dig_range
	dig_pos.y = 0.0
	# У Marching Squares точка под ногами часто пуста из-за сглаживания плотности,
	# поэтому перебираем дистанции и берём первую реально непустую клетку.
	var strike_distances: Array[float] = [0.85, 1.15, _pickaxe_dig_range]
	var found_target: bool = false
	for strike_distance in strike_distances:
		var candidate := global_position + forward * strike_distance
		candidate.y = 0.0
		if world_manager.get_material_at(candidate) != ChunkData.MaterialType.EMPTY:
			dig_pos = candidate
			found_target = true
			break
	if not found_target:
		dig_pos = global_position + forward * _pickaxe_dig_range
		dig_pos.y = 0.0

	var allowed_mats: Array[int] = InventoryComponent.get_pickaxe_allowed_materials(upg_lvl)
	_pickaxe_allowed_mats.clear()
	_pickaxe_allowed_mats.append_array(allowed_mats)
	_pickaxe_allowed_ore_mats.clear()
	for allowed_mat in allowed_mats:
		if ChunkData.is_ore(allowed_mat):
			_pickaxe_allowed_ore_mats.append(allowed_mat)

	if not NetUtil.is_offline():
		if _network_brush_pending_id > 0:
			return
		var operation: Dictionary = {
			"kind": "pickaxe",
			"pos": dig_pos,
			"radius": _pickaxe_dig_radius,
			"strength": -_pickaxe_dig_strength * pick_eff,
			"upgrade_lvl": upg_lvl,
			"slot_index": inventory.selected_index,
			"durability_cost": 1.8
		}
		var request_id: int = Net.request_brush(operation)
		if request_id > 0:
			_network_brush_pending_id = request_id
		else:
			status_message.emit("Не удалось отправить запрос копания", 1.5)
		return

	var res: Dictionary = world_manager.apply_brush(
		dig_pos, _pickaxe_dig_radius, -_pickaxe_dig_strength * pick_eff,
		-1, true, true, true, -1.0, allowed_mats, _pickaxe_ore_dig_mult
	)
	var rock_removed: float = float(res.get("rock_removed", 0.0))
	var ore_collected: Dictionary = res.get("ore_collected", {}) as Dictionary
	if rock_removed > 0.0 or not ore_collected.is_empty():
		_award_dig_xp(rock_removed, ore_collected)
		inventory.damage_item_durability("hotbar", inventory.selected_index, 1.8)
		_dig_particles.global_position = Vector3(dig_pos.x, 0.7, dig_pos.z)
		_dig_particles.emitting = true
		_pickaxe_particles_timer = 0.16
		_emit_pickaxe_chips(dig_pos, -forward, int(res.get("hit_material", ChunkData.MaterialType.ROCK)), false)
		if SoundManager.instance != null:
			SoundManager.instance.play_3d("pickaxe_hit_rock", dig_pos, -4.0, 0.10, 120)
		# AI hearing must not depend on the audio singleton being present (headless/offline).
		NoiseBus.emit_noise(dig_pos, "pickaxe_hit", 1.0, self)
		for raw_mat_id in ore_collected.keys():
			var mat_id: int = int(raw_mat_id)
			var acc: float = float(_pickaxe_ore_accum.get(mat_id, 0.0)) + float(ore_collected[raw_mat_id])
			while acc >= _pickaxe_ore_drop_threshold:
				if world_manager.spawn_ore_chip_pickup(dig_pos, mat_id, -forward) == null:
					break
				acc -= _pickaxe_ore_drop_threshold
			_pickaxe_ore_accum[mat_id] = acc
	elif bool(res.get("hit_hard_rock", false)):
		_emit_pickaxe_chips(dig_pos, -forward, ChunkData.MaterialType.HARD_ROCK, true)
		if SoundManager.instance != null:
			SoundManager.instance.play_3d("pickaxe_clang", dig_pos, -4.0, 0.08, 120)
		if Time.get_ticks_msec() - _last_warning_time > 1500:
			status_message.emit("Слишком твёрдая порода — улучшите кирку на Верстаке", 1.6)
			_last_warning_time = Time.get_ticks_msec()


# Всплеск осколков породы/руды (is_clang = искры отскока от слишком твёрдой стены).
func _emit_pickaxe_chips(hit_pos: Vector3, out_dir: Vector3, mat_id: int, is_clang: bool) -> void:
	if _pickaxe_chip_particles == null or _pickaxe_chip_mat == null or _pickaxe_chip_proc == null:
		return
	_pickaxe_chip_particles.global_position = Vector3(hit_pos.x, 0.72, hit_pos.z)
	var d := Vector3(out_dir.x, 0.55, out_dir.z)
	if d.length_squared() > 0.0001:
		d = d.normalized()
	_pickaxe_chip_proc.direction = d
	if is_clang:
		# Искры при отскоке: горячий золотисто-оранжевый, короткий и яркий всплеск.
		_pickaxe_chip_mat.albedo_color = Color(1.0, 0.82, 0.35)
		_pickaxe_chip_mat.emission_enabled = true
		_pickaxe_chip_mat.emission = Color(1.0, 0.75, 0.25)
		_pickaxe_chip_mat.emission_energy_multiplier = 2.2
		_pickaxe_chip_particles.amount = 10
	elif ChunkData.is_ore(mat_id):
		var ore_def: Dictionary = OreCatalog.ORE_DEFS.get(mat_id, {})
		var col: Color = ore_def.get("color", Color(0.6, 0.8, 1.0))
		_pickaxe_chip_mat.albedo_color = col
		_pickaxe_chip_mat.emission_enabled = true
		_pickaxe_chip_mat.emission = col
		_pickaxe_chip_mat.emission_energy_multiplier = 0.6
		_pickaxe_chip_particles.amount = 20
	else:
		var rock_col := Color(0.55, 0.48, 0.40)
		match mat_id:
			ChunkData.MaterialType.SLAG:
				rock_col = Color(0.45, 0.22, 0.12)
			ChunkData.MaterialType.BASALT, ChunkData.MaterialType.HARD_ROCK:
				rock_col = Color(0.24, 0.26, 0.32)
			ChunkData.MaterialType.BEDROCK:
				rock_col = Color(0.16, 0.16, 0.18)
			_:
				if world_manager != null and world_manager.biome != null:
					rock_col = world_manager.biome.rock_color
		_pickaxe_chip_mat.albedo_color = rock_col
		_pickaxe_chip_mat.emission_enabled = false
		_pickaxe_chip_particles.amount = 18
	_pickaxe_chip_particles.restart()
	_pickaxe_chip_particles.emitting = true


# T-41: network digging is applied only after the host's reliable commit.
func _tick_network_drill(delta: float) -> void:
	if _network_brush_pending_id > 0:
		_network_drill_elapsed = 0.0
		return
	_network_drill_elapsed = minf(_network_drill_elapsed + delta, 0.15)
	if _network_drill_elapsed < 0.10:
		return
	var interval: float = _network_drill_elapsed
	_network_drill_elapsed = 0.0
	if inventory == null or world_manager == null:
		return
	var slot: Dictionary = inventory.get_selected_slot()
	var drill_eff: float = InventoryComponent.get_efficiency_mult(slot)
	var drill_wear_bat_mult: float = 1.0 / maxf(drill_eff, 0.55)
	var battery_cost: float = _dig_battery_per_sec * _battery_mult() * _drill_battery_mult() * drill_wear_bat_mult * interval
	if survival != null and survival.battery + 0.001 < battery_cost:
		if Time.get_ticks_msec() - _last_warning_time > 2000:
			status_message.emit("Батарея разряжена! Используй аккумулятор", 2.0)
			_last_warning_time = Time.get_ticks_msec()
		return
	var can_rock: bool = inventory.can_mine_rock()
	var can_ore: bool = inventory.can_mine_ore()
	if not can_rock and not can_ore:
		return
	var dig_power: float = -dig_strength * drill_eff * interval
	if survival != null:
		dig_power *= survival.get_dig_multiplier() * _drill_speed_mult()
	var operation: Dictionary = {
		"kind": "drill",
		"pos": _get_dig_target(),
		"radius": dig_radius,
		"strength": dig_power,
		"duration": interval,
		"can_rock": can_rock,
		"can_ore": can_ore,
		"battery_cost": battery_cost,
		"durability_cost": 0.275 * interval,
		"slot_index": inventory.selected_index
	}
	var request_id: int = Net.request_brush(operation)
	if request_id > 0:
		_network_brush_pending_id = request_id


func _tick_network_slag(delta: float, slag_target: Vector3) -> void:
	if _network_brush_pending_id > 0:
		_network_slag_elapsed = 0.0
		return
	_network_slag_elapsed = minf(_network_slag_elapsed + delta, 0.15)
	if _network_slag_elapsed < 0.10:
		return
	var interval: float = _network_slag_elapsed
	_network_slag_elapsed = 0.0
	var slag_cost: float = interval * slag_dump_speed
	if inventory == null or inventory.get_slag_fill().x + 0.001 < slag_cost:
		return
	var operation: Dictionary = {
		"kind": "slag",
		"pos": slag_target,
		"radius": slag_radius,
		"strength": slag_strength * interval,
		"duration": interval,
		"slag_cost": slag_cost
	}
	var request_id: int = Net.request_brush(operation)
	if request_id > 0:
		_network_brush_pending_id = request_id


func apply_network_brush_commit(commit: Dictionary) -> void:
	var request_id: int = int(commit.get("request_id", -1))
	if request_id <= 0 or request_id != _network_brush_pending_id:
		return
	_network_brush_pending_id = 0
	var kind: String = str(commit.get("kind", ""))
	var slot_index: int = int(commit.get("slot_index", inventory.selected_index if inventory != null else -1))
	var pos: Vector3 = commit.get("pos", global_position)
	var rock_removed: float = float(commit.get("rock_removed", 0.0))
	var ore_collected: Dictionary = (commit.get("ore_collected", {}) as Dictionary).duplicate(true)
	match kind:
		"drill":
			if survival != null:
				survival.consume_battery(float(commit.get("battery_cost", 0.0)))
			if inventory != null and slot_index >= 0 and slot_index < InventoryComponent.HOTBAR_SIZE:
				inventory.damage_item_durability("hotbar", slot_index, float(commit.get("durability_cost", 0.0)))
			var can_rock: bool = bool(commit.get("can_rock", false))
			var can_ore: bool = bool(commit.get("can_ore", false))
			if not can_ore:
				ore_collected.clear()
			if rock_removed > 0.0 or not ore_collected.is_empty():
				_award_dig_xp(rock_removed, ore_collected)
			if inventory != null:
				if can_rock and rock_removed > 0.0:
					inventory.add_slag(rock_removed * slag_fill_mult)
				if can_ore:
					for raw_mat in ore_collected.keys():
						inventory.add_ore(int(raw_mat), float(ore_collected[raw_mat]) * _ore_intake_rate)
			if not ore_collected.is_empty() and SoundManager.instance != null:
				SoundManager.instance.play_2d("ore_ping", -16.0, 0.10, 260)
			_disin_pos = pos
			_disin_active = rock_removed > 0.0 or not ore_collected.is_empty()
			if _disin_active:
				_disin_is_ore = not ore_collected.is_empty()
				_disin_color = _dig_chunk_color(ore_collected)
			NoiseBus.emit_continuous("player_drill", pos, "drill_ore" if not ore_collected.is_empty() else ("drill_rock" if rock_removed > 0.0 else "drill_idle"), 1.0)
		"pickaxe":
			if survival != null:
				survival.consume_stamina(float(commit.get("stamina_cost", _pickaxe_stamina_cost)))
			if rock_removed > 0.0 or not ore_collected.is_empty():
				_award_dig_xp(rock_removed, ore_collected)
				if inventory != null and slot_index >= 0 and slot_index < InventoryComponent.HOTBAR_SIZE:
					inventory.damage_item_durability("hotbar", slot_index, float(commit.get("durability_cost", 1.8)))
				if _dig_particles != null:
					_dig_particles.global_position = Vector3(pos.x, 0.7, pos.z)
					_dig_particles.emitting = true
					_pickaxe_particles_timer = 0.16
				var push_dir: Vector3 = commit.get("push_dir", Vector3.FORWARD)
				_emit_pickaxe_chips(pos, push_dir, int(commit.get("hit_material", ChunkData.MaterialType.ROCK)), false)
				if SoundManager.instance != null:
					SoundManager.instance.play_3d("pickaxe_hit_rock", pos, -4.0, 0.10, 120)
				_broadcast_pickaxe_sound(pos, "pickaxe_hit_rock")
				NoiseBus.emit_noise(pos, "pickaxe_hit", 1.0, self)
			elif bool(commit.get("hit_hard_rock", false)):
				var hard_rock_push_dir: Vector3 = commit.get("push_dir", Vector3.FORWARD)
				_emit_pickaxe_chips(pos, hard_rock_push_dir, ChunkData.MaterialType.HARD_ROCK, true)
				if SoundManager.instance != null:
					SoundManager.instance.play_3d("pickaxe_clang", pos, -4.0, 0.08, 120)
				_broadcast_pickaxe_sound(pos, "pickaxe_clang")
				status_message.emit("Слишком твёрдая порода — улучшите кирку на Верстаке", 1.6)
		"slag":
			if inventory != null:
				inventory.consume_slag(float(commit.get("slag_cost", 0.0)))


func _broadcast_pickaxe_sound(sound_position: Vector3, sound_id: String) -> void:
	if NetUtil.is_client():
		Net.request_sound_event(sound_position, sound_id)
	elif NetUtil.is_authority() and not NetUtil.is_offline():
		Net.broadcast_sound_event(sound_position, sound_id)


func reset_network_brush_session() -> void:
	_network_brush_pending_id = 0
	_network_drill_elapsed = 0.0
	_network_slag_elapsed = 0.0


func handle_network_combat_result(request_id: int, accepted: bool, reason: String) -> void:
	if request_id != _network_dynamite_pending_id:
		return
	var container_id: String = _network_dynamite_container
	var slot_index: int = _network_dynamite_index
	_network_dynamite_pending_id = 0
	_network_dynamite_container = ""
	_network_dynamite_index = -1
	if not accepted:
		status_message.emit("Хост отклонил бросок динамита: %s" % reason, 1.8)
		return
	var item_slot: Dictionary = inventory.get_slot(container_id, slot_index)
	var item: ItemData = item_slot.get("item") as ItemData
	if item == null or item.item_type != ItemData.ItemType.DYNAMITE \
			or not inventory.consume_from_slot(container_id, slot_index, 1):
		status_message.emit("Динамит уже отсутствует в выбранном слоте", 1.8)
		return
	if _model_rig:
		_model_rig.play_throw_swing()
	if SoundManager.instance != null:
		SoundManager.instance.play_3d("dynamite_fuse", global_position, -4.0)
	status_message.emit("Динамит брошен!", 1.3)


func handle_network_brush_rejected(request_id: int, reason: String) -> void:
	if request_id != _network_brush_pending_id:
		return
	_network_brush_pending_id = 0
	_network_drill_elapsed = 0.0
	_network_slag_elapsed = 0.0
	var message: String = "Хост отклонил операцию копания"
	match reason:
		"out_of_range": message = "Слишком далеко от точки копания"
		"tool_mismatch": message = "Нужный инструмент не экипирован"
		"rate_limited": message = "Слишком частые действия"
		"invalid_cost": message = "Недостаточно заряда или ресурса"
	status_message.emit(message, 1.8)


func _is_flamethrower_selected() -> bool:
	if not inventory: return false
	var slot = inventory.get_selected_slot()
	var it = slot.get("item")
	return it != null and it.item_type == ItemData.ItemType.FLAMETHROWER


func _set_flame_active(on: bool) -> void:
	if _flame_particles != null:
		_flame_particles.emitting = on
	if _flame_light != null:
		_flame_light.light_energy = _flame_light_energy if on else 0.0
	_sync_network_tool_loop("flamer", on)


func _sync_network_tool_loop(loop_id: String, active: bool) -> void:
	if bool(_network_tool_loop_state.get(loop_id, false)) == active:
		return
	_network_tool_loop_state[loop_id] = active
	if NetUtil.is_offline():
		return
	Net.set_tool_loop(loop_id, active)


func _tick_network_tool_loop_refresh(delta: float) -> void:
	if NetUtil.is_offline():
		_network_tool_loop_refresh_timer = 0.0
		return
	if not bool(_network_tool_loop_state.get("drill", false)) \
			and not bool(_network_tool_loop_state.get("flamer", false)):
		_network_tool_loop_refresh_timer = 0.0
		return
	_network_tool_loop_refresh_timer += delta
	if _network_tool_loop_refresh_timer < 0.75:
		return
	_network_tool_loop_refresh_timer = 0.0
	for loop_id in ["drill", "flamer"]:
		if bool(_network_tool_loop_state.get(loop_id, false)):
			Net.set_tool_loop(loop_id, true)


func _flamethrower_slot() -> int:
	return inventory.get_hotbar_backpack_index(inventory.selected_index)


func _tick_flamethrower(delta: float) -> void:
	if not inventory or not world_manager:
		return
	var t: Dictionary = inventory.get_selected_target()
	var tc: String = str(t.get("container", ""))
	var ti: int = int(t.get("index", -1))
	if tc.is_empty() or ti < 0:
		_set_flame_active(false)
		return
	var slot: Dictionary = inventory.get_slot(tc, ti)
	var meta: Dictionary = slot.get("meta", {})
	var flamer_eff: float = InventoryComponent.get_efficiency_mult(slot)
	var fuel_wear_mult: float = 1.0 + (1.0 - flamer_eff) * 0.80  # до +40% к расходу топлива
	var fuel: float = float(meta.get("charge", 0.0))
	if fuel <= 0.0:
		_set_flame_active(false)
		if Time.get_ticks_msec() - _last_warning_time > 1500:
			status_message.emit("Огнемёт пуст! (R — заправить Вязником)", 1.6)
			_last_warning_time = Time.get_ticks_msec()
		return

	meta["charge"] = maxf(fuel - flame_fuel_per_sec * fuel_wear_mult * delta, 0.0)
	slot["meta"] = meta
	inventory.inventory_changed.emit()
	_set_flame_active(true)
	NoiseBus.emit_continuous("player_flamer", global_position, "flamer", 1.0)
	if _model_rig:
		var muzzle: Vector3 = _model_rig.get_flamer_muzzle_world_pos()
		if _flame_particles:
			_flame_particles.global_position = muzzle
		if _flame_light:
			_flame_light.global_position = muzzle + (-_visuals.global_transform.basis.z) * 0.8
	_damage_flame_cone(delta, flamer_eff)
	inventory.damage_item_durability(tc, ti, 0.85 * delta)


func _damage_flame_cone(delta: float, eff: float = 1.0) -> void:
	var forward: Vector3 = -_visuals.global_transform.basis.z
	if NetUtil.is_client():
		_network_flame_request_timer += delta
		if _network_flame_request_timer >= 0.10:
			_network_flame_request_timer = 0.0
			Net.request_enemy_combat("flame", {"direction": forward, "efficiency": eff})
		return
	forward.y = 0.0
	if forward.length_squared() < 0.001:
		return
	forward = forward.normalized()
	var origin: Vector3 = global_position
	var cos_limit: float = cos(deg_to_rad(flame_half_angle_deg))

	for n in get_tree().get_nodes_in_group("enemies"):
		var e := n as Node3D
		if e == null or not is_instance_valid(e):
			continue
		var to_e: Vector3 = e.global_position - origin
		to_e.y = 0.0
		var dist: float = to_e.length()
		if dist > flame_range or dist < 0.05:
			continue
		if forward.dot(to_e / dist) < cos_limit:
			continue
		if e.has_method("take_damage"):
			if e is EnemyBase:
				(e as EnemyBase).last_attacker_peer_id = 1
			e.call("take_damage", flame_dps * eff * delta, Vector3.ZERO, e.global_position, HealthComponent.DamageType.FIRE)
		if e.has_method("apply_burn"):
			e.call("apply_burn", flame_burn_duration, flame_burn_dps * eff)


func _reload_flamethrower() -> void:
	if not inventory or _action_timer > 0.0:
		return
	var t: Dictionary = inventory.get_selected_target()
	var tc: String = str(t.get("container", ""))
	var ti: int = int(t.get("index", -1))
	if tc.is_empty() or ti < 0:
		return
	var sd: Dictionary = inventory.get_slot(tc, ti)
	var it: ItemData = sd.get("item") as ItemData
	var meta: Dictionary = sd.get("meta", {})
	if float(meta.get("charge", 0.0)) >= float(meta.get("max_charge", 100.0)) - 0.1:
		status_message.emit("Огнемёт уже полон", 1.5)
		return
	if inventory.count_item_id("ore_vyaznik") <= 0:
		status_message.emit("Нужен Вязник в инвентаре", 1.5)
		return
	if it != null:
		_start_timed_action("reload_flamer", 1.2, "Заправка огнемёта...", PlayerModelRig.ActionAnim.FIST_BUMP, tc, ti, it.id, true)


func _use_selected_item() -> void:
	if not inventory:
		return
	use_slot_item("hotbar", inventory.selected_index, true)


func _tick_echolocator(delta: float) -> void:
	var active: bool = survival != null and survival.has_buff("echolocator")
	if active:
		if _echolocator_light == null or not is_instance_valid(_echolocator_light):
			_echolocator_light = OmniLight3D.new()
			_echolocator_light.name = "BioEcholocatorGlow"
			_echolocator_light.light_color = Color(0.20, 0.68, 0.82)
			_echolocator_light.light_energy = 0.48
			_echolocator_light.omni_range = 5.2
			_echolocator_light.shadow_enabled = false
			_visuals.add_child(_echolocator_light)
			_echolocator_light.position = Vector3(0.0, 1.15, 0.0)
		_echolocator_light.light_energy = lerpf(0.35, 0.55, 0.5 + 0.5 * sin(Time.get_ticks_msec() * 0.002))
	elif _echolocator_light != null and is_instance_valid(_echolocator_light):
		_echolocator_light.queue_free()
		_echolocator_light = null


func _on_player_died() -> void:
	if is_dead:
		return
	is_dead = true
	_clear_held_flare()
	_cancel_timed_action()
	is_inventory_open = false
	inventory_toggled.emit(false)
	velocity = Vector3.ZERO
	_knockback = Vector3.ZERO
	_loco_vel = Vector3.ZERO
	if _dig_particles:
		_dig_particles.emitting = false
	_set_flame_active(false)
	if _disintegrator_vfx:
		_disintegrator_vfx.set_suction_state(false, Vector3.ZERO, Vector3.ZERO)
	if SoundManager.instance != null:
		SoundManager.instance.set_loop_active("drill", false)
		SoundManager.instance.set_loop_active("flamer", false)
	_sync_network_tool_loop("drill", false)
	_sync_network_tool_loop("flamer", false)
	if _model_rig:
		_model_rig.set_suit_powered(false)
		_model_rig.play_death_fall()

	if world_manager != null or report_death_without_world:
		player_died_in_mine.emit(global_position)
		return
	status_message.emit("Разгерметизация! Воскрешение у старта...", 3.0)
	global_position = Vector3(0, 0.8, 0)
	revive_player()
	if survival:
		survival.reset_suit()


func revive_player() -> void:
	is_dead = false
	velocity = Vector3.ZERO
	_knockback = Vector3.ZERO
	_loco_vel = Vector3.ZERO
	if _model_rig:
		_model_rig.position = Vector3(0.0, -_get_half_height(), 0.0)
		_model_rig.reset_death_pose()


func get_camera_yaw() -> float:
	return _camera_pivot.global_rotation.y if _camera_pivot else 0.0

func get_visual_yaw() -> float:
	return _visuals.global_rotation.y if _visuals else global_rotation.y


func _on_breaches_changed(count: int) -> void:
	if _leak_particles:
		_leak_particles.emitting = count > 0
	# Шипение утечки живёт в SuitSurvivalComponent._process (set_loop_active("hiss")).
	# При нуле пробоин гасим явно, не дожидаясь следующего тика компонента.
	if count <= 0 and SoundManager.instance != null:
		SoundManager.instance.set_loop_active("hiss", false)


func _check_battery_empty() -> void:
	pass


# Подсказка дезинтегратора о контейнерах. blocked_ore/blocked_rock уточняют, во
# что именно упёрся бур; без них сообщение описывает общую недоступность обеих
# ёмкостей (нет контейнеров / оба полны / смешанный случай).
func _disintegrator_blocked_text(has_ore: bool, has_slag: bool,
		blocked_ore: bool = false, blocked_rock: bool = false) -> String:
	if blocked_ore or blocked_rock:
		if blocked_ore and not has_ore:
			return "Нет канистры руды — дезинтегратор собирает только породу"
		if blocked_ore:
			return "Канистра руды полна! Замените её (Tab) или сдайте на базе"
		if not has_slag:
			return "Нет бака шлака — дезинтегратор собирает только руду"
		return "Бак шлака полон! Сбросьте шлак (V / СКМ)"
	if not has_ore and not has_slag:
		return "Нет канистры руды и бака шлака — установите контейнеры (Tab)"
	if has_ore and has_slag:
		return "Оба контейнера полны! Сбросьте шлак (V) или замените канистру (Tab)"
	if not has_ore:
		return "Бак шлака полон (V — сброс), канистры руды нет"
	return "Канистра руды полна (Tab), бака шлака нет"


func _dig_chunk_color(ore_collected: Dictionary) -> Color:
	var db: Variant = _db()
	for k in ore_collected.keys():
		var mat_id: int = int(k)
		if db != null:
			var od: Dictionary = db.get_ore_by_material(mat_id)
			if od.has("color"):
				return Color(str(od["color"]))
		if OreCatalog.ORE_DEFS.has(mat_id):
			return OreCatalog.ORE_DEFS[mat_id]["color"] as Color
	if world_manager and world_manager.biome:
		return world_manager.biome.rock_color
	return Color(0.68, 0.54, 0.38)


func _battery_mult() -> float:
	var mult := stats.get_battery_drain_mult() if stats else 1.0
	if stats and stats.frame_active() and velocity.length_squared() > 0.04:
		mult *= 1.0 + float(GameDB.talents.exoframe.moving_drain_pct) / 100.0
	return mult


func _weight_ratio() -> float:
	if inventory == null:
		return 0.0
	var limit: float = stats.get_max_comfortable_weight() if stats else InventoryComponent.MAX_COMFORTABLE_WEIGHT
	return inventory.get_weight_ratio(limit)


func _drill_speed_mult() -> float:
	return progression.get_drill_speed_mult() if progression else 1.0


func _drill_battery_mult() -> float:
	return progression.get_drill_battery_mult() if progression else 1.0


# XP за породу и за каждую конкретную руду (читает xp_min..xp_max из ores.json)
func _award_dig_xp(rock_removed: float, ore_collected: Dictionary) -> void:
	if stats and Net.mode == Net.MODE_OFFLINE:
		stats.dig(rock_removed, ore_collected)


func apply_knockback(impulse: Vector3) -> void:
	_knockback += Vector3(impulse.x, 0.0, impulse.z)


func _debug_spawn_enemy(id: String) -> void:
	if not world_manager:
		return
	var d: Vector3 = -_visuals.global_transform.basis.z
	d.y = 0.0
	var spawned := world_manager.spawn_enemy_at(global_position + d.normalized() * 9.0, "", id)
	if spawned:
		spawned.is_debug_spawn = true
		spawned.xp_reward = 0
	status_message.emit("ТЕСТ: заспавнен " + id, 1.5)


func _get_throw_item_weight(item: ItemData, count: int = 1, meta: Dictionary = {}) -> float:
	return InventoryComponent.compute_item_weight(item, count, meta)


func _resolve_equipped_tool() -> int:
	if inventory == null:
		return PlayerModelRig.EquippedTool.NONE
	var it: ItemData = inventory.get_selected_slot().get("item") as ItemData
	if it == null:
		return PlayerModelRig.EquippedTool.NONE
	match it.item_type:
		ItemData.ItemType.TOOL_DRILL: return PlayerModelRig.EquippedTool.DRILL
		ItemData.ItemType.LASER_PISTOL: return PlayerModelRig.EquippedTool.PISTOL
		ItemData.ItemType.FLAMETHROWER: return PlayerModelRig.EquippedTool.FLAMETHROWER
		ItemData.ItemType.MELEE_PICKAXE: return PlayerModelRig.EquippedTool.PICKAXE
		_: return PlayerModelRig.EquippedTool.ITEM if _is_holdable_item(it) else PlayerModelRig.EquippedTool.NONE


func _compute_throw_velocity(spawn_pos: Vector3, linear_damp_val: float, item_weight_kg: float = 0.2) -> Vector3:
	var eff_max_dist: float = stats.get_max_throw_distance(max_throw_distance, item_weight_kg) if stats else max_throw_distance
	var eff_min_dist: float = minf(min_throw_distance, eff_max_dist)

	var to_target: Vector3 = _aim_world_pos - spawn_pos
	to_target.y = 0.0
	var dist: float = clampf(to_target.length(), eff_min_dist, eff_max_dist)

	var dir: Vector3
	if to_target.length_squared() > 0.0001:
		dir = to_target.normalized()
	else:
		dir = -_visuals.global_transform.basis.z
		dir.y = 0.0
		dir = dir.normalized()

	var db: Variant = _db()
	var heavy_k: float = 0.22
	if db != null:
		heavy_k = float(db.get_rpg_section("throw_ballistics").get("heavy_arc_factor", 0.22))

	var g: float = float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8))
	var ratio: float = clampf(dist / maxf(eff_max_dist, 0.1), 0.0, 1.0)
	var heavy_arc: float = clampf(1.0 / (1.0 + maxf(0.0, item_weight_kg - 0.5) * heavy_k), 0.55, 1.0)
	var v_y: float = lerpf(1.4, 4.0, ratio) * heavy_arc
	var drop_h: float = maxf(spawn_pos.y - 0.15, 0.0)
	var flight_time: float = (v_y + sqrt(v_y * v_y + 2.0 * g * drop_h)) / maxf(g, 0.1)
	var damp_comp: float = 1.0 + linear_damp_val * flight_time * 0.35
	var v_horiz: float = (dist / maxf(flight_time, 0.1)) * damp_comp
	var result: Vector3 = dir * v_horiz + Vector3.UP * v_y
	if _jump_throw_active and not is_on_floor():
		var bonus: float = float(db.get_rpg_section("throw_ballistics").get("jump_velocity_bonus", 0.15)) if db != null else 0.15
		result *= 1.0 + bonus
	return result


func _ensure_input_actions() -> void:
	var actions := {
		"move_forward":     [["key", KEY_W]],
		"move_back":        [["key", KEY_S]],
		"move_left":        [["key", KEY_A]],
		"move_right":       [["key", KEY_D]],
		"weapon_reload":    [["key", KEY_R]],
		"cam_rotate_left":  [["key", KEY_Z]],
		"cam_rotate_right": [["key", KEY_C]],
		"move_sprint":      [["key", KEY_SHIFT]],
		"move_jump":        [["key", KEY_SPACE]],
		"move_sneak":     [["key", KEY_CTRL]],
		"cam_rotate_drag":  [["mouse", MOUSE_BUTTON_RIGHT]],
		"action_dig":       [["mouse", MOUSE_BUTTON_LEFT]],
		"action_slag":      [["key", KEY_V], ["mouse", MOUSE_BUTTON_MIDDLE]],
		"hotbar_1":         [["key", KEY_1]],
		"hotbar_2":         [["key", KEY_2]],
		"hotbar_3":         [["key", KEY_3]],
		"hotbar_4":         [["key", KEY_4]],
		"hotbar_5":         [["key", KEY_5]],
		"hotbar_6":         [["key", KEY_6]],
		"hotbar_7":         [["key", KEY_7]],
		"hotbar_8":         [["key", KEY_8]],
		"hotbar_9":         [["key", KEY_9]],
		"item_drop":        [["key", KEY_Q]],
		"item_pickup":      [["key", KEY_E]],
	}

	for action_name: String in actions:
		if not InputMap.has_action(action_name):
			InputMap.add_action(action_name)
		if InputMap.action_get_events(action_name).is_empty():
			for entry in actions[action_name]:
				var ev: InputEvent
				if entry[0] == "key":
					var k := InputEventKey.new()
					k.physical_keycode = entry[1]
					ev = k
				else:
					var m := InputEventMouseButton.new()
					m.button_index = entry[1]
					ev = m
				InputMap.action_add_event(action_name, ev)
