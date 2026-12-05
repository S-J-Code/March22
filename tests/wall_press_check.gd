extends SceneTree
# Диагностика: что происходит с игроком и физикой, когда он упирается в стену
# шахты. Мир — настоящий WorldManager (active_radius=2 → 25 чанков со своими
# коллизиями), игрок — настоящая сцена player.tscn.
# Запуск: godot --headless --path <proj> --script res://tests/wall_press_check.gd

const SEED: int = 424242
const LEVEL: int = 1
const WARMUP: int = 30
const PHASE: int = 120

var _stage: int = 0
var _wm: WorldManager = null
var _player: PlayerController = null
var _inv: InventoryComponent = null
var _stats: PlayerStatsComponent = null
var _surv: SuitSurvivalComponent = null
var _data: ChunkData = null

var _spots: Array = []       # {pos}
var _spot: int = 0
var _mode: int = 0           # 0 idle, 1 push, 2 push+strafe, 3 push→release, 4 jump-push
var _tick: int = 0
var _last_usec: int = 0
var _phase_phys: Array = []
var _phase_real: Array = []
var _pinned_frames: int = 0
var _start_pos: Vector3 = Vector3.ZERO
var _pin_pos: Vector3 = Vector3.ZERO
var _escaped: float = 0.0
var _trace_left: int = 0


func _initialize() -> void:
	_last_usec = Time.get_ticks_usec()
	print("── wall_press_check ──")


func _physics_process(_delta: float) -> bool:
	var now: int = Time.get_ticks_usec()
	var real_ms: float = float(now - _last_usec) / 1000.0
	_last_usec = now
	match _stage:
		0:
			_setup()
			_stage = 1
			return false
		1:
			# ждём загрузки мира
			if _wm.active_chunks.size() < 25:
				_wm.update_chunks_around([_player.global_position], true)
				return false
			print("chunks=", _wm.active_chunks.size())
			_pick_spots()
			if _spots.is_empty():
				print("нет точек у стены")
				quit(1)
				return true
			_start_run()
			_stage = 2
			return false
		2:
			_run(real_ms)
			return false
		_:
			return true


func _setup() -> void:
	_wm = WorldManager.new()
	_wm.name = "WM"
	root.add_child(_wm)
	_wm.set_level_and_seed(LEVEL, SEED)

	_inv = InventoryComponent.new()
	_inv.name = "Inv"
	root.add_child(_inv)
	_stats = PlayerStatsComponent.new()
	_stats.name = "Stats"
	root.add_child(_stats)
	_surv = SuitSurvivalComponent.new()
	_surv.name = "Surv"
	root.add_child(_surv)
	_surv.set_process(false)
	_surv.bind_inventory(_inv)
	_surv.bind_stats(_stats)

	_player = (load("res://scenes/player.tscn") as PackedScene).instantiate() as PlayerController
	_player.name = "Player"
	root.add_child(_player)
	_player.inventory = _inv
	_player.stats = _stats
	_player.survival = _surv
	_player.world_manager = _wm
	_player.global_position = Vector3(8.0, 3.0, 8.0)
	_player.velocity = Vector3.ZERO
	_wm.update_chunks_around([_player.global_position], true)
	_data = _wm.chunk_data_map.get(Vector2i(0, 0)) as ChunkData
	print("chunks after setup=", _wm.active_chunks.size())


func _is_solid(lx: int, lz: int) -> bool:
	if lx < 0 or lz < 0 or lx >= ChunkData.GRID_SIZE or lz >= ChunkData.GRID_SIZE:
		return true
	return _data.get_density(lx, lz) >= ChunkData.ISO_LEVEL


func _pick_spots() -> void:
	for cz in range(2, ChunkData.CHUNK_SIZE - 2):
		for cx in range(2, ChunkData.CHUNK_SIZE - 2):
			if _is_solid(cx, cz) or _is_solid(cx + 1, cz) or _is_solid(cx, cz + 1) or _is_solid(cx + 1, cz + 1):
				continue
			if not _is_solid(cx, cz - 1):
				continue
			var fy: float = _wm.get_floor_height_at(Vector3(cx + 0.5, 0.0, cz + 0.5))
			_spots.append({"pos": Vector3(cx + 0.5, fy + 1.2, cz + 0.5)})
			if _spots.size() >= 3:
				return
	print("spots=", _spots.size())


