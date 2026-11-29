extends SceneTree
# Проверка отсечения невидимых объектов: стена породы между игроком и врагом/трупом/
# предметом/маркером файера -> они скрыты; прокопали проход -> снова видны.
# Отдельно: has_grid_los не должен генерировать новые чанки.

const CD = preload("res://scripts/world/chunk_data.gd")
const OC = preload("res://scripts/inventory/ore_catalog.gd")

var main: Node = null
var t: int = 0
var checks: int = 0
var fails: int = 0
var phase: String = ""
var started_ms: int = 0

var pp: Vector3 = Vector3.ZERO
var wall_z: int = 0
var live_enemy = null
var corpse = null
var pickup = null
var marker = null

const TEST_SLOT: String = "__vis_test"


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


func _physics_process(_delta: float) -> bool:
	t += 1
	if t < 5:
		return false

	if t == 5:
		main.save_manager.create_new_game(TEST_SLOT, 313131)
		main.save_menu.visible = false
		main._enter_level_session(1)
		phase = "mine"
		return false

	if main._is_transitioning:
		return false

	if phase == "mine" and main.current_level == 1 and main.world_manager != null:
		phase = "mine_done"
		var wm = main.world_manager
		var fog = wm.get_node_or_null("FogVisibility")
		ck(fog != null, "FogVisibility живёт в WorldManager")
		ck(wm.has_method("has_grid_los"), "у мира есть has_grid_los")

		pp = main.player.global_position
		var base_x: int = roundi(pp.x)
		var base_z: int = roundi(pp.z)
		wall_z = base_z + 4

		# ── Ставим объекты за будущей стеной ──
		live_enemy = wm.spawn_enemy_at(Vector3(base_x, 0.0, base_z + 8), "vis_live", "cave_bat")
		live_enemy.set_physics_process(false)   # чтобы не убежал от игрока во время проверки
		ck(live_enemy != null and live_enemy.state == live_enemy.State.IDLE, "живой враг стоит в IDLE")

		corpse = wm.spawn_enemy_at(Vector3(base_x, 0.0, base_z + 9), "vis_corpse", "cave_mite")
		corpse.take_damage(9999.0)
		ck(corpse.is_dead(), "второй враг превращён в труп")

		wm.spawn_pickup(OC.make_ore_item(CD.MaterialType.ORE_KORIT), 2, Vector3(base_x, 0.5, base_z + 10), Vector3.ZERO)
		for p in get_nodes_in_group("world_pickups"):
			if wm.is_ancestor_of(p):
				pickup = p
		ck(pickup != null, "предмет лежит на полу")

		wm.restore_flare_markers([{"x": float(base_x), "y": 0.1, "z": float(base_z + 11), "rx": 0.0, "ry": 0.0, "rz": 0.0}])
		ck(wm._spent_flares.size() == 1, "маркер погасшего файера поставлен")
		marker = wm._spent_flares[0]

		# ── Глухая стена породы между игроком и объектами ──
		for gx in range(base_x - 3, base_x + 4):
			wm._set_global_density(gx, wall_z, 255, CD.MaterialType.ROCK)
		fog.force_cull_pass()
		ck(not wm.has_grid_los(pp, live_enemy.global_position), "стена перекрывает линию видимости до врага")
		ck(not live_enemy.visible, "живой враг за стеной скрыт")
		ck(not corpse.visible, "труп за стеной скрыт")
		ck(not pickup.visible, "предмет за стеной скрыт")
		ck(not marker.visible, "маркер файера за стеной скрыт")
		ck(fog.culled_hidden >= 4, "проход отсечения скрыл минимум 4 объекта (got %d)" % fog.culled_hidden)
		ck(not live_enemy.is_processing(), "скрытому врагу в IDLE выключена анимация")

		# ── Прокопали проход ──
		wm._set_global_density(base_x, wall_z, 0)
		fog.force_cull_pass()
		ck(wm.has_grid_los(pp, live_enemy.global_position), "после прокопа прохода линия видимости свободна")
		ck(live_enemy.visible, "живой враг снова виден")
		ck(corpse.visible, "труп снова виден")
		ck(pickup.visible, "предмет снова виден")
		ck(marker.visible, "маркер файера снова виден")
		ck(live_enemy.is_processing(), "анимация врага вернулась")

		# ── Далёкий объект за пределами тумана ──
		var far_pos := Vector3(base_x, 0.5, base_z + 60)
		wm.spawn_pickup(OC.make_ore_item(CD.MaterialType.ORE_AURIT), 1, far_pos, Vector3.ZERO)
		var far_pickup = null
		for p in get_nodes_in_group("world_pickups"):
			if wm.is_ancestor_of(p) and absf(p.global_position.z - far_pos.z) < 1.0:
				far_pickup = p
		fog.force_cull_pass()
		ck(far_pickup != null and not far_pickup.visible, "объект за радиусом тумана скрыт")

		# ── has_grid_los не создаёт чанки ──
		var before: int = wm.chunk_data_map.size()
		var los_far: bool = wm.has_grid_los(pp, pp + Vector3(300.0, 0.0, 300.0))
		ck(not los_far, "несуществующий чанк считается глухим (нет видимости)")
		ck(wm.chunk_data_map.size() == before,
			"has_grid_los не сгенерировал ни одного чанка (%d -> %d)" % [before, wm.chunk_data_map.size()])

		DirAccess.remove_absolute("user://saves/%s.json" % TEST_SLOT)
		print("RESULT checks=%d fails=%d" % [checks, fails])
		return true

	if Time.get_ticks_msec() - started_ms > 90000:
		ck(false, "таймаут, фаза=%s lvl=%d" % [phase, main.current_level])
		print("RESULT checks=%d fails=%d" % [checks, fails])
		return true

	return false
