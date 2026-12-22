extends MeshInstance3D

const EVENT_ID := "distant_lamp"

var _duration: float


func _init(duration: float) -> void:
	_duration = duration
	name = "DistantLamp"
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var quad := QuadMesh.new()
	quad.size = Vector2(1.55, 1.25)
	mesh = quad
	custom_aabb = AABB(Vector3(-0.8, -0.8, -0.8), Vector3(1.6, 1.6, 1.6))
	var effect := ShaderMaterial.new()
	effect.shader = preload("res://shaders/distant_lamp.gdshader")
	material_override = effect


func _ready() -> void:
	var tween := create_tween()
	tween.tween_method(_set_progress, 0.0, 1.0, _duration)
	tween.tween_callback(queue_free)


func _set_progress(progress: float) -> void:
	(material_override as ShaderMaterial).set_shader_parameter("progress", progress)


static func find_position(world: WorldManager, player: PlayerController, spec: Dictionary,
		rng: RandomNumberGenerator, tries: int) -> Vector3:
	var camera := player.get_camera()
	var fog := world.get_node_or_null("FogVisibility") as FogVisibility
	if not is_instance_valid(camera) or not camera.is_current() or fog == null:
		return Vector3.INF
	var from := player.global_position
	var near := float(spec["min_distance"])
	var far := float(spec["max_distance"])
	var actor_clearance := float(spec["actor_clearance"])
	var actor_r2 := actor_clearance * actor_clearance
	var lift_clearance := float(spec["lift_clearance"])
	var actors: Array[Vector3] = []
	for enemy in world.get_tree().get_nodes_in_group("enemies"):
		var doppel := enemy as PlayerZombie
		if doppel == null or doppel.is_dead():
			continue
		if doppel.global_position.distance_squared_to(from) < actor_r2:
			return Vector3.INF
		actors.append(doppel.global_position)
	for teammate: Node3D in world.get_tree().get_nodes_in_group("network_teammates"):
		if bool(teammate.call("is_network_target_valid")):
			actors.append(teammate.global_position)

	var view := camera.get_viewport().get_visible_rect()
	var inset := Rect2(view.position + view.size * Vector2(0.10, 0.12), view.size * Vector2(0.80, 0.66))
	for attempt in clampi(tries, 1, 64):
		var angle := rng.randf_range(0.0, TAU)
		var radius := rng.randf_range(near, far)
		var cell := Vector2i((Vector2(from.x, from.z) + Vector2.from_angle(angle) * radius).round())
		var point := Vector3(cell.x, from.y, cell.y)
		var distance := from.distance_squared_to(point)
		if distance < near * near or distance > far * far or Vector2(cell).length_squared() < lift_clearance * lift_clearance \
				or not world.has_active_floor_at(point) or not world.is_cell_walkable_cached(cell.x, cell.y, true) \
				or world._get_cached_liquid(cell.x, cell.y).y >= ChunkData.DECOR_LIQUID_THRESHOLD:
			continue
		point.y = world.get_floor_height_at(point) + 1.14
		if not camera.is_position_in_frustum(point) or not inset.has_point(camera.unproject_position(point)) \
				or fog.get_los_at(point) < 0.35 or not world.has_grid_los(from, point):
			continue
		var actor_near := false
		for actor: Vector3 in actors:
			if actor.distance_squared_to(point) < actor_r2:
				actor_near = true
				break
		if not actor_near:
			return point
	return Vector3.INF
