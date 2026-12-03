class_name SurfaceAnomalies extends RefCounted
# Фаза 4 «Покрова»: чистая детерминированная раскладка аномалий по секторам
# 96×96 м. Ни один метод не создаёт узлы и не кэширует данные при чтении —
# seed + координаты сектора всегда дают одну и ту же аномалию, а
# height_delta() можно звать из WorkerThreadPool так же свободно, как и
# SurfaceTerrain.height_at().

enum Kind {
	NONE,
	CRYSTAL_SPIRES,
	ENTITY_CHASM,
	SPORE_CLOUD,
	ROOT_VEINS,
	BONE_ARCHES,
	MAGNETIC_FIELD,
}

const KIND_BY_NAME: Dictionary = {
	"crystal_spires": Kind.CRYSTAL_SPIRES,
	"entity_chasm": Kind.ENTITY_CHASM,
	"spore_cloud": Kind.SPORE_CLOUD,
	"root_veins": Kind.ROOT_VEINS,
	"bone_arches": Kind.BONE_ARCHES,
	"magnetic_field": Kind.MAGNETIC_FIELD,
}

const KIND_LABELS: Dictionary = {
	Kind.CRYSTAL_SPIRES: "Хрустальные шпили",
	Kind.ENTITY_CHASM: "Провал Сущности",
	Kind.SPORE_CLOUD: "Споровое облако",
	Kind.ROOT_VEINS: "Корневища",
	Kind.BONE_ARCHES: "Костяные арки",
	Kind.MAGNETIC_FIELD: "Магнитное поле",
}

const DEFAULT_SECTOR_SIZE: float = 96.0
const DEFAULT_SAFE_RADIUS: float = 120.0


class AnomalyParams extends RefCounted:
	var kind: int = Kind.NONE
	var sector: Vector2i = Vector2i.ZERO
	var center: Vector3 = Vector3.ZERO
	var radius: float = 0.0
	var depth: float = 0.0
	var strength: float = 0.0

	func is_valid() -> bool:
		return kind != Kind.NONE


static func defaults() -> Dictionary:
	return {
		"sector_size": DEFAULT_SECTOR_SIZE,
		"safe_radius": DEFAULT_SAFE_RADIUS,
		"base_chance": 0.18,
		"distance_gain": 0.62,
		"distance_span": 900.0,
		"resonance_gain": 0.07,
		"max_chance": 0.92,
		"chasm_radius_min": 15.0,
		"chasm_radius_max": 30.0,
		"chasm_depth_min": 12.0,
		"chasm_depth_max": 26.0,
		"type_weights": {
			"crystal_spires": 1.1,
			"entity_chasm": 1.0,
			"spore_cloud": 1.2,
			"root_veins": 1.0,
			"bone_arches": 0.8,
			"magnetic_field": 0.9,
		},
	}


static func merged_cfg(cfg: Dictionary) -> Dictionary:
	if cfg is Dictionary and bool(cfg.get("__merged", false)):
		return cfg
	var out: Dictionary = defaults()
	if cfg is Dictionary and not cfg.is_empty():
		for k in cfg.keys():
			out[k] = cfg[k]
	# Метка: повторная «нормализация» не нужна — height_at зовётся десятки
	# тысяч раз на чанк, копирование словаря на каждый узел недопустимо.
	out["__merged"] = true
	# Предвычисленный рулеточный список типов: иначе _pick_kind перебирал бы
	# Dictionary.keys() на каждую аномалию в горячем пути генерации чанка.
	var ids := PackedInt32Array()
	var weights := PackedFloat32Array()
	var total: float = 0.0
	var raw_w: Variant = out.get("type_weights", {})
	if raw_w is Dictionary:
		for key in (raw_w as Dictionary).keys():
			if not KIND_BY_NAME.has(str(key)):
				continue
			var w: float = maxf(float(raw_w[key]), 0.0)
			if w <= 0.0:
				continue
			ids.append(int(KIND_BY_NAME[str(key)]))
			weights.append(w)
			total += w
	out["__kind_ids"] = ids
	out["__kind_weights"] = weights
	out["__kind_total"] = total
	return out


