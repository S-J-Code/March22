extends SceneTree
# Headless-проверка новой воды: подземные реки/озёра, зашитые водоносные колодцы
# под давлением, их визуальная высота и прорыв стенки в тоннель.
# Запуск: godot --headless --path <proj> --script res://tests/water_wells_check.gd

const SCAN_CHUNKS: int = 6   # 6x6 чанков вокруг нуля в каждую сторону
const SEED: int = 424242

var _fails: int = 0
var _checks: int = 0
var _stage: int = 0


func _check(cond: bool, label: String) -> void:
	_checks += 1
	if cond:
		print("  PASS  ", label)
	else:
		_fails += 1
		print("  FAIL  ", label)


func _initialize() -> void:
	# GameDB заполняет словари в _ready(), поэтому уровни гоняем с первого _process.
	_stage = 0


func _process(_delta: float) -> bool:
	if _stage != 0:
		return false
	_stage = 1
	for lvl in [1, 2]:
		_scan_level(lvl)
	_well_surface_height()
	_well_breakthrough()
	_spill_corridor()
	_liquid_mesh_worker()
	print("")
	_check(_checks > 0, "сценарии выполнены")
	print("Проверок: %d, провалов: %d" % [_checks, _fails])
	print("ALL CHECKS PASSED" if _fails == 0 else "FAILED CHECKS: %d" % _fails)
	quit(1 if _fails > 0 else 0)
	return false


# ── 1. Реки/озёра и колодцы в генерации ──────────────────────
func _scan_level(lvl: int) -> void:
	print("── Уровень -%d: реки, озёра, колодцы ──────────" % lvl)
	var wm: Node = load("res://scripts/world/world_manager.gd").new()
	root.add_child(wm)
	wm.set_level_and_seed(lvl, SEED)

	var river_cells: int = 0
	var river_mats: Dictionary = {}
	var well_cells: int = 0
	var well_mats: Dictionary = {}
	var well_rim_cells: int = 0
	var rim_broken: int = 0   # клетки оболочки, которые так и остались проходимыми
	var water_in_rim: int = 0
	var safe_water: int = 0
	var wells: Dictionary = {}

	for cz in range(-SCAN_CHUNKS, SCAN_CHUNKS + 1):
		for cx in range(-SCAN_CHUNKS, SCAN_CHUNKS + 1):
			var data: ChunkData = wm._get_or_create_data(Vector2i(cx, cz))
			var ox: int = cx * ChunkData.CHUNK_SIZE
			var oz: int = cz * ChunkData.CHUNK_SIZE
			for gz in range(ChunkData.GRID_SIZE):
				for gx in range(ChunkData.GRID_SIZE):
					var wx: float = float(ox + gx)
					var wz: float = float(oz + gz)
					var lvl_v: int = data.get_liquid_level(gx, gz)
					var l_type: int = data.get_liquid_type(gx, gz)
					var mat: int = data.get_material(gx, gz)
					var dens: int = data.get_density(gx, gz)

					if lvl_v > 0 and l_type == ChunkData.LiquidType.WATER:
						if Vector2(wx, wz).length() < 10.0:
							safe_water += 1
						if lvl_v >= 40 and lvl_v <= 150:
							river_cells += 1
							river_mats[mat] = true
						elif lvl_v >= 190:
							well_cells += 1
							well_mats[mat] = true
							var info: Dictionary = wm._get_water_well_info(wx, wz)
							if not info.is_empty():
								var key := "%d_%d" % [int(info["cx"]), int(info["cz"])]
								wells[key] = info

					# Оболочка колодца: полоса 0.5..2.0 м от края чаши.
					var info2: Dictionary = wm._get_water_well_info(wx, wz)
					if not info2.is_empty():
						var d: float = Vector2(wx - float(info2["cx"]), wz - float(info2["cz"])).length()
						var r: float = float(info2["r"])
						if d >= r + 0.5 and d <= r + 2.0:
							well_rim_cells += 1
							if dens < ChunkData.ISO_LEVEL:
								rim_broken += 1
							if l_type == ChunkData.LiquidType.WATER and lvl_v > 0:
								water_in_rim += 1

	print("    река/озеро: %d клеток, колодец(255): %d клеток, оболочка: %d" % [river_cells, well_cells, well_rim_cells])
	print("    колодцев найдено: %d" % wells.size())

	_check(river_cells > 200, "обычная вода (40..150) есть: %d клеток" % river_cells)
	_check(well_cells > 0, "зашитые колодцы (level 255) есть: %d клеток" % well_cells)
	_check(not wells.is_empty(), "хотя бы один колодец целиком в зоне сканирования (%d)" % wells.size())
	_check(well_rim_cells > 0 and rim_broken == 0,
		"оболочка колодца непроходима (%d клеток породы, дыр %d)" % [well_rim_cells, rim_broken])
	_check(water_in_rim == 0, "вода не просачивается в оболочку (%d)" % water_in_rim)
	_check(safe_water == 0, "у бур-лифта (r<10 м) воды нет (%d клеток)" % safe_water)
	_check(river_mats.has(ChunkData.MaterialType.EMPTY),
		"русла и озёра прорезают породу (вода в пустой чаше)")

	# Вода не должна «висеть» в твёрдой породе: между водой и скалой пустота.
	var wall_trapped: int = 0
	for cz in range(-SCAN_CHUNKS, SCAN_CHUNKS + 1):
		for cx in range(-SCAN_CHUNKS, SCAN_CHUNKS + 1):
			var data: ChunkData = wm._get_or_create_data(Vector2i(cx, cz))
			for gz in range(ChunkData.GRID_SIZE):
				for gx in range(ChunkData.GRID_SIZE):
					if data.get_liquid_level(gx, gz) <= 0:
						continue
					if data.get_density(gx, gz) >= ChunkData.ISO_LEVEL:
						wall_trapped += 1
	_check(wall_trapped == 0, "вода не заперта внутри камня (%d клеток)" % wall_trapped)

	root.remove_child(wm)
	wm.free()


