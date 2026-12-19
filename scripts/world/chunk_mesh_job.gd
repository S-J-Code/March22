extends RefCounted

var data: ChunkData
var settings: Dictionary
var result: Dictionary
var started_us: int
var finished_us: int
var measure_cap: bool


func _init(source: ChunkData, build_settings: Dictionary, trace: bool) -> void:
	data = ChunkData.new(source.chunk_coord)
	data.density = source.density.duplicate()
	data.material_id = source.material_id.duplicate()
	data.liquid_type = source.liquid_type.duplicate()
	data.liquid_level = source.liquid_level.duplicate()
	data.floor_height = source.floor_height.duplicate()
	settings = build_settings
	measure_cap = trace


func run() -> void:
	started_us = Time.get_ticks_usec()
	result = ChunkMesher.calculate_chunk(data, settings, measure_cap)
	finished_us = Time.get_ticks_usec()


func matches(source: ChunkData) -> bool:
	return data.density == source.density and data.material_id == source.material_id \
		and data.liquid_type == source.liquid_type and data.liquid_level == source.liquid_level \
		and data.floor_height == source.floor_height
