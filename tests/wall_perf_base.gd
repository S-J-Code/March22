extends SceneTree
# Замер стоимости физики: мир без игрока / игрок в воздухе / на полу / у стены.
# godot --headless --path <proj> --script res://tests/wall_perf_base.gd

const SEED: int = 424242
const N: int = 60

var _stage: int = 0
var _wm: WorldManager = null
var _player: PlayerController = null
var _inv: InventoryComponent = null
var _stats: PlayerStatsComponent = null
var _surv: SuitSurvivalComponent = null
var _tick: int = 0
var _acc: float = 0.0
var _max: float = 0.0
var _label: String = ""
var _case: int = 0
var _last_usec: int = 0
var _spot: Vector3 = Vector3(13.5, 1.2, 11.5)


func _initialize() -> void:
	print("── physics cost ──")


func _physics_process(_d: float) -> bool:
	match _stage:
		0:
			_build_world()
			_stage = 1
			_start("A: только мир, без игрока", false)
			return false
		1:
			return _measure()
	return false


func _build_world() -> void:
	_wm = WorldManager.new()
	root.add_child(_wm)
	_wm.set_level_and_seed(1, SEED)
	_wm.update_chunks_around([Vector3(8, 0, 8)], true)
	print("chunks=", _wm.active_chunks.size())


func _make_player() -> void:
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


func _start(label: String, make_player: bool) -> void:
	if make_player and _player == null:
		_make_player()
	_label = label
	_last_usec = Time.get_ticks_usec()
	_tick = 0
	_acc = 0.0
	_max = 0.0


func _measure() -> bool:
	var now: int = Time.get_ticks_usec()
	var real_ms: float = float(now - _last_usec) / 1000.0
	_last_usec = now
	_tick += 1
	if _tick <= 10:
		return false
	var ms: float = Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0
	if _case == 0:
		print("    t%3d phys=%7.2f proc=%7.2f real=%7.2f fps=%d"
			% [_tick, ms, Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0,
				real_ms, Engine.get_frames_per_second()])
	_acc += ms
	_max = maxf(_max, ms)
	if _tick < 10 + N:
		return false
	print("  %-34s avg=%6.2f ms  max=%7.2f ms" % [_label, _acc / float(N), _max])
	_case += 1
	match _case:
		1:
			# игрок висит высоко в воздухе — контактов нет
			_start("B: игрок в воздухе (без контактов)", true)
			_player.global_position = Vector3(8.0, 40.0, 8.0)
			_player.set_physics_process(false)
		2:
			# игрок стоит на полу, без ввода
			_start("C: игрок стоит на полу (idle)", false)
			_player.set_physics_process(true)
			_player.global_position = _spot
			_player.velocity = Vector3.ZERO
		3:
			# игрок упирается в стену
			_start("D: игрок упирается в стену", false)
			_player.global_position = _spot
			_player.velocity = Vector3.ZERO
			_player._camera_pivot.rotation = Vector3.ZERO
			Input.action_press("move_forward")
		4:
			Input.action_release("move_forward")
			print("DONE")
			quit(0)
			return true
	return false
