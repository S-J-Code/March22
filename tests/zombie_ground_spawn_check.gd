extends Node


func _ready() -> void:
	var world := WorldManager.new()
	add_child(world)
	world.set_level_and_seed(1, 12345)
	var coord := Vector2i(4, 4)
	var origin := Vector3(68.0, 0.0, 68.0)
	var initial_chunks: int = world.chunk_data_map.size()
	assert(world.find_active_ground_spawn(origin, 0.38) == null)
	assert(world.chunk_data_map.size() == initial_chunks)
	var zombie := world.spawn_enemy_at(origin, "ground_check", "player_zombie") as PlayerZombie
	assert(zombie != null and zombie.is_waiting_for_ground())
	world._chunk_enemies[coord] = []
	world._load_chunk(coord)
	zombie._physics_process(0.01)
	assert(not zombie.is_waiting_for_ground())
	var floor_y: float = world.get_floor_height_at(zombie.global_position)
	assert(is_equal_approx(zombie.global_position.y, floor_y + zombie.spawn_height))
	world._unload_chunk(coord)
	zombie._physics_process(0.01)
	assert(zombie.is_waiting_for_ground())
	world._chunk_enemies[coord] = []
	world._load_chunk(coord)
	zombie._physics_process(0.5)
	assert(not zombie.is_waiting_for_ground())
	print("Zombie ground spawn check passed")
	get_tree().quit()
