extends SceneTree
# Синхронизация визуала руды и её сбора: пока кристаллы видны (density >= ISO_LEVEL),
# руда начисляется; после визуального выкапывания (density < ISO_LEVEL) — уже нет.
# Запуск: godot --headless --path <proj> --script res://tests/ore_sync_check.gd

var checks: int = 0
var fails: int = 0


func ck(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  OK   ", label)
	else:
		fails += 1
		print("  FAIL ", label)


func _initialize() -> void:
	var CD = preload("res://scripts/world/chunk_data.gd")
	var CM = preload("res://scripts/world/chunk_mesher.gd")
	var WM = preload("res://scripts/world/world_manager.gd")

	var gdb: Node = root.get_node_or_null("GameDB")
	if gdb != null and (gdb.items_db as Dictionary).is_empty():
		gdb.reload_all()

	# ── 1. Уже выкопанный узел (density < ISO) руды не даёт ─────
	var wm: WorldManager = WM.new()
	wm.set_level_and_seed(1, 424242)
	var data: ChunkData = wm._get_or_create_data(Vector2i(0, 0))
	_fill_rock(data, 2, 12, CD.MaterialType.ROCK)
	data.set_density(6, 6, 120)
	data.set_material(6, 6, CD.MaterialType.ORE_LUMIT)

	var res1: Dictionary = wm.apply_brush(Vector3(6.0, 0.0, 6.0), 0.9, -400.0, -1, true, true)
	var ore1: Dictionary = res1.get("ore_collected", {})
	ck(ore1.is_empty(), "узел density=120 (< ISO) не даёт руды: %s" % str(ore1))
	ck(data.get_density(6, 6) < ChunkData.ISO_LEVEL,
		"сглаживание плотности пустого узла продолжается (density=%d)" % data.get_density(6, 6))

	# Материал руды в пустом узле не должен считаться рудой и блокировать канистру
	data.set_density(7, 7, 120)
	data.set_material(7, 7, CD.MaterialType.ORE_LUMIT)
	var res1b: Dictionary = wm.apply_brush(Vector3(7.0, 0.0, 7.0), 0.9, -400.0, -1, true, false)
	ck(not bool(res1b.get("blocked_ore", false)),
		"мягкий рудный узел не помечается как руда для blocked_ore")
	ck((res1b.get("ore_collected", {}) as Dictionary).is_empty(),
		"и руды с мягкого узла не начисляется")
	wm.free()

	# ── 2. Твёрдая руда: 200 -> 128 даёт руду, 127 -> 0 уже нет ──
	var wm2: WorldManager = WM.new()
	wm2.set_level_and_seed(1, 424242)
	var data2: ChunkData = wm2._get_or_create_data(Vector2i(0, 0))
	_fill_rock(data2, 2, 12, CD.MaterialType.ROCK)
	data2.set_density(6, 6, 200)
	data2.set_material(6, 6, CD.MaterialType.ORE_LUMIT)

	# 252 / 3.5 (твёрдость люмита) = ровно 72 единицы за удар
	var res2: Dictionary = wm2.apply_brush(Vector3(6.0, 0.0, 6.0), 0.9, -252.0, -1, true, true)
	var ore2: Dictionary = res2.get("ore_collected", {})
	ck(data2.get_density(6, 6) == ChunkData.ISO_LEVEL,
		"удар снял твёрдую часть 200 -> 128 (density=%d)" % data2.get_density(6, 6))
	ck(float(ore2.get(CD.MaterialType.ORE_LUMIT, 0.0)) > 0.0,
		"руда за твёрдую часть зачислена: %s" % str(ore2))

	# Имитируем сглаживание Marching Squares: узел уже визуально пуст
	data2.set_density(6, 6, ChunkData.ISO_LEVEL - 1)
	var res3: Dictionary = wm2.apply_brush(Vector3(6.0, 0.0, 6.0), 0.9, -400.0, -1, true, true)
	var ore3: Dictionary = res3.get("ore_collected", {})
	ck(ore3.is_empty(), "повторный удар 127 -> 0 не добавляет руды: %s" % str(ore3))
	wm2.free()

	# ── 3. Мешер: приоритет руды у сегмента стены ───────────────
	var md: ChunkData = CD.new(Vector2i(0, 0))
	md.set_density(0, 0, 255)
	md.set_material(0, 0, CD.MaterialType.ROCK)
	md.set_density(1, 0, 255)
	md.set_material(1, 0, CD.MaterialType.ORE_LUMIT)
	md.set_density(1, 1, 255)
	md.set_material(1, 1, CD.MaterialType.HARD_ROCK)
	ck(CM._get_segment_material(md, 0, 0, 0, 1) == CD.MaterialType.ORE_LUMIT,
		"сегмент стены берёт руду, пока рудный угол твёрдый")
	md.set_density(1, 0, ChunkData.ISO_LEVEL - 1)
	ck(CM._get_segment_material(md, 0, 0, 0, 1) != CD.MaterialType.ORE_LUMIT,
		"мягкий рудный угол больше не красит сегмент рудой")

	# ── 4. Независимая работа дезинтегратора без одного из контейнеров ──
	# Есть бак шлака, нет канистры руды: порода снимается, руда не трогается.
	var wm3: WorldManager = WM.new()
	wm3.set_level_and_seed(1, 424242)
	var data3: ChunkData = wm3._get_or_create_data(Vector2i(0, 0))
	_fill_rock(data3, 2, 13, CD.MaterialType.ROCK)
	data3.set_material(6, 6, CD.MaterialType.ORE_LUMIT)
	var ore_d3: Dictionary = {}
	var res3a: Dictionary = wm3.apply_brush(Vector3(6.0, 0.0, 6.0), 1.2, -300.0, -1, true, false)
	ore_d3 = res3a.get("ore_collected", {})
	ck(int(res3a.get("rock_removed", 0)) > 0,
		"без канистры руды: порода снимается (rock_removed=%d)" % int(res3a.get("rock_removed", 0)))
	ck(ore_d3.is_empty(), "без канистры руды: ore_collected пуст %s" % str(ore_d3))
	ck(bool(res3a.get("blocked_ore", false)), "без канистры руды: blocked_ore = true")
	ck(not bool(res3a.get("blocked_rock", false)),
		"без канистры руды: blocked_rock = false (порода копается)")
	ck(data3.get_material(6, 6) == CD.MaterialType.ORE_LUMIT \
		and data3.get_density(6, 6) >= ChunkData.ISO_LEVEL,
		"без канистры руды: узел руды не тронут (density=%d)" % data3.get_density(6, 6))
	wm3.free()

	# Есть канистра руды, нет бака шлака: руда снимается, порода не трогается.
	var wm4: WorldManager = WM.new()
	wm4.set_level_and_seed(1, 424242)
	var data4: ChunkData = wm4._get_or_create_data(Vector2i(0, 0))
	_fill_rock(data4, 2, 13, CD.MaterialType.ROCK)
	data4.set_material(6, 6, CD.MaterialType.ORE_LUMIT)
	var res4: Dictionary = wm4.apply_brush(Vector3(6.0, 0.0, 6.0), 1.2, -300.0, -1, false, true)
	var ore_d4: Dictionary = res4.get("ore_collected", {})
	ck(int(res4.get("rock_removed", 0)) == 0,
		"без бака шлака: порода не снимается (rock_removed=%d)" % int(res4.get("rock_removed", 0)))
	ck(float(ore_d4.get(CD.MaterialType.ORE_LUMIT, 0.0)) > 0.0,
		"без бака шлака: руда добывается %s" % str(ore_d4))
	ck(bool(res4.get("blocked_rock", false)), "без бака шлака: blocked_rock = true")
	ck(not bool(res4.get("blocked_ore", false)),
		"без бака шлака: blocked_ore = false (руда копается)")
	ck(data4.get_material(6, 5) == CD.MaterialType.ROCK and data4.get_density(6, 5) >= ChunkData.ISO_LEVEL,
		"без бака шлака: соседняя порода не тронута (density=%d)" % data4.get_density(6, 5))
	wm4.free()

	# Ни одного контейнера: бур не копает вообще.
	var wm5: WorldManager = WM.new()
	wm5.set_level_and_seed(1, 424242)
	var data5: ChunkData = wm5._get_or_create_data(Vector2i(0, 0))
	_fill_rock(data5, 2, 13, CD.MaterialType.ROCK)
	data5.set_material(6, 6, CD.MaterialType.ORE_LUMIT)
	var res5: Dictionary = wm5.apply_brush(Vector3(6.0, 0.0, 6.0), 1.2, -300.0, -1, false, false)
	ck(int(res5.get("rock_removed", 0)) == 0 and (res5.get("ore_collected", {}) as Dictionary).is_empty(),
		"нет обоих контейнеров: ничего не выкопано")
	ck(bool(res5.get("blocked_rock", false)) and bool(res5.get("blocked_ore", false)),
		"нет обоих контейнеров: blocked_rock и blocked_ore истинны")
	ck(data5.get_density(6, 6) >= ChunkData.ISO_LEVEL,
		"нет обоих контейнеров: плотность не снята (density=%d)" % data5.get_density(6, 6))
	wm5.free()

	print("RESULT checks=%d fails=%d" % [checks, fails])
	quit(1 if fails > 0 else 0)


func _fill_rock(data: ChunkData, x0: int, x1: int, mat: int) -> void:
	for lx in range(x0, x1):
		for lz in range(x0, x1):
			data.set_density(lx, lz, 255)
			data.set_material(lx, lz, mat)
