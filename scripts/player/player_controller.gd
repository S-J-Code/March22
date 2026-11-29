class_name PlayerController extends CharacterBody3D
# Управление персонажем: движение, камера 360°, наведение, копание/шлак.

# ═══════════════════════════════════════════════════════════════
#  Экспортируемые настройки
# ═══════════════════════════════════════════════════════════════

@export var move_speed: float = 5.0
@export var sprint_multiplier: float = 1.55
@export var jump_velocity: float = 5.6
@export var gravity_force: float = 16.0
@export var cam_rotate_speed: float = 2.5        # Q/E (рад/с)
@export var cam_mouse_sensitivity: float = 0.005  # ПКМ-драг
@export var visuals_turn_speed: float = 12.0      # поворот Visuals в сторону курсора

@export var dig_radius: float = 1.35
@export var dig_strength: float = 220.0
@export var dig_range: float = 1.6
# Скорость всасывания руды в канистру (доля от снятой за кадр руды, было 0.08)
const ORE_INTAKE_RATE: float = 0.02
# Громкость шагов: тише прочих звуков костюма (было -12 дБ)
const STEP_VOLUME_DB: float = -15.0

@export var slag_radius: float = 1.2
@export var slag_strength: float = 260.0
@export var slag_min_distance: float = 1.1
@export var slag_fill_mult: float = 0.012   # множитель наполнения шлака (было 0.04)
@export var slag_dump_speed: float = 50.0   # скорость сброса шлака в ед/сек (~5x быстрее наполнения)

@export var zoom_min: float = 7.5
@export var zoom_max: float = 22.0
@export var zoom_step: float = 1.6
@export var zoom_smooth: float = 10.0

@export var min_throw_distance: float = 0.8
@export var max_throw_distance: float = 6.4
const FLARE_THROW_WEIGHT: float = 0.06

@export var laser_cooldown: float = 0.75    # скорострельность: 1 выстрел в 0.75 с (было 0.25)
@export var laser_cost_percent: float = 1.0    # % заряда за выстрел
@export var laser_combat_height: float = 0.5   # высота луча над полом (уровень врагов, а не головы)
@export var laser_muzzle_forward: float = 0.7
var _laser_cd: float = 0.0

# ── Огнемёт ──
@export var flame_range: float = 5.5
@export var flame_half_angle_deg: float = 15.0    # конус ~30°
@export var flame_fuel_per_sec: float = 14.0
@export var flame_dps: float = 10.0
@export var flame_burn_duration: float = 3.5
@export var flame_burn_dps: float = 4.0
@export var flame_refuel_amount: float = 35.0     # 1 Вязник = +35% топлива
var _flame_particles: GPUParticles3D
var _flame_light: OmniLight3D

@export var interact_distance: float = 2.8

# ═══════════════════════════════════════════════════════════════
#  Поля
# ═══════════════════════════════════════════════════════════════

var world_manager: WorldManager  # устанавливается main.gd
var inventory
var survival: SuitSurvivalComponent
var stats: PlayerStatsComponent
var _dig_xp_accum: float = 0.0
var locomotion: PlayerLocomotion = PlayerLocomotion.new()
var progression: ProgressionManager = null
var _liquid_type: int = 0
var _model_rig: PlayerModelRig
var _lava_damage_timer: float = 0.0
var _in_water_with_breach: bool = false
var _camera_pivot: Node3D
var _camera: Camera3D
var _visuals: Node3D
var _mouse_rotation: float = 0.0
var _last_warning_time: float = 0.0
var _dig_particles: GPUParticles3D  # минимальные искры на самой стене
var _disintegrator_vfx: DisintegratorVFX  # всасывание породы в сопло бура
var _disin_active: bool = false
var _disin_pos: Vector3 = Vector3.ZERO
var _disin_color: Color = Color(0.68, 0.54, 0.38)
var _disin_is_ore: bool = false
var _leak_particles: GPUParticles3D  # пар при пробоине
var _target_zoom: float = 0.0
var _current_zoom: float = 0.0
var _cam_dir: Vector3
var _aim_world_pos: Vector3 = Vector3.ZERO
var is_inventory_open: bool = false
var is_flashlight_on: bool = true
var _base_flash_energy: float = 5.5
var _base_spill_energy: float = 1.5
var _patch_timer: float = 0.0
var _patch_slot_index: int = -1
var _step_timer: float = 0.0
var _last_battery_state: float = 100.0  # для детекта опустошения
var _knockback: Vector3 = Vector3.ZERO  # отталкивание от врагов
var _hovered_world_target: Node = null
var _hovered_in_range: bool = false

signal inventory_toggled(is_open: bool)
signal status_message(text: String, duration: float)
signal action_progress(progress: float, label: String)
signal world_hover_changed(target: Node, in_range: bool)
signal corpse_loot_requested(corpse: Node)
signal player_died_in_mine(death_pos: Vector3)

# ═══════════════════════════════════════════════════════════════
#  _ready
# ═══════════════════════════════════════════════════════════════

