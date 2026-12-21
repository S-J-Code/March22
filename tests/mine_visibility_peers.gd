extends SceneTree
## Four-process ENet and local LOS check. Arguments: host|guest index port.

var net: Node
var seen: Dictionary = {}
var world: Variant
var observer: Node3D


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 3:
		quit(2)
		return
	var host := args[0] == "host"
	var index := int(args[1])
	var port := int(args[2])
	net = root.get_node("Net")
	net.local_uuid = "12345678-1234-4123-8123-123456789ab%d" % index
	net.player_pose_received.connect(_on_pose)
	var result: int = net.host_session(port) if host else net.join_session("127.0.0.1", port)
	if result != OK:
		quit(3)
		return
	if host:
		net.raid.motion_epoch = 4
		net.set_authoritative_location_state(0, 0)
	for attempt in range(300):
		if net.handshake_complete and (not host or net.handshake_peers.size() == 3):
			break
		await create_timer(0.05).timeout
	if not net.handshake_complete or (host and net.handshake_peers.size() != 3):
		print("PEERS FAIL handshake ", index)
		quit(4)
		return
	observer = Node3D.new()
	root.add_child(observer)
	observer.position = Vector3(0 if host else 8 + index, 0, 0)
	net.local_player = observer
	world = load("res://scripts/world/world_manager.gd").new()
	root.add_child(world)
	world.set_level_and_seed(3, 424242)
	# Clear a small test area and place a wall between the host and guests.
	for cz in [-1, 0]:
		for cx in [-1, 0]:
			var data: ChunkData = world._get_or_create_data(Vector2i(cx, cz))
			for z in range(ChunkData.GRID_SIZE):
				for x in range(ChunkData.GRID_SIZE):
					data.set_density(x, z, 0)
	for z in range(-5, 6):
		var cz := floori(float(z) / ChunkData.CHUNK_SIZE)
		var data: ChunkData = world.chunk_data_map[Vector2i(0, cz)]
		data.set_density(4, z - cz * ChunkData.CHUNK_SIZE, 255)
	var clear: bool = world.has_grid_los(observer.position, Vector3(10, 0, 0))
	var expected := not host
	var fog: Variant = world.get_node("FogVisibility")
	fog._shift_window(Vector2i(roundi(observer.position.x) - 32, -32))
	fog._fill_solid()
	var visual_clear: bool = fog._in_sight(observer.position, Vector3(10, 0, 0), 34.0)
	for tick in range(80):
		net.send_player_pose(observer.position, 0.0, tick % 2 == 0, false, 0)
		await create_timer(0.05).timeout
	var wall_data: ChunkData = world.chunk_data_map[Vector2i.ZERO]
	wall_data.set_density(4, 0, 0)
	fog.force_cull_pass()
	var opened: bool = fog._in_sight(observer.position, Vector3(10, 0, 0), 34.0)
	var ok := clear == expected and visual_clear == expected and opened and seen.size() >= 3
	print("PEERS ", index, " local_los=", clear, " received=", seen.size(), " pass=", ok)
	net.local_player = null
	world.queue_free()
	observer.queue_free()
	await process_frame
	quit(0 if ok else 1)


func _on_pose(peer_id: int, _stamp: int, _position: Vector3, _yaw: float, _flash: bool,
		_moving: bool, _tool: int, _sneak: bool, _battery: bool, _ore: bool, _ore_fill: float,
		_slag: bool, _slag_fill: float, _pack: bool, _powered: bool, _patch: float, _leak: bool, _helping: bool) -> void:
	seen[peer_id] = true
