extends SceneTree
# Проверка почанкового неровного пола шахты: слой высот floor_height,
# ровная площадка бур-лифта, утопленные русла рек/озёр, коллизия пола на слое
# Floor и отключение старой плоской плоскости в mine_level.tscn.
# Запуск: godot --headless --path <proj> --script res://tests/uneven_floor_check.gd

const SEED: int = 424242
const SCAN_CHUNKS: int = 5

var _checks: int = 0
var _fails: int = 0
var _stage: int = 0


func ck(cond: bool, label: String) -> void:
	_checks += 1
	if cond:
		print("  OK   ", label)
	else:
		_fails += 1
		print("  FAIL ", label)


func _initialize() -> void:
	# GameDB заполняет словари в _ready(), поэтому генерацию гоняем в _process.
	_stage = 0


func _process(_delta: float) -> bool:
	if _stage != 0:
		return false
	_stage = 1
	_flat_lift_pad()
	_relief_outside_lift()
	_flooded_basins()
	_chunk_node_floor_body()
	_mine_level_scene()
	_entity_spawns_follow_relief()
	print("")
	print("Проверок: %d, провалов: %d" % [_checks, _fails])
	print("ALL CHECKS PASSED" if _fails == 0 else "FAILED CHECKS: %d" % _fails)
	quit(1 if _fails > 0 else 0)
	return false


func _make_world(lvl: int = 1) -> WorldManager:
	var wm := WorldManager.new()
	root.add_child(wm)
	wm.set_level_and_seed(lvl, SEED)
	return wm


func _dispose_world(wm: WorldManager) -> void:
	root.remove_child(wm)
	wm.free()


# ── 1. Площадка бур-лифта строго горизонтальна ────────────────
func _flat_lift_pad() -> void:
	print("── Площадка бур-лифта ───────────────────────")
	var wm := _make_world(1)
	# Слой высот живёт в данных чанка и заполнен при генерации.
	var data0: ChunkData = wm._get_or_create_data(Vector2i(0, 0))
	var arr_ok: bool = data0.floor_height.size() == ChunkData.GRID_SIZE * ChunkData.GRID_SIZE
	ck(arr_ok, "ChunkData.floor_height = 17x17 (%d значений)" % data0.floor_height.size())

	var max_abs: float = 0.0
	var samples: int = 0
	for i in range(-40, 41):
		for j in range(-40, 41):
			var p := Vector3(float(i) * 0.1, 0.0, float(j) * 0.1)
			if Vector2(p.x, p.z).length() > 5.0:
				continue
			samples += 1
			max_abs = maxf(max_abs, absf(wm.get_floor_height_at(p)))
	ck(samples > 0 and max_abs <= 0.0001, "в зоне лифта (r < 5 м) пол плоский: max|h| = %.4f м" % max_abs)

	# Край площадки: рельеф ещё не выходит за пределы плавного перехода.
	var edge: float = absf(wm.get_floor_height_at(Vector3(5.79, 0.0, 0.0)))
	ck(edge < 0.02, "на границе площадки (5.79 м) рельеф ещё 0.0 (%.4f)" % edge)
	_dispose_world(wm)


