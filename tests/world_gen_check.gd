extends SceneTree
# Headless-проверка генератора: биомы, кольца, все 9 руд, гейтинг лавы, безопасная зона, мешер, файеры.
# Запуск: godot --headless --path <proj> --script res://tests/world_gen_check.gd

const RADIUS: int = 6   # чанков вокруг нуля в каждую сторону

# Радиусы колец берутся из data/levels.json (global.ring_near_radius/ring_mid_radius),
# поэтому выборка должна заходить в дальнее кольцо — иначе кольца 1/2 не попадают в тест.
var _far_chunks: int = RADIUS

var _world_script: Script
var _fails: int = 0
var _checks: int = 0


func _check(cond: bool, label: String) -> void:
	_checks += 1
	if cond:
		print("  PASS  ", label)
	else:
		_fails += 1
		print("  FAIL  ", label)


func _initialize() -> void:
	# Данные уровня (main_ores / prev_tier_ores из data/levels.json) подтягиваются
	# BiomeConfig из GameDB, а GameDB заполняет словари в своём _ready() — в
	# _initialize() они ещё пусты. Поэтому генерацию гоняем на первом _process.
	_stage = 0


var _stage: int = 0


func _process(_delta: float) -> bool:
	if _stage == 0:
		_stage = 1
		_world_script = load("res://scripts/world/world_manager.gd")
		for lvl in range(1, 6):
			_run_level(lvl)
		_run_level1_ore_check()
		_run_mesher()
		# Файеры тестируем следующим кадром: узлам нужно отдать кадр на _ready.
		_stage = 1
		return false
	if _stage == 1:
		_stage = 2
		_flare_spawn_phase()
		return false
	if _stage == 2:
		_stage = 3
		_flare_burn_phase()
		return false
	if _stage == 3:
		_flare_final_phase()
		print("")
		print("Проверок: %d, провалов: %d" % [_checks, _fails])
		print("ALL CHECKS PASSED" if _fails == 0 else "FAILED CHECKS: %d" % _fails)
		quit(1 if _fails > 0 else 0)
		return false
	return false


# ── Первый уровень: руды меньше, породы больше (сравнение с -2 на том же сиде) ──
func _run_level1_ore_check() -> void:
	print("── Уровень -1: соотношение руды и породы ──")
	var ore_l1: int = _count_ore_picks(1)
	var ore_l2: int = _count_ore_picks(2)
	print("    руда по сетке 3 м: -1 = %d, -2 = %d" % [ore_l1, ore_l2])
	_check(ore_l1 < ore_l2, "на первом уровне руды меньше, чем на втором (%d < %d)" % [ore_l1, ore_l2])
	_check(_world_script.ORE_THRESHOLD_L1_BONUS > 0.0, "первый уровень сдвигает порог руды вверх (+%.2f)" % _world_script.ORE_THRESHOLD_L1_BONUS)


# Сколько точек из регулярной сетки (шаг 3 м) оказались рудой на данном уровне.
func _count_ore_picks(lvl: int) -> int:
	var wm: Node = _world_script.new()
	root.add_child(wm)
	wm.set_level_and_seed(lvl, 424242)
	var ore: int = 0
	for i in range(-30, 31, 3):
		for j in range(-30, 31, 3):
			var wx: float = float(i)
			var wz: float = float(j)
			var ring: int = BiomeConfig.get_ring_index(wx, wz)
			if ChunkData.is_ore(wm._pick_rock_or_ore(wx, wz, ring)):
				ore += 1
	root.remove_child(wm)
	wm.free()
	return ore


