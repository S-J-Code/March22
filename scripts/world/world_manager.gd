class_name WorldManager extends Node3D

var flare_progression: ProgressionManager

const MineTrace = preload("res://scripts/world/mine_s0_trace.gd")
const ChunkMeshJob = preload("res://scripts/world/chunk_mesh_job.gd")
const WALL_JOB_MAX_AGE_US: int = 100000
var snapshot_rebuild_optimization: bool = not OS.get_cmdline_user_args().has("--mine-s1-off")
var initial_chunk_checksum_first: bool = OS.get_cmdline_user_args().has("--mine-s5")
var conditional_chunk_sync: bool = OS.get_cmdline_user_args().has("--mine-conditional-chunk")
var limit_heavy_builds: bool = OS.get_cmdline_user_args().has("--mine-s3")
var _prefer_wall_build: bool = false
var _use_wall_worker: bool = OS.get_cmdline_user_args().has("--mine-s4")
var _liquid_task: int = -1
var _liquid_job: LiquidMeshJob

class LiquidMeshJob extends RefCounted:
	var snapshot: ChunkData
	var depth: float
	var node_id: int
	var arrays: Array
	var elapsed_us: int

	func _init(data: ChunkData, source_depth: float, source_node_id: int) -> void:
		snapshot = ChunkData.new(data.chunk_coord)
		snapshot.liquid_type = data.liquid_type.duplicate()
		snapshot.liquid_level = data.liquid_level.duplicate()
		snapshot.floor_height = data.floor_height.duplicate()
		depth = source_depth
		node_id = source_node_id

	func run() -> void:
		var started: int = Time.get_ticks_usec()
		arrays = ChunkMesher.calculate_liquid_mesh(snapshot, depth)
		elapsed_us = Time.get_ticks_usec() - started

	func matches(data: ChunkData) -> bool:
		return snapshot.liquid_type == data.liquid_type and snapshot.liquid_level == data.liquid_level \
			and snapshot.floor_height == data.floor_height

var _wall_task: int = -1
var _wall_job: ChunkMeshJob
var _wall_job_node_id: int
var _wall_job_first_us: int
var _wall_job_epoch: int
var _world_epoch: int

# Increment whenever procedural world generation rules change incompatibly.
const GENERATOR_VERSION: int = 2
const TerrainGenerator := preload("res://scripts/world/terrain_generator.gd")
const ChunkStreamJob := preload("res://scripts/world/chunk_stream_job.gd")
const WallDustPool := preload("res://scripts/world/wall_dust_pool.gd")
const TRAPPED_MINER_EVENT := preload("res://scripts/world/trapped_miner_event.gd")
# Управление бесконечным миром: загрузка/выгрузка чанков,
# процедурная генерация (массивы, тоннели, расщелины, комнаты и залы), кисть копания/шлака, симуляция воды и лавы.

@export var world_seed: int = 12345
@export var current_level: int = 1
@export var active_radius: int = 2
@export var wall_material: ShaderMaterial
@export var liquid_material: ShaderMaterial
const WATER_IMPACT_LIMIT: int = 8
var _water_impacts := PackedVector4Array()
var _wake_points := PackedVector4Array()
var _wake_next := 0
var _wake_delay := 0.0
var _water_impact_index: int = 0
var _water_splashes: Array[MeshInstance3D] = []
var _water_splash_mesh: QuadMesh

var biome: BiomeConfig = null

var chunk_data_map: Dictionary = {}
var active_chunks: Dictionary = {}
# T-43: avoid repeated snapshot requests while a client chunk remains loaded.
var _network_snapshot_requested_chunks: Dictionary = {}
var _network_initial_checksum_pending: Dictionary = {}
var _conditional_chunk_requests: Dictionary = {}
# T-43: one outstanding checksum request per loaded chunk.
var _network_chunk_audit_pending: Dictionary = {}
# T-43: throttle periodic checksum audits; audit loaded chunks only.
var _network_chunk_audit_time: float = 0.0
var _network_chunk_audit_cursor: int = 0
const NETWORK_CHUNK_AUDIT_INTERVAL: float = 8.0
const NETWORK_CHUNK_AUDIT_BATCH: int = 4

# Рельеф пола: macro (±0.42 м) + мелкая рябь (±0.08 м) -> плавные подъёмы и спуски.

var _floor_mat: ShaderMaterial = null
var _floor_mesh_node: MeshInstance3D = null

var _level_deltas: Array = []
var _deltas_by_chunk: Dictionary = {}
# T-43/D-06: persisted chunk versions keyed by stable "x,z" coordinates.
var _saved_chunk_versions: Dictionary = {}

# Накопление «грязных» чанков без полного обхода active_chunks каждый кадр.
var _dirty_wall_set: Dictionary = {}
var _dirty_liquid_set: Dictionary = {}
var _rebuild_list: Array[Vector2i] = []

# Шаговое накопление мелких изменений кисти (копание / шлак):
# копим силу и смещение, применяем батчем при достижении шага или интервала.
var _brush_queue: Array[Dictionary] = []
var _brush_accum_strength: float = 0.0
var _brush_accum_time: float = 0.0
const BRUSH_STEP_STRENGTH: float = 18.0
const BRUSH_STEP_INTERVAL: float = 0.06

# Сколько мешей стен и жидкостей пересобираем за кадр. Меш стены дороже
# (marching squares + 512-треугольная коллизия), поэтому стен меньше.
const _MAX_REBUILD_PER_FRAME: int = 3
# Кэш «координата чанка -> ChunkData» на время одного прохода кисти:
# apply_brush трогает десятки клеток одного-двух чанков, и без кэша
# каждая клетка заново хеширует Dictionary и строит Vector2i.
var _brush_data_cache: Dictionary = {}
var _brush_rng: RandomNumberGenerator = RandomNumberGenerator.new()
var _brush_rng_enabled: bool = false
var _brush_version_tracking: bool = false
var _brush_changed_chunks: Dictionary = {}

var _load_queue: Array[Vector2i] = []
var _load_queue_set: Dictionary = {}
var _last_single_chunk: Vector2i = Vector2i(999999, 999999)
var _last_focus_chunk: Vector2i = Vector2i.ZERO
var _focus_chunks: Array[Vector2i] = []
var _focus_load_cursor: int = 0
var _terrain_generator: TerrainGenerator
# Legacy profiling harnesses still pass this to the mesher.
var _cave_noise: FastNoiseLite:
	get:
		return _terrain_generator._cave_noise if _terrain_generator != null else null
var _stream_generator: TerrainGenerator
var _stream_task: int = -1
var _stream_job: ChunkStreamJob
var _stream_node: ChunkNode
var _stream_spawn_queue: Array[Vector2i] = []
var _wall_dust: WallDustPool

var _pathfinds_this_tick: int = 0
const MAX_PATHFINDS_PER_TICK: int = 12

# ─── Фолбэк-константы (переопределяются из GameDB) ────────────
# Сектор зашитых водоносных колодцев (под давлением): ровно один колодец на сектор.
# Толщина каменной оболочки колодца: пока игрок её не пробил, вода заперта.
const ORE_THRESHOLD_L1_BONUS: float = TerrainGenerator.ORE_THRESHOLD_L1_BONUS
const PLAIN_ROCK_HARDNESS_MULT: float = 2.0

# Добыча считается только по твёрдой части плотности (ISO_LEVEL..255), поэтому
# диапазон 0..127 больше не даёт ресурса. Множитель возвращает прежнюю скорость
# наполнения канистры: 255 / (255 - 128) ≈ 2.008.
const SOLID_ORE_COMPENSATION: float = 2.0

var _active_liquids: Dictionary = {}
var _water_flux: Dictionary[Vector2i, Vector2i] = {}
var _flux_age := 0.0
# T-42: latest authoritative cell state waiting for reliable replication.
var _network_liquid_cells: Dictionary = {}
var _pending_network_liquid_cells: Dictionary = {}
var _network_liquid_flush_accum: float = 0.0
const NETWORK_LIQUID_FLUSH_INTERVAL: float = 0.13
const MAX_NETWORK_LIQUID_CELLS_PER_PACKET: int = 450
var _liquid_tick_accum: float = 0.0
var _liquid_tick_count: int = 0
const LIQUID_TICK_INTERVAL: float = 0.13
const MAX_LIQUID_CELLS_PER_TICK: int = 450
var _last_steam_msec: int = 0

const ENEMY_CHUNK_CHANCE: float = 0.52
const ENEMY_MAX_PER_CHUNK: int = 3
const ENEMY_SAFE_RADIUS: float = 20.0
const ENEMY_SPAWN_TRIES: int = 36
var _chunk_enemies: Dictionary = {}
var _active_spawn_keys: Dictionary = {}
var stage_enemy_spawns: bool = false
var enemy_visuals_loading: bool = false
var _staged_chunk_enemies: Dictionary[Vector2i, Array] = {}
var _staged_network_enemies: Dictionary[int, Dictionary] = {}
var _network_enemies_by_id: Dictionary = {}
const ENEMY_STATE_SNAPSHOT_INTERVAL: float = 1.0 / 12.0
var _enemy_state_snapshot_accum: float = 0.0
var _enemy_state_snapshot_sequence: int = 0
var _dead_spawns: Dictionary = {}
var _corpse_records: Dictionary = {}
var _delta_cells: Dictionary = {}
var _returned_rock: Dictionary = {}

const MAX_ACTIVE_FLARES: int = 6
const MAX_SPENT_FLARES: int = 100
signal terrain_opened(pos: Vector3, cells: Array[Vector2i])
signal terrain_modified(pos: Vector3, radius: float, strength: float, mat_id: int, op_seed: int)
signal enemy_killed(enemy_id: String, xp_reward: int, reward_multiplier: float)
signal ordinary_mine_enemy_killed

var active_flares: Array = []
var _spent_flares: Array = []

# Слуховой и звуковой слой: голоса врагов (тикают независимо от visible) и режиссёр страха.
var enemy_audio_scheduler: EnemyAudioScheduler = null
var dread_director: DreadDirector = null


static func _db() -> Variant:
	var loop := Engine.get_main_loop()
	if loop is SceneTree and (loop as SceneTree).root != null:
		return (loop as SceneTree).root.get_node_or_null("GameDB")
	return null


func _world_cfg() -> Dictionary:
	var db: Variant = _db()
	return db.get_world_global() if db != null else {}


func _ready() -> void:
	if not wall_material:
		wall_material = ShaderMaterial.new()
		wall_material.shader = preload("res://shaders/cave_wall.gdshader")
		wall_material.set_shader_parameter("chip_normal", preload("res://assets/textures/cave_chips_normal.png"))
	else:
		wall_material = wall_material.duplicate() as ShaderMaterial
	_configure_noise()

	if not liquid_material:
		liquid_material = ShaderMaterial.new()
		liquid_material.shader = preload("res://shaders/liquid.gdshader")
	var fog := FogVisibility.new()
	fog.name = "FogVisibility"
	fog.world_manager = self
	add_child(fog)

	_ensure_audio_layer()
	if Net.has_signal("liquid_cells_received") and not Net.liquid_cells_received.is_connected(apply_network_liquid_cells):
		Net.liquid_cells_received.connect(apply_network_liquid_cells)


# Голоса врагов и режиссёр страха — оба ребёнка WorldManager и умирают вместе с уровнем.
func _ensure_audio_layer() -> void:
	if enemy_audio_scheduler == null or not is_instance_valid(enemy_audio_scheduler):
		var sched := EnemyAudioScheduler.new()
		sched.name = "EnemyAudioScheduler"
		enemy_audio_scheduler = sched
		add_child(sched)
	if dread_director == null or not is_instance_valid(dread_director):
		var director := DreadDirector.new()
		director.name = "DreadDirector"
		director.world_manager = self
		dread_director = director
		add_child(director)


func set_level_and_seed(lvl: int, seed_val: int) -> void:
	_world_epoch += 1
	if not _wake_points.is_empty():
		_wake_points.fill(Vector4.ZERO)
		_wake_delay = 0.0
		if liquid_material != null:
			liquid_material.set_shader_parameter("wake_points", _wake_points)
	if not _water_impacts.is_empty():
		_water_impacts.fill(Vector4.ZERO)
		for splash in _water_splashes:
			if splash != null:
				splash.hide()
		if liquid_material != null:
			liquid_material.set_shader_parameter("water_impacts", _water_impacts)
	_stream_spawn_queue.clear()
	_staged_chunk_enemies.clear()
	_staged_network_enemies.clear()
	_active_liquids.clear()
	_water_flux.clear()
	_network_liquid_cells.clear()
	_pending_network_liquid_cells.clear()
	_network_snapshot_requested_chunks.clear()
	_network_initial_checksum_pending.clear()
	_conditional_chunk_requests.clear()
	_network_chunk_audit_pending.clear()
	_saved_chunk_versions.clear()
	_network_chunk_audit_time = 0.0
	_network_chunk_audit_cursor = 0
	_load_queue.clear()
	_load_queue_set.clear()
	_brush_queue.clear()
	_brush_accum_strength = 0.0
	_brush_accum_time = 0.0
	_dirty_wall_set.clear()
	_dirty_liquid_set.clear()
	_last_single_chunk = Vector2i(999999, 999999)
	current_level = clampi(lvl, 1, 5)
	world_seed = seed_val
	if MineTrace.enabled:
		MineTrace.level = current_level
		MineTrace.seed_value = world_seed
	_configure_noise()
	_apply_floor_biome_colors()


func warmup_enemy_visuals(camera: Camera3D, report_progress: Callable) -> void:
	if not is_instance_valid(camera) or DisplayServer.get_name() == "headless":
		return
	var tree: SceneTree = get_tree()
	var warmups := Node3D.new()
	warmups.name = "EnemyVisualWarmups"
	add_child(warmups)
	warmups.global_transform = camera.global_transform.translated_local(Vector3(0, -0.5, -3.5))
	for enemy_id: String in EnemyRegistry.SCRIPTS:
		if enemy_id == "player_zombie" and OS.get_cmdline_user_args().has("--mine-zombie-warmup-off"):
			continue
		var sample: EnemyBase = EnemyRegistry.create(enemy_id)
		sample.visual_warmup_only = true
		sample.process_mode = Node.PROCESS_MODE_DISABLED
		var started: int = MineTrace.start()
		warmups.add_child(sample)
		for frame in range(2):
			await tree.process_frame
			if not is_instance_valid(sample) or is_queued_for_deletion():
				return
		sample.hide()
		if started >= 0:
			MineTrace.span(&"npc_warmup", started, {"species": enemy_id})
		report_progress.call()


func emit_step_dust(at: Vector3, amount: int) -> void:
	if is_instance_valid(_wall_dust):
		at.y = get_floor_height_at(at) + 0.10
		_wall_dust.emit_step(at, amount)


func emit_rock_impact_dust(at: Vector3, amount: int) -> void:
	if is_instance_valid(_wall_dust):
		_wall_dust.emit_impact(at, amount)


func warmup_wall_dust(camera: Camera3D) -> void:
	if DisplayServer.get_name() == "headless" or is_instance_valid(_wall_dust):
		return
	_wall_dust = WallDustPool.new()
	_wall_dust.name = "WallDust"
	add_child(_wall_dust)
	_wall_dust.warmup(camera)


func set_floor_material(mat: ShaderMaterial) -> void:
	_floor_mat = mat
	_apply_floor_biome_colors()
	# Чанки уже загружены — им нужен тот же материал пола, что и статичной плоскости.
	for node_v in active_chunks.values():
		var node: ChunkNode = node_v as ChunkNode
		if node != null and is_instance_valid(node):
			node.set_floor_material(_floor_mat)


func set_floor_node(node: MeshInstance3D) -> void:
	_floor_mesh_node = node


func get_floor_node() -> MeshInstance3D:
	return _floor_mesh_node


func update_floor_follow(pos: Vector3) -> void:
	if _floor_mesh_node != null and is_instance_valid(_floor_mesh_node):
		_floor_mesh_node.global_position = Vector3(pos.x, 0.0, pos.z)


func _apply_floor_biome_colors() -> void:
	if _floor_mat == null or biome == null:
		return
	_floor_mat.set_shader_parameter("color_primary", biome.floor_primary)
	_floor_mat.set_shader_parameter("color_secondary", biome.floor_secondary)
	_floor_mat.set_shader_parameter("color_accent", biome.floor_accent)
	_floor_mat.set_shader_parameter("biome_level", current_level)
	_floor_mat.set_shader_parameter("ground_mask_tex", GroundSurface.ensure_mask_texture())
	_floor_mat.set_shader_parameter("ground_mask_tile", GroundSurface.TILE_SIZE)
	_floor_mat.set_shader_parameter("ground_mask_offset", GroundSurface.mask_offset(current_level, world_seed))
	_floor_mat.set_shader_parameter("ground_dust_threshold", GroundSurface.dust_threshold(current_level))
	_floor_mat.set_shader_parameter("ground_slime_threshold", GroundSurface.slime_threshold(current_level))
	_floor_mat.set_shader_parameter("ground_slime_on", 1.0 if GroundSurface.is_slime_level(current_level) else 0.0)


func _configure_noise() -> void:
	biome = BiomeConfig.for_level(current_level)
	if wall_material != null:
		wall_material.set_shader_parameter("strata_slope", biome.strata_slope)
		wall_material.set_shader_parameter("strata_strength", biome.strata_strength)
		wall_material.set_shader_parameter("fracture_strength", biome.fracture_strength)
		wall_material.set_shader_parameter("rock_roughness_offset", biome.roughness_offset)
		var db: Variant = BiomeConfig._db()
		var level: Dictionary = db.get_level_def(current_level) if db != null else {}
		var moss: Dictionary = level.get("wall_moss", {})
		var coverage := clampf(float(moss.get("coverage", 0.0)), 0.0, 1.0)
		if DisplayServer.get_name() == "headless" or OS.get_cmdline_user_args().has("--mine-moss-off"):
			coverage = 0.0
		wall_material.set_shader_parameter("moss_coverage", coverage)
		wall_material.set_shader_parameter("moss_emission", maxf(0.0, float(moss.get("emission", 0.0))))
		wall_material.set_shader_parameter("moss_color", Color.from_string(str(moss.get("color", "")), Color.WHITE))
		wall_material.set_shader_parameter("moss_lift_clearance", maxf(0.0, float(moss.get("lift_clearance", 0.0))))
		# Stable offset for this visual pattern, independent of terrain and enemy RNG.
		wall_material.set_shader_parameter("moss_seed_offset", Vector2(
			float(world_seed & 0xffff), float((world_seed >> 16) & 0xffff)) * 0.125)
		var cilia: Dictionary = level.get("wall_cilia", {})
		wall_material.set_shader_parameter("cilia_coverage", clampf(float(cilia.get("coverage", 0.0)), 0.0, 1.0))
		wall_material.set_shader_parameter("cilia_color", Color.from_string(str(cilia.get("color", "")), Color.WHITE))
		wall_material.set_shader_parameter("cilia_emission", maxf(0.0, float(cilia.get("emission", 0.0))))
		var phosphor: Dictionary = level.get("wall_phosphor", {})
		wall_material.set_shader_parameter("phosphor_color", Color.from_string(str(phosphor.get("color", "")), Color.WHITE))
		wall_material.set_shader_parameter("phosphor_emission", maxf(0.0, float(phosphor.get("emission", 0.0))))
		wall_material.set_shader_parameter("phosphor_radius", maxf(0.05, float(phosphor.get("radius", 0.5))))

	var cfg: Dictionary = _world_cfg()
	_terrain_generator = TerrainGenerator.new(current_level, world_seed, biome, cfg)
	# The background generator owns its noise resources independently of synchronous reads.
	_stream_generator = TerrainGenerator.new(current_level, world_seed, BiomeConfig.for_level(current_level), cfg)


