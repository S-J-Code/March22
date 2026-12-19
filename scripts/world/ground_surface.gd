class_name GroundSurface extends RefCounted
# Единый источник правды о покрытии под ногами (и под упавшими предметами).
# Звук шагов/падения и пятна на шейдере пола (cave_floor.gdshader) читают ОДНО И ТО ЖЕ
# поле шума: шейдер берёт ту же маску текстурой (ground_mask_tex), пороги — юниформы,
# которые выставляет WorldManager. Так картинка и звук не расходятся.
#
# Поле покрытия — периодический value-noise (тайл TILE_SIZE метров), чистая математика:
# чанки не генерируются, состояние мира не трогается.

enum SurfaceType {
	STONE,
	DIRT_DUST,
	SLIME,
	WATER,
	LAVA,
}

const TILE_SIZE: float = 128.0        # метров в одном тайле маски (текстура повторяется)
const MASK_RES: int = 128             # текселей в тайле (1 м на тексель)
const CELL_A: float = 4.0             # крупные пятна
const CELL_B: float = 2.0             # мелкая рябь поверх них
const W_A: float = 0.62
const W_B: float = 0.38
const PERIOD_A: int = 32              # TILE_SIZE / CELL_A
const PERIOD_B: int = 64              # TILE_SIZE / CELL_B

# Пороги: чем меньше порог пыли — тем больше грязных пятен
const DUST_THRESHOLD_SHALLOW: float = 0.40   # уровень -1: рыхлой породы больше
const DUST_THRESHOLD_DEEP: float = 0.34
const SLIME_THRESHOLD: float = 0.66          # уровни -2 и -5: споры/слизь
const LIQUID_MIN_LEVEL: float = 0.08         # лужа чуть глубже щиколотки

static var _mask_tex: Texture2D = null


# ─── Поле покрытия ────────────────────────────────────────────

static func _hash(ix: int, iz: int, per: int) -> float:
	var x: int = posmod(ix, per)
	var z: int = posmod(iz, per)
	var h: int = (x * 374761393 + z * 668265263 + 1013904223) & 0xFFFFFFFF
	h = ((h ^ (h >> 13)) * 1274126177) & 0xFFFFFFFF
	h = (h ^ (h >> 16)) & 0x7FFFFFFF
	return float(h) / 2147483647.0


static func _vnoise(x: float, z: float, cell: float, per: int) -> float:
	var fx: float = x / cell
	var fz: float = z / cell
	var ix: int = floori(fx)
	var iz: int = floori(fz)
	var tx: float = fx - float(ix)
	var tz: float = fz - float(iz)
	tx = tx * tx * (3.0 - 2.0 * tx)
	tz = tz * tz * (3.0 - 2.0 * tz)
	var a: float = _hash(ix, iz, per)
	var b: float = _hash(ix + 1, iz, per)
	var c: float = _hash(ix, iz + 1, per)
	var d: float = _hash(ix + 1, iz + 1, per)
	var top: float = a + (b - a) * tx
	var bot: float = c + (d - c) * tx
	return top + (bot - top) * tz


# Значение покрытия в мировых координатах: 0..1 (пыль — низкие, слизь — высокие)
static func surface_noise(x: float, z: float) -> float:
	return W_A * _vnoise(x, z, CELL_A, PERIOD_A) + W_B * _vnoise(x, z, CELL_B, PERIOD_B)


# Сдвиг узора по сиду мира/уровня — узор один, но на каждом уровне свой
static func mask_offset(level_num: int, world_seed: int) -> Vector2:
	var s: int = world_seed + level_num * 7919
	return Vector2(float(posmod(s, 977)) * 0.37, float(posmod(s / 977, 977)) * 0.53)


static func dust_threshold(level_num: int) -> float:
	return DUST_THRESHOLD_SHALLOW if level_num <= 1 else DUST_THRESHOLD_DEEP


static func slime_threshold(_level_num: int) -> float:
	return SLIME_THRESHOLD


static func is_slime_level(level_num: int) -> bool:
	return level_num == 2 or level_num == 5


# ─── Маска для шейдера пола (та же математика, что в surface_noise) ───

static func ensure_mask_texture() -> Texture2D:
	if _mask_tex != null:
		return _mask_tex
	var step: float = TILE_SIZE / float(MASK_RES)
	var img: Image = Image.create(MASK_RES, MASK_RES, false, Image.FORMAT_RF)
	for j in range(MASK_RES):
		for i in range(MASK_RES):
			var v: float = clampf(surface_noise((float(i) + 0.5) * step, (float(j) + 0.5) * step), 0.0, 1.0)
			img.set_pixel(i, j, Color(v, v, v, 1.0))
	_mask_tex = ImageTexture.create_from_image(img)
	return _mask_tex


