class_name BiomeConfig extends RefCounted
# Профили 5 подземных уровней-биомов, распределение жидкостей, руд и радиальных колец.
# Значения читаются из GameDB (res://data/levels.json) с безопасным фолбэком.

const RING_NEAR_RADIUS: float = 28.0
const RING_MID_RADIUS: float = 64.0

var level: int = 1
var biome_name: String = "Сырые катакомбы"

var rock_color: Color = Color("#505e69")
var hard_rock_color: Color = Color(0.28, 0.31, 0.38)
var bedrock_color: Color = Color(0.08, 0.08, 0.10)
var floor_primary: Color = Color(0.19, 0.17, 0.15)
var floor_secondary: Color = Color(0.11, 0.13, 0.14)
var floor_accent: Color = Color(0.10, 0.20, 0.22)

var water_threshold: float = 0.48
var lava_threshold: float = 2.0

var tier_ore: int = ChunkData.MaterialType.ORE_KORIT
var next_tier_ore: int = ChunkData.MaterialType.ORE_VALF
var main_ores: Array[int] = []
var prev_tier_ores: Array[int] = []
## Для каждого кольца хранит материал и накопленную долю от 0 до 1.
var ore_distribution_by_ring: Array[Dictionary] = []
var allow_singulit: bool = false

var hard_rock_bias: float = 0.0
var cave_openness: float = 0.0
var strata_slope := Vector2(0.13, -0.08)
var strata_strength := 1.0
var fracture_strength := 1.0
var wall_ledge_strength := 0.7
var roughness_offset := 0.0
const DEFAULT_SCREE_CHANCE := 0.23
var scree_chance := DEFAULT_SCREE_CHANCE


static func _db() -> Variant:
	var loop := Engine.get_main_loop()
	if loop is SceneTree and (loop as SceneTree).root != null:
		return (loop as SceneTree).root.get_node_or_null("GameDB")
	return null


static func _resolve_ore_mat(db: Variant, ore_id: String, fallback: int) -> int:
	if db == null or ore_id.is_empty():
		return fallback
	var d: Dictionary = db.get_item_def(ore_id)
	if d.has("material_id"):
		return int(d["material_id"])
	return fallback


static func _resolve_ore_list(db: Variant, ids: Variant, fallback: Array[int]) -> Array[int]:
	if not (ids is Array):
		return fallback
	var out: Array[int] = []
	for id in ids:
		var mat: int = _resolve_ore_mat(db, str(id), -1)
		if mat >= 0:
			out.append(mat)
	return out if not out.is_empty() else fallback


static func _resolve_ore_distribution(db: Variant, raw: Variant) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if not (raw is Array) or (raw as Array).size() != 3:
		return result
	for ring_data in raw:
		if not (ring_data is Dictionary):
			return []
		var weights: Dictionary = {}
		var total: float = 0.0
		for ore_id in ring_data:
			var mat: int = _resolve_ore_mat(db, str(ore_id), -1)
			var weight: float = float(ring_data[ore_id])
			if not ChunkData.is_ore(mat) or weight <= 0.0:
				return []
			weights[mat] = weight
			total += weight
		if total <= 0.0:
			return []
		var thresholds: Dictionary = {}
		var cumulative: float = 0.0
		for mat in weights:
			cumulative += float(weights[mat]) / total
			thresholds[mat] = cumulative
		result.append(thresholds)
	return result


func pick_configured_ore(ring: int, roll: float) -> int:
	if ring < 0 or ring >= ore_distribution_by_ring.size():
		return -1
	var thresholds: Dictionary = ore_distribution_by_ring[ring]
	var last_mat: int = -1
	for mat in thresholds:
		last_mat = int(mat)
		if roll < float(thresholds[mat]):
			return last_mat
	return last_mat


