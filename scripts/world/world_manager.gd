class_name WorldManager extends Node3D
# Управление бесконечным миром: загрузка/выгрузка чанков,
# процедурная генерация, кисть копания/шлака, симуляция воды и лавы.

@export var world_seed: int = 12345
@export var current_level: int = 1
@export var active_radius: int = 2
@export var wall_material: ShaderMaterial
@export var liquid_material: ShaderMaterial

var biome: BiomeConfig = null        # профиль текущего уровня (см. set_level_and_seed)

var chunk_data_map: Dictionary = {}
var active_chunks: Dictionary = {}

var _cave_noise: FastNoiseLite
var _ore_noise: FastNoiseLite
var _hard_noise: FastNoiseLite
var _bedrock_noise: FastNoiseLite
var _water_noise: FastNoiseLite
var _lava_noise: FastNoiseLite

var _floor_mat: ShaderMaterial = null  # материал пола для биомной покраски
var _floor_mesh_node: MeshInstance3D = null  # визуал пола: едет за игроком (шлейф в шейдере привязан к world_pos)

# Дельты уровня из сейва: применяются лениво, в момент генерации чанка
var _level_deltas: Array = []
var _deltas_by_chunk: Dictionary = {}   # Vector2i -> Array[Dictionary]

var _rebuild_list: Array[Vector2i] = []
const _MAX_REBUILD_PER_FRAME: int = 3

# ─── Порода и руда ────────────────────────────────────────────
# Порог появления руды по кольцам (ближнее / среднее / дальнее).
const ORE_THRESHOLD_BY_RING: Array[float] = [0.64, 0.56, 0.49]
# На первом уровне руды меньше, а породы больше (порог руды выше).
const ORE_THRESHOLD_L1_BONUS: float = 0.04
# «Простая порода» (не руда) разрабатывается дезинтегратором в 2 раза медленнее.
const PLAIN_ROCK_HARDNESS_MULT: float = 2.0

# ─── Симуляция жидкостей ──────────────────────────────────────
var _active_liquids: Dictionary = {} # Vector2i(gx, gz) -> true
var _liquid_tick_accum: float = 0.0
var _liquid_tick_count: int = 0
const LIQUID_TICK_INTERVAL: float = 0.12
const MAX_LIQUID_CELLS_PER_TICK: int = 420

# ─── Враги ────────────────────────────────────────────────────
const ENEMY_CHUNK_CHANCE: float = 0.35   # шанс, что в чанке вообще есть враги
const ENEMY_MAX_PER_CHUNK: int = 3
const ENEMY_SAFE_RADIUS: float = 24.0    # вокруг лифта/старта врагов нет
var _chunk_enemies: Dictionary = {}      # Vector2i -> Array[EnemyBase]
var _dead_spawns: Dictionary = {}        # "cx_cz_i" -> true (убитые не респавнятся)
var _corpse_records: Dictionary = {}     # spawn_key -> запись трупа (для чанков, которые выгрузили)
# Vector2i(чанк) -> Dictionary(индекс клетки -> true): где игрок копал/ставил шлак.
# В такие клетки монстры не спавнятся: иначе после перезахода враги "оживали"
# в только что прорытых тоннелях (клетка была камнем -> стала пустой).
var _delta_cells: Dictionary = {}

const MAX_ACTIVE_FLARES: int = 6
const MAX_SPENT_FLARES: int = 100
# Копание/шлак реально изменили породу (для записи дельт в сейв).
# record_delta=false у внутренних вызовов (воспроизведение сейва) сигнал не даёт.
signal terrain_modified(pos: Vector3, radius: float, strength: float, mat_id: int)
signal enemy_killed(enemy_id: String, xp_reward: int)

var active_flares: Array = []      # горящие (бюджет источников света)
var _spent_flares: Array = []      # погасшие гильзы-маркеры на полу


func _ready() -> void:
	_configure_noise()

	if not wall_material:
		wall_material = ShaderMaterial.new()
		wall_material.shader = preload("res://shaders/cave_wall.gdshader")

	if not liquid_material:
		liquid_material = ShaderMaterial.new()
		liquid_material.shader = preload("res://shaders/liquid.gdshader")
	var fog := FogVisibility.new()
	fog.name = "FogVisibility"
	fog.world_manager = self
	add_child(fog)


func set_level_and_seed(lvl: int, seed_val: int) -> void:
	current_level = clampi(lvl, 1, 5)
	world_seed = seed_val
	_configure_noise()
	_apply_floor_biome_colors()


func set_floor_material(mat: ShaderMaterial) -> void:
	_floor_mat = mat
	_apply_floor_biome_colors()


# Пол подземного уровня бесконечен (WorldBoundaryShape3D), а его визуал — плоскость
# 120x120 м, которая следует за игроком. Узор в шейдере считается от world_pos.xz,
# поэтому при сдвиге меша он не «плывёт».
func set_floor_node(node: MeshInstance3D) -> void:
	_floor_mesh_node = node


func get_floor_node() -> MeshInstance3D:
	return _floor_mesh_node


func update_floor_follow(pos: Vector3) -> void:
	if _floor_mesh_node != null and is_instance_valid(_floor_mesh_node):
		_floor_mesh_node.global_position = Vector3(pos.x, 0.0, pos.z)


func _apply_floor_biome_colors() -> void:
	if _floor_mat == null or biome == null:
		return
	_floor_mat.set_shader_parameter("color_primary", biome.floor_primary)
	_floor_mat.set_shader_parameter("color_secondary", biome.floor_secondary)
	_floor_mat.set_shader_parameter("color_accent", biome.floor_accent)
	# Уровень нужен шейдеру пола для биомных микро-вкраплений
	# (2 — био-споры, 3/5 — тлеющие трещины, 4 — кристальная пыль).
	_floor_mat.set_shader_parameter("biome_level", current_level)
	# Маска покрытия: шейдер читает ТУ ЖЕ текстуру и ТЕ ЖЕ пороги, что и GroundSurface,
	# поэтому пятна грязи/слизи на полу совпадают со звуком шагов и падения предметов.
	_floor_mat.set_shader_parameter("ground_mask_tex", GroundSurface.ensure_mask_texture())
	_floor_mat.set_shader_parameter("ground_mask_tile", GroundSurface.TILE_SIZE)
	_floor_mat.set_shader_parameter("ground_mask_offset", GroundSurface.mask_offset(current_level, world_seed))
	_floor_mat.set_shader_parameter("ground_dust_threshold", GroundSurface.dust_threshold(current_level))
	_floor_mat.set_shader_parameter("ground_slime_threshold", GroundSurface.slime_threshold(current_level))
	_floor_mat.set_shader_parameter("ground_slime_on", 1.0 if GroundSurface.is_slime_level(current_level) else 0.0)


func _configure_noise() -> void:
	biome = BiomeConfig.for_level(current_level)

	_cave_noise = FastNoiseLite.new()
	_cave_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_cave_noise.seed = world_seed
	_cave_noise.frequency = 0.055
	_cave_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	_cave_noise.fractal_octaves = 3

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
	_ore_noise.frequency = 0.13
	_ore_noise.fractal_type = FastNoiseLite.FRACTAL_NONE
	_ore_noise.fractal_octaves = 2

	_water_noise = FastNoiseLite.new()
	_water_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_water_noise.seed = world_seed + 4049
	_water_noise.frequency = 0.048
	_water_noise.fractal_octaves = 2

	_lava_noise = FastNoiseLite.new()
	_lava_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_lava_noise.seed = world_seed + 5059
	_lava_noise.frequency = 0.044
	_lava_noise.fractal_octaves = 2