# Детерминированный целочисленный хэш: только арифметика, без RandomNumberGenerator,
# чтобы результат не зависел от порядка вызовов и был одинаков в любом потоке.
static func _hash(a: int, b: int, world_seed: int, salt: int) -> int:
	var h: int = (a * 73856093) ^ (b * 19349663) ^ (world_seed * 83492791) ^ (salt * 2654435761)
	h = (h ^ (h >> 13)) * 1274126177
	h = h ^ (h >> 16)
	return h & 0x7fffffff


static func _rand01(a: int, b: int, world_seed: int, salt: int) -> float:
	return float(_hash(a, b, world_seed, salt) % 1000000) / 1000000.0


static func sector_size(cfg: Dictionary) -> float:
	return maxf(float(merged_cfg(cfg).get("sector_size", DEFAULT_SECTOR_SIZE)), 16.0)


static func sector_of(x: float, z: float, cfg: Dictionary = {}) -> Vector2i:
	var s: float = sector_size(cfg)
	return Vector2i(floori(x / s), floori(z / s))


# Детерминированная аномалия сектора. null — сектор пуст.
static func sample_sector(sector: Vector2i, world_seed: int, resonance: int, cfg: Dictionary = {}) -> AnomalyParams:
	return _sample_with(merged_cfg(cfg), sector, world_seed, resonance)


# Горячий путь height_at: конфиг уже слит с defaults, копирования нет.
static func _sample_with(c: Dictionary, sector: Vector2i, world_seed: int, resonance: int) -> AnomalyParams:
	var chance: float = _chance_for(c, sector, world_seed, resonance)
	if chance < 0.0:
		return null
	if _rand01(sector.x, sector.y, world_seed, 0x0F1E) > chance:
		return null

	var s: float = maxf(float(c.get("sector_size", DEFAULT_SECTOR_SIZE)), 16.0)
	var a := AnomalyParams.new()
	a.sector = sector
	# Центр — внутри сектора с отступом 15% от краёв.
	var ox: float = _rand01(sector.x, sector.y, world_seed, 0x2C31)
	var oz: float = _rand01(sector.x, sector.y, world_seed, 0x3D42)
	a.center = Vector3(
		(float(sector.x) + 0.15 + ox * 0.7) * s,
		0.0,
		(float(sector.y) + 0.15 + oz * 0.7) * s
	)

	a.kind = _pick_kind(ox * 1.37 + oz * 0.61, c)
	a.radius = lerpf(
		float(c.get("chasm_radius_min", 15.0)),
		float(c.get("chasm_radius_max", 30.0)),
		_rand01(sector.x, sector.y, world_seed, 0x4E53)
	)
	a.depth = lerpf(
		float(c.get("chasm_depth_min", 12.0)),
		float(c.get("chasm_depth_max", 26.0)),
		_rand01(sector.x, sector.y, world_seed, 0x5F64)
	)
	a.strength = clampf(chance, 0.15, 1.0)
	return a


# Шанс аномалии в секторе; < 0 — сектор в безопасной зоне базы.
# Ноль выделений памяти: только арифметика и один хэш на джиттер.
static func _chance_for(c: Dictionary, sector: Vector2i, world_seed: int, resonance: int) -> float:
	var s: float = maxf(float(c.get("sector_size", DEFAULT_SECTOR_SIZE)), 16.0)
	var safe_r: float = maxf(float(c.get("safe_radius", DEFAULT_SAFE_RADIUS)), 0.0)
	var sector_center := Vector2((float(sector.x) + 0.5) * s, (float(sector.y) + 0.5) * s)
	var dist: float = sector_center.length()
	if dist < safe_r:
		return -1.0

	var chance: float = float(c.get("base_chance", 0.18))
	chance += clampf(dist / maxf(float(c.get("distance_span", 900.0)), 1.0), 0.0, 1.0) \
		* float(c.get("distance_gain", 0.62))
	chance += float(clampi(resonance, 0, 5)) * float(c.get("resonance_gain", 0.07))
	chance += (_rand01(sector.x, sector.y, world_seed, 0x51A7) - 0.5) * 0.16
	return clampf(chance, 0.0, float(c.get("max_chance", 0.92)))


static func _pick_kind(roll01: float, c: Dictionary) -> int:
	var ids: PackedInt32Array = c.get("__kind_ids", PackedInt32Array())
	var weights: PackedFloat32Array = c.get("__kind_weights", PackedFloat32Array())
	var total: float = float(c.get("__kind_total", 0.0))
	if ids.is_empty() or weights.size() != ids.size() or total <= 0.0:
		return Kind.CRYSTAL_SPIRES
	var t: float = clampf(roll01 - floorf(roll01), 0.0, 0.999999) * total
	var acc: float = 0.0
	for i in range(ids.size()):
		acc += weights[i]
		if t < acc:
			return ids[i]
	return ids[ids.size() - 1]


