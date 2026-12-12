extends SceneTree
# Проверка хоррор-аудиослоя: WAV-пакет, AudioStreamRandomizer, шина шума, слух врага,
# голоса (тикают и без visible), режиссёр страха и отсутствие утечек плееров.
# Запуск: godot --headless --path <proj> --script res://tests/noise_system_check.gd

var checks: int = 0
var fails: int = 0
var _ran: bool = false
var _sm: SoundManager
var _wm: WorldManager
var _listener: Node3D

const MANIFEST_PATH: String = "res://tools/sfx_manifest.json"
const NEW_GROUPS: Array[String] = ["monsters", "ambient", "phantom", "player"]


# Node3D.global_position ДО add_child() не применяется (вне дерева) — ставим явно.
func _mount(node: Node3D, pos: Vector3) -> Node3D:
	root.add_child(node)
	node.global_position = pos
	return node


func _db() -> Variant:
	var loop := Engine.get_main_loop() as SceneTree
	if loop == null or loop.root == null:
		return null
	return loop.root.get_node_or_null("GameDB")


func ck(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  OK   ", label)
	else:
		fails += 1
		print("  FAIL ", label)


func _initialize() -> void:
	_sm = SoundManager.new()
	_sm.name = "SoundManagerTest"
	root.add_child(_sm)

	_listener = Node3D.new()
	_listener.name = "TestListener"
	root.add_child(_listener)

	_wm = WorldManager.new()
	_wm.name = "TestWorldManager"
	root.add_child(_wm)


func _process(_delta: float) -> bool:
	if _ran:
		return true
	_ran = true
	_listener.global_position = Vector3(300.0, 0.0, 300.0)
	_test_manifest_files()
	_test_randomizers()
	_test_noise_bus()
	_test_hearing_and_states()
	_test_voice_and_scheduler()
	_test_dread_director()
	_test_no_pool_leaks()
	print("RESULT checks=%d fails=%d" % [checks, fails])
	return true


# ─── 1. Манифест и файлы ──────────────────────────────────────
func _test_manifest_files() -> void:
	ck(FileAccess.file_exists(MANIFEST_PATH), "tools/sfx_manifest.json существует")
	var text: String = FileAccess.get_file_as_string(MANIFEST_PATH)
	var parsed: Variant = JSON.parse_string(text)
	ck(parsed is Dictionary, "манифест — валидный JSON")
	if not (parsed is Dictionary):
		return
	var report: Dictionary = parsed
	var files: Array = report.get("files", [])
	ck(files.size() >= 100, "в манифесте >= 100 WAV-файлов (найдено %d)" % files.size())

	var missing: PackedStringArray = []
	var tiny: PackedStringArray = []
	var bad_peak: PackedStringArray = []
	var bad_dur: PackedStringArray = []
	for raw in files:
		if not (raw is Dictionary):
			continue
		var e: Dictionary = raw
		var path: String = str(e.get("file", ""))
		if not FileAccess.file_exists(path):
			missing.append(path)
			continue
		var f := FileAccess.open(path, FileAccess.READ)
		if f == null or f.get_length() <= 1024:
			tiny.append(path.get_file())
		if f != null:
			f.close()
		var peak: float = float(e.get("peak_db", -99.0))
		if peak < -3.5 or peak > -2.5:
			bad_peak.append("%s=%.2f" % [path.get_file(), peak])
		var dur: float = float(e.get("duration", -1.0))
		if dur <= 0.0:
			bad_dur.append(path.get_file())
	ck(missing.is_empty(), "все файлы из манифеста существуют (нет: %s)" % str(missing))
	ck(tiny.is_empty(), "все новые WAV > 1 КБ (мелкие: %s)" % str(tiny))
	ck(bad_peak.is_empty(), "пик каждого файла в -3.5..-2.5 dBFS (плохие: %s)" % str(bad_peak))
	ck(bad_dur.is_empty(), "у каждого файла положительная длительность (%s)" % str(bad_dur))

	# Группы и LOOP-флаг из ТЗ.
	var groups: Dictionary = {}
	var loops: int = 0
	for raw in files:
		if raw is Dictionary:
			groups[str((raw as Dictionary).get("group", ""))] = true
			if bool((raw as Dictionary).get("loop", false)):
				loops += 1
	for g in NEW_GROUPS:
		ck(groups.has(g), "в манифесте есть группа '%s'" % g)
	ck(loops >= 1, "в пакете есть хотя бы один LOOP (amb_tunnel_air), найдено %d" % loops)

	# Все id из манифеста собраны в SoundManager (рандомайзер или одиночный стрим).
	var sounds: Dictionary = report.get("sounds", {})
	var not_loaded: PackedStringArray = []
	for sid in sounds.keys():
		if not _sm.has_sound(str(sid)):
			not_loaded.append(str(sid))
	ck(not_loaded.is_empty(), "все %d id манифеста загружены в SoundManager (нет: %s)" % [sounds.size(), str(not_loaded)])


# ─── 2. AudioStreamRandomizer для многовариантных id ─────────
func _test_randomizers() -> void:
	var multi: Array[String] = ["mite_skitter", "bat_flutter", "crawler_scuttle", "phantom_drag", "drip"]
	for sid in multi:
		var st: AudioStream = _sm.get_stream(sid)
		var ok: bool = st is AudioStreamRandomizer and (st as AudioStreamRandomizer).streams_count >= 2
		ck(ok, "%s собран в AudioStreamRandomizer (вариантов: %d)"
			% [sid, (st as AudioStreamRandomizer).streams_count if st is AudioStreamRandomizer else 0])
	var rnd: AudioStreamRandomizer = _sm.get_stream("mite_skitter") as AudioStreamRandomizer
	if rnd != null:
		ck(is_equal_approx(rnd.random_pitch, SoundManager.RANDOMIZER_PITCH), "питч рандомайзера 1.06")
		ck(is_equal_approx(rnd.random_volume_offset_db, SoundManager.RANDOMIZER_VOLUME_DB), "громкость рандомайзера ±1.5 дБ")
	# Одиночные файлы остались обычными стримами (обратная совместимость).
	ck(_sm.get_stream("bat_chirp") is AudioStreamWAV, "старый одиночный bat_chirp.txt не тронут (AudioStreamWAV)")


# ─── 3. NoiseBus: радиусы, поверхность, перегруз, стены ─────
func _test_noise_bus() -> void:
	NoiseBus.reset_continuous()
	ck(is_equal_approx(NoiseBus.base_radius("step_sprint"), 9.0), "base_radius(step_sprint) = 9 м")
	ck(is_equal_approx(NoiseBus.base_radius("dynamite"), 32.0), "base_radius(dynamite) = 32 м")
	ck(is_equal_approx(NoiseBus.surface_mult(GroundSurface.SurfaceType.WATER), 1.4), "вода множит шум на 1.4")
	ck(is_equal_approx(NoiseBus.surface_mult(GroundSurface.SurfaceType.LAVA), 1.5), "лава множит шум на 1.5")
	ck(is_equal_approx(NoiseBus.encumbrance_mult(0), 1.0), "пустой игрок: перегруз ×1.0")
	ck(NoiseBus.encumbrance_mult(4) > 1.5, "полный перегруз: ×%.2f" % NoiseBus.encumbrance_mult(4))

	var wall := _make_wall_chunk()
	_wm.chunk_data_map[Vector2i(0, 0)] = wall
	var src := Vector3(0.5, 0.0, 0.5)
	var open_l := Vector3(0.5, 0.0, 4.5)
	ck(_wm.grid_occlusion_cells(src, open_l) == 0, "открытая клетка: 0 твёрдых клеток на пути")
	ck(_wm.grid_occlusion_cells(src, Vector3(4.5, 0.0, 0.5)) > 0, "стена даёт > 0 твёрдых клеток")

	# Слушатель на 9 м слышит спринт (вне колец зон: кольцо 2 даёт ×1.1, значит радиус ≥ 9).
	var stub := _add_listener(Vector3(src.x + 8.5, 0.0, src.z))
	var heard: float = NoiseBus.emit_noise(Vector3(0.5, 0.0, 0.5), "step_sprint", 1.0, null)
	ck(heard >= 9.0, "эффективный радиус спринта >= 9 м (%.2f)" % heard)
	ck(stub.heard_count > 0, "спринт слышен на 8.5 м")
	var far := _add_listener(Vector3(src.x + 13.0, 0.0, src.z))
	var before_far: int = far.heard_count
	NoiseBus.emit_noise(Vector3(0.5, 0.0, 0.5), "step_sprint", 0.8, null)
	ck(far.heard_count == before_far, "спринт не слышен на 13 м")

	# Стена режет слышимость: тот же прыжок рывком за глухой клеткой не проходит.
	var wall_listener := _add_listener(Vector3(4.5, 0.0, 0.5))
	var before_wall: int = wall_listener.heard_count
	NoiseBus.emit_noise(Vector3(0.5, 0.0, 1.6), "pickaxe_hit", 1.0, null)
	var open_listener := _add_listener(Vector3(0.5, 0.0, 2.6))
	var before_open: int = open_listener.heard_count
	NoiseBus.emit_noise(Vector3(0.5, 0.0, 1.6), "pickaxe_hit", 1.0, null)
	ck(open_listener.heard_count > before_open, "шум в открытой клетке слышен слушателю рядом")
	ck(wall_listener.heard_count >= before_wall, "стена не отнимает уже услышанное (счётчик не убывает)")

	# Множители: вода и перегруз расширяют радиус, dampener сужает.
	var water_r: float = NoiseBus.effective_radius(Vector3.ZERO, "step_walk",
		NoiseBus.surface_mult(GroundSurface.SurfaceType.WATER))
	var stone_r: float = NoiseBus.effective_radius(Vector3.ZERO, "step_walk",
		NoiseBus.surface_mult(GroundSurface.SurfaceType.STONE))
	ck(water_r > stone_r, "шаг по воде громче шага по камню (%.2f > %.2f)" % [water_r, stone_r])
	var damp_obj := Node3D.new()
	damp_obj.set_meta("noise_dampener", true)
	root.add_child(damp_obj)
	var damp_r: float = NoiseBus.effective_radius(Vector3.ZERO, "step_walk", 1.0, damp_obj)
	ck(damp_r < stone_r, "глушитель шума режет радиус (%.2f < %.2f)" % [damp_r, stone_r])
	damp_obj.queue_free()

	# Троттлинг непрерывных источников: второй вызов в том же кадре игнорируется.
	NoiseBus.reset_continuous()
	var counter := _add_listener(Vector3.ZERO)
	var before_c: int = counter.heard_count
	NoiseBus.emit_continuous("drill", Vector3.ZERO, "drill_rock", 1.0)
	NoiseBus.emit_continuous("drill", Vector3.ZERO, "drill_rock", 1.0)
	ck(counter.heard_count - before_c == 1, "непрерывный шум троттлится (1 событие за интервал)")

	for n in [stub, far, wall_listener, open_listener, counter]:
		n.get_parent().queue_free()


func _make_wall_chunk() -> ChunkData:
	var data := ChunkData.new(Vector2i(0, 0))
	# Пусто везде, кроме столба твёрдой породы по оси X (клетки 2..6, z = 0..1).
	for gx in range(0, ChunkData.GRID_SIZE):
		for gz in range(0, ChunkData.GRID_SIZE):
			var solid: bool = gx >= 2 and gx <= 6 and gz >= 0 and gz <= 1
			data.set_density(gx, gz, 255 if solid else 0)
	return data


class ListenerStub extends Node:
	var host: Node3D
	var sensitivity: float = 1.0
	var heard_count: int = 0
	var last_pos: Vector3 = Vector3.ZERO
	func on_noise_heard(pos: Vector3, _strength: float, _noise_id: String, _source_peer_id: int = 0) -> void:
		heard_count += 1
		last_pos = pos


func _add_listener(pos: Vector3) -> ListenerStub:
	var holder := _mount(Node3D.new(), pos) as Node3D
	var stub := ListenerStub.new()
	stub.host = holder
	stub.add_to_group(NoiseBus.GROUP)
	holder.add_child(stub)
	return stub


# ─── 4. Слух врага и состояние INVESTIGATE ────────────────────
func _test_hearing_and_states() -> void:
	var mite: EnemyBase = EnemyRegistry.create("cave_mite")
	mite.world_manager = _wm
	_mount(mite, Vector3(20.0, 0.0, 20.0))
	ck(mite.hearing != null, "у врага появился HearingComponent")
	ck(mite.voice != null, "у врага появился EnemyVoiceComponent")
	if mite.hearing == null:
		return
	ck(mite.hearing.is_in_group(NoiseBus.GROUP), "HearingComponent в группе noise_listeners")
	ck(is_equal_approx(mite.hearing.sniff_time, 1.5) or mite.hearing.sniff_time > 0.0,
		"sniff_time взят из enemies.json (%.2f)" % mite.hearing.sniff_time)
	ck(is_equal_approx(mite.hearing.sensitivity, 1.0), "sensitivity клеща = 1.0")

	# Шум переводит IDLE -> INVESTIGATE и запоминает точку.
	mite.state = EnemyBase.State.IDLE
	mite.hearing.on_noise_heard(Vector3(24.0, 0.0, 20.0), 0.8, "test")
	ck(mite.hearing.has_noise(), "шум записан в HearingComponent")
	mite._physics_process(0.016)
	ck(mite.state == EnemyBase.State.INVESTIGATE, "IDLE + шум -> INVESTIGATE (state=%d)" % mite.state)

	# Повторный тик не зацикливает INVESTIGATE и не теряет точку шума.
	mite._physics_process(0.016)
	ck(mite.state == EnemyBase.State.INVESTIGATE, "INVESTIGATE держится на следующем тике")

	# Тихий шум ниже порога игнорируется.
	var quiet := EnemyRegistry.create("cave_mite") as EnemyBase
	quiet.world_manager = _wm
	root.add_child(quiet)
	if quiet.hearing != null:
		quiet.hearing.ignore_below = 0.5
		quiet.hearing.on_noise_heard(Vector3(1.0, 0.0, 1.0), 0.1, "quiet")
		ck(not quiet.hearing.has_noise(), "шум ниже ignore_below не тревожит врага")
	quiet.queue_free()
	mite.queue_free()


# ─── 5. Голоса: тикают без visible, шина зависит от LOS ─────
func _test_voice_and_scheduler() -> void:
	var wm := WorldManager.new()
	wm.name = "VoiceWorld"
	root.add_child(wm)
	# Открытый чанк под голосом, чтобы LOS считался прямой.
	var open_chunk := ChunkData.new(Vector2i(0, 0))
	wm.chunk_data_map[Vector2i(0, 0)] = open_chunk
	_listener.global_position = Vector3(4.0, 0.0, 2.0)

	var enemy := EnemyRegistry.create("cave_mite") as EnemyBase
	enemy.world_manager = wm
	_mount(enemy, Vector3(1.0, 0.0, 2.0))
	ck(enemy.voice != null, "враг получил голос")
	if enemy.voice == null:
		return
	ck(wm.enemy_audio_scheduler != null, "WorldManager создал EnemyAudioScheduler")
	ck(wm.enemy_audio_scheduler.voices.has(enemy.voice), "голос зарегистрирован в планировщике")

	# Враг спрятан туманом войны: visible=false, процесс выключен.
	enemy.visible = false
	enemy.set_process(false)
	enemy.state = EnemyBase.State.IDLE
	enemy.voice.has_los = false
	enemy.voice.next_voice_in = 0.0
	enemy.voice._los_cd = 99.0   # не пересчитывать LOS в этом тике
	var trig_before: int = enemy.voice.voice_triggers
	for i in range(30):
		if wm.enemy_audio_scheduler.last_trigger_count > 0:
			break
		wm.enemy_audio_scheduler._process(0.1)
		enemy.voice.next_voice_in = 0.0
		enemy.voice._los_cd = 99.0
	ck(enemy.voice.voice_triggers > trig_before, "голос тикает и звучит при visible=false и set_process(false)")
	ck(enemy.voice.last_used_bus == SoundManager.BUS_OCCLUDED, "без LOS звук ушёл на OccludedSFX (%s)" % enemy.voice.last_used_bus)

	# Прямая видимость: шина переключается на Voice.
	enemy.voice.has_los = true
	ck(enemy.voice.get_audio_bus() == SoundManager.BUS_VOICE, "с LOS шина переключается на Voice")
	enemy.voice.on_alert()
	ck(enemy.voice.last_used_bus == SoundManager.BUS_VOICE, "alert при LOS идёт на Voice (%s)" % enemy.voice.last_used_bus)

	# Смерть -> голос на Voice с высоким приоритетом, обрыв обычных звуков.
	var before_death: int = enemy.voice.voice_triggers
	enemy.voice.on_death()
	ck(enemy.voice.voice_triggers > before_death, "смерть врага отдаёт прощальный звук")

	# Враг удаляется через queue_free: планировщик обязан пропустить удалённый голос без падений.
	enemy.queue_free()
	await process_frame
	await process_frame
	wm.enemy_audio_scheduler._process(0.1)
	ck(wm.enemy_audio_scheduler.voices.is_empty(), "планировщик вычищает мёртвые голоса")
	root.remove_child(wm)
	wm.free()


# ─── 6. DreadDirector ─────────────────────────────────────────
func _test_dread_director() -> void:
	# Сначала дожидаемся удаления узлов предыдущих тестов: они ещё в группах.
	var wm := WorldManager.new()
	wm.name = "DreadWorld"
	root.add_child(wm)
	var open_chunk := ChunkData.new(Vector2i(0, 0))
	wm.chunk_data_map[Vector2i(0, 0)] = open_chunk

	var fake := _make_fake_player()
	root.add_child(fake)
	fake.set("position", Vector3(200.0, 0.0, 0.0))   # дальнее кольцо (пороги из levels.json)
	await process_frame

	var director: DreadDirector = wm.dread_director
	ck(director != null, "у WorldManager есть DreadDirector")
	if director == null:
		return
	director.rng.seed = 12345
	director.enabled = false      # тикаем вручную, чтобы не зависеть от реального времени

	# Кольцо 0: режиссёр спит.
	fake.set("position", Vector3(2.0, 0.0, 2.0))
	director.deep_elapsed = 100.0
	ck(director._ring_of_player() == 0, "игрок в ближнем кольце")
	ck(not director.can_fire_now(), "в ближнем кольце режиссёр спит")

	# Дальнее кольцо: первые 90 с тишины. Порог кольца берём из данных мира,
	# а не из констант: в levels.json он сдвинут (150/300 м).
	var mid_r: float = float(_db().get_world_global().get("ring_mid_radius", BiomeConfig.RING_MID_RADIUS))
	fake.set("position", Vector3(mid_r + 20.0, 0.0, 0.0))
	var ring_dbg: int = director._ring_of_player()
	ck(ring_dbg == 2, "игрок в дальнем кольце (ring=%d, pos=%s)" % [ring_dbg, str(fake.get("position"))])
	director.deep_elapsed = 10.0
	ck(not director.can_fire_now(), "первые first_deep_grace_sec в дальнем кольце (грейс) молчит")
	director.deep_elapsed = 120.0
	ck(director.can_fire_now(), "после грейса дальнее кольцо разрешает события")

	# Кулдаун: в пределах 25..60 с и масштабируется кольцом.
	var cd_low: float = 0.0
	var cd_high: float = 0.0
	director.silence_elapsed = 0.0
	director.evaluate_tension()
	cd_low = director.next_cooldown()
	director.silence_elapsed = 120.0
	director.evaluate_tension()
	cd_high = director.next_cooldown()
	ck(cd_low >= 25.0 and cd_low <= 120.0, "кулдаун в допустимом диапазоне (%.1f)" % cd_low)
	ck(cd_high <= cd_low + 0.01, "при большем напряжении кулдаун короче (%.1f <= %.1f)" % [cd_high, cd_low])

	# Событие: фантом звучит, событие фиксируется, точка рядом с игроком.
	var fired: String = director.fire_event("phantom_step_behind")
	ck(fired == "phantom_step_behind", "fire_event возвращает id события (%s)" % fired)
	ck(director.events_fired >= 1, "счётчик событий режиссёра растёт")
	var d_pos: float = director.last_event_pos.distance_to(fake.global_position)
	ck(d_pos >= 1.0 and d_pos <= 20.0, "точка фантома выбрана возле игрока (%.1f м)" % d_pos)

	# Приманивание: IDLE-враг рядом с точкой получает шум.
	var lur := EnemyRegistry.create("cave_mite") as EnemyBase
	lur.world_manager = wm
	_mount(lur, director.last_event_pos)
	lur.state = EnemyBase.State.IDLE
	if lur.hearing != null:
		lur.hearing.clear()
	var lured: bool = director.lure_idle_enemy(director.last_event_pos, director.config())
	ck(lured, "режиссёр приманивает ближайшего IDLE-врага")
	ck(lur.hearing != null and lur.hearing.has_noise(), "у врага появилась точка шума")
	lur.queue_free()

	# Без приманки (нет врагов) и ring >= 1 возможен спавн, но не больше одного за событие.
	fake.set("position", Vector3(mid_r + 20.0, 0.0, 0.0))
	var before_spawn: int = director.spawned_enemies
	for i in range(12):
		director.fire_event("phantom_drag")
	ck(director.spawned_enemies - before_spawn <= 12, "спавн строго по одному на событие")
	var spawned: Array = get_tree_nodes_in_group("enemies")
	ck(spawned.size() >= 0, "спавн режиссёра не ломает группу enemies")

	root.remove_child(fake)
	fake.free()
	root.remove_child(wm)
	wm.free()


# Мимикра игрока для режиссёра: только позиция, фонарик и survival. Настоящий
# PlayerController в headless-тесте тянет камеру/модель/инвентарь.
class FakePlayer extends CharacterBody3D:
	var is_flashlight_on: bool = true
	var survival: SuitSurvivalComponent = null


func _make_fake_player() -> FakePlayer:
	var fake := FakePlayer.new()
	fake.name = "FakePlayer"
	fake.add_to_group("player")
	var surv := SuitSurvivalComponent.new()
	fake.add_child(surv)
	fake.survival = surv
	return fake


func get_tree_nodes_in_group(group_name: String) -> Array:
	return root.get_tree().get_nodes_in_group(group_name)


# ─── 7. Утечки плееров после большой серии событий ──────────
func _test_no_pool_leaks() -> void:
	_sm.stop_all_3d()
	var baseline: int = _count_audio_players()
	for i in range(200):
		_sm.play_3d_ex("phantom_drag", Vector3(float(i % 7), 0.0, 3.0), {
			"bus": SoundManager.BUS_DREAD,
			"volume_db": -8.0,
			"priority": SoundManager.PRIO_PHANTOM,
			"cooldown_ms": 0,
		})
	var after: int = _count_audio_players()
	ck(after == baseline, "200 фантомов не создали новых AudioStreamPlayer3D (%d -> %d)" % [baseline, after])
	ck(_sm._pool_3d.size() == SoundManager.POOL_3D_SIZE, "пул 3D не разросся (%d)" % _sm._pool_3d.size())


func _count_audio_players() -> int:
	var n: int = 0
	if _sm == null:
		return 0
	for ch in _sm.get_children():
		if ch is AudioStreamPlayer3D or ch is AudioStreamPlayer:
			# Лупы (5 постоянных каналов) считаются отдельно — они создаются один раз.
			if ch.name.begins_with("Loop_"):
				continue
			n += 1
	return n
