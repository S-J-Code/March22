extends Node3D

const SPECIES: Array[String] = ["cave_mite", "cave_bat", "pale_crawler", "player_zombie"]
const PHASES: Array[String] = ["baseline", "spawn", "idle", "near", "wall", "retreat"]
const WALL_TARGET := Vector3(15, 0.4, 5)


class Target extends Node3D:
	var peer_id: int

	func is_network_target_valid() -> bool:
		return true


class MeasuredWorld extends WorldManager:
	var path_us: int
	var path_calls: int
	var path_budget_denied: int
	var replication_us: int
	var state_apply_us: int
	var state_batches: int
	var state_records: int
	var spawn_us: int
	var spawn_calls: int

	func _process(delta: float) -> void:
		var started: int = Time.get_ticks_usec()
		_tick_network_enemy_states(delta)
		replication_us += Time.get_ticks_usec() - started

	func find_path(from_pos: Vector3, to_pos: Vector3, flying: bool = false) -> PackedVector3Array:
		var started: int = Time.get_ticks_usec()
		path_calls += 1
		if _pathfinds_this_tick >= MAX_PATHFINDS_PER_TICK:
			path_budget_denied += 1
		var path: PackedVector3Array = super.find_path(from_pos, to_pos, flying)
		path_us += Time.get_ticks_usec() - started
		return path

	func spawn_enemy_at(pos: Vector3, key: String = "", enemy_id: String = "cave_mite",
			net_id: int = 0, position_is_final: bool = false, rotation_y: float = 0.0) -> EnemyBase:
		var started: int = Time.get_ticks_usec()
		var enemy: EnemyBase = super.spawn_enemy_at(pos, key, enemy_id, net_id, position_is_final, rotation_y)
		spawn_us += Time.get_ticks_usec() - started
		spawn_calls += 1
		return enemy

	func apply_network_enemy_states(sequence: int, states: Array) -> void:
		var started: int = Time.get_ticks_usec()
		super.apply_network_enemy_states(sequence, states)
		state_apply_us += Time.get_ticks_usec() - started
		state_batches += 1
		state_records += states.size()

	func take_counters() -> Array:
		var counters: Array = [spawn_calls, spawn_us, path_calls, path_us, path_budget_denied,
			replication_us, state_apply_us, state_batches, state_records]
		spawn_calls = 0
		spawn_us = 0
		path_calls = 0
		path_us = 0
		path_budget_denied = 0
		replication_us = 0
		state_apply_us = 0
		state_batches = 0
		state_records = 0
		return counters


var world: MeasuredWorld
var target: Target
var enemy_count: int
var host: bool
var start_us: int
var previous_us: int
var phase: int
var rows: Array[Array] = []
var spawned: Array[EnemyBase] = []
var transitions: Dictionary = {}
var client_noise_received: int
var client_noise_sent: bool
var noise_us: int
var output_path: String
var spawn_mode: String
var revealed: bool


func _ready() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	if args.size() < 5 or args[0] not in ["host", "client"]:
		_finish(1)
		return
	host = args[0] == "host"
	enemy_count = int(args[2])
	output_path = args[3]
	spawn_mode = args[4]
	Engine.max_fps = 60
	seed(73619)
	world = MeasuredWorld.new()
	add_child(world)
	world.get_node("FogVisibility").set_process(false)
	world.dread_director.set_process(false)
	_build_arena()
	if spawn_mode.begins_with("warm"):
		await _warm_visuals()
	Net.local_uuid = "12345678-1234-4123-8123-123456789ab1" if host else "12345678-1234-4123-8123-123456789ab2"
	Net.handshake_succeeded.connect(_on_handshake)
	Net.handshake_rejected.connect(func(_peer: int, reason: String) -> void:
		push_error("NPC LAN handshake rejected: " + reason)
		_finish(1))
	if host:
		Net.noise_requested.connect(_on_noise)
	else:
		Net.enemy_spawn_received.connect(_client_spawn)
		Net.enemy_states_received.connect(world.apply_network_enemy_states)
	var port: int = int(args[1])
	var err: int = Net.host_session(port) if host else Net.join_session("127.0.0.1", port)
	if err != OK:
		push_error("NPC LAN connection error %d" % err)
		_finish(1)
		return
	if host:
		Net.set_authoritative_location_state(0, 0)
	await get_tree().create_timer(12.0).timeout
	if start_us == 0:
		push_error("NPC LAN handshake timeout")
		_finish(1)


func _build_arena() -> void:
	for cz in range(-1, 2):
		for cx in range(-1, 2):
			var coord := Vector2i(cx, cz)
			var chunk := ChunkData.new(coord)
			if coord == Vector2i.ZERO:
				for z in range(13):
					chunk.set_density(10, z, 255)
			world.chunk_data_map[coord] = chunk
			world.active_chunks[coord] = true
	_add_box(Vector3(8, -0.5, 6), Vector3(55, 1, 55))
	_add_box(Vector3(10, 1.5, 6), Vector3(1, 3, 13))
	var camera := Camera3D.new()
	add_child(camera)
	camera.position = Vector3(20, 16, 25)
	camera.look_at(Vector3(8, 0, 5))
	camera.make_current()
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-50, -35, 0)
	add_child(light)


func _add_box(center: Vector3, size: Vector3) -> void:
	var body := StaticBody3D.new()
	body.position = center
	var collision := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	collision.shape = box
	body.add_child(collision)
	var visual := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	visual.mesh = mesh
	body.add_child(visual)
	add_child(body)


