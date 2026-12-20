extends Node3D

func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	if DisplayServer.get_name() == "headless" or args.is_empty():
		push_error("Run in Forward+ at 720x405 with an output file prefix after --.")
		get_tree().quit(1)
		return
	var dark := StandardMaterial3D.new()
	dark.albedo_color = Color(0.12, 0.114, 0.11)
	dark.roughness = 0.95
	_add_box(Vector3(0, -0.16, -3), Vector3(18, 0.3, 20), dark)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.015, 0.015, 0.018)
	env.environment.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.055, 0.062, 0.082)
	env.environment.ambient_light_energy = 0.62
	add_child(env)
	var player := preload("res://scenes/player.tscn").instantiate() as PlayerController
	player.process_mode = Node.PROCESS_MODE_DISABLED
	add_child(player)
	var camera := player.get_camera()
	camera.global_position = Vector3(1.1, 2.9, 4.1)
	camera.look_at(Vector3(0, 0.65, -2.6))
	camera.fov = 42.0
	camera.make_current()
	RenderingServer.global_shader_parameter_set("fog_params", Vector4(-32, -32, 64, 26))
	var visibility := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	visibility.fill(Color.WHITE)
	RenderingServer.global_shader_parameter_set("fog_tex", ImageTexture.create_from_image(visibility))
	var water := _build_water()
	var glow := OmniLight3D.new()
	glow.position = Vector3(3.2, 0.85, -2.7)
	glow.light_color = Color(1.0, 0.33, 0.08)
	glow.light_energy = 1.8
	glow.omni_range = 6.0
	add_child(glow)
	var dark_patch := 0.0
	for enabled in [false, true]:
		for lamp in ["Flashlight", "FlashlightSpill"]:
			(player.get_node("Visuals/" + lamp) as Light3D).visible = enabled
		for frame in range(8):
			await RenderingServer.frame_post_draw
		var filename := args[0] + ("_on.png" if enabled else "_off.png")
		var frame_image := get_viewport().get_texture().get_image()
		if frame_image.save_png(filename) != OK:
			get_tree().quit(1)
			return
		print(filename)
		# Sample the beam ahead of the helmet, clear of the orange reflection.
		var patch := frame_image.get_region(Rect2(305, 220, 86, 38))
		patch.resize(1, 1, Image.INTERPOLATE_LANCZOS)
		var brightness := patch.get_pixel(0, 0).get_luminance()
		print("Beam patch luminance (sRGB), lamp ", enabled, " = ", brightness)
		if not enabled:
			dark_patch = brightness
		elif brightness < dark_patch + 0.12:
			push_error("Weak flashlight response on water")
			get_tree().quit(1)
			return
	player.position.y = player._get_half_height()
	camera.global_position = Vector3(2.5, 2.9, 4.0)
	camera.look_at(Vector3(-0.5, 0.55, -0.7))
	glow.position = Vector3(-1.9, 1.3, 0.2)
	var rock := _build_bank(water.position)
	var world := preload("res://tests/jump_water_test_world.gd").new()
	add_child(world)
	world.liquid_material = water.material_override as ShaderMaterial
	for i in range(5, -1, -1):
		world.record_water_wake(Vector3(-0.36 * i, 0, 0.14 * i), Vector2(2.5, -1.0))
		world._update_water_impacts(0.15 if i > 0 else 0.04)
	for state: String in ["moving", "still"]:
		if state == "still":
			world._update_water_impacts(0.9)
		var points: PackedVector4Array = world.liquid_material.get_shader_parameter("wake_points")
		if points.size() != 6 or (points.count(Vector4.ZERO) == 6) != (state == "still"):
			push_error("Unexpected wake state " + state)
			get_tree().quit(1)
			return
		for frame in range(4):
			await RenderingServer.frame_post_draw
		var filename := args[0] + "_" + state + ".png"
		if get_viewport().get_texture().get_image().save_png(filename) != OK:
			get_tree().quit(1)
			return
		print(filename)
	camera.global_position = Vector3(1.65, 1.6, 0.25)
	camera.look_at(Vector3(0, 0.88, -3.5))
	var atmosphere := AtmosphereController.new()
	atmosphere._current_level = 1
	atmosphere._wall_lamp = player.get_node("Visuals/Flashlight") as SpotLight3D
	var samples: Dictionary[String, Image] = {}
	for state: String in ["baseline", "caustics", "later", "lamp_off", "off_baseline"]:
		rock.set_shader_parameter("caustic_strength", 0.0 if state.ends_with("baseline") else 1.0)
		for lamp in ["Flashlight", "FlashlightSpill"]:
			(player.get_node("Visuals/" + lamp) as Light3D).visible = state not in ["lamp_off", "off_baseline"]
		atmosphere._update_wall_lamp()
		for frame in range(28 if state == "later" else 4):
			await RenderingServer.frame_post_draw
		var filename := args[0] + "_" + state + ".png"
		var capture := get_viewport().get_texture().get_image()
		# Stay above the animated surface in the 720x405 reference view.
		samples[state] = capture.get_region(Rect2(285, 175, 240, 76))
		if capture.save_png(filename) != OK:
			push_error("Cannot save " + filename)
			get_tree().quit(1)
			atmosphere.free()
			return
		print(filename)
	atmosphere.free()
	var lit := _changed_pixels(samples["baseline"], samples["caustics"])
	var moving := _changed_pixels(samples["caustics"], samples["later"])
	var unlit := _changed_pixels(samples["off_baseline"], samples["lamp_off"])
	print("Caustic pixels lit / moving / unlit: ", lit, " / ", moving, " / ", unlit)
	if lit < 250 or moving < 250 or unlit > 20:
		push_error("Unexpected caustic response")
		get_tree().quit(1)
		return
	get_tree().quit()


