class_name BaseBuildController extends Node3D

const RESOURCE_PAYMENT = preload("res://scripts/base/resource_payment.gd")
# Режим строительства базы: сетка 1x1 м, призрак постройки, валидация места
# и списание ресурсов из рюкзака/сундука. Работает только на поверхности.

signal build_mode_changed(active: bool)
signal placement_completed(entry: Dictionary)
signal selection_changed(bp_id: String)
signal build_feedback(text: String, is_error: bool)

const GRID_SHADER: String = "res://shaders/build_grid.gdshader"
const CRATER_BUILD_RADIUS: float = 21.5
const MODULE_STEP: float = 6.0
const INDOOR_MARGIN: float = 0.45

var is_active: bool = false
var base_world: BaseWorld = null
var player: Node = null
var camera: Camera3D = null

var _blueprints: Array[Dictionary] = []
var _selected_bp: Dictionary = {}
var _rot_steps: int = 0
var _ghost_mesh: MeshInstance3D
var _ghost_mat: StandardMaterial3D
var _grid_plane: MeshInstance3D
var _can_place: bool = false
var _snapped_pos: Vector3 = Vector3.INF


func _ready() -> void:
	_create_grid_overlay()
	_create_ghost()
	set_process(false)
	set_process_input(false)
	set_process_unhandled_input(false)


# ─── Внешнее управление ──────────────────────────────────────
func setup(world: BaseWorld, pl: Node) -> void:
	base_world = world
	player = pl
	camera = null
	if player != null and player.has_method("get_camera"):
		camera = player.call("get_camera") as Camera3D
	if base_world != null:
		_blueprints = base_world.get_blueprints()
		if _blueprints.is_empty():
			_load_blueprints_fallback()


func get_blueprints() -> Array[Dictionary]:
	return _blueprints


func get_selected_blueprint_id() -> String:
	return str(_selected_bp.get("id", ""))


func toggle_build_mode() -> void:
	set_build_mode(not is_active)


func set_build_mode(active: bool) -> void:
	if is_active == active:
		return
	is_active = active
	_snapped_pos = Vector3.INF
	_can_place = false
	if _grid_plane != null:
		_grid_plane.visible = active
	if _ghost_mesh != null:
		_ghost_mesh.visible = false
	set_process(active)
	set_process_input(active)
	set_process_unhandled_input(active)

	if base_world != null:
		base_world.set_modules_build_reveal(active)
	if player != null and player.has_method("set_build_zoom"):
		player.call("set_build_zoom", active)

	build_mode_changed.emit(active)
	build_feedback.emit("Режим строительства включён" if active else "Режим строительства выключен", false)


func select_blueprint(bp_id: String) -> void:
	for bp in _blueprints:
		if str(bp.get("id", "")) == bp_id:
			_selected_bp = bp
			_rot_steps = 0
			_snapped_pos = Vector3.INF
			_can_place = false
			_update_ghost_shape()
			if _ghost_mesh != null:
				_ghost_mesh.rotation_degrees.y = 0.0
				_ghost_mesh.visible = false
			selection_changed.emit(bp_id)
			var cost: String = _format_cost(bp)
			build_feedback.emit("%s · %s" % [str(bp.get("title", bp_id)), cost], false)
			return


func rotate_ghost_90() -> void:
	_rot_steps = (_rot_steps + 1) % 4
	if _ghost_mesh != null:
		_ghost_mesh.rotation_degrees.y = float(_rot_steps) * 90.0
	_refresh_ghost_validity()