# ── 2. Визуальная высота воды в колодце ─────────────────────
func _well_surface_height() -> void:
	print("── Меш: высокая вода в колодце ──────────────")
	var wm: Node = load("res://scripts/world/world_manager.gd").new()
	root.add_child(wm)
	wm.set_level_and_seed(1, SEED)

	var info: Dictionary = _find_well(wm)
	_check(not info.is_empty(), "колодец найден для проверки меша")
	if info.is_empty():
		root.remove_child(wm)
		wm.free()
		return

	var cc := Vector2i(floori(float(info["cx"]) / float(ChunkData.CHUNK_SIZE)),
		floori(float(info["cz"]) / float(ChunkData.CHUNK_SIZE)))
	var data: ChunkData = wm._get_or_create_data(cc)
	# Вода стоит над утопленным дном чаши: абсолютная высота = пол + столб.
	var mesh := ChunkMesher.build_liquid_mesh(data)
	var depth := 0.0
	if mesh.get_surface_count() > 0:
		var verts: PackedVector3Array = mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
		for v: Vector3 in verts:
			if data.get_liquid_level(roundi(v.x), roundi(v.z)) == 255:
				depth = v.y - data.get_floor_height(roundi(v.x), roundi(v.z))
				break
	_check(is_equal_approx(depth, 1.25), "глубина полного колодца над дном в том же узле %.2f м" % depth)
	_check(ChunkMesher.liquid_surface_offset(255) > 1.0 and ChunkMesher.liquid_surface_offset(255) <= 1.32,
		"liquid_surface_offset(255) = %.2f м" % ChunkMesher.liquid_surface_offset(255))
	_check(ChunkMesher.liquid_surface_offset(100) < 0.37,
		"река/озеро остаётся низкой: offset(100) = %.2f м" % ChunkMesher.liquid_surface_offset(100))

	root.remove_child(wm)
	wm.free()


