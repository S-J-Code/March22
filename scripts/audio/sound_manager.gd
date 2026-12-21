class_name SoundManager extends Node
# Централизованный звуковой движок: авто-шины с пещерным ревербом и occlusion за стенами,
# пул 2D/3D плееров с приоритетами, антиспам, вариация питча и плавные лупы (бур, огнемёт,
# пробоина, дыхание).
#
# Хоррор-слой: рекурсивная загрузка res://assets/sfx/<группа>/<id>_01..04.wav в
# AudioStreamRandomizer под ключом <id>, шины Voice (голоса монстров с LOS) и Dread
# (фантомы режиссёра страха), duck_ambient() для «тишины перед атакой», play_3d_ex()
# для EnemyAudioScheduler и DreadDirector.

const Soundscape = preload("res://scripts/audio/ambient_soundscape.gd")
const SFX_DIR: String = "res://assets/sfx"
const POOL_3D_SIZE: int = 16
const POOL_2D_SIZE: int = 6

const BUS_UI: String = "UI"
const BUS_AMBIENT: String = "Ambient"
const BUS_CAVE: String = "CaveSFX"
const BUS_OCCLUDED: String = "OccludedSFX"
const BUS_VOICE: String = "Voice"
const BUS_DREAD: String = "Dread"

# Приоритеты пула 3D: низкоприоритетный звук никогда не вытесняет высокоприоритетный.
const PRIO_IDLE: int = 0
const PRIO_MOVE: int = 2
const PRIO_STEP: int = 3
const PRIO_PHANTOM: int = 4
const PRIO_ATTACK: int = 6
const PRIO_DEATH: int = 8

const RANDOMIZER_PITCH: float = 1.06
const RANDOMIZER_VOLUME_DB: float = 1.5

static var instance: SoundManager = null

var world_manager: WorldManager = null
var listener_node: Node3D = null

var _streams: Dictionary = {}        # sound_id: String -> AudioStream (оба варианта/рандомайзер)
var _last_played: Dictionary = {}    # sound/source key -> int (msec)
var _bus_cooldowns: Dictionary = {}  # ключ play_3d_ex -> int (msec)
var _pool_3d: Array[AudioStreamPlayer3D] = []
var _pool_2d: Array[AudioStreamPlayer] = []
var _pool_prio: Array[int] = []
var _idx_3d: int = 0
var _last_3d_player: AudioStreamPlayer3D = null
var _idx_2d: int = 0

# Постоянные луп-каналы с плавным изменением громкости
var _loops: Dictionary = {}          # loop_id -> {player, base_db, target_db, active}
var _soundscape: Node
var _ambient_duck_until: int = 0     # msec, до которого Ambient приглушён


func _ready() -> void:
	instance = self
	process_mode = Node.PROCESS_MODE_ALWAYS
	_setup_audio_buses()
	_build_pools()
	_preload_sfx()
	_setup_loops()
	_soundscape = Soundscape.new()
	_soundscape.name = "AmbientSoundscape"
	_soundscape.process_mode = Node.PROCESS_MODE_PAUSABLE
	add_child(_soundscape)
	get_tree().node_added.connect(_on_node_added)
	for button in get_tree().root.find_children("*", "BaseButton", true, false):
		_connect_button(button)


func _on_node_added(node: Node) -> void:
	if node is BaseButton:
		_connect_button(node)

func _connect_button(node: Node) -> void:
	var button := node as BaseButton
	if button != null and not button.pressed.is_connected(_on_button_pressed):
		button.pressed.connect(_on_button_pressed)

func _on_button_pressed() -> void:
	play_2d("ui_click", -12.0, 0.04, 70)

func bind_context(p_world: WorldManager, p_listener: Node3D) -> void:
	world_manager = p_world
	listener_node = p_listener
	if _soundscape != null:
		_soundscape.call("bind_context", self, p_world, p_listener)


func has_sound(sound_id: String) -> bool:
	return _streams.has(sound_id) and _streams[sound_id] != null