func _physics_process(_delta: float) -> void:
	_pathfinds_this_tick = 0


func _process(delta: float) -> void:
	_update_water_impacts(delta)
	_flux_age += delta
	if not _water_flux.is_empty() and _flux_age > LIQUID_TICK_INTERVAL * 2.0:
		_water_flux.clear()
	var can_publish: bool = not (limit_heavy_builds and _prefer_wall_build and not _dirty_wall_set.is_empty())
	var loaded_this_frame: int = int(_advance_chunk_stream(can_publish))


	# Periodic CLIENT audit is throttled and spreads requests across frames.
	if NetUtil.is_client():
		_network_chunk_audit_time += delta
		if _network_chunk_audit_time >= NETWORK_CHUNK_AUDIT_INTERVAL and not active_chunks.is_empty():
			_network_chunk_audit_time = 0.0
			var audit_coords: Array = active_chunks.keys()
			audit_coords.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return a.x < b.x or (a.x == b.x and a.y < b.y))
			var audit_count: int = mini(NETWORK_CHUNK_AUDIT_BATCH, audit_coords.size())
			for audit_i in range(audit_count):
				var audit_index: int = (_network_chunk_audit_cursor + audit_i) % audit_coords.size()
				var audit_coord: Vector2i = audit_coords[audit_index]
				if conditional_chunk_sync:
					_request_conditional_chunk(audit_coord)
				elif not _network_chunk_audit_pending.has(audit_coord):
					_network_chunk_audit_pending[audit_coord] = true
					Net.request_network_chunk_checksum(audit_coord)
			_network_chunk_audit_cursor = (_network_chunk_audit_cursor + audit_count) % audit_coords.size()

	# Шаговое применение накопленных изменений кисти по таймеру/порогу.
	if not _brush_queue.is_empty():
		_brush_accum_time += delta
		if _brush_accum_strength >= BRUSH_STEP_STRENGTH or _brush_accum_time >= BRUSH_STEP_INTERVAL:
			flush_brush_queue()

	# Жидкости тикают по таймеру, а не каждый кадр: клеточный автомат дорогой,
	# и при 60 FPS он съедал сотни клеток * чтение сетки на кадр.
	# В кадре с загрузкой чанка тик откладываем: накопитель не сбрасывается,
	# поэтому тик выполнится на следующем кадре без загрузки.
	if NetUtil.is_offline() or NetUtil.is_authority():
		_liquid_tick_accum += delta
		if _liquid_tick_accum >= LIQUID_TICK_INTERVAL and loaded_this_frame == 0:
			_liquid_tick_accum = fmod(_liquid_tick_accum, LIQUID_TICK_INTERVAL)
			_step_liquids()
	if Net.mode == Net.MODE_HOST:
		_network_liquid_flush_accum += delta
		if _network_liquid_flush_accum >= NETWORK_LIQUID_FLUSH_INTERVAL:
			_network_liquid_flush_accum = fmod(_network_liquid_flush_accum, NETWORK_LIQUID_FLUSH_INTERVAL)
			_flush_network_liquid_cells()

	# Пересборка чанков идёт порциями из накопленных списков грязных координат.
	_collect_dirty_chunks()
	_poll_wall_job()

	var rebuilt: int = 0
	var max_rebuilds: int = 1 if loaded_this_frame > 0 else _MAX_REBUILD_PER_FRAME
	if limit_heavy_builds:
		max_rebuilds = 1 - loaded_this_frame
		# Alternate when both queues have work. Keep the existing focus order within streaming.
		_prefer_wall_build = loaded_this_frame > 0
	for coord: Vector2i in _rebuild_list:
		if rebuilt >= max_rebuilds:
			break
		var node: ChunkNode = active_chunks.get(coord) as ChunkNode
		var data: ChunkData = chunk_data_map.get(coord) as ChunkData
		if _use_wall_worker and not _wall_build_ready(node, data):
			continue
		if MineTrace.enabled:
			MineTrace.mark(&"wall_dequeue", MineTrace.chunk_fields(coord, get_chunk_version(coord)))
			if _dirty_liquid_set.has(coord):
				MineTrace.mark(&"liquid_dequeue", MineTrace.chunk_fields(coord, get_chunk_version(coord)))
		_dirty_wall_set.erase(coord)
		_dirty_liquid_set.erase(coord)
		if node and data and data.is_dirty:
			if _use_wall_worker and _wall_job != null:
				node.publish_wall_build(data, _wall_job.result, wall_material, liquid_material, _floor_mat)
				_wall_job = null
			else:
				node.rebuild(data, null, wall_material, liquid_material, biome, _floor_mat)
			data.is_dirty = false
			data.is_liquid_dirty = false
			rebuilt += 1

	var liq_rebuilt: int = int(_advance_liquid_mesh())


	_drain_enemy_spawn_queue()
	_tick_network_enemy_states(delta)
	if MineTrace.enabled:
		MineTrace.mark(&"world_frame", {"load_queue": _load_queue.size(), "wall_queue": _dirty_wall_set.size(), "liquid_queue": _dirty_liquid_set.size(), "brush_queue": _brush_queue.size(), "loaded": loaded_this_frame, "wall_rebuilt": rebuilt, "liquid_rebuilt": liq_rebuilt})


func _advance_liquid_mesh() -> bool:
	var published: bool = false
	if _liquid_task >= 0:
		if not WorkerThreadPool.is_task_completed(_liquid_task):
			return false
		WorkerThreadPool.wait_for_task_completion(_liquid_task)
		_liquid_task = -1
		var job: LiquidMeshJob = _liquid_job
		_liquid_job = null
		var coord: Vector2i = job.snapshot.chunk_coord
		var data: ChunkData = chunk_data_map.get(coord) as ChunkData
		var node: ChunkNode = active_chunks.get(coord) as ChunkNode
		if MineTrace.enabled:
			MineTrace.mark(&"liquid_mesh_worker", {"elapsed_us": job.elapsed_us, "coord": coord})
		if node != null and node.get_instance_id() == job.node_id and data != null \
				and data.is_liquid_dirty and not _dirty_wall_set.has(coord) and job.matches(data):
			if MineTrace.enabled:
				MineTrace.mark(&"liquid_dequeue", MineTrace.chunk_fields(coord, data.chunk_version))
			node.rebuild_liquid(data, liquid_material, false, job.arrays)
			data.is_liquid_dirty = false
			_dirty_liquid_set.erase(coord)
			published = true
		elif _dirty_liquid_set.has(coord):
			# Let other chunks proceed when this one changed during the build.
			_dirty_liquid_set.erase(coord)
			_dirty_liquid_set[coord] = true

	for coord: Vector2i in _dirty_liquid_set:
		if _dirty_wall_set.has(coord):
			continue
		var data: ChunkData = chunk_data_map.get(coord) as ChunkData
		var node: ChunkNode = active_chunks.get(coord) as ChunkNode
		if node == null or data == null or not data.is_liquid_dirty:
			continue
		_liquid_job = LiquidMeshJob.new(data, float(_world_cfg().get("water_full_depth", 1.25)), node.get_instance_id())
		_liquid_task = WorkerThreadPool.add_task(_liquid_job.run, false, "Mine liquid geometry")
		break
	return published


func _poll_wall_job() -> void:
	if _wall_task >= 0:
		if not WorkerThreadPool.is_task_completed(_wall_task):
			return
		WorkerThreadPool.wait_for_task_completion(_wall_task)
		_wall_task = -1
		if MineTrace.enabled:
			MineTrace.mark(&"wall_job_complete", MineTrace.chunk_fields(_wall_job.data.chunk_coord).merged({
				"compute_us": _wall_job.finished_us - _wall_job.started_us,
			}))
	if _wall_job == null:
		return
	var coord: Vector2i = _wall_job.data.chunk_coord
	var node: ChunkNode = active_chunks.get(coord) as ChunkNode
	if _wall_job_epoch != _world_epoch or not is_instance_valid(node) \
			or node.get_instance_id() != _wall_job_node_id or not _dirty_wall_set.has(coord):
		_wall_job = null
		if MineTrace.enabled:
			MineTrace.mark(&"wall_job_discard", MineTrace.chunk_fields(coord))


func _wall_build_ready(node: ChunkNode, data: ChunkData) -> bool:
	if _wall_task >= 0:
		return false
	if _wall_job != null and _wall_job_node_id != node.get_instance_id():
		return false
	var settings: Dictionary = ChunkMesher.capture_build_settings(biome)
	if _wall_job != null:
		if not _wall_job.result.is_empty() and _wall_job.matches(data) and _wall_job.settings == settings:
			return true
		_wall_job = null
		if MineTrace.enabled:
			MineTrace.mark(&"wall_job_discard", MineTrace.chunk_fields(data.chunk_coord, data.chunk_version))
		# Continuous edits can repeatedly supersede work. Publish synchronously within the
		# existing frame budget once this coordinate has waited long enough.
		if Time.get_ticks_usec() - _wall_job_first_us >= WALL_JOB_MAX_AGE_US:
			if MineTrace.enabled:
				MineTrace.mark(&"wall_job_fallback", MineTrace.chunk_fields(data.chunk_coord, data.chunk_version))
			return true
	else:
		_wall_job_first_us = Time.get_ticks_usec()
	_wall_job_node_id = node.get_instance_id()
	_wall_job_epoch = _world_epoch
	_wall_job = ChunkMeshJob.new(data, settings, MineTrace.enabled)
	_wall_task = WorkerThreadPool.add_task(_wall_job.run, false, "Mine wall geometry")
	return false


func _exit_tree() -> void:
	if _liquid_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_liquid_task)
		_liquid_task = -1
		_liquid_job = null
	if _stream_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_stream_task)
		_stream_task = -1
	_discard_chunk_stream()
	if _wall_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_wall_task)
		_wall_task = -1
	_wall_job = null


func _tick_network_enemy_states(delta: float) -> void:
	if NetUtil.is_authority() and not NetUtil.is_offline():
		_enemy_state_snapshot_accum += delta
		if _enemy_state_snapshot_accum < ENEMY_STATE_SNAPSHOT_INTERVAL:
			return
		_enemy_state_snapshot_accum = fmod(_enemy_state_snapshot_accum, ENEMY_STATE_SNAPSHOT_INTERVAL)
		_enemy_state_snapshot_sequence += 1
		var states: Array = get_network_enemy_states()
		if not states.is_empty():
			Net.broadcast_enemy_states(_enemy_state_snapshot_sequence, states)
	elif NetUtil.is_client():
		for raw_enemy in _network_enemies_by_id.values():
			var enemy: EnemyBase = raw_enemy as EnemyBase
			if enemy != null and is_instance_valid(enemy):
				enemy.tick_network_interpolation()


func get_network_enemy_states() -> Array:
	var result: Array = []
	if not NetUtil.is_authority() or NetUtil.is_offline():
		return result
	for raw_id in _network_enemies_by_id.keys():
		var enemy: EnemyBase = _network_enemies_by_id.get(raw_id) as EnemyBase
		if enemy == null or not is_instance_valid(enemy) or enemy.is_dead():
			continue
		result.append({
			"net_id": enemy.net_id,
			"position": enemy.global_position,
			"velocity": enemy.velocity,
			"yaw": enemy.visual.rotation.y if enemy.visual != null else enemy.rotation.y,
			"state": int(enemy.state),
			"attack_winding_up": enemy.attack != null and enemy.attack.is_winding_up,
			"health": enemy.health.health if enemy.health != null else 0.0,
			"max_health": enemy.health.max_health if enemy.health != null else 1.0,
			"entity_possessed": enemy.entity_possessed,
		})
	return result


func apply_network_enemy_hit(net_id: int, amount: float, direction: Vector3,
		hit_position: Vector3, damage_type: int, crit: bool,
		current_health: float, max_health: float) -> void:
	if not NetUtil.is_client() or net_id <= 0:
		return
	if _staged_network_enemies.has(net_id):
		_staged_network_enemies[net_id]["hit"] = [amount, direction, hit_position, damage_type,
			crit, current_health, max_health]
		return
	var enemy: EnemyBase = _network_enemies_by_id.get(net_id) as EnemyBase
	if enemy == null or not is_instance_valid(enemy):
		return
	enemy.apply_network_hit_feedback(amount, direction, hit_position, damage_type,
		crit, current_health, max_health)


func apply_network_enemy_states(_sequence: int, states: Array) -> void:
	if not NetUtil.is_client() or states.size() > 512:
		return
	for raw_state in states:
		if typeof(raw_state) != TYPE_DICTIONARY:
			continue
		var record: Dictionary = raw_state
		var net_id: int = int(record.get("net_id", 0))
		if _staged_network_enemies.has(net_id):
			var pending: Dictionary = _staged_network_enemies[net_id]
			var previous: Dictionary = pending.get("state", {})
			if previous.is_empty() or int(record.get("stamp", 0)) >= int(previous.get("stamp", 0)):
				pending["state"] = record
			continue
		var enemy: EnemyBase = _network_enemies_by_id.get(net_id) as EnemyBase
		if enemy == null or not is_instance_valid(enemy):
			continue
		enemy.receive_network_snapshot(record)


func _mark_wall_dirty(coord: Vector2i) -> void:
	if MineTrace.enabled and not _dirty_wall_set.has(coord):
		MineTrace.mark(&"wall_enqueue", MineTrace.chunk_fields(coord, get_chunk_version(coord)))
	_dirty_wall_set[coord] = true


func _mark_liquid_dirty(coord: Vector2i) -> void:
	if MineTrace.enabled and not _dirty_liquid_set.has(coord):
		MineTrace.mark(&"liquid_enqueue", MineTrace.chunk_fields(coord, get_chunk_version(coord)))
	_dirty_liquid_set[coord] = true


# Собираем очереди пересборки из накопленных «грязных» чанков.
func _collect_dirty_chunks() -> void:
	_rebuild_list.clear()

	var wall_keys: Array = _dirty_wall_set.keys()
	for k in wall_keys:
		var coord: Vector2i = k as Vector2i
		if not active_chunks.has(coord):
			if MineTrace.enabled:
				MineTrace.mark(&"wall_discard", MineTrace.chunk_fields(coord, -1))
			_dirty_wall_set.erase(coord)
			continue
		var data: ChunkData = chunk_data_map.get(coord) as ChunkData
		if data != null and data.is_dirty:
			_rebuild_list.append(coord)
		else:
			if MineTrace.enabled:
				MineTrace.mark(&"wall_discard", MineTrace.chunk_fields(coord, -1))
			_dirty_wall_set.erase(coord)

	var liq_keys: Array = _dirty_liquid_set.keys()
	for k in liq_keys:
		var coord: Vector2i = k as Vector2i
		if _dirty_wall_set.has(coord):
			continue
		if not active_chunks.has(coord):
			if MineTrace.enabled:
				MineTrace.mark(&"liquid_discard", MineTrace.chunk_fields(coord, -1))
			_dirty_liquid_set.erase(coord)
			continue
		var data: ChunkData = chunk_data_map.get(coord) as ChunkData
		if data == null or not data.is_liquid_dirty:
			if MineTrace.enabled:
				MineTrace.mark(&"liquid_discard", MineTrace.chunk_fields(coord, -1))
			_dirty_liquid_set.erase(coord)


func make_brush_op_seed(op_id: int) -> int:
	# Stable seed derived only from host world identity and operation ID.
	var seed_value: int = world_seed & 0x7fffffff
	seed_value ^= (current_level * 0x45d9f3b) & 0x7fffffff
	seed_value ^= (op_id * 0x27d4eb2d) & 0x7fffffff
	seed_value = (seed_value ^ (seed_value >> 16)) & 0x7fffffff
	return maxi(seed_value, 1)


func _brush_random_float() -> float:
	# Unseeded calls intentionally preserve the legacy global RNG path (OFFLINE).
	return _brush_rng.randf() if _brush_rng_enabled else randf()


func _mark_brush_chunk_changed(coord: Vector2i) -> void:
	var chunk: ChunkData = chunk_data_map.get(coord) as ChunkData
	if chunk == null:
		return
	if _brush_version_tracking:
		if _brush_changed_chunks.has(coord):
			return
		_brush_changed_chunks[coord] = true
	chunk.chunk_version += 1


func get_chunk_version(coord: Vector2i) -> int:
	var chunk: ChunkData = chunk_data_map.get(coord) as ChunkData
	return chunk.chunk_version if chunk != null else 0


# Накопить изменение кисти и применить шагом (в _process по порогу/таймеру
# или принудительно через flush_brush_queue()).
func queue_brush(
	world_pos: Vector3,
	radius: float,
	delta_strength: float,
	mode_material: int = -1,
	can_dig_rock: bool = true,
	can_dig_ore: bool = true,
	record_delta: bool = true,
	rock_hardness_mult: float = -1.0,
	material_whitelist: Array = [],
	ore_strength_mult: float = 1.0,
	op_seed: int = -1
) -> void:
	_brush_queue.append({
		"world_pos": world_pos,
		"radius": radius,
		"delta_strength": delta_strength,
		"mode_material": mode_material,
		"can_dig_rock": can_dig_rock,
		"can_dig_ore": can_dig_ore,
		"record_delta": record_delta,
		"rock_hardness_mult": rock_hardness_mult,
		"material_whitelist": material_whitelist,
		"ore_strength_mult": ore_strength_mult,
		"op_seed": op_seed,
	})
	_brush_accum_strength += absf(delta_strength)
	if _brush_accum_strength >= BRUSH_STEP_STRENGTH:
		flush_brush_queue()


func flush_brush_queue() -> Array[Dictionary]:
	var results: Array[Dictionary] = []
	if _brush_queue.is_empty():
		_brush_accum_strength = 0.0
		_brush_accum_time = 0.0
		return results
	var batch: Array[Dictionary] = _brush_queue.duplicate()
	_brush_queue.clear()
	_brush_accum_strength = 0.0
	_brush_accum_time = 0.0
	for item: Dictionary in batch:
		var res: Dictionary = apply_brush(
			item["world_pos"] as Vector3,
			float(item["radius"]),
			float(item["delta_strength"]),
			int(item["mode_material"]),
			bool(item["can_dig_rock"]),
			bool(item["can_dig_ore"]),
			bool(item["record_delta"]),
			float(item["rock_hardness_mult"]),
			item["material_whitelist"] as Array,
			float(item["ore_strength_mult"]),
			int(item.get("op_seed", -1))
		)
		results.append(res)
	return results