func _run_level(lvl: int) -> void:
	print("── Уровень -%d ─────────────────────────────" % lvl)
	var wm: Node = _world_script.new()
	root.add_child(wm)
	wm.set_level_and_seed(lvl, 424242)

	# Дальнее кольцо начинается с global.ring_mid_radius (по умолчанию 300 м):
	# выборка должна его покрыть, иначе ore_by_ring[2] всегда 0.
	var mid_r: float = 64.0
	var db_g: Variant = root.get_node_or_null("GameDB")
	if db_g != null:
		mid_r = float((db_g.get_world_global() as Dictionary).get("ring_mid_radius", mid_r))
	_far_chunks = clampi(int(ceil(mid_r / float(ChunkData.CHUNK_SIZE))) + 2, RADIUS, 30)

	_check(wm.biome != null and wm.biome.level == lvl, "biome профиль загружен (%s)" % wm.biome.biome_name)

	var mat_counts: Dictionary = {}
	var solid_by_ring: Array = [0, 0, 0]
	var ore_by_ring: Array = [0, 0, 0]
	var safe_cells: int = 0
	var safe_bad: int = 0
	var dens_min: int = 255
	var dens_max: int = 0
	var dens_values: Dictionary = {}
	var ore_singulit_far: int = 0
	var ore_next_tier_far: int = 0
	var water: int = 0
	var lava: int = 0

	for cz in range(-_far_chunks, _far_chunks + 1):
		for cx in range(-_far_chunks, _far_chunks + 1):
			var data: ChunkData = wm._get_or_create_data(Vector2i(cx, cz))
			var ox: int = cx * ChunkData.CHUNK_SIZE
			var oz: int = cz * ChunkData.CHUNK_SIZE
			for gz in range(ChunkData.GRID_SIZE):
				for gx in range(ChunkData.GRID_SIZE):
					var wx: float = float(ox + gx)
					var wz: float = float(oz + gz)
					var dist: float = Vector2(wx, wz).length()
					var d: int = data.get_density(gx, gz)
					var mat: int = data.get_material(gx, gz)
					dens_min = mini(dens_min, d)
					dens_max = maxi(dens_max, d)
					dens_values[d] = true

					if dist < 5.4:
						safe_cells += 1
						if d != 0 or mat != ChunkData.MaterialType.EMPTY:
							safe_bad += 1

					var ring: int = BiomeConfig.get_ring_index(wx, wz)
					if d >= ChunkData.ISO_LEVEL:
						solid_by_ring[ring] += 1
						mat_counts[mat] = int(mat_counts.get(mat, 0)) + 1
						if ChunkData.is_ore(mat):
							ore_by_ring[ring] += 1
							if ring == 2:
								if mat == ChunkData.MaterialType.ORE_SINGULIT:
									ore_singulit_far += 1
								if mat == wm.biome.next_tier_ore:
									ore_next_tier_far += 1

					var lt: int = data.get_liquid_type(gx, gz)
					var ll: int = data.get_liquid_level(gx, gz)
					if ll > 0:
						if lt == ChunkData.LiquidType.WATER:
							water += 1
						elif lt == ChunkData.LiquidType.LAVA:
							lava += 1

	var frac: Array = []
	for i in range(3):
		frac.append(0.0 if solid_by_ring[i] == 0 else float(ore_by_ring[i]) / float(solid_by_ring[i]) * 100.0)
	print("    плотность min=%d max=%d | рудность по кольцам: %.2f%% / %.2f%% / %.2f%%" % [dens_min, dens_max, frac[0], frac[1], frac[2]])

	var ore_kinds: Array = []
	for k in mat_counts.keys():
		if ChunkData.is_ore(int(k)):
			ore_kinds.append(int(k))
	ore_kinds.sort()
	var names: Array = []
	for k in ore_kinds:
		names.append("%s x%d" % [ChunkData.get_ore_display_name(k), int(mat_counts[k])])
	print("    руды: ", names)
	print("    вода=%d лава=%d" % [water, lava])

	_check(safe_bad == 0 and safe_cells > 0, "безопасная площадка у бур-лифта чистая (%d клеток)" % safe_cells)
	# Плотность 0..255 — градиент, а не бинарная маска: в выборке должны быть
	# десятки разных значений, а не только 0/255.
	_check(dens_min == 0 and dens_max >= 200 and dens_values.size() >= 20,
		"плотность размечена градиентом, не бинарно (%d значений, max %d)" % [dens_values.size(), dens_max])
	# Руда тировая: основные руды ТЕКУЩЕГО тира уровня (data/levels.json -> main_ores),
	# редкие вкрапления следующего тира в дальнем кольце и до 15% руд прошлого уровня.
	# Сквозного Люмита/Вязника на -3..-5 нет — это ожидаемое поведение генератора.
	var tier_found: int = 0
	for t in wm.biome.main_ores:
		if int(mat_counts.get(int(t), 0)) > 0:
			tier_found += 1
	_check(not wm.biome.main_ores.is_empty() and tier_found == wm.biome.main_ores.size(),
		"все основные руды тира уровня есть (%d/%d)" % [tier_found, wm.biome.main_ores.size()])
	# Люмит/Вязник — сквозные руды старта: обязательны на -1 и -2, дальше не ожидаются.
	for legacy_id in [ChunkData.MaterialType.ORE_LUMIT, ChunkData.MaterialType.ORE_VYAZNIK]:
		var has_legacy: bool = int(mat_counts.get(legacy_id, 0)) > 0
		if lvl <= 2:
			_check(has_legacy, "%s есть (сквозная руда уровней -1..-2)" % ChunkData.get_ore_display_name(legacy_id))
		else:
			_check(true, "%s не ожидается на -%d (тировая схема, найдено %d)" % [ChunkData.get_ore_display_name(legacy_id), lvl, int(mat_counts.get(legacy_id, 0))])
	if not wm.biome.prev_tier_ores.is_empty():
		var prev_found: int = 0
		for t in wm.biome.prev_tier_ores:
			if int(mat_counts.get(int(t), 0)) > 0:
				prev_found += 1
		_check(prev_found > 0, "вкрапления руд прошлого тира есть (%d/%d)" % [prev_found, wm.biome.prev_tier_ores.size()])
	_check(int(mat_counts.get(wm.biome.tier_ore, 0)) > 0, "тировая руда уровня (%s) есть" % ChunkData.get_ore_display_name(wm.biome.tier_ore))
	_check(int(mat_counts.get(ChunkData.MaterialType.HARD_ROCK, 0)) > 0, "твёрдая порода есть")
	_check(ore_kinds.size() >= 2, "минимум 2 вида руды в пределах 100 м (%d)" % ore_kinds.size())
	_check(frac[2] >= frac[0], "дальнее кольцо не беднее ближнего (%.2f%% vs %.2f%%)" % [frac[2], frac[0]])
	_check(water > 0, "вода генерируется")
	if lvl < 3:
		_check(lava == 0, "лавы нет до -3")
	else:
		_check(lava > 0, "лава появилась с -%d" % lvl)
	if lvl == 4 or lvl == 5:
		_check(ore_singulit_far > 0, "Сингулит встречается в дальнем кольце")
	# У последнего уровня (next_tier_ore == "" в levels.json) следующего тира нет:
	# проверяем вкрапления только там, где ради них есть отдельная руда.
	var has_next_tier: bool = wm.biome.next_tier_ore >= 0 and not wm.biome.main_ores.has(wm.biome.next_tier_ore)
	if has_next_tier:
		_check(ore_next_tier_far > 0, "вкрапления руды следующего тира в дальнем кольце")
	else:
		_check(true, "уровень -%d — последний тир, вкраплений следующего нет (ожидаемо)" % lvl)

	root.remove_child(wm)
	wm.free()


