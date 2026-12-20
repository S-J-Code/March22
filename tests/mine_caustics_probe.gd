extends Node
## Forward+ 800x450, --fixed-fps 60 -- <output file prefix>.
## Real mine geometry, lighting, water simulation and fog. Lock only player input and camera.

var game: Node
var world: WorldManager


func _ready() -> void:
	if DisplayServer.get_name() == "headless" or OS.get_cmdline_user_args().is_empty():
		push_error("Run in Forward+ with an output prefix")
		get_tree().quit(1)
		return
	game = load("res://scenes/main.tscn").instantiate()
	add_child(game)
	for frame in 10:
		await get_tree().process_frame
	game.save_manager.write_enabled = false
	game.save_manager.create_new_game("__mine_caustics_probe", 424242)
	game._session_active = true
	game.save_menu.visible = false
	game._enter_level_session(3, false)
	for frame in 1800:
		await get_tree().process_frame
		if not game._is_transitioning and game.world_manager != null:
			break
	if game._is_transitioning or game.world_manager == null:
		push_error("Mine failed to load")
		get_tree().quit(1)
		return
	world = game.world_manager
	for frame in 40:
		await get_tree().process_frame
	var player := game.player as PlayerController
	player.set_physics_process(false)
	player.set_process(false)
	for canvas in game.find_children("*", "CanvasLayer", true, false):
		(canvas as CanvasLayer).hide()
	for p: Vector2i in [Vector2i(0, 11), Vector2i(-16, 9), Vector2i(3, 11)]:
		if not await _capture(player, p, -1.4 if p.x == 3 else 1.4):
			push_error("Mine caustics check failed at " + str(p))
			get_tree().quit(1)
			return
	print("PASS: mine caustics")
	get_tree().quit()


func _capture(player: PlayerController, p: Vector2i, side: float) -> bool:
	var target := Vector3(p.x, 0, p.y - 0.5)
	target.y = world.get_floor_height_at(target) + 0.64
	var pos := target + Vector3(side, 0, 3.25)
	pos.y = world.get_floor_height_at(pos) + player._get_half_height()
	player.global_position = pos
	RenderingServer.global_shader_parameter_set("player_world_pos", pos)
	player.reset_physics_interpolation()
	var cam := player.get_camera()
	cam.global_position = target + Vector3(-0.25, 1.05, 3.1)
	cam.look_at(target)
	cam.fov = 49
	cam.make_current()
	cam.reset_physics_interpolation()
	for lamp in ["Flashlight", "FlashlightSpill"]:
		var spot := player.get_node("Visuals/" + lamp) as SpotLight3D
		spot.show()
		spot.look_at(target - Vector3.UP * 0.45)
	for frame in 36:
		await RenderingServer.frame_post_draw
	if not game.atmosphere._wall_lamp_active or world._get_cached_liquid(p.x, p.y).x != ChunkData.LiquidType.WATER:
		return false
	var changed := await _compare(p.x, "")
	if changed.x + changed.y <= 80 or (p.x == 0 and mini(changed.x, changed.y) <= 80):
		return false
	if p.x == 3:
		# Pan across the rock nose. Keep the spill and the rest of the mine lit.
		for frame in range(1, 19):
			for lamp in ["Flashlight", "FlashlightSpill"]:
				var spot := player.get_node("Visuals/" + lamp) as SpotLight3D
				spot.look_at(target + Vector3(frame * 0.44, -0.45, frame * 0.17))
			await RenderingServer.frame_post_draw
		var away := await _compare(p.x, "_away")
		return away.x >= 0 and away.x + away.y < 60
	return true


func _compare(x_coord: int, suffix: String) -> Vector2i:
	var pair: Array[Image] = []
	for enabled in [true, false]:
		for node: ChunkNode in world.active_chunks.values():
			var mat := node.mesh_instance.material_override as ShaderMaterial
			if mat:
				mat.set_shader_parameter("caustic_strength", float(enabled))
		await RenderingServer.frame_post_draw
		var filename := OS.get_cmdline_user_args()[0] + "_%s%s_%s.png" % [x_coord, suffix, enabled]
		var image := get_viewport().get_texture().get_image()
		if image.save_png(filename) != OK:
			return Vector2i(-1, -1)
		pair.append(image)
	var changed := Vector2i.ZERO
	# Camera targets the seam at the center. Captures use physical pixels.
	var center := pair[0].get_width() * 0.5
	for y in range(148, 257):
		for x in range(175, 625):
			if pair[0].get_pixel(x, y).b - pair[1].get_pixel(x, y).b > 0.025:
				changed[int(x >= center)] += 1
	print("PROBE CHECK ", x_coord, suffix, " changed left/right ", changed)
	return changed
