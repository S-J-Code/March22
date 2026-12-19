extends RefCounted
## Deterministic terrain data only. This object never accesses the scene tree.

const TRAPPED_MINER_EVENT := preload("res://scripts/world/trapped_miner_event.gd")
const ORE_SECTOR_SIZE: float = 14.0
const WELL_SECTOR_SIZE: float = 34.0
const WELL_RIM: float = 2.1
const ORE_SECTOR_CHANCE_BY_RING: Array[float] = [0.24, 0.38, 0.54]
const ORE_THRESHOLD_BY_RING: Array[float] = [0.60, 0.54, 0.48]
const ORE_THRESHOLD_L1_BONUS: float = 0.03

var _cave_noise: FastNoiseLite
var _region_noise: FastNoiseLite
var _tunnel_noise: FastNoiseLite
var _ravine_noise: FastNoiseLite
var _chamber_noise: FastNoiseLite
var _ore_noise: FastNoiseLite
var _hard_noise: FastNoiseLite
var _bedrock_noise: FastNoiseLite
var _water_noise: FastNoiseLite
var _river_noise: FastNoiseLite
var _river_mask_noise: FastNoiseLite
var _lava_noise: FastNoiseLite
var _floor_noise: FastNoiseLite
var _floor_detail_noise: FastNoiseLite
var current_level: int
var world_seed: int
var biome: BiomeConfig


func _init(level: int, seed_value: int, level_biome: BiomeConfig, g: Dictionary) -> void:
	current_level = level
	world_seed = seed_value
	biome = level_biome

	_cave_noise = FastNoiseLite.new()
	_cave_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_cave_noise.seed = world_seed
	_cave_noise.frequency = 0.064
	_cave_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	_cave_noise.fractal_octaves = 3

	_region_noise = FastNoiseLite.new()
	_region_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_region_noise.seed = world_seed + 313
	_region_noise.frequency = 0.018
	_region_noise.fractal_type = FastNoiseLite.FRACTAL_NONE

	_tunnel_noise = FastNoiseLite.new()
	_tunnel_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_tunnel_noise.seed = world_seed + 547
	_tunnel_noise.frequency = 0.044
	_tunnel_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	_tunnel_noise.fractal_octaves = 2

	_ravine_noise = FastNoiseLite.new()
	_ravine_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_ravine_noise.seed = world_seed + 619
	_ravine_noise.frequency = 0.025
	_ravine_noise.fractal_type = FastNoiseLite.FRACTAL_NONE

	_chamber_noise = FastNoiseLite.new()
	_chamber_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_chamber_noise.seed = world_seed + 709
	_chamber_noise.frequency = 0.032
	_chamber_noise.fractal_type = FastNoiseLite.FRACTAL_NONE

	_hard_noise = FastNoiseLite.new()
	_hard_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_hard_noise.seed = world_seed + 1013
	_hard_noise.frequency = 0.042
	_hard_noise.fractal_octaves = 2

	_bedrock_noise = FastNoiseLite.new()
	_bedrock_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX
	_bedrock_noise.seed = world_seed + 1523
	_bedrock_noise.frequency = 0.015

	_ore_noise = FastNoiseLite.new()
	_ore_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_ore_noise.seed = world_seed + 2027
	_ore_noise.frequency = clampf(float(g.get("ore_noise_frequency", 0.15)), 0.03, 0.40)
	_ore_noise.fractal_type = FastNoiseLite.FRACTAL_NONE

	# Озёра: низкая частота -> широкие водоёмы 8-16 м, а не мелкие пятна.
	_water_noise = FastNoiseLite.new()
	_water_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_water_noise.seed = world_seed + 4049
	_water_noise.frequency = 0.022
	_water_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	_water_noise.fractal_octaves = 2

	# Русла подземных рек: извилистая лента там, где |noise| < ширины.
	_river_noise = FastNoiseLite.new()
	_river_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_river_noise.seed = world_seed + 4517
	_river_noise.frequency = 0.017
	_river_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	_river_noise.fractal_octaves = 2

	# Маска регионов, где реки вообще существуют (чтобы не залить всю карту).
	_river_mask_noise = FastNoiseLite.new()
	_river_mask_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_river_mask_noise.seed = world_seed + 4813
	_river_mask_noise.frequency = 0.009
	_river_mask_noise.fractal_type = FastNoiseLite.FRACTAL_NONE

	_lava_noise = FastNoiseLite.new()
	_lava_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_lava_noise.seed = world_seed + 5059
	_lava_noise.frequency = 0.048
	_lava_noise.fractal_octaves = 2

	_configure_floor_noise()


