
class_name PlayerModelRig extends Node3D
# Процедурная 3D-модель шахтёра-диггера с разделением таза и торса (Aim-Strafe),
# стойками (бег, бур, пистолет, огнемёт, присед, усталость) и моделями оружия в руках.
# Ориентация корня: лицо/прицел смотрит в -Z. Точка опоры (0, 0, 0) — под подошвами.

enum EquippedTool { NONE, DRILL, PISTOL, FLAMETHROWER, PICKAXE, ITEM }
enum ActionAnim { NONE, PATCH_SUIT, FIST_BUMP, DRINK_EAT, INJECT, O2_SWAP, O2_REMOVE, O2_INSTALL, PATCH_TEAMMATE }

var _action_anim: ActionAnim = ActionAnim.NONE
var _action_anim_t: float = 0.0

var _held_flare_rig: Dictionary = {}

const INJECT_CONTACT := 0.45
var _inject_arm := Vector3(0.29, 0.0, -0.29)
var _inject_fore := Vector3(0.91, 1.01, 0.0)
var _action_progress: float = 0.0
var _patch_stuck: Node3D
# Для каждой позы задаём отведение плеча (Z) и разворот предплечья (Y).
var _patch_hold := Vector2(-0.23, 0.84)
var _patch_reach := Vector2(0.31, -1.02)
var _patch_press := Vector2(0.20, -1.43)

const THROW_SWING_DUR: float = 0.30
var _throw_swing_t: float = 0.0

const MELEE_SWING_DUR: float = 0.34
var _melee_swing_t: float = 0.0
var _pickaxe_node: Node3D

var _hips: Node3D
var _torso: Node3D
var _head: Node3D
var _arm_l: Node3D
var _arm_r: Node3D
var _forearm_l: Node3D
var _forearm_r: Node3D
var _leg_l: Node3D
var _leg_r: Node3D
var _shin_l: Node3D
var _shin_r: Node3D

# Инструменты / оружие в правой руке
var _equipped_tool: EquippedTool = EquippedTool.NONE
var _pistol_node: Node3D
var _pistol_battery_node: Node3D
var _pistol_has_battery: bool = false
var _muzzle_point: Marker3D
var _muzzle_flash: MeshInstance3D

var _drill_node: Node3D
var _drill_bit: Node3D
var _drill_nozzle_point: Marker3D
var _drill_glow_mat: StandardMaterial3D

var _flamer_node: Node3D
var _flamer_muzzle_point: Marker3D
var _flamer_pilot_light: MeshInstance3D

var _pistol_equipped: bool = false
var _recoil: float = 0.0
var _flash_timer: float = 0.0
var _drill_spin: float = 0.0

var _held_item_node: Node3D
var _held_key: String = ""
var _held_item_requested: bool = false
var _held_bounds: AABB = AABB()
var _has_held_bounds: bool = false
const ThrowPlacement = preload("res://scripts/player/throw_placement.gd")
var _held_tip_mat: StandardMaterial3D   # только у файера
var _held_light: OmniLight3D            # только у файера

# ── Рюкзак и колбы-контейнеры за спиной (появляются по экипировке) ──
var _backpack_node: Node3D
var _ore_canister_node: Node3D
var _slag_canister_node: Node3D
var _ore_liquid_mesh: MeshInstance3D
var _slag_liquid_mesh: MeshInstance3D
var _ore_liquid_mat: StandardMaterial3D
var _slag_liquid_mat: StandardMaterial3D
var _ore_fill_ratio: float = 0.0
var _slag_fill_ratio: float = 0.0

var _walk_phase: float = 0.0
var _idle_phase: float = 0.0
var _was_on_floor: bool = true
var _land_dip: float = 0.0
var _is_dead_pose: bool = false
var _death_tween: Tween = null
var _suit_powered: bool = true

# ── Режим заражённого двойника ──
var _zombie_time: float = 0.0
var _zombie_twitch_t: float = 0.0
var _zombie_twitch_angle: Vector3 = Vector3.ZERO
var _bio_growths: Array[MeshInstance3D] = []

# Материалы
var _mat_yellow: StandardMaterial3D
var _mat_orange: StandardMaterial3D
var _mat_dark: StandardMaterial3D
var _mat_metal: StandardMaterial3D
var _mat_leather: StandardMaterial3D
var _mat_visor: StandardMaterial3D
var _mat_lamp: StandardMaterial3D
var _mat_screen_cyan: StandardMaterial3D
var _mat_screen_green: StandardMaterial3D
var _mat_led_red: StandardMaterial3D
var _mat_flame_orange: StandardMaterial3D
var _headlamp_material: StandardMaterial3D
var _headlamp_lens: MeshInstance3D


func _ready() -> void:
	process_priority = 100
	_init_materials()
	_build_rig()
	_build_headlamp()


func _build_headlamp() -> void:
	var head_parent: Node3D = _headlamp_parent()
	if head_parent == null:
		return
	var mount := Node3D.new()
	mount.name = "Headlamp"
	mount.transform = _headlamp_mount_transform()
	head_parent.add_child(mount)
	_headlamp_material = StandardMaterial3D.new()
	_headlamp_material.albedo_color = Color(0.25, 0.23, 0.18)
	_headlamp_material.emission = Color(1.0, 0.94, 0.82)
	_headlamp_lens = _add_sphere(mount, 0.026, Vector3(1.0, 1.0, 0.22), Vector3.ZERO, _headlamp_material)
	_headlamp_lens.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	set_headlamp_brightness(0.0)


func _headlamp_parent() -> Node3D:
	return _head


func _headlamp_mount_transform() -> Transform3D:
	return Transform3D(Basis.IDENTITY, Vector3(-0.22, 0.20, -0.095))


func sync_headlamp(flashlight: SpotLight3D, reference_energy: float) -> void:
	var brightness: float = 0.0
	if flashlight != null and flashlight.visible and reference_energy > 0.0:
		brightness = flashlight.light_energy / reference_energy
	set_headlamp_brightness(brightness)


func set_headlamp_brightness(brightness: float) -> void:
	if _headlamp_material == null:
		return
	var level: float = maxf(brightness, 0.0)
	_headlamp_material.emission_enabled = level > 0.0
	_headlamp_material.emission_energy_multiplier = 3.0 * level
	_headlamp_material.albedo_color = Color(0.25, 0.23, 0.18).lerp(Color(1.0, 0.94, 0.82), clampf(level, 0.0, 1.0))


func _init_materials() -> void:
	_mat_yellow = _make_mat(Color(0.90, 0.68, 0.14), 0.72, 0.05)
	_mat_orange = _make_mat(Color(0.84, 0.36, 0.10), 0.75, 0.05)
	_mat_dark = _make_mat(Color(0.18, 0.19, 0.21), 0.80, 0.15)
	_mat_metal = _make_mat(Color(0.40, 0.43, 0.47), 0.42, 0.55)
	_mat_leather = _make_mat(Color(0.28, 0.23, 0.18), 0.85, 0.05)
	_mat_visor = _make_mat(Color(0.06, 0.10, 0.13), 0.12, 0.75)

	_mat_lamp = _make_mat(Color(1.0, 0.95, 0.75), 0.2, 0.0)
	_mat_lamp.emission_enabled = true
	_mat_lamp.emission = Color(1.0, 0.90, 0.55)
	_mat_lamp.emission_energy_multiplier = 2.4

	_mat_screen_cyan = _make_mat(Color(0.35, 0.95, 1.0), 0.2, 0.0)
	_mat_screen_cyan.emission_enabled = true
	_mat_screen_cyan.emission = Color(0.25, 0.90, 1.0)
	_mat_screen_cyan.emission_energy_multiplier = 2.2

	_mat_screen_green = _make_mat(Color(0.45, 0.95, 0.45), 0.2, 0.0)
	_mat_screen_green.emission_enabled = true
	_mat_screen_green.emission = Color(0.35, 0.95, 0.40)
	_mat_screen_green.emission_energy_multiplier = 1.8

	_mat_led_red = _make_mat(Color(0.95, 0.25, 0.18), 0.3, 0.0)
	_mat_led_red.emission_enabled = true
	_mat_led_red.emission = Color(0.95, 0.20, 0.15)
	_mat_led_red.emission_energy_multiplier = 1.6

	_mat_flame_orange = _make_mat(Color(1.0, 0.52, 0.12), 0.25, 0.0)
	_mat_flame_orange.emission_enabled = true
	_mat_flame_orange.emission = Color(1.0, 0.42, 0.08)
	_mat_flame_orange.emission_energy_multiplier = 2.8

	_drill_glow_mat = _make_mat(Color(0.95, 0.62, 0.14), 0.3, 0.2)
	_drill_glow_mat.emission_enabled = true
	_drill_glow_mat.emission = Color(1.0, 0.55, 0.10)
	_drill_glow_mat.emission_energy_multiplier = 0.6

	# Базовая подсветка костюма включена; контроллер игрока гасит её без аккумулятора.
	_suit_powered = false
	set_suit_powered(true)


