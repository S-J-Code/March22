extends Node3D

func _ready() -> void:
	var atmosphere := AtmosphereController.new()
	add_child(atmosphere)
	atmosphere._build_local_mist()
	var world := WorldManager.new()
	var coord := Vector2i(-1, 0)
	var data := ChunkData.new(coord)
	world.active_chunks[coord] = true
	world.chunk_data_map[coord] = data
	data.floor_height.fill(0.25)
	data.set_floor_height(8, 8, -0.25)
	var center := Vector2(-8.0, 8.0)
	atmosphere._refresh_mist_terrain(world, center)
	var grid_middle := AtmosphereController.MIST_GRID_SIZE >> 1
	var basin := atmosphere._mist_image.get_pixel(grid_middle, grid_middle)
	var passed := is_equal_approx(basin.r, -0.25) and basin.g > 0.99
	data.set_floor_height(4, 8, -0.5)
	data.set_density(8, 4, 255)
	atmosphere._refresh_mist_terrain(world, center)
	var slope := atmosphere._mist_image.get_pixel(grid_middle, grid_middle)
	passed = passed and is_zero_approx(slope.g)
	world.active_chunks.clear()
	atmosphere._refresh_mist_terrain(world, center)
	var unloaded := atmosphere._mist_image.get_pixel(grid_middle, grid_middle)
	passed = passed and is_zero_approx(unloaded.r) and is_zero_approx(unloaded.g)
	passed = passed and world.chunk_data_map.size() == 1
	world.free()
	if DisplayServer.get_name() != "headless":
		var environment := WorldEnvironment.new()
		environment.environment = Environment.new()
		environment.environment.volumetric_fog_enabled = true
		add_child(environment)
		var camera := Camera3D.new()
		add_child(camera)
		camera.position = Vector3(0.0, 2.0, 6.0)
		camera.look_at(Vector3.ZERO)
		camera.make_current()
		atmosphere._local_mist.visible = true
		atmosphere._mist_material.set_shader_parameter("mist_density", 0.1)
		for frame in range(12):
			await RenderingServer.frame_post_draw
	print("Local mist terrain field: ", "OK" if passed else "FAIL")
	get_tree().quit(0 if passed else 1)
