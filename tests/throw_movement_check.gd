extends Node3D

const Placement = preload("res://scripts/player/throw_placement.gd")
const Stats = preload("res://scripts/player/player_stats_component.gd")
var failures: int = 0


func _ready() -> void:
	var wall := StaticBody3D.new()
	wall.collision_layer = 1
	wall.position = Vector3(0.6, 2.0, 0.0)
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.1, 4.0, 4.0)
	shape.shape = box
	wall.add_child(shape)
	add_child(wall)
	var actor := Node3D.new()
	actor.position = Vector3(0.0, 2.0, 0.0)
	add_child(actor)
	await get_tree().physics_frame
	await get_tree().physics_frame
	var blocked: Vector3 = Placement.safe_position(actor, Vector3(1.2, 2.0, 0.0))
	_expect(blocked.x > 0.0 and blocked.x < 0.25, "wall clips the spawn before the wall")
	_expect(not Placement.is_reachable(actor, Vector3(1.2, 2.0, 0.0), actor.global_position), "host rejects placement through wall")
	var shoulder: Vector3 = Placement.shoulder_release(actor, Vector3.RIGHT, 0.8)
	_expect(shoulder.y > actor.global_position.y and shoulder.x < 0.15, "release starts at shoulder near the body")
	_expect(not Placement.has_release_clearance(actor, shoulder, actor.global_position, Vector3.RIGHT), "near wall blocks release")
	_expect(Placement.has_release_clearance(actor, shoulder, actor.global_position, Vector3.LEFT), "clear direction allows release")
	var clear: Vector3 = Vector3(-0.8, 2.0, 0.0)
	_expect(Placement.safe_position(actor, clear).is_equal_approx(clear), "unobstructed spawn remains unchanged")
	var rig := PlayerModelRig.new()
	rig.position = Vector3(0.0, 1.2, 0.0)
	add_child(rig)
	var item := ItemData.new()
	item.id = "test_item"
	rig.set_held_item(item)
	rig.set_equipped_tool(PlayerModelRig.EquippedTool.ITEM)
	rig._held_item_node.global_position = Vector3(1.2, 2.0, 0.0)
	_expect(not rig.is_held_item_clear(), "held item behind wall is hidden")
	rig._process(0.0)
	_expect(not rig._held_item_node.visible, "obstructed held mesh is hidden")
	rig._held_item_node.global_position = Vector3(-0.5, 2.0, 0.0)
	rig._process(0.0)
	_expect(rig._held_item_node.visible, "held mesh reappears on the near side")
	rig.free()
	var stats: PlayerStatsComponent = Stats.new()
	var base: float = stats.get_max_throw_distance(6.4, 0.2)
	stats.strength = 10
	_expect(is_equal_approx(stats.get_max_throw_distance(6.4, 0.2) / base, 1.585), "strength bonus scales linearly")
	_expect(stats.get_max_throw_distance(6.4, 5.0) < stats.get_max_throw_distance(6.4, 0.2), "weight still reduces range")
	stats.free()
	_check_liquids_and_jump()
	print("Throw movement check failures: ", failures)
	get_tree().quit(1 if failures > 0 else 0)


func _check_liquids_and_jump() -> void:
	var floor_body := StaticBody3D.new()
	floor_body.position = Vector3(5, -0.1, 5)
	var floor_shape := CollisionShape3D.new()
	var floor_box := BoxShape3D.new()
	floor_box.size = Vector3(8, 0.2, 8)
	floor_shape.shape = floor_box
	floor_body.add_child(floor_shape)
	add_child(floor_body)
	var world := WorldManager.new()
	var chunk := ChunkData.new(Vector2i.ZERO)
	chunk.liquid_type.fill(ChunkData.LiquidType.LAVA)
	chunk.liquid_level.fill(255)
	world.chunk_data_map[Vector2i.ZERO] = chunk
	var player: PlayerController = preload("res://scenes/player.tscn").instantiate() as PlayerController
	player.position = Vector3(5, 0.81, 5)
	add_child(player)
	player.set_process(false)
	player.set_physics_process(false)
	player.world_manager = world
	player._physics_process(1.0 / 60.0)
	_expect(player._liquid_type == ChunkData.LiquidType.LAVA, "lava affects a grounded player")
	var damaged_integrity: float = player.survival.integrity
	_expect(damaged_integrity < player.survival.max_integrity, "lava damages the suit on contact")
	player.position.y = 2.5
	player.velocity = Vector3.ZERO
	player._physics_process(1.0 / 60.0)
	_expect(player._liquid_type == ChunkData.LiquidType.NONE and player._lava_damage_timer == 0.0, "jumping above lava clears contact")
	_expect(is_equal_approx(player.survival.integrity, damaged_integrity), "lava causes no damage above the surface")
	chunk.liquid_type.fill(ChunkData.LiquidType.WATER)
	player._physics_process(1.0 / 60.0)
	_expect(player._liquid_type == ChunkData.LiquidType.NONE, "water does not slow airborne movement")
	player.position.y = 0.81
	player.velocity = Vector3.ZERO
	player._physics_process(1.0 / 60.0)
	_expect(player._liquid_type == ChunkData.LiquidType.WATER, "water still slows movement on contact")
	player.position.y = 2.5
	player.velocity = Vector3.ZERO
	player._physics_process(1.0 / 60.0)
	player._aim_world_pos = Vector3(12, 0, 5)
	player._jump_throw_active = false
	var normal: Vector3 = player._compute_throw_velocity(player.global_position, 2.0)
	player._jump_throw_active = true
	var jumping: Vector3 = player._compute_throw_velocity(player.global_position, 2.0)
	_expect(jumping.is_equal_approx(normal * 1.15), "jump adds 15 percent throw velocity")
	player.free()
	world.free()


func _expect(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		printerr("FAIL: ", message)
