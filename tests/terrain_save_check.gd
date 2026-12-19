extends SceneTree
# Сквозная проверка сохранения изменений ландшафта: копание (включая дальний чанк),
# стенка из шлака, троттлинг записей и восстановление после перезагрузки уровня.

const CD = preload("res://scripts/world/chunk_data.gd")
const ISO: int = 128

var main: Node = null
var t: int = 0
var checks: int = 0
var fails: int = 0
var phase: String = ""
var ctrl_cell: Vector2i = Vector2i(-1, -1)
var ctrl_before: int = -1
var dig_near: Vector2i = Vector2i(-1, -1)
var dig_far: Vector2i = Vector2i(-1, -1)
var records_after_dig: int = 0
var started_ms: int = 0

const TEST_SLOT: String = "__terrain_test"
const SLAG_POS: Vector3 = Vector3(0.0, 0.0, -6.0)


func ck(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  OK   ", label)
	else:
		fails += 1
		print("  FAIL ", label)


func _density(wm, gx: int, gz: int) -> int:
	return wm._get_global_density(gx, gz)


func _material(wm, gx: int, gz: int) -> int:
	var cx: int = floori(float(gx) / float(CD.CHUNK_SIZE))
	var cz: int = floori(float(gz) / float(CD.CHUNK_SIZE))
	var lx: int = gx - cx * CD.CHUNK_SIZE
	var lz: int = gz - cz * CD.CHUNK_SIZE
	var data = wm._get_or_create_data(Vector2i(cx, cz))
	return data.get_material(lx, lz)


# Ищем твёрдую каменную (не руду/бедрок) клетку рядом с точкой старта поиска.
func _find_solid(wm, start: Vector2i, max_ring: int, lo: Vector2i, hi: Vector2i, require_rock: bool = true) -> Vector2i:
	for ring in range(0, max_ring + 1):
		for dz in range(-ring, ring + 1):
			for dx in range(-ring, ring + 1):
				if ring > 0 and absi(dx) != ring and absi(dz) != ring:
					continue
				var cell := Vector2i(start.x + dx, start.y + dz)
				if cell.x < lo.x or cell.x > hi.x or cell.y < lo.y or cell.y > hi.y:
					continue
				if _density(wm, cell.x, cell.y) < ISO:
					continue
				if require_rock and _material(wm, cell.x, cell.y) != CD.MaterialType.ROCK:
					continue
				return cell
	return Vector2i(-1, -1)


func _delta(idx: int) -> Dictionary:
	var deltas: Dictionary = main.save_manager.data.get("world_deltas", {})
	var list: Array = deltas.get("1", [])
	if idx < 0 or idx >= list.size():
		return {}
	return list[idx] as Dictionary


func _initialize() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	started_ms = Time.get_ticks_msec()


func _physics_process(_delta: float) -> bool:
	t += 1
	if t < 5:
		return false

	if t == 5:
		main.save_manager.create_new_game(TEST_SLOT, 777001)   # фиксированный сид: тест воспроизводим
		main._enter_level_session(1)
		phase = "mine1"
		return false

	if main._is_transitioning:
		return false

	# ══════════ Первый спуск: копаем и ставим шлак ══════════
	if phase == "mine1" and main.current_level == 1 and main.world_manager != null:
		var wm = main.world_manager
		phase = "mine1_done"   # фаза выполняется один раз, даже если ниже будет ошибка

		ck(wm.terrain_modified.get_connections().size() > 0, "сигнал terrain_modified подключён в main.gd")

		dig_near = _find_solid(wm, Vector2i(3, 3), 8, Vector2i(0, 0), Vector2i(15, 15))
		dig_far = _find_solid(wm, Vector2i(71, 71), 9, Vector2i(64, 64), Vector2i(79, 79))
		ck(dig_near.x >= 0, "найдена твёрдая порода у лифта %s" % str(dig_near))
		ck(dig_far.x >= 0, "найдена твёрдая порода в дальнем чанке (4,4): %s" % str(dig_far))
		if dig_near.x < 0 or dig_far.x < 0:
			main._enter_level_session(0)
			return false

		ctrl_cell = _find_solid(wm, Vector2i(2, 24), 6, Vector2i(0, 0), Vector2i(15, 31), false)
		ctrl_before = _density(wm, ctrl_cell.x, ctrl_cell.y)
		ck(ctrl_cell.x >= 0 and ctrl_before >= ISO, "контрольная нетронутая порода %s (плотность %d)" % [str(ctrl_cell), ctrl_before])

		# 1) бурение на месте: 30 вызовов в одну точку -> одна запись с суммой силы
		var near_pos := Vector3(float(dig_near.x), 0.0, float(dig_near.y))
		for i in range(30):
			wm.apply_brush(near_pos, 1.35, -40.0, -1, true, true)
		ck(main.save_manager.get_level_delta_count(1) == 1,
			"30 вызовов в одну точку дали 1 запись, а не 30 (got %d)" % main.save_manager.get_level_delta_count(1))
		var rec0: Dictionary = _delta(0)
		var s0: float = float(rec0.get("s", 0.0))
		ck(s0 <= -255.0 and s0 >= -1200.0,
			"сила суммирована в одну запись (%.0f, ожидалось от -1200 до -255)" % s0)
		ck(s0 < 0.0 and int(rec0.get("mat", 0)) == -1, "копание записано со знаком минус и mat -1")

		# 2) смещение на 1 м -> новая запись
		for i in range(10):
			wm.apply_brush(near_pos + Vector3(1.0, 0.0, 0.0), 1.35, -40.0, -1, true, true)
		ck(main.save_manager.get_level_delta_count(1) == 2, "смещение на 1 м дало вторую запись")

		# 3) дальний тоннель в 70 м (чанк (4,4))
		var far_pos := Vector3(float(dig_far.x), 0.0, float(dig_far.y))
		for i in range(3):
			wm.apply_brush(far_pos, 1.35, -300.0, -1, true, true)
		ck(main.save_manager.get_level_delta_count(1) == 3, "дальний тоннель записан отдельной записью")
		var rec2: Dictionary = _delta(2)
		ck(float(rec2.get("s", 0.0)) <= -255.0, "сила дальнего тоннеля достаточна для восстановления (%.0f)" % float(rec2.get("s", 0.0)))

		# 4) стенка из шлака (положительная сила, материал SLAG)
		for i in range(3):
			wm.apply_brush(SLAG_POS, 1.1, 260.0, CD.MaterialType.SLAG)
		ck(main.save_manager.get_level_delta_count(1) == 4, "шлак записан отдельной записью")
		var rec3: Dictionary = _delta(3)
		ck(float(rec3.get("s", 0.0)) > 0.0 and int(rec3.get("mat", -1)) == CD.MaterialType.SLAG,
			"шлак записан со знаком плюс и mat SLAG (s=%.0f, mat=%d)" % [float(rec3.get("s", 0.0)), int(rec3.get("mat", -1))])
		records_after_dig = main.save_manager.get_level_delta_count(1)

		# порода реально изменилась
		ck(_density(wm, dig_near.x, dig_near.y) < ISO, "тоннель у лифта прокопан (плотность %d)" % _density(wm, dig_near.x, dig_near.y))
		ck(_density(wm, dig_far.x, dig_far.y) < ISO, "дальний тоннель прокопан (плотность %d)" % _density(wm, dig_far.x, dig_far.y))
		ck(_material(wm, 0, -6) == CD.MaterialType.SLAG and _density(wm, 0, -6) >= ISO,
			"стенка из шлака поставлена (mat=%d, плотность %d)" % [_material(wm, 0, -6), _density(wm, 0, -6)])

		main._save_all_state()
		var saved: Dictionary = main.save_manager.data.get("world_deltas", {})
		ck(saved.has("1") and (saved["1"] as Array).size() == records_after_dig, "деревья дельт записаны в сейв уровня 1")
		ck(FileAccess.file_exists(main.save_manager.get_slot_path(TEST_SLOT)), "файл сейва на диске")

		phase = "to_base"
		main._enter_level_session(0)
		return false

	if phase == "to_base" and main.current_level == 0 and main.base_world != null:
		phase = "mine2"
		main._enter_level_session(1)
		return false

	# ══════════ Второй спуск: ландшафт восстановлен ══════════
	if phase == "mine2" and main.current_level == 1 and main.world_manager != null:
		var wm = main.world_manager

		ck(wm.get_level_delta_count() == records_after_dig,
			"в мир переданы все %d дельты (got %d)" % [records_after_dig, wm.get_level_delta_count()])
		ck(not wm.chunk_data_map.has(Vector2i(4, 4)),
			"дальний чанк (4,4) не сгенерирован при загрузке уровня — генерация ленивая")
		ck(_density(wm, dig_near.x, dig_near.y) < ISO,
			"тоннель у лифта восстановлен (плотность %d)" % _density(wm, dig_near.x, dig_near.y))
		ck(_material(wm, 0, -6) == CD.MaterialType.SLAG and _density(wm, 0, -6) >= ISO,
			"стенка из шлака восстановлена (mat=%d, плотность %d)" % [_material(wm, 0, -6), _density(wm, 0, -6)])
		ck(_density(wm, ctrl_cell.x, ctrl_cell.y) == ctrl_before,
			"нетронутая порода не изменилась (%d -> %d)" % [ctrl_before, _density(wm, ctrl_cell.x, ctrl_cell.y)])

		# дальний чанк: дельта применяется в момент генерации
		phase = "far_pending"
		main.player.set_physics_process(false)
		main.player.global_position = Vector3(float(dig_far.x), 1.0, float(dig_far.y))
		wm.update_chunks_around([main.player.global_position])
		return false

	if phase == "far_pending" and main.world_manager.active_chunks.has(Vector2i(4, 4)):
		var wm = main.world_manager
		ck(wm.chunk_data_map.has(Vector2i(4, 4)), "дальний чанк сгенерирован по подходу игрока")
		ck(wm.active_chunks.has(Vector2i(4, 4)), "дальний чанк получил меш")
		ck(_density(wm, dig_far.x, dig_far.y) < ISO,
			"дальний тоннель восстановился в момент генерации чанка (плотность %d)" % _density(wm, dig_far.x, dig_far.y))

		ck(main.save_manager.get_level_delta_count(1) == records_after_dig,
			"воспроизведение дельт не пишет новых записей (got %d)" % main.save_manager.get_level_delta_count(1))

		# бурение в контрольной породе (она ещё целая) должно дать новую запись
		var ctrl_pos := Vector3(float(ctrl_cell.x), 0.0, float(ctrl_cell.y))
		for i in range(3):
			wm.apply_brush(ctrl_pos, 1.35, -40.0, -1, true, true)
		ck(main.save_manager.get_level_delta_count(1) == records_after_dig + 1,
			"новое бурение после загрузки снова записывается (got %d)" % main.save_manager.get_level_delta_count(1))
		ck(_density(wm, ctrl_cell.x, ctrl_cell.y) < ISO, "новая выработка реально прокопана")

		DirAccess.remove_absolute("user://saves/%s.json" % TEST_SLOT)
		print("RESULT checks=%d fails=%d" % [checks, fails])
		return true

	# страховка: не зависать, если фаза не дошла до конца
	if Time.get_ticks_msec() - started_ms > 90000:
		ck(false, "таймаут, фаза=%s lvl=%d" % [phase, main.current_level])
		print("RESULT checks=%d fails=%d" % [checks, fails])
		return true

	return false