func _start_chunk_stream() -> void:
	if _load_queue.is_empty():
		return
	var best_i: int = 0
	var best_d: int = 1 << 30
	var best_focus_i: int = 0
	var focus_count: int = maxi(_focus_chunks.size(), 1)
	for i in range(_load_queue.size()):
		var c: Vector2i = _load_queue[i]
		var candidate_d: int = 1 << 30
		var candidate_focus_i: int = 0
		for focus_i in range(_focus_chunks.size()):
			var focus: Vector2i = _focus_chunks[focus_i]
			var d: int = (c.x - focus.x) * (c.x - focus.x) + (c.y - focus.y) * (c.y - focus.y)
			if d < candidate_d:
				candidate_d = d
				candidate_focus_i = focus_i
		var candidate_tie: int = (candidate_focus_i - _focus_load_cursor + focus_count) % focus_count
		var best_tie: int = (best_focus_i - _focus_load_cursor + focus_count) % focus_count
		if candidate_d < best_d or (candidate_d == best_d and candidate_tie < best_tie):
			best_d = candidate_d
			best_i = i
			best_focus_i = candidate_focus_i
	if not _focus_chunks.is_empty():
		_focus_load_cursor = (best_focus_i + 1) % _focus_chunks.size()
	var coord: Vector2i = _load_queue[best_i]
	var data: ChunkData = chunk_data_map.get(coord) as ChunkData
	_stream_job = ChunkStreamJob.new(coord, _world_epoch, data, _stream_generator,
		_world_cfg().duplicate(true), ChunkMesher.capture_build_settings(biome), MineTrace.enabled)
	_stream_task = WorkerThreadPool.add_task(_stream_job.run, false, "Mine chunk preparation")


func _advance_chunk_stream(can_publish: bool) -> bool:
	if not can_publish:
		return false
	if not _stream_spawn_queue.is_empty():
		var spawn_coord: Vector2i = _stream_spawn_queue.pop_front()
		if active_chunks.has(spawn_coord):
			_spawn_chunk_enemies(spawn_coord)
		return true
	if _stream_job == null:
		_start_chunk_stream()
		return false
	if _stream_task >= 0:
		if not WorkerThreadPool.is_task_completed(_stream_task):
			return false
		WorkerThreadPool.wait_for_task_completion(_stream_task)
		_stream_task = -1
		if MineTrace.enabled:
			MineTrace.mark(&"stream_prepared", MineTrace.chunk_fields(_stream_job.coord).merged({
				"generate_us": _stream_job.generation_us,
				"wall_us": _stream_job.wall.finished_us - _stream_job.wall.started_us,
			}))
	var coord: Vector2i = _stream_job.coord
	if _stream_job.epoch != _world_epoch or not _load_queue_set.has(coord) or active_chunks.has(coord):
		_discard_chunk_stream()
		_start_chunk_stream()
		return false
	var data: ChunkData = chunk_data_map.get(coord) as ChunkData
	if data == null:
		data = _stream_job.generated
		_register_chunk_data(coord, data)
	_apply_pending_network_liquid_cells(coord, data)
	if not _stream_job.wall.matches(data):
		# A brush, snapshot or saved delta changed the canonical data after capture.
		_discard_chunk_stream()
		_stream_job = ChunkStreamJob.new(coord, _world_epoch, data, _stream_generator,
			{}, ChunkMesher.capture_build_settings(biome), MineTrace.enabled)
		_stream_task = WorkerThreadPool.add_task(_stream_job.run, false, "Mine chunk preparation")
		return false
	var started: int = MineTrace.start()
	if _stream_node == null:
		_stream_node = _new_chunk_node(coord)
		_stream_node.prepare_initial_meshes(data, _stream_job.wall.result, _stream_job.floor_result)
		if started >= 0:
			MineTrace.span(&"stream_publish_mesh", started, MineTrace.chunk_fields(coord, data.chunk_version))
		return true

	# Keep the chunk outside the tree until its floor and wall shapes are ready.
	var node: ChunkNode = _stream_node
	_stream_node = null
	node.finish_initial_build(data, _stream_job.wall.result, _stream_job.floor_result,
		wall_material, liquid_material, _floor_mat)
	_activate_chunk(coord, data, node, true)
	_load_queue.erase(coord)
	_load_queue_set.erase(coord)
	_stream_job = null
	if started >= 0:
		MineTrace.span(&"stream_activate", started, MineTrace.chunk_fields(coord, data.chunk_version))
	_start_chunk_stream()
	return true


func _discard_chunk_stream() -> void:
	_stream_job = null
	if is_instance_valid(_stream_node):
		_stream_node.free()
		_stream_node = null


func update_chunks_around(positions, immediate: bool = false, immediate_radius: int = -1) -> void:
	if positions.is_empty():
		return
	var first_pos: Vector3 = positions[0] as Vector3
	update_floor_follow(first_pos)

	_focus_chunks.clear()
	for pos: Vector3 in positions:
		var focus := Vector2i(
			floori(pos.x / float(ChunkData.CHUNK_SIZE)),
			floori(pos.z / float(ChunkData.CHUNK_SIZE))
		)
		if not _focus_chunks.has(focus):
			_focus_chunks.append(focus)
	if _focus_load_cursor >= _focus_chunks.size():
		_focus_load_cursor = 0

	var focus_cx: int = floori(first_pos.x / float(ChunkData.CHUNK_SIZE))
	var focus_cz: int = floori(first_pos.z / float(ChunkData.CHUNK_SIZE))
	_last_focus_chunk = Vector2i(focus_cx, focus_cz)

	# Быстрый выход: один игрок не сменил чанк и очередь загрузки пуста.
	if not immediate and positions.size() == 1 and _last_focus_chunk == _last_single_chunk and _load_queue.is_empty():
		return
	if positions.size() == 1:
		_last_single_chunk = _last_focus_chunk
	else:
		_last_single_chunk = Vector2i(999999, 999999)

	var needed: Dictionary = {}
	for focus: Vector2i in _focus_chunks:
		for dz in range(-active_radius, active_radius + 1):
			for dx in range(-active_radius, active_radius + 1):
				needed[Vector2i(focus.x + dx, focus.y + dz)] = true

	for key: Vector2i in active_chunks.keys():
		if not needed.has(key):
			_unload_chunk(key)

	if not _load_queue.is_empty():
		var kept: Array[Vector2i] = []
		for q: Vector2i in _load_queue:
			if needed.has(q) and not active_chunks.has(q):
				kept.append(q)
			else:
				if MineTrace.enabled:
					MineTrace.mark(&"load_discard", MineTrace.chunk_fields(q, -1))
				_load_queue_set.erase(q)
		_load_queue = kept

	for key: Vector2i in needed:
		if active_chunks.has(key):
			continue
		var offset: Vector2i = (key - _last_focus_chunk).abs()
		if immediate and (immediate_radius < 0 or maxi(offset.x, offset.y) <= immediate_radius):
			_load_queue_set.erase(key)
			_load_chunk(key, immediate_radius >= 0)
		elif not _load_queue_set.has(key):
			_load_queue_set[key] = true
			_load_queue.append(key)
			if MineTrace.enabled:
				MineTrace.mark(&"load_enqueue", MineTrace.chunk_fields(key, -1))

	if immediate:
		if immediate_radius < 0:
			_load_queue.clear()
			_load_queue_set.clear()
		else:
			_load_queue = _load_queue.filter(func(key: Vector2i) -> bool: return _load_queue_set.has(key))


func _load_chunk(coord: Vector2i, stage_spawn: bool = false) -> void:
	var s0_started: int = MineTrace.start()
	var data: ChunkData = _get_or_create_data(coord)
	_apply_pending_network_liquid_cells(coord, data)

	var node: ChunkNode = _new_chunk_node(coord)
	node.rebuild(data, null, wall_material, liquid_material, biome, _floor_mat)
	_activate_chunk(coord, data, node, stage_spawn)
	if s0_started >= 0:
		MineTrace.span(&"load", s0_started, MineTrace.chunk_fields(coord, data.chunk_version))
func _new_chunk_node(coord: Vector2i) -> ChunkNode:
	var node := ChunkNode.new()
	node.name = "Chunk_%d_%d" % [coord.x, coord.y]
	node.position = Vector3(
		coord.x * ChunkData.CHUNK_SIZE,
		0.0,
		coord.y * ChunkData.CHUNK_SIZE
	)
	return node


func _activate_chunk(coord: Vector2i, data: ChunkData, node: ChunkNode, stage_spawn: bool) -> void:
	data.is_dirty = false
	data.is_liquid_dirty = false
	if MineTrace.enabled:
		_trace_dirty_removed(coord)
	_dirty_wall_set.erase(coord)
	_dirty_liquid_set.erase(coord)
	add_child(node)
	active_chunks[coord] = node
	if stage_spawn and not NetUtil.is_client():
		_stream_spawn_queue.append(coord)
	elif not stage_spawn:
		_spawn_chunk_enemies(coord)
	if NetUtil.is_client() and not _network_snapshot_requested_chunks.has(coord):
		_network_snapshot_requested_chunks[coord] = true
		if conditional_chunk_sync:
			_request_conditional_chunk(coord)
		elif initial_chunk_checksum_first:
			_network_initial_checksum_pending[coord] = true
			Net.request_network_chunk_checksum(coord)
		else:
			Net.request_network_chunk_snapshot(coord)


func _unload_chunk(coord: Vector2i) -> void:
	_stream_spawn_queue.erase(coord)
	_staged_chunk_enemies.erase(coord)
	var s0_started: int = MineTrace.start()
	_network_snapshot_requested_chunks.erase(coord)
	_network_initial_checksum_pending.erase(coord)
	_conditional_chunk_requests.erase(coord)
	_network_chunk_audit_pending.erase(coord)
	_despawn_chunk_enemies(coord)
	if MineTrace.enabled:
		_trace_dirty_removed(coord)
	_dirty_wall_set.erase(coord)
	_dirty_liquid_set.erase(coord)
	var node: ChunkNode = active_chunks.get(coord)
	if node:
		node.queue_free()
		active_chunks.erase(coord)
	if s0_started >= 0:
		MineTrace.span(&"unload", s0_started, MineTrace.chunk_fields(coord, -1))


func _trace_dirty_removed(coord: Vector2i) -> void:
	if _dirty_wall_set.has(coord):
		MineTrace.mark(&"wall_discard", MineTrace.chunk_fields(coord))
	if _dirty_liquid_set.has(coord):
		MineTrace.mark(&"liquid_discard", MineTrace.chunk_fields(coord))


func _world_to_chunk(pos: Vector3) -> Vector2i:
	return Vector2i(
		floori(pos.x / float(ChunkData.CHUNK_SIZE)),
		floori(pos.z / float(ChunkData.CHUNK_SIZE))
	)


## Ищет место на уже загруженном полу. Отсутствующие чанки не создаются.
func has_active_floor_at(pos: Vector3) -> bool:
	return active_chunks.has(_world_to_chunk(pos))


func find_active_ground_spawn(origin: Vector3, clearance: float) -> Variant:
	if not has_active_floor_at(origin):
		return null
	for radius in range(4):
		for dz in range(-radius, radius + 1):
			for dx in range(-radius, radius + 1):
				if maxi(absi(dx), absi(dz)) != radius:
					continue
				var candidate := origin + Vector3(float(dx), 0.0, float(dz))
				var clear: bool = true
				for offset in [Vector2.ZERO, Vector2(clearance, 0), Vector2(-clearance, 0), Vector2(0, clearance), Vector2(0, -clearance)]:
					var probe := candidate + Vector3(offset.x, 0.0, offset.y)
					if not active_chunks.has(_world_to_chunk(probe)) or not is_cell_walkable_cached(roundi(probe.x), roundi(probe.z)):
						clear = false
						break
				if clear:
					candidate.y = get_floor_height_at(candidate)
					return candidate
	return null


func _generate_chunk_data(coord: Vector2i) -> ChunkData:
	var started: int = MineTrace.start()
	var data: ChunkData = _terrain_generator.generate(coord, _world_cfg())
	_mark_wall_dirty(coord)
	_mark_liquid_dirty(coord)
	if started >= 0:
		MineTrace.span(&"generate", started, MineTrace.chunk_fields(coord))
	return data


func _pick_rock_or_ore(wx: float, wz: float, ring: int, cfg: Dictionary = {}) -> int:
	return _terrain_generator._pick_rock_or_ore(wx, wz, ring, cfg)


func _get_water_well_info(wx: float, wz: float) -> Dictionary:
	return _terrain_generator._get_water_well_info(wx, wz)


func get_floor_height_at(world_pos: Vector3) -> float:
	var gx0: int = floori(world_pos.x)
	var gz0: int = floori(world_pos.z)
	var fx: float = clampf(world_pos.x - float(gx0), 0.0, 1.0)
	var fz: float = clampf(world_pos.z - float(gz0), 0.0, 1.0)
	var cx: int = floori(float(gx0) / float(ChunkData.CHUNK_SIZE))
	var cz: int = floori(float(gz0) / float(ChunkData.CHUNK_SIZE))
	var data: ChunkData = chunk_data_map.get(Vector2i(cx, cz)) as ChunkData
	if data != null:
		var lx: int = gx0 - cx * ChunkData.CHUNK_SIZE
		var lz: int = gz0 - cz * ChunkData.CHUNK_SIZE
		if lx >= 0 and lx < ChunkData.CHUNK_SIZE and lz >= 0 and lz < ChunkData.CHUNK_SIZE:
			var h00: float = data.get_floor_height(lx,     lz    )
			var h10: float = data.get_floor_height(lx + 1, lz    )
			var h01: float = data.get_floor_height(lx,     lz + 1)
			var h11: float = data.get_floor_height(lx + 1, lz + 1)
			return lerpf(lerpf(h00, h10, fx), lerpf(h01, h11, fx), fz)
	if _terrain_generator != null:
		var lift_safe: float = float(_world_cfg().get("lift_safe_radius", 5.8))
		return _terrain_generator._compute_base_floor_height(world_pos.x, world_pos.z, lift_safe)
	return 0.0


# ─── Глобальный доступ к узлам ────────────────────────────────
func _get_global_density(gx: int, gz: int) -> int:
	var cx: int = int(floor(float(gx) / float(ChunkData.CHUNK_SIZE)))
	var cz: int = int(floor(float(gz) / float(ChunkData.CHUNK_SIZE)))
	var lx: int = gx - cx * ChunkData.CHUNK_SIZE
	var lz: int = gz - cz * ChunkData.CHUNK_SIZE
	if lx < 0 or lx >= ChunkData.GRID_SIZE or lz < 0 or lz >= ChunkData.GRID_SIZE:
		return 0
	var data := _brush_data(Vector2i(cx, cz))
	return data.density[data.get_index(lx, lz)]


func _brush_data(coord: Vector2i) -> ChunkData:
	var cached: ChunkData = _brush_data_cache.get(coord) as ChunkData
	if cached != null:
		return cached
	var data: ChunkData = _get_or_create_data(coord)
	_brush_data_cache[coord] = data
	return data


func _set_global_density(gx: int, gz: int, val: int, mat: int = -1) -> void:
	var cx: int = int(floor(float(gx) / float(ChunkData.CHUNK_SIZE)))
	var cz: int = int(floor(float(gz) / float(ChunkData.CHUNK_SIZE)))
	var lx: int = gx - cx * ChunkData.CHUNK_SIZE
	var lz: int = gz - cz * ChunkData.CHUNK_SIZE
	if lx < 0 or lx >= ChunkData.GRID_SIZE or lz < 0 or lz >= ChunkData.GRID_SIZE:
		return
	var coord := Vector2i(cx, cz)
	var data := _get_or_create_data(coord)
	var idx := data.get_index(lx, lz)
	if mat != -1:
		data.material_id[idx] = mat
	if data.density[idx] == val and mat == -1:
		return
	_mark_brush_chunk_changed(coord)
	data.density[idx] = val
	if mat == ChunkData.MaterialType.BASALT:
		_queue_network_liquid_cell(gx, gz)
	data.is_dirty = true
	_mark_wall_dirty(coord)
	_sync_node_to_neighbors(coord, lx, lz, val, data)


func _spawn_steam_burst(pos: Vector3) -> void:
	var now: int = Time.get_ticks_msec()
	if now - _last_steam_msec < 260:
		return
	_last_steam_msec = now
	if SoundManager.instance != null:
		SoundManager.instance.play_3d("step_lava", pos, -10.0, 0.14, 260)
	if DisplayServer.get_name() == "headless":
		return
	var fx := GPUParticles3D.new()
	fx.one_shot = true
	fx.explosiveness = 0.75
	fx.amount = 18
	fx.lifetime = 1.1
	fx.local_coords = false
	fx.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = 0.35
	pm.direction = Vector3(0.0, 1.0, 0.0)
	pm.spread = 35.0
	pm.initial_velocity_min = 0.8
	pm.initial_velocity_max = 1.8
	pm.gravity = Vector3(0.0, 0.9, 0.0)
	pm.scale_min = 0.7
	pm.scale_max = 1.6
	fx.process_material = pm
	var sph := SphereMesh.new()
	sph.radius = 0.14
	sph.height = 0.28
	sph.radial_segments = 6
	sph.rings = 4
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://shaders/mine_steam.gdshader")
	mat.set_shader_parameter("burst", true)
	fx.visible = false
	fx.add_to_group("mine_steam")
	sph.material = mat
	fx.draw_pass_1 = sph
	fx.add_to_group("ambient_fx")
	add_child(fx)
	fx.global_position = pos
	fx.emitting = true
	var tree := get_tree()
	if tree != null:
		tree.create_timer(1.5).timeout.connect(func() -> void:
			if is_instance_valid(fx):
				fx.queue_free()
		)


func _get_global_liquid(gx: int, gz: int) -> Vector2i:
	var cx: int = int(floor(float(gx) / float(ChunkData.CHUNK_SIZE)))
	var cz: int = int(floor(float(gz) / float(ChunkData.CHUNK_SIZE)))
	var lx: int = gx - cx * ChunkData.CHUNK_SIZE
	var lz: int = gz - cz * ChunkData.CHUNK_SIZE
	if lx < 0 or lx >= ChunkData.GRID_SIZE or lz < 0 or lz >= ChunkData.GRID_SIZE:
		return Vector2i.ZERO
	var data := _brush_data(Vector2i(cx, cz))
	var idx := data.get_index(lx, lz)
	return Vector2i(data.liquid_type[idx], data.liquid_level[idx])


