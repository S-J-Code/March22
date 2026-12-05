extends SceneTree
# Проверка компромисса к fix'а залипания: при floor_stop_on_slope=false тело
# должно СТОЯТЬ на склоне без ввода. Ищем самые крутые точки пола и меряем
# сползание за 180 кадров покоя для обоих режимов.
# godot --headless --path <proj> --script res://tests/floor_slope_slide_check.gd

const SEED: int = 424242
const IDLE: int = 180
const TOP_N: int = 8

var _stage: int = 0
var _wm: WorldManager = null
var _player: PlayerController = null
var _inv: InventoryComponent = null
var _stats: PlayerStatsComponent = null
var _surv: SuitSurvivalComponent = null

var _spots: Array = []          # [{pos, slope_deg}]
var _modes: Array = [true, false]   # floor_stop_on_slope
var _mi: int = 0
var _si: int = 0
var _tick: int = 0
var _start_xz: Vector2 = Vector2.ZERO


func _initialize() -> void:
	print("── floor_slope_slide_check ──")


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
			print("spots=%d steepest=%s" % [_spots.size(),
				"—" if _spots.is_empty() else "%.1f°" % float(_spots[0]["deg"])])
			_apply_mode()
			_begin()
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


func _collect_spots() -> void:
	var cands: Array = []
	for key_v in _wm.chunk_data_map.keys():
		var coord: Vector2i = key_v
		var data: ChunkData = _wm.chunk_data_map[coord] as ChunkData
		if data == null:
			continue
		for cz in range(1, ChunkData.CHUNK_SIZE - 1):
			for cx in range(1, ChunkData.CHUNK_SIZE - 1):
				# только открытая ячейка (не внутри породы)
				if data.get_density(cx, cz) >= ChunkData.ISO_LEVEL \
						or data.get_density(cx + 1, cz) >= ChunkData.ISO_LEVEL \
						or data.get_density(cx, cz + 1) >= ChunkData.ISO_LEVEL \
						or data.get_density(cx + 1, cz + 1) >= ChunkData.ISO_LEVEL:
					continue
				var h_l: float = data.get_floor_height(cx - 1, cz)
				var h_r: float = data.get_floor_height(cx + 1, cz)
				var h_d: float = data.get_floor_height(cx, cz - 1)
				var h_u: float = data.get_floor_height(cx, cz + 1)
				var gx: float = (h_r - h_l) * 0.5
				var gz: float = (h_u - h_d) * 0.5
				var deg: float = rad_to_deg(atan(sqrt(gx * gx + gz * gz)))
				var wx: float = coord.x * ChunkData.CHUNK_SIZE + cx + 0.5
				var wz: float = coord.y * ChunkData.CHUNK_SIZE + cz + 0.5
				cands.append({"deg": deg, "pos": Vector3(wx, 0.0, wz)})
	cands.sort_custom(func(a, b): return float(a["deg"]) > float(b["deg"]))
	var n: int = mini(TOP_N, cands.size())
	for i in range(n):
		_spots.append(cands[i])


func _apply_mode() -> void:
	_player.floor_stop_on_slope = _modes[_mi]
	_player.floor_constant_speed = false
	_player.max_slides = 12
	_player.safe_margin = 0.001
	_player.wall_min_slide_angle = deg_to_rad(15.0)


func _begin() -> void:
	var s: Vector3 = _spots[_si]["pos"] as Vector3
	var fy: float = _wm.get_floor_height_at(Vector3(s.x, 0.0, s.z))
	_player.global_position = Vector3(s.x, fy + 1.2, s.z)
	_player.velocity = Vector3.ZERO
	_player._camera_pivot.rotation = Vector3.ZERO
	_tick = 0
	_start_xz = Vector2(_player.global_position.x, _player.global_position.z)
	for a in ["move_forward", "move_back", "move_right", "move_left", "move_jump"]:
		Input.action_release(a)


func _run() -> void:
	_tick += 1
	if _tick < IDLE:
		return
	var drift: float = Vector2(_player.global_position.x - _start_xz.x,
		_player.global_position.z - _start_xz.y).length()
	print("  mode=stop_on_slope:%-5s spot%d slope=%.1f° drift=%.3f m  floor=%s" % [
		str(_modes[_mi]), _si, float(_spots[_si]["deg"]), drift,
		str(_player.is_on_floor())])
	_si += 1
	if _si < _spots.size():
		_begin()
		return
	_si = 0
	_mi += 1
	if _mi >= _modes.size():
		print("DONE")
		quit(0)
		_stage = 3
		return
	_apply_mode()
	_begin()