# ── 3. Прорыв: вода вырывается в тоннель и уровень падает ───
func _well_breakthrough() -> void:
	print("── Прорыв колодца ───────────────────────────")
	var wm: Node = load("res://scripts/world/world_manager.gd").new()
	root.add_child(wm)
	wm.set_level_and_seed(1, SEED)

	var info: Dictionary = _find_well(wm)
	_check(not info.is_empty(), "колодец найден для проверки прорыва")
	if info.is_empty():
		root.remove_child(wm)
		wm.free()
		return

	var cx: float = float(info["cx"])
	var cz: float = float(info["cz"])
	var r: float = float(info["r"])

	# Точка пробива: на стене, снаружи чаши, посередине оболочки.
	var breach := Vector3(cx + r + 1.0, 0.0, cz)

	# Чанки вокруг должны быть активны, иначе симуляция высыпает клетки.
	var base_cc := Vector2i(floori(cx / float(ChunkData.CHUNK_SIZE)), floori(cz / float(ChunkData.CHUNK_SIZE)))
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			wm.active_chunks[base_cc + Vector2i(dx, dz)] = null

	var before_well: int = _max_level_in_well(wm, cx, cz, r)
	var before_full: int = _count_full_in_well(wm, cx, cz, r)
	var before_out: float = float(wm.get_liquid_at(breach)["level"])
	_check(before_well >= 200, "до прорыва колодец полон (max level %d)" % before_well)
	_check(before_out < 0.05, "до прорыва за стеной сухо (%.3f)" % before_out)

	var dig: Dictionary = wm.apply_brush(breach, 1.8, -400.0)
	_check(int(dig.get("rock_removed", 0)) > 0, "стенка колодца пробита (%d породы)" % int(dig.get("rock_removed", 0)))

	for i in range(25):
		wm._step_liquids()

	var after_well: int = _max_level_in_well(wm, cx, cz, r)
	var after_full: int = _count_full_in_well(wm, cx, cz, r)
	var after_out: float = float(wm.get_liquid_at(breach)["level"])
	print("    уровень в колодце: %d -> %d, полных клеток: %d -> %d, в тоннеле: %.3f -> %.3f" % [
		before_well, after_well, before_full, after_full, before_out, after_out])
	_check(after_out > 0.1, "вода вылилась в пробитый тоннель (%.3f)" % after_out)
	# Напор падает: колодец больше не держит полный столб, часть клеток ушла в тоннель.
	_check(after_full < before_full, "давление в колодце упало: полных клеток %d -> %d" % [before_full, after_full])
	_check(after_well < 255, "пиковый уровень в колодце больше не 255 (max %d)" % after_well)

	root.remove_child(wm)
	wm.free()


# Ближайший зашитый колодец, у которого чанк чаши полностью отсканирован.
func _find_well(wm: Node) -> Dictionary:
	var best: Dictionary = {}
	var best_d: float = INF
	var limit: float = float(SCAN_CHUNKS * ChunkData.CHUNK_SIZE)
	for cz in range(0, SCAN_CHUNKS):
		for cx in range(0, SCAN_CHUNKS):
			var data: ChunkData = wm._get_or_create_data(Vector2i(cx, cz))
			for gz in range(0, ChunkData.GRID_SIZE, 4):
				for gx in range(0, ChunkData.GRID_SIZE, 4):
					var wx: float = float(cx * ChunkData.CHUNK_SIZE + gx)
					var wz: float = float(cz * ChunkData.CHUNK_SIZE + gz)
					var info: Dictionary = wm._get_water_well_info(wx, wz)
					if info.is_empty():
						continue
					var ccx: float = float(info["cx"])
					var ccz: float = float(info["cz"])
					# Чаша (с оболочкой) должна целиком лежать в отсканированной зоне.
					if ccx < 4.0 or ccz < 4.0 or ccx > limit - 6.0 or ccz > limit - 6.0:
						continue
					var d: float = Vector2(ccx - wx, ccz - wz).length()
					if d < best_d:
						best_d = d
						best = info
	return best


func _count_full_in_well(wm: Node, cx: float, cz: float, r: float) -> int:
	var n: int = 0
	var ri: int = ceili(r) + 1
	for dz in range(-ri, ri + 1):
		for dx in range(-ri, ri + 1):
			var pos := Vector3(cx + float(dx), 0.0, cz + float(dz))
			if Vector2(pos.x - cx, pos.z - cz).length() > r:
				continue
			var liq: Dictionary = wm.get_liquid_at(pos)
			if int(liq["type"]) == ChunkData.LiquidType.WATER and float(liq["level"]) >= 0.98:
				n += 1
	return n


