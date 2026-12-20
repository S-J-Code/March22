extends Node

var _failures: int = 0


func _ready() -> void:
	call_deferred("_run")


func _check(ok: bool, message: String) -> void:
	if not ok:
		_failures += 1
		push_error(message)


func _run() -> void:
	var world := WorldManager.new()
	world.process_mode = Node.PROCESS_MODE_DISABLED
	world.active_radius = 0
	add_child(world)
	world.set_level_and_seed(1, 424242)
	var coord := Vector2i(-3, -2)
	var origin: Vector2i = coord * ChunkData.CHUNK_SIZE
	var focus := Vector3(origin.x + 1, 0, origin.y + 1)
	var reference: ChunkData = world._generate_chunk_data(coord)
	world.update_chunks_around([focus])

	var mesh_prepared: bool = false
	var mutated: bool = false
	var replacement: int = 0 if reference.get_density(8, 8) >= ChunkData.ISO_LEVEL else 255
	for frame in range(180):
		world._advance_chunk_stream(true)
		if not mesh_prepared and is_instance_valid(world._stream_node):
			mesh_prepared = true
			_check(not world.active_chunks.has(coord), "A mesh without collision must stay outside the tree")
			var canonical: ChunkData = world.chunk_data_map[coord]
			_check(canonical.density == reference.density and canonical.material_id == reference.material_id
				and canonical.floor_height == reference.floor_height and canonical.liquid_level == reference.liquid_level
				and canonical.liquid_type == reference.liquid_type
				and canonical.trapped_miner_center == reference.trapped_miner_center,
				"Background generation differs from synchronous generation")
			canonical.set_density(8, 8, replacement)
			mutated = true
		if world.active_chunks.has(coord):
			break
		await get_tree().create_timer(0.005).timeout

	_check(mutated and world.active_chunks.has(coord), "The changed chunk did not become active")
	if world.active_chunks.has(coord):
		var chunk: ChunkNode = world.active_chunks[coord]
		var canonical: ChunkData = world.chunk_data_map[coord]
		var expected: Dictionary = ChunkMesher.build_chunk(canonical, null, world.biome)
		var actual_faces := PackedVector3Array()
		if chunk.collision_shape.shape is ConcavePolygonShape3D:
			actual_faces = (chunk.collision_shape.shape as ConcavePolygonShape3D).get_faces()
		_check(actual_faces == expected["collision_faces"], "Published wall collision contains stale density")
		_check(chunk.floor_collision_shape.shape != null, "Published chunk has no floor collision")
		_check(world._stream_spawn_queue.has(coord), "Enemy spawn was not deferred after activation")
		world._advance_chunk_stream(true)
		_check(not world._stream_spawn_queue.has(coord), "Deferred enemy spawn did not drain")
		_check_fog(world, origin)

	var abandoned := Vector2i(18, 18)
	var next := Vector2i(-14, -12)
	world.update_chunks_around([Vector3(abandoned.x * 16 + 1, 0, abandoned.y * 16 + 1)])
	world._advance_chunk_stream(true)
	world.update_chunks_around([Vector3(next.x * 16 + 1, 0, next.y * 16 + 1)])
	for frame in range(180):
		world._advance_chunk_stream(true)
		if world.active_chunks.has(next):
			break
		await get_tree().create_timer(0.005).timeout
	_check(world.active_chunks.has(next), "A replacement focus did not load")
	_check(not world.active_chunks.has(abandoned) and not world.chunk_data_map.has(abandoned),
		"An abandoned worker result was applied")
	world.queue_free()
	await get_tree().process_frame
	if _failures == 0:
		print("PASS: background generation, stale geometry, staged collision and spawn, fog invalidation")
	get_tree().quit(_failures)


func _check_fog(world: WorldManager, origin: Vector2i) -> void:
	var fog := world.get_node("FogVisibility") as FogVisibility
	var window: Vector2i = origin - Vector2i(8, 8)
	var before: int = world.chunk_data_map.size()
	fog._shift_window(window)
	_check(fog._fill_solid(), "First fog window did not fill")
	_check(not fog._fill_solid(), "Unchanged fog window was rebuilt")
	var coord: Vector2i = origin / ChunkData.CHUNK_SIZE
	var data: ChunkData = world.chunk_data_map[coord]
	data.set_density(0, 0, 0 if data.get_density(0, 0) >= ChunkData.ISO_LEVEL else 255)
	_check(fog._fill_solid(), "In-place density edit did not invalidate fog")
	var i := 8 * FogVisibility.SIZE + 8
	data.set_density(0, 0, 0)
	data.set_liquid(0, 0, ChunkData.LiquidType.WATER, 144)
	fog._fill_solid()
	fog._tgt_los[i] = 1.0
	fog._blend_and_upload(0.1)
	_check(fog._bytes[i * 4 + 2] == 144, "Visible water missing at chunk origin")
	fog._tgt_los[i] = 0.0
	fog._tgt_lit[i] = 1.0
	fog._blend_and_upload(0.01)
	_check(fog._bytes[i * 4 + 2] == 0, "Occluded water reflected a flare or fading LOS")
	fog._tgt_los[i] = 1.0
	data.set_density(0, 0, 255)
	fog._fill_solid()
	fog._blend_and_upload(0.1)
	_check(fog._bytes[i * 4 + 2] == 0, "A solid cell reflected the flashlight")
	data.set_density(0, 0, 0)
	data.set_liquid(0, 0, ChunkData.LiquidType.LAVA, 144)
	fog._fill_solid()
	fog._blend_and_upload(0.1)
	_check(fog._bytes[i * 4 + 2] == 0, "Stale water remained after a type change")
	for offset: Vector2i in [Vector2i.ZERO, Vector2i(3, -5), Vector2i(-22, 13)]:
		fog._shift_window(window + offset)
		fog._fill_solid()
		var matches: bool = true
		for z in range(FogVisibility.SIZE):
			for x in range(FogVisibility.SIZE):
				var cell := window + offset + Vector2i(x, z)
				var solid: bool = world._get_cached_density(cell.x, cell.y) >= ChunkData.ISO_LEVEL
				var liquid := world._get_cached_liquid(cell.x, cell.y)
				if fog._water[z * FogVisibility.SIZE + x] != (liquid.y if liquid.x == ChunkData.LiquidType.WATER else 0):
					matches = false
					break
				if (fog._solid[z * FogVisibility.SIZE + x] == 1) != solid:
					matches = false
					break
			if not matches:
				break
		_check(matches, "Fog disagrees with cached density after crossing a negative chunk boundary")
	_check(world.chunk_data_map.size() == before, "A fog lookup generated chunks")