func _ready() -> void:
	_camera_pivot = $CameraPivot as Node3D
	_camera = $CameraPivot/Camera3D as Camera3D
	_visuals = $Visuals as Node3D

	up_direction = Vector3.UP
	floor_stop_on_slope = true
	floor_constant_speed = true
	wall_min_slide_angle = 0.0   # мягкое скольжение вдоль неровных стен тоннелей

	# Принудительная регистрация Input Map (если не загрузилась из project.godot)
	_ensure_input_actions()

	# ── Частицы крошки ──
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

	# ── Струя огнемёта (висит на Visuals и смотрит вперёд) ──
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

	# ── Survival Component ──
	survival = load("res://scripts/player/suit_survival_component.gd").new()
	survival.name = "SuitSurvivalComponent"
	add_child(survival)
	survival.player_died.connect(_on_player_died)
	survival.breaches_changed.connect(_on_breaches_changed)
	survival.stats_changed.connect(_check_battery_empty)

	# ── Player Stats Component (XP, характеристики, перегруз) ──
	stats = load("res://scripts/player/player_stats_component.gd").new()
	stats.name = "PlayerStatsComponent"
	add_child(stats)
	survival.bind_stats(stats)

	# ── Частицы утечки (пар) ──
	_leak_particles = GPUParticles3D.new()
	_leak_particles.name = "LeakParticles"
	_leak_particles.local_coords = false
	_leak_particles.emitting = false
	_leak_particles.amount = 20
	_leak_particles.lifetime = 0.5
	_leak_particles.one_shot = false

	var lmat := ParticleProcessMaterial.new()
	lmat.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	lmat.emission_sphere_radius = 0.08
	lmat.direction = Vector3(1, 0.3, 0)
	lmat.spread = 30.0
	lmat.initial_velocity_min = 3.0
	lmat.initial_velocity_max = 5.0
	lmat.gravity = Vector3(0, 1.5, 0)
	lmat.scale_min = 0.3
	lmat.scale_max = 0.7
	lmat.color = Color(0.9, 0.95, 1.0, 0.5)
	_leak_particles.process_material = lmat

	var sphere := SphereMesh.new()
	sphere.radius = 0.04
	sphere.height = 0.08
	var leak_mat := StandardMaterial3D.new()
	leak_mat.albedo_color = Color(0.9, 0.95, 1.0, 0.5)
	leak_mat.transparency = StandardMaterial3D.TRANSPARENCY_ALPHA
	sphere.surface_set_material(0, leak_mat)
	_leak_particles.draw_pass_1 = sphere

	_visuals.add_child(_leak_particles)

	_cam_dir = _camera.position.normalized()
	_target_zoom = clampf(_camera.position.length(), zoom_min, zoom_max)
	_current_zoom = _target_zoom

	var flash_node := _visuals.get_node_or_null("Flashlight") as SpotLight3D
	if flash_node:
		_base_flash_energy = flash_node.light_energy
	var spill_node := _visuals.get_node_or_null("FlashlightSpill") as SpotLight3D
	if spill_node:
		_base_spill_energy = spill_node.light_energy
# ── Заменяем старый плейсхолдер BodyMesh на процедурную модель ──
	var old_body := _visuals.get_node_or_null("BodyMesh")
	if old_body:
		old_body.visible = false
	var old_drill := _visuals.get_node_or_null("DrillMesh")
	if old_drill:
		old_drill.visible = false

	_model_rig = PlayerModelRig.new()
	_model_rig.name = "PlayerModelRig"
	_model_rig.position = Vector3(0.0, -_get_half_height(), 0.0)
	_visuals.add_child(_model_rig)

	# ── Эффект пылесоса-дезинтегратора (мировые координаты, top_level) ──
	_disintegrator_vfx = DisintegratorVFX.new()
	_disintegrator_vfx.name = "DisintegratorVFX"
	add_child(_disintegrator_vfx)

# ═══════════════════════════════════════════════════════════════
#  _input  —  поворот камеры и перехват Tab раньше фокуса UI
# ═══════════════════════════════════════════════════════════════

func _input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.is_action_pressed("cam_rotate_drag"):
		_mouse_rotation += -event.relative.x * cam_mouse_sensitivity

	if event is InputEventKey and event.pressed and not event.echo:
		if event.physical_keycode == KEY_TAB:
			is_inventory_open = not is_inventory_open
			inventory_toggled.emit(is_inventory_open)
			get_viewport().set_input_as_handled()


# ═══════════════════════════════════════════════════════════════
#  Выброс и использование предметов из UI / Drag & Drop
# ═══════════════════════════════════════════════════════════════

func drop_from_drag_data(drag_data: Dictionary) -> void:
	var from_c: String = str(drag_data.get("from_container", ""))
	var from_i: int = int(drag_data.get("from_index", -1))
	if from_c == "hotbar":
		inventory.clear_hotbar_link(from_i)
		return
	if from_c == "loot":
		return
	drop_specific_slot(from_c, from_i)


func drop_specific_slot(container_id: String, idx: int) -> void:
	if inventory == null or world_manager == null:
		return
	var extracted: Dictionary = inventory.extract_slot_for_drop(container_id, idx)
	if extracted.is_empty():
		return
	var dir: Vector3 = -_visuals.global_transform.basis.z
	dir.y = 0.0
	dir = dir.normalized()
	var spawn_pos: Vector3 = global_position + dir * 0.7 + Vector3(0, 0.35, 0)
	var vel: Vector3 = _compute_throw_velocity(spawn_pos, 2.0,
		_get_throw_item_weight(extracted["item"], extracted["count"], extracted["meta"]))
	world_manager.spawn_pickup(extracted["item"], extracted["count"], spawn_pos, vel, extracted["meta"])


func use_backpack_item(bp_idx: int) -> void:
	var sd: Dictionary = inventory.get_slot("backpack", bp_idx)
	var item: ItemData = sd.get("item") as ItemData
	if item == null or survival == null:
		return
	match item.item_type:
		ItemData.ItemType.FLARE:
			if inventory.consume_from_slot("backpack", bp_idx, 1):
				_drop_flare()
		ItemData.ItemType.RATION:
			if inventory.consume_from_slot("backpack", bp_idx, 1):
				survival.restore_food_water(45.0, 5.0)
				status_message.emit("Паёк съеден", 1.5)
		ItemData.ItemType.WATER_PACK:
			if inventory.consume_from_slot("backpack", bp_idx, 1):
				survival.restore_food_water(0.0, 50.0)
				status_message.emit("Вода выпита", 1.5)
		ItemData.ItemType.INJECTOR_ADRENALINE:
			if inventory.consume_from_slot("backpack", bp_idx, 1):
				survival.apply_buff("adrenaline", 45.0)
				status_message.emit("Адреналин введён!", 1.5)
		ItemData.ItemType.INJECTOR_COAGULANT:
			if inventory.consume_from_slot("backpack", bp_idx, 1):
				survival.apply_buff("coagulant", 60.0)
				status_message.emit("Коагулянт введён!", 1.5)
		ItemData.ItemType.PATCH_KIT:
			if survival.breaches > 0 and inventory.consume_from_slot("backpack", bp_idx, 1):
				survival.patch_breach()
				status_message.emit("Пробоина заклеена!", 1.5)
			else:
				status_message.emit("Нет пробоин для ремонта", 1.2)
		ItemData.ItemType.ORE_CANISTER, ItemData.ItemType.SLAG_CANISTER, ItemData.ItemType.O2_TANK, ItemData.ItemType.BATTERY:
			inventory.quick_swap_equipment(bp_idx)