func _set_global_liquid(gx: int, gz: int, l_type: int, level: int) -> void:
	var cx: int = int(floor(float(gx) / float(ChunkData.CHUNK_SIZE)))
	var cz: int = int(floor(float(gz) / float(ChunkData.CHUNK_SIZE)))
	var lx: int = gx - cx * ChunkData.CHUNK_SIZE
	var lz: int = gz - cz * ChunkData.CHUNK_SIZE
	if lx < 0 or lx >= ChunkData.GRID_SIZE or lz < 0 or lz >= ChunkData.GRID_SIZE:
		return
	var coord := Vector2i(cx, cz)
	var data := _get_or_create_data(coord)
	var clamped_lvl: int = clampi(level, 0, 255)
	var final_type: int = l_type if clamped_lvl > 0 else ChunkData.LiquidType.NONE
	var idx: int = data.get_index(lx, lz)
	if data.liquid_type[idx] == final_type and data.liquid_level[idx] == clamped_lvl:
		return
	data.liquid_type[idx] = final_type
	data.liquid_level[idx] = clamped_lvl
	_queue_network_liquid_cell(gx, gz)
	data.is_liquid_dirty = true
	_mark_liquid_dirty(coord)
	_sync_liquid_to_neighbors(coord, lx, lz, final_type, clamped_lvl)


# T-42: the host publishes final cell values, not simulation instructions. Reliable
# ordered delivery means a client never runs the cellular automaton and cannot
# drift because of packet loss or dictionary iteration order.
func _queue_network_liquid_cell(gx: int, gz: int) -> void:
	if Net.mode != Net.MODE_HOST:
		return
	var cx: int = floori(float(gx) / float(ChunkData.CHUNK_SIZE))
	var cz: int = floori(float(gz) / float(ChunkData.CHUNK_SIZE))
	var lx: int = gx - cx * ChunkData.CHUNK_SIZE
	var lz: int = gz - cz * ChunkData.CHUNK_SIZE
	var data: ChunkData = chunk_data_map.get(Vector2i(cx, cz)) as ChunkData
	if data == null or not data.is_valid(lx, lz):
		return
	var idx: int = data.get_index(lx, lz)
	_network_liquid_cells[Vector2i(gx, gz)] = {
		"x": gx, "z": gz,
		"density": int(data.density[idx]),
		"material": int(data.material_id[idx]),
		"type": int(data.liquid_type[idx]),
		"level": int(data.liquid_level[idx]),
	}


func _flush_network_liquid_cells() -> void:
	var s0_started: int = MineTrace.start()
	if Net.mode != Net.MODE_HOST or not Net.handshake_complete or _network_liquid_cells.is_empty():
		if s0_started >= 0:
			MineTrace.span(&"liquid_flush", s0_started, {})
		return
	var cells: Array = []
	var sent_keys: Array[Vector2i] = []
	for key: Vector2i in _network_liquid_cells:
		if sent_keys.size() >= MAX_NETWORK_LIQUID_CELLS_PER_PACKET:
			break
		if _water_flux.has(key):
			_network_liquid_cells[key]["flow"] = _water_flux[key]
		cells.append(_network_liquid_cells[key])
		sent_keys.append(key)
	for key: Vector2i in sent_keys:
		_network_liquid_cells.erase(key)
	if not cells.is_empty():
		Net.broadcast_liquid_cells(cells)
	if s0_started >= 0:
		MineTrace.span(&"liquid_flush", s0_started, {})


func _apply_pending_network_liquid_cells(coord: Vector2i, data: ChunkData) -> void:
	var pending: Dictionary = _pending_network_liquid_cells.get(coord, {})
	_pending_network_liquid_cells.erase(coord)
	for idx: int in pending:
		var cell: Dictionary = pending[idx]
		data.density[idx] = clampi(int(cell.get("density", data.density[idx])), 0, 255)
		data.material_id[idx] = clampi(int(cell.get("material", data.material_id[idx])), 0, ChunkData.MaterialType.ORE_SINGULIT)
		var level: int = clampi(int(cell.get("level", 0)), 0, 255)
		var liquid_type: int = clampi(int(cell.get("type", 0)), ChunkData.LiquidType.NONE, ChunkData.LiquidType.LAVA)
		data.liquid_level[idx] = level
		data.liquid_type[idx] = liquid_type if level > 0 else ChunkData.LiquidType.NONE
		data.is_dirty = true
		data.is_liquid_dirty = true


func apply_network_liquid_cells(cells: Array) -> void:
	var s0_started: int = MineTrace.start()
	if not NetUtil.is_client() or cells.is_empty() or cells.size() > MAX_NETWORK_LIQUID_CELLS_PER_PACKET:
		if s0_started >= 0:
			MineTrace.span(&"liquid_receive", s0_started, {"cells": cells.size()})
		return
	if _flux_age >= LIQUID_TICK_INTERVAL * 0.75:
		_water_flux.clear()
	_flux_age = 0.0
	for raw_cell in cells:
		if typeof(raw_cell) != TYPE_DICTIONARY:
			continue
		var cell: Dictionary = raw_cell
		if cell.size() > 8:
			continue
		var gx: int = int(cell.get("x", 2147483647))
		var gz: int = int(cell.get("z", 2147483647))
		if absi(gx) > 1000000 or absi(gz) > 1000000:
			continue
		var cx: int = floori(float(gx) / float(ChunkData.CHUNK_SIZE))
		var cz: int = floori(float(gz) / float(ChunkData.CHUNK_SIZE))
		var lx: int = gx - cx * ChunkData.CHUNK_SIZE
		var lz: int = gz - cz * ChunkData.CHUNK_SIZE
		if lx < 0 or lx >= ChunkData.GRID_SIZE or lz < 0 or lz >= ChunkData.GRID_SIZE:
			continue
		var coord := Vector2i(cx, cz)
		var data: ChunkData = chunk_data_map.get(coord) as ChunkData
		if data == null:
			if not _pending_network_liquid_cells.has(coord):
				_pending_network_liquid_cells[coord] = {}
			var pending: Dictionary = _pending_network_liquid_cells[coord]
			pending[lz * ChunkData.GRID_SIZE + lx] = cell.duplicate(true)
			continue
		var flow: Variant = cell.get("flow")
		if flow is Vector2i:
			_water_flux[Vector2i(gx, gz)] = flow
		else:
			_water_flux.erase(Vector2i(gx, gz))
		var density_value: int = clampi(int(cell.get("density", data.get_density(lx, lz))), 0, 255)
		var material_value: int = clampi(int(cell.get("material", data.get_material(lx, lz))), 0, ChunkData.MaterialType.ORE_SINGULIT)
		var liquid_type_value: int = clampi(int(cell.get("type", 0)), ChunkData.LiquidType.NONE, ChunkData.LiquidType.LAVA)
		var liquid_level_value: int = clampi(int(cell.get("level", 0)), 0, 255)
		if liquid_level_value == 0:
			liquid_type_value = ChunkData.LiquidType.NONE
		var idx: int = data.get_index(lx, lz)
		var density_changed: bool = int(data.density[idx]) != density_value or int(data.material_id[idx]) != material_value
		var liquid_changed: bool = int(data.liquid_type[idx]) != liquid_type_value or int(data.liquid_level[idx]) != liquid_level_value
		if density_changed:
			data.density[idx] = density_value
			data.material_id[idx] = material_value
			data.is_dirty = true
			_mark_wall_dirty(coord)
			_sync_node_to_neighbors(coord, lx, lz, density_value, data)
		if liquid_changed:
			data.liquid_type[idx] = liquid_type_value
			data.liquid_level[idx] = liquid_level_value
			data.is_liquid_dirty = true
			_mark_liquid_dirty(coord)
			_sync_liquid_to_neighbors(coord, lx, lz, liquid_type_value, liquid_level_value)
	if s0_started >= 0:
		MineTrace.span(&"liquid_receive", s0_started, {"cells": cells.size()})


func get_material_at(world_pos: Vector3) -> int:
	var gx: int = int(round(world_pos.x))
	var gz: int = int(round(world_pos.z))
	var cx: int = floori(float(gx) / float(ChunkData.CHUNK_SIZE))
	var cz: int = floori(float(gz) / float(ChunkData.CHUNK_SIZE))
	var coord := Vector2i(cx, cz)
	if not chunk_data_map.has(coord):
		return ChunkData.MaterialType.EMPTY
	var data: ChunkData = chunk_data_map[coord]
	var lx: int = gx - cx * ChunkData.CHUNK_SIZE
	var lz: int = gz - cz * ChunkData.CHUNK_SIZE
	if not data.is_valid(lx, lz):
		return ChunkData.MaterialType.EMPTY
	if data.get_density(lx, lz) < ChunkData.ISO_LEVEL:
		return ChunkData.MaterialType.EMPTY
	return data.get_material(lx, lz)


func emit_water_impact(at: Vector3, strength: float) -> void:
	if DisplayServer.get_name() == "headless" or liquid_material == null or strength <= 0.0:
		return
	var gx: int = floori(at.x)
	var gz: int = floori(at.z)
	var coord := Vector2i(floori(at.x / ChunkData.CHUNK_SIZE), floori(at.z / ChunkData.CHUNK_SIZE))
	var data := chunk_data_map.get(coord) as ChunkData
	if data == null or not active_chunks.has(coord):
		return
	var local_cell := Vector2i(gx, gz) - coord * ChunkData.CHUNK_SIZE
	var fraction := Vector2(at.x - gx, at.z - gz)
	# Match the triangle split used by the liquid mesh.
	var upper: bool = fraction.x >= fraction.y
	var corner := Vector2i(1, 0) if upper else Vector2i(0, 1)
	var weights := Vector3(1.0 - maxf(fraction.x, fraction.y), absf(fraction.x - fraction.y),
		minf(fraction.x, fraction.y))
	var surface_height: float = 0.0
	var level: float = 0.0
	var full_depth: float = float(_world_cfg().get("water_full_depth", 1.25))
	var corners: Array[Vector2i] = [local_cell, local_cell + corner, local_cell + Vector2i.ONE]
	for i in range(3):
		var cell: Vector2i = corners[i]
		var depth: int = data.get_liquid_level(cell.x, cell.y) \
			if data.get_liquid_type(cell.x, cell.y) == ChunkData.LiquidType.WATER else 0
		level += float(depth) * weights[i]
		surface_height += (data.get_floor_height(cell.x, cell.y)
			+ ChunkMesher.liquid_surface_offset(depth, full_depth)) * weights[i]
	if level < 24.0 or at.y > surface_height + 0.45:
		return
	if _water_impacts.is_empty():
		_water_impacts.resize(WATER_IMPACT_LIMIT)
		_water_splashes.resize(WATER_IMPACT_LIMIT)
	var slot: int = _water_impact_index
	_water_impact_index = (slot + 1) % WATER_IMPACT_LIMIT
	_water_impacts[slot] = Vector4(at.x, at.z, 0.0, clampf(strength, 0.0, 1.0))
	liquid_material.set_shader_parameter("water_impacts", _water_impacts)
	if _water_splash_mesh == null:
		_water_splash_mesh = QuadMesh.new()
		var material := ShaderMaterial.new()
		material.shader = preload("res://shaders/ceiling_drip.gdshader")
		material.render_priority = 1
		_water_splash_mesh.material = material
	var splash: MeshInstance3D = _water_splashes[slot]
	if splash == null:
		splash = MeshInstance3D.new()
		splash.mesh = _water_splash_mesh
		splash.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(splash)
		splash.set_instance_shader_parameter("effect_kind", 3)
		_water_splashes[slot] = splash
	splash.global_position = Vector3(at.x, surface_height + 0.016, at.z)
	splash.set_instance_shader_parameter("splash_age", 0.0)
	splash.set_instance_shader_parameter("splash_strength", lerpf(0.45, 1.0, strength))
	splash.show()


func record_water_wake(at: Vector3, motion: Vector2) -> void:
	if liquid_material == null or _wake_delay > 0.0 or DisplayServer.get_name() == "headless":
		return
	var speed := motion.length()
	if speed < 0.18:
		return
	if _wake_points.is_empty():
		_wake_points.resize(6)
	var behind := Vector2(at.x, at.z) - motion / speed * 0.13
	_wake_points[_wake_next] = Vector4(behind.x, behind.y, 0.0, clampf(speed / 3.0, 0.2, 1.0))
	_wake_next = (_wake_next + 1) % _wake_points.size()
	_wake_delay = 0.14


func _update_water_impacts(delta: float) -> void:
	_wake_delay = maxf(0.0, _wake_delay - delta)
	var wake_changed := false
	for i in _wake_points.size():
		var point := _wake_points[i]
		if point.w <= 0.0:
			continue
		point.z += delta
		_wake_points[i] = point if point.z < 0.84 else Vector4.ZERO
		wake_changed = true
	if wake_changed and liquid_material != null:
		liquid_material.set_shader_parameter("wake_points", _wake_points)
	var changed: bool = false
	for i in range(_water_impacts.size()):
		var impact: Vector4 = _water_impacts[i]
		if impact.w <= 0.0:
			continue
		changed = true
		impact.z += delta
		if impact.z >= 0.85:
			impact.w = 0.0
		_water_impacts[i] = impact
		var splash: MeshInstance3D = _water_splashes[i]
		if splash.visible:
			if impact.z >= 0.26:
				splash.hide()
			else:
				splash.set_instance_shader_parameter("splash_age", impact.z)
	if changed:
		liquid_material.set_shader_parameter("water_impacts", _water_impacts)


func get_liquid_surface_height(world_pos: Vector3, liquid_type: int, level: float) -> float:
	var depth: int = clampi(roundi(level * 255.0), 0, 255)
	if liquid_type == ChunkData.LiquidType.LAVA:
		depth = mini(depth, 145)
	var full_depth: float = float(_world_cfg().get("water_full_depth", 1.25))
	return get_floor_height_at(world_pos) + ChunkMesher.liquid_surface_offset(depth, full_depth)


func peek_liquid_at(world_pos: Vector3) -> Dictionary:
	var gx: int = roundi(world_pos.x)
	var gz: int = roundi(world_pos.z)
	var cx: int = floori(float(gx) / float(ChunkData.CHUNK_SIZE))
	var cz: int = floori(float(gz) / float(ChunkData.CHUNK_SIZE))
	var data: ChunkData = chunk_data_map.get(Vector2i(cx, cz)) as ChunkData
	if data == null:
		return {"type": 0, "level": 0.0}
	var lx: int = gx - cx * ChunkData.CHUNK_SIZE
	var lz: int = gz - cz * ChunkData.CHUNK_SIZE
	if lx < 0 or lx >= ChunkData.GRID_SIZE or lz < 0 or lz >= ChunkData.GRID_SIZE:
		return {"type": 0, "level": 0.0}
	var idx: int = data.get_index(lx, lz)
	return {
		"type": int(data.liquid_type[idx]),
		"level": float(data.liquid_level[idx]) / 255.0,
	}


func get_liquid_at(world_pos: Vector3) -> Dictionary:
	var gx: int = roundi(world_pos.x)
	var gz: int = roundi(world_pos.z)
	var liq: Vector2i = _get_global_liquid(gx, gz)
	return {
		"type": liq.x,
		"level": float(liq.y) / 255.0,
	}


# ─── Клеточный автомат жидкостей ──────────────────────────────
func _wake_liquid_area(gx: int, gz: int, radius: int = 2) -> void:
	for dz in range(-radius, radius + 1):
		for dx in range(-radius, radius + 1):
			var nx: int = gx + dx
			var nz: int = gz + dz
			if _get_cached_liquid(nx, nz).y > 0:
				_active_liquids[Vector2i(nx, nz)] = true


# Вектор переноса за тик. Слабое выравнивание поверхности не сдвигает игрока.
func water_current_at(pos: Vector3) -> Vector3:
	var cell := Vector2i(roundi(pos.x), roundi(pos.z))
	var flux: Vector2i = _water_flux.get(cell, Vector2i.ZERO)
	var force := Vector3(flux.x, 0.0, flux.y)
	return force.normalized() * smoothstep(5.0, 42.0, force.length())


func _step_liquids() -> void:
	var s0_started: int = MineTrace.start()
	_water_flux.clear()
	_flux_age = 0.0
	if _active_liquids.is_empty():
		if s0_started >= 0:
			MineTrace.span(&"liquid_step", s0_started, {})
		return

	_liquid_tick_count += 1
	_brush_data_cache.clear()
	var reserve := clampi(int(_world_cfg().get("water_spill_reserve", 24)), 1, 128)
	var processed: int = 0
	var to_remove: Array[Vector2i] = []
	var to_wake: Array[Vector2i] = []
	var suppliers: Array[Vector2i] = []
	var open_dirs: Array[Vector2i] = []
	var open_lvls: Array[int] = []

	const DIRS: Array[Vector2i] = [
		Vector2i(1, 0), Vector2i(-1, 0),
		Vector2i(0, 1), Vector2i(0, -1),
	]

	for cell: Vector2i in _active_liquids:
		if processed >= MAX_LIQUID_CELLS_PER_TICK:
			break
		processed += 1

		var cc := Vector2i(
			int(floor(float(cell.x) / float(ChunkData.CHUNK_SIZE))),
			int(floor(float(cell.y) / float(ChunkData.CHUNK_SIZE)))
		)
		if not active_chunks.has(cc):
			to_remove.append(cell)
			continue

		var data: ChunkData = chunk_data_map.get(cc) as ChunkData
		if data == null:
			to_remove.append(cell)
			continue
		var local := cell - cc * ChunkData.CHUNK_SIZE
		var idx := data.get_index(local.x, local.y)
		if data.density[idx] >= ChunkData.ISO_LEVEL:
			_set_global_liquid(cell.x, cell.y, ChunkData.LiquidType.NONE, 0)
			to_remove.append(cell)
			continue

		var l_type: int = data.liquid_type[idx]
		var l_lvl: int = data.liquid_level[idx]
		if l_type == ChunkData.LiquidType.NONE or l_lvl < 8:
			to_remove.append(cell)
			continue

		if l_type == ChunkData.LiquidType.LAVA and (_liquid_tick_count % 2) != 0:
			continue

		var min_flow_lvl: int = reserve if l_type == ChunkData.LiquidType.WATER else 22
		if l_lvl <= min_flow_lvl:
			to_remove.append(cell)
			continue

		var water := l_type == ChunkData.LiquidType.WATER
		var reacted := false
		var total_drop := 0
		var max_drop := 0
		suppliers.clear()
		open_dirs.clear()
		open_lvls.clear()
		for d: Vector2i in DIRS:
			var nx: int = cell.x + d.x
			var nz: int = cell.y + d.y

			var neighbor_chunk := Vector2i(floori(float(nx) / ChunkData.CHUNK_SIZE), floori(float(nz) / ChunkData.CHUNK_SIZE))
			if not active_chunks.has(neighbor_chunk):
				continue
			var neighbor: ChunkData = data if neighbor_chunk == cc else chunk_data_map.get(neighbor_chunk) as ChunkData
			if neighbor == null:
				continue
			var neighbor_idx := neighbor.get_index(nx - neighbor_chunk.x * ChunkData.CHUNK_SIZE, nz - neighbor_chunk.y * ChunkData.CHUNK_SIZE)
			if neighbor.density[neighbor_idx] >= ChunkData.ISO_LEVEL:
				continue
			var n_type: int = neighbor.liquid_type[neighbor_idx]
			var n_lvl: int = neighbor.liquid_level[neighbor_idx]

			if n_type != ChunkData.LiquidType.NONE and n_type != l_type and n_lvl >= 12:
				_set_global_liquid(cell.x, cell.y, ChunkData.LiquidType.NONE, 0)
				_set_global_liquid(nx, nz, ChunkData.LiquidType.NONE, 0)
				_set_global_density(nx, nz, 190, ChunkData.MaterialType.BASALT)
				_spawn_steam_burst(Vector3(float(nx), 0.25, float(nz)))
				reacted = true
				break

			var drop := l_lvl - n_lvl
			if drop > 2:
				open_dirs.append(Vector2i(nx, nz))
				open_lvls.append(n_lvl)
				total_drop += drop
				max_drop = maxi(max_drop, drop)
			elif n_type == l_type and n_lvl > min_flow_lvl:
				suppliers.append(Vector2i(nx, nz))

		to_remove.append(cell)
		if reacted or open_dirs.is_empty():
			continue
		# Раздаём только вниз по перепаду. Остаток остаётся в клетке.
		var rate := lerpf(0.36, 0.62, smoothstep(40.0, 180.0, float(max_drop))) if water else 0.16
		var budget := mini(l_lvl - min_flow_lvl, maxi(1, int(max_drop * rate)))
		var remaining := l_lvl
		for i in range(open_dirs.size()):
			var target := open_dirs[i]
			var drop := l_lvl - open_lvls[i]
			var give := mini(drop, roundi(float(budget * drop) / total_drop))
			total_drop -= drop
			if give <= 0:
				continue
			budget -= give
			remaining -= give
			_set_global_liquid(target.x, target.y, l_type, open_lvls[i] + give)
			if water:
				var transfer := (target - cell) * give
				_water_flux[cell] = _water_flux.get(cell, Vector2i.ZERO) + transfer
				_water_flux[target] = _water_flux.get(target, Vector2i.ZERO) + transfer
			to_wake.append(target)
		_set_global_liquid(cell.x, cell.y, l_type, remaining)
		to_wake.append_array(suppliers)
		if remaining > min_flow_lvl:
			to_wake.append(cell)

	for r: Vector2i in to_remove:
		_active_liquids.erase(r)
	for w: Vector2i in to_wake:
		_active_liquids[w] = true
	_brush_data_cache.clear()
	if s0_started >= 0:
		MineTrace.span(&"liquid_step", s0_started, {"processed": processed, "active": _active_liquids.size()})


