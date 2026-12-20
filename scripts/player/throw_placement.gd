extends RefCounted

const ITEM_RADIUS: float = 0.31


static func shoulder_release(actor: Node3D, forward: Vector3, half_height: float) -> Vector3:
	return actor.global_position + Vector3.UP * (half_height * 0.55) + forward.normalized() * 0.10


static func has_release_clearance(actor: Node3D, position: Vector3, origin: Vector3, direction: Vector3) -> bool:
	if not is_reachable(actor, position, origin):
		return false
	var horizontal := Vector3(direction.x, 0.0, direction.z)
	if horizontal.length_squared() < 0.0001:
		return false
	return is_reachable(actor, position + horizontal.normalized() * 0.4, position)


static func safe_position(actor: Node3D, requested: Vector3, origin_override: Vector3 = Vector3.INF,
		radius: float = ITEM_RADIUS) -> Vector3:
	var origin: Vector3 = origin_override if origin_override.is_finite() else actor.global_position
	var motion: Vector3 = requested - origin
	var sphere := SphereShape3D.new()
	sphere.radius = radius
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = sphere
	query.transform = Transform3D(Basis.IDENTITY, origin)
	query.collision_mask = 3
	query.collide_with_areas = false
	if actor is CollisionObject3D:
		query.exclude = [(actor as CollisionObject3D).get_rid()]
	var space: PhysicsDirectSpaceState3D = actor.get_world_3d().direct_space_state
	if not space.intersect_shape(query, 1).is_empty():
		return Vector3.INF
	if motion.length_squared() < 0.000001:
		return requested
	query.motion = motion
	var fractions: PackedFloat32Array = space.cast_motion(query)
	if fractions.size() < 2:
		return Vector3.INF
	if fractions[0] >= 1.0:
		return requested
	var safe_fraction: float = maxf(0.0, fractions[0] - 0.02 / motion.length())
	return origin + motion * safe_fraction


static func is_reachable(actor: Node3D, requested: Vector3, origin: Vector3) -> bool:
	return safe_position(actor, requested, origin) == requested