# ── 2. За стартовой зоной реальный, но плавный рельеф ─────────
func _relief_outside_lift() -> void:
	print("── Рельеф за площадкой ──────────────────────")
	var wm := _make_world(1)
	for cz in range(-SCAN_CHUNKS, SCAN_CHUNKS + 1):
		for cx in range(-SCAN_CHUNKS, SCAN_CHUNKS + 1):
			wm._get_or_create_data(Vector2i(cx, cz))

	var h_min: float = 99.0
	var h_max: float = -99.0
	var samples: int = 0
	var max_step: float = 0.0
	var max_step_at: String = ""
	var limit: int = SCAN_CHUNKS * ChunkData.CHUNK_SIZE
	for gz in range(-limit, limit + 1):
		for gx in range(-limit, limit + 1):
			var r: float = Vector2(float(gx), float(gz)).length()
			if r < 12.0 or r > float(limit) - 1.0:
				continue
			var h: float = wm.get_floor_height_at(Vector3(float(gx), 0.0, float(gz)))
			h_min = minf(h_min, h)
			h_max = maxf(h_max, h)
			samples += 1
			# Соседние узлы: обрывов больше 0.45 м быть не должно.
			var h_next: float = wm.get_floor_height_at(Vector3(float(gx + 1), 0.0, float(gz)))
			var step: float = absf(h_next - h)
			if step > max_step:
				max_step = step
				max_step_at = "(%d, %d)" % [gx, gz]
	print("    высота пола: %.2f .. %.2f м, макс. шаг %.3f м %s" % [h_min, h_max, max_step, max_step_at])
	ck(samples > 0, "за пределами стартовой зоны есть узлы (%d)" % samples)
	ck(h_max - h_min > 0.25, "рельеф реально неровный: разброс %.2f м (> 0.25)" % (h_max - h_min))
	ck(max_step < 0.45, "без резких обрывов: макс. шаг < 0.45 м (%.3f)" % max_step)
	# Волны пещерного пола ±0.45 м, плюс утопленная чаша до -0.36 м в руслах.
	ck(h_min > -0.85 and h_max < 0.45, "волны ±0.45 м и чаша -0.36 м: %.2f..%.2f" % [h_min, h_max])
	_dispose_world(wm)


# ── 3. Русла рек/озёр утоплены относительно берега ────────────
func _flooded_basins() -> void:
	print("── Утопленные чаши рек и озёр ───────────────")
	var wm := _make_world(1)
	var wet_dry_sum: float = 0.0
	var wet_dry_pairs: int = 0
	var wet_below_dry: int = 0
	var wet_total: int = 0
	var deep_cells: int = 0

	for cz in range(-SCAN_CHUNKS, SCAN_CHUNKS + 1):
		for cx in range(-SCAN_CHUNKS, SCAN_CHUNKS + 1):
			var data: ChunkData = wm._get_or_create_data(Vector2i(cx, cz))
			var ox: int = cx * ChunkData.CHUNK_SIZE
			var oz: int = cz * ChunkData.CHUNK_SIZE
			for gz in range(ChunkData.GRID_SIZE):
				for gx in range(ChunkData.GRID_SIZE):
					var wx: int = ox + gx
					var wz: int = oz + gz
					if Vector2(float(wx), float(wz)).length() < 12.0:
						continue
					var lvl: int = data.get_liquid_level(gx, gz)
					var here: float = wm.get_floor_height_at(Vector3(float(wx), 0.0, float(wz)))
					if lvl >= 18:
						deep_cells += 1
					if lvl < 60:
						continue
					wet_total += 1
					# Сухая порода рядом (шаг 1 м в 4 стороны).
					var dry_sum: float = 0.0
					var dry_n: int = 0
					for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
						var nx: int = wx + d.x
						var nz: int = wz + d.y
						var liq: Dictionary = wm.peek_liquid_at(Vector3(float(nx), 0.0, float(nz)))
						if float(liq.get("level", 0.0)) >= 0.05:
							continue
						dry_sum += wm.get_floor_height_at(Vector3(float(nx), 0.0, float(nz)))
						dry_n += 1
					if dry_n == 0:
						continue
					wet_dry_sum += (dry_sum / float(dry_n)) - here
					wet_dry_pairs += 1
					if here < (dry_sum / float(dry_n)) - 0.02:
						wet_below_dry += 1

	var avg_drop: float = 0.0 if wet_dry_pairs == 0 else wet_dry_sum / float(wet_dry_pairs)
	print("    мокрых клеток: %d, пар с сухим берегом: %d, дно ниже берега в %d, средний перепад %.3f м" % [
		wet_total, wet_dry_pairs, wet_below_dry, avg_drop])
	ck(wet_total > 0, "найдена вода/озеро для проверки чаши (%d клеток)" % wet_total)
	ck(deep_cells > 0, "клетки с уровнем >= 18 (утопленный порог) есть (%d)" % deep_cells)
	ck(wet_dry_pairs > 0 and wet_below_dry * 10 >= wet_dry_pairs * 8,
		"в 80%% мокрых клеток дно ниже сухого берега (%d из %d)" % [wet_below_dry, wet_dry_pairs])
	ck(avg_drop > 0.10, "дна рек/озёр утоплены относительно берега (%.3f м)" % avg_drop)
	_dispose_world(wm)