func _make_mat(col: Color, rough: float, metal: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.roughness = rough
	m.metallic = metal
	return m


func _add_box(parent: Node3D, sz: Vector3, pos: Vector3, mat: Material, rot_deg: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = sz
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	mi.rotation_degrees = rot_deg
	parent.add_child(mi)
	return mi


func _add_cyl(parent: Node3D, r_top: float, r_bot: float, h: float, pos: Vector3, mat: Material, rot_deg: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var mesh := CylinderMesh.new()
	mesh.top_radius = r_top
	mesh.bottom_radius = r_bot
	mesh.height = h
	mesh.radial_segments = 12
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	mi.rotation_degrees = rot_deg
	parent.add_child(mi)
	return mi


func _add_sphere(parent: Node3D, r: float, scl: Vector3, pos: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var mesh := SphereMesh.new()
	mesh.radius = r
	mesh.height = r * 2.0
	mesh.radial_segments = 14
	mesh.rings = 8
	mi.mesh = mesh
	mi.material_override = mat
	mi.scale = scl
	mi.position = pos
	parent.add_child(mi)
	return mi


func _build_rig() -> void:
	# ══ ТАЗ ══
	_hips = Node3D.new()
	_hips.name = "Hips"
	_hips.position = Vector3(0.0, 0.78, 0.0)
	add_child(_hips)

	_add_box(_hips, Vector3(0.42, 0.20, 0.28), Vector3.ZERO, _mat_orange)
	_add_box(_hips, Vector3(0.46, 0.07, 0.31), Vector3(0.0, 0.07, 0.0), _mat_dark)
	_add_box(_hips, Vector3(0.10, 0.08, 0.05), Vector3(0.0, 0.07, -0.16), _mat_metal)
	for sx in [-1.0, 1.0]:
		_add_box(_hips, Vector3(0.07, 0.13, 0.11), Vector3(sx * 0.25, 0.03, -0.02), _mat_dark)
		_add_box(_hips, Vector3(0.08, 0.12, 0.08), Vector3(sx * 0.12, 0.03, 0.17), _mat_dark)

	# ══ ТОРС ══
	_torso = Node3D.new()
	_torso.name = "Torso"
	_torso.position = Vector3(0.0, 0.10, 0.0)
	_hips.add_child(_torso)

	_add_box(_torso, Vector3(0.44, 0.22, 0.29), Vector3(0.0, 0.11, 0.0), _mat_orange)
	_add_box(_torso, Vector3(0.48, 0.24, 0.31), Vector3(0.0, 0.32, 0.0), _mat_yellow)
	for sx in [-1.0, 1.0]:
		_add_box(_torso, Vector3(0.05, 0.44, 0.33), Vector3(sx * 0.14, 0.22, 0.0), _mat_dark)
	_add_cyl(_torso, 0.19, 0.22, 0.10, Vector3(0.0, 0.46, 0.0), _mat_dark)
	_add_box(_torso, Vector3(0.32, 0.12, 0.10), Vector3(0.0, 0.43, 0.14), _mat_dark, Vector3(18, 0, 0))

	# Нагрудный пульт
	var chest := Node3D.new()
	chest.position = Vector3(0.0, 0.29, -0.18)
	_torso.add_child(chest)
	_add_box(chest, Vector3(0.24, 0.17, 0.07), Vector3.ZERO, _mat_metal)
	_add_box(chest, Vector3(0.10, 0.06, 0.02), Vector3(-0.045, 0.03, -0.035), _mat_screen_green)
	_add_box(chest, Vector3(0.05, 0.05, 0.02), Vector3(0.055, 0.03, -0.035), _mat_screen_cyan)
	_add_box(chest, Vector3(0.05, 0.05, 0.02), Vector3(0.055, -0.035, -0.035), _mat_screen_cyan)
	_add_box(chest, Vector3(0.03, 0.05, 0.02), Vector3(-0.07, -0.035, -0.035), _mat_led_red)

	# ══ РЮКЗАК И КОЛБЫ-КОНТЕЙНЕРЫ ЗА СПИНОЙ ══
	_build_backpack_and_canisters()

	# ══ ШЛЕМ / ГОЛОВА ══
	_head = Node3D.new()
	_head.name = "Head"
	_head.position = Vector3(0.0, 0.50, 0.0)
	_torso.add_child(_head)

	_add_sphere(_head, 0.20, Vector3(1.0, 1.05, 1.05), Vector3(0.0, 0.15, 0.0), _mat_yellow)
	_add_sphere(_head, 0.18, Vector3(0.95, 0.88, 0.55), Vector3(0.0, 0.15, -0.12), _mat_dark)
	_add_sphere(_head, 0.16, Vector3(0.92, 0.84, 0.50), Vector3(0.0, 0.15, -0.145), _mat_visor)
	for sx in [-1.0, 1.0]:
		_add_box(_head, Vector3(0.07, 0.09, 0.09), Vector3(sx * 0.22, 0.20, -0.03), _mat_metal)
		_add_cyl(_head, 0.03, 0.03, 0.02, Vector3(sx * 0.22, 0.20, -0.08), _mat_metal, Vector3(90, 0, 0))

	# ══ РУКИ ══
	_arm_l = _build_arm(false)
	_arm_l.position = Vector3(-0.30, 0.40, 0.0)
	_torso.add_child(_arm_l)

	_arm_r = _build_arm(true)
	_arm_r.position = Vector3(0.30, 0.40, 0.0)
	_torso.add_child(_arm_r)

	# ══ ОРУЖИЕ И ИНСТРУМЕНТЫ В РУКАХ ══
	_build_pistol()
	_build_drill()
	_build_flamethrower()
	_build_pickaxe()
	_build_held_item_root()
	_build_patch()

	# ══ НОГИ ══
	_leg_l = _build_leg(false)
	_leg_l.position = Vector3(-0.13, -0.06, 0.0)
	_hips.add_child(_leg_l)

	_leg_r = _build_leg(true)
	_leg_r.position = Vector3(0.13, -0.06, 0.0)
	_hips.add_child(_leg_r)


func _build_held_item_root() -> void:
	_held_item_node = Node3D.new()
	_held_item_node.name = "HeldItem"
	_held_item_node.position = Vector3(0.0, -0.25, -0.02)
	_held_item_node.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
	_held_item_node.visible = false
	_forearm_r.add_child(_held_item_node)


# Вызывается контроллером каждый кадр. Модель пересобирается только при смене предмета.
func set_held_item(item: ItemData, lit: bool = false, burn_left: float = -1.0) -> void:
	if _held_item_node == null:
		return
	var key: String = ""
	if item != null:
		key = "%s|%d" % [item.id, int(item.item_type)]
	if key != _held_key:
		_held_key = key
		_rebuild_held_item(item)
		_cache_held_bounds()
		if item != null:
			var injector := item.item_type in [ItemData.ItemType.INJECTOR_ADRENALINE, ItemData.ItemType.INJECTOR_COAGULANT]
			_held_item_node.rotation.x = -0.55 if injector else -PI / 2.0

	if not _held_flare_rig.is_empty():
		FlareVisual.apply_state(_held_flare_rig, lit, false, burn_left, 8.0)


func set_held_flare_upgrade(tier: int) -> void:
	if _held_flare_rig.is_empty() or int(_held_flare_rig.get("upgrade_tier", -1)) == tier:
		return
	var light := _held_flare_rig.get("light") as OmniLight3D
	if light != null:
		light.omni_range = FlareVisual.LIGHT_RANGE * ProgressionManager.flare_multiplier("light_range", tier)
		_held_flare_rig["base_energy"] = 2.4 * ProgressionManager.flare_multiplier("light_energy", tier)
		_held_flare_rig["upgrade_tier"] = tier


func _cache_held_bounds() -> void:
	_has_held_bounds = false
	var inverse: Transform3D = _held_item_node.global_transform.affine_inverse()
	for child in _held_item_node.find_children("*", "MeshInstance3D", true, false):
		var mesh := child as MeshInstance3D
		if mesh == null or not mesh.visible or mesh.mesh == null:
			continue
		var bounds: AABB = (inverse * mesh.global_transform) * mesh.get_aabb()
		_held_bounds = _held_bounds.merge(bounds) if _has_held_bounds else bounds
		_has_held_bounds = true


func _process(_delta: float) -> void:
	if _held_item_node == null:
		return
	_held_item_node.visible = _held_item_requested and is_held_item_clear()


func is_held_item_clear() -> bool:
	if not _held_item_requested or not _has_held_bounds or _held_item_node == null:
		return true
	var center: Vector3 = _held_item_node.to_global(_held_bounds.get_center())
	var scale_abs: Vector3 = _held_item_node.global_basis.get_scale().abs()
	var radius: float = maxf(0.01, (_held_bounds.size * scale_abs).length() * 0.5)
	var body_center: Vector3 = global_position + Vector3.UP * 0.8
	return ThrowPlacement.safe_position(self, center, body_center, radius) == center


func _rebuild_held_item(item: ItemData) -> void:
	_held_flare_rig.clear()
	for ch in _held_item_node.get_children():
		_held_item_node.remove_child(ch)
		ch.queue_free()
	_held_tip_mat = null
	_held_light = null
	if item == null:
		return

	var col: Color = item.icon_color
	var body := _make_mat(col, 0.6, 0.1)
	var p: Node3D = _held_item_node

	match item.item_type:
		ItemData.ItemType.FLARE:
			_held_flare_rig = FlareVisual.build_visual(p, 0.55, true, 2.4, false)
			var f_root := _held_flare_rig.get("root") as Node3D
			if f_root != null:
				f_root.position = Vector3(0.0, 0.02, -0.02)
				f_root.rotation_degrees = Vector3(90.0, 0.0, 0.0)
		ItemData.ItemType.DYNAMITE:
			_add_cyl(p, 0.032, 0.032, 0.20, Vector3(0.0, 0.02, -0.10), _make_mat(Color(0.8, 0.15, 0.1), 0.7, 0.0), Vector3(90, 0, 0))
			_add_cyl(p, 0.006, 0.006, 0.07, Vector3(0.0, 0.02, -0.235), _mat_dark, Vector3(90, 0, 0))
		ItemData.ItemType.WATER_PACK:
			_add_cyl(p, 0.045, 0.045, 0.14, Vector3(0.0, 0.02, -0.08), body, Vector3(90, 0, 0))
		ItemData.ItemType.O2_TANK:
			_add_cyl(p, 0.04, 0.04, 0.22, Vector3(0.0, 0.02, -0.12), body, Vector3(90, 0, 0))
			_add_cyl(p, 0.02, 0.02, 0.03, Vector3(0.0, 0.02, -0.25), _mat_metal, Vector3(90, 0, 0))
		ItemData.ItemType.INJECTOR_ADRENALINE, ItemData.ItemType.INJECTOR_COAGULANT:
			_add_cyl(p, 0.017, 0.017, 0.14, Vector3(0.0, 0.02, -0.09), _mat_metal, Vector3(90, 0, 0))
			_add_cyl(p, 0.019, 0.019, 0.07, Vector3(0.0, 0.02, -0.07), body, Vector3(90, 0, 0))
			_add_cyl(p, 0.004, 0.004, 0.05, Vector3(0.0, 0.02, -0.20), _mat_metal, Vector3(90, 0, 0))
		ItemData.ItemType.BATTERY:
			_add_box(p, Vector3(0.07, 0.10, 0.05), Vector3(0.0, 0.03, -0.06), body)
			_add_box(p, Vector3(0.03, 0.02, 0.03), Vector3(0.0, 0.03, -0.10), _mat_metal)
		ItemData.ItemType.RATION, ItemData.ItemType.PATCH_KIT:
			_add_box(p, Vector3(0.10, 0.05, 0.14), Vector3(0.0, 0.03, -0.08), body)
		_:
			_add_box(p, Vector3(0.09, 0.09, 0.09), Vector3(0.0, 0.03, -0.07), body)

# ═══════════════════════════════════════════════════════════════
#  Рюкзак и две колбы за спиной (спина — +Z, лицо — -Z)
# ═══════════════════════════════════════════════════════════════

func _build_backpack_and_canisters() -> void:
	# ── 1. Компактный рюкзак на спине (+Z) ──
	_backpack_node = Node3D.new()
	_backpack_node.name = "Backpack"
	_backpack_node.position = Vector3(0.03, 0.24, 0.20)
	_torso.add_child(_backpack_node)

	# Основной корпус ранца
	_add_box(_backpack_node, Vector3(0.28, 0.30, 0.14), Vector3.ZERO, _mat_leather)
	# Верхний клапан и передний карман
	_add_box(_backpack_node, Vector3(0.29, 0.07, 0.15), Vector3(0.0, 0.13, 0.005), _mat_dark)
	_add_box(_backpack_node, Vector3(0.22, 0.13, 0.05), Vector3(0.0, -0.05, 0.085), _mat_metal)
	# Плечевые лямки, уходящие вперёд к плечам торса
	for sx in [-1.0, 1.0]:
		_add_box(_backpack_node, Vector3(0.045, 0.03, 0.16), Vector3(sx * 0.10, 0.11, -0.10), _mat_dark)
	# Маленький зелёный индикатор статуса ранца
	_add_box(_backpack_node, Vector3(0.05, 0.025, 0.02), Vector3(0.0, 0.08, 0.075), _mat_screen_green)

	# ── 2. Верхняя колба (РУДА) — слева от ранца (-X), выше ──
	_ore_canister_node = _build_single_canister(
		"OreCanisterBack",
		Vector3(-0.27, 0.35, 0.20),
		Color(0.22, 0.86, 1.0),
		true
	)
	_ore_canister_node.visible = false

	# ── 3. Нижняя колба (ШЛАК) — слева от ранца (-X), ниже ──
	_slag_canister_node = _build_single_canister(
		"SlagCanisterBack",
		Vector3(-0.27, 0.12, 0.20),
		Color(0.95, 0.46, 0.12),
		false
	)
	_slag_canister_node.visible = false


func _build_single_canister(node_name: String, pos: Vector3, fill_col: Color, is_ore: bool) -> Node3D:
	var root := Node3D.new()
	root.name = node_name
	root.position = pos
	_torso.add_child(root)

	var glass_mat := StandardMaterial3D.new()
	glass_mat.albedo_color = Color(0.75, 0.88, 0.96, 0.26)
	glass_mat.roughness = 0.12
	glass_mat.metallic = 0.1
	glass_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA

	var liq_mat := StandardMaterial3D.new()
	liq_mat.albedo_color = fill_col
	liq_mat.roughness = 0.35
	liq_mat.metallic = 0.2 if is_ore else 0.05
	liq_mat.emission_enabled = true
	liq_mat.emission = fill_col
	liq_mat.emission_energy_multiplier = 1.4 if is_ore else 0.75

	# Верхняя и нижняя крышки колбы
	_add_cyl(root, 0.068, 0.068, 0.032, Vector3(0.0, 0.095, 0.0), _mat_metal)
	_add_cyl(root, 0.068, 0.068, 0.032, Vector3(0.0, -0.095, 0.0), _mat_metal)
	# Скоба крепления к ранцу
	_add_box(root, Vector3(0.14, 0.03, 0.04), Vector3(0.06, 0.0, 0.0), _mat_dark)

	# Столбик содержимого внутри колбы (высота 0.15 м)
	var liq := _add_cyl(root, 0.052, 0.052, 0.15, Vector3(0.0, -0.075, 0.0), liq_mat)
	liq.scale = Vector3(1.0, 0.01, 1.0)

	# Внешняя стеклянная оболочка
	_add_cyl(root, 0.060, 0.060, 0.165, Vector3.ZERO, glass_mat)

	if is_ore:
		_ore_liquid_mesh = liq
		_ore_liquid_mat = liq_mat
	else:
		_slag_liquid_mesh = liq
		_slag_liquid_mat = liq_mat

	return root


# Связка с инвентарём: колбы видны только при надетой канистре/баке
func get_dismemberable_parts() -> Array[Node3D]:
	# Только конечности/наросты. Торс, рюкзак и канистры на спине не трогаем.
	var out: Array[Node3D] = []
	for p in [_arm_l, _arm_r, _head]:
		if p != null and is_instance_valid(p):
			out.append(p)
	for g in _bio_growths:
		if g != null and is_instance_valid(g):
			out.append(g)
	return out


func set_back_containers(
	has_ore: bool,
	ore_ratio: float,
	has_slag: bool,
	slag_ratio: float,
	has_backpack: bool = true
) -> void:
	if _backpack_node:
		_backpack_node.visible = has_backpack
	if _ore_canister_node:
		_ore_canister_node.visible = has_ore
	_ore_fill_ratio = clampf(ore_ratio, 0.0, 1.0)

	if _slag_canister_node:
		_slag_canister_node.visible = has_slag
	_slag_fill_ratio = clampf(slag_ratio, 0.0, 1.0)

	_apply_canister_fill_visuals()


# Забрало шлема: мягкий голубой свет, пока в костюме есть рабочий аккумулятор
func set_visor_powered(powered: bool) -> void:
	set_suit_powered(powered)


# Полное питание костюма: при false гаснут все светящиеся элементы
# (забрало, фонари шлема, экраны груди/предплечья, диод, индикатор рюкзака).
func set_suit_powered(powered: bool) -> void:
	if _suit_powered == powered:
		return
	_suit_powered = powered

	if _mat_visor:
		if powered:
			_mat_visor.albedo_color = Color(0.14, 0.36, 0.48)
			_mat_visor.emission_enabled = true
			_mat_visor.emission = Color(0.28, 0.82, 1.0)
			_mat_visor.emission_energy_multiplier = 1.45
		else:
			_mat_visor.albedo_color = Color(0.06, 0.10, 0.13)
			_mat_visor.emission_enabled = false
			_mat_visor.emission_energy_multiplier = 0.0

	if _mat_lamp:
		_mat_lamp.albedo_color = Color(1.0, 0.95, 0.75) if powered else Color(0.22, 0.22, 0.24)
		_mat_lamp.emission_enabled = powered
		_mat_lamp.emission_energy_multiplier = 2.4 if powered else 0.0

	if _mat_screen_cyan:
		_mat_screen_cyan.albedo_color = Color(0.35, 0.95, 1.0) if powered else Color(0.08, 0.12, 0.14)
		_mat_screen_cyan.emission_enabled = powered
		_mat_screen_cyan.emission_energy_multiplier = 2.2 if powered else 0.0

	if _mat_screen_green:
		_mat_screen_green.albedo_color = Color(0.45, 0.95, 0.45) if powered else Color(0.08, 0.13, 0.09)
		_mat_screen_green.emission_enabled = powered
		_mat_screen_green.emission_energy_multiplier = 1.8 if powered else 0.0

	if _mat_led_red:
		_mat_led_red.albedo_color = Color(0.95, 0.25, 0.18) if powered else Color(0.18, 0.08, 0.08)
		_mat_led_red.emission_enabled = powered
		_mat_led_red.emission_energy_multiplier = 1.6 if powered else 0.0


func _apply_canister_fill_visuals() -> void:
	const MAX_BAR_H: float = 0.15
	const BOT_Y: float = -0.075
	if _ore_liquid_mesh:
		var r: float = maxf(_ore_fill_ratio, 0.02)
		_ore_liquid_mesh.scale = Vector3(1.0, r, 1.0)
		_ore_liquid_mesh.position.y = BOT_Y + (MAX_BAR_H * r) * 0.5
	if _slag_liquid_mesh:
		var r2: float = maxf(_slag_fill_ratio, 0.02)
		_slag_liquid_mesh.scale = Vector3(1.0, r2, 1.0)
		_slag_liquid_mesh.position.y = BOT_Y + (MAX_BAR_H * r2) * 0.5


func _build_arm(is_right: bool) -> Node3D:
	var arm := Node3D.new()
	var sx: float = 1.0 if is_right else -1.0

	var pad_rot := Vector3(0.0, 0.0, -sx * 22.0)
	if is_right:
		_add_box(arm, Vector3(0.18, 0.09, 0.21), Vector3(sx * 0.03, 0.04, 0.0), _mat_yellow, pad_rot)
		for i in range(-1, 2):
			_add_box(arm, Vector3(0.19, 0.095, 0.035), Vector3(sx * 0.03, 0.04, i * 0.065), _mat_dark, pad_rot)
	else:
		_add_box(arm, Vector3(0.18, 0.09, 0.21), Vector3(sx * 0.03, 0.04, 0.0), _mat_metal, pad_rot)

	_add_cyl(arm, 0.075, 0.068, 0.26, Vector3(sx * 0.03, -0.13, 0.0), _mat_yellow)

	var forearm := Node3D.new()
	forearm.position = Vector3(sx * 0.03, -0.26, 0.0)
	arm.add_child(forearm)
	_add_box(forearm, Vector3(0.10, 0.09, 0.11), Vector3(0.0, 0.0, 0.02), _mat_metal)
	_add_cyl(forearm, 0.068, 0.060, 0.22, Vector3(0.0, -0.11, 0.0), _mat_leather)

	if not is_right:
		_add_box(forearm, Vector3(0.08, 0.11, 0.04), Vector3(-0.05, -0.10, -0.02), _mat_dark)
		_add_box(forearm, Vector3(0.06, 0.08, 0.02), Vector3(-0.065, -0.10, -0.02), _mat_screen_cyan)

	_add_box(forearm, Vector3(0.09, 0.10, 0.10), Vector3(0.0, -0.25, 0.0), _mat_leather)

	if is_right:
		_forearm_r = forearm
	else:
		_forearm_l = forearm
	return arm


func _build_pistol() -> void:
	_pistol_node = Node3D.new()
	_pistol_node.name = "LaserPistol"
	_pistol_node.position = Vector3(0.0, -0.26, -0.02)
	_pistol_node.rotation_degrees = Vector3(0.0, 0.0, 0.0)
	_pistol_node.visible = false
	_forearm_r.add_child(_pistol_node)

	_add_box(_pistol_node, Vector3(0.055, 0.13, 0.07), Vector3(0.0, -0.01, 0.01), _mat_dark, Vector3(14.0, 0.0, 0.0))
	_add_box(_pistol_node, Vector3(0.075, 0.095, 0.28), Vector3(0.0, 0.065, -0.09), _mat_metal)
	_add_box(_pistol_node, Vector3(0.055, 0.025, 0.24), Vector3(0.0, 0.12, -0.09), _mat_dark)
	_add_box(_pistol_node, Vector3(0.082, 0.032, 0.14), Vector3(0.0, 0.07, -0.10), _mat_screen_cyan)
	_add_cyl(_pistol_node, 0.026, 0.028, 0.14, Vector3(0.0, 0.068, -0.28), _mat_dark, Vector3(90.0, 0.0, 0.0))
	_add_cyl(_pistol_node, 0.034, 0.034, 0.035, Vector3(0.0, 0.068, -0.34), _mat_metal, Vector3(90.0, 0.0, 0.0))

	_muzzle_point = Marker3D.new()
	_muzzle_point.name = "MuzzlePoint"
	_muzzle_point.position = Vector3(0.0, 0.068, -0.37)
	_pistol_node.add_child(_muzzle_point)

	_muzzle_flash = _add_sphere(_pistol_node, 0.065, Vector3(1.0, 1.0, 1.6), Vector3(0.0, 0.068, -0.38), _mat_screen_cyan)
	_muzzle_flash.visible = false
	_attach_pistol_model()


func _attach_pistol_model() -> void:
	var path := "res://assets/models/equipment/laser-pistol.glb"
	if not ResourceLoader.exists(path):
		return  # Сохраняем процедурный пистолет, если модель отсутствует.
	var packed := load(path) as PackedScene
	if packed == null:
		return
	var model := packed.instantiate() as Node3D
	if model == null:
		return
	for child in _pistol_node.get_children():
		if child is MeshInstance3D and child != _muzzle_flash:
			(child as MeshInstance3D).visible = false
	var holder := Node3D.new()
	holder.name = "PistolVisual"
	holder.rotation.y = PI / 2
	holder.scale = Vector3.ONE * 0.5
	holder.position = Vector3(0.0, 0.05, -0.165)
	_pistol_node.add_child(holder)
	model.name = "PistolModel"
	holder.add_child(model)
	var battery_path := "res://assets/models/equipment/battery.glb"
	if ResourceLoader.exists(battery_path):
		var battery_scene := load(battery_path) as PackedScene
		if battery_scene != null:
			_pistol_battery_node = battery_scene.instantiate() as Node3D
			if _pistol_battery_node != null:
				_pistol_battery_node.name = "PistolBattery"
				_pistol_battery_node.position = Vector3(-0.15, 0.0275756, 0.0)
				_pistol_battery_node.scale = Vector3.ONE * 0.14
				_pistol_battery_node.visible = _pistol_has_battery
				holder.add_child(_pistol_battery_node)
	_muzzle_point.position = Vector3(0.0, 0.125, -0.405)
	_muzzle_flash.position = Vector3(0.0, 0.125, -0.415)


func set_pistol_battery_visible(present: bool) -> void:
	_pistol_has_battery = present
	if is_instance_valid(_pistol_battery_node):
		_pistol_battery_node.visible = present


func _build_drill() -> void:
	_drill_node = Node3D.new()
	_drill_node.name = "BurrowingDrill"
	_drill_node.position = Vector3(-0.02, -0.17, -0.02)
	_drill_node.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
	_drill_node.visible = false
	_forearm_r.add_child(_drill_node)

	# Рукоятка и массивный жёлто-стальной корпус дезинтегратора
	_add_box(_drill_node, Vector3(0.06, 0.14, 0.08), Vector3(0.0, -0.02, 0.02), _mat_dark, Vector3(12.0, 0.0, 0.0))
	_add_box(_drill_node, Vector3(0.15, 0.15, 0.34), Vector3(0.0, 0.07, -0.10), _mat_yellow)
	_add_box(_drill_node, Vector3(0.16, 0.05, 0.26), Vector3(0.0, 0.14, -0.10), _mat_dark)
	# Боковая ручка для левой руки
	_add_cyl(_drill_node, 0.022, 0.022, 0.16, Vector3(-0.13, 0.06, -0.16), _mat_dark, Vector3(0.0, 0.0, 90.0))
	# Энергокольцо нагрева
	_add_cyl(_drill_node, 0.082, 0.082, 0.04, Vector3(0.0, 0.07, -0.28), _drill_glow_mat, Vector3(90.0, 0.0, 0.0))

	# Вращающийся буровой конус
	_drill_bit = Node3D.new()
	_drill_bit.name = "DrillBit"
	_drill_bit.position = Vector3(0.0, 0.07, -0.30)
	_drill_node.add_child(_drill_bit)
	_add_cyl(_drill_bit, 0.015, 0.072, 0.26, Vector3(0.0, 0.0, -0.13), _mat_metal, Vector3(90.0, 0.0, 0.0))
	_add_box(_drill_bit, Vector3(0.12, 0.022, 0.16), Vector3(0.0, 0.0, -0.09), _mat_dark)
	_add_box(_drill_bit, Vector3(0.022, 0.12, 0.16), Vector3(0.0, 0.0, -0.09), _mat_dark)

	# Точка сопла: сюда затягивается порода и руда
	_drill_nozzle_point = Marker3D.new()
	_drill_nozzle_point.name = "DrillNozzlePoint"
	_drill_nozzle_point.position = Vector3(0.0, 0.07, -0.45)
	_drill_node.add_child(_drill_nozzle_point)


func _build_flamethrower() -> void:
	_flamer_node = Node3D.new()
	_flamer_node.name = "Flamethrower"
	_flamer_node.position = Vector3(0.0, -0.26, -0.02)
	_flamer_node.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
	_flamer_node.visible = false
	_forearm_r.add_child(_flamer_node)

	# Рукоятка и корпус
	_add_box(_flamer_node, Vector3(0.06, 0.14, 0.08), Vector3(0.0, -0.02, 0.02), _mat_dark, Vector3(12.0, 0.0, 0.0))
	_add_box(_flamer_node, Vector3(0.11, 0.11, 0.34), Vector3(0.0, 0.07, -0.10), _mat_dark)
	# Оранжевый баллон топлива снизу
	_add_cyl(_flamer_node, 0.058, 0.058, 0.26, Vector3(0.0, -0.01, -0.16), _mat_orange, Vector3(90.0, 0.0, 0.0))
	# Длинный ствол + термокожух
	_add_cyl(_flamer_node, 0.032, 0.036, 0.34, Vector3(0.0, 0.08, -0.40), _mat_metal, Vector3(90.0, 0.0, 0.0))
	_add_cyl(_flamer_node, 0.044, 0.044, 0.14, Vector3(0.0, 0.08, -0.36), _mat_dark, Vector3(90.0, 0.0, 0.0))
	# Запальный огонёк у форсунки
	_flamer_pilot_light = _add_sphere(_flamer_node, 0.035, Vector3(1.0, 1.0, 1.3), Vector3(0.0, 0.05, -0.57), _mat_flame_orange)

	_flamer_muzzle_point = Marker3D.new()
	_flamer_muzzle_point.name = "FlamerMuzzlePoint"
	_flamer_muzzle_point.position = Vector3(0.0, 0.08, -0.60)
	_flamer_node.add_child(_flamer_muzzle_point)


func _build_pickaxe() -> void:
	_pickaxe_node = Node3D.new()
	_pickaxe_node.name = "PickaxeHatchet"
	_pickaxe_node.position = Vector3(0.0, -0.25, -0.02)
	_pickaxe_node.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
	_pickaxe_node.visible = false
	_forearm_r.add_child(_pickaxe_node)

	# Короткая прорезиненная рукоять
	_add_cyl(_pickaxe_node, 0.022, 0.025, 0.48, Vector3(0.0, 0.16, 0.0), _mat_leather)
	_add_cyl(_pickaxe_node, 0.028, 0.028, 0.09, Vector3(0.0, -0.03, 0.0), _mat_dark)
	# Стальной обух
	_add_box(_pickaxe_node, Vector3(0.055, 0.075, 0.10), Vector3(0.0, 0.37, 0.0), _mat_dark)
	# Передний клюв кирки (-Z)
	_add_box(_pickaxe_node, Vector3(0.028, 0.032, 0.18), Vector3(0.0, 0.355, -0.12), _mat_metal, Vector3(-16.0, 0.0, 0.0))
	# Заднее лезвие топорика (+Z)
	_add_box(_pickaxe_node, Vector3(0.018, 0.11, 0.12), Vector3(0.0, 0.365, 0.10), _mat_metal, Vector3(6.0, 0.0, 0.0))


func _build_patch() -> void:
	var clip_mat := _make_mat(Color(0.55, 0.58, 0.62), 0.35, 0.72)
	_patch_stuck = Node3D.new()
	_patch_stuck.name = "PatchStuck"
	_patch_stuck.position = Vector3(-0.02, 0.16, -0.163)
	_patch_stuck.visible = false
	_torso.add_child(_patch_stuck)

	_add_box(_patch_stuck, Vector3(0.135, 0.10, 0.012), Vector3(0.0, 0.0, 0.005), _mat_orange)
	_add_box(_patch_stuck, Vector3(0.105, 0.075, 0.012), Vector3(0.0, 0.0, -0.002), _mat_dark)
	for sx in [-1.0, 1.0]:
		var clip := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = 0.009
		cm.bottom_radius = 0.009
		cm.height = 0.020
		cm.radial_segments = 6
		clip.mesh = cm
		clip.material_override = clip_mat
		clip.rotation_degrees = Vector3(90.0, 0.0, 0.0)
		clip.position = Vector3(sx * 0.048, 0.0, -0.008)
		_patch_stuck.add_child(clip)
	_add_box(_patch_stuck, Vector3(0.020, 0.085, 0.004), Vector3(0.0, 0.0, -0.010), _mat_metal, Vector3(0.0, 0.0, 35.0))


func _build_leg(is_right: bool) -> Node3D:
	var leg := Node3D.new()
	var sx: float = 1.0 if is_right else -1.0

	_add_cyl(leg, 0.10, 0.085, 0.34, Vector3(0.0, -0.17, 0.0), _mat_orange)
	_add_box(leg, Vector3(0.06, 0.14, 0.11), Vector3(sx * 0.10, -0.16, 0.0), _mat_dark)

	var shin := Node3D.new()
	shin.position = Vector3(0.0, -0.34, 0.0)
	leg.add_child(shin)

	_add_box(shin, Vector3(0.13, 0.13, 0.06), Vector3(0.0, 0.0, -0.09), _mat_metal)
	_add_cyl(shin, 0.085, 0.075, 0.16, Vector3(0.0, -0.08, 0.0), _mat_orange)
	_add_cyl(shin, 0.082, 0.085, 0.22, Vector3(0.0, -0.25, 0.0), _mat_leather)
	_add_box(shin, Vector3(0.15, 0.09, 0.25), Vector3(0.0, -0.335, -0.045), _mat_leather)
	_add_box(shin, Vector3(0.16, 0.03, 0.26), Vector3(0.0, -0.365, -0.045), _mat_dark)

	if is_right:
		_shin_r = shin
	else:
		_shin_l = shin
	return leg


# ═══════════════════════════════════════════════════════════════
#  API инструментов и оружия
# ═══════════════════════════════════════════════════════════════
func set_equipped_tool(tool: EquippedTool) -> void:
	_equipped_tool = tool
	_pistol_equipped = (tool == EquippedTool.PISTOL)
	var show_tool: bool = (_action_anim == ActionAnim.NONE)
	if _pistol_node:
		_pistol_node.visible = show_tool and (tool == EquippedTool.PISTOL)
	if _drill_node:
		_drill_node.visible = show_tool and (tool == EquippedTool.DRILL)
	if _flamer_node:
		_flamer_node.visible = show_tool and (tool == EquippedTool.FLAMETHROWER)
	if _pickaxe_node:
		_pickaxe_node.visible = show_tool and (tool == EquippedTool.PICKAXE)
	if _held_item_node:
		_held_item_requested = _action_anim in [ActionAnim.PATCH_SUIT, ActionAnim.PATCH_TEAMMATE, ActionAnim.INJECT] or (show_tool and tool == EquippedTool.ITEM)
		_held_item_node.visible = _held_item_requested


func discard_injector(left: bool) -> RigidBody3D:
	if _action_anim != ActionAnim.INJECT or _held_item_node.get_child_count() == 0:
		return null
	# Только локальный визуальный эффект. Центр капсулы совпадает с серединой корпуса.
	var spent := RigidBody3D.new()
	spent.name = "SpentInjector"
	spent.top_level = true
	spent.collision_layer = 0
	spent.collision_mask = 3
	spent.continuous_cd = true
	var collider := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.019
	capsule.height = 0.20
	collider.shape = capsule
	collider.rotation.x = PI / 2.0
	spent.add_child(collider)
	var visual := _held_item_node.duplicate() as Node3D
	var center := Vector3(0, 0.02, -0.12)
	visual.transform = Transform3D(Basis.IDENTITY, -center)
	spent.add_child(visual)
	add_child(spent)
	spent.global_transform = _held_item_node.global_transform.translated_local(center).orthonormalized()
	var side := -1.0 if left else 1.0
	spent.linear_velocity = global_basis.orthonormalized() * Vector3(side * 1.45, 0.45, -1.1)
	spent.angular_velocity = global_basis.orthonormalized() * Vector3(8.0, side * 5.0, 3.0)
	spent.contact_monitor = true
	spent.max_contacts_reported = 1
	spent.create_tween().tween_callback(spent.queue_free).set_delay(15.0)
	return spent


func play_throw_swing() -> void:
	# Предмет выходит из руки в начале движения вперёд.
	_throw_swing_t = THROW_SWING_DUR * 0.75


func play_melee_swing() -> void:
	_melee_swing_t = MELEE_SWING_DUR


func set_action_anim(anim: ActionAnim, progress: float = 0.0) -> void:
	if _action_anim != anim:
		_action_anim = anim
		_action_anim_t = 0.0
	
	_action_progress = progress
	if _patch_stuck:
		_patch_stuck.visible = anim == ActionAnim.PATCH_SUIT and progress >= 0.58
	set_equipped_tool(_equipped_tool)


func set_pistol_equipped(equipped: bool) -> void:
	set_equipped_tool(EquippedTool.PISTOL if equipped else EquippedTool.NONE)


func play_pistol_recoil() -> void:
	_recoil = 0.26
	_flash_timer = 0.06
	if _muzzle_flash:
		_muzzle_flash.visible = true


func get_pistol_muzzle_world_pos() -> Vector3:
	if _muzzle_point and is_inside_tree():
		return _muzzle_point.global_position
	return global_position + Vector3(0.0, 1.0, 0.0)


func get_drill_nozzle_world_pos() -> Vector3:
	if _drill_nozzle_point and is_inside_tree():
		return _drill_nozzle_point.global_position
	return global_position + Vector3(0.0, 0.9, -0.6)


func get_flamer_muzzle_world_pos() -> Vector3:
	if _flamer_muzzle_point and is_inside_tree():
		return _flamer_muzzle_point.global_position
	return global_position + Vector3(0.0, 1.0, 0.0)


# ═══════════════════════════════════════════════════════════════
#  Заражённый двойник: лавкрафтовская фиолетовая раскраска и био-наросты
# ═══════════════════════════════════════════════════════════════
func apply_zombie_visuals() -> void:
	var suit := Color(0.18, 0.13, 0.25)       # выцветший обсидианово-фиолетовый
	var accent := Color(0.26, 0.16, 0.32)     # потемневший сливовый
	var dark := Color(0.08, 0.07, 0.12)       # глубокий индиго
	if _mat_yellow:
		_mat_yellow.albedo_color = _mat_yellow.albedo_color.lerp(suit, 0.84)
		_mat_yellow.roughness = 0.85
		_mat_yellow.metallic = 0.04
	if _mat_orange:
		_mat_orange.albedo_color = _mat_orange.albedo_color.lerp(accent, 0.82)
		_mat_orange.roughness = 0.88
	if _mat_dark:
		_mat_dark.albedo_color = _mat_dark.albedo_color.lerp(dark, 0.82)
		_mat_dark.roughness = 0.90
	if _mat_metal:
		_mat_metal.albedo_color = _mat_metal.albedo_color.lerp(Color(0.22, 0.18, 0.28), 0.72)
		_mat_metal.roughness = 0.84
		_mat_metal.metallic = 0.28
	if _mat_leather:
		_mat_leather.albedo_color = _mat_leather.albedo_color.lerp(Color(0.13, 0.10, 0.18), 0.80)
		_mat_leather.roughness = 0.90

	var eldritch_glow := Color(0.68, 0.28, 0.96)
	for m in [_mat_visor, _mat_screen_green, _mat_screen_cyan, _mat_lamp]:
		var sm := m as StandardMaterial3D
		if sm == null:
			continue
		sm.albedo_color = Color(0.18, 0.08, 0.28)
		sm.roughness = 0.30
		sm.emission_enabled = true
		sm.emission = eldritch_glow
		sm.emission_energy_multiplier = 1.75
	if _mat_led_red:
		_mat_led_red.albedo_color = Color(0.28, 0.08, 0.24)
		_mat_led_red.emission_enabled = true
		_mat_led_red.emission = Color(0.88, 0.22, 0.68)
		_mat_led_red.emission_energy_multiplier = 1.3

	_add_bio_growths()
	set_equipped_tool(EquippedTool.NONE)


func _add_bio_growths() -> void:
	if not _bio_growths.is_empty():
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = 0x5A0B1E
	var bio_mat := StandardMaterial3D.new()
	bio_mat.albedo_color = Color(0.26, 0.12, 0.38)
	bio_mat.roughness = 0.48
	bio_mat.metallic = 0.05
	bio_mat.emission_enabled = true
	bio_mat.emission = Color(0.58, 0.20, 0.88)
	bio_mat.emission_energy_multiplier = 0.75

	var specs: Array = [
		[_torso, Vector3(-0.13, 0.24, -0.17), 0.060],
		[_torso, Vector3(0.10, 0.36, -0.15), 0.052],
		[_arm_r, Vector3(0.06, -0.12, -0.05), 0.046],
		[_arm_r, Vector3(-0.02, -0.20, 0.06), 0.040],
		[_head, Vector3(-0.14, 0.22, 0.05), 0.045],
		[_head, Vector3(0.12, 0.30, 0.08), 0.040],
	]
	for spec in specs:
		var host: Node3D = spec[0] as Node3D
		if host == null:
			continue
		var base_r: float = float(spec[2])
		var scl := Vector3(
			rng.randf_range(0.80, 1.45),
			rng.randf_range(0.60, 1.35),
			rng.randf_range(0.80, 1.45)
		)
		var growth_pos: Vector3 = spec[1]
		var mi := _add_sphere(host, base_r, scl, growth_pos, bio_mat)
		_bio_growths.append(mi)


# ═══════════════════════════════════════════════════════════════
#  Неестественная походка, судороги и удары руками зомби
# ═══════════════════════════════════════════════════════════════
func update_zombie_animation(
	delta: float,
	horiz_speed: float,
	is_sprinting: bool,
	is_winding_up: bool,
	strike_timer: float
) -> void:
	if _hips == null:
		return
	_zombie_time += delta
	var t: float = _zombie_time
	var blend: float = clampf(14.0 * delta, 0.0, 1.0)

	# Периодические судорожные подёргивания головы и плеч
	_zombie_twitch_t -= delta
	if _zombie_twitch_t <= 0.0:
		_zombie_twitch_t = randf_range(0.55, 1.9)
		_zombie_twitch_angle = Vector3(
			randf_range(-0.28, 0.32),
			randf_range(-0.40, 0.40),
			randf_range(-0.48, 0.48)
		)

	var moving: bool = horiz_speed > 0.15
	var cycle_speed: float = (9.5 if is_sprinting else 4.2) if moving else 1.4
	_walk_phase += delta * cycle_speed
	var ph: float = _walk_phase

	# ── 1. Ноги: асимметричная хромая / волочащаяся походка ──
	if moving:
		var amp: float = 0.72 if is_sprinting else 0.48
		# Правая нога шагает рывком, левая волочится с задержкой и подвёрнута
		var r_hip: float = sin(ph) * amp
		var l_hip: float = sin(ph + PI - 0.55) * (amp * 0.55) - 0.14
		var r_knee: float = maxf(0.0, -cos(ph)) * (0.85 if is_sprinting else 0.55)
		var l_knee: float = 0.22 + maxf(0.0, cos(ph - 0.4)) * 0.30
		_leg_r.rotation.x = lerpf(_leg_r.rotation.x, r_hip, blend)
		_leg_r.rotation.z = lerpf(_leg_r.rotation.z, 0.08, blend)
		_shin_r.rotation.x = lerpf(_shin_r.rotation.x, -r_knee, blend)
		_leg_l.rotation.x = lerpf(_leg_l.rotation.x, l_hip, blend)
		_leg_l.rotation.z = lerpf(_leg_l.rotation.z, -0.18, blend) # подвёрнута наружу
		_shin_l.rotation.x = lerpf(_shin_l.rotation.x, -l_knee, blend)
	else:
		_leg_r.rotation.x = lerpf(_leg_r.rotation.x, 0.08, blend)
		_leg_l.rotation.x = lerpf(_leg_l.rotation.x, -0.12, blend)
		_leg_l.rotation.z = lerpf(_leg_l.rotation.z, -0.14, blend)
		_shin_r.rotation.x = lerpf(_shin_r.rotation.x, -0.12, blend)
		_shin_l.rotation.x = lerpf(_shin_l.rotation.x, -0.24, blend)

	# ── 2. Таз и торс: сутулость, перекос на бок, раскачивание ──
	var hunch: float = -0.38 if is_sprinting else -0.24
	var sway_z: float = sin(ph) * (0.16 if is_sprinting else 0.11) + 0.14 # постоянный перекос
	var twist_y: float = cos(ph) * (0.20 if moving else 0.06)
	_hips.position.y = lerpf(_hips.position.y, 0.78 - absf(sin(ph)) * 0.05, blend)
	_torso.rotation.x = lerpf(_torso.rotation.x, hunch, blend)
	_torso.rotation.z = lerpf(_torso.rotation.z, sway_z, blend)
	_torso.rotation.y = lerpf(_torso.rotation.y, twist_y, blend)

	# ── 3. Голова: неестественно сломана на плечо + редкие спазмы ──
	var head_target := Vector3(
		0.18 + sin(t * 2.3) * 0.08,
		sin(t * 1.7) * 0.15,
		-0.36 + sin(t * 1.3) * 0.06
	)
	if _zombie_twitch_t < 0.14:
		head_target += _zombie_twitch_angle
	_head.rotation.x = lerpf(_head.rotation.x, head_target.x, clampf(22.0 * delta, 0.0, 1.0))
	_head.rotation.y = lerpf(_head.rotation.y, head_target.y, clampf(22.0 * delta, 0.0, 1.0))
	_head.rotation.z = lerpf(_head.rotation.z, head_target.z, clampf(22.0 * delta, 0.0, 1.0))

	# ── 4. Руки: высокий замах → удар сверху вниз / зомби-вытягивание ──
	var arm_b: float = clampf(20.0 * delta, 0.0, 1.0)
	if is_winding_up:
		# Замах: обе руки резко задираются высоко над головой
		_arm_r.rotation.x = lerpf(_arm_r.rotation.x, 2.55, arm_b)
		_arm_r.rotation.z = lerpf(_arm_r.rotation.z, -0.35, arm_b)
		_forearm_r.rotation.x = lerpf(_forearm_r.rotation.x, 0.55, arm_b)
		_arm_l.rotation.x = lerpf(_arm_l.rotation.x, 2.35, arm_b)
		_arm_l.rotation.z = lerpf(_arm_l.rotation.z, 0.35, arm_b)
		_forearm_l.rotation.x = lerpf(_forearm_l.rotation.x, 0.65, arm_b)
		_torso.rotation.x = lerpf(_torso.rotation.x, 0.18, arm_b) # запрокидывается назад
	elif strike_timer > 0.0:
		# Удар: мощный взмах руками сверху вниз вперёд
		_arm_r.rotation.x = lerpf(_arm_r.rotation.x, 0.45, clampf(28.0 * delta, 0.0, 1.0))
		_arm_r.rotation.z = lerpf(_arm_r.rotation.z, 0.18, arm_b)
		_forearm_r.rotation.x = lerpf(_forearm_r.rotation.x, 0.20, arm_b)
		_arm_l.rotation.x = lerpf(_arm_l.rotation.x, 0.55, clampf(28.0 * delta, 0.0, 1.0))
		_arm_l.rotation.z = lerpf(_arm_l.rotation.z, -0.18, arm_b)
		_forearm_l.rotation.x = lerpf(_forearm_l.rotation.x, 0.25, arm_b)
		_torso.rotation.x = lerpf(_torso.rotation.x, -0.52, arm_b) # бросается вперёд
	elif is_sprinting:
		# Рывок: руки подняты вперёд и дёргаются в такт бегу
		_arm_r.rotation.x = lerpf(_arm_r.rotation.x, 1.45 + sin(ph) * 0.35, arm_b)
		_arm_r.rotation.z = lerpf(_arm_r.rotation.z, -0.22, arm_b)
		_forearm_r.rotation.x = lerpf(_forearm_r.rotation.x, 0.45, arm_b)
		_arm_l.rotation.x = lerpf(_arm_l.rotation.x, 1.35 - sin(ph) * 0.35, arm_b)
		_arm_l.rotation.z = lerpf(_arm_l.rotation.z, 0.26, arm_b)
		_forearm_l.rotation.x = lerpf(_forearm_l.rotation.x, 0.55, arm_b)
	else:
		# Шарканье: правая рука тянется вперёд выше, левая безвольно свисает/подёргивается
		_arm_r.rotation.x = lerpf(_arm_r.rotation.x, 1.05 + sin(ph * 0.7) * 0.16, arm_b)
		_arm_r.rotation.z = lerpf(_arm_r.rotation.z, -0.18, arm_b)
		_forearm_r.rotation.x = lerpf(_forearm_r.rotation.x, 0.42, arm_b)
		_arm_l.rotation.x = lerpf(_arm_l.rotation.x, 0.55 + cos(ph * 0.8) * 0.22, arm_b)
		_arm_l.rotation.z = lerpf(_arm_l.rotation.z, 0.28, arm_b)
		_forearm_l.rotation.x = lerpf(_forearm_l.rotation.x, 0.78, arm_b)


# Обратная совместимость со старым вызовом
func update_animation(delta: float, horiz_speed: float, is_sprinting: bool, on_floor: bool, vel_y: float) -> void:
	var fwd: Vector3 = -global_transform.basis.z
	fwd.y = 0.0
	var dir: Vector3 = fwd.normalized() if fwd.length_squared() > 0.001 else Vector3.FORWARD
	update_animation_v2(delta, dir * horiz_speed, dir, is_sprinting, on_floor, vel_y)


# ═══════════════════════════════════════════════════════════════
#  Новая процедурная анимация: Aim-Strafe + стойки + присед
# ═══════════════════════════════════════════════════════════════
func update_animation_v2(
	delta: float,
	move_vel: Vector3,
	aim_dir: Vector3,
	is_sprinting: bool,
	on_floor: bool,
	vel_y: float,
	is_drilling: bool = false,
	is_firing_flamer: bool = false,
	is_sneaking: bool = false,
	is_exhausted: bool = false
) -> void:
	if _hips == null:
		return
	if _is_dead_pose:
		return
	_recoil = lerpf(_recoil, 0.0, clampf(16.0 * delta, 0.0, 1.0))
	if _flash_timer > 0.0:
		_flash_timer -= delta
		if _flash_timer <= 0.0 and _muzzle_flash:
			_muzzle_flash.visible = false

	# Вращение и нагрев бура
	if _drill_bit:
		var target_spin: float = 28.0 if is_drilling else 0.0
		_drill_spin = lerpf(_drill_spin, target_spin, clampf(10.0 * delta, 0.0, 1.0))
		_drill_bit.rotation.z += _drill_spin * delta
	if _drill_glow_mat:
		_drill_glow_mat.emission_energy_multiplier = lerpf(
			_drill_glow_mat.emission_energy_multiplier,
			3.2 if is_drilling else 0.45,
			clampf(8.0 * delta, 0.0, 1.0)
		)

	if on_floor and not _was_on_floor:
		_land_dip = 0.10
	_was_on_floor = on_floor
	_land_dip = lerpf(_land_dip, 0.0, clampf(12.0 * delta, 0.0, 1.0))

	var blend: float = clampf(14.0 * delta, 0.0, 1.0)
	_idle_phase += delta * (3.8 if is_exhausted else 2.4)

	var mv := Vector3(move_vel.x, 0.0, move_vel.z)
	var horiz_speed: float = mv.length()
	var aim := Vector3(aim_dir.x, 0.0, aim_dir.z)
	if aim.length_squared() < 0.001:
		aim = -global_transform.basis.z
		aim.y = 0.0
	aim = aim.normalized()

	# ── 1. Разделение таза (ноги) и торса (прицел) ──
	var target_hips_yaw: float = 0.0
	var stride_sign: float = 1.0
	var backpedal_scale: float = 1.0

	if horiz_speed > 0.25:
		var move_n: Vector3 = mv / horiz_speed
		var aim_yaw: float = atan2(-aim.x, -aim.z)
		var move_yaw: float = atan2(-move_n.x, -move_n.z)
		var rel: float = angle_difference(aim_yaw, move_yaw)

		if absf(rel) > deg_to_rad(105.0):
			# Игрок пятится назад — ноги разворачиваются в обратную походку, не выворачиваясь
			stride_sign = -1.0
			backpedal_scale = 0.78
			var back_rel: float = angle_difference(aim_yaw, move_yaw + PI)
			target_hips_yaw = clampf(back_rel, -deg_to_rad(55.0), deg_to_rad(55.0))
		else:
			target_hips_yaw = clampf(rel, -deg_to_rad(72.0), deg_to_rad(72.0))

	_hips.rotation.y = lerp_angle(_hips.rotation.y, target_hips_yaw, clampf(12.0 * delta, 0.0, 1.0))
	var counter_torso_yaw: float = -_hips.rotation.y * 0.85

	# ── 2. Ноги и корпус ──
	if is_sneaking:
		# Присед: таз ниже на 0.14, корпус наклонён вперёд, шаг короткий и полусогнутый.
		var crouch_lean: float = 0.24 + _land_dip
		_torso.rotation.x = lerpf(_torso.rotation.x, crouch_lean, blend)
		_torso.rotation.y = lerpf(_torso.rotation.y, counter_torso_yaw, blend)
		if horiz_speed > 0.25:
			_walk_phase += delta * 7.8 * 0.65 * stride_sign
			var ss: float = sin(_walk_phase)
			var cc: float = cos(_walk_phase)
			var sbob: float = absf(ss) * 0.018
			_hips.position.y = lerpf(_hips.position.y, 0.78 - 0.14 - sbob - _land_dip, blend)
			_leg_l.rotation.x = lerpf(_leg_l.rotation.x, 0.18 + ss * 0.50 * 0.60, blend)
			_leg_r.rotation.x = lerpf(_leg_r.rotation.x, 0.18 - ss * 0.50 * 0.60, blend)
			_shin_l.rotation.x = lerpf(_shin_l.rotation.x, -0.30 - maxf(0.0, cc * stride_sign) * 0.42 * 0.60, blend)
			_shin_r.rotation.x = lerpf(_shin_r.rotation.x, -0.30 - maxf(0.0, -cc * stride_sign) * 0.42 * 0.60, blend)
		else:
			_hips.position.y = lerpf(_hips.position.y, 0.78 - 0.14 - _land_dip, blend)
			_leg_l.rotation.x = lerpf(_leg_l.rotation.x, 0.18, blend)
			_leg_r.rotation.x = lerpf(_leg_r.rotation.x, 0.18, blend)
			_shin_l.rotation.x = lerpf(_shin_l.rotation.x, -0.30, blend)
			_shin_r.rotation.x = lerpf(_shin_r.rotation.x, -0.30, blend)
	elif not on_floor:
		var rise: float = clampf(vel_y / 6.0, -1.0, 1.0)
		_hips.position.y = lerpf(_hips.position.y, 0.80, blend)
		_torso.rotation.x = lerpf(_torso.rotation.x, -0.14 if rise > 0.0 else 0.12, blend)
		_torso.rotation.y = lerpf(_torso.rotation.y, counter_torso_yaw, blend)
		_leg_l.rotation.x = lerpf(_leg_l.rotation.x, 0.45, blend)
		_leg_r.rotation.x = lerpf(_leg_r.rotation.x, -0.35, blend)
		_shin_l.rotation.x = lerpf(_shin_l.rotation.x, -0.65, blend)
		_shin_r.rotation.x = lerpf(_shin_r.rotation.x, -0.45, blend)
	elif horiz_speed > 0.25:
		var speed_norm: float = clampf(horiz_speed / 5.5, 0.45, 1.65)
		var freq: float = (11.5 if is_sprinting else 7.8) * clampf(speed_norm, 0.7, 1.35)
		var leg_amp: float = (0.78 if is_sprinting else 0.50) * backpedal_scale
		var bob_amp: float = 0.062 if is_sprinting else 0.030
		var forward_lean: float = (-0.24 if is_sprinting else -0.07) * stride_sign
		if is_exhausted:
			forward_lean -= 0.10

		_walk_phase += delta * freq * stride_sign
		var s: float = sin(_walk_phase)
		var c: float = cos(_walk_phase)
		var bob: float = absf(s) * bob_amp

		_hips.position.y = lerpf(_hips.position.y, 0.78 - bob - _land_dip, blend)
		_torso.rotation.x = lerpf(_torso.rotation.x, forward_lean, blend)
		_torso.rotation.y = lerpf(_torso.rotation.y, counter_torso_yaw + s * (0.10 if is_sprinting else 0.05), blend)

		_leg_l.rotation.x = lerpf(_leg_l.rotation.x, s * leg_amp, blend)
		_leg_r.rotation.x = lerpf(_leg_r.rotation.x, -s * leg_amp, blend)
		_shin_l.rotation.x = lerpf(_shin_l.rotation.x, -maxf(0.0, c * stride_sign) * (0.72 if is_sprinting else 0.42), blend)
		_shin_r.rotation.x = lerpf(_shin_r.rotation.x, -maxf(0.0, -c * stride_sign) * (0.72 if is_sprinting else 0.42), blend)
	else:
		var breath_amp: float = 0.022 if is_exhausted else 0.012
		var breath: float = sin(_idle_phase) * breath_amp
		_hips.position.y = lerpf(_hips.position.y, 0.78 + breath - _land_dip, blend)
		_torso.rotation.x = lerpf(_torso.rotation.x, -0.10 if is_exhausted else 0.0, blend)
		_torso.rotation.y = lerpf(_torso.rotation.y, counter_torso_yaw, blend)

		_leg_l.rotation.x = lerpf(_leg_l.rotation.x, 0.0, blend)
		_leg_r.rotation.x = lerpf(_leg_r.rotation.x, 0.0, blend)
		_shin_l.rotation.x = lerpf(_shin_l.rotation.x, 0.0, blend)
		_shin_r.rotation.x = lerpf(_shin_r.rotation.x, 0.0, blend)

	# Голова мягко докручивает остаток угла на курсор
	_head.rotation.y = lerpf(_head.rotation.y, -(_hips.rotation.y + _torso.rotation.y), clampf(16.0 * delta, 0.0, 1.0))

	# ── 3. Стойки рук: приоритет у анимации применения предмета ──
	var arm_blend: float = clampf(20.0 * delta, 0.0, 1.0)
	var sway_scale: float = 0.30 if _equipped_tool != EquippedTool.NONE else 1.0
	var sway: float = (sin(_walk_phase) * 0.04 if horiz_speed > 0.25 else sin(_idle_phase) * 0.015) * sway_scale

	# Наклон головы «вниз, на руки» нужен только во время возни предметами
	if _action_anim not in [ActionAnim.PATCH_SUIT, ActionAnim.PATCH_TEAMMATE, ActionAnim.INJECT]:
		_forearm_l.rotation.y = lerpf(_forearm_l.rotation.y, 0.0, arm_blend)
		_forearm_r.rotation.y = lerpf(_forearm_r.rotation.y, 0.0, arm_blend)
	if _action_anim == ActionAnim.NONE:
		_head.rotation.x = lerpf(_head.rotation.x, 0.0, clampf(10.0 * delta, 0.0, 1.0))

	if _action_anim != ActionAnim.NONE:
		_action_anim_t += delta
		_animate_action_hands(delta, arm_blend)
		return

	if _throw_swing_t > 0.0:
		_throw_swing_t = maxf(_throw_swing_t - delta, 0.0)
		_animate_throw_swing(delta)
		return

	if _melee_swing_t > 0.0:
		_melee_swing_t = maxf(_melee_swing_t - delta, 0.0)
		_animate_melee_swing(delta)
		return

	match _equipped_tool:
		EquippedTool.PISTOL:
			var stride: float = smoothstep(0.25, 2.5, horiz_speed) if on_floor else 0.0
			var run: float = stride if is_sprinting else 0.0
			var step_swing: float = sin(_walk_phase) * stride
			var recoil_pitch: float = _recoil * 0.28
			var shoulder: float = 0.62 - 0.14 * stride - 0.30 * run
			_arm_r.rotation.x = lerpf(_arm_r.rotation.x, shoulder + step_swing * 0.06 + sway + recoil_pitch, arm_blend)
			_arm_r.rotation.z = lerpf(_arm_r.rotation.z, 0.24, arm_blend)
			_forearm_r.rotation.x = lerpf(_forearm_r.rotation.x, 0.93 + 0.19 * run + recoil_pitch * 0.35, arm_blend)
			_animate_weapon_free_arm(stride, run, arm_blend)

		EquippedTool.ITEM:
			_arm_r.rotation.x = lerpf(_arm_r.rotation.x, 0.95 + sway, arm_blend)
			_arm_r.rotation.z = lerpf(_arm_r.rotation.z, -0.14, arm_blend)
			_forearm_r.rotation.x = lerpf(_forearm_r.rotation.x, 1.25, arm_blend)
			_animate_free_left_arm(horiz_speed, is_sprinting, blend)

		EquippedTool.DRILL:
			var stride: float = smoothstep(0.25, 2.5, horiz_speed) if on_floor else 0.0
			var run: float = stride if is_sprinting and not is_drilling else 0.0
			var bob: float = cos(_walk_phase * 2.0) * stride * (0.025 + 0.02 * run)
			var vibration: float = sin(_idle_phase * 26.0) * 0.025 if is_drilling else 0.0
			var lift: float = 0.22 if is_drilling else -0.08 * stride - 0.12 * run
			var shoulder: float = 0.25 + lift + bob + sway + vibration
			_arm_r.rotation.x = lerpf(_arm_r.rotation.x, shoulder, arm_blend)
			_arm_r.rotation.z = lerpf(_arm_r.rotation.z, 0.27, arm_blend)
			_forearm_r.rotation.x = lerpf(_forearm_r.rotation.x, 1.30 + 0.16 * run - vibration, arm_blend)
			_animate_weapon_free_arm(stride, stride if is_sprinting else 0.0, arm_blend)

		EquippedTool.FLAMETHROWER:
			var fl_vib: float = sin(Time.get_ticks_msec() * 0.07) * 0.03 if is_firing_flamer else 0.0
			var fl_rx: float = (1.42 if is_firing_flamer else (0.72 if is_sprinting else 1.25)) - _torso.rotation.x + fl_vib + sway
			_arm_r.rotation.x = lerpf(_arm_r.rotation.x, fl_rx, arm_blend)
			_arm_r.rotation.z = lerpf(_arm_r.rotation.z, -0.06, blend)
			_forearm_r.rotation.x = lerpf(_forearm_r.rotation.x, 0.14, arm_blend)
			_arm_l.rotation.x = lerpf(_arm_l.rotation.x, fl_rx - 0.10, arm_blend)
			_arm_l.rotation.z = lerpf(_arm_l.rotation.z, 0.24, blend)
			_forearm_l.rotation.x = lerpf(_forearm_l.rotation.x, 0.40, arm_blend)

		EquippedTool.PICKAXE:
			_arm_r.rotation.x = lerpf(_arm_r.rotation.x, 0.48 + sway, arm_blend)
			_arm_r.rotation.z = lerpf(_arm_r.rotation.z, -0.18, arm_blend)
			_forearm_r.rotation.x = lerpf(_forearm_r.rotation.x, 0.85, arm_blend)
			_animate_free_left_arm(horiz_speed, is_sprinting, blend)

		_:
			if is_sneaking:
				# Крадучись — прижатая стойка: свободные руки компактно у корпуса, без размаха.
				_arm_l.rotation.x = lerpf(_arm_l.rotation.x, 0.42, blend)
				_arm_l.rotation.z = lerpf(_arm_l.rotation.z, 0.18, blend)
				_forearm_l.rotation.x = lerpf(_forearm_l.rotation.x, 0.78, blend)
				_arm_r.rotation.x = lerpf(_arm_r.rotation.x, 0.42, blend)
				_arm_r.rotation.z = lerpf(_arm_r.rotation.z, -0.18, blend)
				_forearm_r.rotation.x = lerpf(_forearm_r.rotation.x, 0.78, blend)
			else:
				_animate_free_left_arm(horiz_speed, is_sprinting, blend)
				_animate_free_right_arm(horiz_speed, is_sprinting, blend)


func _animate_weapon_free_arm(stride: float, run: float, arm_blend: float) -> void:
	var step_swing: float = sin(_walk_phase) * stride
	_arm_l.rotation.x = lerpf(_arm_l.rotation.x, 0.08 - step_swing * (0.24 + 0.27 * run), arm_blend)
	_arm_l.rotation.z = lerpf(_arm_l.rotation.z, -0.09, arm_blend)
	_forearm_l.rotation.x = lerpf(_forearm_l.rotation.x, 0.25 + 0.18 * stride + 0.45 * run, arm_blend)


func _animate_free_left_arm(horiz_speed: float, is_sprinting: bool, blend: float) -> void:
	if horiz_speed > 0.25:
		var amp: float = (0.28 if is_sprinting else 0.16) if _equipped_tool != EquippedTool.NONE else (0.72 if is_sprinting else 0.38)
		_arm_l.rotation.x = lerpf(_arm_l.rotation.x, -sin(_walk_phase) * amp, blend)
		_arm_l.rotation.z = lerpf(_arm_l.rotation.z, -0.10, blend)
		_forearm_l.rotation.x = lerpf(_forearm_l.rotation.x, (0.22 if is_sprinting else 0.12) if _equipped_tool != EquippedTool.NONE else (0.55 if is_sprinting else 0.25), blend)
	else:
		_arm_l.rotation.x = lerpf(_arm_l.rotation.x, 0.0, blend)
		_arm_l.rotation.z = lerpf(_arm_l.rotation.z, -0.08, blend)
		_forearm_l.rotation.x = lerpf(_forearm_l.rotation.x, 0.14, blend)


func _animate_free_right_arm(horiz_speed: float, is_sprinting: bool, blend: float) -> void:
	if horiz_speed > 0.25:
		var amp: float = (0.28 if is_sprinting else 0.16) if _equipped_tool != EquippedTool.NONE else (0.72 if is_sprinting else 0.38)
		_arm_r.rotation.x = lerpf(_arm_r.rotation.x, sin(_walk_phase) * amp, blend)
		_arm_r.rotation.z = lerpf(_arm_r.rotation.z, 0.10, blend)
		_forearm_r.rotation.x = lerpf(_forearm_r.rotation.x, (0.38 if is_sprinting else 0.20) if _equipped_tool != EquippedTool.NONE else (0.55 if is_sprinting else 0.25), blend)
	else:
		_arm_r.rotation.x = lerpf(_arm_r.rotation.x, 0.0, blend)
		_arm_r.rotation.z = lerpf(_arm_r.rotation.z, 0.08, blend)
		_forearm_r.rotation.x = lerpf(_forearm_r.rotation.x, 0.14, blend)


# ═══════════════════════════════════════════════════════════════
#  Весёлые процедурные анимации применения предметов
# ═══════════════════════════════════════════════════════════════
func _animate_patch(p: float, blend: float) -> void:
	var present := smoothstep(0.0, 0.19, p)
	var reach := smoothstep(0.07, 0.29, p)
	var peel := smoothstep(0.33, 0.46, p)
	var press := smoothstep(0.45, 0.59, p)
	var release := smoothstep(0.82, 0.91, p)
	var lower := smoothstep(0.88, 1.0, p)
	var rub := sin(smoothstep(0.61, 0.81, p) * TAU)

	var kit_arm := Vector3(0.95, 0.0, -0.14)
	var kit_fore := Vector3(1.25, 0.0, 0.0)
	var arm_r := kit_arm.lerp(Vector3(0.72, 0.0, _patch_hold.x), present)
	var fore_r := kit_fore.lerp(Vector3(1.20, _patch_hold.y, 0.0), present)
	arm_r = arm_r.lerp(Vector3(0.21, 0.0, 0.23), peel)
	fore_r = fore_r.lerp(Vector3(1.10, 0.12, 0.0), peel)
	_arm_r.rotation = _arm_r.rotation.lerp(arm_r.lerp(kit_arm, lower), blend)
	_forearm_r.rotation = _forearm_r.rotation.lerp(fore_r.lerp(kit_fore, lower), blend)

	var free_arm := Vector3(0.0, 0.0, -0.08)
	var free_fore := Vector3(0.14, 0.0, 0.0)
	var arm_l := free_arm.lerp(Vector3(0.93, 0.0, _patch_reach.x), reach)
	var fore_l := free_fore.lerp(Vector3(1.14, _patch_reach.y, 0.0), reach)
	arm_l = arm_l.lerp(Vector3(0.91, 0.0, -0.14), peel)
	fore_l = fore_l.lerp(Vector3(1.49, -0.77, 0.0), peel)
	arm_l = arm_l.lerp(Vector3(0.61, 0.0, _patch_press.x + 0.09 * rub), press)
	fore_l = fore_l.lerp(Vector3(1.37 + 0.04 * rub, _patch_press.y, 0.0), press)
	arm_l = arm_l.lerp(Vector3(0.75, 0.0, -0.27), release)
	fore_l = fore_l.lerp(Vector3(1.20, -0.57, 0.0), release)
	_arm_l.rotation = _arm_l.rotation.lerp(arm_l.lerp(free_arm, lower), blend)
	_forearm_l.rotation = _forearm_l.rotation.lerp(fore_l.lerp(free_fore, lower), blend)
	_head.rotation.x = lerpf(_head.rotation.x, -(0.25 * present + 0.09 * press) * (1.0 - lower), blend)


# Снять подложку, вытянуть обе руки к напарнику и разгладить края.
func _animate_patch_teammate(p: float, blend: float) -> void:
	var lift := smoothstep(0.0, 0.18, p) * (1.0 - smoothstep(0.88, 1.0, p))
	var reach := smoothstep(0.22, 0.48, p) * (1.0 - smoothstep(0.82, 0.96, p))
	var press := sin(TAU * 2.0 * smoothstep(0.48, 0.82, p)) * reach
	var right := Vector3(0.78, 0.0, -0.18).lerp(Vector3(1.48 + 0.05 * press, 0.0, -0.12), reach)
	var left := Vector3(0.88, 0.0, 0.26).lerp(Vector3(1.33, 0.0, 0.15 + 0.13 * press), reach)
	_arm_r.rotation = _arm_r.rotation.lerp(right * lift, blend)
	_arm_l.rotation = _arm_l.rotation.lerp(left * lift, blend)
	_forearm_r.rotation = _forearm_r.rotation.lerp(Vector3(1.2 - reach, 0.36 * (1.0 - reach), 0.0) * lift, blend)
	_forearm_l.rotation = _forearm_l.rotation.lerp(Vector3(1.22 - 0.87 * reach, -0.65 + 0.42 * reach, 0.0) * lift, blend)
	_head.rotation.x = lerpf(_head.rotation.x, -0.25 * lift + 0.18 * reach, blend)


func _animate_action_hands(_delta: float, blend: float) -> void:
	var t: float = _action_anim_t
	match _action_anim:
		ActionAnim.PATCH_TEAMMATE:
			_animate_patch_teammate(_action_progress, blend)

		ActionAnim.PATCH_SUIT:
			_animate_patch(_action_progress, blend)

		ActionAnim.O2_SWAP, ActionAnim.O2_REMOVE, ActionAnim.O2_INSTALL:
			_animate_o2_service(_action_progress, blend)

		ActionAnim.FIST_BUMP:
			_animate_fist_bump(t, blend)

		ActionAnim.DRINK_EAT:
			# Правая рука подносит еду/воду к шлему, левая на поясе
			var sip: float = 0.5 + 0.5 * sin(t * 8.0)
			_arm_r.rotation.x = lerpf(_arm_r.rotation.x, 1.55 + sip * 0.32, blend)
			_arm_r.rotation.z = lerpf(_arm_r.rotation.z, -0.32, blend)
			_forearm_r.rotation.x = lerpf(_forearm_r.rotation.x, 1.25 + sip * 0.18, blend)

			_arm_l.rotation.x = lerpf(_arm_l.rotation.x, 0.25, blend)
			_arm_l.rotation.z = lerpf(_arm_l.rotation.z, -0.30, blend)
			_forearm_l.rotation.x = lerpf(_forearm_l.rotation.x, 0.75, blend)
			_head.rotation.x = lerpf(_head.rotation.x, 0.12 + sip * 0.14, blend)

		ActionAnim.INJECT:
			_animate_injection(_action_progress, blend)


func _animate_fist_bump(t: float, blend: float) -> void:
		# Весёлый стук кулак об кулак (левая держит, правая бодро постукивает сверху)
		var knock: float = sin(t * 16.0)
		var hit_up: float = maxf(0.0, knock)
		_arm_l.rotation.x = lerpf(_arm_l.rotation.x, 1.05 - hit_up * 0.08, blend)
		_arm_l.rotation.z = lerpf(_arm_l.rotation.z, 0.34, blend)
		_forearm_l.rotation.x = lerpf(_forearm_l.rotation.x, 0.95, blend)

		_arm_r.rotation.x = lerpf(_arm_r.rotation.x, 1.25 + hit_up * 0.38, blend)
		_arm_r.rotation.z = lerpf(_arm_r.rotation.z, -0.34, blend)
		_forearm_r.rotation.x = lerpf(_forearm_r.rotation.x, 0.75 + hit_up * 0.30, blend)
		_head.rotation.x = lerpf(_head.rotation.x, -0.16, blend)


func _animate_o2_service(p: float, blend: float) -> void:
	# Reach to the harness, pull the cylinder forward, then seat the replacement.
	var phase: float = p * 2.0 if _action_anim == ActionAnim.O2_SWAP else p
	var installing: bool = _action_anim == ActionAnim.O2_INSTALL or (_action_anim == ActionAnim.O2_SWAP and phase >= 1.0)
	if installing:
		_animate_fist_bump(_action_anim_t, blend)
		return
	var q: float = phase - 1.0 if _action_anim == ActionAnim.O2_SWAP and installing else phase
	var reach: float = smoothstep(0.0, 0.30, q)
	var pull: float = smoothstep(0.30, 0.72, q)
	var release: float = smoothstep(0.78, 1.0, q)
	var side_pose := Vector3(-0.48, 0.12, -0.48)
	var front_pose := Vector3(1.12, 0.0, -0.28)
	var arm := side_pose.lerp(front_pose, pull)
	if installing:
		arm = front_pose.lerp(side_pose, pull)
	var weight: float = reach * (1.0 - release)
	_arm_r.rotation = _arm_r.rotation.lerp(arm * weight, blend)
	_forearm_r.rotation = _forearm_r.rotation.lerp(Vector3(1.18, 0.15, 0.0) * weight, blend)
	_arm_l.rotation = _arm_l.rotation.lerp(Vector3(0.82, 0.0, 0.30) * weight, blend)
	_forearm_l.rotation = _forearm_l.rotation.lerp(Vector3(1.30, -0.35, 0.0) * weight, blend)
	_head.rotation.x = lerpf(_head.rotation.x, -0.22 * weight, blend)


func _animate_injection(p: float, blend: float) -> void:
	# Подставить предплечье, прижать наконечник снизу, отвести и отбросить.
	var press := smoothstep(0.27, INJECT_CONTACT, p) - smoothstep(0.65, 0.81, p)
	var flick := smoothstep(0.79, 1.0, p)
	var brace := smoothstep(0.0, 0.28, p) - smoothstep(0.71, 1.0, p)
	var ready_arm := _inject_arm + Vector3(-0.05, 0.0, 0.16)
	var ready_fore := _inject_fore - Vector3(0.38, 0.16, 0.0)
	var arm := ready_arm.lerp(_inject_arm, press).lerp(Vector3(0.57, 0.0, 0.52), flick)
	var fore := ready_fore.lerp(_inject_fore, press).lerp(Vector3(0.48, -0.28, 0.0), flick)
	_arm_r.rotation = _arm_r.rotation.lerp(arm, blend)
	_forearm_r.rotation = _forearm_r.rotation.lerp(fore, blend)
	_arm_l.rotation = _arm_l.rotation.lerp(Vector3(1.10, 0.0, 0.08) * brace, blend)
	_forearm_l.rotation = _forearm_l.rotation.lerp(Vector3(1.33, -1.28, 0.0) * brace, blend)
	_head.rotation.x = lerpf(_head.rotation.x, -0.29 * brace, blend)


# ═══════════════════════════════════════════════════════════════
#  Одноразовый взмах рукой при выбросе/броске предмета
# ═══════════════════════════════════════════════════════════════
func _animate_throw_swing(delta: float) -> void:
	var p: float = 1.0 - (_throw_swing_t / THROW_SWING_DUR)  # 0.0 -> 1.0
	var blend: float = clampf(26.0 * delta, 0.0, 1.0)
	var target_arm_x: float
	var target_arm_z: float
	var target_fore_x: float
	var torso_twist: float

	if p < 0.25:
		# Короткий замах вверх-назад
		var k: float = p / 0.25
		target_arm_x = lerpf(1.1, 2.25, k)
		target_arm_z = lerpf(-0.12, -0.32, k)
		target_fore_x = lerpf(0.7, 0.95, k)
		torso_twist = lerpf(0.0, -0.22, k)
	elif p < 0.65:
		# Резкий взмах вперёд с выпрямлением руки
		var k: float = (p - 0.25) / 0.40
		target_arm_x = lerpf(2.25, 0.55, k)
		target_arm_z = lerpf(-0.32, 0.14, k)
		target_fore_x = lerpf(0.95, 0.12, k)
		torso_twist = lerpf(-0.22, 0.24, k)
	else:
		# Плавное доведение и возврат
		var k: float = (p - 0.65) / 0.35
		target_arm_x = lerpf(0.55, 0.25, k)
		target_arm_z = lerpf(0.14, -0.10, k)
		target_fore_x = lerpf(0.12, 0.45, k)
		torso_twist = lerpf(0.24, 0.0, k)

	_arm_r.rotation.x = lerpf(_arm_r.rotation.x, target_arm_x, blend)
	_arm_r.rotation.z = lerpf(_arm_r.rotation.z, target_arm_z, blend)
	_forearm_r.rotation.x = lerpf(_forearm_r.rotation.x, target_fore_x, blend)
	# Левая рука слегка отводится для баланса
	_arm_l.rotation.x = lerpf(_arm_l.rotation.x, 0.35, blend * 0.6)
	_arm_l.rotation.z = lerpf(_arm_l.rotation.z, 0.22, blend * 0.6)
	_forearm_l.rotation.x = lerpf(_forearm_l.rotation.x, 0.60, blend * 0.6)
	_torso.rotation.y = lerpf(_torso.rotation.y, torso_twist, blend * 0.7)


func _animate_melee_swing(delta: float) -> void:
	var p: float = 1.0 - (_melee_swing_t / MELEE_SWING_DUR)
	var blend: float = clampf(28.0 * delta, 0.0, 1.0)
	var ax: float
	var az: float
	var fx: float
	var twist: float
	if p < 0.28:
		var k: float = p / 0.28
		ax = lerpf(0.55, 2.35, k)
		az = lerpf(-0.18, -0.42, k)
		fx = lerpf(0.85, 0.55, k)
		twist = lerpf(0.0, -0.30, k)
	elif p < 0.62:
		var k: float = (p - 0.28) / 0.34
		ax = lerpf(2.35, 0.22, k)
		az = lerpf(-0.42, 0.24, k)
		fx = lerpf(0.55, 0.15, k)
		twist = lerpf(-0.30, 0.34, k)
	else:
		var k: float = (p - 0.62) / 0.38
		ax = lerpf(0.22, 0.48, k)
		az = lerpf(0.24, -0.18, k)
		fx = lerpf(0.15, 0.85, k)
		twist = lerpf(0.34, 0.0, k)
	_arm_r.rotation.x = lerpf(_arm_r.rotation.x, ax, blend)
	_arm_r.rotation.z = lerpf(_arm_r.rotation.z, az, blend)
	_forearm_r.rotation.x = lerpf(_forearm_r.rotation.x, fx, blend)
	_torso.rotation.y = lerpf(_torso.rotation.y, twist, blend * 0.8)
	
	# ═══════════════════════════════════════════════════════════════
#  Анимация падения при смерти и сброс при воскрешении
# ═══════════════════════════════════════════════════════════════
func play_death_fall() -> void:
	if _hips == null or _is_dead_pose:
		return
	_is_dead_pose = true
	set_action_anim(ActionAnim.NONE)
	set_equipped_tool(EquippedTool.NONE)

	if _death_tween and _death_tween.is_valid():
		_death_tween.kill()
	_death_tween = create_tween()

	# Фаза 1: подкашиваются колени, голова падает на грудь
	_death_tween.set_parallel(true)
	_death_tween.tween_property(_hips, "position:y", 0.56, 0.26).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	_death_tween.tween_property(_torso, "rotation:x", -0.32, 0.26)
	_death_tween.tween_property(_head, "rotation:x", 0.42, 0.26)
	_death_tween.tween_property(_shin_l, "rotation:x", -0.85, 0.26)
	_death_tween.tween_property(_shin_r, "rotation:x", -0.75, 0.26)

	# Фаза 2: тело заваливается набок и падает на пол
	_death_tween.chain().set_parallel(true)
	_death_tween.tween_property(self, "rotation:z", deg_to_rad(86.0), 0.58).set_trans(Tween.TRANS_BOUNCE).set_ease(Tween.EASE_OUT)
	_death_tween.tween_property(self, "position:y", position.y + 0.16, 0.58).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	_death_tween.tween_property(_arm_r, "rotation", Vector3(0.45, 0.0, -0.55), 0.50)
	_death_tween.tween_property(_arm_l, "rotation", Vector3(0.25, 0.0, 0.45), 0.50)
	_death_tween.tween_property(_forearm_r, "rotation:x", 0.20, 0.50)
	_death_tween.tween_property(_forearm_l, "rotation:x", 0.30, 0.50)


func reset_death_pose() -> void:
	if _death_tween and _death_tween.is_valid():
		_death_tween.kill()
	_is_dead_pose = false
	rotation = Vector3.ZERO
	if _hips:
		_hips.position = Vector3(0.0, 0.78, 0.0)
		_hips.rotation = Vector3.ZERO
	if _torso:
		_torso.rotation = Vector3.ZERO
	if _head:
		_head.rotation = Vector3.ZERO
	for n in [_arm_l, _arm_r, _forearm_l, _forearm_r, _leg_l, _leg_r, _shin_l, _shin_r]:
		if n:
			n.rotation = Vector3.ZERO