# ═══════════════════════════════════════════════════════════════
#  _unhandled_input  —  взаимодействие, клавиши, зум
# ═══════════════════════════════════════════════════════════════

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		if _hovered_world_target != null and is_instance_valid(_hovered_world_target):
			if _hovered_in_range:
				if _hovered_world_target.is_in_group("base_stations"):
					if _hovered_world_target.has_method("interact"):
						_hovered_world_target.call("interact", self)
					get_viewport().set_input_as_handled()
					return
				elif _hovered_world_target.is_in_group("world_pickups"):
					if _hovered_world_target.try_pickup(inventory):
						status_message.emit("Предмет подобран", 1.2)
					else:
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

	if event is InputEventKey and event.is_pressed():
		match event.physical_keycode:
			KEY_F:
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

	if event is InputEventMouseButton and event.is_pressed():
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			_target_zoom = clampf(_target_zoom - zoom_step, zoom_min, zoom_max)
		if event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_target_zoom = clampf(_target_zoom + zoom_step, zoom_min, zoom_max)


# ═══════════════════════════════════════════════════════════════
#  _process  —  шейдерный глобал и зум камеры
# ═══════════════════════════════════════════════════════════════

func _process(delta: float) -> void:
	RenderingServer.global_shader_parameter_set("player_world_pos", global_position)
	_current_zoom = lerpf(_current_zoom, _target_zoom, clampf(zoom_smooth * delta, 0.0, 1.0))
	_camera.position = _cam_dir * _current_zoom


# ═══════════════════════════════════════════════════════════════
#  _physics_process  —  движение, камера, наведение, кисть
# ═══════════════════════════════════════════════════════════════