# ── 4. Пол чанка: тело на слое Floor и настоящая коллизия ─────
func _chunk_node_floor_body() -> void:
	print("── Пол чанка: коллизия и меш ────────────────")
	var wm := _make_world(1)
	var data: ChunkData = wm._get_or_create_data(Vector2i(1, 1))
	var node := ChunkNode.new()
	root.add_child(node)
	node.rebuild(data, wm._cave_noise, wm.wall_material, wm.liquid_material, wm.biome, wm._floor_mat)

	ck(node.floor_body != null, "у чанка есть floor_body")
	if node.floor_body != null:
		ck(node.floor_body.collision_layer == 2 and node.floor_body.collision_mask == 0,
			"floor_body на слое Floor (layer=%d, mask=%d)" % [node.floor_body.collision_layer, node.floor_body.collision_mask])
	var shape := node.floor_collision_shape.shape as ConcavePolygonShape3D
	ck(shape != null, "коллизия пола — ConcavePolygonShape3D (%s)" % (shape.get_class() if shape else "нет"))
	if shape != null:
		var faces: PackedVector3Array = shape.get_faces()
		ck(faces.size() == ChunkData.CHUNK_SIZE * ChunkData.CHUNK_SIZE * 6,
			"512 треугольников пола = %d вершин (%d)" % [ChunkData.CHUNK_SIZE * ChunkData.CHUNK_SIZE * 6, faces.size()])
		# Jolt: лицевая сторона коллизии — обход по часовой сверху. Берём
		# треугольник с заметным наклоном и проверяем нормаль (v1-v0)x(v2-v0).
		var up_faces: int = 0
		var down_faces: int = 0
		for i in range(0, faces.size(), 3):
			var n: Vector3 = (faces[i + 1] - faces[i]).cross(faces[i + 2] - faces[i])
			if n.y > 0.0:
				up_faces += 1
			else:
				down_faces += 1
		ck(up_faces == 0 and down_faces > 0,
			"все грани коллизии ориентированы лицевой стороной вверх (%d сверху, %d снизу)" % [up_faces, down_faces])

	var mesh := node.floor_mesh_instance.mesh as ArrayMesh
	ck(mesh != null and mesh.get_surface_count() == 1, "меш пола построен (%s)" % (mesh.get_class() if mesh else "нет"))
	if mesh != null and mesh.get_surface_count() > 0:
		var arrays: Array = mesh.surface_get_arrays(0)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var norms: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		ck(verts.size() == ChunkData.CHUNK_SIZE * ChunkData.CHUNK_SIZE * 6, "512 треугольников в меше (%d вершин)" % verts.size())
		ck(norms.size() == verts.size(), "у каждой вершины есть нормаль")
		var bad_normals: int = 0
		for n: Vector3 in norms:
			if n.y <= 0.0:
				bad_normals += 1
		ck(bad_normals == 0, "все нормали пола смотрят вверх (%d плохих)" % bad_normals)
		var outside: int = 0
		for v: Vector3 in verts:
			if v.x < -0.001 or v.x > float(ChunkData.CHUNK_SIZE) + 0.001 \
				or v.z < -0.001 or v.z > float(ChunkData.CHUNK_SIZE) + 0.001:
				outside += 1
		ck(outside == 0, "все вершины пола внутри чанка (%d вне)" % outside)

	# Материал пола из MineFloor доходит до чанка.
	if wm._floor_mat != null:
		ck(node.floor_mesh_instance.material_override == wm._floor_mat, "меш пола получает материал пола уровня")
	else:
		ck(true, "материал пола не задан (headless-мир без сцены)")

	# Стык чанков: высота на общей границе одинакова с обеих сторон.
	var data_e: ChunkData = wm._get_or_create_data(Vector2i(2, 1))
	var left_h: float = data.get_floor_height(ChunkData.CHUNK_SIZE, 5)
	var right_h: float = data_e.get_floor_height(0, 5)
	ck(is_equal_approx(left_h, right_h), "граница чанков стыкуется по высоте (%.4f == %.4f)" % [left_h, right_h])

	node.queue_free()
	_dispose_world(wm)