# ─── Определение покрытия ─────────────────────────────────────

static func level_of(world_manager: Node) -> int:
	if world_manager != null and is_instance_valid(world_manager):
		return int(world_manager.get("current_level")) if world_manager.get("current_level") != null else 1
	return 1


static func seed_of(world_manager: Node) -> int:
	if world_manager != null and is_instance_valid(world_manager):
		var s: Variant = world_manager.get("world_seed")
		if s != null:
			return int(s)
	return 12345


# Жидкости читаем ТОЛЬКО из уже сгенерированных чанков: шаг игрока не должен тянуть генерацию
static func _liquid_at(world_pos: Vector3, world_manager: Node) -> Dictionary:
	if world_manager == null or not is_instance_valid(world_manager):
		return {}
	if world_manager.has_method("peek_liquid_at"):
		return world_manager.call("peek_liquid_at", world_pos)
	if world_manager.has_method("get_liquid_at"):
		return world_manager.call("get_liquid_at", world_pos)
	return {}


static func detect_surface(world_pos: Vector3, world_manager: Node = null) -> SurfaceType:
	var level_num: int = level_of(world_manager)

	# 1. Жидкости в точке (лава/вода) — из уже загруженных чанков
	var liq: Dictionary = _liquid_at(world_pos, world_manager)
	var l_type: int = int(liq.get("type", 0))
	var l_lvl: float = float(liq.get("level", 0.0))
	if l_lvl >= LIQUID_MIN_LEVEL:
		if l_type == ChunkData.LiquidType.LAVA:
			return SurfaceType.LAVA
		if l_type == ChunkData.LiquidType.WATER:
			return SurfaceType.WATER

	# 2. Сухие покрытия — по тому же полю, что рисует шейдер пола
	var off: Vector2 = mask_offset(level_num, seed_of(world_manager))
	var val: float = surface_noise(world_pos.x + off.x, world_pos.z + off.y)

	if is_slime_level(level_num) and val > slime_threshold(level_num):
		return SurfaceType.SLIME
	if val < dust_threshold(level_num):
		return SurfaceType.DIRT_DUST
	return SurfaceType.STONE


# ─── Звуковое соответствие ────────────────────────────────────

static func get_step_sound_id(surface: SurfaceType) -> String:
	match surface:
		SurfaceType.WATER:     return "step_water"
		SurfaceType.LAVA:      return "step_lava"
		SurfaceType.SLIME:     return "step_slime"
		SurfaceType.DIRT_DUST: return "step_dirt"
		_:                     return "step_rock"


static func get_drop_sound_id(surface: SurfaceType) -> String:
	match surface:
		SurfaceType.WATER:     return "drop_water"
		SurfaceType.LAVA:      return "drop_lava"
		SurfaceType.SLIME:     return "drop_slime"
		SurfaceType.DIRT_DUST: return "drop_dirt"
		_:                     return "drop_rock"


# Общий помощник: предмет/гильза/динамит впервые коснулся поверхности.
# Файер при приземлении звенит громче идёт в шум как flare_land, остальное — item_drop.
static func announce_landing(node: Node3D, world_manager: Node) -> void:
	if node == null or not is_instance_valid(node):
		return
	var mine := world_manager as WorldManager
	if mine != null:
		mine.emit_water_impact(node.global_position, 1.0)
	if SoundManager.instance == null:
		return
	var surf: SurfaceType = detect_surface(node.global_position, world_manager)
	var drop_sound_id: String = get_drop_sound_id(surf)
	SoundManager.instance.play_3d(drop_sound_id, node.global_position, -5.0, 0.10, 120, true)
	if Net.mode == Net.MODE_HOST and "net_id" in node and int(node.get("net_id")) > 0:
		Net.broadcast_sound_event(node.global_position, drop_sound_id)
	var is_flare: bool = node is FlareEntity
	if is_flare and SoundManager.instance.has_sound("flare_land"):
		SoundManager.instance.play_3d("flare_land", node.global_position, -4.0, 0.10, 120, true)
		if Net.mode == Net.MODE_HOST and int(node.get("net_id")) > 0:
			Net.broadcast_sound_event(node.global_position, "flare_land")
	NoiseBus.emit_surface_noise(
		node.global_position,
		"flare_land" if is_flare else "item_drop",
		int(surf),
		0,
		node
	)
