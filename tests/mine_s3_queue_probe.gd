extends Node3D

const SEED: int = 424242
const POSITION_A := Vector3(16, 0, 16)
const POSITION_B := Vector3(32, 0, 16)

var _world: WorldManager
var _frame: int = -60
var _operations: int = 0
var _changed_chunks: int = 0


func _ready() -> void:
	_world = WorldManager.new()
	add_child(_world)
	_world.set_level_and_seed(1, SEED)
	_world.update_chunks_around([POSITION_A], true)
	var camera := Camera3D.new()
	add_child(camera)
	camera.position = POSITION_A + Vector3(0, 21, 16)
	camera.look_at(POSITION_A)
	camera.current = true
	var light := DirectionalLight3D.new()
	add_child(light)
	light.rotation_degrees = Vector3(-65, -25, 0)


func _process(_delta: float) -> void:
	_frame += 1
	if _frame < 0:
		return
	if _frame < 240 and _frame % 8 == 0:
		var focus: Vector3 = POSITION_A if (_frame / 8) % 2 == 0 else POSITION_B
		_world.update_chunks_around([focus])
		var offset: float = float((_frame / 8) % 11) - 5.0
		var pos := Vector3(16.0 + offset, 0, 16.0)
		var result: Dictionary = _world.apply_brush(pos, 2.4, -160.0, -1,
			true, true, true, -1.0, [], 1.0, SEED + _frame, false)
		_operations += 1
		_changed_chunks += (result["chunk_versions"] as Dictionary).size()
	if _frame == 310:
		var drained: bool = (
			_world._load_queue.is_empty()
			and _world._dirty_wall_set.is_empty()
			and _world._dirty_liquid_set.is_empty()
		)
		print("S3 probe: operations=%d changed_chunks=%d drained=%s" % [_operations, _changed_chunks, drained])
		get_tree().quit(0 if drained and _changed_chunks > 0 else 1)
