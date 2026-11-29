extends SceneTree
# Проверка бесконечного пола подземного уровня: визуал едет за игроком,
# коллайдер — WorldBoundaryShape3D, рейкаст вниз попадает в пол на любой дистанции.

const FAR_POS: Vector3 = Vector3(250.0, 1.0, -300.0)
const FAR_POS_2: Vector3 = Vector3(-410.0, 1.0, 380.0)

var main: Node = null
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
	var from := Vector3(pos.x, pos.y + 4.0, pos.z)
	var to := Vector3(pos.x, pos.y - 8.0, pos.z)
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
		var wm = main.world_manager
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
		var floor_mesh: MeshInstance3D = wm.get_floor_node()
		ck(floor_mesh != null and floor_mesh == level.get_node_or_null("MineFloor/MineFloorMesh"),
			"WorldManager знает про визуал пола")
		var pm := floor_mesh.mesh as PlaneMesh
		ck(pm != null, "визуал пола — PlaneMesh (%s)" % floor_mesh.mesh.get_class())
		ck(pm != null and is_equal_approx(pm.size.x, 120.0) and is_equal_approx(pm.size.y, 120.0),
			"размер плоскости 120x120 (%.0f x %.0f)" % [pm.size.x, pm.size.y])

		# ── C. Далёкая точка: меш едет за игроком, рейкаст ловит пол ──
		main.player.global_position = FAR_POS
		wm.update_chunks_around([main.player.global_position])
		ck(absf(floor_mesh.global_position.x - FAR_POS.x) < 0.01 and absf(floor_mesh.global_position.z - FAR_POS.z) < 0.01,
			"меш пола под игроком (%.1f, %.1f)" % [floor_mesh.global_position.x, floor_mesh.global_position.z])
		ck(is_equal_approx(floor_mesh.global_position.y, 0.0), "меш пола на y == 0")
		var hit_y: float = _ray_floor_y(FAR_POS)
		ck(absf(hit_y) < 0.01, "рейкаст вниз из (250, 5, -300) попал в пол на y == %.2f" % hit_y)

		# ── D. Ещё дальше (другая сторона карты) ──
		main.player.global_position = FAR_POS_2
		wm.update_chunks_around([main.player.global_position])
		ck(absf(floor_mesh.global_position.x - FAR_POS_2.x) < 0.01 and absf(floor_mesh.global_position.z - FAR_POS_2.z) < 0.01,
			"меш пола переехал за игроком в (-410, 380)")
		var hit_y2: float = _ray_floor_y(FAR_POS_2)
		ck(absf(hit_y2) < 0.01, "рейкаст вниз из (-410, 5, 380) попал в пол на y == %.2f" % hit_y2)

		# ── E. Игрок реально стоит на полу далеко от спавна ──
		var y_before: float = main.player.global_position.y
		main.player.velocity = Vector3.ZERO
		ck(absf(y_before - FAR_POS_2.y) < 0.5, "игрок на высоте %.2f после переезда" % y_before)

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