extends SceneTree
# Проверка звуковой системы: файлы SFX, авто-шины, пулы плееров и occlusion за стеной.
# Запуск: godot --headless --path <proj> --script res://tests/sound_check.gd

var checks: int = 0
var fails: int = 0
var _ran: bool = false
var _listener: Node3D
var _wm: WorldManager

const SFX_IDS: Array[String] = [
	"drill_loop", "flamer_loop", "suit_hiss_loop", "o2_breath_loop", "cave_ambient_loop",
	"laser_shot", "dynamite_fuse", "dynamite_boom", "flare_ignite",
	"step_rock", "step_water",
	"pickaxe_swing", "pickaxe_hit_flesh", "pickaxe_hit_rock", "pickaxe_clang",
	"suit_hit", "suit_breach", "patch_apply", "injector_use",
	"mite_leap", "mite_die", "mite_step", "bat_chirp", "bat_die",
	"pickup", "ui_click", "ore_ping", "elevator_hum",
	"step_dirt", "step_slime", "step_lava",
	"drop_rock", "drop_dirt", "drop_slime", "drop_water", "drop_lava",
	"battery_click_sequence",
]


func ck(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  OK   ", label)
	else:
		fails += 1
		print("  FAIL ", label)


# _ready() детей откладывается до первого тика цикла, поэтому сцену собираем в
# _initialize(), а сами проверки гоняем на первом _process (вернуть true == quit()).
func _initialize() -> void:
	var sm := SoundManager.new()
	sm.name = "SoundManagerTest"
	root.add_child(sm)

	_listener = Node3D.new()
	_listener.name = "TestListener"
	root.add_child(_listener)

	# Реальный WorldManager без сгенерированных чанков: неизвестная клетка считается глухой (255 >= ISO)
	_wm = WorldManager.new()
	_wm.name = "TestWorldManager"
	root.add_child(_wm)
	# WorldManager._ready() создаёт сценарные узлы (FogVisibility, аудио-слой). Для
	# проверки occlusion нужен голый менеджер без детей — иначе сценарные _process
	# перетягивают фокус/лес на себя и проверка бус-маршрутизации «плывёт».
	for ch in _wm.get_children():
		ch.queue_free()


func _process(_delta: float) -> bool:
	if _ran:
		return true
	_ran = true
	_test_sfx_files()
	_test_buses()
	_test_pools_and_loops()
	_test_suit_o2_audio()
	_test_occlusion_routing()
	print("RESULT checks=%d fails=%d" % [checks, fails])
	return true


# ── 1. Файлы: 24 .wav в res://assets/sfx, каждый > 1 КБ ──
func _test_sfx_files() -> void:
	var files: PackedStringArray = DirAccess.get_files_at("res://assets/sfx")
	ck(files.size() >= 37, "в assets/sfx не меньше 37 файлов (найдено %d)" % files.size())
	var missing: Array[String] = []
	var too_small: Array[String] = []
	for sid in SFX_IDS:
		var path: String = "res://assets/sfx/%s.wav" % sid
		if not FileAccess.file_exists(path):
			missing.append(sid)
			continue
		var f: FileAccess = FileAccess.open(path, FileAccess.READ)
		if f == null or f.get_length() <= 1024:
			too_small.append(sid)
			continue
		f.close()
	ck(missing.is_empty(), "все 37 имён присутствуют (нет: %s)" % str(missing))
	ck(too_small.is_empty(), "все файлы больше 1 КБ (мелкие: %s)" % str(too_small))


# ── 2. Шины: UI / Ambient / CaveSFX(+Reverb) / OccludedSFX(LowPass+Reverb) ──
func _test_buses() -> void:
	for bus_name in [SoundManager.BUS_UI, SoundManager.BUS_AMBIENT, SoundManager.BUS_CAVE, SoundManager.BUS_OCCLUDED]:
		var idx: int = AudioServer.get_bus_index(bus_name)
		ck(idx != -1, "шина %s создана" % bus_name)

	var cave_idx: int = AudioServer.get_bus_index(SoundManager.BUS_CAVE)
	var cave_rev: bool = false
	if cave_idx != -1:
		for i in range(AudioServer.get_bus_effect_count(cave_idx)):
			if AudioServer.get_bus_effect(cave_idx, i) is AudioEffectReverb:
				cave_rev = true
	ck(cave_rev, "CaveSFX несёт AudioEffectReverb")

	var occ_idx: int = AudioServer.get_bus_index(SoundManager.BUS_OCCLUDED)
	var occ_lp: bool = false
	var occ_rev: bool = false
	if occ_idx != -1:
		for i in range(AudioServer.get_bus_effect_count(occ_idx)):
			var eff: AudioEffect = AudioServer.get_bus_effect(occ_idx, i)
			if eff is AudioEffectLowPassFilter:
				occ_lp = true
				ck((eff as AudioEffectLowPassFilter).cutoff_hz <= 700.0, "LowPass глухой шины режет на %.0f Гц" % (eff as AudioEffectLowPassFilter).cutoff_hz)
			elif eff is AudioEffectReverb:
				occ_rev = true
	ck(occ_lp, "OccludedSFX несёт AudioEffectLowPassFilter")
	ck(occ_rev, "OccludedSFX несёт AudioEffectReverb")


# ── 3. Пул, преload и лупы ──
func _test_pools_and_loops() -> void:
	var sm: SoundManager = SoundManager.instance
	ck(sm != null, "SoundManager.instance назначен в _ready()")
	if sm == null:
		return
	ck(sm._pool_3d.size() == SoundManager.POOL_3D_SIZE, "пул 3D = %d плееров" % sm._pool_3d.size())
	ck(sm._pool_2d.size() == SoundManager.POOL_2D_SIZE, "пул 2D = %d плееров" % sm._pool_2d.size())
	# 37 одиночных файлов из белого списка + новые серии из подпапок (monsters/ambient/phantom).
	ck(sm._streams.size() >= 37, "загружено не меньше 37 звуков из assets/sfx (найдено %d)" % sm._streams.size())
	var series_ok: bool = true
	for sid in ["crawler_hiss", "phantom_drag", "drip"]:
		if not sm.has_sound(sid):
			series_ok = false
	ck(series_ok, "серии из подпапок assets/sfx собраны в AudioStreamRandomizer")
	ck(PlayerController.STEP_VOLUME_DB <= -14.0, "шаги играют тише прочих звуков (%.0f дБ)" % PlayerController.STEP_VOLUME_DB)
	ck(sm._loops.size() == 5, "5 луп-каналов (ambient/drill/flamer/hiss/breath)")
	for loop_id in ["drill", "flamer", "hiss", "breath", "ambient"]:
		ck(sm._loops.has(loop_id), "луп-канал %s существует" % loop_id)
	# Каждый id из data/dread.json должен реально существовать в пуле потоков, иначе
	# DreadDirector.play_3d_ex() молча возвращает null и событие страха не звучит.
	var dread_events: Dictionary = {}
	var db: Variant = root.get_node_or_null("GameDB")
	if db != null and db.has_method("get_dread_config"):
		var cfg: Variant = db.call("get_dread_config")
		if cfg is Dictionary:
			dread_events = (cfg as Dictionary).get("events", {})
	ck(not dread_events.is_empty(), "data/dread.json отдаёт события страха (%d)" % dread_events.size())
	for ev_id in dread_events.keys():
		ck(sm.has_sound(str(ev_id)), "событие страха '%s' есть в звуковом пуле" % str(ev_id))
	# set_loop_active поднимает целевую громкость и запускает плеер
	sm.set_loop_active("drill", true, 1.0)
	var entry: Dictionary = sm._loops["drill"]
	ck(float(entry["target_db"]) > -60.0, "включение лупа drill поднимает target_db (%.1f)" % float(entry["target_db"]))
	ck((entry["player"] as AudioStreamPlayer).playing, "плеер лупа drill запущен")
	sm.set_loop_active("drill", false)
	ck(float(sm._loops["drill"]["target_db"]) <= -60.0, "выключение лупа drill уводит target_db в тишину")


# ── 4. Кислород: пустой/отсутствующий баллон не должен свистеть «вдохом» ──
func _test_suit_o2_audio() -> void:
	var sm: SoundManager = SoundManager.instance
	if sm == null:
		return
	var surv := SuitSurvivalComponent.new()
	surv.name = "TestSuitSurvival"
	root.add_child(surv)

	# O2 = 0 (баллон пуст или его нет вовсе) — вдох молчит
	surv.oxygen = 0.0
	surv._process(0.016)
	ck(not bool(sm._loops["breath"]["active"]), "нет O2 (0%) — вдох/свист воздуха выключен")
	ck(float(sm._loops["breath"]["target_db"]) <= -60.0, "нет O2 — target_db вдоха уведён в тишину")

	# Мало, но не ноль — предупреждающий вдох работает
	surv.oxygen = 2.0
	surv._process(0.016)
	ck(bool(sm._loops["breath"]["active"]), "O2 ~2% — предупреждающий вдох включён")

	# Норма — тишина
	surv.oxygen = 50.0
	surv._process(0.016)
	ck(not bool(sm._loops["breath"]["active"]), "O2 50% — вдох выключен")

	# Пробоина при нулевом O2: шипит только пробоина, вдоха нет
	surv.breaches = 1
	surv.oxygen = 0.0
	surv._process(0.016)
	ck(not bool(sm._loops["breath"]["active"]), "пробоина + 0% O2 — вдох по-прежнему молчит")
	ck(bool(sm._loops["hiss"]["active"]), "пробоина при 0% O2 всё ещё шипит (это звук дыры)")

	sm.set_loop_active("hiss", false)
	surv.queue_free()


# ── 5. Occlusion: глухая стена уводит звук на OccludedSFX ──
func _test_occlusion_routing() -> void:
	var sm: SoundManager = SoundManager.instance
	if sm == null:
		return

	var listener: Node3D = _listener
	listener.global_position = Vector3.ZERO
	var wm: WorldManager = _wm
	sm.bind_context(wm, listener)

	# В неотрисованном мире (headless) неизвестная клетка считается глухой, поэтому
	# первый звук ниже уходит на OccludedSFX; затем генератор «открываем» пустым чанком.
	var near_from: Vector3 = Vector3(0.5, 0.0, 0.5)
	var near_to: Vector3 = Vector3(4.5, 0.0, 0.5)
	ck(not wm.has_grid_los(near_from, near_to), "глухая порода: has_grid_los == false")

	var before_3d: int = sm._idx_3d
	sm.play_3d("pickup", near_to, -2.0, 0.0, 0)
	var wall_player: AudioStreamPlayer3D = null
	for p in sm._pool_3d:
		if p.stream == sm.get_stream("pickup") and p.global_position.is_equal_approx(near_to):
			wall_player = p
	ck(wall_player != null, "звук за стеной реально занял плеер пула")
	if wall_player != null:
		ck(wall_player.bus == SoundManager.BUS_OCCLUDED, "звук за стеной уходит на OccludedSFX (bus=%s)" % wall_player.bus)
		ck(is_equal_approx(wall_player.volume_db, -8.0), "звук за стеной тише на 6 дБ (%.1f)" % wall_player.volume_db)

	# Открываем генератор: пустой чанк в той же клетке -> прямая видимость.
	var data := ChunkData.new(Vector2i(0, 0))
	wm.chunk_data_map[Vector2i(0, 0)] = data
	ck(wm.has_grid_los(near_from, near_to), "пустой тоннель: has_grid_los == true")

	# Пул 3D с приоритетами: освобождаем его (headless не сбрасывает playing после stop),
	# чистим антиспам и смотрим, куда уходит уже НОВЫЙ звук из открытого тоннеля.
	sm.stop_all_3d()
	sm._last_played.clear()
	sm.play_3d("pickup", near_to, -2.0, 0.0, 0)
	var open_player: AudioStreamPlayer3D = sm._last_3d_player
	if open_player == null:
		for p in sm._pool_3d:
			if p.stream == sm.get_stream("pickup") and p.global_position.is_equal_approx(near_to):
				open_player = p
	ck(open_player != null, "звук в тоннеле реально занял плеер пула")
	if open_player != null:
		ck(open_player.bus == SoundManager.BUS_CAVE, "звук в тоннеле идёт на CaveSFX (bus=%s)" % open_player.bus)
		ck(is_equal_approx(open_player.volume_db, -2.0), "звук в тоннеле без приглушения (%.1f)" % open_player.volume_db)

	# Звук на базе (не в шахте) идёт на UI-шину и не считает occlusion.
	sm.stop_all_3d()
	sm._last_played.clear()
	sm.play_3d("pickup", near_to, -2.0, 0.0, 0, false)
	var ui_player: AudioStreamPlayer3D = sm._last_3d_player
	ck(ui_player != null and ui_player.bus == SoundManager.BUS_UI,
		"звук на базе идёт на UI (bus=%s)" % (ui_player.bus if ui_player != null else "нет плеера"))

	# Без менеджера мира (база/меню) play_3d не падает
	sm.bind_context(null, listener)
	sm.play_3d("laser_shot", near_to, -4.0, 0.0, 0)
	ck(true, "play_3d без world_manager не падает")

	# 2D-звуки (UI/подбор) летят в UI-шину
	var before_2d: int = sm._idx_2d
	sm.play_2d("ui_click", -4.0, 0.0, 0)
	var p2: AudioStreamPlayer = sm._pool_2d[before_2d % SoundManager.POOL_2D_SIZE]
	ck(p2.bus == SoundManager.BUS_UI and p2.stream != null, "play_2d использует UI-шину и поток")

	# Защита от спама: второй вызов в пределах кулдауна игнорируется
	var idx_before: int = sm._idx_2d
	sm.play_2d("ui_click", -4.0, 0.0, 5000)
	ck(sm._idx_2d == idx_before, "антиспам-кулдаун блокирует повторный звук")
	# Один sound_id от разных пространственных источников не должен взаимно глушиться.
	sm._last_played.clear()
	var first_source: Vector3 = Vector3(12.0, 0.0, 4.0)
	var second_source: Vector3 = Vector3(18.0, 0.0, 4.0)
	var first_idx: int = sm._idx_3d
	sm.play_3d("pickup", first_source, -2.0, 0.0, 5000)
	var second_idx: int = sm._idx_3d
	sm.play_3d("pickup", second_source, -2.0, 0.0, 5000)
	ck(second_idx != first_idx and sm._idx_3d != second_idx,
		"один sound_id от двух источников проходит раздельный cooldown")
	# Неизвестный sound_id молча игнорируется (headless без файла не падает)
	sm.play_2d("no_such_sound", -4.0, 0.0, 0)
	ck(true, "неизвестный sound_id не падает")