# Статический вариант для GameDB.validate_all(): читает уже собранный instance,
# без экземпляра возвращает true (валидация не должна падать без аудио-движка).
static func has_sound_static(sound_id: String) -> bool:
	if instance == null or not is_instance_valid(instance):
		return true
	return instance.has_sound(sound_id)


func get_sound_ids() -> Array:
	return _streams.keys()


func get_stream(sound_id: String) -> AudioStream:
	return _streams.get(sound_id) as AudioStream


# ── Автонастройка аудио-шин (без ручного редактирования в редакторе) ──

func _setup_audio_buses() -> void:
	_ensure_master_limiter()
	_ensure_bus(BUS_UI)
	_ensure_bus(BUS_AMBIENT)

	var cave_idx: int = _ensure_bus(BUS_CAVE)
	if AudioServer.get_bus_effect_count(cave_idx) == 0:
		var rev := AudioEffectReverb.new()
		rev.room_size = 0.52
		rev.damping = 0.65
		rev.wet = 0.22
		rev.dry = 0.88
		AudioServer.add_bus_effect(cave_idx, rev)

	var occ_idx: int = _ensure_bus(BUS_OCCLUDED)
	if AudioServer.get_bus_effect_count(occ_idx) == 0:
		var lp := AudioEffectLowPassFilter.new()
		lp.cutoff_hz = 650.0
		lp.resonance = 0.5
		AudioServer.add_bus_effect(occ_idx, lp)
		var rev2 := AudioEffectReverb.new()
		rev2.room_size = 0.68
		rev2.damping = 0.78
		rev2.wet = 0.32
		AudioServer.add_bus_effect(occ_idx, rev2)

	# Голоса монстров при прямой видимости: без тяжёлых эффектов, звук «открывается».
	var voice_idx: int = _ensure_bus(BUS_VOICE)
	while AudioServer.get_bus_effect_count(voice_idx) > 0:
		AudioServer.remove_bus_effect(voice_idx, 0)

	# Фантомы режиссёра страха: длинный хвост, глубже пещерного реверба.
	var dread_idx: int = _ensure_bus(BUS_DREAD)
	if AudioServer.get_bus_effect_count(dread_idx) == 0:
		var dread_rev := AudioEffectReverb.new()
		dread_rev.room_size = 0.86
		dread_rev.damping = 0.52
		dread_rev.spread = 1.0
		dread_rev.wet = 0.42
		dread_rev.dry = 0.74
		dread_rev.predelay_msec = 45.0
		AudioServer.add_bus_effect(dread_idx, dread_rev)


func _ensure_master_limiter() -> void:
	var master_idx: int = AudioServer.get_bus_index("Master")
	if master_idx == -1:
		return
	for i in range(AudioServer.get_bus_effect_count(master_idx)):
		if AudioServer.get_bus_effect(master_idx, i) is AudioEffectLimiter:
			return
	var lim := AudioEffectLimiter.new()
	lim.ceiling_db = -0.5
	lim.threshold_db = -3.0
	lim.soft_clip_db = 2.0
	lim.soft_clip_ratio = 4.0
	AudioServer.add_bus_effect(master_idx, lim)


func _ensure_bus(bus_name: String) -> int:
	var idx: int = AudioServer.get_bus_index(bus_name)
	if idx != -1:
		return idx
	AudioServer.add_bus()
	idx = AudioServer.bus_count - 1
	AudioServer.set_bus_name(idx, bus_name)
	AudioServer.set_bus_send(idx, "Master")
	return idx


func _build_pools() -> void:
	for i in range(POOL_3D_SIZE):
		var p := AudioStreamPlayer3D.new()
		p.name = "Sfx3D_%d" % i
		p.unit_size = 6.5
		p.max_distance = 26.0
		p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		p.bus = BUS_CAVE
		add_child(p)
		_pool_3d.append(p)
		_pool_prio.append(-1)

	for i in range(POOL_2D_SIZE):
		var p2 := AudioStreamPlayer.new()
		p2.name = "Sfx2D_%d" % i
		p2.bus = BUS_UI
		add_child(p2)
		_pool_2d.append(p2)


