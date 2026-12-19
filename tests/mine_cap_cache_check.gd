extends Node

var noise := FastNoiseLite.new()
var failures: int = 0

func _make_data(kind: String, seed_value: int) -> ChunkData:
	var data := ChunkData.new(Vector2i(seed_value % 7 - 4, -seed_value % 5))
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	for z in range(ChunkData.GRID_SIZE):
		for x in range(ChunkData.GRID_SIZE):
			var density: int = 0
			match kind:
				"full":
					density = 255
				"sparse":
					density = 200 if x == 7 and z == 7 else 0
				"mixed":
					density = rng.randi_range(0, 255)
				"terrain":
					density = clampi(128 + int(105.0 * sin(x * 0.37 + seed_value) * cos(z * 0.29)), 0, 255)
			data.set_density(x, z, density)
			data.set_material(x, z, ChunkData.MaterialType.ORE_AURIT if (x + z) % 7 == 0 else ChunkData.MaterialType.ROCK)
			data.set_floor_height(x, z, 0.021 * z + 0.13 * sin(x * 0.4 + z * 0.2))
			if (x * 3 + z) % 11 == 0:
				data.set_liquid(x, z, ChunkData.LiquidType.WATER, 80)
	return data

func _compare(data: ChunkData, label: String) -> void:
	var old: Dictionary = ChunkMesher.build_chunk(data, noise, null, false)
	var new: Dictionary = ChunkMesher.build_chunk(data, noise, null, true)
	var old_mesh: ArrayMesh = old["mesh"] as ArrayMesh
	var new_mesh: ArrayMesh = new["mesh"] as ArrayMesh
	if old_mesh.get_surface_count() != new_mesh.get_surface_count():
		failures += 1
		print("FAIL surfaces ", label)
	elif old_mesh.get_surface_count() > 0:
		var a: Array = old_mesh.surface_get_arrays(0)
		var b: Array = new_mesh.surface_get_arrays(0)
		for index in range(a.size()):
			if a[index] != b[index]:
				failures += 1
				print("FAIL mesh array ", label, " index=", index)
	for key: String in old:
		if key != "mesh" and old[key] != new[key]:
			failures += 1
			print("FAIL result ", label, " key=", key)

func _benchmark(kind: String) -> void:
	var data := _make_data(kind, 37)
	var times: Array = [[], []]
	for iteration in range(14):
		for j in range(2):
			var mode: int = (iteration + j) % 2
			var started: int = Time.get_ticks_usec()
			var result: Dictionary = ChunkMesher.build_chunk(data, noise, null, mode == 1)
			var elapsed: int = Time.get_ticks_usec() - started
			if iteration >= 2:
				times[mode].append(elapsed)
			result.clear()
	times[0].sort()
	times[1].sort()
	print("BENCH ", kind, " legacy_us=", times[0][6], " cached_us=", times[1][6])

func _ready() -> void:
	# Exercise every Marching Squares case with a sloped floor and mixed materials.
	for cell_case in range(16):
		var data := _make_data("empty", cell_case + 11)
		var offsets: Array[Vector2i] = [Vector2i(0, 0), Vector2i(1, 0), Vector2i(1, 1), Vector2i(0, 1)]
		for corner in range(4):
			var pos: Vector2i = Vector2i(7, 7) + offsets[corner]
			data.set_density(pos.x, pos.y, 200 if (cell_case & (1 << corner)) != 0 else 40)
		_compare(data, "case_" + str(cell_case))
	for kind: String in ["empty", "full", "sparse", "mixed", "terrain"]:
		for seed_value in range(1, 5):
			_compare(_make_data(kind, seed_value), kind + "_" + str(seed_value))
		_benchmark(kind)
	print("CAP CACHE ", "PASS" if failures == 0 else "FAIL", " failures=", failures)
	get_tree().quit(0 if failures == 0 else 1)
