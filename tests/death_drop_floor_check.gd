extends Node


func _ready() -> void:
	var world := WorldManager.new()
	add_child(world)
	world.set_level_and_seed(1, 12345)
	var coord := Vector2i(4, 4)
	var pos := Vector3(68.0, -30.0, 68.0)
	world.spawn_pickup(GameDB.make_item_data("ration"), 1, pos, Vector3.ZERO)
	var pickup: WorldPickup
	for node in get_tree().get_nodes_in_group("world_pickups"):
		if node is WorldPickup and (node as WorldPickup).ground_world == world:
			pickup = node as WorldPickup
	assert(pickup != null and pickup.freeze)
	world._chunk_enemies[coord] = []
	world._load_chunk(coord)
	await get_tree().create_timer(0.5).timeout
	var floor_y: float = world.get_floor_height_at(pickup.global_position)
	assert(not pickup.freeze and pickup.global_position.y >= floor_y + 0.1)
	world._unload_chunk(coord)
	await get_tree().create_timer(0.2).timeout
	assert(pickup.freeze)
	var frozen_y: float = pickup.global_position.y
	await get_tree().create_timer(0.2).timeout
	assert(is_equal_approx(pickup.global_position.y, frozen_y))
	world._chunk_enemies[coord] = []
	world._load_chunk(coord)
	await get_tree().create_timer(0.3).timeout
	assert(not pickup.freeze)
	print("Death drop floor check passed")
	get_tree().quit()
