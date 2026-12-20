extends Node
## Full game frame sampling. Run with Forward+ for GPU timings.

const WARMUP: int = 120
const SAMPLES: int = 180
var game: Node
var frames: int = 0
var origin: Vector3
var samples: Dictionary = {}
var shadows: bool = true
var started: bool = false
var ready_frames: int = 0
var stress: bool = false


func _ready() -> void:
	process_priority = 100
	shadows = not OS.get_cmdline_user_args().has("--shadows=off")
	stress = OS.get_cmdline_user_args().has("--stress")
	RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)
	game = load("res://scenes/main.tscn").instantiate()
	add_child(game)


func _process(delta: float) -> void:
	ready_frames += 1
	if not started:
		if ready_frames < 10:
			return
		game.save_manager.create_new_game("__visibility_profile", 424242)
		game.save_menu.visible = false
		game._enter_level_session(3)
		started = true
		ready_frames = 0
		return
	if game._is_transitioning or game.world_manager == null:
		if ready_frames > 1800:
			printerr("Profile timed out")
			get_tree().quit(1)
		return
	var world: WorldManager = game.world_manager
	var fog := world.get_node("FogVisibility") as FogVisibility
	if frames == 0:
		origin = game.player.global_position
		if stress:
			_spawn_stress(world)
		for node in get_tree().get_nodes_in_group("mine_budget_lights"):
			var light := node as Light3D
			if light != null and light.name == "ElevatorLight":
				light.set_meta("mine_shadows", shadows)
	# Fixed seed and a four-metre loop around the entrance.
	var phase: float = TAU * float(frames % SAMPLES) / float(SAMPLES)
	game.player.global_position = origin + Vector3(cos(phase) - 1.0, 0.0, sin(phase)) * 2.0
	if stress and frames >= WARMUP and frames % 15 == 0:
		var gx := roundi(origin.x) + 4 + frames / 15
		var gz := roundi(origin.z) + 3
		var coord := Vector2i(floori(float(gx) / ChunkData.CHUNK_SIZE), floori(float(gz) / ChunkData.CHUNK_SIZE))
		if world.chunk_data_map.has(coord):
			world._set_global_density(gx, gz, 0)
	if frames >= WARMUP:
		var rid := get_viewport().get_viewport_rid()
		_sample("frame_ms", delta * 1000.0)
		_sample("process_ms", Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0)
		_sample("render_cpu_ms", RenderingServer.viewport_get_measured_render_time_cpu(rid))
		_sample("render_gpu_ms", RenderingServer.viewport_get_measured_render_time_gpu(rid))
		_sample("fog_update_us", fog.update_usec)
		_sample("cull_us", fog.cull_usec)
		_sample("los_rays", fog.cull_rays)
		_sample("cache_hits", fog.cull_cache_hits)
		_sample("draw_calls", Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
		_sample("memory_bytes", Performance.get_monitor(Performance.MEMORY_STATIC))
		if frames % 30 == 0:
			var active: int = 0
			var shadowed: int = 0
			for node in get_tree().get_nodes_in_group("mine_budget_lights"):
				var light := node as Light3D
				if light != null and light.is_visible_in_tree() and light.light_energy > 0.001:
					active += 1
					shadowed += int(light.shadow_enabled)
			_sample("budget_lights", active)
			_sample("budget_shadows", shadowed)
			_sample("steam_emitters", _count_emitters())
			_sample("cull_group_objects", _count_objects())
	frames += 1
	if frames >= WARMUP + SAMPLES:
		print("VIS_PROFILE seed=424242 level=3 shadows=", shadows, " stress=", stress, " renderer=", RenderingServer.get_current_rendering_method())
		for key: String in samples:
			var values: Array = samples[key]
			values.sort()
			print(key, " p50=", values[int((values.size() - 1) * 0.50)],
				" p95=", values[int(ceil((values.size() - 1) * 0.95))],
				" p99=", values[int(ceil((values.size() - 1) * 0.99))])
		set_process(false)
		call_deferred("_finish")


func _finish() -> void:
	game.queue_free()
	await get_tree().process_frame
	await get_tree().process_frame
	get_tree().quit()


func _spawn_stress(world: WorldManager) -> void:
	var item := OreCatalog.make_ore_item(ChunkData.MaterialType.ORE_KORIT)
	for i in range(48):
		var angle := TAU * float(i) / 48.0
		var pos := origin + Vector3(cos(angle), 0.0, sin(angle)) * (3.0 + float(i % 5))
		world.spawn_pickup(item, 1, pos, Vector3.ZERO)
	for i in range(8):
		var pos := origin + Vector3(cos(i), 0.0, sin(i)) * 6.0
		var enemy := world.spawn_enemy_at(pos, "", "cave_mite")
		if enemy != null:
			enemy.take_damage(9999.0)
	for i in range(6):
		world.spawn_flare(origin + Vector3(cos(i), 0.2, sin(i)) * 5.0, Vector3.ZERO)


func _sample(key: String, value: float) -> void:
	if not samples.has(key):
		samples[key] = []
	samples[key].append(value)


func _count_emitters() -> int:
	var count: int = 0
	for node in get_tree().get_nodes_in_group("mine_steam"):
		if node is GPUParticles3D and node.emitting and node.is_visible_in_tree():
			count += 1
	return count


func _count_objects() -> int:
	var count: int = 0
	for group: StringName in [&"enemies", &"lootable_corpses", &"world_pickups", &"mine_remote_visuals", &"points_of_interest", &"mine_steam"]:
		count += get_tree().get_nodes_in_group(group).size()
	return count
