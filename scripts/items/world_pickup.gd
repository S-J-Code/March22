class_name WorldPickup extends RigidBody3D

const HIGHLIGHT_SHADER: Shader = preload("res://shaders/pickup_highlight.gdshader")

var item_data: ItemData
var count: int = 1
var net_id: int = 0
var pickup_request_pending: bool = false
var pickup_request_id: int = 0
var network_reserved: bool = false
var _network_sync_elapsed: float = 0.0
var _network_quiet_elapsed: float = 0.0
var _network_settled: bool = false
var ground_world: WorldManager
var _waiting_for_floor: bool = false
const NETWORK_SYNC_INTERVAL: float = 0.10
const NETWORK_SETTLE_LINEAR_SPEED: float = 0.08
const NETWORK_SETTLE_ANGULAR_SPEED: float = 0.12
const NETWORK_SETTLE_DELAY: float = 1.25
var meta_data: Dictionary = {}

# Звук первого касания поверхности после броска (не трещит при перекатывании)
var _was_airborne: bool = false
var _landing_done: bool = false

# Overlay-материал блика/контура (null в headless либо пока модель не готова)
var _hl_mat: ShaderMaterial = null


func _ready() -> void:
	continuous_cd = true
	# Тяжёлая канистра руды ощущается увесистой и не отлетает от лёгкого касания
	mass = clampf(InventoryComponent.compute_item_weight(item_data, count, meta_data), 0.1, 8.0)
	collision_layer = 8  # Layer 4: Pickups / Interactables
	collision_mask = 3   # Layer 1 (WorldWalls) + Layer 2 (Floor)
	linear_damp = 2.0
	angular_damp = 2.0
	add_to_group("world_pickups")
	var fog := get_tree().get_first_node_in_group("mine_visibility_controller")
	if fog != null:
		fog.call("hide_until_cull", self)
	if Net.mode == Net.MODE_CLIENT and net_id > 0:
		freeze = true
		set_process(false)
	elif ground_world != null and not ground_world.has_active_floor_at(global_position):
		_waiting_for_floor = true
		freeze = true

	# Первое касание пола/поверхности — звук по покрытию ног
	contact_monitor = true
	max_contacts_reported = 2
	body_entered.connect(_on_body_entered)

	var col := CollisionShape3D.new()
	var box_shape := BoxShape3D.new()
	box_shape.size = Vector3(0.35, 0.35, 0.35)
	col.shape = box_shape
	add_child(col)

	_build_pickup_visual()
	_apply_highlight_overlay()


func _physics_process(_delta: float) -> void:
	if ground_world == null or not is_instance_valid(ground_world):
		return
	if not ground_world.has_active_floor_at(global_position):
		if not _waiting_for_floor:
			_waiting_for_floor = true
			freeze = true
		return
	if _waiting_for_floor:
		var pos: Vector3 = global_position
		pos.y = maxf(pos.y, ground_world.get_floor_height_at(pos) + 0.25)
		global_position = pos
		linear_velocity = Vector3.ZERO
		angular_velocity = Vector3.ZERO
		_waiting_for_floor = false
		_network_settled = false
		_network_quiet_elapsed = 0.0
		freeze = false
		sleeping = false


func _build_pickup_visual() -> void:
	if item_data != null and item_data.id == "entity_cargo":
		var aspect := str(meta_data.get("aspect", ""))
		if aspect in ["strata", "parasite", "reaper", "darkness"]:
			var scene := load("res://assets/models/entity_items/cargo_%s.glb" % aspect) as PackedScene
			if scene != null:
				add_child(scene.instantiate())
				return
	if item_data != null and item_data.item_type == ItemData.ItemType.FLARE:
		var flare_rig: Dictionary = FlareVisual.build_visual(self, 0.85, false, 0.0, false)
		FlareVisual.apply_state(flare_rig, false, false)
		return

	# Обычный предмет на полу = та же процедурная модель, что в иконке и в осмотре
	var built: Node3D = ItemIconBaker.build_item_model(item_data.id, meta_data) if item_data != null else null
	if built != null:
		built.scale *= Vector3.ONE * 0.9
		add_child(built)
		return

	var mi := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = Vector3(0.28, 0.28, 0.28)
	mi.mesh = mesh

	var mat := StandardMaterial3D.new()
	mat.albedo_color = item_data.icon_color if item_data else Color.WHITE
	mat.roughness = 0.45
	mat.emission_enabled = true
	mat.emission = mat.albedo_color
	mat.emission_energy_multiplier = 0.35
	mi.material_override = mat
	add_child(mi)