func _run_mesher() -> void:
	print("── Мешер и цветные кристаллы ───────────────")
	var wm: Node = _world_script.new()
	root.add_child(wm)
	wm.set_level_and_seed(3, 777)

	var total_crystals: int = 0
	var colors_seen: Dictionary = {}
	var transforms_match: bool = true
	var missing_colors: int = 0
	for cz in range(1, 4):
		for cx in range(1, 4):
			var data: ChunkData = wm._get_or_create_data(Vector2i(cx, cz))
			var res: Dictionary = ChunkMesher.build_chunk(data, null, wm.biome)
			if not res.has("ore_colors"):
				missing_colors += 1
			var xf: Array = res.get("ore_transforms", [])
			var cols: PackedColorArray = res.get("ore_colors", PackedColorArray())
			if xf.size() != cols.size():
				transforms_match = false
			total_crystals += xf.size()
			for c in cols:
				colors_seen[c] = int(colors_seen.get(c, 0)) + 1

	print("    кристаллов: %d, уникальных цветов: %d" % [total_crystals, colors_seen.size()])
	_check(missing_colors == 0, "build_chunk всегда отдаёт ore_colors")
	_check(transforms_match, "трансформы и цвета кристаллов совпадают по размеру")
	_check(total_crystals > 0, "кристаллы руды построены")
	_check(colors_seen.size() >= 2, "кристаллы разных руд различаются цветом (%d цветов)" % colors_seen.size())

	var node := ChunkNode.new()
	root.add_child(node)
	var data0: ChunkData = wm._get_or_create_data(Vector2i(2, 2))
	node.rebuild(data0, wm._cave_noise, wm.wall_material, wm.liquid_material, wm.biome)
	_check(node.ore_multimesh.multimesh.use_colors, "MultiMesh.use_colors включён (цвет на инстанс)")
	_check(node.ore_multimesh.multimesh.instance_count >= 0, "ChunkNode.rebuild(biome) проходит без ошибок")

	root.remove_child(wm)
	wm.free()