func _preload_sfx() -> void:
	var ids: Array[String] = [
		"drill_loop", "flamer_loop", "suit_hiss_loop", "o2_breath_loop", "cave_ambient_loop",
		"laser_shot", "dynamite_fuse", "dynamite_boom", "flare_ignite",
		"step_rock", "step_water",
		"pickaxe_swing", "pickaxe_hit_flesh", "pickaxe_hit_rock", "pickaxe_clang",
		"suit_hit", "suit_breach", "patch_apply", "injector_use",
		"mite_leap", "mite_die", "mite_step", "bat_chirp", "bat_die",
		"pickup", "ui_click", "ore_ping", "elevator_hum",
		# Покрытия под ногами (шаги) и падение предметов
		"step_dirt", "step_slime", "step_lava",
		"drop_rock", "drop_dirt", "drop_slime", "drop_water", "drop_lava",
		# Технический «чик-чик-щёлк» перезарядки/обслуживания
		"battery_click_sequence",
	]
	for sid in ids:
		for ext in [".ogg", ".wav"]:
			var path: String = "%s/%s%s" % [SFX_DIR, sid, ext]
			if ResourceLoader.exists(path):
				var st := load(path) as AudioStream
				if st != null:
					_streams[sid] = st
					break
	_scan_sfx_tree()
	var wake := AudioStreamRandomizer.new()
	for path: String in GameDB.entity_db.get("wake_sounds", []):
		if ResourceLoader.exists(path, "AudioStream"):
			var stream := load(path) as AudioStream
			if stream != null:
				wake.add_stream(-1, stream)
	if wake.streams_count > 0:
		_streams["ent_pod_wake"] = wake
	var entity_series := _collect_series(SFX_DIR + "/entity_events")
	for id: String in ["ent_wall_reply", "ent_gravel_flow", "ent_backfill_stop"]:
		var variants := AudioStreamRandomizer.new()
		variants.playback_mode = AudioStreamRandomizer.PLAYBACK_RANDOM_NO_REPEATS
		for path: String in entity_series.get(id, []):
			if ResourceLoader.exists(path, "AudioStream"):
				variants.add_stream(-1, load(path) as AudioStream)
		if variants.streams_count > 0:
			_streams[id] = variants


# Рекурсивный обход res://assets/sfx: серии <id>_01.wav .. <id>_NN.wav собираются
# в AudioStreamRandomizer под ключом <id>. Одиночные файлы грузятся как раньше.
func _scan_sfx_tree() -> void:
	var ids_by_group: Dictionary = _collect_series(SFX_DIR)
	for sid in ids_by_group.keys():
		var paths: Array = ids_by_group[sid]
		# Новые серии шагов имеют приоритет, одиночные звуки служат запасными.
		if _streams.has(sid) and not (str(sid).begins_with("step_") and paths.size() > 1):
			continue
		if paths.size() == 1:
			# Один вариант: обычный одиночный стрим под ключом <id> (amb_tunnel_air, noise_dampener_on...).
			var solo_stream := load(str(paths[0])) as AudioStream
			if solo_stream != null:
				_streams[sid] = solo_stream
			continue
		var rnd := AudioStreamRandomizer.new()
		rnd.random_pitch = RANDOMIZER_PITCH
		rnd.random_volume_offset_db = RANDOMIZER_VOLUME_DB
		for entry in paths:
			var path: String = str(entry)
			if not ResourceLoader.exists(path):
				continue
			var stream := load(path) as AudioStream
			if stream != null:
				rnd.add_stream(-1, stream)
		if rnd.streams_count > 0:
			_streams[sid] = rnd
		elif not _streams.has(sid):
			push_warning("SoundManager: серия '%s' не загрузилась (нет импортированных семплов?)" % sid)


