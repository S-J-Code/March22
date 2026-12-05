extends SceneTree
# Функциональный тест "залипания" игрока у стены.
# Для каждой точки у стены: 20 кадров осесть → 40 кадров вперёд в стену →
# 60 кадров назад. Если после "назад" игрок не отходит — он залип.
# Перебирает варианты настроек CharacterBody3D, чтобы найти виновника.
# godot --headless --path <proj> --script res://tests/wall_stuck_variants.gd

const SEED: int = 424242
const SETTLE: int = 20
const PUSH: int = 40
const BACK: int = 60

var _stage: int = 0
var _wm: WorldManager = null
var _player: PlayerController = null
var _inv: InventoryComponent = null
var _stats: PlayerStatsComponent = null
var _surv: SuitSurvivalComponent = null
var _spots: Array = []

var _repeats: int = 1
var _rep: int = 0
var _variants: Array = [
	{"name": "baseline(now)"},
	{"name": "stop_on_slope=false", "stop": false},
	{"name": "max_slides=4", "slides": 4},
	{"name": "wall_min_slide_angle=0", "wdeg": 0.0},
	{"name": "floor_constant_speed=true", "const": true},
	{"name": "floor_block_on_wall=true", "block": true},
	{"name": "floor_max_angle=60", "maxang": 60.0},
	{"name": "all-fixes", "stop": false, "slides": 4, "wdeg": 0.0, "const": true, "block": true, "maxang": 60.0},
]
var _vidx: int = 0
var _spot: int = 0
var _tick: int = 0
var _min_vel: float = 0.0
var _pinned: int = 0
var _pin_pos: Vector3 = Vector3.ZERO
var _res: Array = []


func _initialize() -> void:
	print("── wall_stuck_variants ──")


func _physics_process(_d: float) -> bool:
	match _stage:
		0:
			_setup()
			_stage = 1
			return false
		1:
			if _wm.active_chunks.size() < 25:
				_wm.update_chunks_around([Vector3(8, 2, 8)], true)
				return false
			_collect_spots()
			if _spots.is_empty():
				print("нет точек")
				quit(1)
				return true
			print("spots=", _spots.size())
			_apply_variant(_variants[_vidx])
			_begin_spot()
			_stage = 2
			return false
		2:
			_run()
			return false
	return true


func _setup() -> void:
	_wm = WorldManager.new()
	root.add_child(_wm)
	_wm.set_level_and_seed(1, SEED)
	_inv = InventoryComponent.new()
	root.add_child(_inv)
	_stats = PlayerStatsComponent.new()
	root.add_child(_stats)
	_surv = SuitSurvivalComponent.new()
	root.add_child(_surv)
	_surv.set_process(false)
	_surv.bind_inventory(_inv)
	_surv.bind_stats(_stats)
	_player = (load("res://scenes/player.tscn") as PackedScene).instantiate() as PlayerController
	root.add_child(_player)
	_player.inventory = _inv
	_player.stats = _stats
	_player.survival = _surv
	_player.world_manager = _wm
	_player.global_position = Vector3(8, 3, 8)
	_wm.update_chunks_around([_player.global_position], true)


func _is_solid(data: ChunkData, lx: int, lz: int) -> bool:
	if lx < 0 or lz < 0 or lx >= ChunkData.GRID_SIZE or lz >= ChunkData.GRID_SIZE:
		return true
	return data.get_density(lx, lz) >= ChunkData.ISO_LEVEL


func _collect_spots() -> void:
	for key_v in _wm.chunk_data_map.keys():
		var coord: Vector2i = key_v
		var data: ChunkData = _wm.chunk_data_map[coord] as ChunkData
		if data == null:
			continue
		for cz in range(1, ChunkData.CHUNK_SIZE - 1):
			for cx in range(1, ChunkData.CHUNK_SIZE - 1):
				if _is_solid(data, cx, cz) or _is_solid(data, cx + 1, cz) \
						or _is_solid(data, cx, cz + 1) or _is_solid(data, cx + 1, cz + 1):
					continue
				if not _is_solid(data, cx, cz - 1):
					continue
				var wx: float = coord.x * ChunkData.CHUNK_SIZE + cx + 0.5
				var wz: float = coord.y * ChunkData.CHUNK_SIZE + cz + 0.5
				var fy: float = _wm.get_floor_height_at(Vector3(wx, 0.0, wz))
				_spots.append(Vector3(wx, fy + 1.2, wz))
				if _spots.size() >= 6:
					return


