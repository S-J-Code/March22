extends Node3D

func _ready() -> void:
	var chunk := ChunkNode.new()
	var floor_body := StaticBody3D.new()
	chunk.add_child(floor_body)
	var other := StaticBody3D.new()
	var enemy := EnemyBase.new()
	var world := WorldManager.new()
	var terrain := ChunkData.new(Vector2i.ZERO)
	world.chunk_data_map[Vector2i.ZERO] = terrain
	terrain.set_density(4, 3, 255)
	terrain.set_material(4, 3, ChunkData.MaterialType.ORE_KORIT)
	terrain.set_density(4, 7, 255)
	terrain.set_material(4, 7, ChunkData.MaterialType.ORE_LUMIT)
	var passed := LaserBolt._impact_surface(chunk, world, Vector3(3.4, 0.0, 3.0), Vector3.LEFT) == LaserBolt.ImpactSurface.METAL
	passed = passed and LaserBolt._impact_surface(chunk, world, Vector3(3.4, 0.0, 7.0), Vector3.LEFT) == LaserBolt.ImpactSurface.STONE
	passed = passed and LaserBolt._impact_surface(floor_body, world, Vector3(4.0, 0.0, 3.0), Vector3.UP) == LaserBolt.ImpactSurface.STONE
	passed = passed and LaserBolt._impact_surface(other, world, Vector3.ZERO, Vector3.UP) == LaserBolt.ImpactSurface.GENERIC
	passed = passed and LaserBolt._impact_surface(enemy, world, Vector3.ZERO, Vector3.UP) == LaserBolt.ImpactSurface.ORGANIC
	other.set_meta(&"laser_impact_metal", true)
	passed = passed and LaserBolt._impact_surface(other, world, Vector3.ZERO, Vector3.UP) == LaserBolt.ImpactSurface.METAL
	passed = passed and world.chunk_data_map.size() == 1
	world.free()
	enemy.free()
	chunk.free()
	other.free()
	var bolt := LaserBolt.new()
	add_child(bolt)
	if DisplayServer.get_name() == "headless":
		bolt._on_hit(Vector3.ZERO, Vector3.UP, null)
		passed = passed and not bolt._alive and bolt.get_child_count() == 0 and get_child_count() == 1
	else:
		var camera := Camera3D.new()
		add_child(camera)
		camera.position = Vector3(0.0, 2.0, 4.0)
		camera.look_at(Vector3.ZERO)
		camera.make_current()
		LaserBolt.warmup(self, camera)
		var warmup := get_node_or_null("LaserVisualWarmup")
		LaserBolt.warmup(self, camera)
		passed = passed and warmup != null and warmup.get_child_count() == 3
		passed = passed and get_node_or_null("LaserVisualWarmup2") == null
		var full_visibility := Image.create(32, 32, false, Image.FORMAT_RGBA8)
		full_visibility.fill(Color.WHITE)
		RenderingServer.global_shader_parameter_set("fog_tex", ImageTexture.create_from_image(full_visibility))
		RenderingServer.global_shader_parameter_set("fog_params", Vector4(-16.0, -16.0, 32.0, 26.0))
		var first_effect := get_child_count()
		LaserBolt.spawn_impact(self, Vector3.LEFT, Vector3.UP, LaserBolt.ImpactSurface.STONE)
		LaserBolt.spawn_impact(self, Vector3.ZERO, Vector3.UP, LaserBolt.ImpactSurface.METAL, Vector3(1.0, -1.0, 0.0))
		LaserBolt.spawn_impact(self, Vector3.RIGHT, Vector3.UP, LaserBolt.ImpactSurface.ORGANIC)
		var stone := get_child(first_effect).get_child(0) as GPUParticles3D
		var metal := get_child(first_effect + 1).get_child(0) as GPUParticles3D
		var organic := get_child(first_effect + 2)
		passed = passed and stone.draw_pass_1 == LaserBolt._get_stone_chip_mesh()
		passed = passed and metal.draw_pass_1 == LaserBolt._get_metal_spark_mesh()
		var spark_motion := metal.process_material as ParticleProcessMaterial
		passed = passed and spark_motion.direction.x > 0.0 and spark_motion.direction.y > 0.0
		passed = passed and organic.get_child_count() == 2 and organic.get_child(0) is MeshInstance3D
		var before_flash := get_child_count()
		LaserBolt.spawn_muzzle_flash(self, Vector3.UP * 0.5)
		passed = passed and get_child_count() == before_flash + 2
		if get_child_count() == before_flash + 2:
			var vapor := get_child(before_flash + 1) as GPUParticles3D
			passed = passed and vapor != null and vapor.one_shot and vapor.amount <= 6
		var wall := ChunkNode.new()
		add_child(wall)
		LaserBolt._spawn_impact_mark(wall, Vector3(0.0, 0.6, -0.2), Vector3.BACK)
		var mark: MeshInstance3D = LaserBolt._impact_marks.back()
		passed = passed and mark.get_parent() == wall
		GoreFX.spawn_splat_decal(self, Vector3(0.4, 0.0, 0.2), GoreFX.default_gore_spec(), 0.15, 0.01)
		var splat: Node3D = GoreFX._active_splats.back()
		for frame in range(12):
			await RenderingServer.frame_post_draw
		wall.wall_geometry_rebuilt.emit()
		await get_tree().create_timer(2.4).timeout
		passed = passed and not is_instance_valid(warmup)
		passed = passed and not is_instance_valid(stone) and not is_instance_valid(metal) and not is_instance_valid(organic)
		passed = passed and not is_instance_valid(mark) and not is_instance_valid(splat)
	var hud_ok := _check_visor_feedback()
	print("Visor feedback check: ", "OK" if hud_ok else "FAIL")
	passed = passed and hud_ok
	if DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
	print("Combat impact check: ", "OK" if passed else "FAIL")
	get_tree().quit(0 if passed else 1)


func _check_visor_feedback() -> bool:
	var survival := SuitSurvivalComponent.new()
	add_child(survival)
	survival.set_process(false)
	var hud := HotbarUI.new()
	add_child(hud)
	hud.bind_survival(survival)
	hud.set_gameplay_active(true)
	survival.take_suit_hit(0.0, false)
	var passed := is_zero_approx(hud._visor_hit)
	survival.take_suit_hit(20.0, true)
	passed = passed and hud._visor_hit >= 0.42
	survival.oxygen = 0.0
	survival.safe_zone = false
	hud._update_visor_feedback(1.0)
	var onset := hud._visor_suffocation
	passed = passed and onset > 0.0 and is_zero_approx(hud._visor_hit)
	survival.suffocation_timer = 10.0
	hud._update_visor_feedback(1.0)
	passed = passed and hud._visor_suffocation > onset
	survival.oxygen = 50.0
	hud._update_visor_feedback(1.0)
	return passed and hud._visor_suffocation < 0.01