# ─── Очистка игл и кисть копания/шлака ────────────────────────
func _cleanup_needles(
	min_gx: int, max_gx: int,
	min_gz: int, max_gz: int,
	can_dig_rock: bool,
	can_dig_ore: bool,
	ore_collected: Dictionary,
	allowed_materials: Dictionary = {}
) -> int:
	var s0_started: int = MineTrace.start()
	var extra_rock: int = 0
	for _pass in range(2):
		for gx in range(min_gx, max_gx + 1):
			for gz in range(min_gz, max_gz + 1):
				var d: int = _get_global_density(gx, gz)
				if d < ChunkData.ISO_LEVEL:
					continue
				var cx: int = int(floor(float(gx) / float(ChunkData.CHUNK_SIZE)))
				var cz: int = int(floor(float(gz) / float(ChunkData.CHUNK_SIZE)))
				var lx: int = gx - cx * ChunkData.CHUNK_SIZE
				var lz: int = gz - cz * ChunkData.CHUNK_SIZE
				if lx < 0 or lx >= ChunkData.GRID_SIZE or lz < 0 or lz >= ChunkData.GRID_SIZE:
					continue
				var data := _get_or_create_data(Vector2i(cx, cz))
				var mat: int = data.material_id[data.get_index(lx, lz)]
				if mat == ChunkData.MaterialType.BEDROCK:
					continue

				var is_ore: bool = _is_ore_material(mat)
				if is_ore and not can_dig_ore:
					continue
				if not is_ore and not can_dig_rock:
					continue
				if not allowed_materials.is_empty() and not allowed_materials.has(mat):
					continue

				var n: int = 0
				if _get_global_density(gx + 1, gz) >= ChunkData.ISO_LEVEL: n += 1
				if _get_global_density(gx - 1, gz) >= ChunkData.ISO_LEVEL: n += 1
				if _get_global_density(gx, gz + 1) >= ChunkData.ISO_LEVEL: n += 1
				if _get_global_density(gx, gz - 1) >= ChunkData.ISO_LEVEL: n += 1

				if n == 0 or (n == 1 and d < 185):
					_set_global_density(gx, gz, 0)
					_wake_liquid_area(gx, gz, 4)
					var solid_removed: float = float(d - ChunkData.ISO_LEVEL)
					if _returned_rock.erase(Vector2i(gx, gz)):
						solid_removed = 0.0
					if is_ore:
						if solid_removed > 0.0:
							ore_collected[mat] = ore_collected.get(mat, 0.0) \
								+ solid_removed * SOLID_ORE_COMPENSATION
					elif solid_removed > 0.0:
						extra_rock += int(solid_removed)
	if s0_started >= 0:
		MineTrace.span(&"cleanup_needles", s0_started, {"min_x": min_gx, "min_z": min_gz, "max_x": max_gx, "max_z": max_gz, "extra_rock": extra_rock})
	return extra_rock


func apply_brush(
	world_pos: Vector3,
	radius: float,
	delta_strength: float,
	mode_material: int = -1,
	can_dig_rock: bool = true,
	can_dig_ore: bool = true,
	record_delta: bool = true,
	rock_hardness_mult: float = -1.0,
	material_whitelist: Array = [],
	ore_strength_mult: float = 1.0,
	op_seed: int = -1,
	show_destruction_fx: bool = true,
	heal_rock: bool = false
) -> Dictionary:
	var s0_started: int = MineTrace.start()
	_brush_changed_chunks.clear()
	_brush_version_tracking = true
	_brush_rng_enabled = op_seed >= 0
	if _brush_rng_enabled:
		_brush_rng.seed = op_seed
	var allowed_materials: Dictionary = {}
	for raw_mat in material_whitelist:
		allowed_materials[int(raw_mat)] = true
	var eff_rock_mult: float = rock_hardness_mult
	if eff_rock_mult < 0.0:
		eff_rock_mult = PLAIN_ROCK_HARDNESS_MULT
		var db: Variant = _db()
		if db != null:
			var rh: Dictionary = db.ores_db.get("rock_hardness", {})
			eff_rock_mult = float(rh.get("plain_rock_hardness_mult", eff_rock_mult))

	var r: int = ceili(radius)
	var cx: float = world_pos.x
	var cz: float = world_pos.z
	var cs: float = ChunkData.CHUNK_SIZE

	var min_gx: int = floori(cx - r)
	var max_gx: int = ceili(cx + r)
	var min_gz: int = floori(cz - r)
	var max_gz: int = ceili(cz + r)

	var rock_removed: int = 0
	var dust_emitted := not show_destruction_fx or DisplayServer.get_name() == "headless"
	var ore_collected: Dictionary = {}
	var blocked_rock: bool = false
	var blocked_ore: bool = false
	var changed_any: bool = false
	var opened: Array[Vector2i] = []
	var had_solid_unallowed: bool = false
	var had_solid_allowed: bool = false
	var hit_hard_rock: bool = false
	var primary_hit_mat: int = ChunkData.MaterialType.EMPTY

	_brush_data_cache.clear()
	var prev_coord: Vector2i = Vector2i(2147483647, 2147483647)
	var prev_data: ChunkData = null

	for gx in range(min_gx, max_gx + 1):
		for gz in range(min_gz, max_gz + 1):
			var dist: float = Vector2(cx - gx, cz - gz).length()
			if dist > radius:
				continue
			var core: float = radius * 0.6
			var falloff: float = 1.0 if dist <= core else 1.0 - (dist - core) / maxf(radius - core, 0.001)

			var chunk_x: int = int(floor(float(gx) / cs))
			var chunk_z: int = int(floor(float(gz) / cs))
			var local_x: int = gx - chunk_x * ChunkData.CHUNK_SIZE
			var local_z: int = gz - chunk_z * ChunkData.CHUNK_SIZE

			if local_x < 0 or local_x >= ChunkData.GRID_SIZE or \
			   local_z < 0 or local_z >= ChunkData.GRID_SIZE:
				continue

			var coord := Vector2i(chunk_x, chunk_z)
			var data: ChunkData = prev_data if coord == prev_coord else _brush_data(coord)
			prev_coord = coord
			prev_data = data
			var idx: int = data.get_index(local_x, local_z)

			var current_density: int = data.density[idx]
			var current_mat: int = data.material_id[idx]
			var new_density: int = current_density
			# Tunnel healing fills openings with rock and leaves intact walls alone.
			if heal_rock and current_density >= ChunkData.ISO_LEVEL:
				continue

			if delta_strength < 0.0:
				if current_density <= 0:
					continue
				var is_solid: bool = current_density >= ChunkData.ISO_LEVEL
				if is_solid and not allowed_materials.is_empty():
					if allowed_materials.has(current_mat):
						had_solid_allowed = true
					else:
						had_solid_unallowed = true
				if current_mat == ChunkData.MaterialType.BEDROCK:
					continue

				var is_ore: bool = is_solid and _is_ore_material(current_mat)
				if is_ore and not can_dig_ore:
					blocked_ore = true
					continue
				if not is_ore and not can_dig_rock:
					if is_solid:
						blocked_rock = true
					continue
				if not allowed_materials.is_empty() and not allowed_materials.has(current_mat):
					if current_density >= ChunkData.ISO_LEVEL:
						hit_hard_rock = true
					continue
				if is_solid:
					if primary_hit_mat == ChunkData.MaterialType.EMPTY or ChunkData.is_ore(current_mat):
						primary_hit_mat = current_mat

				var node_delta_strength: float = delta_strength * (ore_strength_mult if is_ore else 1.0)
				var hardness: float = _hardness(current_mat)
				if not is_ore:
					hardness *= eff_rock_mult
				var change: float = absf(node_delta_strength) * falloff / maxf(hardness, 0.05)
				var whole: int = int(floorf(change))
				var step: int = whole + (1 if _brush_random_float() < (change - float(whole)) else 0)
				if step <= 0:
					continue

				new_density = clampi(current_density - step, 0, 255)
				if not dust_emitted and is_solid and new_density < current_density:
					var hit_chunk := active_chunks.get(coord) as ChunkNode
					if hit_chunk != null:
						if is_instance_valid(_wall_dust):
							_wall_dust.emit_at(coord, hit_chunk.to_global(Vector3(local_x, data.get_floor_height(local_x, local_z) + 0.85, local_z)))
						dust_emitted = true
				if new_density == current_density:
					continue

				var solid_removed: float = 0.0
				if current_density >= ChunkData.ISO_LEVEL:
					solid_removed = float(current_density - maxi(new_density, ChunkData.ISO_LEVEL))
				var returned_key := Vector2i(gx, gz)
				if record_delta and is_solid and new_density < ChunkData.ISO_LEVEL \
						and current_mat != ChunkData.MaterialType.SLAG:
					opened.append(returned_key)
				if _returned_rock.has(returned_key):
					solid_removed = 0.0
					if new_density < ChunkData.ISO_LEVEL:
						_returned_rock.erase(returned_key)

				if is_ore:
					if solid_removed > 0.0:
						ore_collected[current_mat] = ore_collected.get(current_mat, 0.0) \
							+ solid_removed * SOLID_ORE_COMPENSATION
				elif solid_removed > 0.0:
					rock_removed += int(solid_removed)
			else:
				var change: float = delta_strength * falloff
				var whole: int = int(floorf(change))
				var step: int = whole + (1 if _brush_random_float() < (change - float(whole)) else 0)
				if step <= 0:
					continue
				new_density = clampi(current_density + step, 0, 255)
				if new_density == current_density:
					continue
				if mode_material == ChunkData.MaterialType.ROCK and current_density < ChunkData.ISO_LEVEL:
					_returned_rock[Vector2i(gx, gz)] = true

			_mark_brush_chunk_changed(coord)
			data.density[idx] = new_density
			data.is_dirty = true
			_mark_wall_dirty(coord)
			changed_any = true

			if delta_strength > 0.0:
				data.material_id[idx] = ChunkData.MaterialType.SLAG if mode_material == -1 else mode_material
				if new_density >= ChunkData.ISO_LEVEL and data.liquid_level[idx] > 0:
					data.liquid_type[idx] = ChunkData.LiquidType.NONE
					data.liquid_level[idx] = 0
					data.is_liquid_dirty = true
					_mark_liquid_dirty(coord)
					_sync_liquid_to_neighbors(coord, local_x, local_z, ChunkData.LiquidType.NONE, 0)
			elif current_density >= ChunkData.ISO_LEVEL and new_density < ChunkData.ISO_LEVEL:
				_wake_liquid_area(gx, gz, 4)

			_sync_node_to_neighbors(coord, local_x, local_z, new_density, data)

	if delta_strength < 0.0:
		rock_removed += _cleanup_needles(
			min_gx - 2, max_gx + 2,
			min_gz - 2, max_gz + 2,
			can_dig_rock,
			can_dig_ore,
			ore_collected,
			allowed_materials
		)
		if rock_removed > 0 or not ore_collected.is_empty():
			changed_any = true

	if record_delta and changed_any:
		_mark_delta_cells(world_pos, radius)
		terrain_modified.emit(world_pos, radius, delta_strength, mode_material, op_seed)
		if not opened.is_empty():
			terrain_opened.emit(world_pos, opened)

	var changed_chunk_versions: Dictionary = {}
	for raw_coord in _brush_changed_chunks.keys():
		var changed_coord: Vector2i = raw_coord as Vector2i
		var changed_chunk: ChunkData = chunk_data_map.get(changed_coord) as ChunkData
		if changed_chunk != null:
			changed_chunk_versions["%d,%d" % [changed_coord.x, changed_coord.y]] = changed_chunk.chunk_version
	_brush_version_tracking = false
	_brush_rng_enabled = false
	_brush_changed_chunks.clear()
	_brush_data_cache.clear()

	if s0_started >= 0:
		MineTrace.span(&"apply_brush", s0_started, MineTrace.chunk_fields(_world_to_chunk(world_pos), -1).merged({"op_seed": op_seed, "versions": changed_chunk_versions, "rock": rock_removed, "ore": ore_collected, "record_delta": record_delta}))
	return {
		"op_seed": op_seed,
		"chunk_versions": changed_chunk_versions,
		"rock_removed": rock_removed,
		"ore_collected": ore_collected,
		"blocked_rock": blocked_rock,
		"blocked_ore": blocked_ore,
		"hit_hard_rock": hit_hard_rock and rock_removed <= 0 and ore_collected.is_empty(),
		"hit_material": primary_hit_mat,
	}


static func _hardness(mat: int) -> float:
	var db: Variant = _db()
	if db != null:
		if ChunkData.is_ore(mat):
			var od: Dictionary = db.get_ore_by_material(mat)
			if od.has("hardness"):
				return float(od["hardness"])
		else:
			var rh: Dictionary = db.ores_db.get("rock_hardness", {})
			match mat:
				ChunkData.MaterialType.SLAG:      if rh.has("slag"): return float(rh["slag"])
				ChunkData.MaterialType.ROCK:      if rh.has("rock"): return float(rh["rock"])
				ChunkData.MaterialType.BASALT:    if rh.has("basalt"): return float(rh["basalt"])
				ChunkData.MaterialType.HARD_ROCK: if rh.has("hard_rock"): return float(rh["hard_rock"])
				ChunkData.MaterialType.BEDROCK:   if rh.has("bedrock"): return float(rh["bedrock"])

	match mat:
		ChunkData.MaterialType.SLAG:       return 0.7
		ChunkData.MaterialType.ROCK:       return 1.0
		ChunkData.MaterialType.BASALT:     return 1.8
		ChunkData.MaterialType.HARD_ROCK:  return 2.4
		ChunkData.MaterialType.ORE_VYAZNIK: return 2.6
		ChunkData.MaterialType.ORE_KORIT:  return 3.2
		ChunkData.MaterialType.ORE_LUMIT:  return 3.5
		ChunkData.MaterialType.ORE_VALF:   return 3.8
		ChunkData.MaterialType.ORE_AURIT:  return 4.0
		ChunkData.MaterialType.ORE_PIROKLAST: return 4.6
		ChunkData.MaterialType.ORE_KRIOLIT:   return 5.2
		ChunkData.MaterialType.ORE_NEKRIT:    return 6.0
		ChunkData.MaterialType.ORE_SINGULIT:  return 8.0
		ChunkData.MaterialType.BEDROCK:    return 999.0
		_:
			if ChunkData.is_ore(mat):
				return 3.5
			return 1.0


static func _is_ore_material(mat: int) -> bool:
	return ChunkData.is_ore(mat)


func _sync_node_to_neighbors(coord: Vector2i, lx: int, lz: int, density_val: int, src_data: ChunkData) -> void:
	var offsets: Array[Vector2i] = _border_offsets(lx, lz)
	for offset: Vector2i in offsets:
		var nbr_coord: Vector2i = coord + offset
		var nbr_data: ChunkData = _get_or_create_data(nbr_coord)
		var nbr_pos: Vector2i = _remap_border(lx, lz, offset)
		var nbr_idx: int = nbr_data.get_index(nbr_pos.x, nbr_pos.y)
		_mark_brush_chunk_changed(nbr_coord)
		nbr_data.density[nbr_idx] = density_val
		nbr_data.material_id[nbr_idx] = src_data.material_id[src_data.get_index(lx, lz)]
		nbr_data.is_dirty = true
		_mark_wall_dirty(nbr_coord)


func _sync_liquid_to_neighbors(coord: Vector2i, lx: int, lz: int, l_type: int, l_lvl: int) -> void:
	var offsets: Array[Vector2i] = _border_offsets(lx, lz)
	for offset: Vector2i in offsets:
		var nbr_coord: Vector2i = coord + offset
		var nbr_data: ChunkData = _get_or_create_data(nbr_coord)
		var nbr_pos: Vector2i = _remap_border(lx, lz, offset)
		var nbr_idx: int = nbr_data.get_index(nbr_pos.x, nbr_pos.y)
		nbr_data.liquid_type[nbr_idx] = l_type
		nbr_data.liquid_level[nbr_idx] = l_lvl
		nbr_data.is_liquid_dirty = true
		_mark_liquid_dirty(nbr_coord)