# ── 5. Сцена шахты: старая плоскость скрыта и опущена ────────
func _mine_level_scene() -> void:
	print("── Сцена шахты: плоский пол выключен ────────")
	var scene: PackedScene = load("res://scenes/mine_level.tscn")
	ck(scene != null, "mine_level.tscn загружается")
	if scene == null:
		return
	var lvl: Node = scene.instantiate()
	root.add_child(lvl)
	var floor_mesh: MeshInstance3D = lvl.get_node_or_null("MineFloor/MineFloorMesh") as MeshInstance3D
	var floor_body: Node3D = lvl.get_node_or_null("MineFloor") as Node3D
	ck(floor_mesh != null and not floor_mesh.visible, "старая плоская плоскость пола скрыта")
	if floor_mesh != null:
		ck(floor_mesh.get_surface_override_material(0) is ShaderMaterial,
			"материал cave_floor.gdshader остался на плоскости (источник для чанков)")
	ck(floor_body != null and is_equal_approx(floor_body.position.y, -5.0),
		"страховочная MineFloor опущена на y = -5 (%.2f)" % (floor_body.position.y if floor_body else 0.0))
	var col: CollisionShape3D = lvl.get_node_or_null("MineFloor/MineFloorCollision") as CollisionShape3D
	ck(col != null and col.shape is WorldBoundaryShape3D, "страховочная WorldBoundaryShape3D на месте")

	var wm: WorldManager = lvl.get_node_or_null("WorldManager") as WorldManager
	ck(wm != null and wm._floor_mat != null, "WorldManager получил материал пола уровня")
	ck(wm == null or (wm.get_floor_node() == floor_mesh), "WorldManager знает про носитель материала")
	lvl.queue_free()


# ── 6. Спавн сущностей садится на рельеф ─────────────────────
func _entity_spawns_follow_relief() -> void:
	print("── Спавн на рельефе ─────────────────────────")
	var wm := _make_world(1)
	for cz in range(-2, 3):
		for cx in range(-2, 3):
			wm._get_or_create_data(Vector2i(cx, cz))

	# Точка с заметным рельефом (не площадка лифта).
	var spot := Vector3(28.0, 0.0, 17.0)
	var fy: float = wm.get_floor_height_at(spot)
	ck(absf(fy) > 0.001, "в (28, 17) пол не на нуле (%.3f м)" % fy)

	var e: EnemyBase = wm.spawn_enemy_at(spot, "relief_probe", "cave_mite")
	ck(e != null, "враг создан для проверки спавна")
	if e != null:
		ck(is_equal_approx(e.position.y, fy + e.spawn_height),
			"враг стоит на рельефе: y = %.3f (пол %.3f + спавн %.2f)" % [e.position.y, fy, e.spawn_height])
		e.queue_free()

	var chip = wm.spawn_ore_chip_pickup(Vector3(spot.x, fy, spot.z), ChunkData.MaterialType.ORE_LUMIT, Vector3.RIGHT)
	if chip != null:
		var terrain: float = wm.get_floor_height_at(chip.global_position)
		ck(chip.global_position.y >= terrain + 0.2,
			"осколок руды над полом: y = %.2f, пол %.2f" % [chip.global_position.y, terrain])
		chip.queue_free()
	else:
		ck(true, "осколок руды не создан (всё занято породой — допустимо)")

	# Предмет со старого плоского сейва не проваливается под пол.
	wm.restore_level_entities({
		"dead_spawns": [],
		"corpses": [],
		"pickups": [],
	})
	wm.restore_flare_markers([{"x": spot.x, "y": 0.08, "z": spot.z, "rx": 0.0, "ry": 0.0, "rz": 0.0}])
	var lifted: bool = false
	for f in wm._spent_flares:
		if is_instance_valid(f):
			lifted = f.global_position.y >= wm.get_floor_height_at(f.global_position) + 0.05
	ck(lifted, "гильза файера из старого сейва поднята на рельеф")

	_dispose_world(wm)