func _physics_process(delta: float) -> void:
	# ══ Гравитация и прыжок (Space) ══
	if not is_on_floor():
		velocity.y -= gravity_force * delta
	elif not is_inventory_open and Input.is_action_just_pressed("move_jump"):
		velocity.y = jump_velocity

	# ══ Движение: ходьба + бег по Shift ══
	var input_dir: Vector2 = Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	var sprint_intent: bool = not is_inventory_open and Input.is_action_pressed("move_sprint") \
		and input_dir.length_squared() > 0.01 and _patch_timer <= 0.0

	# ══ Передаём внешние факторы в survival (вес, движение, бег) ══
	var horiz_speed: float = Vector2(velocity.x, velocity.z).length()
	var weight_ratio: float = _weight_ratio()
	if survival:
		survival.set_external_factors(weight_ratio, horiz_speed > 0.2, sprint_intent)

	# Бег разрешён только при запасе стамины и без критичного перегруза — решает survival
	var is_sprinting: bool = survival.is_sprinting if survival else sprint_intent

	var effective_speed: float = move_speed
	if survival:
		effective_speed *= survival.get_speed_multiplier(weight_ratio)
	elif sprint_intent:
		effective_speed *= sprint_multiplier
	if _patch_timer > 0.0:
		effective_speed *= 0.5  # замедление при заклеивании

	# ══ Взаимодействие с жидкостями (вода / лава) ══
	_in_water_with_breach = false
	_liquid_type = 0
	if world_manager:
		var liq: Dictionary = world_manager.get_liquid_at(global_position)
		var l_type: int = liq.get("type", 0)
		var l_lvl: float = liq.get("level", 0.0)
		if l_lvl > 0.12:
			_liquid_type = l_type
			if l_type == ChunkData.LiquidType.WATER:
				if survival and survival.breaches > 0:
					effective_speed *= 0.52
					_in_water_with_breach = true
				else:
					effective_speed *= 0.70
			elif l_type == ChunkData.LiquidType.LAVA:
				effective_speed *= 0.60
				_lava_damage_timer -= delta
				if _lava_damage_timer <= 0.0:
					_lava_damage_timer = 0.45
					if survival:
						survival.take_suit_hit(9.0 * survival.lava_damage_mult, survival.roll_breach(0.35))
					if Time.get_ticks_msec() - _last_warning_time > 1400:
						status_message.emit("ОПАСНОСТЬ: Лава плавит костюм!", 1.5)
						_last_warning_time = Time.get_ticks_msec()
		else:
			_lava_damage_timer = 0.0

	var cam_basis: Basis = _camera_pivot.global_transform.basis
	var forward: Vector3 = -cam_basis.z
	var right: Vector3 = cam_basis.x

	var direction: Vector3 = (forward * (-input_dir.y) + right * input_dir.x).normalized()

	# ══ Тактический отскок (Ctrl) и инерция веса ══
	var enc: Dictionary = stats.get_encumbrance_info(inventory.get_total_weight()) if (stats and inventory) else {}
	var enc_tier: int = int(enc.get("tier", 0))
	var enc_can_sprint: bool = bool(enc.get("can_sprint", true)) if not enc.is_empty() else true
	if Input.is_action_just_pressed("action_dodge") and not is_inventory_open and _patch_timer <= 0.0:
		if locomotion.try_start_dodge(direction, -_visuals.global_transform.basis.z, survival, enc_can_sprint):
			status_message.emit("Рывок!", 0.8)
			if SoundManager.instance != null:
				SoundManager.instance.play_2d("dodge_whoosh", -6.0, 0.08, 120)

	var horiz_vel: Vector3 = locomotion.compute_horizontal_velocity(
		velocity, direction, effective_speed, enc_tier, _liquid_type, delta)
	velocity.x = horiz_vel.x + _knockback.x
	velocity.z = horiz_vel.z + _knockback.z
	move_and_slide()
	_knockback = _knockback.move_toward(Vector3.ZERO, 14.0 * delta)

	# ══ Звук шагов (камень тихо / вода со всплеском) ══
	_update_footsteps(delta)

	# ══ Вращение камеры ══
	var key_rot: float = Input.get_axis("cam_rotate_left", "cam_rotate_right")
	if abs(key_rot) > 0.01:
		_camera_pivot.rotate_y(-key_rot * cam_rotate_speed * delta)

	if abs(_mouse_rotation) > 0.0001:
		_camera_pivot.rotate_y(_mouse_rotation)
		_mouse_rotation = 0.0

	# ══ Горячие клавиши слотов 1-5 — отмена патча при переключении ══
	var slot_changed: bool = false
	for i in range(5):
		if Input.is_action_just_pressed("hotbar_" + str(i + 1)):
			if inventory:
				inventory.select_slot(i)
				slot_changed = true
	if slot_changed and _patch_timer > 0.0:
		_patch_timer = 0.0
		action_progress.emit(0.0, "")
		status_message.emit("Заклеивание прервано!", 1.0)

	# ══ Батарея фонаря ══
	_tick_flashlight(delta)

	# ══ Наведение (Visuals в сторону курсора + ховер лута/предметов) ══
	_update_world_hover()
	var target_point: Vector3 = _get_target_point()
	if target_point != Vector3.ZERO:
		_rotate_visuals_toward(target_point, delta)

	var hovering_interactable: bool = _hovered_world_target != null and is_instance_valid(_hovered_world_target)
	var pointer_over_ui: bool = get_viewport().gui_get_hovered_control() != null
	var can_use_world_lmb: bool = not is_inventory_open and not pointer_over_ui and not hovering_interactable

	# ══ Использование расходников (ЛКМ just_pressed, не над UI и не по луту) ══
	var lmb_pressed: bool = can_use_world_lmb and Input.is_action_just_pressed("action_dig")
	if lmb_pressed and inventory and survival:
		_use_selected_item()

	# ══ Копание (ЛКМ held) — только TOOL_DRILL ══
	var is_digging: bool = can_use_world_lmb and Input.is_action_pressed("action_dig") \
		and world_manager != null and inventory \
		and inventory.get_selected_slot().get("item") \
		and inventory.get_selected_slot().item.item_type == 0
	var is_slagging: bool = not is_inventory_open and not pointer_over_ui and Input.is_action_pressed("action_slag") \
		and world_manager != null and inventory \
		and inventory.consume_slag(delta * slag_dump_speed)

	if is_digging:
		if survival and not survival.consume_battery(0.65 * _battery_mult() * _drill_battery_mult() * delta):
			if _last_warning_time + 2000 < Time.get_ticks_msec():
				status_message.emit("Батарея разряжена! Используй аккумулятор", 2.0)
				_last_warning_time = Time.get_ticks_msec()
			_dig_particles.emitting = false
		else:
			var dig_target: Vector3 = _get_dig_target()
			var can_rock = inventory.can_mine_rock()
			var can_ore = inventory.can_mine_ore()
			var dig_power: float = -dig_strength * delta
			if survival:
				dig_power *= survival.get_dig_multiplier() * _drill_speed_mult()
			var result: Dictionary = world_manager.apply_brush(dig_target, dig_radius, dig_power, -1, can_rock, can_ore)
			var rock_amt = result.get("rock_removed", 0) * slag_fill_mult
			var ore_d = result.get("ore_collected", {})
			_award_dig_xp(result.get("rock_removed", 0), ore_d)
			if rock_amt > 0:
				inventory.add_slag(rock_amt)
			for k in ore_d:
				if inventory.can_mine_ore():
					inventory.add_ore(k, ore_d[k] * ORE_INTAKE_RATE)
			if not ore_d.is_empty() and SoundManager.instance != null:
				SoundManager.instance.play_2d("ore_ping", -10.0, 0.14, 180)
			if result.get("blocked_rock", false) and Time.get_ticks_msec() - _last_warning_time > 1500:
				status_message.emit("Slag canister full or missing!", 2.0)
				_last_warning_time = Time.get_ticks_msec()
			if result.get("blocked_ore", false) and Time.get_ticks_msec() - _last_warning_time > 1500:
				status_message.emit("Ore canister full or missing!", 2.0)
				_last_warning_time = Time.get_ticks_msec()
			if rock_amt > 0 or ore_d.size() > 0:
				_dig_particles.global_position = Vector3(dig_target.x, 0.7, dig_target.z)
				_dig_particles.emitting = true
				if not ore_d.is_empty():
					_disin_is_ore = true
					_disin_color = _dig_chunk_color(ore_d)
				elif not _disin_active:
					_disin_is_ore = false
					_disin_color = _dig_chunk_color({})
			# Осколки породы/руды затягиваются в сопло дезинтегратора, пока идёт бурение
			_disin_active = true
			_disin_pos = dig_target

	elif is_slagging:
		var slag_target: Vector3 = _get_dig_target()
		var h_dist: float = Vector2(
			slag_target.x - global_position.x,
			slag_target.z - global_position.z).length()
		if h_dist >= slag_min_distance:
			world_manager.apply_brush(slag_target, slag_radius, slag_strength * delta, ChunkData.MaterialType.SLAG)
			_dig_particles.global_position = Vector3(slag_target.x, 0.7, slag_target.z)
			_dig_particles.emitting = true
	else:
		_dig_particles.emitting = false

	# ══ Лазерный пистолет ══
	_laser_cd = maxf(_laser_cd - delta, 0.0)
	if not is_inventory_open and _is_laser_selected():
		if can_use_world_lmb and Input.is_action_pressed("action_dig"):
			_try_fire_laser()
		if Input.is_action_just_pressed("weapon_reload"):
			_reload_laser()

	# ══ Огнемёт ══
	if not is_inventory_open and _is_flamethrower_selected():
		if can_use_world_lmb and Input.is_action_pressed("action_dig"):
			_tick_flamethrower(delta)
		else:
			_set_flame_active(false)
		if Input.is_action_just_pressed("weapon_reload"):
			_reload_flamethrower()
	elif _flame_particles != null and _flame_particles.emitting:
		_set_flame_active(false)

	# ══ Тикаем таймер заклеивания ══
	if _patch_timer > 0.0:
		_patch_timer -= delta
		var progress: float = clampf(1.0 - _patch_timer / 1.5, 0.0, 1.0)
		action_progress.emit(progress, "Заклеивание пробоины...")
		if _patch_timer <= 0.0:
			_patch_timer = 0.0
			action_progress.emit(0.0, "")
			if inventory and survival:
				var slot = inventory.get_selected_slot()
				if slot.get("item") and slot.item.item_type == 2 and survival.patch_breach():
					inventory.consume_selected()
					if SoundManager.instance != null:
						SoundManager.instance.play_2d("patch_apply", -5.0, 0.05, 120)
					status_message.emit("Пробоина заклеена!", 2.0)
				else:
					status_message.emit("Не удалось заклеить пробоину", 1.5)

	# ══ Всасывание породы дезинтегратором ══
	if _disintegrator_vfx:
		if _disin_active and _model_rig:
			_disintegrator_vfx.set_suction_state(
				true,
				_model_rig.get_drill_nozzle_world_pos(),
				Vector3(_disin_pos.x, 0.7, _disin_pos.z),
				_disin_color,
				_disin_is_ore
			)
		else:
			_disintegrator_vfx.set_suction_state(false, Vector3.ZERO, Vector3.ZERO)
		_disin_active = false

	# ══ Анимация модели (после расчёта бурения/огнемёта) ══
	if _model_rig:
		_model_rig.set_equipped_tool(_resolve_equipped_tool())
		_model_rig.update_animation_v2(
			delta,
			velocity,
			-_visuals.global_transform.basis.z,
			is_sprinting,
			is_on_floor(),
			velocity.y,
			is_digging,
			_flame_particles != null and _flame_particles.emitting,
			locomotion.is_dodging(),
			survival.is_exhausted if survival else false
		)

	# ══ Колбы за спиной: руда сверху, шлак снизу — по экипировке и заполнению ══
	if _model_rig and inventory:
		var ore_fill: Vector2 = inventory.get_ore_fill()
		var slag_fill: Vector2 = inventory.get_slag_fill()
		_model_rig.set_back_containers(
			inventory.ore_canister_slot.get("item") != null,
			ore_fill.x / maxf(ore_fill.y, 1.0),
			inventory.slag_canister_slot.get("item") != null,
			slag_fill.x / maxf(slag_fill.y, 1.0)
		)

	# ══ Лупы инструментов: бур и огнемёт ══
	if SoundManager.instance != null:
		SoundManager.instance.set_loop_active("drill", is_digging, 1.0)
		SoundManager.instance.set_loop_active("flamer", _flame_particles != null and _flame_particles.emitting, 1.0)