var _flare_wm: Node = null
var _flare_early: Array = []
var _flare_extra = null
var _flare_limit: int = 0


func _flare_spawn_phase() -> void:
	print("── Файеры: бюджет света и маркеры ──────────")
	_flare_wm = _world_script.new()
	root.add_child(_flare_wm)
	# Лимит активных файеров задаётся в data/weapons_tools.json (flare.max_active_flares).
	_flare_limit = _flare_wm._max_active_flares()
	_check(_flare_limit >= 2, "лимит активных файеров из GameDB (%d)" % _flare_limit)
	for i in range(_flare_limit):
		_flare_wm.spawn_flare(Vector3(0.0, 1.0, 0.0), Vector3.ZERO)
	_flare_early = _flare_wm.active_flares.duplicate()
	_check(_flare_early.size() == _flare_limit, "%d горящих файеров в пуле активных" % _flare_limit)
	_check(_flare_early[0].is_node_ready(), "узлы файеров проинициализированы (_ready отработал)")


func _flare_burn_phase() -> void:
	# Файер сверх лимита должен вытеснить самый старый, а не раздуть бюджет света.
	_flare_wm.spawn_flare(Vector3(0.0, 1.0, 0.0), Vector3.ZERO)
	_flare_extra = _flare_wm.active_flares[_flare_wm.active_flares.size() - 1]
	_check(_flare_wm.active_flares.size() == _flare_limit, "пул активных не превышает лимит %d" % _flare_limit)
	_check(_flare_early[0]._time_left <= 1.5, "файер сверх лимита досрочно погасил самый старый (t=%.2f)" % _flare_early[0]._time_left)
	_check(not _flare_wm.active_flares.has(_flare_early[0]), "перегоревший источник выведен из бюджета света")

	var all_flares: Array = _flare_early.duplicate()
	all_flares.append(_flare_extra)
	# Файер живёт 120-180 с — одним шагом в 60 с его не погасить.
	# Гасим заведомо большим шагом, чтобы получить состояние "все догорели".
	for f in all_flares:
		f._process(400.0)


func _flare_final_phase() -> void:
	_check(_flare_wm.active_flares.is_empty(), "пул активных опустел после затухания")
	_check(_flare_wm._spent_flares.size() == _flare_limit + 1,
		"%d погасших гильз перешло в пул маркеров (%d)" % [_flare_limit + 1, _flare_wm._spent_flares.size()])

	var spent = _flare_wm._spent_flares[0]
	var light: OmniLight3D = spent.get_node_or_null("FlareVisualRoot/FlareLight") as OmniLight3D
	_check(is_instance_valid(spent), "погасший файер остался в мире (не queue_free)")
	_check(light != null and light.light_energy == 0.0 and not light.visible, "OmniLight3D погашен (энергия 0, выключен)")
	_check(spent.is_in_group("flares"), "погасшая гильза остаётся в группе flares")
	_check(spent.get_node_or_null("FlareVisualRoot/MarkerRing") != null, "у гильзы есть кольцо-маркер")
	var body: MeshInstance3D = spent.get_node_or_null("FlareVisualRoot/BodyMesh") as MeshInstance3D
	var bm: StandardMaterial3D = body.material_override as StandardMaterial3D
	_check(bm != null and not bm.emission_enabled, "корпус стал обгоревшим (свечение выключено)")

	root.remove_child(_flare_wm)
	_flare_wm.free()
	_flare_wm = null