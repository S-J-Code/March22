extends SceneTree
# Run two instances with -- host PORT and -- guest PORT.

var received: bool = false
var passed: bool = false
var world: Variant

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var net: Variant = root.get_node("Net")
	var host: bool = args[0] == "host"
	world = load("res://scripts/world/world_manager.gd").new()
	root.add_child(world)
	world.set_process(false)
	world.set_physics_process(false)
	if not host:
		world.stage_enemy_spawns = true
		net.enemy_spawn_received.connect(world.queue_network_enemy_spawn)
		net.enemy_died_received.connect(_on_death)
	net.local_uuid = "12345678-1234-4123-8123-123456789ab1" if host else "12345678-1234-4123-8123-123456789ab2"
	net.connection_status_changed.connect(func(status: String) -> void: print(status))
	var port := int(args[1])
	var err: int = net.host_session(port) if host else net.join_session("127.0.0.1", port)
	if host:
		net.set_authoritative_location_state(0, 0)
	if err != OK:
		quit(1)
		return
	for i in range(150):
		if host and not net.handshake_peers.is_empty():
			var coord := Vector2i(2, 2)
			world.active_chunks[coord] = true
			world.chunk_data_map[coord] = ChunkData.new(coord)
			world._chunk_enemies[coord] = []
			world._staged_chunk_enemies[coord] = [
				{"cell": Vector2i(4, 4), "key": "test", "enemy_id": "cave_bat", "safe_r": 0.0},
				{"cell": Vector2i(6, 4), "key": "second", "enemy_id": "cave_bat", "safe_r": 0.0},
			]
			world._drain_enemy_spawn_queue()
			var one_at_a_time: bool = world._chunk_enemies[coord].size() == 1
			if not one_at_a_time:
				break
			var bat: Variant = world._chunk_enemies[coord][0]
			bat.take_damage(100.0)
			await process_frame
			world._drain_enemy_spawn_queue()
			await create_timer(1.5).timeout
			passed = bat.is_dead() and world._chunk_enemies[coord].size() == 2
			break
		if received:
			break
		await create_timer(0.05).timeout
	print("enemy death ", args[0], " pass=", passed)
	quit(0 if passed else 1)

func _on_death(id: int, species: String, key: String, pos: Vector3, yaw: float, dismembered: bool) -> void:
	if world._network_enemies_by_id.has(id) or not world._staged_network_enemies.has(id):
		received = true
		return
	world.apply_network_enemy_death(id, species, key, pos, yaw, dismembered)
	world._drain_enemy_spawn_queue()
	var enemy: Variant = world._network_enemies_by_id.get(id)
	if enemy == null:
		received = true
		return
	var upright: bool = absf(enemy.rotation.z) < 0.01 and enemy.is_dead()
	await create_timer(0.13).timeout
	var falling: bool = absf(enemy.rotation.z) > 0.01 and absf(enemy.rotation.z) < deg_to_rad(88.0)
	await create_timer(0.4).timeout
	var settled: bool = is_equal_approx(enemy.rotation.z, deg_to_rad(88.0))
	var snapshot_id: int = id + 2
	var snapshot: Array = [{"net_id": snapshot_id, "enemy_id": species, "spawn_key": key,
		"position": pos, "yaw": yaw, "dead": true, "dismembered": dismembered}]
	world.apply_network_enemy_snapshot(snapshot)
	var removed_id: int = id + 3
	world.queue_network_enemy_spawn(removed_id, species, "removed", pos, yaw)
	world.remove_network_enemy(removed_id)
	var deferred: bool = not world._network_enemies_by_id.has(snapshot_id)
	world._drain_enemy_spawn_queue()
	var corpse: Variant = world._network_enemies_by_id.get(snapshot_id)
	world.apply_network_enemy_snapshot(snapshot)
	passed = (upright and falling and settled and deferred and corpse != null and corpse.is_dead()
		and is_equal_approx(corpse.rotation.z, deg_to_rad(88.0))
		and world._network_enemies_by_id.get(snapshot_id) == corpse
		and not world._network_enemies_by_id.has(id)
		and not world._network_enemies_by_id.has(removed_id)
		and world._staged_network_enemies.is_empty())
	received = true
