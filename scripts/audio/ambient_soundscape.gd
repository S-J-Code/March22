extends Node
# Локальные звуки шахты. Все запросы к миру используют кэш существующих клеток.

const EVENTS: Array[Dictionary] = [
	{"id": "drip", "min": 3.5, "max": 9.0, "db": -15.0, "wall": false},
	{"id": "rock_tick", "min": 7.0, "max": 18.0, "db": -16.0, "wall": true},
	{"id": "rock_creak", "min": 14.0, "max": 32.0, "db": -17.0, "wall": true},
	{"id": "rock_dust_fall", "min": 20.0, "max": 42.0, "db": -18.0, "wall": true},
]
const DIRECTIONS: Array[Vector2i] = [Vector2i.RIGHT, Vector2i.LEFT, Vector2i.UP, Vector2i.DOWN]

var _manager: Node
var _world: Node
var _listener: Node3D
var _wind: AudioStreamPlayer
var _wind_cfg: Dictionary = {}
var _wind_wait: float = 0.0
var _timers: Array[float] = []

func _ready() -> void:
	_wind = AudioStreamPlayer.new()
	_wind.name = "TunnelAir"
	_wind.bus = "Ambient"
	_wind.volume_db = -60.0
	add_child(_wind)

func bind_context(manager: Node, world: Node, listener: Node3D) -> void:
	_manager = manager
	_world = world
	_listener = listener
	if _wind == null:
		return
	_wind.stop()
	_timers.clear()
	if _world == null:
		return
	var db := get_node_or_null("/root/GameDB")
	_wind_cfg = db.call("get_dread_config").get("tunnel_wind", {}) if db != null else {}
	_wind.stream = _manager.call("get_stream", "amb_tunnel_air") as AudioStream
	if _wind.stream is AudioStreamRandomizer:
		(_wind.stream as AudioStreamRandomizer).playback_mode = AudioStreamRandomizer.PLAYBACK_RANDOM_NO_REPEATS
	_schedule_wind()
	for event in EVENTS:
		_timers.append(randf_range(1.5, float(event["min"])))

func _schedule_wind() -> void:
	if not _wind_cfg.is_empty():
		_wind_wait = randf_range(float(_wind_cfg.pause_min_sec), float(_wind_cfg.pause_max_sec))

func _update_wind(delta: float) -> void:
	if _wind.stream == null or _wind_cfg.is_empty():
		return
	var ducked := bool(_manager.call("is_ambient_ducked"))
	var volume := float(_wind_cfg.volume_db)
	if _wind.playing:
		var target := volume - float(_wind_cfg.duck_db) if ducked else volume
		_wind.volume_db = lerpf(_wind.volume_db, target, clampf(delta * 2.0, 0.0, 1.0))
		return
	# Пауза отсчитывается только после окончания порыва.
	_wind_wait -= delta
	if _wind_wait <= 0.0 and not ducked:
		_wind.volume_db = volume
		_wind.play()
		_schedule_wind()

func _process(delta: float) -> void:
	if not is_instance_valid(_world) or not is_instance_valid(_listener) or _manager == null:
		return
	if not _listener.is_inside_tree():
		return
	_update_wind(delta)
	if _timers.size() != EVENTS.size():
		return
	for i in range(EVENTS.size()):
		_timers[i] -= delta
		if _timers[i] > 0.0:
			continue
		var event: Dictionary = EVENTS[i]
		_timers[i] = randf_range(float(event["min"]), float(event["max"]))
		_emit_event(event)

func _emit_event(event: Dictionary) -> void:
	var origin: Vector3 = _listener.global_position
	for _attempt in range(12):
		var angle: float = randf() * TAU
		var distance: float = randf_range(3.0, 12.0)
		var point := origin + Vector3(cos(angle) * distance, 0.0, sin(angle) * distance)
		var x: int = roundi(point.x)
		var z: int = roundi(point.z)
		if not bool(_world.call("is_cell_walkable_cached", x, z, true)):
			continue
		if not bool(_world.call("has_grid_los", origin, point)):
			continue
		if bool(event["wall"]):
			var found_wall: bool = false
			for direction in DIRECTIONS:
				if not bool(_world.call("is_cell_walkable_cached", x + direction.x, z + direction.y, true)):
					point = Vector3(float(x) + direction.x * 0.35, origin.y, float(z) + direction.y * 0.35)
					found_wall = true
					break
			if not found_wall:
				continue
		_manager.call("play_3d_ex", str(event["id"]), point, {
			"bus": "CaveSFX", "max_distance": 22.0, "unit_size": 5.0,
			"volume_db": float(event["db"]), "priority": 0, "pitch_jitter": 0.07,
		})
		return
