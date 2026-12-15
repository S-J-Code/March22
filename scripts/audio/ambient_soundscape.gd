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
	if _world == null:
		_wind.stop()
		_wind.volume_db = -60.0
		_timers.clear()
		return
	if _wind.stream == null:
		var stream := _manager.call("get_stream", "amb_tunnel_air") as AudioStream
		if stream is AudioStreamWAV:
			var wav := stream.duplicate() as AudioStreamWAV
			wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
			wav.loop_end = int(wav.get_length() * float(wav.mix_rate))
			_wind.stream = wav
		elif stream is AudioStreamOggVorbis:
			var ogg := stream.duplicate() as AudioStreamOggVorbis
			ogg.loop = true
			_wind.stream = ogg
	if _wind.stream != null and not _wind.playing:
		_wind.play()
	_timers.clear()
	for event in EVENTS:
		_timers.append(randf_range(1.5, float(event["min"])))

func _process(delta: float) -> void:
	if not is_instance_valid(_world) or not is_instance_valid(_listener) or _manager == null:
		return
	if not _listener.is_inside_tree():
		return
	if _wind != null and _wind.playing:
		var target: float = -29.0 if bool(_manager.call("is_ambient_ducked")) else -23.0
		_wind.volume_db = lerpf(_wind.volume_db, target, clampf(delta * 2.0, 0.0, 1.0))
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