# ═══════════════════════════════════════════════════════════════
#  Вспомогательные методы
# ═══════════════════════════════════════════════════════════════

# ── Технический «чик-чик-щёлк»: перезарядка/замена блока питания ────
func _play_battery_click() -> void:
	if SoundManager.instance != null:
		SoundManager.instance.play_2d("battery_click_sequence", -3.0, 0.04, 150)


# ── Шаги: покрытие под ногами решает, какой звук играть ─────
func _update_footsteps(delta: float) -> void:
	if SoundManager.instance == null:
		return
	var horiz: float = Vector2(velocity.x, velocity.z).length()
	if not is_on_floor() or horiz < 0.4:
		_step_timer = 0.0
		return
	_step_timer -= delta
	if _step_timer > 0.0:
		return
	var sprinting: bool = survival.is_sprinting if survival else false
	_step_timer = 0.23 if sprinting else 0.34
	# Покрытие под ногами — тот же источник, что и пятна на шейдере пола
	var surf: GroundSurface.SurfaceType = GroundSurface.detect_surface(global_position, world_manager)
	SoundManager.instance.play_3d(
		GroundSurface.get_step_sound_id(surf), global_position, STEP_VOLUME_DB, 0.08, 120, world_manager != null)


# ── Точка прицела на плоскости y=0 ──────────────────────────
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
	var t: float = -from.y / dir.y
	_aim_world_pos = from + dir * t
	return _aim_world_pos


# ── Наведение курсора на трупы и предметы на полу ───────────
func _update_world_hover() -> void:
	if _camera == null:
		return
	# Если мышь сейчас над окном интерфейса — сбрасываем 3D-ховер
	if get_viewport().gui_get_hovered_control() != null:
		if _hovered_world_target != null:
			_hovered_world_target = null
			_hovered_in_range = false
			world_hover_changed.emit(null, false)
		return

	var mpos: Vector2 = get_viewport().get_mouse_position()
	var from: Vector3 = _camera.project_ray_origin(mpos)
	var to: Vector3 = from + _camera.project_ray_normal(mpos) * 60.0

	var query := PhysicsRayQueryParameters3D.create(from, to, 8)  # Layer 4: Pickups, Corpses & BaseStations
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

	_hovered_world_target = found
	_hovered_in_range = in_range
	world_hover_changed.emit(found, in_range)


# ── Точка копания/шлака в сторону Visuals ───────────────────
func _get_dig_target() -> Vector3:
	var forward_dir: Vector3 = -_visuals.global_transform.basis.z
	var pos: Vector3 = global_position + forward_dir * dig_range
	pos.y = 0.0
	return pos


# ── Плавный поворот Visuals в сторону цели ───────────────────
func _rotate_visuals_toward(target: Vector3, delta: float) -> void:
	var dir: Vector3 = target - _visuals.global_position
	dir.y = 0.0
	if dir.length_squared() < 0.01:
		return
	dir = dir.normalized()

	# DrillMesh смотрит в -Z, обе оси с минусом
	var target_angle: float = atan2(-dir.x, -dir.z)
	_visuals.global_rotation.y = lerp_angle(
		_visuals.global_rotation.y,
		target_angle,
		visuals_turn_speed * delta
	)