# ── Подсветка: Fresnel-блик + контур при подходе/наведении ────

func _apply_highlight_overlay() -> void:
	if DisplayServer.get_name() == "headless":
		return
	_hl_mat = ShaderMaterial.new()
	_hl_mat.shader = HIGHLIGHT_SHADER
	var base_col: Color = item_data.icon_color if item_data != null else Color(0.8, 0.85, 0.95)
	_hl_mat.set_shader_parameter("tint_color", base_col.lerp(Color(0.90, 0.95, 1.0), 0.45))
	_hl_mat.set_shader_parameter("hover_color", Color(1.0, 0.82, 0.34))
	_hl_mat.set_shader_parameter("hover_amount", 0.0)
	_hl_mat.set_shader_parameter("glint_phase", randf_range(0.0, TAU))
	_set_overlay_recursive(self, _hl_mat)


# Overlay вешается и на дочерние меши: у процедурных моделей детали вложены в пивоты.
func _set_overlay_recursive(node: Node, mat: Material) -> void:
	for ch in node.get_children():
		if ch is MeshInstance3D:
			(ch as MeshInstance3D).material_overlay = mat
		_set_overlay_recursive(ch, mat)


# Наведение курсора (золотой контур) / близость игрока (холодный контур).
func set_hover_state(hovered: bool, in_range: bool) -> void:
	if _hl_mat == null:
		return
	_hl_mat.set_shader_parameter("hover_amount", 1.0 if hovered else 0.0)
	var h_col: Color = Color(1.0, 0.84, 0.32) if in_range else Color(0.62, 0.76, 0.94)
	_hl_mat.set_shader_parameter("hover_color", h_col)


func _process(delta: float) -> void:
	if _waiting_for_floor:
		return
	if Net.mode == Net.MODE_HOST and net_id > 0 and not _network_settled:
		_network_sync_elapsed += delta
		if _network_sync_elapsed >= NETWORK_SYNC_INTERVAL:
			_network_sync_elapsed = 0.0
			Net.broadcast_prop_state({"net_id": net_id, "position": global_position, "rotation": global_rotation, "velocity": linear_velocity})

		if linear_velocity.length() <= NETWORK_SETTLE_LINEAR_SPEED \
				and angular_velocity.length() <= NETWORK_SETTLE_ANGULAR_SPEED:
			_network_quiet_elapsed += delta
			if _network_quiet_elapsed >= NETWORK_SETTLE_DELAY:
				_network_settled = true
				Net.broadcast_prop_settled(net_id, global_position, global_rotation, linear_velocity)
		else:
			_network_quiet_elapsed = 0.0

	if not _landing_done and absf(linear_velocity.y) > 1.2:
		_was_airborne = true


func _on_body_entered(_body: Node) -> void:
	if not _was_airborne or _landing_done:
		return
	_landing_done = true
	_was_airborne = false
	GroundSurface.announce_landing(self, get_parent())


func get_hover_title() -> String:
	if item_data == null:
		return "Предмет"
	if count > 1:
		return "%s x%d" % [item_data.display_name, count]
	return item_data.display_name


func try_pickup(inv: InventoryComponent, requested_count: int = -1) -> bool:
	if item_data == null or inv == null:
		return false
	if Net.mode == Net.MODE_CLIENT:
		# Client replicas may only be picked up through a host-issued prop ID.
		# Locally restored/generated props (net_id == 0) are not authoritative.
		if net_id <= 0 or pickup_request_pending:
			return false
		var request_count: int = count if requested_count <= 0 else mini(requested_count, count)
		pickup_request_id = Net.request_pickup(net_id, request_count)
		pickup_request_pending = pickup_request_id > 0
		return false
	# A host-local pickup must not consume a prop while a client has an
	# outstanding offer for the same stack.
	if Net.mode == Net.MODE_HOST and network_reserved:
		return false
	var amount: int = count if requested_count <= 0 else mini(requested_count, count)
	if amount <= 0:
		return false
	var leftover: int = inv.add_item(item_data, amount, meta_data.duplicate(true))
	var accepted_count: int = amount - leftover
	if accepted_count <= 0:
		return false
	if amount == count and leftover <= 0:
		if Net.mode == Net.MODE_HOST and net_id > 0:
			Net.broadcast_prop_remove(net_id)
		if SoundManager.instance != null:
			SoundManager.instance.play_2d("pickup", -6.0, 0.08, 90)
		queue_free()
		return true
	count -= accepted_count
	return true
