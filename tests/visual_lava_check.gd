extends Node
## Проверка генерации лавы и настроек материала пара без визуального рендера.

const Terrain = preload("res://scripts/world/terrain_generator.gd")

var failures: int = 0


func _ready() -> void:
	call_deferred("_run")


func _expect(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		printerr("FAIL: ", message)


func _run() -> void:
	var global_config: Dictionary = {}
	var db: Variant = get_tree().root.get_node_or_null("GameDB")
	if db != null:
		global_config = db.get_world_global()
	var level_one: BiomeConfig = BiomeConfig.for_level(1)
	_expect(db != null, "GameDB is available")
	if db != null:
		var configured: Dictionary = db.get_level_def(1)
		_expect(is_equal_approx(level_one.lava_threshold, float(configured.get("lava_threshold", 0.35))), "level 1 uses configured lava threshold")
	var lava_counts: Array[int] = []
	for level in [1, 2, 3]:
		var biome: BiomeConfig = level_one if level == 1 else BiomeConfig.for_level(level)
		var generator := Terrain.new(level, 424242, biome, global_config)
		var count: int = 0
		for cz in range(-3, 4):
			for cx in range(-3, 4):
				var chunk: ChunkData = generator.generate(Vector2i(cx, cz), global_config)
				for z in range(ChunkData.GRID_SIZE):
					for x in range(ChunkData.GRID_SIZE):
						if chunk.get_liquid_type(x, z) == ChunkData.LiquidType.LAVA:
							count += 1
							var pos := Vector2(cx * ChunkData.CHUNK_SIZE + x, cz * ChunkData.CHUNK_SIZE + z)
							_expect(pos.length() >= float(global_config.get("lift_safe_radius", 5.8)), "lava outside lift safety radius")
		lava_counts.append(count)
	_expect(lava_counts[0] == 0 if level_one.lava_threshold >= 1.0 else lava_counts[0] > 0, "level 1 follows configured lava threshold")
	_expect(lava_counts[2] > 0, "level 3 contains lava")
	_expect(lava_counts[1] == 0, "level 2 has no generated lava")
	_check_liquid_boundary()
	ChunkNode._ensure_steam_resources()
	var material := ChunkNode._steam_mesh.material as ShaderMaterial
	_expect(material != null and material.shader == preload("res://shaders/mine_steam.gdshader"), "steam uses fog shader")
	if material != null:
		_expect(material.get_shader_parameter("puff") is Texture2D, "steam has puff texture")
	var chunk_node := ChunkNode.new()
	add_child(chunk_node)
	var pool := ChunkData.new(Vector2i.ZERO)
	pool.set_liquid(8, 8, ChunkData.LiquidType.LAVA, 255)
	chunk_node._build_lava_steam(pool)
	var vent := chunk_node._lava_steam[0]
	_expect(vent.is_in_group("mine_steam") and not vent.visible, "vent starts hidden")
	vent.visible = true
	vent.emitting = true
	chunk_node._build_lava_steam(pool)
	_expect(vent.emitting, "liquid refresh preserves active steam")
	var camera := Camera3D.new()
	add_child(camera)
	camera.position = vent.global_position + Vector3(0, 1, 4)
	await get_tree().process_frame
	await get_tree().process_frame
	if DisplayServer.get_name() != "headless":
		await _check_rendered_steam(vent, camera)
	chunk_node._build_lava_steam(ChunkData.new(Vector2i.ZERO))
	_expect(not vent.is_in_group("mine_steam") and not vent.emitting and not vent.visible, "dry pool releases vent")
	chunk_node._build_lava_steam(pool)
	_expect(vent.is_in_group("mine_steam") and not vent.visible, "reused vent awaits culling")
	print("visual_lava_check: lava cells=", lava_counts, " failures=", failures)
	get_tree().quit(1 if failures > 0 else 0)


func _check_liquid_boundary() -> void:
	var chunk := ChunkData.new(Vector2i.ZERO)
	var lava_node := Vector3(8, 0, 8)
	var water_node := Vector3(9, 0, 8)
	chunk.set_liquid(8, 8, ChunkData.LiquidType.LAVA, 128)
	chunk.set_liquid(9, 8, ChunkData.LiquidType.WATER, 255)
	var arrays: Array = ChunkMesher.calculate_liquid_mesh(chunk, 1.25)
	_expect(not arrays.is_empty(), "water and lava produce mesh geometry")
	if arrays.is_empty():
		return
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var colors: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
	var lava_vertices: int = 0
	var water_vertices: int = 0
	for i in range(vertices.size()):
		var xz := Vector3(vertices[i].x, 0, vertices[i].z)
		if colors[i].r > 0.5:
			lava_vertices += 1
			if xz == water_node:
				_expect(is_zero_approx(colors[i].g), "water depth does not extend the lava surface")
		else:
			water_vertices += 1
			if xz == lava_node:
				_expect(is_zero_approx(colors[i].g), "lava depth does not extend the water surface")
	_expect(lava_vertices > 0 and water_vertices > 0, "both materials survive at the boundary")


# Compare identical frozen particles against a black background with only G, then only R.
func _check_rendered_steam(vent: GPUParticles3D, camera: Camera3D) -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color.BLACK
	camera.environment = env
	vent.speed_scale = 0.0
	vent.layers = 2
	camera.cull_mask = 2
	var img := Image.create(64, 64, false, Image.FORMAT_RG8)
	img.fill(Color(0, 1, 0))
	var fog := ImageTexture.create_from_image(img)
	RenderingServer.global_shader_parameter_set("player_world_pos", vent.global_position)
	RenderingServer.global_shader_parameter_set("fog_params", Vector4(-16, -16, 64, 26))
	RenderingServer.global_shader_parameter_set("fog_tex", fog)
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var hidden := get_viewport().get_texture().get_image()
	img.fill(Color(1, 0, 0))
	fog.update(img)
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var shown := get_viewport().get_texture().get_image()
	hidden.resize(128, 72, Image.INTERPOLATE_BILINEAR)
	shown.resize(128, 72, Image.INTERPOLATE_BILINEAR)
	var dark_peak := 0.0
	var lit_peak := 0.0
	for y in range(72):
		for x in range(128):
			dark_peak = maxf(dark_peak, hidden.get_pixel(x, y).r)
			lit_peak = maxf(lit_peak, shown.get_pixel(x, y).r)
	print("Steam red channel peaks: ", dark_peak, " / ", lit_peak)
	_expect(dark_peak < 0.01 and lit_peak > dark_peak + 0.01, "steam needs direct LOS even with flare light")