# Сколько ещё нужно докупить/накопать под чертёж (для панели строительства).
func get_missing_resources(bp: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	if bp.is_empty():
		return out
	for ing in bp.get("ingredients", []):
		var iid: String = str(ing.get("item_id", ""))
		var need: int = int(ing.get("count", 0))
		var have: int = CraftRecipes.count_item_available(iid, _player_inventory(), _base_chest())
		if have < need:
			out[iid] = {"need": need, "have": have}
	return out


func can_afford(bp: Dictionary) -> bool:
	return get_missing_resources(bp).is_empty()


# ─── Ввод ────────────────────────────────────────────────────
func _input(event: InputEvent) -> void:
	if not is_active:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		var key: int = (event as InputEventKey).physical_keycode
		if key == KEY_R:
			rotate_ghost_90()
			get_viewport().set_input_as_handled()
		elif key == KEY_ESCAPE:
			set_build_mode(false)
			get_viewport().set_input_as_handled()
		return


# GUI processes buttons and scroll containers first. Only a click in the world
# reaches this stage. PlayerController also skips world mouse input in build mode.
func _unhandled_input(event: InputEvent) -> void:
	if not is_active or get_viewport().gui_get_hovered_control() != null:
		return
	if event is InputEventMouseButton and event.pressed:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			_update_placement_target(mb.position)
			try_confirm_placement()
			get_viewport().set_input_as_handled()
		elif mb.button_index == MOUSE_BUTTON_RIGHT:
			set_build_mode(false)
			get_viewport().set_input_as_handled()
		elif mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			rotate_ghost_90()
			get_viewport().set_input_as_handled()


# ─── Призрак и валидация ─────────────────────────────────────
func _process(_delta: float) -> void:
	if not is_active or camera == null or _selected_bp.is_empty():
		return
	# Keep the last world cell when the pointer moves onto Rotate/Place/Exit.
	if get_viewport().gui_get_hovered_control() != null:
		return
	_update_placement_target(get_viewport().get_mouse_position())


func _update_placement_target(mouse_pos: Vector2) -> void:
	if camera == null or _selected_bp.is_empty():
		return
	var ray_orig: Vector3 = camera.project_ray_origin(mouse_pos)
	var ray_dir: Vector3 = camera.project_ray_normal(mouse_pos)
	var hit: Variant = Plane(Vector3.UP, 0.0).intersects_ray(ray_orig, ray_dir)
	if hit == null:
		_snapped_pos = Vector3.INF
		_can_place = false
		if _ghost_mesh != null:
			_ghost_mesh.visible = false
		return

	var raw_p: Vector3 = hit as Vector3
	var placement: String = str(_selected_bp.get("placement", "indoor"))
	var step: float = MODULE_STEP if placement == "module" else 1.0
	_snapped_pos = Vector3(snappedf(raw_p.x, step), 0.0, snappedf(raw_p.z, step))
	if _ghost_mesh != null:
		_ghost_mesh.global_position = _snapped_pos + Vector3(0.0, _ghost_height() * 0.5, 0.0)
		_ghost_mesh.visible = is_active
	_refresh_ghost_validity()


func _refresh_ghost_validity() -> void:
	_can_place = not _selected_bp.is_empty() and _snapped_pos.is_finite() and _validate_placement(_snapped_pos)
	if _ghost_mat != null:
		_ghost_mat.albedo_color = Color(0.22, 0.92, 0.45, 0.48) if _can_place else Color(0.95, 0.25, 0.22, 0.48)


func try_confirm_placement() -> bool:
	if not is_active:
		return false
	if _selected_bp.is_empty():
		build_feedback.emit("Сначала выберите чертёж", true)
		return false
	if not _snapped_pos.is_finite():
		build_feedback.emit("Выберите место на земле", true)
		return false
	if not _validate_geometry(_snapped_pos, _selected_bp, _rot_steps):
		build_feedback.emit("Здесь строить нельзя", true)
		return false
	var payment_inventory: InventoryComponent = null if Net.is_client() else _player_inventory()
	if not RESOURCE_PAYMENT.plan(RESOURCE_PAYMENT.cost(_selected_bp), payment_inventory, _base_chest()) is Array:
		build_feedback.emit("Не хватает ресурсов", true)
		return false

	if Net.is_client():
		Net.request_base_construction(str(_selected_bp["id"]), _snapped_pos, _rot_steps)
		build_feedback.emit("Запрос на строительство отправлен хосту", false)
		return true

	var inv: InventoryComponent = _player_inventory()
	var chest: BaseStationsImpl.BaseChest = _base_chest()
	for ing in _selected_bp.get("ingredients", []):
		if CraftRecipes.count_item_available(str(ing["item_id"]), inv, chest) < int(ing["count"]):
			build_feedback.emit("Не хватает ресурсов", true)
			return false
	for ing in _selected_bp.get("ingredients", []):
		CraftRecipes.consume_item(str(ing["item_id"]), int(ing["count"]), inv, chest)

	var entry: Dictionary = {
		"bp_id": str(_selected_bp["id"]),
		"x": _snapped_pos.x,
		"z": _snapped_pos.z,
		"rot_steps": _rot_steps,
	}
	if base_world == null:
		return false
	var node: Node3D = base_world.spawn_built_entry(entry)
	if node == null:
		build_feedback.emit("Постройка не создана", true)
		return false
	placement_completed.emit(entry)
	build_feedback.emit("Построено: %s" % str(_selected_bp.get("title", "")), false)
	return true


func _validate_placement(pos: Vector3) -> bool:
	var inventory: InventoryComponent = null if Net.is_client() else _player_inventory()
	if not RESOURCE_PAYMENT.plan(RESOURCE_PAYMENT.cost(_selected_bp), inventory, _base_chest()) is Array:
		return false
	return _validate_geometry(pos, _selected_bp, _rot_steps)


func try_remote_placement(blueprint_id: String, pos: Vector3, rotation_steps: int, commit: Callable) -> bool:
	if base_world == null or Net.is_client() or base_world.built_entries.size() >= 128:
		return false
	var blueprint: Dictionary = base_world.get_blueprint(blueprint_id)
	if blueprint.is_empty() or not pos.is_finite() or pos.y != 0.0 or rotation_steps not in [0, 1, 2, 3]:
		return false
	var step: float = MODULE_STEP if blueprint.get("placement", "") == "module" else 1.0
	if not is_equal_approx(pos.x, snappedf(pos.x, step)) or not is_equal_approx(pos.z, snappedf(pos.z, step)):
		return false
	if not _validate_geometry(pos, blueprint, rotation_steps):
		return false
	var chest: BaseStationsImpl.BaseChest = _base_chest()
	var plan: Variant = RESOURCE_PAYMENT.plan(RESOURCE_PAYMENT.cost(blueprint), null, chest)
	if chest == null or not plan is Array:
		return false
	var entry: Dictionary = {"bp_id": blueprint_id, "x": pos.x, "z": pos.z, "rot_steps": rotation_steps}
	var previous_slots: Array[Dictionary] = chest.slots.duplicate(true)
	RESOURCE_PAYMENT.apply(plan, null, chest)
	if not bool(commit.call(entry)):
		chest.slots = previous_slots
		return false
	if base_world.spawn_built_entry(entry) == null:
		push_error("Saved construction could not be instantiated")
		return false
	chest._update_label()
	chest.loot_changed.emit()
	placement_completed.emit(entry)
	return true


func _validate_geometry(pos: Vector3, blueprint: Dictionary, rotation_steps: int) -> bool:
	# 2. Дно кратера
	if Vector2(pos.x, pos.z).length() > CRATER_BUILD_RADIUS:
		return false

	# 3. Зона indoor / outdoor / module
	var ptype: String = str(blueprint.get("placement", "indoor"))
	var inside_module: bool = _is_point_in_any_module(pos)
	if ptype == "indoor" and not inside_module:
		return false
	if (ptype == "outdoor" or ptype == "module") and inside_module:
		return false

	# 4. Коллизии со стенами (слой 1) и станками (слой 8)
	var fp: Array = blueprint.get("footprint", [1, 1])
	var sx: float = maxf(float(fp[0]) - 0.15, 0.4)
	var sz: float = maxf(float(fp[1]) - 0.15, 0.4)
	if rotation_steps % 2 == 1:
		var tmp: float = sx
		sx = sz
		sz = tmp

	var query := PhysicsShapeQueryParameters3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(sx, 1.2, sz)
	query.shape = box
	query.transform = Transform3D(Basis.IDENTITY, pos + Vector3(0.0, 0.7, 0.0))
	query.collision_mask = 1 | 8
	var space: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
	if space == null:
		return false
	var hits: Array[Dictionary] = space.intersect_shape(query, 1)
	return hits.is_empty()


func _is_point_in_any_module(pos: Vector3) -> bool:
	if base_world == null:
		return false
	for m in base_world.get_all_modules():
		if m == null or not is_instance_valid(m):
			continue
		var local: Vector3 = pos - m.global_position
		if absf(local.x) <= m.module_size.x * 0.5 - INDOOR_MARGIN \
			and absf(local.z) <= m.module_size.y * 0.5 - INDOOR_MARGIN:
			return true
	return false


func _ghost_height() -> float:
	return 2.6 if str(_selected_bp.get("placement", "")) == "module" else 1.2


func _update_ghost_shape() -> void:
	if _ghost_mesh == null:
		return
	var fp: Array = _selected_bp.get("footprint", [1, 1])
	var bm := BoxMesh.new()
	bm.size = Vector3(maxf(float(fp[0]) - 0.08, 0.4), _ghost_height(), maxf(float(fp[1]) - 0.08, 0.4))
	_ghost_mesh.mesh = bm


# ─── Визуал ──────────────────────────────────────────────────
func _create_ghost() -> void:
	_ghost_mesh = MeshInstance3D.new()
	_ghost_mesh.name = "BuildGhost"
	_ghost_mesh.visible = false
	_ghost_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_ghost_mat = StandardMaterial3D.new()
	_ghost_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_ghost_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_ghost_mat.albedo_color = Color(0.22, 0.92, 0.45, 0.48)
	_ghost_mesh.material_override = _ghost_mat
	add_child(_ghost_mesh)


func _create_grid_overlay() -> void:
	_grid_plane = MeshInstance3D.new()
	_grid_plane.name = "BuildGrid"
	var pm := PlaneMesh.new()
	pm.size = Vector2(52.0, 52.0)
	_grid_plane.mesh = pm
	_grid_plane.position = Vector3(0.0, 0.11, 0.0)
	_grid_plane.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat := ShaderMaterial.new()
	var sh: Shader = load(GRID_SHADER)
	if sh != null:
		mat.shader = sh
	_grid_plane.material_override = mat
	_grid_plane.visible = false
	add_child(_grid_plane)


# ─── Хелперы ─────────────────────────────────────────────────
func _player_inventory() -> InventoryComponent:
	if player == null:
		return null
	return player.get("inventory") as InventoryComponent


func _base_chest() -> BaseStationsImpl.BaseChest:
	if base_world == null or not is_instance_valid(base_world):
		return null
	return base_world.chest


func _format_cost(bp: Dictionary) -> String:
	var parts: PackedStringArray = []
	for ing in bp.get("ingredients", []):
		parts.append("%s×%d" % [str(ing.get("item_id", "")), int(ing.get("count", 0))])
	return ", ".join(parts)


func _load_blueprints_fallback() -> void:
	var f := FileAccess.open(BaseWorld.BLUEPRINTS_PATH, FileAccess.READ)
	if f == null:
		return
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	if parsed is Dictionary:
		for raw in (parsed as Dictionary).get("blueprints", []):
			if raw is Dictionary and bool(raw.get("enabled", true)):
				_blueprints.append(raw)