func _border_offsets(lx: int, lz: int) -> Array[Vector2i]:
	var offsets: Array[Vector2i] = []
	if lx == 0:
		offsets.append(Vector2i(-1, 0))
	elif lx == ChunkData.GRID_SIZE - 1:
		offsets.append(Vector2i(1, 0))
	if lz == 0:
		offsets.append(Vector2i(0, -1))
	elif lz == ChunkData.GRID_SIZE - 1:
		offsets.append(Vector2i(0, 1))
	if (lx == 0 or lx == ChunkData.GRID_SIZE - 1) and (lz == 0 or lz == ChunkData.GRID_SIZE - 1):
		offsets.append(Vector2i(-1 if lx == 0 else 1, -1 if lz == 0 else 1))
	return offsets


func _remap_border(lx: int, lz: int, offset: Vector2i) -> Vector2i:
	var nx: int = lx
	var nz: int = lz
	if offset.x == -1:
		nx = ChunkData.GRID_SIZE - 1
	elif offset.x == 1:
		nx = 0
	if offset.y == -1:
		nz = ChunkData.GRID_SIZE - 1
	elif offset.y == 1:
		nz = 0
	return Vector2i(nx, nz)


func _get_or_create_data(coord: Vector2i) -> ChunkData:
	if chunk_data_map.has(coord):
		return chunk_data_map[coord] as ChunkData
	var s0_started: int = MineTrace.start()
	var data: ChunkData = _generate_chunk_data(coord)
	_register_chunk_data(coord, data)
	if s0_started >= 0:
		MineTrace.span(&"cache_miss", s0_started, MineTrace.chunk_fields(coord, data.chunk_version))
	return data



func _register_chunk_data(coord: Vector2i, data: ChunkData) -> void:
	chunk_data_map[coord] = data
	_apply_pending_deltas_for_chunk(coord)
	var version_key: String = "%d,%d" % [coord.x, coord.y]
	if _saved_chunk_versions.has(version_key):
		data.chunk_version = maxi(0, int(_saved_chunk_versions[version_key]))

# ─── Дельты копания/шлака из сейва ────────────────────────────
func set_level_deltas(deltas: Array) -> void:
	_level_deltas = deltas
	_deltas_by_chunk.clear()
	_returned_rock.clear()
	if _level_deltas.is_empty():
		return
	var pad: float = 3.0
	for raw in _level_deltas:
		if typeof(raw) != TYPE_DICTIONARY:
			continue
		var d: Dictionary = raw
		var pos := Vector3(float(d.get("x", 0.0)), float(d.get("y", 0.0)), float(d.get("z", 0.0)))
		var rad: float = float(d.get("r", 1.35))
		var min_cx: int = floori((pos.x - rad - pad) / float(ChunkData.CHUNK_SIZE))
		var max_cx: int = floori((pos.x + rad + pad) / float(ChunkData.CHUNK_SIZE))
		var min_cz: int = floori((pos.z - rad - pad) / float(ChunkData.CHUNK_SIZE))
		var max_cz: int = floori((pos.z + rad + pad) / float(ChunkData.CHUNK_SIZE))
		for cx in range(min_cx, max_cx + 1):
			for cz in range(min_cz, max_cz + 1):
				var key := Vector2i(cx, cz)
				if not _deltas_by_chunk.has(key):
					_deltas_by_chunk[key] = []
				(_deltas_by_chunk[key] as Array).append(d)
		_mark_delta_cells(pos, rad)




# T-43/D-06: restore persisted per-chunk versions after replaying world deltas.
func set_saved_chunk_versions(versions: Dictionary) -> void:
	_saved_chunk_versions = versions.duplicate(true)
	for raw_coord in chunk_data_map.keys():
		var coord: Vector2i = raw_coord as Vector2i
		var version_key: String = "%d,%d" % [coord.x, coord.y]
		if _saved_chunk_versions.has(version_key):
			var data: ChunkData = chunk_data_map[coord] as ChunkData
			if data != null:
				data.chunk_version = maxi(0, int(_saved_chunk_versions[version_key]))


# T-43/D-06: export known versions for save data; omit untouched chunks.
func get_saved_chunk_versions() -> Dictionary:
	var s0_started: int = MineTrace.start()
	var versions: Dictionary = _saved_chunk_versions.duplicate(true)
	for raw_coord in chunk_data_map.keys():
		var coord: Vector2i = raw_coord as Vector2i
		var data: ChunkData = chunk_data_map[coord] as ChunkData
		if data != null and data.chunk_version > 0:
			versions["%d,%d" % [coord.x, coord.y]] = data.chunk_version
	if s0_started >= 0:
		MineTrace.span(&"save_versions", s0_started, {"entries": versions.size()})
	return versions


func get_level_delta_count() -> int:
	return _level_deltas.size()


func _apply_pending_deltas_for_chunk(coord: Vector2i) -> void:
	var list: Array = _deltas_by_chunk.get(coord, [])
	if list.is_empty():
		return
	var s0_started: int = MineTrace.start()
	for raw in list:
		var d: Dictionary = raw
		var pos := Vector3(float(d.get("x", 0.0)), float(d.get("y", 0.0)), float(d.get("z", 0.0)))
		var rad: float = float(d.get("r", 1.35))
		var strength: float = float(d.get("s", -220.0))
		var mat: int = int(d.get("mat", -1))
		var op_seed: int = int(d.get("op_seed", -1))
		apply_brush(pos, rad, strength, mat, true, true, false, -1.0, [], 1.0, op_seed, false, bool(d.get("heal_rock", false)))
	if s0_started >= 0:
		MineTrace.span(&"replay_deltas", s0_started, MineTrace.chunk_fields(coord, -1).merged({"operations": list.size()}))


func _max_active_flares() -> int:
	var db: Variant = _db()
	if db != null:
		return int(db.get_weapon("flare").get("max_active_flares", MAX_ACTIVE_FLARES))
	return MAX_ACTIVE_FLARES


func _max_spent_flares() -> int:
	var db: Variant = _db()
	if db != null:
		return int(db.get_weapon("flare").get("max_spent_flares", MAX_SPENT_FLARES))
	return MAX_SPENT_FLARES


func spawn_flare(spawn_pos: Vector3, throw_velocity: Vector3, burn_left: float = -1.0, lit: bool = true):
	if Net.mode == Net.MODE_CLIENT:
		Net.request_flare_drop(spawn_pos, throw_velocity, burn_left, lit)
		return null
	var FlareScript = load("res://scripts/items/flare_entity.gd")
	active_flares = active_flares.filter(func(f): return is_instance_valid(f))
	if active_flares.size() >= _max_active_flares():
		var oldest = active_flares.pop_front()
		if oldest and is_instance_valid(oldest):
			oldest.extinguish_fast()
	var flare = FlareScript.new()
	flare.upgrade_tier = flare_progression.flare_upgrade if flare_progression != null else 0
	flare.start_lit = lit
	flare.start_burn_left = burn_left
	flare.position = spawn_pos
	flare.linear_velocity = throw_velocity
	flare.angular_velocity = Vector3(randf_range(-6, 6), randf_range(-6, 6), randf_range(-6, 6))
	flare.flare_extinguished.connect(_on_flare_extinguished)
	add_child(flare)
	if Net.mode == Net.MODE_HOST:
		flare.net_id = Net.allocate_prop_net_id()
		Net.broadcast_prop_spawn({"net_id": flare.net_id, "kind": "flare", "position": spawn_pos, "rotation": flare.global_rotation, "velocity": throw_velocity, "burn_left": flare._time_left, "lit": lit, "flare_upgrade": flare.upgrade_tier})
	if lit:
		active_flares.append(flare)
	return flare


func register_network_spent_flare(flare: FlareEntity) -> void:
	if not is_instance_valid(flare) or _spent_flares.has(flare):
		return
	active_flares.erase(flare)
	_spent_flares.append(flare)
	var lim: int = _max_spent_flares()
	while _spent_flares.size() > lim:
		var old = _spent_flares.pop_front()
		if is_instance_valid(old):
			old.queue_free()


func spawn_spent_flare(pos: Vector3, yaw: float = 0.0) -> void:
	var FlareScript = load("res://scripts/items/flare_entity.gd")
	var flare = FlareScript.new()
	flare.start_extinguished = true
	flare.position = Vector3(pos.x, 0.08, pos.z)
	flare.rotation = Vector3(0.0, yaw, 0.0)
	add_child(flare)
	_spent_flares.append(flare)
	var lim: int = _max_spent_flares()
	while _spent_flares.size() > lim:
		var old = _spent_flares.pop_front()
		if is_instance_valid(old):
			old.queue_free()


func export_flare_markers() -> Array:
	var out: Array = []
	for f in _spent_flares:
		if is_instance_valid(f):
			out.append(f.get_marker_save_data())
	for f in active_flares:
		if is_instance_valid(f):
			out.append(f.get_marker_save_data())

	var lim: int = _max_spent_flares()
	if out.size() > lim:
		out = out.slice(out.size() - lim)
	return out


func restore_flare_markers(markers: Array) -> void:
	for f in _spent_flares:
		if is_instance_valid(f):
			f.queue_free()
	_spent_flares.clear()

	for raw in markers:
		if typeof(raw) != TYPE_DICTIONARY:
			continue
		var d: Dictionary = raw
		var flare := FlareEntity.new()
		flare.start_extinguished = true
		var fpos := Vector3(
			float(d.get("x", 0.0)),
			float(d.get("y", 0.08)),
			float(d.get("z", 0.0))
		)
		fpos.y = maxf(fpos.y, get_floor_height_at(fpos) + 0.06)
		flare.position = fpos
		flare.rotation = Vector3(
			float(d.get("rx", 0.0)),
			float(d.get("ry", 0.0)),
			float(d.get("rz", 0.0))
		)
		add_child(flare)
		_spent_flares.append(flare)


func spawn_dynamite(spawn_pos: Vector3, throw_velocity: Vector3, owner_peer_id: int = 1) -> void:
	var dyn := DynamiteEntity.new()
	dyn.world_manager = self
	dyn.owner_peer_id = maxi(1, owner_peer_id)
	var db: Variant = _db()
	if db != null:
		var cfg: Dictionary = db.get_weapon("dynamite")
		if cfg.has("fuse_time"):
			dyn.fuse_time = float(cfg["fuse_time"])
		if cfg.has("blast_radius"):
			dyn.blast_radius = float(cfg["blast_radius"])
		if cfg.has("blast_strength"):
			dyn.blast_strength = float(cfg["blast_strength"])
		if cfg.has("damage"):
			dyn.damage = float(cfg["damage"])
		if cfg.has("damage_radius"):
			dyn.damage_radius = float(cfg["damage_radius"])
		if cfg.has("knockback"):
			dyn.knockback = float(cfg["knockback"])
		if cfg.has("self_damage"):
			dyn.self_damage = float(cfg["self_damage"])
		if cfg.has("self_radius"):
			dyn.self_radius = float(cfg["self_radius"])
		if cfg.has("self_breach_chance"):
			dyn.self_breach_chance = float(cfg["self_breach_chance"])
	dyn.position = spawn_pos
	dyn.linear_velocity = throw_velocity
	dyn.angular_velocity = Vector3(randf_range(-4.0, 4.0), randf_range(-4.0, 4.0), randf_range(-4.0, 4.0))
	if Net.mode == Net.MODE_HOST:
		dyn.net_id = Net.allocate_prop_net_id()
	add_child(dyn)
	if Net.mode == Net.MODE_HOST and dyn.net_id > 0:
		Net.broadcast_prop_spawn({
			"net_id": dyn.net_id, "kind": "dynamite", "position": spawn_pos,
			"rotation": dyn.global_rotation, "velocity": throw_velocity,
			"fuse_time": dyn.fuse_time, "owner_peer_id": dyn.owner_peer_id
		})


func _on_flare_extinguished(flare) -> void:
	active_flares.erase(flare)
	if is_instance_valid(flare) and not _spent_flares.has(flare):
		_spent_flares.append(flare)
	var lim: int = _max_spent_flares()
	while _spent_flares.size() > lim:
		var old_marker = _spent_flares.pop_front()
		if is_instance_valid(old_marker):
			old_marker.queue_free()


func spawn_pickup(item, count: int, spawn_pos: Vector3, throw_velocity: Vector3, meta_data: Dictionary = {}) -> void:
	if Net.mode == Net.MODE_CLIENT:
		if item != null:
			Net.request_drop(item.id, count, meta_data, spawn_pos, throw_velocity)
		return
	var WorldPickup = load("res://scripts/items/world_pickup.gd")
	var pickup = WorldPickup.new()
	pickup.item_data = item
	pickup.count = count
	pickup.meta_data = meta_data
	pickup.ground_world = self
	pickup.position = spawn_pos
	pickup.linear_velocity = throw_velocity
	pickup.angular_velocity = Vector3(randf_range(-6, 6), randf_range(-6, 6), randf_range(-6, 6))
	if Net.mode == Net.MODE_HOST:
		pickup.net_id = Net.allocate_prop_net_id()
	add_child(pickup)
	if Net.mode == Net.MODE_HOST and pickup.net_id > 0:
		Net.broadcast_prop_spawn({"net_id": pickup.net_id, "item_id": item.id, "count": count, "meta": meta_data.duplicate(true), "position": spawn_pos, "rotation": pickup.global_rotation})


func spawn_ore_chip_pickup(world_pos: Vector3, mat_id: int, push_dir: Vector3) -> WorldPickup:
	var item: ItemData = OreCatalog.make_ore_item(mat_id)
	var direction := Vector3(push_dir.x, 0.0, push_dir.z).normalized()
	var spawn_pos := world_pos + direction * 0.45
	spawn_pos.y = get_floor_height_at(spawn_pos) + 0.55
	var found_free: bool = false
	for distance in [0.45, 0.8, 1.2, 1.6, 2.0, 2.4]:
		var candidate := world_pos + direction * float(distance)
		candidate.y = get_floor_height_at(candidate) + 0.55
		if get_material_at(candidate) == ChunkData.MaterialType.EMPTY:
			spawn_pos = candidate
			found_free = true
			break
	if not found_free:
		for distance in [0.5, 1.0, 1.5, 2.0, 2.5, 3.0]:
			for i in range(8):
				var angle: float = TAU * float(i) / 8.0
				var probe := Vector3(world_pos.x + cos(angle) * float(distance), world_pos.y, world_pos.z + sin(angle) * float(distance))
				if get_material_at(probe) == ChunkData.MaterialType.EMPTY:
					var candidate := Vector3(probe.x, 0.0, probe.z)
					candidate.y = get_floor_height_at(candidate) + 0.55
					spawn_pos = candidate
					found_free = true
					break
			if found_free:
				break
	if not found_free:
		return null
	var pickup := WorldPickup.new() as WorldPickup
	pickup.item_data = item
	pickup.count = 1
	add_child(pickup)
	pickup.global_position = spawn_pos
	pickup.linear_velocity = Vector3(
		direction.x * randf_range(1.1, 1.8) + randf_range(-0.4, 0.4),
		randf_range(2.0, 2.8),
		direction.z * randf_range(1.1, 1.8) + randf_range(-0.4, 0.4)
	)
	pickup.angular_velocity = Vector3(randf_range(-3, 3), randf_range(-3, 3), randf_range(-3, 3))
	if Net.mode == Net.MODE_HOST:
		pickup.net_id = Net.allocate_prop_net_id()
	if Net.mode == Net.MODE_HOST and pickup.net_id > 0:
		Net.broadcast_prop_spawn({"net_id": pickup.net_id, "item_id": item.id, "count": 1, "meta": {}, "position": spawn_pos, "rotation": pickup.global_rotation})
	return pickup


# ─── Клетки, затронутые копанием/шлаком ───────────────────────
func _mark_delta_cells(world_pos: Vector3, radius: float) -> void:
	var r: float = radius + 2.0
	var min_gx: int = floori(world_pos.x - r)
	var max_gx: int = ceili(world_pos.x + r)
	var min_gz: int = floori(world_pos.z - r)
	var max_gz: int = ceili(world_pos.z + r)
	for gx in range(min_gx, max_gx + 1):
		for gz in range(min_gz, max_gz + 1):
			if Vector2(world_pos.x - float(gx), world_pos.z - float(gz)).length() > r:
				continue
			var cx: int = floori(float(gx) / float(ChunkData.CHUNK_SIZE))
			var cz: int = floori(float(gz) / float(ChunkData.CHUNK_SIZE))
			var lx: int = gx - cx * ChunkData.CHUNK_SIZE
			var lz: int = gz - cz * ChunkData.CHUNK_SIZE
			if lx < 0 or lx >= ChunkData.GRID_SIZE or lz < 0 or lz >= ChunkData.GRID_SIZE:
				continue
			var key := Vector2i(cx, cz)
			var cells: Dictionary = _delta_cells.get(key, {})
			cells[lz * ChunkData.GRID_SIZE + lx] = true
			_delta_cells[key] = cells


func _is_delta_cell(cx: int, cz: int, lx: int, lz: int) -> bool:
	var cells: Dictionary = _delta_cells.get(Vector2i(cx, cz), {})
	if cells.is_empty():
		return false
	return cells.has(lz * ChunkData.GRID_SIZE + lx)


func get_delta_cell_count() -> int:
	var n: int = 0
	for k in _delta_cells.keys():
		n += (_delta_cells[k] as Dictionary).size()
	return n


# ─── Видимость по сетке плотностей (без генерации чанков) ─────
func _get_cached_density(gx: int, gz: int) -> int:
	var cx: int = floori(float(gx) / float(ChunkData.CHUNK_SIZE))
	var cz: int = floori(float(gz) / float(ChunkData.CHUNK_SIZE))
	var data: ChunkData = chunk_data_map.get(Vector2i(cx, cz)) as ChunkData
	if data == null:
		return 255
	var lx: int = gx - cx * ChunkData.CHUNK_SIZE
	var lz: int = gz - cz * ChunkData.CHUNK_SIZE
	if lx < 0 or lx >= ChunkData.GRID_SIZE or lz < 0 or lz >= ChunkData.GRID_SIZE:
		return 255
	return int(data.density[data.get_index(lx, lz)])


func _get_cached_liquid(gx: int, gz: int) -> Vector2i:
	var cx: int = floori(float(gx) / float(ChunkData.CHUNK_SIZE))
	var cz: int = floori(float(gz) / float(ChunkData.CHUNK_SIZE))
	var data: ChunkData = chunk_data_map.get(Vector2i(cx, cz)) as ChunkData
	if data == null:
		return Vector2i.ZERO
	var lx: int = gx - cx * ChunkData.CHUNK_SIZE
	var lz: int = gz - cz * ChunkData.CHUNK_SIZE
	if lx < 0 or lx >= ChunkData.GRID_SIZE or lz < 0 or lz >= ChunkData.GRID_SIZE:
		return Vector2i.ZERO
	var idx: int = data.get_index(lx, lz)
	return Vector2i(data.liquid_type[idx], data.liquid_level[idx])


