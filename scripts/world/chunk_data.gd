class_name ChunkData extends RefCounted
# Данные одного чанка 16x16 ячеек (17x17 узлов).
# Хранится в плоских PackedByteArray для скорости и сериализации.

# ─── Константы ────────────────────────────────────────────────
const CHUNK_SIZE: int = 16     # количество ячеек по X и Z
const GRID_SIZE: int = 17      # количество узлов (CHUNK_SIZE + 1)
const CELL_SIZE: float = 1.0   # размер одной ячейки в мировых единицах
const ISO_LEVEL: int = 128     # порог плотности: >=128 — камень

# ─── Материалы ────────────────────────────────────────────────
enum MaterialType {
	EMPTY = 0,
	ROCK = 1,
	HARD_ROCK = 2,
	ORE_LUMIT = 3,      # Сквозная: голубые кристаллы (энергия)
	BEDROCK = 4,
	SLAG = 5,
	BASALT = 6,
	ORE_VYAZNIK = 7,    # Сквозная: хим-натёки (заплатки, фильтры, файеры)
	ORE_AURIT = 8,      # Сквозная: золотистые жилы (апгрейды)
	ORE_KORIT = 9,      # Тир -1: Корит
	ORE_VALF = 10,      # Тир -2: Вальф
	ORE_PIROKLAST = 11, # Тир -3: Пирокласт
	ORE_KRIOLIT = 12,   # Тир -4: Криолит
	ORE_NEKRIT = 13,    # Тир -5: Некрит
	ORE_SINGULIT = 14,  # Эндгейм / дальние кольца: Сингулит
}

# ─── Жидкости ─────────────────────────────────────────────────
enum LiquidType {
	NONE = 0,
	WATER = 1,
	LAVA = 2,
}

# ─── Поля ─────────────────────────────────────────────────────
var chunk_coord: Vector2i         # координата чанка в мире
var chunk_version: int = 0        # монотонная версия данных чанка
var density: PackedByteArray      # 17*17 байт, 0-255
var material_id: PackedByteArray  # 17*17 байт
var liquid_type: PackedByteArray  # 17*17 байт (LiquidType)
var liquid_level: PackedByteArray # 17*17 байт, 0-255
# Высота пола в узле сетки, метры: плавные волны рельефа (±0.45) и утопленные
# чаши рек/озёр/колодцев (до -0.36). Единый слой высоты: по нему строятся пол,
# подошва стен, крышка, поверхность жидкостей и декор — стыки чанков без щелей.
var floor_height: PackedFloat32Array # 17*17 float32
var is_dirty: bool = true         # флаг — нужно перестроение меша стен
var is_liquid_dirty: bool = true  # флаг — нужно перестроение меша жидкостей

# ─── Инициализация ────────────────────────────────────────────
func _init(coord: Vector2i) -> void:
	chunk_coord = coord
	var size: int = GRID_SIZE * GRID_SIZE
	density = PackedByteArray()
	density.resize(size)
	material_id = PackedByteArray()
	material_id.resize(size)
	liquid_type = PackedByteArray()
	liquid_type.resize(size)
	liquid_level = PackedByteArray()
	liquid_level.resize(size)
	floor_height = PackedFloat32Array()
	floor_height.resize(size)
	floor_height.fill(0.0)


# ─── Индексация ───────────────────────────────────────────────
func get_index(x: int, z: int) -> int:
	return z * GRID_SIZE + x


func is_valid(x: int, z: int) -> bool:
	return x >= 0 and x < GRID_SIZE and z >= 0 and z < GRID_SIZE


# ─── Density ──────────────────────────────────────────────────
func get_density(x: int, z: int) -> int:
	return int(density[get_index(x, z)])


func set_density(x: int, z: int, value: int) -> void:
	density[get_index(x, z)] = clampi(value, 0, 255)
	is_dirty = true


# ─── Material ─────────────────────────────────────────────────
func get_material(x: int, z: int) -> int:
	return int(material_id[get_index(x, z)])


func set_material(x: int, z: int, mat: int) -> void:
	material_id[get_index(x, z)] = clampi(mat, 0, MaterialType.ORE_SINGULIT)


# ─── Типы руды ────────────────────────────────────────────────
# Любая руда: Люмит…Сингулит (все 9 видов из GDD).
static func is_ore(mat: int) -> bool:
	return mat >= MaterialType.ORE_LUMIT and mat != MaterialType.BEDROCK \
		and mat != MaterialType.SLAG and mat != MaterialType.BASALT \
		and mat <= MaterialType.ORE_SINGULIT


static func get_ore_id_string(mat: int) -> String:
	match mat:
		MaterialType.ORE_LUMIT:     return "lumit"
		MaterialType.ORE_VYAZNIK:   return "vyaznik"
		MaterialType.ORE_AURIT:     return "aurit"
		MaterialType.ORE_KORIT:     return "korit"
		MaterialType.ORE_VALF:      return "valf"
		MaterialType.ORE_PIROKLAST: return "piroklast"
		MaterialType.ORE_KRIOLIT:   return "kriolit"
		MaterialType.ORE_NEKRIT:    return "nekrit"
		MaterialType.ORE_SINGULIT:  return "singulit"
		_:                          return ""


static func get_ore_display_name(mat: int) -> String:
	match mat:
		MaterialType.ORE_LUMIT:     return "Люмит"
		MaterialType.ORE_VYAZNIK:   return "Вязник"
		MaterialType.ORE_AURIT:     return "Аурит"
		MaterialType.ORE_KORIT:     return "Корит"
		MaterialType.ORE_VALF:      return "Вальф"
		MaterialType.ORE_PIROKLAST: return "Пирокласт"
		MaterialType.ORE_KRIOLIT:   return "Криолит"
		MaterialType.ORE_NEKRIT:    return "Некрит"
		MaterialType.ORE_SINGULIT:  return "Сингулит"
		_:                          return ""


# ─── Liquid ───────────────────────────────────────────────────
func get_liquid_type(x: int, z: int) -> int:
	return int(liquid_type[get_index(x, z)])


func get_liquid_level(x: int, z: int) -> int:
	return int(liquid_level[get_index(x, z)])


func set_liquid(x: int, z: int, l_type: int, level: int) -> void:
	var idx: int = get_index(x, z)
	var clamped_lvl: int = clampi(level, 0, 255)
	var final_type: int = l_type if clamped_lvl > 0 else LiquidType.NONE
	if liquid_type[idx] == final_type and liquid_level[idx] == clamped_lvl:
		return
	liquid_type[idx] = final_type
	liquid_level[idx] = clamped_lvl
	is_liquid_dirty = true


# ─── Высота пола ──────────────────────────────────────────────
func get_floor_height(x: int, z: int) -> float:
	return floor_height[get_index(x, z)]


func set_floor_height(x: int, z: int, h: float) -> void:
	floor_height[get_index(x, z)] = h


# T-43: stable data snapshot (never includes mesh/RID state).
func build_network_snapshot() -> Dictionary:
	var payload := PackedByteArray()
	payload.append_array(density)
	payload.append_array(material_id)
	payload.append_array(liquid_type)
	payload.append_array(liquid_level)
	return {
		"coord_x": chunk_coord.x,
		"coord_z": chunk_coord.y,
		"chunk_version": chunk_version,
		"density": density.duplicate(),
		"material_id": material_id.duplicate(),
		"liquid_type": liquid_type.duplicate(),
		"liquid_level": liquid_level.duplicate(),
		"checksum": hash(payload),
	}