func _max_level_in_well(wm: Node, cx: float, cz: float, r: float) -> int:
	var best: int = 0
	var ri: int = ceili(r) + 1
	for dz in range(-ri, ri + 1):
		for dx in range(-ri, ri + 1):
			var pos := Vector3(cx + float(dx), 0.0, cz + float(dz))
			if Vector2(pos.x - cx, pos.z - cz).length() > r:
				continue
			var liq: Dictionary = wm.get_liquid_at(pos)
			if int(liq["type"]) == ChunkData.LiquidType.WATER:
				best = maxi(best, int(round(float(liq["level"]) * 255.0)))
	return best

func _spill_corridor() -> void:
	var wm: Node = load("res://scripts/world/world_manager.gd").new()
	root.add_child(wm)
	wm.set_level_and_seed(1, SEED)
	var data := ChunkData.new(Vector2i.ZERO)
	data.density.fill(255)
	wm.chunk_data_map[Vector2i.ZERO] = data
	wm.active_chunks[Vector2i.ZERO] = null
	for x in range(2, 15):
		if x < 7:
			data.set_liquid(x, 8, ChunkData.LiquidType.WATER, 255)
		if x != 7:
			data.set_density(x, 8, 0)
	wm._wake_liquid_area(6, 8, 2)
	wm._step_liquids()
	_check(data.get_liquid_level(8, 8) == 0 and wm.water_current_at(Vector3(6, 0, 8)) == Vector3.ZERO, "целая стенка удерживает воду")
	data.set_density(7, 8, 0)
	wm._wake_liquid_area(7, 8, 3)
	var peak := 0.0
	for tick in range(30):
		wm._step_liquids()
		var current: Vector3 = wm.water_current_at(Vector3(8, 0, 8))
		if data.get_liquid_level(8, 8) > 30:
			peak = maxf(peak, current.x)
	_check(peak > 0.5, "поток направлен от пролома в тоннель, пик %.2f" % peak)
	_check(data.get_liquid_level(12, 8) > 30, "вода достигла 5 м за проломом")
	var total := 0
	for level in data.liquid_level:
		total += level
	_check(total == 5 * 255, "объём воды в тоннеле сохранён (%d)" % total)
	for tick in range(250):
		wm._step_liquids()
	_check(wm.water_current_at(Vector3(8, 0, 8)) == Vector3.ZERO, "после выравнивания снос прекращается")
	wm.free()

func _liquid_mesh_worker() -> void:
	var wm: Node = load("res://scripts/world/world_manager.gd").new()
	root.add_child(wm)
	var coord := Vector2i.ZERO
	var data := ChunkData.new(coord)
	var chunk: Node = load("res://scripts/world/chunk_node.gd").new()
	wm.add_child(chunk)
	wm.active_chunks[coord] = chunk
	wm.chunk_data_map[coord] = data
	data.set_liquid(8, 8, ChunkData.LiquidType.WATER, 255)
	wm._mark_liquid_dirty(coord)
	wm._collect_dirty_chunks()
	wm._advance_liquid_mesh()
	data.set_liquid(8, 8, ChunkData.LiquidType.WATER, 200)
	var deadline := Time.get_ticks_msec() + 2000
	while not WorkerThreadPool.is_task_completed(wm._liquid_task) and Time.get_ticks_msec() < deadline:
		OS.delay_msec(1)
	_check(not wm._advance_liquid_mesh() and data.is_liquid_dirty, "устаревший меш не публикуется")
	while not WorkerThreadPool.is_task_completed(wm._liquid_task) and Time.get_ticks_msec() < deadline:
		OS.delay_msec(1)
	_check(wm._advance_liquid_mesh() and not data.is_liquid_dirty, "актуальный меш публикуется")
	var actual := chunk.liquid_mesh_instance.mesh as ArrayMesh
	var expected := ChunkMesher.build_liquid_mesh(data)
	_check(actual != null and actual.get_surface_count() == 1 and actual.surface_get_arrays(0) == expected.surface_get_arrays(0),
		"фоновая и синхронная сборки дают одинаковую поверхность")
	wm.free()
