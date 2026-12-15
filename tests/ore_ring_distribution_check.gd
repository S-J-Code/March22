extends Node
# Проверка долей и применения распределения руд уровня -1.
# godot --headless --path . res://tests/ore_ring_distribution_check.tscn

var _ran: bool = false
var _fails: int = 0


func _check(condition: bool, label: String) -> void:
	if not condition:
		_fails += 1
		print("FAIL ", label)


func _process(_delta: float) -> void:
	if _ran:
		return
	_ran = true
	var biome: BiomeConfig = BiomeConfig.for_level(1)
	var expected: Array = [
		{ChunkData.MaterialType.ORE_KORIT: 50, ChunkData.MaterialType.ORE_VYAZNIK: 25, ChunkData.MaterialType.ORE_LUMIT: 25},
		{ChunkData.MaterialType.ORE_KORIT: 55, ChunkData.MaterialType.ORE_VYAZNIK: 25, ChunkData.MaterialType.ORE_LUMIT: 20},
		{ChunkData.MaterialType.ORE_KORIT: 40, ChunkData.MaterialType.ORE_VYAZNIK: 25, ChunkData.MaterialType.ORE_LUMIT: 15, ChunkData.MaterialType.ORE_VALF: 20}
	]
	for ring in range(3):
		var counts: Dictionary = {}
		for i in range(1000):
			var mat: int = biome.pick_configured_ore(ring, (float(i) + 0.5) / 1000.0)
			counts[mat] = int(counts.get(mat, 0)) + 1
		for mat in expected[ring]:
			_check(int(counts.get(mat, 0)) == int(expected[ring][mat]) * 10, "кольцо %d, материал %d" % [ring, mat])
		_check(counts.size() == expected[ring].size(), "лишние руды в кольце %d" % ring)

	var wm := WorldManager.new()
	get_tree().root.add_child(wm)
	wm.set_level_and_seed(1, 424242)
	var db: Variant = get_tree().root.get_node("GameDB")
	var global_cfg: Dictionary = db.get_world_global()
	var seen: Array = [{}, {}, {}]
	for x in range(-450, 451, 7):
		for z in range(-450, 451, 7):
			var ring: int = BiomeConfig.get_ring_index(float(x), float(z))
			var mat: int = wm._pick_rock_or_ore(float(x), float(z), ring, global_cfg)
			if not ChunkData.is_ore(mat):
				continue
			var roll: float = wm._ore_sector_hash(float(x), float(z), 91, float(global_cfg.get("ore_sector_size", 17.0)))
			_check(mat == biome.pick_configured_ore(ring, roll), "генерация кольца %d" % ring)
			seen[ring][mat] = true
	for ring in range(3):
		_check(seen[ring].size() == expected[ring].size(), "все руды встречаются в кольце %d" % ring)
	wm.queue_free()
	_check(BiomeConfig.for_level(2).ore_distribution_by_ring.is_empty(), "уровень -2 сохраняет прежнее распределение")
	print("Ore ring distribution: ", "PASS" if _fails == 0 else "FAIL", ", failures=", _fails, ", samples=", seen)
	get_tree().quit(1 if _fails > 0 else 0)
