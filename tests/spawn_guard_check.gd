extends SceneTree
# Проверка, что выкопанный тоннель не открывает «спящие» точки спавна монстров:
# после перезагрузки чанка в прокопанных клетках не появляются новые враги.

const CD = preload("res://scripts/world/chunk_data.gd")

var main: Node = null
var t: int = 0
var checks: int = 0
var fails: int = 0
var phase: String = ""
var started_ms: int = 0

var target_coord: Vector2i = Vector2i.ZERO
var dug_cells: Array[Vector2i] = []
var enemies_before: int = 0

const TEST_SLOT: String = "__spawn_test"


func ck(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  OK   ", label)
	else:
		fails += 1
		print("  FAIL ", label)


func _initialize() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	started_ms = Time.get_ticks_msec()


func _near_dug(pos: Vector3, dist: float) -> bool:
	for c in dug_cells:
		if Vector2(pos.x - float(c.x), pos.z - float(c.y)).length() <= dist:
			return true
	return false


func _physics_process(_delta: float) -> bool:
	t += 1
	if t < 5:
		return false

	if t == 5:
		main.save_manager.create_new_game(TEST_SLOT, 246810)
		main.save_menu.visible = false
		main._enter_level_session(1)
		phase = "mine"
		return false

	if main._is_transitioning:
		return false

	if phase == "mine" and main.current_level == 1 and main.world_manager != null:
		phase = "mine_done"
		var wm = main.world_manager

		# чанк с врагами, максимально далеко от лифта (за пределами ENEMY_SAFE_RADIUS)
		var best_dist: float = 0.0
		for coord in wm._chunk_enemies.keys():
			if (wm._chunk_enemies[coord] as Array).is_empty():
				continue
			var center := Vector2(float(coord.x * CD.CHUNK_SIZE + 8), float(coord.y * CD.CHUNK_SIZE + 8))
			if center.length() > best_dist:
				best_dist = center.length()
				target_coord = coord
		ck(target_coord != Vector2i.ZERO and best_dist > 30.0,
			"выбран чанк с врагами в %.0f м от лифта: %s" % [best_dist, str(target_coord)])
		if target_coord == Vector2i.ZERO:
			main._enter_level_session(0)
			return false

		enemies_before = (wm._chunk_enemies[target_coord] as Array).size()
		ck(enemies_before > 0, "в чанке до копания %d врагов" % enemies_before)

		# прокапываем прямую линию из 5 клеток внутри этого чанка
		var ox: int = target_coord.x * CD.CHUNK_SIZE
		var oz: int = target_coord.y * CD.CHUNK_SIZE
		for i in range(5):
			var cell := Vector2i(ox + 4 + i, oz + 6)
			dug_cells.append(cell)
			for k in range(3):
				wm.apply_brush(Vector3(float(cell.x), 0.0, float(cell.y)), 1.35, -300.0, -1, true, true)
		ck(wm.get_delta_cell_count() > 0, "клетки копания помечены (%d клеток)" % wm.get_delta_cell_count())

		var data: ChunkData = wm._get_or_create_data(target_coord)
		var center_cell: Vector2i = dug_cells[2]
		ck(data.get_density(center_cell.x - ox, center_cell.y - oz) < CD.ISO_LEVEL, "тоннель прокопан")
		ck(not wm._is_spawn_cell_ok(data, center_cell.x - ox, center_cell.y - oz, ox, oz),
			"клетка тоннеля запрещена для спавна (вне safe-radius, порода вокруг пустая)")

		# перезагружаем чанк: спавнер отработает заново по тем же точкам
		wm._unload_chunk(target_coord)
		wm._load_chunk(target_coord)
		var after: Array = wm._chunk_enemies.get(target_coord, [])
		ck(after.size() <= enemies_before, "врагов в чанке не стало больше (%d -> %d)" % [enemies_before, after.size()])

		var in_tunnel: int = 0
		for e in after:
			if is_instance_valid(e) and _near_dug(e.global_position, 1.6):
				in_tunnel += 1
		ck(in_tunnel == 0, "в прокопанном тоннеле не заспавнилось ни одного врага (got %d)" % in_tunnel)

		# контроль: до правки та же клетка была бы валидной — проверяем, что дело именно в дельтах
		var cells_copy: Dictionary = wm._delta_cells.duplicate(true)
		wm._delta_cells.clear()
		var would_spawn: bool = wm._is_spawn_cell_ok(data, center_cell.x - ox, center_cell.y - oz, ox, oz)
		wm._delta_cells = cells_copy
		ck(would_spawn, "без учёта дельт эта же клетка считается валидной (баг подтверждён и закрыт)")

		DirAccess.remove_absolute("user://saves/%s.json" % TEST_SLOT)
		print("RESULT checks=%d fails=%d" % [checks, fails])
		return true

	if Time.get_ticks_msec() - started_ms > 90000:
		ck(false, "таймаут, фаза=%s lvl=%d" % [phase, main.current_level])
		print("RESULT checks=%d fails=%d" % [checks, fails])
		return true

	return false