func _process(delta: float) -> void:
	# 1. Тик симуляции жидкостей
	_liquid_tick_accum += delta
	if _liquid_tick_accum >= LIQUID_TICK_INTERVAL:
		_liquid_tick_accum = 0.0
		_step_liquids()

	# 2. Пересборка грязных чанков (стены и отдельно жидкости)
	_rebuild_list.clear()
	for coord: Vector2i in active_chunks:
		var data: ChunkData = chunk_data_map.get(coord) as ChunkData
		if data and data.is_dirty:
			_rebuild_list.append(coord)

	var rebuilt: int = 0
	for coord: Vector2i in _rebuild_list:
		if rebuilt >= _MAX_REBUILD_PER_FRAME:
			break
		var node: ChunkNode = active_chunks.get(coord) as ChunkNode
		var data: ChunkData = chunk_data_map.get(coord) as ChunkData
		if node and data:
			node.rebuild(data, _cave_noise, wall_material, liquid_material, biome)
			data.is_dirty = false
			data.is_liquid_dirty = false
			rebuilt += 1

	var liq_rebuilt: int = 0
	for coord: Vector2i in active_chunks:
		if liq_rebuilt >= 5:
			break
		var data: ChunkData = chunk_data_map.get(coord) as ChunkData
		if data and data.is_liquid_dirty:
			var node: ChunkNode = active_chunks.get(coord) as ChunkNode
			if node:
				node.rebuild_liquid(data, liquid_material)
				data.is_liquid_dirty = false
				liq_rebuilt += 1


func update_chunks_around(positions) -> void:
	if not positions.is_empty():
		update_floor_follow(positions[0] as Vector3)

	var needed: Dictionary = {}
	for pos: Vector3 in positions:
		var cx: int = floori(pos.x / float(ChunkData.CHUNK_SIZE))
		var cz: int = floori(pos.z / float(ChunkData.CHUNK_SIZE))
		for dz in range(-active_radius, active_radius + 1):
			for dx in range(-active_radius, active_radius + 1):
				needed[Vector2i(cx + dx, cz + dz)] = true

	for key: Vector2i in active_chunks.keys():
		if not needed.has(key):
			_unload_chunk(key)

	for key: Vector2i in needed:
		if not active_chunks.has(key):
			_load_chunk(key)


func _load_chunk(coord: Vector2i) -> void:
	var data: ChunkData = _get_or_create_data(coord)

	var node := ChunkNode.new()
	node.name = "Chunk_%d_%d" % [coord.x, coord.y]
	node.position = Vector3(
		coord.x * ChunkData.CHUNK_SIZE,
		0.0,
		coord.y * ChunkData.CHUNK_SIZE
	)
	node.rebuild(data, _cave_noise, wall_material, liquid_material, biome)
	data.is_dirty = false
	data.is_liquid_dirty = false
	add_child(node)
	active_chunks[coord] = node
	_spawn_chunk_enemies(coord)   # <-- новое


func _unload_chunk(coord: Vector2i) -> void:
	_despawn_chunk_enemies(coord)
	var node: ChunkNode = active_chunks.get(coord)
	if node:
		node.queue_free()
		active_chunks.erase(coord)


func _generate_chunk_data(coord: Vector2i) -> ChunkData:
	var data := ChunkData.new(coord)
	var ox: int = coord.x * ChunkData.CHUNK_SIZE
	var oz: int = coord.y * ChunkData.CHUNK_SIZE

	for gz in range(ChunkData.GRID_SIZE):
		for gx in range(ChunkData.GRID_SIZE):
			var wx: float = float(ox + gx)
			var wz: float = float(oz + gz)
			var dist_from_lift: float = Vector2(wx, wz).length()

			# 1. Безопасная площадка вокруг бур-лифта (радиус 5.5 м)
			if dist_from_lift < 5.5:
				data.set_density(gx, gz, 0)
				data.set_material(gx, gz, ChunkData.MaterialType.EMPTY)
				continue

			var ring: int = BiomeConfig.get_ring_index(wx, wz)

			# 2. Плотность породы (в дальних кольцах пещеры чуть теснее)
			var n_cave: float = _cave_noise.get_noise_2d(wx, wz)
			var ring_density_shift: float = [0.0, 0.04, 0.08][ring]
			var raw_dens: float = clampf((n_cave + 0.18 + ring_density_shift) * 255.0, 0.0, 255.0)
			# Плавный переход от стартовой комнаты к породе
			if dist_from_lift < 8.5:
				var t: float = clampf((dist_from_lift - 5.5) / 3.0, 0.0, 1.0)
				raw_dens *= t
			var dens: int = int(raw_dens)
			data.set_density(gx, gz, dens)

			# 3. Материал породы и руды (только если клетка твёрдая)
			if dens >= ChunkData.ISO_LEVEL:
				data.set_material(gx, gz, _pick_rock_or_ore(wx, wz, ring))
			else:
				data.set_material(gx, gz, ChunkData.MaterialType.EMPTY)

			# 4. Жидкости: карманы могут быть как в пустотах, так и заперты в породе
			if dist_from_lift > 12.0:
				_apply_liquid_generation(data, gx, gz, wx, wz, ring, dens)

	data.is_dirty = true
	data.is_liquid_dirty = true
	return data


# Детерминированный равномерный ролл типа руды: блок 4x4 м -> [0.0 .. 1.0).
# Один блок = одна жила одного типа (патч), распределение равномерное, поэтому
# достижимы все полосы, включая редкие (Аурит, следующий тир, Сингулит).
static func _ore_roll(wx: float, wz: float) -> float:
	var bx: int = floori(wx / 4.0)
	var bz: int = floori(wz / 4.0)
	var h: int = bx * 73856093 ^ bz * 19349663
	h = (h ^ (h >> 13)) * 1274126177
	h = absi(h ^ (h >> 16))
	return float(h % 1000000) / 1000000.0