# ── Сбросить выделенный предмет ──────────────────────────────
func drop_selected_item() -> void:
	if not inventory or not world_manager: return
	var slot = inventory.get_selected_slot()
	var item = slot.get("item")
	if not item or not item.can_drop or slot.get("count", 0) <= 0: return

	var dir: Vector3 = -_visuals.global_transform.basis.z
	dir.y = 0.0
	dir = dir.normalized()
	var spawn_pos: Vector3 = global_position + dir * 0.65 + Vector3(0, 0.3, 0)

	var drop_meta: Dictionary = slot.get("meta", {}).duplicate() if slot.get("meta") else {}
	var vel: Vector3 = _compute_throw_velocity(spawn_pos, 2.0, _get_throw_item_weight(item, 1, drop_meta))
	if item.item_type == 1:
		if inventory.consume_selected():
			world_manager.spawn_flare(spawn_pos, vel)
			if SoundManager.instance != null:
				SoundManager.instance.play_3d("flare_ignite", spawn_pos, -4.0)
	else:
		if inventory.consume_selected():
			world_manager.spawn_pickup(item, 1, spawn_pos, vel, drop_meta)


# ── Бросить факел (встроенный вызов из копания) ──────────────
func _drop_flare() -> void:
	if not world_manager: return
	var dir: Vector3 = -_visuals.global_transform.basis.z
	dir.y = 0.0
	dir = dir.normalized()
	var spawn_pos: Vector3 = global_position + dir * 0.65 + Vector3(0, 0.3, 0)
	var vel: Vector3 = _compute_throw_velocity(spawn_pos, 1.2, FLARE_THROW_WEIGHT)
	world_manager.spawn_flare(spawn_pos, vel)
	if SoundManager.instance != null:
		SoundManager.instance.play_3d("flare_ignite", spawn_pos, -4.0)


# ═══════════════════════════════════════════════════════════════
#  Лазерный пистолет
# ═══════════════════════════════════════════════════════════════

# ── Полувысота капсулы игрока — отсчёт высоты вылета от пола ─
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


func _try_fire_laser() -> void:
	if _laser_cd > 0.0 or _patch_timer > 0.0: return
	if not inventory or not world_manager: return

	var bp_idx: int = inventory.get_hotbar_backpack_index(inventory.selected_index)
	if bp_idx == -1: return

	if not inventory.drain_pistol_shot(bp_idx, laser_cost_percent * _battery_mult()):
		_laser_cd = 0.4
		if Time.get_ticks_msec() - _last_warning_time > 1200:
			status_message.emit("Аккумулятор пистолета пуст! (R — перезарядка)", 1.5)
			_last_warning_time = Time.get_ticks_msec()
		return

	_laser_cd = laser_cooldown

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
		# Если под курсором нет моба — ведём в точку прицела на высоте боевого уровня
		var aim_target := Vector3(_aim_world_pos.x, combat_y, _aim_world_pos.z)
		var to_aim: Vector3 = aim_target - muzzle
		if to_aim.length_squared() > 0.01:
			shot_dir = to_aim.normalized()
		else:
			var flat_dir := Vector3(-_visuals.global_transform.basis.z.x, 0.0, -_visuals.global_transform.basis.z.z)
			shot_dir = flat_dir.normalized()

	var bolt := LaserBolt.new()
	# Ловкость: шанс крита (x2 урон) — цифра урона прилетит жёлтой с «!»
	var is_crit: bool = stats != null and stats.roll_crit()
	if is_crit:
		bolt.damage *= stats.get_crit_damage_mult()
	bolt.is_crit = is_crit
	world_manager.add_child(bolt)
	bolt.launch(muzzle, muzzle, shot_dir)
	if SoundManager.instance != null:
		SoundManager.instance.play_3d("laser_shot", muzzle, -4.0)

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

	var query := PhysicsRayQueryParameters3D.create(from, to, 16)  # Layer 5: Enemies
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
	var bp_idx: int = inventory.get_hotbar_backpack_index(inventory.selected_index)
	if bp_idx != -1 and inventory.reload_pistol(bp_idx):
		_play_battery_click()
		status_message.emit("Аккумулятор пистолета заменён", 1.5)
	else:
		status_message.emit("Нет более заряженного аккумулятора в рюкзаке", 1.5)


# ═══════════════════════════════════════════════════════════════
#  Динамит и огнемёт
# ═══════════════════════════════════════════════════════════════

func _is_dynamite_selected() -> bool:
	if not inventory: return false
	var slot = inventory.get_selected_slot()
	var it = slot.get("item")
	return it != null and it.item_type == ItemData.ItemType.DYNAMITE


func _throw_dynamite() -> void:
	if not world_manager or not inventory: return
	var slot = inventory.get_selected_slot()
	if not slot.get("item"): return
	var dir: Vector3 = -_visuals.global_transform.basis.z
	dir.y = 0.0
	dir = dir.normalized()
	var spawn_pos: Vector3 = global_position + dir * 0.65 + Vector3(0.0, 0.45, 0.0)
	var vel: Vector3 = _compute_throw_velocity(spawn_pos, 1.0,
		_get_throw_item_weight(slot.get("item") as ItemData, 1, slot.get("meta", {}) as Dictionary))
	if inventory.consume_selected():
		world_manager.spawn_dynamite(spawn_pos, vel)
		if SoundManager.instance != null:
			SoundManager.instance.play_3d("dynamite_fuse", spawn_pos, -4.0)
		status_message.emit("Динамит брошен! Фитиль 2.2 с", 1.3)


func _is_flamethrower_selected() -> bool:
	if not inventory: return false
	var slot = inventory.get_selected_slot()
	var it = slot.get("item")
	return it != null and it.item_type == ItemData.ItemType.FLAMETHROWER


func _set_flame_active(on: bool) -> void:
	if _flame_particles != null:
		_flame_particles.emitting = on
	if _flame_light != null:
		_flame_light.light_energy = 4.5 if on else 0.0


func _flamethrower_slot() -> int:
	return inventory.get_hotbar_backpack_index(inventory.selected_index)


