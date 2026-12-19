extends "res://tests/mine_cap_cache_check.gd"

const MeshJob = preload("res://scripts/world/chunk_mesh_job.gd")


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	for level: int in range(1, 6):
		var biome: BiomeConfig = BiomeConfig.for_level(level)
		for kind: String in ["empty", "full", "sparse", "mixed", "terrain"]:
			var data: ChunkData = _make_data(kind, 10 + level)
			var expected: Dictionary = ChunkMesher.build_chunk(data, noise, biome)
			var job := MeshJob.new(data, ChunkMesher.capture_build_settings(biome), false)
			var task: int = WorkerThreadPool.add_task(job.run)
			WorkerThreadPool.wait_for_task_completion(task)
			ChunkMesher.publish_mesh(data, job.result)
			_compare_builds(expected, job.result, "%d/%s" % [level, kind])
	await _check_live_queue()
	print("MINE WALL WORKER ", "PASS" if failures == 0 else "FAIL", " failures=", failures)
	get_tree().quit(0 if failures == 0 else 1)


func _compare_builds(expected: Dictionary, actual: Dictionary, label: String) -> void:
	for key: String in expected:
		if key != "mesh":
			_check(expected[key] == actual[key], label + ": " + key)
	var a: ArrayMesh = expected["mesh"]
	var b: ArrayMesh = actual["mesh"]
	_check(a.get_surface_count() == b.get_surface_count(), label + ": surface count")
	if a.get_surface_count() > 0 and b.get_surface_count() > 0:
		var arrays: Array = a.surface_get_arrays(0)
		var other: Array = b.surface_get_arrays(0)
		for i: int in range(arrays.size()):
			_check(arrays[i] == other[i], "%s: surface array %d" % [label, i])


func _check_live_queue() -> void:
	var world := WorldManager.new()
	world.active_radius = 0
	world._use_wall_worker = true
	add_child(world)
	world.set_level_and_seed(1, 424242)
	var coord := Vector2i.ZERO
	world.update_chunks_around([Vector3.ZERO], true)
	world.set_process(false)
	var node: ChunkNode = world.active_chunks[coord]
	var previous_mesh: Mesh = node.mesh_instance.mesh
	var data: ChunkData = world.chunk_data_map[coord]
	data.density.fill(255)
	data.is_dirty = true
	world._mark_wall_dirty(coord)
	world._process(0.0)
	_check(world._wall_task >= 0, "Queued rebuild did not submit a worker task")
	_check(node.mesh_instance.mesh == previous_mesh, "Job published during submission")
	data.density.fill(0)
	# A newer liquid state participates in the snapshot check too.
	data.liquid_level[0] = 80
	data.liquid_type[0] = ChunkData.LiquidType.WATER
	data.is_liquid_dirty = true
	world._mark_liquid_dirty(coord)
	world.set_process(true)
	for i: int in range(120):
		await get_tree().create_timer(0.01).timeout
		if not data.is_dirty:
			break
	_check(not data.is_dirty and not data.is_liquid_dirty, "Latest edit did not drain")
	_check(node.mesh_instance.mesh.get_surface_count() == 0, "Published stale wall mesh")
	_check(node.collision_shape.shape == null, "Published stale wall collision")

	world.set_process(false)
	data.density.fill(255)
	data.is_dirty = true
	world._mark_wall_dirty(coord)
	world._process(0.0)
	world._unload_chunk(coord)
	world._load_chunk(coord)
	var reloaded: ChunkNode = world.active_chunks[coord]
	var reloaded_mesh: Mesh = reloaded.mesh_instance.mesh
	world.set_process(true)
	for i: int in range(120):
		await get_tree().create_timer(0.01).timeout
		if world._wall_job == null:
			break
	_check(world._wall_job == null, "Unloaded job was not reclaimed")
	_check(reloaded.mesh_instance.mesh == reloaded_mesh, "Old activation replaced a mesh")
	world.queue_free()


func _check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error(message)