# Выбор материала твёрдой клетки: тировая руда уровня по кольцам + обычная/твёрдая порода.
func _pick_rock_or_ore(wx: float, wz: float, ring: int) -> int:
	# Глухая порода — не копается ничем
	if _bedrock_noise.get_noise_2d(wx, wz) > 0.78:
		return ChunkData.MaterialType.BEDROCK

	# Порог появления руды снижается в дальних кольцах (жилы крупнее и богаче).
	# На первом уровне порог выше: породы больше, руды меньше.
	var ore_threshold: float = ORE_THRESHOLD_BY_RING[ring]
	if current_level == 1:
		ore_threshold += ORE_THRESHOLD_L1_BONUS
	var n_ore: float = _ore_noise.get_noise_2d(wx, wz)

	if n_ore > ore_threshold:
		# Тип жилы: детерминированный равномерный ролл по блокам 4 м.
		# (Симплекс-шум не добивает до краёв диапазона, поэтому редкие полосы —
		#  Аурит / руда следующего тира / Сингулит — по нему не появлялись вовсе.)
		var kind_val: float = _ore_roll(wx, wz)

		# Дальнее кольцо: вкрапления руды СЛЕДУЮЩЕГО тира и Сингулита
		if ring == 2:
			if biome.allow_singulit and kind_val > 0.955:
				return ChunkData.MaterialType.ORE_SINGULIT
			if kind_val > 0.78:
				return biome.next_tier_ore

		if ring == 0:
			# Ближнее кольцо: в основном Люмит, Вязник и немного тировой руды
			if kind_val < 0.42:
				return ChunkData.MaterialType.ORE_LUMIT
			elif kind_val < 0.74:
				return ChunkData.MaterialType.ORE_VYAZNIK
			elif kind_val < 0.92:
				return biome.tier_ore
			else:
				return ChunkData.MaterialType.ORE_AURIT
		else:
			# Среднее и дальнее кольцо: больше тировой руды и Аурита
			if kind_val < 0.24:
				return ChunkData.MaterialType.ORE_LUMIT
			elif kind_val < 0.44:
				return ChunkData.MaterialType.ORE_VYAZNIK
			elif kind_val < 0.62:
				return ChunkData.MaterialType.ORE_AURIT
			else:
				return biome.tier_ore

	# Обычная или твёрдая порода (твёрдой больше с глубиной и в дальних кольцах)
	var hard_thresh: float = 0.32 - biome.hard_rock_bias - float(ring) * 0.12
	if _hard_noise.get_noise_2d(wx, wz) > hard_thresh:
		return ChunkData.MaterialType.HARD_ROCK
	return ChunkData.MaterialType.ROCK


# Вода/лава: порог из профиля биома, сдвигается кольцом (в дальнем кольце карманов больше).
func _apply_liquid_generation(data: ChunkData, gx: int, gz: int, wx: float, wz: float, ring: int, dens: int) -> void:
	var ring_bonus: float = [-0.07, 0.0, 0.06][ring]

	# Лава — только начиная с 3-го уровня (biome.lava_threshold < 1.0)
	if current_level >= 3 and biome.lava_threshold < 1.0:
		var n_lava: float = _lava_noise.get_noise_2d(wx, wz)
		if n_lava > (biome.lava_threshold - ring_bonus):
			if dens < ChunkData.ISO_LEVEL:
				var lvl: int = int(clampf((n_lava - (biome.lava_threshold - ring_bonus)) * 900.0, 90.0, 235.0))
				data.set_liquid(gx, gz, ChunkData.LiquidType.LAVA, lvl)
			return

	# Вода — на -1 очень редко, на -2 чаще, на -3 ещё чаще
	var n_water: float = _water_noise.get_noise_2d(wx, wz)
	if n_water > (biome.water_threshold - ring_bonus):
		if dens < ChunkData.ISO_LEVEL:
			var lvl: int = int(clampf((n_water - (biome.water_threshold - ring_bonus)) * 850.0, 85.0, 230.0))
			data.set_liquid(gx, gz, ChunkData.LiquidType.WATER, lvl)


# ─── Глобальный доступ к узлам ────────────────────────────────
func _get_global_density(gx: int, gz: int) -> int:
	var cx: int = int(floor(float(gx) / float(ChunkData.CHUNK_SIZE)))
	var cz: int = int(floor(float(gz) / float(ChunkData.CHUNK_SIZE)))
	var lx: int = gx - cx * ChunkData.CHUNK_SIZE
	var lz: int = gz - cz * ChunkData.CHUNK_SIZE
	if lx < 0 or lx >= ChunkData.GRID_SIZE or lz < 0 or lz >= ChunkData.GRID_SIZE:
		return 0
	var data := _get_or_create_data(Vector2i(cx, cz))
	return data.density[data.get_index(lx, lz)]


func _set_global_density(gx: int, gz: int, val: int, mat: int = -1) -> void:
	var cx: int = int(floor(float(gx) / float(ChunkData.CHUNK_SIZE)))
	var cz: int = int(floor(float(gz) / float(ChunkData.CHUNK_SIZE)))
	var lx: int = gx - cx * ChunkData.CHUNK_SIZE
	var lz: int = gz - cz * ChunkData.CHUNK_SIZE
	if lx < 0 or lx >= ChunkData.GRID_SIZE or lz < 0 or lz >= ChunkData.GRID_SIZE:
		return
	var coord := Vector2i(cx, cz)
	var data := _get_or_create_data(coord)
	var idx := data.get_index(lx, lz)
	if mat != -1:
		data.material_id[idx] = mat
	if data.density[idx] == val and mat == -1:
		return
	data.density[idx] = val
	data.is_dirty = true
	_sync_node_to_neighbors(coord, lx, lz, val, data)


func _get_global_liquid(gx: int, gz: int) -> Vector2i:
	var cx: int = int(floor(float(gx) / float(ChunkData.CHUNK_SIZE)))
	var cz: int = int(floor(float(gz) / float(ChunkData.CHUNK_SIZE)))
	var lx: int = gx - cx * ChunkData.CHUNK_SIZE
	var lz: int = gz - cz * ChunkData.CHUNK_SIZE
	if lx < 0 or lx >= ChunkData.GRID_SIZE or lz < 0 or lz >= ChunkData.GRID_SIZE:
		return Vector2i.ZERO
	var data := _get_or_create_data(Vector2i(cx, cz))
	var idx := data.get_index(lx, lz)
	return Vector2i(data.liquid_type[idx], data.liquid_level[idx])


func _set_global_liquid(gx: int, gz: int, l_type: int, level: int) -> void:
	var cx: int = int(floor(float(gx) / float(ChunkData.CHUNK_SIZE)))
	var cz: int = int(floor(float(gz) / float(ChunkData.CHUNK_SIZE)))
	var lx: int = gx - cx * ChunkData.CHUNK_SIZE
	var lz: int = gz - cz * ChunkData.CHUNK_SIZE
	if lx < 0 or lx >= ChunkData.GRID_SIZE or lz < 0 or lz >= ChunkData.GRID_SIZE:
		return
	var coord := Vector2i(cx, cz)
	var data := _get_or_create_data(coord)
	var clamped_lvl: int = clampi(level, 0, 255)
	var final_type: int = l_type if clamped_lvl > 0 else ChunkData.LiquidType.NONE
	var idx: int = data.get_index(lx, lz)
	if data.liquid_type[idx] == final_type and data.liquid_level[idx] == clamped_lvl:
		return
	data.liquid_type[idx] = final_type
	data.liquid_level[idx] = clamped_lvl
	data.is_liquid_dirty = true
	_sync_liquid_to_neighbors(coord, lx, lz, final_type, clamped_lvl)


