extends Node3D

const TestWorld = preload("res://tests/jump_water_test_world.gd")
var failures: int = 0

func _check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error(message)

func _ready() -> void:
	var floor_body := StaticBody3D.new()
	floor_body.collision_layer = 2
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(100.0, 1.0, 100.0)
	shape.shape = box
	shape.position.y = -0.5
	floor_body.add_child(shape)
	add_child(floor_body)
	var world := TestWorld.new()
	add_child(world)
	var player := load("res://scenes/player.tscn").instantiate() as PlayerController
	add_child(player)
	player.world_manager = world
	player.position = Vector3(0.0, 1.0, 0.0)
	Input.action_press("move_forward")
	Input.action_press("move_sprint")
	for depth in [0.0, 0.1, 0.8]:
		world.test_level = depth
		while not player.is_on_floor():
			await get_tree().physics_frame
		await get_tree().physics_frame
		Input.action_press("move_jump")
		await get_tree().physics_frame
		await get_tree().physics_frame
		Input.action_release("move_jump")
		_check(player._jump_water_active, "Прыжок начался")
		world.test_level = 0.8 if depth < 0.12 else 0.0
		await get_tree().physics_frame
		await get_tree().physics_frame
		_check(player._liquid_type == (ChunkData.LiquidType.WATER if depth > 0.12 else ChunkData.LiquidType.NONE), "Учитывается глубина воды при прыжке")
		_check(player.survival.sprint_intent == (depth < 0.12), "Спринт учитывает условия при прыжке")
		while not player.is_on_floor():
			await get_tree().physics_frame
		await get_tree().physics_frame
		await get_tree().physics_frame
		_check(player._liquid_type == (ChunkData.LiquidType.WATER if world.test_level > 0.12 else ChunkData.LiquidType.NONE), "После приземления учитывается текущая глубина")
	Input.action_release("move_forward")
	Input.action_release("move_sprint")
	print("Jump water check: ", "PASS" if failures == 0 else "FAIL")
	get_tree().quit(1 if failures else 0)
