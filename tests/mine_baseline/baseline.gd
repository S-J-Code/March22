extends Node

const SEED: int = 424242
var world: WorldManager
var samples: Dictionary = {}

func _ready() -> void:
	call_deferred("_run")

func _record(label: String, start: int) -> void:
	if not samples.has(label):
		samples[label] = []
	samples[label].append(float(Time.get_ticks_usec() - start) / 1000.0)

func _run() -> void:
	world = WorldManager.new()
	world.active_radius = 0
	add_child(world)
	world.set_level_and_seed(1, SEED)
	world.update_chunks_around([Vector3.ZERO], true)
	var node: ChunkNode = world.active_chunks.get(Vector2i.ZERO) as ChunkNode
	if node == null:
		push_error("Baseline: missing chunk")
		get_tree().quit(1)
		return
	for i in range(-1, 100):
		var coord := Vector2i(-6, -6) if i < 0 else Vector2i(i % 10 - 5, floori(float(i) / 10.0) - 5)
		var t: int = Time.get_ticks_usec()
		var data: ChunkData = world._get_or_create_data(coord)
		if i >= 0:
			_record("generate", t)
		var snapshot: Dictionary = world.build_network_chunk_snapshot(Vector2i.ZERO)
		var active_data: ChunkData = world.chunk_data_map[Vector2i.ZERO] as ChunkData
		t = Time.get_ticks_usec()
		node.rebuild(data, world._cave_noise, world.wall_material, world.liquid_material, world.biome, world._floor_mat)
		if i >= 0:
			_record("rebuild", t)
		t = Time.get_ticks_usec()
		var result: Dictionary = ChunkMesher.build_chunk(data, world._cave_noise, world.biome)
		if i >= 0:
			_record("mesh", t)
		result.clear()
		t = Time.get_ticks_usec()
		var ok: bool = world.apply_network_chunk_snapshot(snapshot)
		if not ok:
			push_error("Baseline: rejected snapshot")
			get_tree().quit(1)
			return
		if i >= 0:
			_record("snapshot_world", t)
		t = Time.get_ticks_usec()
		ok = active_data.apply_network_snapshot(snapshot)
		if not ok:
			push_error("Baseline: rejected data")
			get_tree().quit(1)
			return
		if i >= 0:
			_record("snapshot_data", t)
	var summary: Dictionary = {}
	for label: String in samples:
		var values: Array = samples[label].duplicate()
		values.sort()
		summary[label] = {"n": values.size(), "p50_ms": values[ceili(values.size() * 0.5) - 1], "p95_ms": values[ceili(values.size() * 0.95) - 1], "max_ms": values.back()}
	var args: PackedStringArray = OS.get_cmdline_user_args()
	var report: Dictionary = {"engine": Engine.get_version_info(), "role": "offline synthetic", "level": 1, "seed": SEED, "data_hash": get_node("/root/Net")._get_data_hash(), "summary": summary, "samples_ms": samples}
	if not args.is_empty():
		var file := FileAccess.open(args[0], FileAccess.WRITE)
		if file == null:
			push_error("Cannot write baseline")
			get_tree().quit(1)
			return
		file.store_string(JSON.stringify(report, "\t"))
	print("BASELINE ", JSON.stringify(summary))
	get_tree().quit()
