extends RefCounted

const ChunkMeshJob := preload("res://scripts/world/chunk_mesh_job.gd")
const TerrainGenerator := preload("res://scripts/world/terrain_generator.gd")

var coord: Vector2i
var epoch: int
var generated: ChunkData
var wall: ChunkMeshJob
var floor_result: Dictionary
var generation_us: int
var _generator: TerrainGenerator
var _config: Dictionary
var _settings: Dictionary
var _trace: bool


func _init(chunk_coord: Vector2i, world_epoch: int, source: ChunkData, generator: TerrainGenerator,
		config: Dictionary, settings: Dictionary, trace_enabled: bool) -> void:
	coord = chunk_coord
	epoch = world_epoch
	_generator = generator
	_config = config
	_settings = settings
	_trace = trace_enabled
	if source != null:
		wall = ChunkMeshJob.new(source, settings, trace_enabled)


func run() -> void:
	if wall == null:
		var started: int = Time.get_ticks_usec()
		generated = _generator.generate(coord, _config)
		generation_us = Time.get_ticks_usec() - started
		wall = ChunkMeshJob.new(generated, _settings, _trace)
	wall.run()
	floor_result = ChunkMesher.calculate_floor_mesh(wall.data)
