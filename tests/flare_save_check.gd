extends SceneTree
# Сквозная проверка: брошенные файеры сохраняются по уровням и возвращаются на свои места
# уже погасшими и замороженными (без вспышки света и без физики).

var main: Node = null
var t: int = 0
var checks: int = 0
var fails: int = 0
var phase: String = ""
var snapshot: Array = []

const TEST_SLOT: String = "__flare_test"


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


func _physics_process(_delta: float) -> bool:
	t += 1
	if t < 5:
		return false

	if t == 5:
		main.save_manager.create_new_game(TEST_SLOT)
		main._enter_level_session(1)
		phase = "mine1"
		return false

	if main._is_transitioning:
		return false

	# ── Первый спуск: бросаем файеры ──
	if phase == "mine1" and main.current_level == 1 and main.world_manager != null:
		var wm = main.world_manager
		wm.spawn_flare(Vector3(4.0, 1.5, 4.0), Vector3.ZERO)
		wm.spawn_flare(Vector3(-4.0, 1.5, -4.0), Vector3.ZERO)
		ck(wm.active_flares.size() == 2, "в шахте брошено 2 файера (got %d)" % wm.active_flares.size())

		var fa = wm.active_flares[0]
		var fb = wm.active_flares[1]
		fa.freeze = true
		fa.linear_velocity = Vector3.ZERO
		fa.rotation = Vector3(0.0, 0.5, 0.0)
		fb.freeze = true
		fb.linear_velocity = Vector3.ZERO
		fb.rotation = Vector3(0.0, -0.25, 0.0)

		# один файер уже погас, второй ещё горит — в сейв должны попасть оба
		fa._become_spent_marker()
		ck(wm._spent_flares.size() == 1 and wm.active_flares.size() == 1, "один файер погас, второй ещё горит")

		snapshot = wm.export_flare_markers()
		ck(snapshot.size() == 2, "экспорт даёт оба маркера (погасший + горящий), got %d" % snapshot.size())
		ck(absf(float(snapshot[0].get("x", 0.0)) - 4.0) < 0.05 and absf(float(snapshot[0].get("z", 0.0)) - 4.0) < 0.05,
			"позиция погасшего файера в экспорте (%.2f, %.2f)" % [float(snapshot[0].get("x", 0.0)), float(snapshot[0].get("z", 0.0))])
		ck(absf(float(snapshot[1].get("x", 0.0)) + 4.0) < 0.05, "позиция горящего файера в экспорте")
		ck(absf(float(snapshot[0].get("ry", 0.0)) - 0.5) < 0.03, "поворот файера сохраняется (%.2f)" % float(snapshot[0].get("ry", 0.0)))

		# сохранение состояния уровня (как это делает main при выходе на базу)
		main._save_all_state()
		var lf: Dictionary = main.save_manager.data.get("level_flares", {})
		ck(lf.has("1") and (lf["1"] as Array).size() == 2, "маркеры уровня 1 записаны в сейв")
		ck(lf.size() == 1, "других уровней в сейве нет (got %s)" % str(lf.keys()))

		phase = "to_base"
		main._enter_level_session(0)
		return false

	# ── Возврат на базу: маркеры уровня сохранились, база не тронута ──
	if phase == "to_base" and main.current_level == 0 and main.base_world != null:
		var lf: Dictionary = main.save_manager.data.get("level_flares", {})
		ck(lf.has("1") and (lf["1"] as Array).size() == 2, "после выхода на базу маркеры уровня 1 на месте")

		phase = "mine2"
		main._enter_level_session(1)
		return false

	# ── Второй спуск: маркеры вернулись на места, уже погасшими ──
	if phase == "mine2" and main.current_level == 1 and main.world_manager != null:
		var wm = main.world_manager
		ck(wm._spent_flares.size() == 2, "восстановлено 2 маркера (got %d)" % wm._spent_flares.size())
		ck(wm.active_flares.is_empty(), "восстановленные маркеры не считаются горящими")

		var all_ok: bool = true
		var dark: bool = true
		var frozen: bool = true
		var placed: bool = true
		for i in range(wm._spent_flares.size()):
			var f = wm._spent_flares[i]
			if f.is_burning:
				all_ok = false
			var light := f.get_node_or_null("FlareVisualRoot/FlareLight") as OmniLight3D
			if light == null or light.visible or light.light_energy > 0.001:
				dark = false
			if not f.freeze:
				frozen = false
			var want_x: float = float(snapshot[i].get("x", 0.0))
			var want_z: float = float(snapshot[i].get("z", 0.0))
			if absf(f.global_position.x - want_x) > 0.05 or absf(f.global_position.z - want_z) > 0.05:
				placed = false
				print("     маркер %d на (%.2f, %.2f), ожидалось (%.2f, %.2f)" % [i, f.global_position.x, f.global_position.z, want_x, want_z])
			var want_ry: float = float(snapshot[i].get("ry", 0.0))
			if absf(f.rotation.y - want_ry) > 0.03:
				placed = false
				print("     поворот маркера %d = %.2f, ожидалось %.2f" % [i, f.rotation.y, want_ry])

		ck(all_ok, "все восстановленные файеры погашены")
		ck(dark, "свет восстановленных маркеров выключен (без вспышки)")
		ck(frozen, "восстановленные маркеры заморожены")
		ck(placed, "маркеры стоят на своих координатах и с тем же поворотом")

		# маркер снова попадает в экспорт (повторный сейв не теряет историю)
		var again: Array = wm.export_flare_markers()
		ck(again.size() == 2, "повторный экспорт даёт те же 2 маркера (got %d)" % again.size())

		# уровень без данных ничего не восстанавливает
		main.save_manager.restore_level_flares(2, wm)
		ck(wm._spent_flares.size() == 2, "восстановление пустого уровня 2 ничего не ломает")

		DirAccess.remove_absolute("user://saves/%s.json" % TEST_SLOT)
		print("RESULT checks=%d fails=%d" % [checks, fails])
		return true

	if t > 4000:
		ck(false, "таймаут, фаза=%s lvl=%d" % [phase, main.current_level])
		print("RESULT checks=%d fails=%d" % [checks, fails])
		return true

	return false
