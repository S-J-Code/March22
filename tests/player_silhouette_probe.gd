extends Node3D

func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	if DisplayServer.get_name() == "headless" or args.is_empty():
		push_error("Run in Forward+ with an existing output directory after --.")
		get_tree().quit(1)
		return
	var dark := StandardMaterial3D.new()
	dark.albedo_color = Color(0.12, 0.114, 0.11)
	dark.roughness = 0.95
	_add_box(Vector3(0.0, -0.16, 3.3), Vector3(18.0, 0.3, 9.0), dark)
	var wall := _add_box(Vector3(0.0, 1.0, -2.6), Vector3(20.0, 3.0, 1.0), dark)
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
	var rig := player._model_rig as PlayerModelRigGLB
	if rig == null or rig._local_suit_fill == null:
		push_error("The local GLB and suit light are required.")
		get_tree().quit(1)
		return
	for light_name in ["Flashlight", "FlashlightSpill"]:
		(player.get_node("Visuals/" + light_name) as Light3D).hide()
	var camera := player.get_camera()
	camera.position = Vector3(-2.0, 3.8, 4.8)
	camera.look_at(Vector3(0.0, 0.85, 0.0))
	camera.make_current()
	var visibility := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	visibility.fill(Color.WHITE)
	RenderingServer.global_shader_parameter_set("fog_tex", ImageTexture.create_from_image(visibility))
	RenderingServer.global_shader_parameter_set("fog_params", Vector4(-32.0, -32.0, 64.0, 26.0))
	var lava := _build_lava()
	lava.hide()
	var glow := OmniLight3D.new()
	glow.position = Vector3(0.5, 0.55, -2.7)
	glow.light_color = Color(1.0, 0.33, 0.08)
	glow.light_energy = 1.8
	glow.omni_range = 6.0
	add_child(glow)
	glow.hide()
	var error := await _capture_pair(args[0], "wall", rig)
	wall.hide()
	lava.show()
	glow.show()
	error = maxi(error, await _capture_pair(args[0], "lava", rig))
	get_tree().quit(0 if error == OK else 1)


func _capture_pair(folder: String, backdrop: String, rig: PlayerModelRigGLB) -> Error:
	for enabled in [false, true]:
		rig.set_local_suit_fill_enabled(enabled)
		for frame in range(8):
			await RenderingServer.frame_post_draw
		var filename := folder.path_join(backdrop + ("_on.png" if enabled else "_off.png"))
		var error := get_viewport().get_texture().get_image().save_png(filename)
		if error != OK:
			push_error("Capture could not be written: " + filename)
			return error
		print(filename)
	return OK


func _add_box(position_: Vector3, size_: Vector3, material: Material) -> MeshInstance3D:
	var instance := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size_
	instance.mesh = box
	instance.material_override = material
	instance.position = position_
	add_child(instance)
	return instance


func _build_lava() -> MeshInstance3D:
	var data := ChunkData.new(Vector2i.ZERO)
	for z in range(ChunkData.GRID_SIZE):
		for x in range(ChunkData.GRID_SIZE):
			data.set_liquid(x, z, ChunkData.LiquidType.LAVA, 64)
	var instance := MeshInstance3D.new()
	instance.mesh = ChunkMesher.build_liquid_mesh(data)
	var material := ShaderMaterial.new()
	material.shader = preload("res://shaders/liquid.gdshader")
	instance.material_override = material
	instance.position = Vector3(-8.0, -0.36, -17.2)
	add_child(instance)
	return instance
