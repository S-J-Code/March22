class_name BiomeConfig extends RefCounted
# Профили 5 подземных уровней-биомов, распределение жидкостей, руд и радиальных колец.

# Границы радиальных колец (в метрах от бур-лифта в точке 0,0)
const RING_NEAR_RADIUS: float = 28.0
const RING_MID_RADIUS: float = 64.0

var level: int = 1
var biome_name: String = "Сырые катакомбы"

# Палитра породы и пола
var rock_color: Color = Color(0.42, 0.35, 0.28)
var hard_rock_color: Color = Color(0.28, 0.31, 0.38)
var bedrock_color: Color = Color(0.08, 0.08, 0.10)
var floor_primary: Color = Color(0.19, 0.17, 0.15)
var floor_secondary: Color = Color(0.11, 0.13, 0.14)
var floor_accent: Color = Color(0.10, 0.20, 0.22)  # лужи/мох/споры/пепел

# Пороги шума жидкостей (чем МЕНЬШЕ порог, тем ЧАЩЕ жидкость; > 1.0 = отключено)
var water_threshold: float = 0.72
var lava_threshold: float = 2.0  # > 1.0 — лавы нет

# Тировая руда этого уровня и руда следующего тира (для дальнего кольца)
var tier_ore: int = ChunkData.MaterialType.ORE_KORIT
var next_tier_ore: int = ChunkData.MaterialType.ORE_VALF
var allow_singulit: bool = false

# Множители сложности и плотности скал
var hard_rock_bias: float = 0.0
var cave_openness: float = 0.0  # смещение порога пустоты


static func for_level(lvl: int) -> BiomeConfig:
	var cfg := BiomeConfig.new()
	cfg.level = clampi(lvl, 1, 5)

	match cfg.level:
		1:
			# Уровень -1: Сырые катакомбы (очень мало воды, лавы нет)
			cfg.biome_name = "Сырые катакомбы"
			cfg.rock_color = Color(0.44, 0.36, 0.28)
			cfg.hard_rock_color = Color(0.29, 0.31, 0.36)
			cfg.floor_primary = Color(0.22, 0.19, 0.16)
			cfg.floor_secondary = Color(0.13, 0.14, 0.15)
			cfg.floor_accent = Color(0.10, 0.18, 0.20)
			cfg.water_threshold = 0.76   # очень редкие карманы воды
			cfg.lava_threshold = 2.0     # лавы нет
			cfg.tier_ore = ChunkData.MaterialType.ORE_KORIT
			cfg.next_tier_ore = ChunkData.MaterialType.ORE_VALF
			cfg.hard_rock_bias = -0.05
		2:
			# Уровень -2: Грибной разлом (воды чаще, лавы ещё нет)
			cfg.biome_name = "Грибной разлом"
			cfg.rock_color = Color(0.28, 0.34, 0.30)
			cfg.hard_rock_color = Color(0.20, 0.27, 0.32)
			cfg.floor_primary = Color(0.15, 0.19, 0.16)
			cfg.floor_secondary = Color(0.10, 0.13, 0.16)
			cfg.floor_accent = Color(0.16, 0.34, 0.22)  # споры/мицелий
			cfg.water_threshold = 0.62   # вода чаще
			cfg.lava_threshold = 2.0     # лавы нет
			cfg.tier_ore = ChunkData.MaterialType.ORE_VALF
			cfg.next_tier_ore = ChunkData.MaterialType.ORE_PIROKLAST
			cfg.hard_rock_bias = 0.02
		3:
			# Уровень -3: Магматическая кора (воды ещё чаще + редкая лава)
			cfg.biome_name = "Магматическая кора"
			cfg.rock_color = Color(0.36, 0.24, 0.20)
			cfg.hard_rock_color = Color(0.22, 0.18, 0.20)
			cfg.floor_primary = Color(0.19, 0.14, 0.12)
			cfg.floor_secondary = Color(0.12, 0.10, 0.11)
			cfg.floor_accent = Color(0.38, 0.14, 0.06)  # пепел и угли
			cfg.water_threshold = 0.56   # вода ещё чаще (реакции с лавой!)
			cfg.lava_threshold = 0.73    # лава появляется, но редко
			cfg.tier_ore = ChunkData.MaterialType.ORE_PIROKLAST
			cfg.next_tier_ore = ChunkData.MaterialType.ORE_KRIOLIT
			cfg.hard_rock_bias = 0.08
		4:
			# Уровень -4: Кристальная бездна (умеренная вода и лава + сингулит в дальнем кольце)
			cfg.biome_name = "Кристальная бездна"
			cfg.rock_color = Color(0.27, 0.25, 0.38)
			cfg.hard_rock_color = Color(0.17, 0.19, 0.31)
			cfg.floor_primary = Color(0.14, 0.14, 0.21)
			cfg.floor_secondary = Color(0.09, 0.11, 0.18)
			cfg.floor_accent = Color(0.24, 0.22, 0.42)
			cfg.water_threshold = 0.64
			cfg.lava_threshold = 0.66
			cfg.tier_ore = ChunkData.MaterialType.ORE_KRIOLIT
			cfg.next_tier_ore = ChunkData.MaterialType.ORE_NEKRIT
			cfg.allow_singulit = true
			cfg.hard_rock_bias = 0.14
		5:
			# Уровень -5: Ядро Сущности (рубцовая порода, частая лава, сингулит)
			cfg.biome_name = "Ядро Сущности"
			cfg.rock_color = Color(0.30, 0.16, 0.22)
			cfg.hard_rock_color = Color(0.18, 0.10, 0.16)
			cfg.floor_primary = Color(0.16, 0.09, 0.12)
			cfg.floor_secondary = Color(0.10, 0.06, 0.09)
			cfg.floor_accent = Color(0.42, 0.08, 0.18)
			cfg.water_threshold = 0.74
			cfg.lava_threshold = 0.57
			cfg.tier_ore = ChunkData.MaterialType.ORE_NEKRIT
			cfg.next_tier_ore = ChunkData.MaterialType.ORE_SINGULIT
			cfg.allow_singulit = true
			cfg.hard_rock_bias = 0.20

	return cfg


# Возвращает индекс радиального кольца: 0 = Ближнее, 1 = Среднее, 2 = Дальнее
static func get_ring_index(world_x: float, world_z: float) -> int:
	var dist: float = Vector2(world_x, world_z).length()
	if dist < RING_NEAR_RADIUS:
		return 0
	if dist < RING_MID_RADIUS:
		return 1
	return 2


static func get_ring_name(ring_idx: int) -> String:
	match ring_idx:
		0: return "Ближнее кольцо"
		1: return "Среднее кольцо"
		_: return "Дальнее кольцо"


# Общий коэффициент сложности для спавнера мобов, прочности породы и наград
static func get_difficulty_mult(level_num: int, world_x: float, world_z: float) -> float:
	var ring: int = get_ring_index(world_x, world_z)
	var ring_mult: float = [1.0, 1.35, 1.85][ring]
	return (1.0 + float(level_num - 1) * 0.35) * ring_mult