# Жидкость только из УЖЕ сгенерированных чанков: шаг игрока/падение предмета
# не должны тянуть генерацию чанков на краю загруженного окна.
func peek_liquid_at(world_pos: Vector3) -> Dictionary:
	var gx: int = roundi(world_pos.x)
	var gz: int = roundi(world_pos.z)
	var cx: int = floori(float(gx) / float(ChunkData.CHUNK_SIZE))
	var cz: int = floori(float(gz) / float(ChunkData.CHUNK_SIZE))
	var data: ChunkData = chunk_data_map.get(Vector2i(cx, cz)) as ChunkData
	if data == null:
		return {"type": 0, "level": 0.0}
	var lx: int = gx - cx * ChunkData.CHUNK_SIZE
	var lz: int = gz - cz * ChunkData.CHUNK_SIZE
	if lx < 0 or lx >= ChunkData.GRID_SIZE or lz < 0 or lz >= ChunkData.GRID_SIZE:
		return {"type": 0, "level": 0.0}
	var idx: int = data.get_index(lx, lz)
	return {
		"type": int(data.liquid_type[idx]),
		"level": float(data.liquid_level[idx]) / 255.0,
	}


func get_liquid_at(world_pos: Vector3) -> Dictionary:
	var gx: int = roundi(world_pos.x)
	var gz: int = roundi(world_pos.z)
	var liq: Vector2i = _get_global_liquid(gx, gz)
	return {
		"type": liq.x,
		"level": float(liq.y) / 255.0,
	}


# ─── Клеточный автомат жидкостей ──────────────────────────────
func _wake_liquid_area(gx: int, gz: int, radius: int = 2) -> void:
	for dz in range(-radius, radius + 1):
		for dx in range(-radius, radius + 1):
			var nx: int = gx + dx
			var nz: int = gz + dz
			if _get_global_liquid(nx, nz).y > 0:
				_active_liquids[Vector2i(nx, nz)] = true


func _step_liquids() -> void:
	if _active_liquids.is_empty():
		return

	_liquid_tick_count += 1
	var keys: Array = _active_liquids.keys()
	var processed: int = 0
	var to_remove: Array[Vector2i] = []
	var to_wake: Array[Vector2i] = []

	const DIRS: Array[Vector2i] = [
		Vector2i(1, 0), Vector2i(-1, 0),
		Vector2i(0, 1), Vector2i(0, -1),
	]

	for cell: Vector2i in keys:
		if processed >= MAX_LIQUID_CELLS_PER_TICK:
			break
		processed += 1

		# Не симулируем далеко за пределами активных чанков
		var cc := Vector2i(
			int(floor(float(cell.x) / float(ChunkData.CHUNK_SIZE))),
			int(floor(float(cell.y) / float(ChunkData.CHUNK_SIZE)))
		)
		if not active_chunks.has(cc):
			to_remove.append(cell)
			continue

		if _get_global_density(cell.x, cell.y) >= ChunkData.ISO_LEVEL:
			_set_global_liquid(cell.x, cell.y, ChunkData.LiquidType.NONE, 0)
			to_remove.append(cell)
			continue

		var liq: Vector2i = _get_global_liquid(cell.x, cell.y)
		var l_type: int = liq.x
		var l_lvl: int = liq.y

		if l_type == ChunkData.LiquidType.NONE or l_lvl < 8:
			to_remove.append(cell)
			continue

		# Лава вязкая — течёт в 2 раза реже воды
		if l_type == ChunkData.LiquidType.LAVA and (_liquid_tick_count % 2) != 0:
			continue

		var min_flow_lvl: int = 10 if l_type == ChunkData.LiquidType.WATER else 22
		if l_lvl <= min_flow_lvl:
			to_remove.append(cell)
			continue

		var flow_rate: float = 0.28 if l_type == ChunkData.LiquidType.WATER else 0.16
		var moved_any: bool = false

		for d: Vector2i in DIRS:
			var nx: int = cell.x + d.x
			var nz: int = cell.y + d.y

			if _get_global_density(nx, nz) >= ChunkData.ISO_LEVEL:
				continue

			var n_liq: Vector2i = _get_global_liquid(nx, nz)
			var n_type: int = n_liq.x
			var n_lvl: int = n_liq.y

			# Реакция: Вода + Лава -> Базальт
			if n_type != ChunkData.LiquidType.NONE and n_type != l_type and n_lvl >= 12:
				_set_global_liquid(cell.x, cell.y, ChunkData.LiquidType.NONE, 0)
				_set_global_liquid(nx, nz, ChunkData.LiquidType.NONE, 0)
				_set_global_density(nx, nz, 190, ChunkData.MaterialType.BASALT)
				moved_any = true
				break

			if n_lvl + 3 < l_lvl:
				var diff: int = l_lvl - n_lvl
				var transfer: int = maxi(1, int(float(diff) * flow_rate))
				transfer = mini(transfer, l_lvl - min_flow_lvl)
				if transfer > 0:
					l_lvl -= transfer
					_set_global_liquid(nx, nz, l_type, n_lvl + transfer)
					to_wake.append(Vector2i(nx, nz))
					moved_any = true

		if moved_any:
			_set_global_liquid(cell.x, cell.y, l_type, l_lvl)
			if l_lvl > min_flow_lvl:
				to_wake.append(cell)
		else:
			to_remove.append(cell)

	for r: Vector2i in to_remove:
		_active_liquids.erase(r)
	for w: Vector2i in to_wake:
		_active_liquids[w] = true


# ─── Очистка игл и кисть копания/шлака ────────────────────────
func _cleanup_needles(
	min_gx: int, max_gx: int,
	min_gz: int, max_gz: int,
	can_dig_rock: bool,
	can_dig_ore: bool,
	ore_collected: Dictionary
) -> int:
	var extra_rock: int = 0
	for _pass in range(2):
		for gx in range(min_gx, max_gx + 1):
			for gz in range(min_gz, max_gz + 1):
				var d: int = _get_global_density(gx, gz)
				if d < ChunkData.ISO_LEVEL:
					continue
				var cx: int = int(floor(float(gx) / float(ChunkData.CHUNK_SIZE)))
				var cz: int = int(floor(float(gz) / float(ChunkData.CHUNK_SIZE)))
				var lx: int = gx - cx * ChunkData.CHUNK_SIZE
				var lz: int = gz - cz * ChunkData.CHUNK_SIZE
				if lx < 0 or lx >= ChunkData.GRID_SIZE or lz < 0 or lz >= ChunkData.GRID_SIZE:
					continue
				var data := _get_or_create_data(Vector2i(cx, cz))
				var mat: int = data.material_id[data.get_index(lx, lz)]
				if mat == ChunkData.MaterialType.BEDROCK:
					continue

				var is_ore: bool = _is_ore_material(mat)
				if is_ore and not can_dig_ore:
					continue
				if not is_ore and not can_dig_rock:
					continue

				var n: int = 0
				if _get_global_density(gx + 1, gz) >= ChunkData.ISO_LEVEL: n += 1
				if _get_global_density(gx - 1, gz) >= ChunkData.ISO_LEVEL: n += 1
				if _get_global_density(gx, gz + 1) >= ChunkData.ISO_LEVEL: n += 1
				if _get_global_density(gx, gz - 1) >= ChunkData.ISO_LEVEL: n += 1

				if n == 0 or (n == 1 and d < 185):
					_set_global_density(gx, gz, 0)
					_wake_liquid_area(gx, gz, 2)
					if is_ore:
						ore_collected[mat] = ore_collected.get(mat, 0) + d
					else:
						extra_rock += d
	return extra_rock