func _apply_variant(v: Dictionary) -> void:
	_player.floor_stop_on_slope = v.get("stop", true)
	_player.max_slides = int(v.get("slides", 12))
	_player.wall_min_slide_angle = deg_to_rad(float(v.get("wdeg", 15.0)))
	_player.floor_constant_speed = v.get("const", false)
	_player.floor_block_on_wall = v.get("block", false)
	_player.floor_max_angle = deg_to_rad(float(v.get("maxang", 45.0)))


func _begin_spot() -> void:
	_player.global_position = _spots[_spot]
	_player.velocity = Vector3.ZERO
	_player._camera_pivot.rotation = Vector3.ZERO
	_tick = 0
	_pinned = 0
	_min_vel = 999.0
	for a in ["move_forward", "move_back", "move_right", "move_left", "move_jump"]:
		Input.action_release(a)


func _run() -> void:
	_tick += 1
	if _tick == SETTLE:
		Input.action_press("move_forward")
	elif _tick == SETTLE + PUSH:
		_pin_pos = _player.global_position
		Input.action_release("move_forward")
		Input.action_press("move_back")
	elif _tick == SETTLE + PUSH + BACK:
		Input.action_release("move_back")
		var back_moved: float = Vector2(_player.global_position.x - _pin_pos.x,
			_player.global_position.z - _pin_pos.z).length()
		var stuck: bool = back_moved < 0.35
		if stuck:
			_res.append(1)
			var fh: float = _wm.get_floor_height_at(_player.global_position)
			print("      ЗАЛИП: pin_pos=%s end=%s fdy=%.3f wall=%s floor=%s wn=%s"
				% [_pin_pos.snapped(Vector3.ONE * 0.01), _player.global_position.snapped(Vector3.ONE * 0.01),
					_player.global_position.y - fh, str(_player.is_on_wall()), str(_player.is_on_floor()),
					str(_player.get_wall_normal().snapped(Vector3.ONE * 0.01))])
			for i in range(_player.get_slide_collision_count()):
				var c: KinematicCollision3D = _player.get_slide_collision(i)
				if c == null:
					continue
				print("        [%d] %s n=%s p=%s travel=%s" % [i, str(c.get_collider()).substr(0, 28),
					str(c.get_normal().snapped(Vector3.ONE * 0.01)),
					str(c.get_position().snapped(Vector3.ONE * 0.01)),
					str(c.get_travel().snapped(Vector3.ONE * 0.001))])
		else:
			_res.append(0)
		print("  spot%d back_moved=%.2f m  %s   (pinned=%d, min_speed_during_push=%.2f)"
			% [_spot, back_moved, "ЗАЛИП" if stuck else "ok", _pinned, _min_vel])
		_spot += 1
		if _spot < _spots.size():
			_begin_spot()
		else:
			var stuck_n: int = 0
			for r in _res:
				stuck_n += int(r)
			print("  VARIANT %-22s rep%d залипло %d/%d" % [_variants[_vidx]["name"], _rep, stuck_n, _res.size()])
			_res.clear()
			_spot = 0
			_rep += 1
			if _rep >= _repeats:
				_rep = 0
				_vidx += 1
				if _vidx >= _variants.size():
					print("DONE")
					quit(0)
					_stage = 3
					return
			_apply_variant(_variants[_vidx])
			_begin_spot()
		return

	# метрики в фазе движения
	if _tick > SETTLE and _tick <= SETTLE + PUSH:
		var spd: float = Vector2(_player.velocity.x, _player.velocity.z).length()
		_min_vel = minf(_min_vel, spd)
		if _player.get_slide_collision_count() >= _player.max_slides:
			_pinned += 1