# Рекурсивный обход res://assets/sfx. Возвращает id -> Array[String] путей вариантов
# (по возрастанию суффикса _01.._NN). Одиночные файлы в подпапках регистрируются
# напрямую в _streams, если такого ключа ещё нет.
func _collect_series(dir_path: String) -> Dictionary:
	var found: Dictionary = {}
	_scan_dir(dir_path, found)
	var out: Dictionary = {}
	for sid in found.keys():
		var value: Variant = found[sid]
		if not (value is Array):
			continue
		var list: Array = value
		var ids: Array = []
		var by_idx: Dictionary = {}
		for item in list:
			if not (item is Dictionary):
				continue
			var idx: int = int((item as Dictionary)["idx"])
			ids.append(idx)
			by_idx[idx] = str((item as Dictionary)["path"])
		ids.sort()
		var paths: Array = []
		for idx in ids:
			paths.append(str(by_idx[idx]))
		out[sid] = paths
	return out


func _scan_dir(dir_path: String, acc: Dictionary) -> void:
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return
	var subdirs: Array = []
	var files: Array = []
	dir.list_dir_begin()
	var entry: String = dir.get_next()
	while entry != "":
		if not entry.begins_with("."):
			if dir.current_is_dir():
				subdirs.append(entry)
			else:
				files.append(entry)
		entry = dir.get_next()
	dir.list_dir_end()
	for sub in subdirs:
		if dir_path != SFX_DIR or str(sub) != "entity_events":
			_scan_dir(dir_path + "/" + str(sub), acc)
	for file_entry in files:
		var name: String = str(file_entry)
		if not name.ends_with(".wav") or name.ends_with(".import"):
			continue
		var full: String = dir_path + "/" + name
		var base: String = name.get_basename()
		var variant: Variant = _split_variant(base)
		if variant is Dictionary:
			var sid: String = str((variant as Dictionary)["id"])
			if not (acc.get(sid, null) is Array):
				acc[sid] = []
			(acc[sid] as Array).append({"path": full, "idx": int((variant as Dictionary)["idx"])})
		elif not _streams.has(base) and not acc.has(base):
			# Одиночный файл в подпапке: ключ = имя файла.
			var alone := load(full) as AudioStream
			if alone != null:
				_streams[base] = alone


# "mite_skitter_03" -> {id: "mite_skitter", idx: 3}; не серия -> пустой Variant.
func _split_variant(base: String) -> Variant:
	# После импорта Godot 4.7 папка варианта называется "mite_skitter_01.wav"
	# (внутри .import и семпл), поэтому расширение снимаем до разбора суффикса.
	var stem: String = base
	if stem.ends_with(".wav"):
		stem = stem.substr(0, stem.length() - 4)
	var us: int = stem.rfind("_")
	if us <= 0 or us >= stem.length() - 1:
		return null
	var suffix: String = stem.substr(us + 1)
	if suffix.length() != 2 or not suffix.is_valid_int():
		return null
	return {"id": stem.substr(0, us), "idx": suffix.to_int()}


func _setup_loops() -> void:
	_create_loop("ambient", "cave_ambient_loop", BUS_AMBIENT, -14.0)
	_create_loop("drill", "drill_loop", BUS_CAVE, -8.0)
	_create_loop("flamer", "flamer_loop", BUS_CAVE, -7.0)
	_create_loop("hiss", "suit_hiss_loop", BUS_UI, -10.0)
	_create_loop("breath", "o2_breath_loop", BUS_UI, -18.5)


func _create_loop(loop_id: String, sound_id: String, bus_name: String, base_db: float) -> void:
	var p := AudioStreamPlayer.new()
	p.name = "Loop_" + loop_id
	p.bus = bus_name
	p.volume_db = -60.0
	var st: AudioStream = _streams.get(sound_id) as AudioStream
	if st is AudioStreamWAV:
		(st as AudioStreamWAV).loop_mode = AudioStreamWAV.LOOP_FORWARD
		(st as AudioStreamWAV).loop_end = int((st as AudioStreamWAV).get_length() * float((st as AudioStreamWAV).mix_rate))
	elif st is AudioStreamOggVorbis:
		(st as AudioStreamOggVorbis).loop = true
	p.stream = st
	add_child(p)
	_loops[loop_id] = {
		"player": p,
		"base_db": base_db,
		"target_db": -60.0,
		"active": false,
	}