func apply_brush(
	world_pos: Vector3,
	radius: float,
	delta_strength: float,
	mode_material: int = -1,
	can_dig_rock: bool = true,
	can_dig_ore: bool = true,
	record_delta: bool = true,
	rock_hardness_mult: float = PLAIN_ROCK_HARDNESS_MULT
) -> Dictionary:
	var r: int = ceili(radius)
	var cx: float = world_pos.x
	var cz: float = world_pos.z
	var cs: float = ChunkData.CHUNK_SIZE

	var min_gx: int = floori(cx - r)
	var max_gx: int = ceili(cx + r)
	var min_gz: int = floori(cz - r)
	var max_gz: int = ceili(cz + r)

	var rock_removed: int = 0
	var ore_collected: Dictionary = {}
	var blocked_rock: bool = false
	var blocked_ore: bool = false
	var changed_any: bool = false

	for gx in range(min_gx, max_gx + 1):
		for gz in range(min_gz, max_gz + 1):
			var dist: float = Vector2(cx - gx, cz - gz).length()
			if dist > radius:
				continue
			var core: float = radius * 0.6
			var falloff: float = 1.0 if dist <= core else 1.0 - (dist - core) / maxf(radius - core, 0.001)

			var chunk_x: int = int(floor(float(gx) / cs))
			var chunk_z: int = int(floor(float(gz) / cs))
			var local_x: int = gx - chunk_x * ChunkData.CHUNK_SIZE
			var local_z: int = gz - chunk_z * ChunkData.CHUNK_SIZE

			if local_x < 0 or local_x >= ChunkData.GRID_SIZE or \
			   local_z < 0 or local_z >= ChunkData.GRID_SIZE:
				continue

			var coord := Vector2i(chunk_x, chunk_z)
			var data: ChunkData = _get_or_create_data(coord)
			var idx: int = data.get_index(local_x, local_z)

			var current_density: int = data.density[idx]
			var current_mat: int = data.material_id[idx]
			var new_density: int = current_density

			if delta_strength < 0.0:
				if current_density <= 0:
					continue
				if current_mat == ChunkData.MaterialType.BEDROCK:
					continue

				var is_ore: bool = _is_ore_material(current_mat)
				if is_ore and not can_dig_ore:
					blocked_ore = true
					continue
				if not is_ore and not can_dig_rock:
					blocked_rock = true
					continue

				var hardness: float = _hardness(current_mat)
				if not is_ore:
					hardness *= rock_hardness_mult   # простая порода копается медленнее руды
				var change: float = absf(delta_strength) * falloff / hardness
				var whole: int = int(floorf(change))
				var step: int = whole + (1 if randf() < (change - float(whole)) else 0)
				if step <= 0:
					continue

				new_density = clampi(current_density - step, 0, 255)
				if new_density == current_density:
					continue

				var removed_amount: int = current_density - new_density
				if is_ore:
					ore_collected[current_mat] = ore_collected.get(current_mat, 0) + removed_amount
				else:
					rock_removed += removed_amount
			else:
				var change: float = delta_strength * falloff
				var whole: int = int(floorf(change))
				var step: int = whole + (1 if randf() < (change - float(whole)) else 0)
				if step <= 0:
					continue
				new_density = clampi(current_density + step, 0, 255)
				if new_density == current_density:
					continue

			data.density[idx] = new_density
			data.is_dirty = true
			changed_any = true

			if delta_strength > 0.0:
				data.material_id[idx] = ChunkData.MaterialType.SLAG if mode_material == -1 else mode_material
				# Шлак вытесняет жидкость и строит плотину
				if new_density >= ChunkData.ISO_LEVEL:
					_set_global_liquid(gx, gz, ChunkData.LiquidType.NONE, 0)
			elif current_density >= ChunkData.ISO_LEVEL and new_density < ChunkData.ISO_LEVEL:
				# Пробили стену — будим возможный карман с водой/лавой рядом
				_wake_liquid_area(gx, gz, 2)

			_sync_node_to_neighbors(coord, local_x, local_z, new_density, data)

	if delta_strength < 0.0:
		rock_removed += _cleanup_needles(
			min_gx - 2, max_gx + 2,
			min_gz - 2, max_gz + 2,
			can_dig_rock,
			can_dig_ore,
			ore_collected
		)
		if rock_removed > 0 or not ore_collected.is_empty():
			changed_any = true

	if record_delta and changed_any:
		_mark_delta_cells(world_pos, radius)
		terrain_modified.emit(world_pos, radius, delta_strength, mode_material)

	return {
		"rock_removed": rock_removed,
		"ore_collected": ore_collected,
		"blocked_rock": blocked_rock,
		"blocked_ore": blocked_ore,
	}


static func _hardness(mat: int) -> float:
	match mat:
		ChunkData.MaterialType.SLAG:       return 0.7
		ChunkData.MaterialType.ROCK:       return 1.0
		ChunkData.MaterialType.BASALT:     return 1.8
		ChunkData.MaterialType.HARD_ROCK:  return 2.4
		ChunkData.MaterialType.ORE_VYAZNIK: return 2.6
		ChunkData.MaterialType.ORE_KORIT:  return 3.2
		ChunkData.MaterialType.ORE_LUMIT:  return 3.5
		ChunkData.MaterialType.ORE_VALF:   return 3.8
		ChunkData.MaterialType.ORE_AURIT:  return 4.0
		ChunkData.MaterialType.ORE_PIROKLAST: return 4.6
		ChunkData.MaterialType.ORE_KRIOLIT:   return 5.2
		ChunkData.MaterialType.ORE_NEKRIT:    return 6.0
		ChunkData.MaterialType.ORE_SINGULIT:  return 8.0
		ChunkData.MaterialType.BEDROCK:    return 999.0
		_:
			if ChunkData.is_ore(mat):
				return 3.5
			return 1.0


static func _is_ore_material(mat: int) -> bool:
	return ChunkData.is_ore(mat)


func _sync_node_to_neighbors(coord: Vector2i, lx: int, lz: int, density_val: int, src_data: ChunkData) -> void:
	var offsets: Array[Vector2i] = _border_offsets(lx, lz)
	for offset: Vector2i in offsets:
		var nbr_coord: Vector2i = coord + offset
		var nbr_data: ChunkData = _get_or_create_data(nbr_coord)
		var nbr_pos: Vector2i = _remap_border(lx, lz, offset)
		var nbr_idx: int = nbr_data.get_index(nbr_pos.x, nbr_pos.y)
		nbr_data.density[nbr_idx] = density_val
		nbr_data.material_id[nbr_idx] = src_data.material_id[src_data.get_index(lx, lz)]
		nbr_data.is_dirty = true


func _sync_liquid_to_neighbors(coord: Vector2i, lx: int, lz: int, l_type: int, l_lvl: int) -> void:
	var offsets: Array[Vector2i] = _border_offsets(lx, lz)
	for offset: Vector2i in offsets:
		var nbr_coord: Vector2i = coord + offset
		var nbr_data: ChunkData = _get_or_create_data(nbr_coord)
		var nbr_pos: Vector2i = _remap_border(lx, lz, offset)
		var nbr_idx: int = nbr_data.get_index(nbr_pos.x, nbr_pos.y)
		nbr_data.liquid_type[nbr_idx] = l_type
		nbr_data.liquid_level[nbr_idx] = l_lvl
		nbr_data.is_liquid_dirty = true


