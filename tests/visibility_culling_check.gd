extends SceneTree

const LightBudget = preload("res://scripts/world/mine_light_budget.gd")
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
	if phase == "cleanup":
		t += 1
		return t >= 15 and not is_instance_valid(main)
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

		var pad = load("res://scripts/world/mine_return_pad.gd").new()
		wm.add_child(pad)
		pad.global_position = live_enemy.global_position
		var lamp := pad.get_node("PadVisuals/ElevatorLight") as OmniLight3D
		var remote := (load("res://scenes/network_player_avatar.tscn") as PackedScene).instantiate()
		wm.add_child(remote)
		remote.apply_network_pose(pad.global_position, 0.0, true)
		var steam := GPUParticles3D.new()
		steam.add_to_group("mine_steam")
		wm.add_child(steam)
		steam.global_position = pad.global_position
		var burst := GPUParticles3D.new()
		burst.one_shot = true
		burst.emitting = false
		burst.add_to_group("mine_steam")
		wm.add_child(burst)
		burst.global_position = pad.global_position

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
		ck(live_enemy.is_processing(), "отрисовка не отключает обработку врага")

		ck(not lamp.is_visible_in_tree() and lamp.light_energy == 0.0 and not pad._label_3d.is_visible_in_tree(), "свет и подпись лифта скрыты")
		ck(not steam.visible and not steam.emitting and not burst.visible, "пар за стеной отключён")
		remote.apply_network_pose(pad.global_position, 0.0, true)
		ck(not remote.flashlight.is_visible_in_tree() and remote.is_network_target_valid(), "поза не раскрывает фонарь, цель доступна")
		remote.add_to_group("player")
		var old_range: float = live_enemy.perception.lose_range
		live_enemy.perception.lose_range = 2.0
		live_enemy.perception.prefer_target_peer(1)
		live_enemy.perception._find_target()
		live_enemy.perception.lose_range = old_range
		ck(live_enemy.perception.nearby_player, "скрытый сетевой игрок активирует симуляцию")
		live_enemy.perception.target = main.player
		live_enemy.perception.has_los = false
		live_enemy.perception.distance = live_enemy.perception.close_sense_range + 1.0
		live_enemy._idle_timer = 1.0
		live_enemy._state_idle(0.1, true)
		ck(live_enemy._idle_timer < 1.0, "локальное отсечение не останавливает IDLE")

		fog.force_cull_pass()
		ck(fog.cull_cache_hits >= 4, "неподвижные объекты повторно используют лучи")
		# ── Прокопали проход ──
		wm._set_global_density(base_x, wall_z, 0)
		fog.force_cull_pass()
		ck(fog._reveals.has(live_enemy.get_instance_id()), "появление врага начинает плавный переход")
		ck(is_zero_approx(pad._label_3d.modulate.a), "подпись не вспыхивает до появления площадки")
		fog._advance_reveals(0.25)
		ck(not fog._reveals.has(live_enemy.get_instance_id()), "переход возвращает исходную прозрачность")
		pad.get_node("PadVisuals").advance_mine_visibility(0.25)
		LightBudget.update(self, pp, {"light_fade_seconds": 0.01}, 1.0)
		ck(wm.has_grid_los(pp, live_enemy.global_position), "после прокопа прохода линия видимости свободна")
		ck(lamp.is_visible_in_tree() and lamp.light_energy > 0.0 and pad._label_3d.is_visible_in_tree(), "свет и подпись восстановлены")
		var blocked_beacons := 0
		for beacon in pad.get_node("PadVisuals").beacon_meshes:
			var clear: bool = wm.has_grid_los(pp, beacon.global_position)
			ck(beacon.is_visible_in_tree() == clear, "маяк учитывает собственную линию обзора")
			blocked_beacons += int(not clear)
		ck(blocked_beacons > 0, "узкий проход закрывает часть маяков при видимом центре")
		ck(steam.visible and steam.emitting and burst.visible and not burst.emitting, "пар возвращается без повтора всплеска")
		ck(remote.flashlight.is_visible_in_tree(), "фонарь напарника виден через проход")
		remote.apply_network_pose(pad.global_position, 0.0, true, false, 0, false, false, false, 0.0, false, 0.0, false, 100)
		remote.apply_network_pose(pad.global_position + Vector3.RIGHT * 10.0, 0.0, true, false, 0, false, false, false, 0.0, false, 0.0, false, 99)
		ck(remote.flashlight.is_visible_in_tree() and remote.target_position == pad.global_position, "устаревшая поза не скрывает аватар")
		var flare := Node3D.new()
		wm.add_child(flare)
		flare.global_position = pp
		var rig := Node3D.new()
		rig.name = "FlareVisualRoot"
		flare.add_child(rig)
		var light := OmniLight3D.new()
		light.name = "FlareLight"
		rig.add_child(light)
		light.light_energy = 0.0
		light.set_meta("mine_requested", 3.5)
		wm.active_flares.append(flare)
		fog._process(0.06)
		ck(fog._tgt_lit[32 * 64 + 32] > 0.99, "лимит графических источников не гасит файер в тумане")
		wm.active_flares.erase(flare)
		flare.queue_free()
		var matches := true
		for i in range(360):
			var end := pp + Vector3(cos(i), 0, sin(i)) * float(i % 41)
			if fog._clear_ray(pp, end) != wm.has_grid_los(pp, end):
				matches = false
		ck(matches, "360 лучей совпали с has_grid_los, включая выход за окно")
		if "--bench" in OS.get_cmdline_user_args():
			_benchmark_rays(wm, fog)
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
		main.queue_free()
		t = 0
		phase = "cleanup"
		return false

	if Time.get_ticks_msec() - started_ms > 90000:
		ck(false, "таймаут, фаза=%s lvl=%d" % [phase, main.current_level])
		print("RESULT checks=%d fails=%d" % [checks, fails])
		return true

	return false


# Same scene and endpoints. The cold pass includes dictionary insertion, the warm pass reuses it.
func _benchmark_rays(world: Node, fog: Node) -> void:
	var points := PackedVector3Array()
	for i in range(500):
		points.append(pp + Vector3(cos(i), 0.0, sin(i)) * float(2 + i % 27))
	var reference := -1
	for mode in ["live", "cold", "warm"]:
		var samples: Array[int] = []
		var visible_count := 0
		for iteration in range(31):
			if mode == "cold":
				fog._stationary_rays.clear()
			visible_count = 0
			var start := Time.get_ticks_usec()
			for point in points:
				var clear: bool = world.has_grid_los(pp, point) if mode == "live" else fog._clear_ray(pp, point)
				visible_count += int(clear)
			samples.append(Time.get_ticks_usec() - start)
		samples.sort()
		if reference < 0:
			reference = visible_count
		ck(visible_count == reference, "benchmark %s LOS count" % mode)
		print("BENCH ", mode, " median_usec=", samples[15], " p95_usec=", samples[29], " visible=", visible_count)