func _warm_visuals() -> void:
	var samples: Array[EnemyBase] = []
	for index in range(SPECIES.size()):
		var sample: EnemyBase = world.spawn_enemy_at(Vector3(7 + index, 0.5, 4),
			"warm-" + SPECIES[index], SPECIES[index], 0, true)
		sample.process_mode = Node.PROCESS_MODE_DISABLED
		samples.append(sample)
	for index in range(3):
		await get_tree().process_frame
	for sample: EnemyBase in samples:
		sample.hide()


func _on_handshake(peer_id: int) -> void:
	if host:
		Net.set_authoritative_location_state(2, 1)
		target = Target.new()
		target.peer_id = peer_id
		target.position = Vector3(-70, 0.4, 5)
		target.add_to_group("player")
		add_child(target)
		var local := Target.new()
		local.peer_id = 1
		local.position = Vector3(-80, 0.4, 5)
		local.add_to_group("player")
		add_child(local)
	start_us = Time.get_ticks_usec()
	previous_us = start_us


func _process(_delta: float) -> void:
	if start_us == 0:
		return
	var now: int = Time.get_ticks_usec()
	var elapsed: float = (now - start_us) / 1000000.0
	var next_phase: int = _phase_at(elapsed)
	# Counters describe work since the last frame boundary.
	var row: Array = [PHASES[phase], now - start_us, now - previous_us,
		roundi(1000000.0 * Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS))]
	row.append_array(world.take_counters())
	row.append(noise_us)
	noise_us = 0
	rows.append(row)
	previous_us = now
	if phase != next_phase:
		phase = next_phase
		if host:
			_enter_phase()
	if host and phase >= 1 and spawn_mode.ends_with("stagger") and spawned.size() < enemy_count:
		_spawn_one(spawned.size())
	if spawn_mode == "hidden" and not revealed and elapsed >= 3.0:
		revealed = true
		for enemy: EnemyBase in world._network_enemies_by_id.values():
			enemy.visual.show()
		world.MineTrace.mark(&"npc_reveal", {})
	if not host and not client_noise_sent and elapsed >= 7.3:
		client_noise_sent = true
		Net.request_noise(WALL_TARGET, "dynamite", 2.0)
	if elapsed >= (14.0 if host else 13.8):
		var valid: bool = world._network_enemies_by_id.size() == enemy_count
		if host:
			valid = valid and client_noise_received == 1
			if enemy_count > 0:
				valid = valid and transitions.has("near:1") and transitions.has("wall:5")
		else:
			for enemy: EnemyBase in world._network_enemies_by_id.values():
				valid = valid and enemy.is_network_puppet
			if enemy_count > 0:
				valid = valid and rows.any(func(r: Array) -> bool: return r[12] > 0)
		_finish(0 if valid else 1)


func _phase_at(elapsed: float) -> int:
	if elapsed < 2.0:
		return 0
	if elapsed < 2.5:
		return 1
	if elapsed < 4.0:
		return 2
	if elapsed < 7.0:
		return 3
	if elapsed < 11.0:
		return 4
	return 5


func _spawn_position(index: int) -> Vector3:
	return Vector3(3.0 + float(index % 6) * 0.8, 0.0, 2.0 + float(index >> 2) * 0.93)


func _enter_phase() -> void:
	match PHASES[phase]:
		"spawn":
			if not spawn_mode.ends_with("stagger"):
				for i in range(enemy_count):
					_spawn_one(i)
		"near":
			target.position = Vector3(8, 0.4, 5)
		"wall":
			target.position = WALL_TARGET
			for i in range(spawned.size()):
				var enemy: EnemyBase = spawned[i]
				enemy.global_position = _spawn_position(i) + Vector3.UP * enemy.spawn_height
				enemy.velocity = Vector3.ZERO
				enemy.movement.clear_path()
				enemy._set_state(EnemyBase.State.IDLE)
		"retreat":
			target.position = Vector3(-70, 0.4, 5)


func _spawn_one(index: int) -> void:
	var enemy: EnemyBase = world.spawn_enemy_at(_spawn_position(index), "bench-%d" % index,
		SPECIES[index % SPECIES.size()])
	enemy.state_changed.connect(_on_state_changed)
	if spawn_mode == "hidden" and not revealed:
		enemy.visual.hide()
	spawned.append(enemy)
	world._publish_enemy_spawn(enemy)


func _client_spawn(id: int, species: String, key: String, pos: Vector3, yaw: float) -> void:
	world.spawn_network_enemy(id, species, key, pos, yaw)
	var enemy: EnemyBase = world._network_enemies_by_id.get(id)
	if enemy != null and spawn_mode == "hidden" and not revealed:
		enemy.visual.hide()


func _on_state_changed(_previous: int, next: int) -> void:
	var key: String = "%s:%d" % [PHASES[phase], next]
	transitions[key] = int(transitions.get(key, 0)) + 1


func _on_noise(peer_id: int, position: Vector3, noise_id: String, multiplier: float) -> void:
	if peer_id != target.peer_id or noise_id != "dynamite" or position != WALL_TARGET:
		return
	var started: int = Time.get_ticks_usec()
	NoiseBus.emit_authoritative_noise(position, noise_id, multiplier, peer_id)
	noise_us += Time.get_ticks_usec() - started
	client_noise_received += 1


func _finish(code: int) -> void:
	set_process(false)
	var file := FileAccess.open(output_path, FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify({
			"ok": code == 0, "role": "host" if host else "client", "count": enemy_count,
			"columns": ["phase", "time_us", "frame_us", "physics_monitor_us", "spawn_calls",
				"spawn_us", "path_calls", "path_us", "path_budget_denied", "replication_us",
				"state_apply_us", "state_batches", "state_records", "noise_us"],
			"transitions": transitions, "client_noise_received": client_noise_received,
			"rows": rows,
		}))
	else:
		code = 1
	get_tree().quit(code)