func _tick_flamethrower(delta: float) -> void:
	if not inventory or not world_manager:
		return
	var bp_idx: int = _flamethrower_slot()
	if bp_idx == -1:
		_set_flame_active(false)
		return
	var slot: Dictionary = inventory.backpack_slots[bp_idx]
	var meta: Dictionary = slot.get("meta", {})
	var fuel: float = float(meta.get("charge", 0.0))
	if fuel <= 0.0:
		_set_flame_active(false)
		if Time.get_ticks_msec() - _last_warning_time > 1500:
			status_message.emit("Огнемёт пуст! (R — заправить Вязником)", 1.6)
			_last_warning_time = Time.get_ticks_msec()
		return

	meta["charge"] = maxf(fuel - flame_fuel_per_sec * delta, 0.0)
	inventory.inventory_changed.emit()
	_set_flame_active(true)
	# Струя вылетает из сопла модели огнемёта, а не из середины корпуса
	if _model_rig:
		var muzzle: Vector3 = _model_rig.get_flamer_muzzle_world_pos()
		if _flame_particles:
			_flame_particles.global_position = muzzle
		if _flame_light:
			_flame_light.global_position = muzzle + (-_visuals.global_transform.basis.z) * 0.8
	_damage_flame_cone(delta)


func _damage_flame_cone(delta: float) -> void:
	var forward: Vector3 = -_visuals.global_transform.basis.z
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
			e.call("take_damage", flame_dps * delta, Vector3.ZERO, e.global_position, HealthComponent.DamageType.FIRE)
		if e.has_method("apply_burn"):
			e.call("apply_burn", flame_burn_duration, flame_burn_dps)


func _reload_flamethrower() -> void:
	if not inventory:
		return
	var bp_idx: int = _flamethrower_slot()
	if bp_idx == -1:
		return
	var meta: Dictionary = inventory.backpack_slots[bp_idx].get("meta", {})
	var max_fuel: float = float(meta.get("max_charge", 100.0))
	var cur: float = float(meta.get("charge", 0.0))
	if cur >= max_fuel - 0.1:
		status_message.emit("Огнемёт уже полон", 1.5)
		return
	for i in range(inventory.BACKPACK_SIZE):
		var s: Dictionary = inventory.backpack_slots[i]
		var it: ItemData = s.get("item") as ItemData
		if it != null and it.id == "ore_vyaznik" and int(s.get("count", 0)) > 0:
			if not inventory.consume_from_slot("backpack", i, 1):
				continue
			_play_battery_click()
			var meta2: Dictionary = inventory.backpack_slots[bp_idx].get("meta", {})
			var cur2: float = float(meta2.get("charge", 0.0))
			meta2["charge"] = minf(max_fuel, cur2 + flame_refuel_amount)
			inventory.inventory_changed.emit()
			status_message.emit("Огнемёт заправлен Вязником (+%d%%)" % int(flame_refuel_amount), 1.6)
			return
	status_message.emit("Нужен Вязник в рюкзаке", 1.5)


# ═══════════════════════════════════════════════════════════════
#  Использование расходников
# ═══════════════════════════════════════════════════════════════

func _use_selected_item() -> void:
	if not inventory or not survival: return
	var slot = inventory.get_selected_slot()
	if not slot.get("item"): return

	var it: ItemData = slot.item
	var it_type: int = it.item_type

	match it_type:
		8:  # O2_TANK
			if inventory.quick_swap_equipment(inventory.get_hotbar_backpack_index(inventory.selected_index)):
				_play_battery_click()
				status_message.emit("Баллон O2 заменён!", 1.5)
			else:
				status_message.emit("Нет баллона в слоте экипировки", 1.5)

		3:  # BATTERY
			if inventory.quick_swap_equipment(inventory.get_hotbar_backpack_index(inventory.selected_index)):
				_play_battery_click()
				status_message.emit("Аккумулятор заменён!", 1.5)
			else:
				status_message.emit("Нет аккумулятора в слоте", 1.5)

		9:  # RATION
			if inventory.consume_selected():
				survival.restore_food_water(45.0, 5.0)
				status_message.emit("Паёк использован", 1.5)

		10:  # WATER_PACK
			if inventory.consume_selected():
				survival.restore_food_water(0.0, 50.0)
				status_message.emit("Вода выпита", 1.5)

		11:  # INJECTOR_ADRENALINE
			if inventory.consume_selected():
				if SoundManager.instance != null:
					SoundManager.instance.play_2d("injector_use", -5.0, 0.05, 120)
				survival.apply_buff("adrenaline", 45.0)
				status_message.emit("Адреналин: +скорость, +расход O2", 2.0)

		12:  # INJECTOR_COAGULANT
			if inventory.consume_selected():
				if SoundManager.instance != null:
					SoundManager.instance.play_2d("injector_use", -5.0, 0.05, 120)
				survival.apply_buff("coagulant", 60.0)
				status_message.emit("Коагулянт: утечка O2 замедлена", 2.0)

		ItemData.ItemType.DYNAMITE:
			_throw_dynamite()

		2:  # PATCH_KIT
			if survival.breaches > 0:
				if _patch_timer <= 0.0:
					_patch_timer = 1.5
					_patch_slot_index = inventory.selected_index
					status_message.emit("Заклеивание пробоины...", 1.5)
			else:
				status_message.emit("Нет пробоин для заклеивания", 1.5)


# ═══════════════════════════════════════════════════════════════
#  Фонарь и батарея
# ═══════════════════════════════════════════════════════════════

func _tick_flashlight(delta: float) -> void:
	var flash: SpotLight3D = _visuals.get_node_or_null("Flashlight") as SpotLight3D
	var spill: SpotLight3D = _visuals.get_node_or_null("FlashlightSpill") as SpotLight3D
	if not flash or not spill:
		return

	if not is_flashlight_on:
		flash.visible = false
		spill.visible = false
		return

	if not survival:
		return

	survival.consume_battery(0.06 * _battery_mult() * delta)

	var bat: float = survival.battery
	if bat <= 0.0:
		flash.visible = false
		spill.visible = false
	elif bat < 15.0:
		var flicker: float = 1.0 + sin(Time.get_ticks_msec() * 0.03) * 0.25
		flash.light_energy = _base_flash_energy * flicker * (bat / 15.0)
		spill.light_energy = _base_spill_energy * flicker * (bat / 15.0)
		flash.visible = true
		spill.visible = true
	elif _in_water_with_breach:
		var short_flicker: float = 0.25 if sin(Time.get_ticks_msec() * 0.045) > 0.35 else 1.0
		flash.visible = true
		spill.visible = true
		flash.light_energy = _base_flash_energy * short_flicker
		spill.light_energy = _base_spill_energy * short_flicker
	else:
		flash.visible = true
		spill.visible = true
		flash.light_energy = _base_flash_energy
		spill.light_energy = _base_spill_energy