# ── Воспроизведение одноразовых звуков ───────────────────────

func play_2d(sound_id: String, volume_db: float = -4.0, pitch_jitter: float = 0.06, min_interval_ms: int = 50) -> void:
	var st: AudioStream = _streams.get(sound_id) as AudioStream
	if st == null or not _check_cooldown(sound_id, min_interval_ms):
		return
	var p: AudioStreamPlayer = _pool_2d[_idx_2d]
	_idx_2d = (_idx_2d + 1) % POOL_2D_SIZE
	p.stream = st
	p.bus = BUS_UI
	p.volume_db = volume_db
	p.pitch_scale = randf_range(1.0 - pitch_jitter, 1.0 + pitch_jitter)
	p.play()


func play_3d(
	sound_id: String,
	world_pos: Vector3,
	volume_db: float = -2.0,
	pitch_jitter: float = 0.08,
	min_interval_ms: int = 60,
	in_mine: bool = true
) -> void:
	var st: AudioStream = _streams.get(sound_id) as AudioStream
	if st == null or not _check_cooldown(sound_id, min_interval_ms, world_pos):
		return

	var occluded: bool = false
	if in_mine and world_manager and listener_node and is_instance_valid(listener_node):
		if world_manager.has_method("has_grid_los"):
			occluded = not bool(world_manager.call("has_grid_los", listener_node.global_position, world_pos))

	var slot: int = _reserve_slot(PRIO_STEP)
	if slot < 0:
		return
	var p: AudioStreamPlayer3D = _pool_3d[slot]
	_pool_prio[slot] = PRIO_STEP
	_last_3d_player = p
	p.stream = st
	p.global_position = world_pos
	p.max_distance = 26.0
	p.unit_size = 6.5
	p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	p.bus = BUS_OCCLUDED if occluded else (BUS_CAVE if in_mine else BUS_UI)
	p.volume_db = volume_db - (6.0 if occluded else 0.0)
	p.pitch_scale = randf_range(1.0 - pitch_jitter, 1.0 + pitch_jitter)
	p.play()


# Расширенное 3D-воспроизведение для EnemyAudioScheduler и DreadDirector.
# opts: bus, max_distance, unit_size, volume_db, priority, cooldown_ms, attenuation_model,
#       pitch_jitter. Возвращает плеер (или null, если звук не влез в пул).
func play_3d_ex(sound_id: String, world_pos: Vector3, opts: Dictionary = {}) -> AudioStreamPlayer3D:
	var st: AudioStream = _streams.get(sound_id) as AudioStream
	if st == null:
		return null
	var cooldown_ms: int = int(opts.get("cooldown_ms", 0))
	if cooldown_ms > 0:
		var source_key: String = str(opts.get("source_key", str(world_pos)))
		var key: String = "ex|%s|%s|%s" % [sound_id, str(opts.get("bus", "")), source_key]
		var now: int = Time.get_ticks_msec()
		if now - int(_bus_cooldowns.get(key, -999999)) < cooldown_ms:
			return null
		_bus_cooldowns[key] = now

	var prio: int = int(opts.get("priority", PRIO_STEP))
	var slot: int = _reserve_slot(prio)
	if slot < 0:
		return null
	var p: AudioStreamPlayer3D = _pool_3d[slot]
	_pool_prio[slot] = prio
	_last_3d_player = p
	p.stream = st
	p.global_position = world_pos
	p.bus = str(opts.get("bus", BUS_VOICE))
	p.max_distance = float(opts.get("max_distance", 30.0))
	p.unit_size = float(opts.get("unit_size", 8.0))
	p.volume_db = float(opts.get("volume_db", -4.0))
	p.attenuation_model = int(opts.get(
		"attenuation_model", AudioStreamPlayer3D.ATTENUATION_INVERSE_SQUARE_DISTANCE))
	var jitter: float = float(opts.get("pitch_jitter", 0.0))
	p.pitch_scale = randf_range(1.0 - jitter, 1.0 + jitter) if jitter > 0.0 else 1.0
	p.play()
	return p