# Рельеф пола: macro (±0.42 м) + мелкая рябь (±0.08 м) -> плавные подъёмы и спуски.
func _configure_floor_noise() -> void:
	_floor_noise = FastNoiseLite.new()
	_floor_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_floor_noise.seed = world_seed + 6131
	_floor_noise.frequency = 0.055
	_floor_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	_floor_noise.fractal_octaves = 2

	_floor_detail_noise = FastNoiseLite.new()
	_floor_detail_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_floor_detail_noise.seed = world_seed + 6709
	_floor_detail_noise.frequency = 0.19
	_floor_detail_noise.fractal_type = FastNoiseLite.FRACTAL_NONE


func generate(coord: Vector2i, g: Dictionary) -> ChunkData:
	var data := ChunkData.new(coord)
	var ox: int = coord.x * ChunkData.CHUNK_SIZE
	var oz: int = coord.y * ChunkData.CHUNK_SIZE
	var openness: float = biome.cave_openness if biome else 0.0
	var near_radius: float = float(g.get("ring_near_radius", BiomeConfig.RING_NEAR_RADIUS))
	var mid_radius: float = float(g.get("ring_mid_radius", BiomeConfig.RING_MID_RADIUS))

	var lift_safe: float = float(g.get("lift_safe_radius", 5.8))
	var base_rock: float = float(g.get("base_rock_density", 0.64))
	var tunnel_w: float = maxf(0.01, float(g.get("tunnel_width", 0.115)))
	var ravine_w: float = maxf(0.01, float(g.get("ravine_width", 0.068)))
	var chamber_thr: float = float(g.get("chamber_threshold", 0.34))

	for gz in range(ChunkData.GRID_SIZE):
		for gx in range(ChunkData.GRID_SIZE):
			var wx: float = float(ox + gx)
			var wz: float = float(oz + gz)
			var dist_from_lift: float = Vector2(wx, wz).length()

			if dist_from_lift < lift_safe:
				data.set_density(gx, gz, 0)
				data.set_material(gx, gz, ChunkData.MaterialType.EMPTY)
				data.set_floor_height(gx, gz, 0.0)
				continue

			var ring: int = BiomeConfig.classify_ring(dist_from_lift, near_radius, mid_radius)

			var n_cave: float = _cave_noise.get_noise_2d(wx, wz)
			var n_region: float = _region_noise.get_noise_2d(wx, wz)
			var ring_density_shift: float = [0.0, 0.03, 0.06][ring]

			var norm_dens: float = base_rock + n_cave * 0.38 + ring_density_shift - openness

			if n_region > -0.45:
				var t_band: float = absf(_tunnel_noise.get_noise_2d(wx, wz))
				if t_band < tunnel_w:
					var t_strength: float = 1.0 - (t_band / tunnel_w)
					var fade_in: float = clampf((n_region + 0.45) / 0.20, 0.0, 1.0)
					norm_dens -= t_strength * 0.58 * fade_in

			if n_region > -0.15 and n_region < 0.55:
				var r_band: float = absf(_ravine_noise.get_noise_2d(wx * 0.72, wz * 1.28))
				if r_band < ravine_w:
					var r_strength: float = 1.0 - (r_band / ravine_w)
					norm_dens -= r_strength * 0.64

			var n_chamber: float = _chamber_noise.get_noise_2d(wx, wz)
			if n_chamber > chamber_thr:
				var c_cut: float = clampf((n_chamber - chamber_thr) / 0.24, 0.0, 1.0)
				var pillar_keep: float = clampf((n_cave - 0.44) / 0.24, 0.0, 1.0)
				norm_dens -= c_cut * 0.62 * (1.0 - pillar_keep * 0.85)

			var raw_dens: float = clampf(norm_dens * 255.0, 0.0, 255.0)
			if dist_from_lift < lift_safe + 2.8:
				var t: float = clampf((dist_from_lift - lift_safe) / 2.8, 0.0, 1.0)
				raw_dens *= t
			var dens: int = int(raw_dens)
			data.set_density(gx, gz, dens)

			if dens >= ChunkData.ISO_LEVEL:
				data.set_material(gx, gz, _pick_rock_or_ore(wx, wz, ring, g))
			else:
				data.set_material(gx, gz, ChunkData.MaterialType.EMPTY)

			if dist_from_lift > 10.5:
				_apply_liquid_generation(data, gx, gz, wx, wz, ring, dens)

			var fh: float = _compute_base_floor_height(wx, wz, lift_safe)
			var l_lvl: int = data.get_liquid_level(gx, gz)
			if l_lvl >= 18:
				var basin_t: float = clampf(float(l_lvl - 15) / 110.0, 0.0, 1.0)
				fh -= 0.36 * basin_t
			data.set_floor_height(gx, gz, fh)

	TRAPPED_MINER_EVENT.carve_room(data, spawn_seed(coord) ^ 0x3B449F31, g.get("trapped_miner_event", {}))
	data.is_dirty = true
	data.is_liquid_dirty = true
	return data