func _border_offsets(lx: int, lz: int) -> Array[Vector2i]:
	var offsets: Array[Vector2i] = []
	if lx == 0:
		offsets.append(Vector2i(-1, 0))
	elif lx == ChunkData.GRID_SIZE - 1:
		offsets.append(Vector2i(1, 0))
	if lz == 0:
		offsets.append(Vector2i(0, -1))
	elif lz == ChunkData.GRID_SIZE - 1:
		offsets.append(Vector2i(0, 1))
	if (lx == 0 or lx == ChunkData.GRID_SIZE - 1) and (lz == 0 or lz == ChunkData.GRID_SIZE - 1):
		offsets.append(Vector2i(-1 if lx == 0 else 1, -1 if lz == 0 else 1))
	return offsets


func _remap_border(lx: int, lz: int, offset: Vector2i) -> Vector2i:
	var nx: int = lx
	var nz: int = lz
	if offset.x == -1:
		nx = ChunkData.GRID_SIZE - 1
	elif offset.x == 1:
		nx = 0
	if offset.y == -1:
		nz = ChunkData.GRID_SIZE - 1
	elif offset.y == 1:
		nz = 0
	return Vector2i(nx, nz)


func _get_or_create_data(coord: Vector2i) -> ChunkData:
	if chunk_data_map.has(coord):
		return chunk_data_map[coord] as ChunkData
	var data: ChunkData = _generate_chunk_data(coord)
	# Сначала кладём в карту, потом восстанавливаем дельты: иначе рекурсия
	# (apply_brush -> _get_or_create_data того же чанка) уйдёт в бесконечность.
	chunk_data_map[coord] = data
	_apply_pending_deltas_for_chunk(coord)
	return data


# ─── Дельты копания/шлака из сейва ────────────────────────────
func set_level_deltas(deltas: Array) -> void:
	_level_deltas = deltas
	_deltas_by_chunk.clear()
	var pad: float = 3.0   # запас: кисть + чистка «игл» захватывают соседние чанки
	for raw in _level_deltas:
		if typeof(raw) != TYPE_DICTIONARY:
			continue
		var d: Dictionary = raw
		var pos := Vector3(float(d.get("x", 0.0)), float(d.get("y", 0.0)), float(d.get("z", 0.0)))
		var rad: float = float(d.get("r", 1.35))
		var min_cx: int = floori((pos.x - rad - pad) / float(ChunkData.CHUNK_SIZE))
		var max_cx: int = floori((pos.x + rad + pad) / float(ChunkData.CHUNK_SIZE))
		var min_cz: int = floori((pos.z - rad - pad) / float(ChunkData.CHUNK_SIZE))
		var max_cz: int = floori((pos.z + rad + pad) / float(ChunkData.CHUNK_SIZE))
		for cx in range(min_cx, max_cx + 1):
			for cz in range(min_cz, max_cz + 1):
				var key := Vector2i(cx, cz)
				if not _deltas_by_chunk.has(key):
					_deltas_by_chunk[key] = []
				(_deltas_by_chunk[key] as Array).append(d)
		# Выкопанные ранее клетки тоже закрыты для спавна монстров
		_mark_delta_cells(pos, rad)


func get_level_delta_count() -> int:
	return _level_deltas.size()


func _apply_pending_deltas_for_chunk(coord: Vector2i) -> void:
	var list: Array = _deltas_by_chunk.get(coord, [])
	if list.is_empty():
		return
	for raw in list:
		var d: Dictionary = raw
		var pos := Vector3(float(d.get("x", 0.0)), float(d.get("y", 0.0)), float(d.get("z", 0.0)))
		var rad: float = float(d.get("r", 1.35))
		var strength: float = float(d.get("s", -220.0))
		var mat: int = int(d.get("mat", -1))
		apply_brush(pos, rad, strength, mat, true, true, false)


func spawn_flare(spawn_pos: Vector3, throw_velocity: Vector3) -> void:
	var FlareEntity = load("res://scripts/items/flare_entity.gd")
	active_flares = active_flares.filter(func(f): return is_instance_valid(f))
	# Держим бюджет горящих источников света: самый старый гаснет, но остаётся маркером
	if active_flares.size() >= MAX_ACTIVE_FLARES:
		var oldest = active_flares.pop_front()
		if oldest and is_instance_valid(oldest):
			oldest.extinguish_fast()
	var flare = FlareEntity.new()
	flare.position = spawn_pos
	flare.linear_velocity = throw_velocity
	flare.angular_velocity = Vector3(randf_range(-6, 6), randf_range(-6, 6), randf_range(-6, 6))
	flare.flare_extinguished.connect(_on_flare_extinguished)
	add_child(flare)
	active_flares.append(flare)


# Экспорт маркеров уровня: погасшие гильзы + ещё горящие файеры
# (при следующем спуске они всё равно будут лежать как погасшие маркеры).
func export_flare_markers() -> Array:
	var out: Array = []
	for f in _spent_flares:
		if is_instance_valid(f):
			out.append(f.get_marker_save_data())
	for f in active_flares:
		if is_instance_valid(f):
			out.append(f.get_marker_save_data())

	if out.size() > MAX_SPENT_FLARES:
		out = out.slice(out.size() - MAX_SPENT_FLARES)
	return out


func restore_flare_markers(markers: Array) -> void:
	for f in _spent_flares:
		if is_instance_valid(f):
			f.queue_free()
	_spent_flares.clear()

	for raw in markers:
		if typeof(raw) != TYPE_DICTIONARY:
			continue
		var d: Dictionary = raw
		var flare := FlareEntity.new()
		flare.start_extinguished = true
		flare.position = Vector3(
			float(d.get("x", 0.0)),
			float(d.get("y", 0.08)),
			float(d.get("z", 0.0))
		)
		flare.rotation = Vector3(
			float(d.get("rx", 0.0)),
			float(d.get("ry", 0.0)),
			float(d.get("rz", 0.0))
		)
		add_child(flare)
		_spent_flares.append(flare)


func spawn_dynamite(spawn_pos: Vector3, throw_velocity: Vector3) -> void:
	var dyn := DynamiteEntity.new()
	dyn.world_manager = self
	dyn.position = spawn_pos
	dyn.linear_velocity = throw_velocity
	dyn.angular_velocity = Vector3(randf_range(-4.0, 4.0), randf_range(-4.0, 4.0), randf_range(-4.0, 4.0))
	add_child(dyn)


func _on_flare_extinguished(flare) -> void:
	active_flares.erase(flare)
	if is_instance_valid(flare) and not _spent_flares.has(flare):
		_spent_flares.append(flare)
	while _spent_flares.size() > MAX_SPENT_FLARES:
		var old_marker = _spent_flares.pop_front()
		if is_instance_valid(old_marker):
			old_marker.queue_free()


func spawn_pickup(item, count: int, spawn_pos: Vector3, throw_velocity: Vector3, meta_data: Dictionary = {}) -> void:
	var WorldPickup = load("res://scripts/items/world_pickup.gd")
	var pickup = WorldPickup.new()
	pickup.item_data = item
	pickup.count = count
	pickup.meta_data = meta_data
	pickup.position = spawn_pos
	pickup.linear_velocity = throw_velocity
	pickup.angular_velocity = Vector3(randf_range(-6, 6), randf_range(-6, 6), randf_range(-6, 6))
	add_child(pickup)