func has_grid_los(from_pos: Vector3, to_pos: Vector3) -> bool:
	return grid_los_in_window(from_pos, to_pos, PackedByteArray(), Vector2i.ZERO, 0)


# The visual pass can reuse its current solid window. Gameplay always reads live chunks.
func grid_los_in_window(from_pos: Vector3, to_pos: Vector3, solid: PackedByteArray,
		origin: Vector2i, size: int) -> bool:
	var delta := to_pos - from_pos
	var dist: float = Vector2(delta.x, delta.z).length()
	if dist < 0.05:
		return true
	var steps: int = maxi(1, int(ceil(dist / 0.5)))
	const EDGE_SKIP: float = 0.6
	for i in range(steps + 1):
		var tt: float = float(i) / float(steps)
		var d: float = tt * dist
		if d < EDGE_SKIP or d > dist - EDGE_SKIP:
			continue
		var p := from_pos + delta * tt
		var gx := roundi(p.x)
		var gz := roundi(p.z)
		var x := gx - origin.x
		var z := gz - origin.y
		if x >= 0 and x < size and z >= 0 and z < size:
			if solid[z * size + x] != 0:
				return false
		elif _get_cached_density(gx, gz) >= ChunkData.ISO_LEVEL:
			return false
	return true


func grid_los_and_cells(from_pos: Vector3, to_pos: Vector3, out: Dictionary) -> bool:
	var delta := to_pos - from_pos
	var dist: float = Vector2(delta.x, delta.z).length()
	if dist < 0.05:
		out["los"] = true
		out["cells"] = 0
		return true
	var steps: int = maxi(1, int(ceil(dist / 0.5)))
	const EDGE_SKIP: float = 0.6
	var los: bool = true
	var cells: int = 0
	var last_gx: int = 0x7FFFFFFF
	var last_gz: int = 0x7FFFFFFF
	for i in range(steps + 1):
		var tt: float = float(i) / float(steps)
		var d: float = tt * dist
		if d < EDGE_SKIP or d > dist - EDGE_SKIP:
			continue
		var p := from_pos + delta * tt
		var gx: int = roundi(p.x)
		var gz: int = roundi(p.z)
		if gx == last_gx and gz == last_gz:
			continue
		last_gx = gx
		last_gz = gz
		if _get_cached_density(gx, gz) >= ChunkData.ISO_LEVEL:
			cells += 1
			los = false
	out["los"] = los
	out["cells"] = cells
	return los


func grid_occlusion_cells(from_pos: Vector3, to_pos: Vector3) -> int:
	var out: Dictionary = {"los": true, "cells": 0}
	grid_los_and_cells(from_pos, to_pos, out)
	return int(out["cells"])


# ─── Спавн врагов (детерминированный по сиду) ─────────────────
func _is_spawn_key_alive(key: String) -> bool:
	if key.is_empty() or not _active_spawn_keys.has(key):
		return false
	var e = _active_spawn_keys[key]
	if is_instance_valid(e) and not e.is_dead():
		return true
	_active_spawn_keys.erase(key)
	return false


func _spawn_chunk_enemies(coord: Vector2i) -> void:
	var s0_started: int = MineTrace.start()
	# Clients never roll the procedural spawn table. The host's reliable lifecycle
	# messages are the only source of networked enemies.
	if NetUtil.is_client():
		if s0_started >= 0:
			MineTrace.span(&"spawn_enemies", s0_started, MineTrace.chunk_fields(coord, -1))
		return
	if _chunk_enemies.has(coord):
		if s0_started >= 0:
			MineTrace.span(&"spawn_enemies", s0_started, MineTrace.chunk_fields(coord, -1))
		return
	var data: ChunkData = chunk_data_map.get(coord) as ChunkData
	if data == null:
		if s0_started >= 0:
			MineTrace.span(&"spawn_enemies", s0_started, MineTrace.chunk_fields(coord, -1))
		return

	var g: Dictionary = _world_cfg()
	var chunk_chance: float = float(g.get("enemy_chunk_chance", ENEMY_CHUNK_CHANCE))
	var max_per_chunk: int = maxi(1, int(g.get("enemy_max_per_chunk", ENEMY_MAX_PER_CHUNK)))
	var spawn_tries: int = maxi(4, int(g.get("enemy_spawn_tries", ENEMY_SPAWN_TRIES)))
	var safe_r: float = float(g.get("enemy_safe_radius", ENEMY_SAFE_RADIUS))

	var rng := RandomNumberGenerator.new()
	rng.seed = _spawn_seed(coord)

	var count: int = 0
	if rng.randf() < chunk_chance:
		count = rng.randi_range(1, max_per_chunk)

	var list: Array = []
	var staged: Array = []
	var ox: int = coord.x * ChunkData.CHUNK_SIZE
	var oz: int = coord.y * ChunkData.CHUNK_SIZE

	for i in range(count):
		var cands: Array[Vector2i] = []
		for a in range(spawn_tries):
			cands.append(Vector2i(rng.randi_range(2, 14), rng.randi_range(2, 14)))

		var key: String = "%d_%d_%d" % [coord.x, coord.y, i]
		if _dead_spawns.has(key) or _is_spawn_key_alive(key):
			continue

		var wx: float = float(ox + cands[0].x)
		var wz: float = float(oz + cands[0].y)
		var enemy_id: String = EnemyRegistry.roll_id_for_level(rng, current_level,
			BiomeConfig.get_ring_index(wx, wz))
		for c: Vector2i in cands:
			if _is_spawn_cell_ok(data, c.x, c.y, ox, oz, safe_r):
				if stage_enemy_spawns:
					staged.append({"cell": c, "key": key, "enemy_id": enemy_id, "safe_r": safe_r})
				else:
					var e: EnemyBase = spawn_enemy_at(Vector3(ox + c.x, 0.0, oz + c.y), key, enemy_id)
					if e:
						_publish_enemy_spawn(e)
						list.append(e)
				break

	if stage_enemy_spawns:
		if data.trapped_miner_center != ChunkData.NO_TRAPPED_MINER:
			staged.append({"miner": g.get("trapped_miner_event", {})})
		if not staged.is_empty():
			_staged_chunk_enemies[coord] = staged
	else:
		var miner: PlayerZombie = _spawn_trapped_miner(data, g.get("trapped_miner_event", {}))
		if miner != null:
			list.append(miner)
	_chunk_enemies[coord] = list
	if s0_started >= 0:
		MineTrace.span(&"spawn_enemies", s0_started, MineTrace.chunk_fields(coord, -1))


func _drain_enemy_spawn_queue() -> void:
	if enemy_visuals_loading:
		return
	if NetUtil.is_client():
		if not _staged_network_enemies.is_empty():
			_materialize_network_enemy(_staged_network_enemies.keys().front())
		return
	if not NetUtil.is_authority():
		return
	for coord: Vector2i in _staged_chunk_enemies.keys():
		var staged: Array = _staged_chunk_enemies[coord]
		var request: Dictionary = staged.pop_front()
		if staged.is_empty():
			_staged_chunk_enemies.erase(coord)
		var data: ChunkData = chunk_data_map.get(coord) as ChunkData
		if data == null or not active_chunks.has(coord):
			return
		var enemy: EnemyBase
		if request.has("miner"):
			enemy = _spawn_trapped_miner(data, request["miner"])
		else:
			var key: String = request["key"]
			var cell: Vector2i = request["cell"]
			var origin: Vector2i = coord * ChunkData.CHUNK_SIZE
			if (not is_spawn_killed(key) and not _is_spawn_key_alive(key)
					and _is_spawn_cell_ok(data, cell.x, cell.y, origin.x, origin.y, request["safe_r"])):
				enemy = spawn_enemy_at(Vector3(origin.x + cell.x, 0.0, origin.y + cell.y),
					key, request["enemy_id"])
				if enemy != null:
					_publish_enemy_spawn(enemy)
		if enemy != null:
			(_chunk_enemies[coord] as Array).append(enemy)
		return


func _spawn_trapped_miner(data: ChunkData, cfg: Dictionary) -> PlayerZombie:
	var center: Vector2i = data.trapped_miner_center
	if center == ChunkData.NO_TRAPPED_MINER:
		return null
	var coord: Vector2i = data.chunk_coord
	var key: String = PlayerZombie.MINE_EVENT_PREFIX + "%d_%d" % [coord.x, coord.y]
	if is_spawn_killed(key) or _is_spawn_key_alive(key):
		return null
	# Дельты игрока могли затопить комнату или заполнить её шлаком.
	var cell: Vector2i = coord * ChunkData.CHUNK_SIZE + center
	if not is_cell_walkable_cached(cell.x, cell.y) or data.get_liquid_level(center.x, center.y) >= 30:
		return null
	var miner: PlayerZombie = spawn_enemy_at(Vector3(cell.x, 0.0, cell.y), key, "player_zombie") as PlayerZombie
	if miner != null:
		var db: Variant = _db()
		if db != null:
			miner.set_carried_loot(TRAPPED_MINER_EVENT.roll_loot(db, cfg, biome.tier_ore, _spawn_seed(coord) ^ 0x5E5D34A7))
		_publish_enemy_spawn(miner)
	return miner


func _spawn_seed(coord: Vector2i) -> int:
	return _terrain_generator.spawn_seed(coord)


