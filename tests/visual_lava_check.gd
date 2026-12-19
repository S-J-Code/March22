extends Node
## Проверка генерации лавы и настроек материала пара без визуального рендера.

const Terrain = preload("res://scripts/world/terrain_generator.gd")

var failures: int = 0


func _ready() -> void:
	call_deferred("_run")


func _expect(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		printerr("FAIL: ", message)


func _run() -> void:
	var global_config: Dictionary = {}
	var db: Variant = get_tree().root.get_node_or_null("GameDB")
	if db != null:
		global_config = db.get_world_global()
	var level_one: BiomeConfig = BiomeConfig.for_level(1)
	var level_two: BiomeConfig = BiomeConfig.for_level(2)
	_expect(db != null, "GameDB is available")
	if db != null:
		var configured: Dictionary = db.get_level_def(1)
		_expect(is_equal_approx(level_one.lava_threshold, float(configured.get("lava_threshold", 0.35))), "level 1 uses configured lava threshold")
	var lava_counts: Array[int] = []
	for level in [1, 2]:
		var biome: BiomeConfig = level_one if level == 1 else level_two
		var generator := Terrain.new(level, 424242, biome, global_config)
		var count: int = 0
		for cz in range(-3, 4):
			for cx in range(-3, 4):
				var chunk: ChunkData = generator.generate(Vector2i(cx, cz), global_config)
				for z in range(ChunkData.GRID_SIZE):
					for x in range(ChunkData.GRID_SIZE):
						if chunk.get_liquid_type(x, z) == ChunkData.LiquidType.LAVA:
							count += 1
							var pos := Vector2(cx * ChunkData.CHUNK_SIZE + x, cz * ChunkData.CHUNK_SIZE + z)
							_expect(pos.length() >= float(global_config.get("lift_safe_radius", 5.8)), "lava outside lift safety radius")
		lava_counts.append(count)
	_expect(lava_counts[0] > 0, "level 1 contains lava")
	_expect(lava_counts[1] == 0, "level 2 has no generated lava")
	ChunkNode._ensure_steam_resources()
	var material := ChunkNode._steam_mesh.material as StandardMaterial3D
	_expect(material != null, "steam material exists")
	if material != null:
		_expect(material.shading_mode == BaseMaterial3D.SHADING_MODE_PER_PIXEL, "steam responds to scene lights")
		_expect(material.emission_enabled, "steam has warm emission")
	print("visual_lava_check: lava cells=", lava_counts, " failures=", failures)
	get_tree().quit(1 if failures > 0 else 0)