func _ore_sector_hash(wx: float, wz: float, salt: int, sector_size: float) -> float:
	var bx: int = floori(wx / maxf(sector_size, 2.0))
	var bz: int = floori(wz / maxf(sector_size, 2.0))
	var h: int = (bx * 73856093 ^ bz * 19349663 ^ (world_seed + salt) * 83492791) & 0x7fffffff
	h = ((h ^ (h >> 13)) * 1274126177) & 0x7fffffff
	h = (h ^ (h >> 16)) & 0x7fffffff
	return float(h % 1000000) / 1000000.0


func _pick_rock_or_ore(wx: float, wz: float, ring: int, g: Dictionary = {}) -> int:
	if _bedrock_noise.get_noise_2d(wx, wz) > 0.78:
		return ChunkData.MaterialType.BEDROCK

	var sector_size: float = float(g.get("ore_sector_size", ORE_SECTOR_SIZE))
	var sector_chances: Array[float] = [
		float(g.get("ore_sector_chance_near", ORE_SECTOR_CHANCE_BY_RING[0])),
		float(g.get("ore_sector_chance_mid", ORE_SECTOR_CHANCE_BY_RING[1])),
		float(g.get("ore_sector_chance_far", ORE_SECTOR_CHANCE_BY_RING[2])),
	]
	var ore_thresholds: Array[float] = [
		float(g.get("ore_threshold_near", ORE_THRESHOLD_BY_RING[0])),
		float(g.get("ore_threshold_mid", ORE_THRESHOLD_BY_RING[1])),
		float(g.get("ore_threshold_far", ORE_THRESHOLD_BY_RING[2])),
	]

	var sector_chance: float = sector_chances[ring]
	if _ore_sector_hash(wx, wz, 17, sector_size) < sector_chance:
		var ore_threshold: float = ore_thresholds[ring]
		if current_level == 1:
			ore_threshold += ORE_THRESHOLD_L1_BONUS
		var n_ore: float = _ore_noise.get_noise_2d(wx, wz)

		if n_ore > ore_threshold:
			var kind_val: float = _ore_sector_hash(wx, wz, 91, sector_size)
			var configured_ore: int = biome.pick_configured_ore(ring, kind_val)
			if configured_ore >= 0:
				return configured_ore

			if current_level >= 2 and not biome.prev_tier_ores.is_empty() and kind_val < 0.15:
				var pick: int = floori(_ore_sector_hash(wx, wz, 133, sector_size) * biome.prev_tier_ores.size())
				return biome.prev_tier_ores[clampi(pick, 0, biome.prev_tier_ores.size() - 1)]

			if ring == 2:
				if biome.allow_singulit and kind_val > 0.95:
					return ChunkData.MaterialType.ORE_SINGULIT
				if kind_val >= 0.15 and kind_val < 0.37 and biome.next_tier_ore >= 0:
					return biome.next_tier_ore

			if current_level == 1:
				if kind_val < 0.45:
					return ChunkData.MaterialType.ORE_KORIT
				elif kind_val < 0.80:
					return ChunkData.MaterialType.ORE_VYAZNIK
				else:
					return ChunkData.MaterialType.ORE_LUMIT
			if not biome.main_ores.is_empty():
				var mi: int = floori(_ore_sector_hash(wx, wz, 137, sector_size) * biome.main_ores.size())
				return biome.main_ores[clampi(mi, 0, biome.main_ores.size() - 1)]
			return biome.tier_ore

	var hard_thresh: float = 0.32 - biome.hard_rock_bias - float(ring) * 0.12
	if _hard_noise.get_noise_2d(wx, wz) > hard_thresh:
		return ChunkData.MaterialType.HARD_ROCK
	return ChunkData.MaterialType.ROCK