# ─── Клетки, затронутые копанием/шлаком ───────────────────────
func _mark_delta_cells(world_pos: Vector3, radius: float) -> void:
	var r: float = radius + 2.0   # запас: чистка «игл» захватывает соседние клетки
	var min_gx: int = floori(world_pos.x - r)
	var max_gx: int = ceili(world_pos.x + r)
	var min_gz: int = floori(world_pos.z - r)
	var max_gz: int = ceili(world_pos.z + r)
	for gx in range(min_gx, max_gx + 1):
		for gz in range(min_gz, max_gz + 1):
			if Vector2(world_pos.x - float(gx), world_pos.z - float(gz)).length() > r:
				continue
			var cx: int = floori(float(gx) / float(ChunkData.CHUNK_SIZE))
			var cz: int = floori(float(gz) / float(ChunkData.CHUNK_SIZE))
			var lx: int = gx - cx * ChunkData.CHUNK_SIZE
			var lz: int = gz - cz * ChunkData.CHUNK_SIZE
			if lx < 0 or lx >= ChunkData.GRID_SIZE or lz < 0 or lz >= ChunkData.GRID_SIZE:
				continue
			var key := Vector2i(cx, cz)
			var cells: Dictionary = _delta_cells.get(key, {})
			cells[lz * ChunkData.GRID_SIZE + lx] = true
			_delta_cells[key] = cells


func _is_delta_cell(cx: int, cz: int, lx: int, lz: int) -> bool:
	var cells: Dictionary = _delta_cells.get(Vector2i(cx, cz), {})
	if cells.is_empty():
		return false
	return cells.has(lz * ChunkData.GRID_SIZE + lx)


func get_delta_cell_count() -> int:
	var n: int = 0
	for k in _delta_cells.keys():
		n += (_delta_cells[k] as Dictionary).size()
	return n


# ─── Видимость по сетке плотностей (без физики и без генерации чанков) ───
# Если чанка нет в chunk_data_map — клетка считается глухой (НЕ создаём чанк!).
func _get_cached_density(gx: int, gz: int) -> int:
	var cx: int = floori(float(gx) / float(ChunkData.CHUNK_SIZE))
	var cz: int = floori(float(gz) / float(ChunkData.CHUNK_SIZE))
	var data: ChunkData = chunk_data_map.get(Vector2i(cx, cz)) as ChunkData
	if data == null:
		return 255
	var lx: int = gx - cx * ChunkData.CHUNK_SIZE
	var lz: int = gz - cz * ChunkData.CHUNK_SIZE
	if lx < 0 or lx >= ChunkData.GRID_SIZE or lz < 0 or lz >= ChunkData.GRID_SIZE:
		return 255
	return int(data.density[data.get_index(lx, lz)])


func has_grid_los(from_pos: Vector3, to_pos: Vector3) -> bool:
	var delta := to_pos - from_pos
	var dist: float = Vector2(delta.x, delta.z).length()
	if dist < 0.05:
		return true
	var steps: int = maxi(1, int(ceil(dist / 0.5)))
	const EDGE_SKIP: float = 0.6   # у самых концов не считаем: объект у стены не должен мигать
	for i in range(steps + 1):
		var tt: float = float(i) / float(steps)
		var d: float = tt * dist
		if d < EDGE_SKIP or d > dist - EDGE_SKIP:
			continue
		var p := from_pos + delta * tt
		if _get_cached_density(roundi(p.x), roundi(p.z)) >= ChunkData.ISO_LEVEL:
			return false
	return true


# ─── Спавн врагов (детерминированный по сиду) ─────────────────
func _spawn_chunk_enemies(coord: Vector2i) -> void:
	if _chunk_enemies.has(coord):
		return
	var data: ChunkData = chunk_data_map.get(coord) as ChunkData
	if data == null:
		return

	var rng := RandomNumberGenerator.new()
	rng.seed = _spawn_seed(coord)

	var count: int = 0
	if rng.randf() < ENEMY_CHUNK_CHANCE:
		count = rng.randi_range(1, ENEMY_MAX_PER_CHUNK)

	var list: Array = []
	var ox: int = coord.x * ChunkData.CHUNK_SIZE
	var oz: int = coord.y * ChunkData.CHUNK_SIZE

	for i in range(count):
		# Все вызовы rng — до проверки _dead_spawns, чтобы последовательность не зависела от убитых
		var enemy_id: String = EnemyRegistry.roll_id(rng)
		var cands: Array[Vector2i] = []
		for a in range(16):
			cands.append(Vector2i(rng.randi_range(2, 14), rng.randi_range(2, 14)))

		var key: String = "%d_%d_%d" % [coord.x, coord.y, i]
		if _dead_spawns.has(key):
			continue

		for c: Vector2i in cands:
			if _is_spawn_cell_ok(data, c.x, c.y, ox, oz):
				var e: EnemyBase = spawn_enemy_at(Vector3(ox + c.x, 0.0, oz + c.y), key, enemy_id)
				if e:
					list.append(e)
				break

	_chunk_enemies[coord] = list


# Детерминированное целочисленное смешивание (без Array.hash(), который зависит от платформы).
func _spawn_seed(coord: Vector2i) -> int:
	var h: int = int((world_seed * 1664525 + coord.x * 1013904223 + coord.y * 22695477 + 9001 * 69069) & 0x7fffffff)
	return h if h != 0 else 987654321


