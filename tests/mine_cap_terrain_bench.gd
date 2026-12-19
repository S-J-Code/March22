extends Node

func _ready() -> void:
	call_deferred("_run")

func _run() -> void:
	var world := WorldManager.new()
	world.active_radius = 0
	add_child(world)
	var timings: Array = [[], []]
	for seed_value: int in [424242, 292143597]:
		world.chunk_data_map.clear()
		world.set_level_and_seed(1, seed_value)
		for z in range(-1, 2):
			for x in range(-1, 2):
				var data: ChunkData = world._get_or_create_data(Vector2i(x, z))
				for iteration in range(5):
					for j in range(2):
						var mode: int = (iteration + j) % 2
						var started: int = Time.get_ticks_usec()
						var result: Dictionary = ChunkMesher.build_chunk(data, world._cave_noise, world.biome, mode == 1)
						var elapsed: int = Time.get_ticks_usec() - started
						if iteration > 0:
							timings[mode].append(elapsed)
						result.clear()
	for mode in range(2):
		timings[mode].sort()
		var samples: Array = timings[mode]
		print("TERRAIN mode=", "cached" if mode == 1 else "legacy",
			" n=", samples.size(), " p50_us=", samples[ceili(samples.size() * 0.5) - 1],
			" p95_us=", samples[ceili(samples.size() * 0.95) - 1])
	get_tree().quit()
