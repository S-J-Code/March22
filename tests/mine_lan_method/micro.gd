extends SceneTree
## Direct, headless stage microbench. File barriers let the parent read Windows CPU time.

var directory: String
var stage: String
var iterations: int

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--dir="):
			directory = arg.trim_prefix("--dir=")
		elif arg.begins_with("--stage="):
			stage = arg.trim_prefix("--stage=")
		elif arg.begins_with("--iterations="):
			iterations = int(arg.trim_prefix("--iterations="))
	var source := ChunkData.new(Vector2i.ZERO)
	for i: int in range(source.density.size()):
		source.density[i] = 220 if ((i % 17) + floori(float(i) / 17.0)) % 4 < 2 else 35
		source.material_id[i] = 1
	var snapshot: Dictionary = source.build_network_snapshot()
	var target := ChunkData.new(Vector2i.ZERO)
	target.apply_validated_network_snapshot(snapshot)
	var settings: Dictionary = ChunkMesher.capture_build_settings(null)
	var world: Variant
	if stage in ["brush", "generate"]:
		var world_script: Script = load("res://scripts/world/world_manager.gd")
		world = world_script.new()
		root.add_child(world)
		world.set_level_and_seed(1, 424242)
		if stage == "brush":
			# Each call edits a fresh, already generated chunk. Setup is outside the timed batch.
			for i: int in range(iterations):
				var chunk := ChunkData.new(Vector2i(i, 0))
				chunk.density.fill(220)
				chunk.material_id.fill(1)
				world.chunk_data_map[Vector2i(i, 0)] = chunk
	_touch("ready")
	while not FileAccess.file_exists(directory.path_join("start")):
		await create_timer(0.02).timeout
	var checksum: int = 0
	var start_us: int = Time.get_ticks_usec()
	for i: int in range(iterations):
		match stage:
			"empty":
				checksum += i & 1
			"hash":
				checksum += source.build_network_checksum().length()
			"snapshot":
				checksum += source.build_network_snapshot().size()
			"validate":
				checksum += int(ChunkData.validate_network_snapshot(snapshot, Vector2i.ZERO))
			"apply_equal":
				checksum += target.apply_validated_network_snapshot(snapshot)
			"apply_copy":
				checksum += target.apply_validated_network_snapshot(snapshot, true)
			"serialize":
				checksum += var_to_bytes(snapshot).size()
			"mesh":
				var result: Dictionary = ChunkMesher.calculate_chunk(source, settings)
				checksum += result.size()
			"generate":
				checksum += world._get_or_create_data(Vector2i(1000 + i, 1000)).density.size()
			"brush":
				var result: Dictionary = world.apply_brush(Vector3(i * 16 + 8, 0, 8),
					0.95, -42.0, -1, true, true, true, -1.0, [], 1.0, i + 1, false)
				checksum += int(result.get("rock_removed", 0))
			_:
				push_error("Unknown stage")
				quit(2)
				return
	var file := FileAccess.open(directory.path_join("done.json"), FileAccess.WRITE)
	file.store_string(JSON.stringify({"stage": stage, "iterations": iterations,
		"elapsed_us": Time.get_ticks_usec() - start_us, "checksum": checksum}))
	file.close()
	while not FileAccess.file_exists(directory.path_join("release")):
		await create_timer(0.02).timeout
	quit()

func _touch(name: String) -> void:
	var file := FileAccess.open(directory.path_join(name), FileAccess.WRITE)
	file.store_string("1")
	file.close()