func _is_spawn_cell_ok(data: ChunkData, lx: int, lz: int, ox: int, oz: int) -> bool:
	if Vector2(ox + lx, oz + lz).length() < ENEMY_SAFE_RADIUS:
		return false
	# Клетки, которые игрок прокопал или залил шлаком, для спавна закрыты навсегда:
	# иначе выкопанный тоннель открывает "спящие" точки спавна при перезаходе.
	var cx: int = floori(float(ox) / float(ChunkData.CHUNK_SIZE))
	var cz: int = floori(float(oz) / float(ChunkData.CHUNK_SIZE))
	if _is_delta_cell(cx, cz, lx, lz):
		return false
	for o: Vector2i in [Vector2i(0, 0), Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
		if data.get_density(lx + o.x, lz + o.y) >= ChunkData.ISO_LEVEL:
			return false
		if data.get_liquid_level(lx + o.x, lz + o.y) >= 30:
			return false
	return true


# Высоту (Y) задаёт сам враг (spawn_height): у наземных ~0, у летунов — высота полёта.
func spawn_enemy_at(pos: Vector3, key: String = "", enemy_id: String = "cave_mite") -> EnemyBase:
	var e: EnemyBase = EnemyRegistry.create(enemy_id)
	if e == null:
		return null
	e.world_manager = self
	e.spawn_key = key
	e.position = Vector3(pos.x, e.spawn_height, pos.z)
	e.died.connect(_on_enemy_died.bind(e))
	add_child(e)
	return e


func _on_enemy_died(key: String, enemy: Node = null) -> void:
	register_enemy_killed(key)
	if enemy != null and is_instance_valid(enemy):
		enemy_killed.emit(str(enemy.get("enemy_id")), int(enemy.get("xp_reward")))


# ─── Убитые монстры, трупы с лутом и выброшенные предметы (для сейва) ───
func register_enemy_killed(spawn_key: String) -> void:
	if not spawn_key.is_empty():
		_dead_spawns[spawn_key] = true


func is_spawn_killed(spawn_key: String) -> bool:
	return not spawn_key.is_empty() and _dead_spawns.has(spawn_key)


func _make_corpse_record(node: Node) -> Dictionary:
	var n3 := node as Node3D
	var slots_raw: Array[Dictionary] = []
	var raw_slots: Variant = node.get("loot_slots")
	if raw_slots is Array:
		slots_raw.assign(raw_slots)
	return {
		"enemy_id": str(node.get("enemy_id")),
		"spawn_key": str(node.get("spawn_key")),
		"x": snappedf(n3.global_position.x, 0.02),
		"y": snappedf(n3.global_position.y, 0.02),
		"z": snappedf(n3.global_position.z, 0.02),
		"ry": snappedf(n3.global_rotation.y, 0.02),
		"slots": SaveManager.serialize_slot_array(slots_raw),
	}


# Труп в выгружаемом чанке исчезнет вместе с узлом — сохраняем его запись заранее.
func _capture_corpse_records(coord: Vector2i) -> void:
	if not _chunk_enemies.has(coord):
		return
	for e in _chunk_enemies[coord]:
		if not is_instance_valid(e):
			continue
		var key: String = str(e.get("spawn_key"))
		if key.is_empty() or not e.has_method("has_any_loot"):
			continue
		if bool(e.call("has_any_loot")):
			_corpse_records[key] = _make_corpse_record(e)
		else:
			_corpse_records.erase(key)


func export_level_entities() -> Dictionary:
	var corpses_by_key: Dictionary = {}
	for k in _corpse_records.keys():
		corpses_by_key[k] = _corpse_records[k]
	# Живые (загруженные) трупы имеют приоритет над записями выгруженных чанков
	for node in get_tree().get_nodes_in_group("lootable_corpses"):
		if not is_instance_valid(node) or not is_ancestor_of(node):
			continue
		if not node.has_method("has_any_loot") or not bool(node.call("has_any_loot")):
			continue
		var key: String = str(node.get("spawn_key"))
		if key.is_empty():
			continue
		corpses_by_key[key] = _make_corpse_record(node)

	var pickups: Array = []
	for node in get_tree().get_nodes_in_group("world_pickups"):
		if not is_instance_valid(node) or not is_ancestor_of(node):
			continue
		var p := node as WorldPickup
		if p == null or p.item_data == null:
			continue
		pickups.append({
			"x": snappedf(p.global_position.x, 0.02),
			"y": snappedf(p.global_position.y, 0.02),
			"z": snappedf(p.global_position.z, 0.02),
			"slot": SaveManager.serialize_slot({"item": p.item_data, "count": p.count, "meta": p.meta_data}),
		})

	return {
		"dead_spawns": _dead_spawns.keys(),
		"corpses": corpses_by_key.values(),
		"pickups": pickups,
	}


func restore_level_entities(ent_data: Dictionary) -> void:
	_dead_spawns.clear()
	for k in ent_data.get("dead_spawns", []):
		_dead_spawns[str(k)] = true

	_corpse_records.clear()
	for c_raw in ent_data.get("corpses", []):
		if typeof(c_raw) != TYPE_DICTIONARY:
			continue
		var cd: Dictionary = c_raw
		var key: String = str(cd.get("spawn_key", ""))
		if not key.is_empty():
			_corpse_records[key] = cd
		var eid: String = str(cd.get("enemy_id", "cave_mite"))
		var cpos := Vector3(float(cd.get("x", 0.0)), float(cd.get("y", 0.18)), float(cd.get("z", 0.0)))
		var enemy: EnemyBase = spawn_enemy_at(cpos, key, eid)
		if enemy == null:
			continue
		var slots: Array[Dictionary] = SaveManager.deserialize_slot_array(cd.get("slots", []), EnemyBase.LOOT_SLOT_COUNT)
		enemy.restore_as_corpse(cpos, float(cd.get("ry", 0.0)), slots)

	for p_raw in ent_data.get("pickups", []):
		if typeof(p_raw) != TYPE_DICTIONARY:
			continue
		var pd: Dictionary = p_raw
		var sd: Dictionary = SaveManager.deserialize_slot(pd.get("slot", {}))
		if sd.get("item") == null:
			continue
		var ppos := Vector3(float(pd.get("x", 0.0)), float(pd.get("y", 0.25)), float(pd.get("z", 0.0)))
		spawn_pickup(sd["item"], int(sd.get("count", 1)), ppos, Vector3.ZERO, sd.get("meta", {}))


func _despawn_chunk_enemies(coord: Vector2i) -> void:
	if not _chunk_enemies.has(coord):
		return
	_capture_corpse_records(coord)
	for e in _chunk_enemies[coord]:
		if is_instance_valid(e):
			e.queue_free()
	_chunk_enemies.erase(coord)


# ─── Навигация (AStarGrid2D поверх сетки плотностей) ──────────
# flying = true: лава не препятствие (для летающих).
func is_cell_walkable(gx: int, gz: int, flying: bool = false) -> bool:
	if _get_global_density(gx, gz) >= ChunkData.ISO_LEVEL:
		return false
	if not flying:
		var liq: Vector2i = _get_global_liquid(gx, gz)
		if liq.x == ChunkData.LiquidType.LAVA and liq.y >= 60:
			return false   # лаву наземные враги обходят
	return true


func find_path(from_pos: Vector3, to_pos: Vector3, flying: bool = false) -> PackedVector3Array:
	var result := PackedVector3Array()
	var s := Vector2i(roundi(from_pos.x), roundi(from_pos.z))
	var t := Vector2i(roundi(to_pos.x), roundi(to_pos.z))
	const MARGIN: int = 6
	const MAX_SPAN: int = 52
	var min_p := Vector2i(mini(s.x, t.x) - MARGIN, mini(s.y, t.y) - MARGIN)
	var max_p := Vector2i(maxi(s.x, t.x) + MARGIN, maxi(s.y, t.y) + MARGIN)
	var size: Vector2i = max_p - min_p + Vector2i.ONE
	if size.x > MAX_SPAN or size.y > MAX_SPAN:
		return result

	var astar := AStarGrid2D.new()
	astar.region = Rect2i(min_p, size)
	astar.cell_size = Vector2.ONE
	astar.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	astar.default_compute_heuristic = AStarGrid2D.HEURISTIC_OCTILE
	astar.default_estimate_heuristic = AStarGrid2D.HEURISTIC_OCTILE
	astar.update()

	for gz in range(min_p.y, max_p.y + 1):
		for gx in range(min_p.x, max_p.x + 1):
			var cell := Vector2i(gx, gz)
			if cell != s and cell != t and not is_cell_walkable(gx, gz, flying):
				astar.set_point_solid(cell, true)

	for pt in astar.get_point_path(s, t):
		result.append(Vector3(pt.x, 0.0, pt.y))
	return result