func _get_water_well_info(wx: float, wz: float) -> Dictionary:
	var sx: int = floori(wx / WELL_SECTOR_SIZE)
	var sz: int = floori(wz / WELL_SECTOR_SIZE)
	var chance: float = clampf(0.86 - (biome.water_threshold if biome else 0.45), 0.24, 0.56)
	var base_x: float = float(sx) * WELL_SECTOR_SIZE + 1.0
	var base_z: float = float(sz) * WELL_SECTOR_SIZE + 1.0
	if _ore_sector_hash(base_x, base_z, 401, WELL_SECTOR_SIZE) > chance:
		return {}
	var hx: float = _ore_sector_hash(base_x, base_z, 409, WELL_SECTOR_SIZE)
	var hz: float = _ore_sector_hash(base_x, base_z, 419, WELL_SECTOR_SIZE)
	var hr: float = _ore_sector_hash(base_x, base_z, 431, WELL_SECTOR_SIZE)
	var r: float = 3.1 + hr * 1.4
	var margin: float = r + WELL_RIM + 0.5
	var span: float = WELL_SECTOR_SIZE - margin * 2.0
	var cx: float = float(sx) * WELL_SECTOR_SIZE + margin + hx * span
	var cz: float = float(sz) * WELL_SECTOR_SIZE + margin + hz * span
	if Vector2(cx, cz).length() < 18.0:
		return {}
	return {"cx": cx, "cz": cz, "r": r}