# Полная остановка пула (смена локации, тесты): сбрасывает и приоритеты слотов.
func stop_all_3d() -> void:
	for i in range(_pool_3d.size()):
		var p: AudioStreamPlayer3D = _pool_3d[i]
		p.stop()
		p.stream = null
		_pool_prio[i] = -1
	_last_3d_player = null


# Свободный плеер -> самый старый низкоприоритетный. Низкий приоритет не вытесняет
# высокий: лучше потерять один звук, чем порвать смерть/атаку.
func _reserve_slot(prio: int) -> int:
	var n: int = _pool_3d.size()
	for i in range(n):
		if not _pool_3d[i].playing:
			_pool_prio[i] = -1
			return i
	var best_i: int = -1
	var best_prio: int = 1 << 30
	for i in range(n):
		if _pool_prio[i] < best_prio:
			best_prio = _pool_prio[i]
			best_i = i
	if best_i < 0 or prio < best_prio:
		return -1
	return best_i


# Тишина перед атакой и фантомное молчание: уводим Ambient в минус и обратно.
func duck_ambient(duration: float, target_db: float = -18.0) -> void:
	if not _loops.has("ambient"):
		return
	var entry: Dictionary = _loops["ambient"]
	var p: AudioStreamPlayer = entry["player"] as AudioStreamPlayer
	if p == null or not p.playing:
		return
	_ambient_duck_until = Time.get_ticks_msec() + int(maxf(0.05, duration) * 1000.0)
	p.volume_db = minf(p.volume_db, target_db)


func is_ambient_ducked() -> bool:
	return Time.get_ticks_msec() < _ambient_duck_until


func set_loop_active(loop_id: String, active: bool, intensity: float = 1.0) -> void:
	if not _loops.has(loop_id):
		return
	var entry: Dictionary = _loops[loop_id]
	var p: AudioStreamPlayer = entry["player"] as AudioStreamPlayer
	if p == null or p.stream == null:
		return
	entry["active"] = active
	if active:
		var extra: float = linear_to_db(clampf(intensity, 0.15, 1.5))
		entry["target_db"] = float(entry["base_db"]) + extra
		if not p.playing:
			p.play()
	else:
		entry["target_db"] = -60.0


func _process(delta: float) -> void:
	var rate: float = clampf(9.0 * delta, 0.0, 1.0)
	var ducking: bool = is_ambient_ducked()
	for loop_id in _loops.keys():
		var entry: Dictionary = _loops[loop_id]
		var p: AudioStreamPlayer = entry["player"] as AudioStreamPlayer
		if p == null or not p.playing:
			continue
		var tgt: float = float(entry["target_db"])
		if loop_id == "ambient" and ducking and float(entry["target_db"]) > -60.0:
			tgt = lerpf(tgt, -22.0, _ambient_duck_weight())
		p.volume_db = lerpf(p.volume_db, tgt, rate)
		if not bool(entry["active"]) and p.volume_db <= -54.0:
			p.stop()


# Глубина приглушения Ambient: 1.0 = полностью в -22 дБ, 0.0 = обычная громкость.
func _ambient_duck_weight() -> float:
	var remain: float = float(_ambient_duck_until - Time.get_ticks_msec())
	if remain <= 0.0:
		return 0.0
	return clampf(remain / 600.0, 0.0, 1.0)


func _check_cooldown(sound_id: String, min_ms: int, source_pos: Vector3 = Vector3.ZERO) -> bool:
	var now: int = Time.get_ticks_msec()
	# Per-source cooldown: two players performing the same sound at once must not mute each other.
	var source_key: String = str(source_pos)
	var key: String = "%s|%s" % [sound_id, source_key]
	var prev: int = int(_last_played.get(key, -9999))
	if now - prev < min_ms:
		return false
	_last_played[key] = now
	return true