# Аномалии, чьи сектора пересекают прямоугольник (для спавнера по чанкам).
static func sectors_in_rect(min_x: float, min_z: float, max_x: float, max_z: float, cfg: Dictionary = {}) -> Array[Vector2i]:
	var s: float = sector_size(cfg)
	var sx0: int = floori(min_x / s)
	var sx1: int = floori(max_x / s)
	var sz0: int = floori(min_z / s)
	var sz1: int = floori(max_z / s)
	var out: Array[Vector2i] = []
	for sz in range(sz0, sz1 + 1):
		for sx in range(sx0, sx1 + 1):
			out.append(Vector2i(sx, sz))
	return out


# Чистая добавка к высоте рельефа от аномалий (сейчас — воронка Провала).
# Вызывается из SurfaceTerrain.height_at(), поэтому обязана быть быстрой и
# не зависеть ни от каких узлов сцены.
static func height_delta(x: float, z: float, world_seed: int, resonance: int, cfg: Dictionary = {}) -> float:
	var c: Dictionary = merged_cfg(cfg)
	var s: float = maxf(float(c.get("sector_size", DEFAULT_SECTOR_SIZE)), 16.0)
	var cx: int = floori(x / s)
	var cz: int = floori(z / s)
	var delta: float = 0.0
	# Радиус воронки (≤30 м) меньше сектора (96 м): соседний сектор может
	# зацепить точку только у самой границы. Без этого 9 сэмплов на каждый
	# узел сетки (67×67 на чанк) стоили бы ~0.3 с на чанк.
	var max_r: float = float(c.get("chasm_radius_max", 30.0)) + 0.001
	var fx: float = x - float(cx) * s
	var fz: float = z - float(cz) * s
	var ox0: int = -1 if fx < max_r else 0
	var ox1: int = 1 if fx > s - max_r else 0
	var oz0: int = -1 if fz < max_r else 0
	var oz1: int = 1 if fz > s - max_r else 0
	for oz in range(oz0, oz1 + 1):
		for ox in range(ox0, ox1 + 1):
			delta += _chasm_delta_in_sector(c, Vector2i(cx + ox, cz + oz), world_seed, resonance, x, z)
	return delta


# Просадка от Провала Сущности в одном секторе. Без AnomalyParams.new():
# аллокация объекта на каждый узел сетки стоила бы больше самой математики.
static func _chasm_delta_in_sector(c: Dictionary, sector: Vector2i, world_seed: int,
		resonance: int, x: float, z: float) -> float:
	var chance: float = _chance_for(c, sector, world_seed, resonance)
	if chance <= 0.0:
		return 0.0
	if _rand01(sector.x, sector.y, world_seed, 0x0F1E) > chance:
		return 0.0
	var ox: float = _rand01(sector.x, sector.y, world_seed, 0x2C31)
	var oz: float = _rand01(sector.x, sector.y, world_seed, 0x3D42)
	if _pick_kind(ox * 1.37 + oz * 0.61, c) != Kind.ENTITY_CHASM:
		return 0.0

	var s: float = maxf(float(c.get("sector_size", DEFAULT_SECTOR_SIZE)), 16.0)
	var ax: float = (float(sector.x) + 0.15 + ox * 0.7) * s
	var az: float = (float(sector.y) + 0.15 + oz * 0.7) * s
	var radius: float = lerpf(
		float(c.get("chasm_radius_min", 15.0)),
		float(c.get("chasm_radius_max", 30.0)),
		_rand01(sector.x, sector.y, world_seed, 0x4E53)
	)
	var d: float = Vector2(x - ax, z - az).length()
	if d >= radius:
		return 0.0
	var inner: float = radius * 0.55
	var k: float = 1.0 if d <= inner else 1.0 - smoothstep(inner, radius, d)
	var depth: float = lerpf(
		float(c.get("chasm_depth_min", 12.0)),
		float(c.get("chasm_depth_max", 26.0)),
		_rand01(sector.x, sector.y, world_seed, 0x5F64)
	)
	return -depth * k