# ═══════════════════════════════════════════════════════════════
#  Колбэки survival
# ═══════════════════════════════════════════════════════════════

func _on_player_died() -> void:
	# В шахте смерть обрабатывает координатор (цена смерти + двойник).
	if world_manager != null:
		player_died_in_mine.emit(global_position)
		return
	status_message.emit("Разгерметизация! Воскрешение у старта...", 3.0)
	global_position = Vector3(0, 0.8, 0)
	if survival:
		survival.reset_suit()


# Направление камеры — для компаса-маячка на HUD.
func get_camera_yaw() -> float:
	return _camera_pivot.global_rotation.y if _camera_pivot else 0.0


func _on_breaches_changed(count: int) -> void:
	if _leak_particles:
		_leak_particles.emitting = count > 0


func _check_battery_empty() -> void:
	pass  # вся логика уже в _tick_flashlight


# ── Прокачка: расход батареи и опыт за бурение ───────────────

# Цвет втягиваемых осколков: руда даёт свой цвет, порода — цвет биома.
func _dig_chunk_color(ore_collected: Dictionary) -> Color:
	for k in ore_collected.keys():
		var mat_id: int = int(k)
		if OreCatalog.ORE_DEFS.has(mat_id):
			return OreCatalog.ORE_DEFS[mat_id]["color"] as Color
	if world_manager and world_manager.biome:
		return world_manager.biome.rock_color
	return Color(0.68, 0.54, 0.38)


func _battery_mult() -> float:
	return stats.get_battery_drain_mult() if stats else 1.0


# Доля переносимого веса от лимита, который считается от Силы (20 кг + 3/ур.).
func _weight_ratio() -> float:
	if inventory == null:
		return 0.0
	var limit: float = stats.get_max_comfortable_weight() if stats else InventoryComponent.MAX_COMFORTABLE_WEIGHT
	return inventory.get_weight_ratio(limit)


# Тир бура (ProgressionManager): +22% скорость бурения и -10% расход батареи за тир.
func _drill_speed_mult() -> float:
	return progression.get_drill_speed_mult() if progression else 1.0


func _drill_battery_mult() -> float:
	return progression.get_drill_battery_mult() if progression else 1.0


# +1 XP за каждые 200 ед. снятой породы и +3..10 XP за каждый добытый тип руды.
func _award_dig_xp(rock_removed: float, ore_collected: Dictionary) -> void:
	if stats == null:
		return
	var gain: int = 0
	_dig_xp_accum += rock_removed
	while _dig_xp_accum >= 200.0:
		_dig_xp_accum -= 200.0
		gain += 1
	if not ore_collected.is_empty():
		gain += randi_range(3, 10) * ore_collected.size()
	if gain > 0:
		stats.add_xp(gain, "dig")


# ── Отталкивание (удары врагов) ──────────────────────────────
func apply_knockback(impulse: Vector3) -> void:
	_knockback += Vector3(impulse.x, 0.0, impulse.z)


# ── Тест: заспавнить врага перед собой ───────────────────────
func _debug_spawn_enemy(id: String) -> void:
	if not world_manager:
		return
	var d: Vector3 = -_visuals.global_transform.basis.z
	d.y = 0.0
	world_manager.spawn_enemy_at(global_position + d.normalized() * 9.0, "", id)
	status_message.emit("ТЕСТ: заспавнен " + id, 1.5)


# ── Масса бросаемого предмета (тара + содержимое канистры) ───
func _get_throw_item_weight(item: ItemData, count: int = 1, meta: Dictionary = {}) -> float:
	return InventoryComponent.compute_item_weight(item, count, meta)


# ── Какой инструмент держит диггер (для стойки модели) ──────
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
		_: return PlayerModelRig.EquippedTool.NONE


# ── Баллистическая скорость броска к курсору ────────────────
# Дальность ограничена Силой и массой предмета: файер летит далеко, полная
# канистра руды глухо плюхается почти под ноги.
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

	var g: float = float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8))
	var ratio: float = clampf(dist / maxf(eff_max_dist, 0.1), 0.0, 1.0)
	# Тяжёлые предметы бросаются ниже по дуге
	var heavy_arc: float = clampf(1.0 / (1.0 + maxf(0.0, item_weight_kg - 0.5) * 0.22), 0.55, 1.0)
	var v_y: float = lerpf(1.4, 4.0, ratio) * heavy_arc
	var drop_h: float = maxf(spawn_pos.y - 0.15, 0.0)
	var flight_time: float = (v_y + sqrt(v_y * v_y + 2.0 * g * drop_h)) / maxf(g, 0.1)
	var damp_comp: float = 1.0 + linear_damp_val * flight_time * 0.35
	var v_horiz: float = (dist / maxf(flight_time, 0.1)) * damp_comp
	return dir * v_horiz + Vector3.UP * v_y


# ── Принудительная регистрация Input Map ─────────────────────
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
		"action_dodge":     [["key", KEY_CTRL]],
		"cam_rotate_drag":  [["mouse", MOUSE_BUTTON_RIGHT]],
		"action_dig":       [["mouse", MOUSE_BUTTON_LEFT]],
		"action_slag":      [["key", KEY_V], ["mouse", MOUSE_BUTTON_MIDDLE]],
		"hotbar_1":         [["key", KEY_1]],
		"hotbar_2":         [["key", KEY_2]],
		"hotbar_3":         [["key", KEY_3]],
		"hotbar_4":         [["key", KEY_4]],
		"hotbar_5":         [["key", KEY_5]],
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
