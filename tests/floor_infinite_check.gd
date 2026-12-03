extends SceneTree
# Проверка бесконечного пола подземного уровня: визуал едет за игроком,
# коллайдер — WorldBoundaryShape3D, рейкаст вниз попадает в пол на любой дистанции.

const FAR_POS: Vector3 = Vector3(250.0, 1.0, -300.0)
const FAR_POS_2: Vector3 = Vector3(-410.0, 1.0, 380.0)

var main: Node = null
var wm: WorldManager = null
var t: int = 0
var checks: int = 0
var fails: int = 0
var phase: String = ""
var started_ms: int = 0

const TEST_SLOT: String = "__floor_test"


func ck(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  OK   ", label)
	else:
		fails += 1
		print("  FAIL ", label)


func _ray_floor_y(pos: Vector3) -> float:
	# Старт над сушей, а не над утопленным руслом: рельеф до -0.72 м.
	var from := Vector3(pos.x, 2.0, pos.z)
	var to := Vector3(pos.x, -8.0, pos.z)
	var q := PhysicsRayQueryParameters3D.create(from, to, 2)   # маска: слой Floor
	var hit: Dictionary = root.world_3d.direct_space_state.intersect_ray(q)
	if hit.is_empty():
		return -999.0
	return float((hit["position"] as Vector3).y)


func _initialize() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	started_ms = Time.get_ticks_msec()


func _physics_process(_delta: float) -> bool:
	t += 1
	if t < 5:
		return false

	if t == 5:
		main.save_manager.create_new_game(TEST_SLOT, 515151)
		main.save_menu.visible = false
		main._enter_level_session(1)
		phase = "mine"
		return false

	if main._is_transitioning:
		return false

	if phase == "mine" and main.current_level == 1 and main.world_manager != null:
		phase = "mine_done"
		wm = main.world_manager
		var level = main.mine_level

		# ── A. Коллайдер пола бесконечный ──
		var floor_body := level.get_node_or_null("MineFloor") as StaticBody3D
		ck(floor_body != null, "пол подземного уровня существует")
		ck(floor_body.collision_layer == 2 and floor_body.collision_mask == 0,
			"пол на слое Floor (layer=%d, mask=%d)" % [floor_body.collision_layer, floor_body.collision_mask])
		var col := floor_body.get_node_or_null("MineFloorCollision") as CollisionShape3D
		ck(col != null and col.shape is WorldBoundaryShape3D,
			"коллайдер пола — WorldBoundaryShape3D (%s)" % (col.shape.get_class() if col else "нет"))

		# ── B. Визуал пола зарегистрирован и это плоскость 120x120 ──
		# Плоскость теперь только носитель материала пола: пол рендерится почанково
		# (ChunkNode.FloorMesh) по слою высот floor_height.
		var floor_mesh: MeshInstance3D = wm.get_floor_node()
		ck(floor_mesh != null and floor_mesh == level.get_node_or_null("MineFloor/MineFloorMesh"),
			"WorldManager знает про носитель материала пола")
		ck(floor_mesh != null and not floor_mesh.visible, "плоская плоскость скрыта (пол почанковый)")
		ck(floor_body.position.y < -4.0, "страховочный коллайдер опущен под низины (y=%.1f)" % floor_body.position.y)
		var pm := floor_mesh.mesh as PlaneMesh
		ck(pm != null, "носитель материала — PlaneMesh (%s)" % floor_mesh.mesh.get_class())
		ck(pm != null and is_equal_approx(pm.size.x, 120.0) and is_equal_approx(pm.size.y, 120.0),
			"размер плоскости 120x120 (%.0f x %.0f)" % [pm.size.x, pm.size.y])

		# ── C. Далёкая точка: чанки загружаются и дают настоящий пол ──
		main.player.global_position = FAR_POS
		wm.update_chunks_around([main.player.global_position], true)
		var chunk_node: ChunkNode = wm.active_chunks.get(Vector2i(floori(FAR_POS.x / 16.0), floori(FAR_POS.z / 16.0))) as ChunkNode
		ck(chunk_node != null and chunk_node.floor_body != null and chunk_node.floor_body.collision_layer == 2,
			"в дальнем чанке есть пол на слое Floor")
		if chunk_node != null:
			ck(chunk_node.floor_collision_shape.shape != null,
				"коллизия пола чанка populated (%s)" % (chunk_node.floor_collision_shape.shape.get_class() if chunk_node.floor_collision_shape.shape else "null"))
			var faces: PackedVector3Array = (chunk_node.floor_collision_shape.shape as ConcavePolygonShape3D).get_faces()
			var lo: Vector3 = faces[0]
			var hi: Vector3 = faces[0]
			for f: Vector3 in faces:
				lo = lo.min(f)
				hi = hi.max(f)
			ck(hi.x > 0.0 and hi.z > 0.0, "коллизия непустая и в координатах чанка (%.1f..%.1f, %.1f..%.1f)" % [lo.x, hi.x, lo.z, hi.z])
		await physics_frame
		var hit_y: float = _ray_floor_y(Vector3(FAR_POS.x, 0.0, FAR_POS.z))
		var expect_y: float = wm.get_floor_height_at(FAR_POS)
		ck(absf(hit_y - expect_y) < 0.05,
			"рейкаст из (250, 5, -300) попал в рельеф: y = %.2f (пол %.2f)" % [hit_y, expect_y])

		# ── D. Ещё дальше (другая сторона карты) ──
		main.player.global_position = FAR_POS_2
		wm.update_chunks_around([main.player.global_position], true)
		var hit_y2: float = _ray_floor_y(Vector3(FAR_POS_2.x, 0.0, FAR_POS_2.z))
		var expect_y2: float = wm.get_floor_height_at(FAR_POS_2)
		ck(absf(hit_y2 - expect_y2) < 0.05,
			"рейкаст из (-410, 5, 380) попал в рельеф: y = %.2f (пол %.2f)" % [hit_y2, expect_y2])
		ck(hit_y2 > -5.0, "рельефная коллизия перекрывает страховочную плоскость (%.2f > -5)" % hit_y2)

		# ── E. Игрок не провалился под рельеф ──
		# Игрок телепортирован в низину и ещё не успел упасть на пол, но точно
		# не ниже пола и не за страховочной плоскостью (-5 м).
		var floor_here: float = wm.get_floor_height_at(main.player.global_position)
		ck(main.player.global_position.y > floor_here and main.player.global_position.y > -4.0,
			"игрок не ушёл под рельеф: y = %.2f, пол %.2f" % [main.player.global_position.y, floor_here])

		# ── F. Пол базы не тронут ──
		ck(not (main.base_world != null), "на шахте базы в сцене нет")

		DirAccess.remove_absolute("user://saves/%s.json" % TEST_SLOT)
		print("RESULT checks=%d fails=%d" % [checks, fails])
		return true

	if Time.get_ticks_msec() - started_ms > 90000:
		ck(false, "таймаут, фаза=%s lvl=%d" % [phase, main.current_level])
		print("RESULT checks=%d fails=%d" % [checks, fails])
		return true

	return false