func _start_run() -> void:
	var p: Vector3 = _spots[_spot]["pos"]
	_player.global_position = p
	_player.velocity = Vector3.ZERO
	_player._camera_pivot.rotation = Vector3.ZERO
	_tick = 0
	_phase_phys.clear()
	_phase_real.clear()
	_pinned_frames = 0
	_start_pos = p
	_escaped = 0.0
	_trace_left = 0
	for a in ["move_forward", "move_jump", "move_right", "move_left", "move_sprint"]:
		Input.action_release(a)


func _run(real_ms: float) -> void:
	_tick += 1
	if _tick <= WARMUP:
		return
	var t: int = _tick - WARMUP

	# Управление по фазе
	match _mode:
		1, 3:
			if t == 1:
				Input.action_press("move_forward")
				_trace_left = 30
			if _mode == 3 and t == 60:
				Input.action_release("move_forward")
				Input.action_press("move_back")
				_pin_pos = _player.global_position
				_trace_left = 30
		2:
			if t == 1:
				Input.action_press("move_forward")
				Input.action_press("move_right")
				_trace_left = 30
		4:
			if t == 1:
				Input.action_press("move_forward")
				Input.action_press("move_jump")
				_trace_left = 30

	var ms: float = Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0
	_phase_phys.append(ms)
	_phase_real.append(real_ms)
	var slides: int = _player.get_slide_collision_count()
	if slides >= 12:
		_pinned_frames += 1
	if _trace_left > 0:
		_trace_left -= 1
		print("   t%3d phys=%6.2f real=%6.2f pos=%s vel=%s slides=%d floor=%s wall=%s"
			% [t, ms, real_ms, _player.global_position.snapped(Vector3.ONE * 0.01),
				_player.velocity.snapped(Vector3.ONE * 0.01), slides,
				str(_player.is_on_floor()), str(_player.is_on_wall())])

	if t >= PHASE:
		_report()
		_mode += 1
		if _mode > 4:
			_spot += 1
			_mode = 0
			if _spot >= _spots.size():
				print("DONE")
				quit(0)
				_stage = 3
				return
		_start_run()


func _report() -> void:
	var mx: float = 0.0
	var sum: float = 0.0
	for v in _phase_phys:
		mx = maxf(mx, v)
		sum += v
	var rmax: float = 0.0
	var rsum: float = 0.0
	for v in _phase_real:
		rmax = maxf(rmax, v)
		rsum += v
	var moved: float = Vector2(_player.global_position.x - _start_pos.x,
		_player.global_position.z - _start_pos.z).length()
	var names: Array = ["idle(control)", "push-into-wall", "push+strafe", "push→release", "jump-into-wall"]
	var fh: float = _wm.get_floor_height_at(_player.global_position)
	print("  MODE %-14s spot=%d  phys avg=%6.2f max=%6.2f | real avg=%6.2f max=%6.2f | pinned=%3d/%d | moved=%.2f m | end=%s wall=%s fdy=%.3f wn=%s"
		% [names[_mode], _spot, sum / float(_phase_phys.size()), mx,
			rsum / float(_phase_real.size()), rmax, _pinned_frames, PHASE, moved,
			_player.global_position.snapped(Vector3.ONE * 0.01), str(_player.is_on_wall()),
			_player.global_position.y - fh, str(_player.get_wall_normal().snapped(Vector3.ONE * 0.01))])
	_probe_overlap()


func _probe_overlap() -> void:
	var space: PhysicsDirectSpaceState3D = _player.get_world_3d().direct_space_state
	var cs: CollisionShape3D = _player.get_node("CollisionShape3D")   # можно не найти — тогда капсула
	var shape: Shape3D = null
	if cs != null and cs.shape != null:
		shape = cs.shape
	if shape == null:
		return
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = shape
	q.transform = _player.global_transform
	q.collide_with_bodies = true
	q.exclude = [_player.get_rid()]
	var rest: Dictionary = space.get_rest_info(q)
	if rest.is_empty():
		print("     rest: нет контакта")
	else:
		print("     rest: %s normal=%s point=%s"
			% [str(rest.get("collider")), str((rest.get("normal") as Vector3).snapped(Vector3.ONE * 0.001)),
				str((rest.get("point") as Vector3).snapped(Vector3.ONE * 0.001))])
	var hits: Array[Dictionary] = space.intersect_shape(q, 16)
	print("     overlap_shapes=%d" % hits.size())
	for h in hits:
		print("     overlap: %s" % str(h.get("collider")))
