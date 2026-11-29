class_name SoundManager extends Node
# Централизованный звуковой движок: авто-шины с пещерным ревербом и occlusion за стенами,
# пул 2D/3D плееров, антиспам, вариация питча и плавные лупы (бур, огнемёт, пробоина, дыхание).

const SFX_DIR: String = "res://assets/sfx"
const POOL_3D_SIZE: int = 14
const POOL_2D_SIZE: int = 6

const BUS_UI: String = "UI"
const BUS_AMBIENT: String = "Ambient"
const BUS_CAVE: String = "CaveSFX"
const BUS_OCCLUDED: String = "OccludedSFX"

static var instance: SoundManager = null

var world_manager: WorldManager = null
var listener_node: Node3D = null

var _streams: Dictionary = {}        # sound_id: String -> AudioStream
var _last_played: Dictionary = {}    # sound_id: String -> int (msec)
var _pool_3d: Array[AudioStreamPlayer3D] = []
var _pool_2d: Array[AudioStreamPlayer] = []
var _idx_3d: int = 0
var _idx_2d: int = 0

# Постоянные луп-каналы с плавным изменением громкости
var _loops: Dictionary = {}          # loop_id -> {player, base_db, target_db, active}


func _ready() -> void:
	instance = self
	process_mode = Node.PROCESS_MODE_ALWAYS
	_setup_audio_buses()
	_build_pools()
	_preload_sfx()
	_setup_loops()


func bind_context(p_world: WorldManager, p_listener: Node3D) -> void:
	world_manager = p_world
	listener_node = p_listener


# ── Автонастройка аудио-шин (без ручного редактирования в редакторе) ──

func _setup_audio_buses() -> void:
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
		"step_rock", "step_water", "dodge_whoosh",
		"pickaxe_swing", "pickaxe_hit_flesh", "pickaxe_hit_rock", "pickaxe_clang",
		"suit_hit", "suit_breach", "patch_apply", "injector_use",
		"mite_leap", "mite_die", "bat_chirp", "bat_die",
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
	if st == null or not _check_cooldown(sound_id, min_interval_ms):
		return

	var occluded: bool = false
	if in_mine and world_manager and listener_node and is_instance_valid(listener_node):
		if world_manager.has_method("has_grid_los"):
			occluded = not bool(world_manager.call("has_grid_los", listener_node.global_position, world_pos))

	var p: AudioStreamPlayer3D = _pool_3d[_idx_3d]
	_idx_3d = (_idx_3d + 1) % POOL_3D_SIZE
	p.stream = st
	p.global_position = world_pos
	p.bus = BUS_OCCLUDED if occluded else (BUS_CAVE if in_mine else BUS_UI)
	p.volume_db = volume_db - (6.0 if occluded else 0.0)
	p.pitch_scale = randf_range(1.0 - pitch_jitter, 1.0 + pitch_jitter)
	p.play()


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
	for loop_id in _loops.keys():
		var entry: Dictionary = _loops[loop_id]
		var p: AudioStreamPlayer = entry["player"] as AudioStreamPlayer
		if p == null or not p.playing:
			continue
		var tgt: float = float(entry["target_db"])
		p.volume_db = lerpf(p.volume_db, tgt, rate)
		if not bool(entry["active"]) and p.volume_db <= -54.0:
			p.stop()


func _check_cooldown(sound_id: String, min_ms: int) -> bool:
	var now: int = Time.get_ticks_msec()
	var prev: int = int(_last_played.get(sound_id, -9999))
	if now - prev < min_ms:
		return false
	_last_played[sound_id] = now
	return true
