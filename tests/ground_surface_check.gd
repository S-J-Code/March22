extends SceneTree
# Единый детектор покрытия под ногами: поле, жидкости без генерации чанков,
# соответствие маски шейдера, звуковые ID и бесконечный пол уровня.
# Запуск: godot --headless --path <proj> --script res://tests/ground_surface_check.gd

var checks: int = 0
var fails: int = 0

const ALL_STEP_IDS: Array[String] = ["step_rock", "step_dirt", "step_slime", "step_water", "step_lava"]
const ALL_DROP_IDS: Array[String] = ["drop_rock", "drop_dirt", "drop_slime", "drop_water", "drop_lava"]


func ck(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  OK   ", label)
	else:
		fails += 1
		print("  FAIL ", label)


func _initialize() -> void:
	_run()


func _run() -> void:
	await process_frame
	_test_field()
	_test_texture_matches_field()
	await _test_liquids_without_generation()
	_test_sound_ids()
	_test_floor_scene()
	print("RESULT checks=%d fails=%d" % [checks, fails])
	quit()


# ── 1. Поле покрытия: детерминизм, периодичность, оба сухих типа ──
func _test_field() -> void:
	var v1: float = GroundSurface.surface_noise(12.5, -30.25)
	var v2: float = GroundSurface.surface_noise(12.5, -30.25)
	ck(is_equal_approx(v1, v2), "поле покрытия детерминировано (%.4f)" % v1)
	ck(not is_equal_approx(GroundSurface.surface_noise(12.5, -30.25), GroundSurface.surface_noise(12.5 + 37.0, -30.25)),
		"поле меняется от координат")
	# Тайл: значение повторяется через TILE_SIZE — маска шейдера (repeat_enable) сходится без разрывов
	var dx: float = GroundSurface.TILE_SIZE
	ck(is_equal_approx(GroundSurface.surface_noise(3.0, 7.0), GroundSurface.surface_noise(3.0 + dx, 7.0 + dx)),
		"поле периодично с шагом тайла %.0f м" % dx)

	# Сухие покрытия без менеджера: уровень 1, пыль и камень должны оба встречаться
	var seen: Dictionary = {}
	for i in range(4000):
		var x: float = float(i % 70) * 3.7
		var z: float = float(i / 70) * 2.9
		seen[GroundSurface.detect_surface(Vector3(x, 0.0, z), null)] = true
	ck(seen.has(GroundSurface.SurfaceType.STONE), "без жидкости встречается твёрдый камень")
	ck(seen.has(GroundSurface.SurfaceType.DIRT_DUST), "без жидкости встречается грязь/пыль")
	ck(not seen.has(GroundSurface.SurfaceType.SLIME), "на уровне 1 слизи нет (только -2 и -5)")

	# Классификация строго по порогу поля (сдвиг маски уровня учитываем, как в детекторе)
	var th: float = GroundSurface.dust_threshold(1)
	var dust_pt: Vector2 = _find_point(th - 0.05, false)
	var stone_pt: Vector2 = _find_point(th + 0.05, true)
	ck(dust_pt.x != INF, "найдена точка ниже порога пыли")
	ck(stone_pt.x != INF, "найдена точка выше порога пыли")
	if dust_pt.x != INF:
		ck(GroundSurface.detect_surface(Vector3(dust_pt.x, 0.0, dust_pt.y), null) == GroundSurface.SurfaceType.DIRT_DUST,
			"ниже порога — грязь (шум %.3f < %.2f)" % [_field(dust_pt.x, dust_pt.y, 1, 12345), th])
	if stone_pt.x != INF:
		ck(GroundSurface.detect_surface(Vector3(stone_pt.x, 0.0, stone_pt.y), null) == GroundSurface.SurfaceType.STONE,
			"выше порога — камень (шум %.3f > %.2f)" % [_field(stone_pt.x, stone_pt.y, 1, 12345), th])

	# Уровень -2: тот же шум, но высокие значения дают слизь
	var wm := WorldManager.new()
	wm.current_level = 2
	root.add_child(wm)
	var slime_pt: Vector2 = _find_point(GroundSurface.slime_threshold(2) + 0.05, true, 2)
	var slime_pt5: Vector2 = _find_point(GroundSurface.slime_threshold(5) + 0.05, true, 5)
	if slime_pt.x != INF:
		ck(GroundSurface.detect_surface(Vector3(slime_pt.x, 0.0, slime_pt.y), wm) == GroundSurface.SurfaceType.SLIME,
			"уровень 2: высокий шум — слизь (%.3f > %.2f)" % [_field(slime_pt.x, slime_pt.y, 2, 12345), GroundSurface.slime_threshold(2)])
	else:
		ck(false, "найдена точка выше порога слизи")
	wm.current_level = 1
	if slime_pt.x != INF:
		ck(GroundSurface.detect_surface(Vector3(slime_pt.x, 0.0, slime_pt.y), wm) != GroundSurface.SurfaceType.SLIME,
			"на уровне 1 та же точка — не слизь (уровень 1 вообще без слизи)")
	wm.current_level = 5
	if slime_pt5.x != INF:
		ck(GroundSurface.detect_surface(Vector3(slime_pt5.x, 0.0, slime_pt5.y), wm) == GroundSurface.SurfaceType.SLIME,
			"уровень 5 тоже со слизью/спорами (%.3f > %.2f)" % [_field(slime_pt5.x, slime_pt5.y, 5, 12345), GroundSurface.slime_threshold(5)])
	else:
		ck(false, "найдена точка слизи для уровня 5")
	# Сдвиг маски зависит от уровня: узор на каждом уровне свой
	var off1: Vector2 = GroundSurface.mask_offset(1, 424242)
	var off2: Vector2 = GroundSurface.mask_offset(2, 424242)
	ck(not is_equal_approx(off1.x, off2.x), "сдвиг узора отличается по уровням (%.2f / %.2f)" % [off1.x, off2.x])
	wm.queue_free()


# Поле в мировых координатах так, как его видит детектор (со сдвигом маски уровня и сида)
func _field(x: float, z: float, level_num: int, world_seed: int) -> float:
	var off: Vector2 = GroundSurface.mask_offset(level_num, world_seed)
	return GroundSurface.surface_noise(x + off.x, z + off.y)


# Ищем точку поля заведомо выше/ниже порога (детерминированный перебор, без RNG)
func _find_point(target: float, want_above: bool, level_num: int = 1, world_seed: int = 12345) -> Vector2:
	for i in range(40000):
		var x: float = float(i % 200) * 1.7
		var z: float = float(i / 200) * 1.7
		var v: float = _field(x, z, level_num, world_seed)
		if want_above and v > target + 0.02:
			return Vector2(x, z)
		if not want_above and v < target - 0.02:
			return Vector2(x, z)
	return Vector2(INF, INF)


# ── 2. Маска шейдера == поле звука (та же математика) ──
func _test_texture_matches_field() -> void:
	var tex: Texture2D = GroundSurface.ensure_mask_texture()
	ck(tex != null, "маска покрытия сгенерирована")
	if tex == null:
		return
	ck(tex.get_width() == GroundSurface.MASK_RES and tex.get_height() == GroundSurface.MASK_RES,
		"маска %dx%d" % [tex.get_width(), tex.get_height()])
	var img: Image = tex.get_image()
	ck(img != null and not img.is_empty(), "маска читается как изображение")
	if img == null:
		return
	var step: float = GroundSurface.TILE_SIZE / float(GroundSurface.MASK_RES)
	var worst: float = 0.0
	for j in range(0, GroundSurface.MASK_RES, 7):
		for i in range(0, GroundSurface.MASK_RES, 5):
			var field: float = GroundSurface.surface_noise((float(i) + 0.5) * step, (float(j) + 0.5) * step)
			var texel: float = img.get_pixel(i, j).r
			worst = maxf(worst, absf(field - texel))
	ck(worst < 0.002, "тексель маски совпадает с полем звука (макс. расхождение %.5f)" % worst)

	# Пороги и текстура уезжают в шейдер под теми же именами, что он объявляет
	var shader_text: String = ""
	var f: FileAccess = FileAccess.open("res://shaders/cave_floor.gdshader", FileAccess.READ)
	if f != null:
		shader_text = f.get_as_text()
		f.close()
	for uniform_name in ["ground_mask_tex", "ground_mask_tile", "ground_mask_offset",
			"ground_dust_threshold", "ground_slime_threshold", "ground_slime_on"]:
		ck(shader_text.contains("uniform") and shader_text.contains(uniform_name),
			"шейдер пола объявляет %s (рисует по той же маске)" % uniform_name)
	ck(shader_text.contains("repeat_enable"), "маска в шейдере зациклена (repeat_enable) — швов нет")


# ── 3. Жидкости + запрет генерации чанков ──
func _test_liquids_without_generation() -> void:
	var wm := WorldManager.new()
	wm.current_level = 1
	wm.world_seed = 777001
	root.add_child(wm)
	await process_frame

	# Далёкая точка: чанков там нет, и появиться от шага/падения они не должны
	var before: int = wm.chunk_data_map.size()
	var far_pos := Vector3(9999.0, 0.0, -7777.0)
	var surf: int = GroundSurface.detect_surface(far_pos, wm)
	ck(wm.chunk_data_map.size() == before, "детектор покрытия не создаёт чанков (было %d, стало %d)" % [before, wm.chunk_data_map.size()])
	ck(surf == GroundSurface.SurfaceType.STONE or surf == GroundSurface.SurfaceType.DIRT_DUST,
		"в незагруженной зоне сухое покрытие без жидкостей")

	# Вливаем чанк (0,0) с водой и лавой в клетках — жидкость должна определяться
	var data := ChunkData.new(Vector2i(0, 0))
	data.liquid_type[data.get_index(2, 2)] = ChunkData.LiquidType.WATER
	data.liquid_level[data.get_index(2, 2)] = 200
	data.liquid_type[data.get_index(5, 2)] = ChunkData.LiquidType.LAVA
	data.liquid_level[data.get_index(5, 2)] = 255
	wm.chunk_data_map[Vector2i(0, 0)] = data

	ck(GroundSurface.detect_surface(Vector3(2.0, 0.0, 2.0), wm) == GroundSurface.SurfaceType.WATER,
		"вода (200/255) — покрытие WATER")
	ck(GroundSurface.detect_surface(Vector3(5.0, 0.0, 2.0), wm) == GroundSurface.SurfaceType.LAVA,
		"лава — покрытие LAVA")
	ck(GroundSurface.detect_surface(Vector3(9.0, 0.0, 9.0), wm) != GroundSurface.SurfaceType.WATER,
		"сухая клетка того же чанка — не вода")
	# Лужа ниже порога глубины не считается покрытием
	data.liquid_level[data.get_index(9, 9)] = 8
	data.liquid_type[data.get_index(9, 9)] = ChunkData.LiquidType.WATER
	ck(GroundSurface.detect_surface(Vector3(9.0, 0.0, 9.0), wm) != GroundSurface.SurfaceType.WATER,
		"тонкая плёнка воды (8/255) не меняет покрытие")

	# На базе (без менеджера) шаг тоже не падает
	ck(GroundSurface.detect_surface(Vector3(0.0, 0.0, 0.0), null) != GroundSurface.SurfaceType.WATER,
		"без world_manager покрытие определяется (база)")
	wm.queue_free()


# ── 4. Звуковые ID ──
func _test_sound_ids() -> void:
	ck(GroundSurface.get_step_sound_id(GroundSurface.SurfaceType.STONE) == "step_rock", "камень → step_rock")
	ck(GroundSurface.get_step_sound_id(GroundSurface.SurfaceType.DIRT_DUST) == "step_dirt", "грязь → step_dirt")
	ck(GroundSurface.get_step_sound_id(GroundSurface.SurfaceType.SLIME) == "step_slime", "слизь → step_slime")
	ck(GroundSurface.get_step_sound_id(GroundSurface.SurfaceType.WATER) == "step_water", "вода → step_water")
	ck(GroundSurface.get_step_sound_id(GroundSurface.SurfaceType.LAVA) == "step_lava", "лава → step_lava")
	ck(GroundSurface.get_drop_sound_id(GroundSurface.SurfaceType.STONE) == "drop_rock", "падение на камень → drop_rock")
	ck(GroundSurface.get_drop_sound_id(GroundSurface.SurfaceType.DIRT_DUST) == "drop_dirt", "падение в грязь → drop_dirt")
	ck(GroundSurface.get_drop_sound_id(GroundSurface.SurfaceType.SLIME) == "drop_slime", "падение в слизь → drop_slime")
	ck(GroundSurface.get_drop_sound_id(GroundSurface.SurfaceType.WATER) == "drop_water", "падение в воду → drop_water")
	ck(GroundSurface.get_drop_sound_id(GroundSurface.SurfaceType.LAVA) == "drop_lava", "падение в лаву → drop_lava")


# ── 5. Пол уровня: физика бесконечная, визуал 120x120 и едет за игроком ──
func _test_floor_scene() -> void:
	var scene: PackedScene = load("res://scenes/mine_level.tscn")
	ck(scene != null, "mine_level.tscn загружается")
	if scene == null:
		return
	var lvl: Node = scene.instantiate()
	root.add_child(lvl)
	var col: CollisionShape3D = lvl.get_node_or_null("MineFloor/MineFloorCollision") as CollisionShape3D
	ck(col != null and col.shape is WorldBoundaryShape3D, "коллайдер пола — бесконечная WorldBoundaryShape3D")
	if col != null and col.shape is WorldBoundaryShape3D:
		ck(is_equal_approx((col.shape as WorldBoundaryShape3D).plane.d, 0.0), "плоскость пола на y = 0")
	var mesh_inst: MeshInstance3D = lvl.get_node_or_null("MineFloor/MineFloorMesh") as MeshInstance3D
	ck(mesh_inst != null and mesh_inst.mesh is PlaneMesh, "визуал пола — PlaneMesh")
	if mesh_inst != null and mesh_inst.mesh is PlaneMesh:
		var pm: PlaneMesh = mesh_inst.mesh
		ck(is_equal_approx(pm.size.x, 120.0) and is_equal_approx(pm.size.y, 120.0), "плоскость пола 120x120 м")
	var mat: Material = mesh_inst.get_surface_override_material(0) if mesh_inst != null else null
	ck(mat is ShaderMaterial and (mat as ShaderMaterial).shader != null
		and str((mat as ShaderMaterial).shader.resource_path).ends_with("cave_floor.gdshader"),
		"пол рисуется cave_floor.gdshader")

	# WorldManager двигает визуал за игроком (узор в шейдере от world_pos — не плывёт)
	var wm: WorldManager = lvl.get_node_or_null("WorldManager") as WorldManager
	ck(wm != null, "у уровня есть WorldManager")
	if wm != null and mesh_inst != null:
		wm.set_floor_node(mesh_inst)
		wm.update_floor_follow(Vector3(37.0, 0.0, -14.0))
		ck(is_equal_approx(mesh_inst.global_position.x, 37.0) and is_equal_approx(mesh_inst.global_position.z, -14.0),
			"носитель материала пола следует за игроком (%.0f, %.0f)" % [mesh_inst.global_position.x, mesh_inst.global_position.z])
		ck(not mesh_inst.visible, "плоская плоскость скрыта: рисуется почанковый пол")
		# Страховочная плоскость опущена ниже рельефа (иначе не спуститься в русла).
		var mine_floor: Node3D = lvl.get_node_or_null("MineFloor") as Node3D
		ck(mine_floor != null and mine_floor.position.y < -4.0,
			"страховочная плоскость на y = %.1f, ниже низин" % (mine_floor.position.y if mine_floor else 0.0))
	lvl.queue_free()