func _is_spawn_cell_ok(data: ChunkData, lx: int, lz: int, ox: int, oz: int, safe_r: float = ENEMY_SAFE_RADIUS) -> bool:
	if Vector2(ox + lx, oz + lz).length() < safe_r:
		return false
	var cx: int = floori(float(ox) / float(ChunkData.CHUNK_SIZE))
	var cz: int = floori(float(oz) / float(ChunkData.CHUNK_SIZE))
	if _is_delta_cell(cx, cz, lx, lz):
		return false
	if data.trapped_miner_center != ChunkData.NO_TRAPPED_MINER:
		var room_offset: Vector2i = Vector2i(lx, lz) - data.trapped_miner_center
		if absi(room_offset.x) <= TRAPPED_MINER_EVENT.WALL_OFFSET and absi(room_offset.y) <= TRAPPED_MINER_EVENT.WALL_OFFSET:
			return false
	for o: Vector2i in [Vector2i(0, 0), Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
		if data.get_density(lx + o.x, lz + o.y) >= ChunkData.ISO_LEVEL:
			return false
		if data.get_liquid_level(lx + o.x, lz + o.y) >= 30:
			return false
	return true


func spawn_enemy_at(pos: Vector3, key: String = "", enemy_id: String = "cave_mite",
		net_id: int = 0, position_is_final: bool = false, rotation_y: float = 0.0) -> EnemyBase:
	var npc_started: int = MineTrace.start()
	var e: EnemyBase = EnemyRegistry.create(enemy_id)
	if e == null:
		return null
	e.world_manager = self
	e.net_id = maxi(0, net_id)
	e.spawn_key = key
	var spawn_pos: Vector3 = pos if position_is_final else Vector3(
		pos.x, get_floor_height_at(pos) + e.spawn_height, pos.z
	)
	e.position = spawn_pos
	if NetUtil.is_authority():
		var multipliers: Array = _world_cfg().get("enemy_ring_multipliers", [])
		var ring := BiomeConfig.get_ring_index(spawn_pos.x, spawn_pos.z)
		if ring < multipliers.size():
			e.mine_ring_multiplier = clampf(float(multipliers[ring]), 1.0, 1.5)
	e.rotation.y = rotation_y
	e.set_home_position(spawn_pos)
	e.died.connect(_on_enemy_died.bind(e), CONNECT_ONE_SHOT)
	if not key.is_empty():
		_active_spawn_keys[key] = e
	add_child(e)
	if e is PlayerZombie and not position_is_final:
		(e as PlayerZombie).prepare_ground_spawn()
	if e.net_id > 0:
		_network_enemies_by_id[e.net_id] = e
	if npc_started >= 0:
		MineTrace.span(&"npc_create", npc_started, {"species": enemy_id, "id": net_id, "key": key})
	return e


func _publish_enemy_spawn(enemy: EnemyBase) -> void:
	if not NetUtil.is_authority() or NetUtil.is_offline() or enemy == null or not is_instance_valid(enemy):
		return
	if enemy is PlayerZombie and (enemy as PlayerZombie).is_waiting_for_ground():
		return
	if enemy.net_id <= 0:
		enemy.net_id = Net.allocate_enemy_net_id()
	if enemy.net_id <= 0:
		return
	_network_enemies_by_id[enemy.net_id] = enemy
	Net.broadcast_enemy_spawn(enemy.net_id, enemy.enemy_id, enemy.spawn_key,
		enemy.global_position, enemy.visual.rotation.y if enemy.visual != null else enemy.rotation.y)


func spawn_network_enemy(net_id: int, enemy_id: String, spawn_key: String,
		position: Vector3, yaw: float) -> void:
	if not NetUtil.is_client() or not _valid_network_spawn(net_id, enemy_id, spawn_key, position, yaw):
		return
	var existing: EnemyBase = _network_enemies_by_id.get(net_id) as EnemyBase
	if existing != null and is_instance_valid(existing):
		return
	_network_enemies_by_id.erase(net_id)
	var enemy: EnemyBase = spawn_enemy_at(position, spawn_key, enemy_id, net_id, true)
	if enemy == null:
		push_warning("WorldManager: не удалось создать сетевого врага '%s' (net_id=%d)" % [enemy_id, net_id])
		return
	if enemy.visual != null:
		enemy.visual.rotation.y = yaw
	enemy.set_network_puppet(true)


func queue_network_enemy_spawn(net_id: int, enemy_id: String, spawn_key: String,
		position: Vector3, yaw: float) -> void:
	if not stage_enemy_spawns:
		spawn_network_enemy(net_id, enemy_id, spawn_key, position, yaw)
		return
	if not NetUtil.is_client() or not _valid_network_spawn(net_id, enemy_id, spawn_key, position, yaw):
		return
	if _staged_network_enemies.has(net_id) or is_instance_valid(_network_enemies_by_id.get(net_id)):
		return
	_staged_network_enemies[net_id] = {
		"enemy_id": enemy_id, "spawn_key": spawn_key, "position": position, "yaw": yaw,
	}


func _valid_network_spawn(net_id: int, enemy_id: String, spawn_key: String,
		position: Vector3, yaw: float) -> bool:
	return (net_id > 0 and EnemyRegistry.SCRIPTS.has(enemy_id) and spawn_key.length() <= 128
		and position.is_finite() and is_finite(yaw)
		and maxf(absf(position.x), maxf(absf(position.y), absf(position.z))) <= 100000.0)


func _materialize_network_enemy(net_id: int) -> void:
	var pending: Dictionary = _staged_network_enemies[net_id]
	_staged_network_enemies.erase(net_id)
	var species: String = pending["enemy_id"]
	var key: String = pending["spawn_key"]
	spawn_network_enemy(net_id, species, key, pending["position"], pending["yaw"])
	var enemy: EnemyBase = _network_enemies_by_id.get(net_id) as EnemyBase
	if not is_instance_valid(enemy):
		return
	if pending.has("death"):
		var death: Array = pending["death"]
		enemy.apply_network_death(death[0], death[1], death[2], death[3])
		return
	if pending.has("hit"):
		enemy.apply_network_hit_feedback.callv(pending["hit"])
	if pending.has("state"):
		enemy.receive_network_snapshot(pending["state"])
		enemy.tick_network_interpolation()


func remove_network_enemy(net_id: int, _reason: String = "") -> void:
	_staged_network_enemies.erase(net_id)
	if net_id <= 0:
		return
	var enemy: EnemyBase = _network_enemies_by_id.get(net_id) as EnemyBase
	_network_enemies_by_id.erase(net_id)
	if enemy == null or not is_instance_valid(enemy):
		return
	if not enemy.spawn_key.is_empty() and _active_spawn_keys.get(enemy.spawn_key) == enemy:
		_active_spawn_keys.erase(enemy.spawn_key)
	enemy.queue_free()


func get_network_enemy_snapshot() -> Array:
	var result: Array = []
	if not NetUtil.is_authority() or NetUtil.is_offline():
		return result
	for raw_id in _network_enemies_by_id.keys():
		var enemy: EnemyBase = _network_enemies_by_id.get(raw_id) as EnemyBase
		if enemy == null or not is_instance_valid(enemy):
			continue
		result.append({
			"net_id": enemy.net_id,
			"enemy_id": enemy.enemy_id,
			"spawn_key": enemy.spawn_key,
			"position": enemy.global_position,
			"yaw": enemy.visual.rotation.y if enemy.visual != null else enemy.global_rotation.y,
			"dead": enemy.is_dead(),
			"dismembered": enemy.is_dismembered,
		})
	return result


func apply_network_enemy_snapshot(enemies: Array) -> void:
	if not NetUtil.is_client():
		return
	_staged_network_enemies.clear()
	var retained: Dictionary[int, bool] = {}
	var previous_ids: Array = _network_enemies_by_id.keys()
	for raw_enemy in enemies:
		if typeof(raw_enemy) != TYPE_DICTIONARY:
			continue
		var record: Dictionary = raw_enemy
		var net_id: int = int(record.get("net_id", 0))
		var enemy_id: String = str(record.get("enemy_id", ""))
		var spawn_key: String = str(record.get("spawn_key", ""))
		var position: Variant = record.get("position", null)
		var yaw: float = float(record.get("yaw", 0.0))
		if not (position is Vector3) or not _valid_network_spawn(net_id, enemy_id, spawn_key, position, yaw):
			continue
		retained[net_id] = true
		queue_network_enemy_spawn(net_id, enemy_id, spawn_key, position, yaw)
		if bool(record.get("dead", false)):
			apply_network_enemy_death(net_id, enemy_id, spawn_key, position, yaw, bool(record.get("dismembered", false)), false)
	for net_id: int in previous_ids:
		if not retained.has(net_id):
			remove_network_enemy(net_id, "snapshot_replace")


func apply_network_enemy_death(net_id: int, enemy_id: String, spawn_key: String,
		death_position: Vector3, yaw: float, dismembered: bool, animate: bool = true) -> void:
	if not NetUtil.is_client() or net_id <= 0 or not EnemyRegistry.SCRIPTS.has(enemy_id):
		return
	if not is_finite(death_position.x) or not is_finite(death_position.y) \
			or not is_finite(death_position.z) or not is_finite(yaw):
		return
	var enemy: EnemyBase = _network_enemies_by_id.get(net_id) as EnemyBase
	if not is_instance_valid(enemy):
		if stage_enemy_spawns:
			queue_network_enemy_spawn(net_id, enemy_id, spawn_key, death_position, yaw)
			if _staged_network_enemies.has(net_id):
				_staged_network_enemies[net_id]["death"] = [death_position, yaw, dismembered, animate]
			return
		spawn_network_enemy(net_id, enemy_id, spawn_key, death_position, yaw)
		enemy = _network_enemies_by_id.get(net_id) as EnemyBase
	if enemy == null or not is_instance_valid(enemy) or enemy.is_dead():
		return
	enemy.apply_network_death(death_position, yaw, dismembered, animate)


func _broadcast_enemy_despawn(enemy: EnemyBase, reason: String) -> void:
	if enemy == null or not is_instance_valid(enemy) or enemy.net_id <= 0:
		return
	if NetUtil.is_authority() and not NetUtil.is_offline():
		Net.broadcast_enemy_despawn(enemy.net_id, reason)
	_network_enemies_by_id.erase(enemy.net_id)
	enemy.net_id = 0


func _on_enemy_died(key: String, enemy: Node = null) -> void:
	var already_killed := is_spawn_killed(key)
	register_enemy_killed(key)
	if not key.is_empty():
		_active_spawn_keys.erase(key)
	if enemy != null and is_instance_valid(enemy):
		var dead_enemy := enemy as EnemyBase
		if NetUtil.is_authority() and not already_killed and dead_enemy != null \
				and not dead_enemy.entity_possessed and not dead_enemy.is_debug_spawn and not dead_enemy is PlayerZombie:
			ordinary_mine_enemy_killed.emit()
		if dead_enemy != null and dead_enemy.net_id > 0 and NetUtil.is_authority() and not NetUtil.is_offline():
			_broadcast_network_enemy_death.call_deferred(dead_enemy)
			if dead_enemy.last_attacker_peer_id > 1:
				Net.send_enemy_kill_xp(dead_enemy.last_attacker_peer_id, dead_enemy.enemy_id,
					dead_enemy.xp_reward, dead_enemy.mine_ring_multiplier)
			else:
				enemy_killed.emit(dead_enemy.enemy_id, dead_enemy.xp_reward, dead_enemy.mine_ring_multiplier)
		else:
			enemy_killed.emit(str(enemy.get("enemy_id")), int(enemy.get("xp_reward")), 1.0)


func _broadcast_network_enemy_death(enemy: EnemyBase) -> void:
	if enemy == null or not is_instance_valid(enemy) or enemy.net_id <= 0 \
			or enemy.network_death_broadcasted:
		return
	enemy.network_death_broadcasted = true
	var death_yaw: float = enemy.visual.rotation.y if enemy.visual != null else enemy.global_rotation.y
	Net.broadcast_enemy_died(enemy.net_id, enemy.enemy_id, enemy.spawn_key,
		enemy.global_position, death_yaw, enemy.is_dismembered)


# ─── Убитые монстры, трупы с лутом и выброшенные предметы (для сейва) ───
func register_enemy_killed(spawn_key: String) -> void:
	if not spawn_key.is_empty():
		_dead_spawns[spawn_key] = true


func is_spawn_killed(spawn_key: String) -> bool:
	return not spawn_key.is_empty() and _dead_spawns.has(spawn_key)


func _make_corpse_record(node: Node) -> Dictionary:
	var n3 := node as Node3D
	var slots_raw: Array[Dictionary] = []
	var raw_slots: Variant = node.get("loot_slots")
	if raw_slots is Array:
		slots_raw.assign(raw_slots)
	return {
		"enemy_id": str(node.get("enemy_id")),
		"spawn_key": str(node.get("spawn_key")),
		"x": snappedf(n3.global_position.x, 0.02),
		"y": snappedf(n3.global_position.y, 0.02),
		"z": snappedf(n3.global_position.z, 0.02),
		"ry": snappedf(n3.global_rotation.y, 0.02),
		"slots": SaveManager.serialize_slot_array(slots_raw),
		"dismembered": bool(node.get("is_dismembered")),
	}


func _capture_corpse_records(coord: Vector2i) -> void:
	if not _chunk_enemies.has(coord):
		return
	for e in _chunk_enemies[coord]:
		if not is_instance_valid(e):
			continue
		if not (e is EnemyBase) or not (e as EnemyBase).is_dead():
			continue
		var key: String = str(e.get("spawn_key"))
		if key.is_empty():
			continue
		_corpse_records[key] = _make_corpse_record(e)


func export_level_entities() -> Dictionary:
	var corpses_by_key: Dictionary = {}
	for k in _corpse_records.keys():
		corpses_by_key[k] = _corpse_records[k]
	for node in get_tree().get_nodes_in_group("lootable_corpses"):
		if not is_instance_valid(node) or not is_ancestor_of(node):
			continue
		var key: String = str(node.get("spawn_key"))
		if key.is_empty():
			key = SaveManager.make_corpse_uid()
			node.set("spawn_key", key)
		corpses_by_key[key] = _make_corpse_record(node)

	var pickups: Array = []
	for node in get_tree().get_nodes_in_group("world_pickups"):
		if not is_instance_valid(node) or not is_ancestor_of(node):
			continue
		var p := node as WorldPickup
		if p == null or p.item_data == null:
			continue
		pickups.append({
			"x": snappedf(p.global_position.x, 0.02),
			"y": snappedf(p.global_position.y, 0.02),
			"z": snappedf(p.global_position.z, 0.02),
			"slot": SaveManager.serialize_slot({"item": p.item_data, "count": p.count, "meta": p.meta_data}),
		})

	return {
		"dead_spawns": _dead_spawns.keys(),
		"corpses": corpses_by_key.values(),
		"pickups": pickups,
	}


func restore_level_entities(ent_data: Dictionary) -> void:
	_dead_spawns.clear()
	for k in ent_data.get("dead_spawns", []):
		_dead_spawns[str(k)] = true

	_corpse_records.clear()
	for c_raw in ent_data.get("corpses", []):
		if typeof(c_raw) != TYPE_DICTIONARY:
			continue
		var cd: Dictionary = c_raw
		var key: String = str(cd.get("spawn_key", ""))
		if not key.is_empty():
			_corpse_records[key] = cd
		var eid: String = str(cd.get("enemy_id", "cave_mite"))
		var cpos := Vector3(float(cd.get("x", 0.0)), float(cd.get("y", 0.18)), float(cd.get("z", 0.0)))
		cpos.y = maxf(cpos.y, get_floor_height_at(cpos) + 0.06)
		var enemy: EnemyBase = spawn_enemy_at(cpos, key, eid)
		if enemy == null:
			continue
		var raw_slots: Variant = cd.get("slots", [])
		var slot_count: int = PlayerZombie.SLOT_BP_START if eid == "player_zombie" else EnemyBase.LOOT_SLOT_COUNT
		if raw_slots is Array:
			slot_count = maxi(slot_count, (raw_slots as Array).size())
		var slots: Array[Dictionary] = SaveManager.deserialize_slot_array(raw_slots, slot_count)
		enemy.restore_as_corpse(cpos, float(cd.get("ry", 0.0)), slots)
		if bool(cd.get("dismembered", false)):
			enemy.is_dismembered = true
			enemy.apply_dismembered_corpse_visuals()
		if not key.is_empty():
			_active_spawn_keys.erase(key)
		if stage_enemy_spawns:
			await get_tree().process_frame
			if is_queued_for_deletion():
				return

	# Saved world pickups are authority-owned in multiplayer. Clients receive
	# their current state from the host prop snapshot instead of issuing drops.
	if Net.mode == Net.MODE_CLIENT:
		return
	for p_raw in ent_data.get("pickups", []):
		if typeof(p_raw) != TYPE_DICTIONARY:
			continue
		var pd: Dictionary = p_raw
		var sd: Dictionary = SaveManager.deserialize_slot(pd.get("slot", {}))
		if sd.get("item") == null:
			continue
		var ppos := Vector3(float(pd.get("x", 0.0)), float(pd.get("y", 0.25)), float(pd.get("z", 0.0)))
		ppos.y = maxf(ppos.y, get_floor_height_at(ppos) + 0.06)
		spawn_pickup(sd["item"], int(sd.get("count", 1)), ppos, Vector3.ZERO, sd.get("meta", {}))


func _despawn_chunk_enemies(coord: Vector2i) -> void:
	var s0_started: int = MineTrace.start()
	if not _chunk_enemies.has(coord):
		if s0_started >= 0:
			MineTrace.span(&"despawn_enemies", s0_started, MineTrace.chunk_fields(coord, -1))
		return
	_capture_corpse_records(coord)
	for e in _chunk_enemies[coord]:
		if not is_instance_valid(e):
			continue
		var enemy := e as EnemyBase
		# Труп остаётся доступен после повторной загрузки чанка, в том числе гостям.
		if enemy is PlayerZombie and enemy.is_trapped_miner() and enemy.is_dead():
			continue
		if enemy != null and not enemy.is_dead():
			var cur_coord: Vector2i = _world_to_chunk(enemy.global_position)
			if cur_coord != coord and active_chunks.has(cur_coord):
				if not _chunk_enemies.has(cur_coord):
					_chunk_enemies[cur_coord] = []
				(_chunk_enemies[cur_coord] as Array).append(enemy)
				continue
			if not enemy.spawn_key.is_empty() and _active_spawn_keys.get(enemy.spawn_key) == enemy:
				_active_spawn_keys.erase(enemy.spawn_key)
		if enemy != null:
			if enemy.is_dead():
				if NetUtil.is_authority() and not NetUtil.is_offline():
					_broadcast_network_enemy_death(enemy)
				_network_enemies_by_id.erase(enemy.net_id)
				enemy.net_id = 0
			else:
				_broadcast_enemy_despawn(enemy, "chunk_unloaded")
		e.queue_free()
	_chunk_enemies.erase(coord)
	if s0_started >= 0:
		MineTrace.span(&"despawn_enemies", s0_started, MineTrace.chunk_fields(coord, -1))


# ─── Навигация (AStarGrid2D поверх сетки плотностей) ──────────
func is_cell_walkable(gx: int, gz: int, flying: bool = false) -> bool:
	if _get_global_density(gx, gz) >= ChunkData.ISO_LEVEL:
		return false
	if not flying:
		var liq: Vector2i = _get_global_liquid(gx, gz)
		if liq.x == ChunkData.LiquidType.LAVA and liq.y >= 60:
			return false
	return true


func is_cell_walkable_cached(gx: int, gz: int, flying: bool = false) -> bool:
	if _get_cached_density(gx, gz) >= ChunkData.ISO_LEVEL:
		return false
	if not flying:
		var liq: Vector2i = _get_cached_liquid(gx, gz)
		if liq.x == ChunkData.LiquidType.LAVA and liq.y >= 60:
			return false
	return true


func find_path(from_pos: Vector3, to_pos: Vector3, flying: bool = false) -> PackedVector3Array:
	var result := PackedVector3Array()
	if _pathfinds_this_tick >= MAX_PATHFINDS_PER_TICK:
		return result
	var s := Vector2i(roundi(from_pos.x), roundi(from_pos.z))
	var t := Vector2i(roundi(to_pos.x), roundi(to_pos.z))
	const MARGIN: int = 4
	const MAX_SPAN: int = 44
	var min_p := Vector2i(mini(s.x, t.x) - MARGIN, mini(s.y, t.y) - MARGIN)
	var max_p := Vector2i(maxi(s.x, t.x) + MARGIN, maxi(s.y, t.y) + MARGIN)
	var size: Vector2i = max_p - min_p + Vector2i.ONE
	if size.x > MAX_SPAN or size.y > MAX_SPAN:
		return result

	_pathfinds_this_tick += 1
	var astar := AStarGrid2D.new()
	astar.region = Rect2i(min_p, size)
	astar.cell_size = Vector2.ONE
	astar.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	astar.default_compute_heuristic = AStarGrid2D.HEURISTIC_OCTILE
	astar.default_estimate_heuristic = AStarGrid2D.HEURISTIC_OCTILE
	astar.update()

	for gz in range(min_p.y, max_p.y + 1):
		for gx in range(min_p.x, max_p.x + 1):
			var cell := Vector2i(gx, gz)
			if cell != s and cell != t and not is_cell_walkable_cached(gx, gz, flying):
				astar.set_point_solid(cell, true)

	for pt in astar.get_point_path(s, t):
		result.append(Vector3(pt.x, 0.0, pt.y))
	return result


# T-43: expose canonical chunk state for the network snapshot pipeline.
func mark_network_chunk_checksum_received(coord: Vector2i) -> bool:
	_network_chunk_audit_pending.erase(coord)
	return _network_initial_checksum_pending.erase(coord)


# T-43: allow the next checksum audit to retry after a rejected snapshot.
func mark_network_chunk_snapshot_rejected(coord: Vector2i) -> void:
	_network_snapshot_requested_chunks.erase(coord)


func build_network_chunk_snapshot(coord: Vector2i) -> Dictionary:
	var data: ChunkData = _get_or_create_data(coord)
	if data == null:
		return {}
	return _add_snapshot_context(data.build_network_snapshot())


func _add_snapshot_context(snapshot: Dictionary) -> Dictionary:
	if snapshot.is_empty():
		return snapshot
	snapshot["level"] = current_level
	snapshot["seed"] = world_seed
	snapshot["generator_version"] = GENERATOR_VERSION
	return snapshot


func apply_network_entity_fill(position: Vector3, seed_value: int, versions: Dictionary) -> void:
	var coords: Array[Vector2i] = []
	var can_apply := true
	for key: String in versions:
		var parts := key.split(",")
		if parts.size() != 2 or not parts[0].is_valid_int() or not parts[1].is_valid_int():
			return
		var coord := Vector2i(int(parts[0]), int(parts[1]))
		var data := chunk_data_map.get(coord) as ChunkData
		if not active_chunks.has(coord) or data == null:
			can_apply = false
			continue
		coords.append(coord)
		if data.chunk_version + 1 != int(versions[key]):
			can_apply = false
	if can_apply:
		for x in range(-1, 2):
			for z in range(-1, 2):
				var neighbor := Vector2i(floori((position.x + x) / ChunkData.CHUNK_SIZE),
					floori((position.z + z) / ChunkData.CHUNK_SIZE))
				if not active_chunks.has(neighbor):
					can_apply = false
	if can_apply:
		var result := apply_brush(position, 0.49, 255.0, ChunkData.MaterialType.ROCK,
			true, true, false, -1.0, [], 1.0, seed_value, false)
		if result.get("chunk_versions", {}) == versions:
			return
	for coord in coords:
		_request_conditional_chunk(coord)


func _request_conditional_chunk(coord: Vector2i) -> void:
	var data: ChunkData = chunk_data_map.get(coord) as ChunkData
	if data == null:
		return
	var request_id: int = Net.request_conditional_chunk(coord, current_level, world_seed,
		data.chunk_version, data.build_network_checksum())
	if request_id > 0:
		_conditional_chunk_requests[coord] = request_id


func answer_conditional_chunk(peer_id: int, coord: Vector2i, request_id: int, level: int, seed_value: int, version: int, checksum: String) -> void:
	if level != current_level or seed_value != world_seed:
		return
	var data: ChunkData = _get_or_create_data(coord)
	var host_checksum: String = data.build_network_checksum()
	if host_checksum.is_empty():
		return
	var snapshot: Dictionary = {}
	if data.chunk_version != version or host_checksum != checksum:
		snapshot = _add_snapshot_context(data.build_network_snapshot_with_checksum(host_checksum))
	Net.send_conditional_chunk_reply(peer_id, coord, request_id, snapshot)


func accept_conditional_chunk_reply(coord: Vector2i, request_id: int, brush_watermark: int, snapshot: Dictionary) -> bool:
	if not active_chunks.has(coord) or _conditional_chunk_requests.get(coord, 0) != request_id:
		return false
	_conditional_chunk_requests.erase(coord)
	if brush_watermark < Net.last_received_brush_op_id:
		if MineTrace.enabled:
			MineTrace.mark(&"conditional_chunk_stale", MineTrace.chunk_fields(coord))
		_request_conditional_chunk(coord)
		return false
	if snapshot.is_empty():
		return true
	if snapshot.get("coord_x") != coord.x or snapshot.get("coord_z") != coord.y:
		return false
	return apply_network_chunk_snapshot(snapshot)


# T-43: expose canonical hash/version without duplicating snapshot arrays.
func build_network_chunk_checksum(coord: Vector2i) -> Dictionary:
	var s0_started: int = MineTrace.start()
	var data: ChunkData = _get_or_create_data(coord)
	if data == null:
		if s0_started >= 0:
			MineTrace.span(&"checksum_build", s0_started, MineTrace.chunk_fields(coord, -1))
		return {}
	var checksum: String = data.build_network_checksum()
	if checksum.is_empty():
		if s0_started >= 0:
			MineTrace.span(&"checksum_build", s0_started, MineTrace.chunk_fields(coord, -1))
		return {}
	if s0_started >= 0:
		MineTrace.span(&"checksum_build", s0_started, MineTrace.chunk_fields(coord, -1))
	return {
		"coord": coord,
		"chunk_version": data.chunk_version,
		"checksum": checksum,
	}


func apply_network_chunk_snapshot(snapshot: Dictionary) -> bool:
	var s0_started: int = MineTrace.start()
	var accepted: bool = _apply_network_chunk_snapshot(snapshot)
	if s0_started >= 0:
		MineTrace.span(&"snapshot_world", s0_started, {
			"x": snapshot.get("coord_x"), "z": snapshot.get("coord_z"),
			"version": snapshot.get("chunk_version"), "accepted": accepted,
		})
	return accepted


func _apply_network_chunk_snapshot(snapshot: Dictionary) -> bool:
	var level: Variant = snapshot.get("level")
	var seed_value: Variant = snapshot.get("seed")
	var generator_version: Variant = snapshot.get("generator_version")
	if not level is int or not seed_value is int or not generator_version is int:
		return false
	if level != current_level or seed_value != world_seed or generator_version != GENERATOR_VERSION:
		return false
	var x: Variant = snapshot.get("coord_x")
	var z: Variant = snapshot.get("coord_z")
	if not x is int or not z is int or x < -1000000 or x > 1000000 or z < -1000000 or z > 1000000:
		return false
	var coord := Vector2i(x, z)
	if not ChunkData.validate_network_snapshot(snapshot, coord):
		return false
	var data: ChunkData = _get_or_create_data(coord)
	var changes: int = data.apply_validated_network_snapshot(snapshot, not snapshot_rebuild_optimization)
	if MineTrace.enabled:
		MineTrace.mark(&"snapshot_data_ready", MineTrace.chunk_fields(coord, data.chunk_version).merged({"changes": changes}))
	if not active_chunks.has(coord):
		return true
	if snapshot_rebuild_optimization or limit_heavy_builds or _use_wall_worker:
		if changes & ChunkData.SNAPSHOT_WALL_CHANGED:
			_mark_wall_dirty(coord)
		if changes & ChunkData.SNAPSHOT_LIQUID_CHANGED:
			var node: ChunkNode = active_chunks[coord] as ChunkNode
			if is_instance_valid(node):
				node.invalidate_liquid_snapshot()
			_mark_liquid_dirty(coord)
	else:
		var node: ChunkNode = active_chunks.get(coord) as ChunkNode
		if node != null and is_instance_valid(node):
			node.rebuild(data, null, wall_material, liquid_material, biome, _floor_mat)
			data.is_dirty = false
			data.is_liquid_dirty = false
	return true