func _changed_pixels(first: Image, second: Image) -> int:
	var count := 0
	for y in first.get_height():
		for x in first.get_width():
			if absf(first.get_pixel(x, y).b - second.get_pixel(x, y).b) > 0.04:
				count += 1
	return count


func _build_bank(origin: Vector3) -> ShaderMaterial:
	var data := ChunkData.new(Vector2i.ZERO)
	for z in range(ChunkData.GRID_SIZE):
		for x in range(ChunkData.GRID_SIZE):
			if z <= 8:
				data.set_density(x, z, 255)
				data.set_material(x, z, ChunkData.MaterialType.ROCK)
			data.set_liquid(x, z, ChunkData.LiquidType.WATER, 112)
	var bank := MeshInstance3D.new()
	bank.mesh = ChunkMesher.build_chunk(data, FastNoiseLite.new()).mesh
	var rock := ShaderMaterial.new()
	rock.shader = preload("res://shaders/cave_wall.gdshader")
	rock.set_shader_parameter("wall_liquid", ImageTexture.create_from_image(ChunkNode._wall_liquid_image(data)))
	bank.material_override = rock
	bank.position = origin
	add_child(bank)
	return rock


func _add_box(position_: Vector3, size_: Vector3, material: Material) -> MeshInstance3D:
	var instance := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size_
	instance.mesh = box
	instance.material_override = material
	instance.position = position_
	add_child(instance)
	return instance


func _build_water() -> MeshInstance3D:
	var data := ChunkData.new(Vector2i.ZERO)
	for z in range(ChunkData.GRID_SIZE):
		for x in range(ChunkData.GRID_SIZE):
			data.set_liquid(x, z, ChunkData.LiquidType.WATER, 112)
	var instance := MeshInstance3D.new()
	instance.mesh = ChunkMesher.build_liquid_mesh(data)
	var material := ShaderMaterial.new()
	material.shader = preload("res://shaders/liquid.gdshader")
	instance.material_override = material
	instance.position = Vector3(-8.0, 0.0, -12.0)
	add_child(instance)
	return instance
