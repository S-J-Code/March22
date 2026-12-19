extends Node

var _failed: bool = false


func _ready() -> void:
	_run.call_deferred()


func _check(condition: bool, message: String) -> void:
	if not condition:
		_failed = true
		push_error(message)


func _snapshot(world: WorldManager, data: ChunkData) -> Dictionary:
	return data.build_network_snapshot().merged({
		"level": world.current_level,
		"seed": world.world_seed,
		"generator_version": WorldManager.GENERATOR_VERSION,
	})


func _run() -> void:
	var world := WorldManager.new()
	world.active_radius = 2
	add_child(world)
	world.set_level_and_seed(1, 424242)
	world.update_chunks_around([Vector3.ZERO], true)
	_check(world.active_chunks.size() == 25, "Expected 25 active chunks")
	for coord: Vector2i in world.active_chunks:
		var node: ChunkNode = world.active_chunks[coord]
		var mesh: Mesh = node.mesh_instance.mesh
		var shape: Shape3D = node.collision_shape.shape
		var data: ChunkData = world.chunk_data_map[coord]
		var snapshot: Dictionary = _snapshot(world, data)
		snapshot["chunk_version"] += 1
		_check(world.apply_network_chunk_snapshot(snapshot), "Identical snapshot rejected")
		_check(data.chunk_version == snapshot["chunk_version"], "Version-only update lost")
		_check((node.mesh_instance.mesh == mesh) == world.snapshot_rebuild_optimization,
			"Unexpected immediate publication for identical snapshot")
		if world.snapshot_rebuild_optimization:
			_check(node.collision_shape.shape == shape, "Identical snapshot replaced a shape")
	_check(world._dirty_wall_set.is_empty() and world._dirty_liquid_set.is_empty(),
		"Identical snapshots enqueued work")
	if world.snapshot_rebuild_optimization:
		await _check_changes(world)
	if not _failed:
		print("Mine snapshot rebuild check passed (S1=%s)" % world.snapshot_rebuild_optimization)
	get_tree().quit(1 if _failed else 0)


func _check_changes(world: WorldManager) -> void:
	var coord := Vector2i.ZERO
	var data: ChunkData = world.chunk_data_map[coord]
	var node: ChunkNode = world.active_chunks[coord]
	var original_mesh: Mesh = node.mesh_instance.mesh
	var original_shape: Shape3D = node.collision_shape.shape
	var original_liquid: Mesh = node.liquid_mesh_instance.mesh
	var remote := ChunkData.new(coord)
	_check(remote.apply_network_snapshot(_snapshot(world, data)), "Could not copy test data")
	var dry_index: int = remote.liquid_level.find(0)
	if dry_index < 0:
		_check(false, "Expected a dry cell")
		return
	remote.liquid_type[dry_index] = ChunkData.LiquidType.WATER
	remote.liquid_level[dry_index] = ChunkData.DECOR_LIQUID_THRESHOLD - 1
	_check(world.apply_network_chunk_snapshot(_snapshot(world, remote)), "Liquid correction rejected")
	_check(world._dirty_liquid_set.has(coord) and world._dirty_wall_set.is_empty(), "Wrong liquid queue")
	world._process(0.0)
	_check(node.mesh_instance.mesh == original_mesh and node.collision_shape.shape == original_shape,
		"Liquid-only correction replaced wall geometry")
	_check(node.liquid_mesh_instance.mesh != original_liquid, "Liquid geometry was not rebuilt")

	remote.liquid_level[dry_index] = ChunkData.DECOR_LIQUID_THRESHOLD
	_check(world.apply_network_chunk_snapshot(_snapshot(world, remote)), "Threshold correction rejected")
	_check(world._dirty_wall_set.has(coord), "Wet decor was not queued")
	world._process(0.0)

	var previous_mesh: Mesh = node.mesh_instance.mesh
	world.set_process(false)
	remote.density[dry_index] = 255 - remote.density[dry_index]
	remote.chunk_version = 0
	var correction: Dictionary = _snapshot(world, remote)
	_check(world.apply_network_chunk_snapshot(correction), "Terrain correction rejected")
	_check(world.apply_network_chunk_snapshot(correction), "Repeat correction rejected")
	_check(data.chunk_version == 0 and data.build_network_checksum() == remote.build_network_checksum(),
		"Authoritative data or version did not apply immediately")
	_check(world._dirty_wall_set.has(coord) and data.is_dirty, "Repeat lost pending terrain work")
	await get_tree().process_frame
	_check(node.mesh_instance.mesh == previous_mesh, "Mesh rebuilt while processing was disabled")
	world.set_process(true)
	await get_tree().process_frame
	await get_tree().process_frame
	_check(node.mesh_instance.mesh != previous_mesh and not data.is_dirty, "Queued mesh was not published")

	var inactive := ChunkData.new(Vector2i(400, -400))
	var snapshot: Dictionary = _snapshot(world, inactive)
	var invalid: Dictionary = snapshot.duplicate(true)
	invalid["density"] = [0]
	_check(not world.apply_network_chunk_snapshot(invalid), "Accepted wrong array type")
	invalid = snapshot.duplicate(true)
	invalid["checksum"] = "bad"
	_check(not world.apply_network_chunk_snapshot(invalid), "Accepted bad checksum")
	_check(not world.chunk_data_map.has(inactive.chunk_coord), "Invalid snapshot populated cache")
	var accepted: bool = world.apply_network_chunk_snapshot(snapshot)
	_check(accepted, "Rejected valid inactive snapshot")
	if accepted:
		var cached: ChunkData = world.chunk_data_map.get(inactive.chunk_coord) as ChunkData
		_check(cached != null and cached.build_network_checksum() == inactive.build_network_checksum(),
			"Inactive chunk checksum differs")
	_check(not world.active_chunks.has(inactive.chunk_coord), "Inactive snapshot spawned a node")