static func for_level(lvl: int) -> BiomeConfig:
	var cfg := BiomeConfig.new()
	cfg.level = clampi(lvl, 1, 5)

	# Фолбэк-значения на случай запуска без GameDB
	match cfg.level:
		1:
			cfg.biome_name = "Сырые катакомбы"
			cfg.rock_color = Color("#505e69")
			cfg.hard_rock_color = Color(0.29, 0.31, 0.36)
			cfg.floor_primary = Color(0.22, 0.19, 0.16)
			cfg.floor_secondary = Color(0.13, 0.14, 0.15)
			cfg.floor_accent = Color(0.10, 0.18, 0.20)
			cfg.water_threshold = 0.42
			cfg.lava_threshold = 0.35
			cfg.tier_ore = ChunkData.MaterialType.ORE_KORIT
			cfg.next_tier_ore = ChunkData.MaterialType.ORE_VALF
			cfg.hard_rock_bias = -0.05
			cfg.cave_openness = 0.08
		2:
			cfg.biome_name = "Грибной разлом"
			cfg.rock_color = Color(0.28, 0.34, 0.30)
			cfg.hard_rock_color = Color(0.20, 0.27, 0.32)
			cfg.floor_primary = Color(0.15, 0.19, 0.16)
			cfg.floor_secondary = Color(0.10, 0.13, 0.16)
			cfg.floor_accent = Color(0.16, 0.34, 0.22)
			cfg.water_threshold = 0.34
			cfg.lava_threshold = 2.0
			cfg.tier_ore = ChunkData.MaterialType.ORE_VALF
			cfg.next_tier_ore = ChunkData.MaterialType.ORE_PIROKLAST
			cfg.hard_rock_bias = 0.02
			cfg.cave_openness = 0.04
		3:
			cfg.biome_name = "Магматическая кора"
			cfg.rock_color = Color(0.36, 0.24, 0.20)
			cfg.hard_rock_color = Color(0.22, 0.18, 0.20)
			cfg.floor_primary = Color(0.19, 0.14, 0.12)
			cfg.floor_secondary = Color(0.12, 0.10, 0.11)
			cfg.floor_accent = Color(0.38, 0.14, 0.06)
			cfg.water_threshold = 0.40
			cfg.lava_threshold = 0.56
			cfg.tier_ore = ChunkData.MaterialType.ORE_PIROKLAST
			cfg.next_tier_ore = ChunkData.MaterialType.ORE_KRIOLIT
			cfg.hard_rock_bias = 0.08
			cfg.cave_openness = 0.02
		4:
			cfg.biome_name = "Кристальная бездна"
			cfg.rock_color = Color(0.27, 0.25, 0.38)
			cfg.hard_rock_color = Color(0.17, 0.19, 0.31)
			cfg.floor_primary = Color(0.14, 0.14, 0.21)
			cfg.floor_secondary = Color(0.09, 0.11, 0.18)
			cfg.floor_accent = Color(0.24, 0.22, 0.42)
			cfg.water_threshold = 0.40
			cfg.lava_threshold = 0.50
			cfg.tier_ore = ChunkData.MaterialType.ORE_KRIOLIT
			cfg.next_tier_ore = ChunkData.MaterialType.ORE_NEKRIT
			cfg.allow_singulit = true
			cfg.hard_rock_bias = 0.14
			cfg.cave_openness = 0.03
		5:
			cfg.biome_name = "Ядро Сущности"
			cfg.rock_color = Color(0.30, 0.16, 0.22)
			cfg.hard_rock_color = Color(0.18, 0.10, 0.16)
			cfg.floor_primary = Color(0.16, 0.09, 0.12)
			cfg.floor_secondary = Color(0.10, 0.06, 0.09)
			cfg.floor_accent = Color(0.42, 0.08, 0.18)
			cfg.water_threshold = 0.48
			cfg.lava_threshold = 0.44
			cfg.tier_ore = ChunkData.MaterialType.ORE_NEKRIT
			cfg.next_tier_ore = ChunkData.MaterialType.ORE_SINGULIT
			cfg.allow_singulit = true
			cfg.hard_rock_bias = 0.20
			cfg.cave_openness = -0.02

	# Переопределение из GameDB (levels.json)
	var db: Variant = _db()
	if db != null:
		var d: Dictionary = db.get_level_def(cfg.level)
		if not d.is_empty():
			cfg.biome_name = db.get_biome_display_name(cfg.level)
			var profile: Dictionary = db.get_wall_profile(str(d.get("wall_profile", "")))
			cfg.strata_slope = Vector2(profile.get("slope_x", cfg.strata_slope.x), profile.get("slope_z", cfg.strata_slope.y))
			cfg.strata_strength = clampf(profile.get("strata_strength", cfg.strata_strength), 0.0, 1.5)
			cfg.fracture_strength = clampf(profile.get("fracture_strength", cfg.fracture_strength), 0.0, 1.0)
			cfg.wall_ledge_strength = clampf(profile.get("ledge_strength", cfg.wall_ledge_strength), 0.0, 1.0)
			cfg.roughness_offset = clampf(profile.get("roughness_offset", cfg.roughness_offset), -1.0, 1.0)
			cfg.scree_chance = clampf(profile.get("scree_chance", cfg.scree_chance), 0.0, 1.0)
			if d.has("rock_color"): cfg.rock_color = Color(str(d["rock_color"]))
			if d.has("hard_rock_color"): cfg.hard_rock_color = Color(str(d["hard_rock_color"]))
			if d.has("bedrock_color"): cfg.bedrock_color = Color(str(d["bedrock_color"]))
			if d.has("floor_primary"): cfg.floor_primary = Color(str(d["floor_primary"]))
			if d.has("floor_secondary"): cfg.floor_secondary = Color(str(d["floor_secondary"]))
			if d.has("floor_accent"): cfg.floor_accent = Color(str(d["floor_accent"]))
			cfg.water_threshold = float(d.get("water_threshold", cfg.water_threshold))
			cfg.lava_threshold = float(d.get("lava_threshold", cfg.lava_threshold))
			cfg.tier_ore = _resolve_ore_mat(db, str(d.get("tier_ore", "")), cfg.tier_ore)
			cfg.next_tier_ore = _resolve_ore_mat(db, str(d.get("next_tier_ore", "")), cfg.next_tier_ore) if str(d.get("next_tier_ore", "")) != "" else -1
			cfg.main_ores = _resolve_ore_list(db, d.get("main_ores", []), cfg.main_ores)
			cfg.prev_tier_ores = _resolve_ore_list(db, d.get("prev_tier_ores", []), cfg.prev_tier_ores)
			cfg.ore_distribution_by_ring = _resolve_ore_distribution(db, d.get("ore_distribution_by_ring", []))
			cfg.allow_singulit = bool(d.get("allow_singulit", cfg.allow_singulit))
			cfg.hard_rock_bias = float(d.get("hard_rock_bias", cfg.hard_rock_bias))
			cfg.cave_openness = float(d.get("cave_openness", cfg.cave_openness))

	return cfg


static func get_ring_index(world_x: float, world_z: float) -> int:
	var near_r: float = RING_NEAR_RADIUS
	var mid_r: float = RING_MID_RADIUS
	var db: Variant = _db()
	if db != null:
		var g: Dictionary = db.get_world_global()
		near_r = float(g.get("ring_near_radius", near_r))
		mid_r = float(g.get("ring_mid_radius", mid_r))
	return classify_ring(Vector2(world_x, world_z).length(), near_r, mid_r)


static func classify_ring(dist: float, near_r: float, mid_r: float) -> int:
	if dist < near_r:
		return 0
	if dist < mid_r:
		return 1
	return 2


static func get_ring_name(ring_idx: int) -> String:
	match ring_idx:
		0: return "Ближнее кольцо"
		1: return "Среднее кольцо"
		_: return "Дальнее кольцо"


static func get_difficulty_mult(level_num: int, world_x: float, world_z: float) -> float:
	var ring: int = get_ring_index(world_x, world_z)
	var ring_mult: float = [1.0, 1.35, 1.85][ring]
	return (1.0 + float(level_num - 1) * 0.35) * ring_mult