func _apply_liquid_generation(data: ChunkData, gx: int, gz: int, wx: float, wz: float, ring: int, dens: int) -> void:
	var ring_bonus: float = [-0.05, 0.0, 0.06][ring]
	var cur_mat: int = data.get_material(gx, gz)

	var well: Dictionary = _get_water_well_info(wx, wz)
	if not well.is_empty():
		var wdist: float = Vector2(wx - float(well["cx"]), wz - float(well["cz"])).length()
		var wrad: float = float(well["r"])
		if wdist < wrad:
			if cur_mat != ChunkData.MaterialType.BEDROCK:
				data.set_density(gx, gz, 0)
				data.set_material(gx, gz, ChunkData.MaterialType.EMPTY)
				data.set_liquid(gx, gz, ChunkData.LiquidType.WATER, 255)
			return
		if wdist < wrad + WELL_RIM:
			if cur_mat != ChunkData.MaterialType.BEDROCK and dens < 215:
				data.set_density(gx, gz, 215)
				if cur_mat == ChunkData.MaterialType.EMPTY:
					data.set_material(gx, gz, ChunkData.MaterialType.ROCK)
				dens = 215
			data.set_liquid(gx, gz, ChunkData.LiquidType.NONE, 0)
			return

	if current_level == 1 or (current_level >= 3 and biome.lava_threshold < 1.0):
		var lava_thr: float = (0.35 if current_level == 1 else biome.lava_threshold) - ring_bonus
		var n_lava: float = _lava_noise.get_noise_2d(wx, wz)
		if n_lava > lava_thr:
			var is_pocket: bool = current_level != 1 and n_lava > (lava_thr + 0.07)
			if dens < ChunkData.ISO_LEVEL or (is_pocket and cur_mat != ChunkData.MaterialType.BEDROCK):
				if dens >= ChunkData.ISO_LEVEL:
					data.set_density(gx, gz, 0)
					data.set_material(gx, gz, ChunkData.MaterialType.EMPTY)
				var lvl: int = int(clampf((n_lava - lava_thr) * 950.0, 110.0, 240.0))
				data.set_liquid(gx, gz, ChunkData.LiquidType.LAVA, lvl)
			return

	var water_thr: float = biome.water_threshold - ring_bonus

	var river_mask: float = _river_mask_noise.get_noise_2d(wx, wz)
	if river_mask > water_thr - 0.30:
		var r_band: float = absf(_river_noise.get_noise_2d(wx, wz))
		var r_width: float = 0.072 + clampf((0.5 - water_thr) * 0.15, 0.0, 0.03)
		if r_band < r_width and cur_mat != ChunkData.MaterialType.BEDROCK:
			var k: float = 1.0 - (r_band / r_width)
			if k > 0.25 and dens >= ChunkData.ISO_LEVEL:
				data.set_density(gx, gz, 0)
				data.set_material(gx, gz, ChunkData.MaterialType.EMPTY)
				dens = 0
			if dens < ChunkData.ISO_LEVEL:
				var r_lvl: int = int(clampf(42.0 + k * 95.0, 38.0, 138.0))
				data.set_liquid(gx, gz, ChunkData.LiquidType.WATER, r_lvl)
				return

	var n_water: float = _water_noise.get_noise_2d(wx, wz)
	if n_water > water_thr:
		var excess: float = n_water - water_thr
		if excess > 0.04 and cur_mat != ChunkData.MaterialType.BEDROCK:
			if dens >= ChunkData.ISO_LEVEL:
				data.set_density(gx, gz, 0)
				data.set_material(gx, gz, ChunkData.MaterialType.EMPTY)
				dens = 0
		if dens < ChunkData.ISO_LEVEL:
			var lake_lvl: int = int(clampf(48.0 + excess * 420.0, 45.0, 145.0))
			data.set_liquid(gx, gz, ChunkData.LiquidType.WATER, lake_lvl)


func _compute_base_floor_height(wx: float, wz: float, lift_safe: float) -> float:
	var dist_from_lift: float = Vector2(wx, wz).length()
	if dist_from_lift <= lift_safe:
		return 0.0
	var macro: float = _floor_noise.get_noise_2d(wx, wz) * 0.42
	var detail: float = _floor_detail_noise.get_noise_2d(wx, wz) * 0.08
	var h: float = macro + detail
	if dist_from_lift < lift_safe + 4.0:
		var t: float = clampf((dist_from_lift - lift_safe) / 4.0, 0.0, 1.0)
		h *= t * t * (3.0 - 2.0 * t)
	return h


func spawn_seed(coord: Vector2i) -> int:
	var h: int = int((world_seed * 1664525 + coord.x * 1013904223 + coord.y * 22695477 + 9001 * 69069) & 0x7fffffff)
	return h if h != 0 else 987654321

