extends Node3D

var main: Node
var net: Node
var role: String
var folder: String
var output: FileAccess
var started: int
var loaded: bool = false
var ready_sent: bool = false
var command_id: String = ""
var action: String = ""
var action_end: int = 0
var last_poll: int = 0
var site: Dictionary = {}
var previous_wall: Variant = null
var first_miss: bool = false
var next_press: int = 0
var release_at: int = 0
var presses: int = 0
var positioning: bool = false
var position_target: Vector3
var position_ready_at: int = 0
var pending_duration: float = 0.0
var press_limit: int = 4
var replay_armed: bool = false
var player: Node3D
var observe_s4: bool = false
var observed_job: RefCounted
var next_clock_ms: int = 0
var stale_snapshot: Dictionary = {}
var stale_watermark: int
var observe_npcs: bool
var npc_in_view: Dictionary = {}

func _ready() -> void:
	process_priority = 10000
	observe_npcs = OS.get_cmdline_user_args().has("--mine-npc-observe")
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--role="):
			role = arg.trim_prefix("--role=")
		if arg.begins_with("--run-dir="):
			folder = arg.trim_prefix("--run-dir=")
		if arg == "--mine-s4-observe":
			observe_s4 = true
	output = FileAccess.open(folder.path_join(role + ".events.jsonl"), FileAccess.WRITE)
	if output == null:
		get_tree().quit(2)
		return
	started = Time.get_ticks_msec()
	if observe_s4:
		_calibrate_pool()
	net.connect("brush_commit_received", _commit)
	net.connect("brush_rejected", _reject)
	net.connect("brush_request_received", _request)
	net.connect("connection_status_changed", _network_status)
	net.connect("peer_left", _peer_left)
	net.connect("session_ended", _session_ended)
	if observe_s4 and role == "host":
		net.connect("peer_joined", _peer_joined)
	var result: int = int(net.call("host_session", 24671)) if role == "host" else int(net.call("join_session", "127.0.0.1", 24672))
	_log("boot", {"role": role, "network_result": result, "data_hash": net.call("_get_data_hash"),
		"identity": net.get("local_uuid"), "s3": OS.get_cmdline_user_args().has("--mine-s3"),
		"s4": OS.get_cmdline_user_args().has("--mine-s4"),
		"s5": OS.get_cmdline_user_args().has("--mine-s5"),
		"conditional": OS.get_cmdline_user_args().has("--mine-conditional-chunk"),
		"renderer": RenderingServer.get_current_rendering_method()})
	if observe_s4 and role == "host" and result == OK:
		_write("host.listening", {"ready": true})
	if result != OK:
		get_tree().quit(3)

func _calibrate_pool() -> void:
	var count: int = OS.get_processor_count()
	_log("calibration_start", {"epoch_us": int(Time.get_unix_time_from_system() * 1000000.0),
		"expected_workers": count})
	var tasks: Array[int] = []
	for i: int in range(count * 2):
		tasks.append(WorkerThreadPool.add_task(_calibration_work, true, "Mine CPU clock calibration"))
	for id: int in tasks:
		WorkerThreadPool.wait_for_task_completion(id)
	_log("calibration_end", {"epoch_us": int(Time.get_unix_time_from_system() * 1000000.0)})

func _calibration_work() -> void:
	var deadline: int = Time.get_ticks_usec() + 250000
	while Time.get_ticks_usec() < deadline:
		pass

func _network_status(status: String) -> void:
	_log("network_status", {"status": status})

func _peer_left(peer_id: int) -> void:
	_log("peer_left", {"peer": peer_id})

func _peer_joined(peer_id: int) -> void:
	var peer: ENetMultiplayerPeer = net.get("multiplayer_peer") as ENetMultiplayerPeer
	if peer != null:
		peer.get_peer(peer_id).set_timeout(16, 30000, 60000)
		_log("startup_timeout_extended", {"peer": peer_id})

func _session_ended() -> void:
	_log("session_ended")

func _log(event: String, fields: Dictionary = {}) -> void:
	var row := {"event": event, "us": Time.get_ticks_usec(), "frame": Engine.get_process_frames(),
		"tick": Engine.get_physics_frames(), "action": action}
	row.merge(fields)
	output.store_line(JSON.stringify(row))
	output.flush()

func _write(name: String, value: Dictionary) -> void:
	var file := FileAccess.open(folder.path_join(name), FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify(value))
		file.close()

func _read(name: String) -> Dictionary:
	var path: String = folder.path_join(name)
	if not FileAccess.file_exists(path):
		return {}
	var parser := JSON.new()
	if parser.parse(FileAccess.get_file_as_string(path)) != OK:
		return {}
	var value: Variant = parser.data
	return value if value is Dictionary else {}

func _world() -> Node:
	return main.get("world_manager") as Node

func _process(_delta: float) -> void:
	if output == null:
		return
	if role == "host" and not loaded and bool(net.get("handshake_complete")):
		loaded = true
		main.call("_on_network_load_requested", "slot_1")
		_log("load_requested")
	var world: Node = _world()
	if observe_s4:
		_observe_job(world)
	player = main.get("player") as Node3D
	if not ready_sent and world != null and player != null and int(main.get("current_level")) == 1 \
			and not (world.get("active_chunks") as Dictionary).is_empty() and bool(main.get("_session_active")):
		ready_sent = true
		_log("ready", {"seed": world.get("world_seed"), "active_chunks": (world.get("active_chunks") as Dictionary).size()})
		_write(role + ".ready", {"ready": true})
	if not ready_sent:
		if Time.get_ticks_msec() - started > 180000:
			_log("timeout")
			get_tree().quit(4)
		return

	if observe_npcs:
		_observe_npc_view(world as WorldManager)
	if Time.get_ticks_msec() - last_poll >= 100:
		last_poll = Time.get_ticks_msec()
		var cmd: Dictionary = _read(role + ".cmd")
		if not cmd.is_empty() and str(cmd.get("id")) != command_id:
			command_id = str(cmd.get("id"))
			_execute(cmd)
	if positioning and player != null:
		var now: int = Time.get_ticks_msec()
		var pos: Vector3 = player.global_position
		var horizontal := Vector2(pos.x, pos.z).move_toward(Vector2(position_target.x, position_target.z), _delta * 3.0)
		pos.x = horizontal.x
		pos.z = horizontal.y
		player.global_position = pos
		_aim()
		if horizontal.distance_to(Vector2(position_target.x, position_target.z)) < 0.02:
			if position_ready_at == 0:
				position_ready_at = now + 1200
			elif now >= position_ready_at:
				positioning = false
				action_end = now + int(pending_duration * 1000)
				if action == "dig":
					next_press = now + 100
				_log("position_ready")
		return
	if action == "rotate" and player != null:
		var pivot: Node3D = player.get("_camera_pivot") as Node3D
		if pivot != null:
			pivot.rotate_y(0.018)
	if action == "dig" and not site.is_empty():
		_aim()
		var now: int = Time.get_ticks_msec()
		if release_at > 0 and now >= release_at:
			Input.action_release("action_dig")
			release_at = 0
		if next_press > 0 and now >= next_press and presses < press_limit:
			Input.action_press("action_dig")
			presses += 1
			release_at = now + 150
			next_press = now + 750 if presses < press_limit else 0
			_log("input_press", {"number": presses})
	if action_end > 0 and Time.get_ticks_msec() >= action_end:
		Input.action_release("action_dig")
		_log("action_end", _state())
		_write(role + ".done", {"id": command_id})
		action = ""
		action_end = 0

func _observe_job(world: Node) -> void:
	var now_ms: int = Time.get_ticks_msec()
	if now_ms >= next_clock_ms:
		_log("clock", {"epoch_us": int(Time.get_unix_time_from_system() * 1000000.0)})
		next_clock_ms = now_ms + 250
	var job: RefCounted = world.get("_wall_job") as RefCounted if world != null else null
	if observed_job != null and observed_job != job:
		var data: RefCounted = observed_job.get("data") as RefCounted
		if data != null:
			var coord: Vector2i = data.get("chunk_coord") as Vector2i
			_log("observed_job", {"x": coord.x, "z": coord.y,
				"start_us": observed_job.get("started_us"), "end_us": observed_job.get("finished_us")})
	observed_job = job

func _state() -> Dictionary:
	if player == null:
		return {}
	var inv: Variant = player.get("inventory")
	var survival: Variant = player.get("survival")
	var slot: Dictionary = inv.call("get_selected_slot") if inv != null else {}
	var meta: Dictionary = slot.get("meta", {}) as Dictionary
	return {"stamina": float(survival.get("stamina")) if survival != null else -1.0,
		"slot_meta": meta.duplicate(true), "pending": player.get("_network_brush_pending_id"),
		"applied_ops": (main.get("_network_brush_applied_ops") as Dictionary).size()}

func _observe_npc_view(world: WorldManager) -> void:
	var camera: Camera3D = get_viewport().get_camera_3d()
	if world == null or camera == null:
		return
	for enemy: EnemyBase in world._network_enemies_by_id.values():
		if (is_instance_valid(enemy) and not npc_in_view.has(enemy.net_id)
				and enemy.visual.is_visible_in_tree()
				and camera.is_position_in_frustum(enemy.global_position + Vector3.UP * enemy.center_offset)):
			npc_in_view[enemy.net_id] = true
			_log("npc_in_frustum", {"species": enemy.enemy_id, "key": enemy.spawn_key})


func _execute(cmd: Dictionary) -> void:
	action = str(cmd.get("action", ""))
	_log("action_start", _state())
	if action == "site":
		if role == "host":
			_write("site.json", _find_sites())
		site = _select_site(0)
		if site.is_empty():
			_log("site_failed")
		else:
			_position()
	elif action == "dig":
		site = _select_site(int(cmd.get("site_index", 0)))
		_position()
		presses = 0
		press_limit = int(cmd.get("count", 4))
		next_press = 0
	elif action == "arm_replay":
		replay_armed = role == "host"
	elif action == "npc":
		var world := _world() as WorldManager
		var species: Array[String] = ["cave_mite", "cave_bat", "pale_crawler", "player_zombie"]
		var forward: Vector3 = -player.global_basis.z
		var right: Vector3 = player.global_basis.x
		var fallback: Variant = world.find_active_ground_spawn(
			player.global_position + forward * 4.0 + right * 0.5, 0.5)
		for index in range(species.size()):
			var origin: Vector3 = player.global_position + forward * 4.0 + right * (float(index) - 1.5)
			var ground: Variant = world.find_active_ground_spawn(origin, 0.5)
			if ground == null:
				ground = fallback
			if ground is Vector3:
				var enemy: EnemyBase = world.spawn_enemy_at(ground, "lan-npc-" + species[index], species[index])
				world._publish_enemy_spawn(enemy)
	elif action == "npc_verify":
		var world := _world() as WorldManager
		var count: int = 0
		for enemy: EnemyBase in world._network_enemies_by_id.values():
			if (is_instance_valid(enemy) and enemy.spawn_key.begins_with("lan-npc-")
					and enemy.is_network_puppet == (role == "client")):
				count += 1
		_log("npc_verify", {"count": count})
	elif action == "restore_timeout":
		var peer: ENetMultiplayerPeer = net.get("multiplayer_peer") as ENetMultiplayerPeer
		var peers: Dictionary = net.get("handshake_peers") as Dictionary
		if role == "host" and peer != null:
			for id: int in peers:
				peer.get_peer(id).set_timeout(16, 2000, 4000)
			_log("startup_timeout_restored")
	elif action == "correct":
		await get_tree().create_timer(float(cmd.get("delay", 0.0))).timeout
		var coord := Vector2i(int(cmd.get("x", 0)), int(cmd.get("z", 0)))
		var world: Node = _world()
		var data: RefCounted = (world.get("chunk_data_map") as Dictionary).get(coord) as RefCounted
		if role == "client" and data != null:
			var density: PackedByteArray = data.get("density")
			var index: int = int(cmd.get("index", 100))
			density[index] = (int(density[index]) + 1) % 256
			data.set("density", density)
			_log("injected", {"x": coord.x, "z": coord.y, "index": index})
			if bool(cmd.get("request_full", true)):
				net.call("request_network_chunk_snapshot", coord)
			if bool(cmd.get("unload", false)):
				world.call("_unload_chunk", coord)
				_log("forced_unload", {"x": coord.x, "z": coord.y})
				await get_tree().create_timer(0.15).timeout
				if is_instance_valid(world) and not (world.get("active_chunks") as Dictionary).has(coord):
					world.call("_load_chunk", coord)
					_log("forced_reload", {"x": coord.x, "z": coord.y})
	elif action == "resnapshot":
		if role == "client":
			net.call("request_network_chunk_snapshot", Vector2i(int(cmd.get("x", 0)), int(cmd.get("z", 0))))
	elif action == "capture_stale":
		var coord := Vector2i(int(cmd["x"]), int(cmd["z"]))
		stale_snapshot = _world().call("build_network_chunk_snapshot", coord)
		stale_watermark = int(net.get("last_received_brush_op_id"))
	elif action == "deliver_stale":
		var coord := Vector2i(int(cmd["x"]), int(cmd["z"]))
		var world: Node = _world()
		var current: Dictionary = world.call("build_network_chunk_checksum", coord)
		var request_id: int = 1000000
		(world.get("_conditional_chunk_requests") as Dictionary)[coord] = request_id
		var accepted: bool = world.call("accept_conditional_chunk_reply", coord, request_id, stale_watermark, stale_snapshot)
		var after: Dictionary = world.call("build_network_chunk_checksum", coord)
		_log("stale_result", {"accepted": accepted, "preserved": current == after,
			"changed_since_snapshot": current["checksum"] != stale_snapshot["checksum"],
			"commit_advanced": int(net.get("last_received_brush_op_id")) > stale_watermark})
	elif action == "hash":
		var coord := Vector2i(int(cmd.get("x", 0)), int(cmd.get("z", 0)))
		var checksum: Dictionary = _world().call("build_network_chunk_checksum", coord)
		_log("final_hash", {"x": coord.x, "z": coord.y, "checksum": checksum.get("checksum"), "version": checksum.get("chunk_version")})
	elif action == "quit":
		Input.action_release("action_dig")
		_log("quit", _state())
		output.close()
		get_tree().quit()
		return
	if positioning:
		pending_duration = float(cmd.get("duration", 0.3))
		action_end = 0
	else:
		action_end = Time.get_ticks_msec() + int(float(cmd.get("duration", 0.3)) * 1000)

func _select_site(index: int) -> Dictionary:
	var sites: Array = _read("site.json").get("sites", []) as Array
	return sites[index] as Dictionary if index >= 0 and index < sites.size() else {}

func _physics_process(_delta: float) -> void:
	if output == null or site.is_empty() or not site.has("origin") or player == null:
		return
	var a: Array = site["origin"]
	var b: Array = site["end"]
	var c: Array = site["control_origin"]
	var d: Array = site["control_end"]
	var wall: bool = _wall(_ray(Vector3(a[0], a[1], a[2]), Vector3(b[0], b[1], b[2])))
	var control: bool = _wall(_ray(Vector3(c[0], c[1], c[2]), Vector3(d[0], d[1], d[2])))
	if previous_wall == null or previous_wall != wall:
		_log("ray_transition", {"wall": wall, "control": control, "tick": Engine.get_physics_frames()})
		if previous_wall == true and not wall and control and not first_miss:
			first_miss = true
			_log("first_physical_miss", {"control": true})
		previous_wall = wall

func _position() -> void:
	if site.is_empty() or player == null:
		return
	var inv: Variant = player.get("inventory")
	if inv != null:
		inv.call("set_hotbar_link_ref", 0, "belt", 2)
		inv.call("select_slot", 0)
	var p: Array = site["position"]
	position_target = Vector3(float(p[0]), player.global_position.y, float(p[1]))
	positioning = true
	position_ready_at = 0
	_aim()

func _aim() -> void:
	var visuals: Node3D = player.get("_visuals") as Node3D
	var d: Array = site.get("direction", [])
	if visuals != null and d.size() == 2:
		var rot: Vector3 = visuals.global_rotation
		rot.y = atan2(-float(d[0]), -float(d[1]))
		visuals.global_rotation = rot

func _ray(a: Vector3, b: Vector3) -> Dictionary:
	var query := PhysicsRayQueryParameters3D.create(a, b, 1)
	if player is CollisionObject3D:
		query.exclude = [(player as CollisionObject3D).get_rid()]
	return get_world_3d().direct_space_state.intersect_ray(query)

func _wall(hit: Dictionary) -> bool:
	if hit.is_empty():
		return false
	var collider: Object = hit.get("collider") as Object
	return collider != null and collider.get_script() != null and str((collider.get_script() as Script).resource_path).ends_with("chunk_node.gd")

func _find_sites() -> Dictionary:
	var start: Vector3 = player.global_position + Vector3.UP * 0.9
	var sites: Array[Dictionary] = []
	var points: Array[Vector3] = []
	for i in range(96):
		var dir := Vector3(cos(TAU * i / 96.0), 0.0, sin(TAU * i / 96.0))
		var hit: Dictionary = _ray(start, start + dir * 12.0)
		if not _wall(hit):
			continue
		var p: Vector3 = hit["position"]
		var separated: bool = true
		for point: Vector3 in points:
			if p.distance_to(point) < 5.0:
				separated = false
		if not separated:
			continue
		var tangent := Vector3(-dir.z, 0.0, dir.x)
		var a: Vector3 = p - dir * 1.5
		var b: Vector3 = p + dir * 1.5
		if not _wall(_ray(a + tangent * 3.0, b + tangent * 3.0)):
			continue
		var pos: Vector3 = p - dir * 1.25
		var ca: Vector3 = a + tangent * 3.0
		var cb: Vector3 = b + tangent * 3.0
		var short_a: Vector3 = p - dir * 0.3
		var short_b: Vector3 = p + dir * 0.3
		sites.append({"position": [pos.x, pos.z], "direction": [dir.x, dir.z],
			"origin": [short_a.x, short_a.y, short_a.z], "end": [short_b.x, short_b.y, short_b.z],
			"control_origin": [ca.x, ca.y, ca.z], "control_end": [cb.x, cb.y, cb.z],
			"x": floori(p.x / 16.0), "z": floori(p.z / 16.0)})
		points.append(p)
		if sites.size() >= 3:
			break
	return {"sites": sites}

func _commit(commit: Dictionary) -> void:
	_log("commit", {"peer": commit.get("requester_peer_id"), "request_id": commit.get("request_id"),
		"op_id": commit.get("op_id"), "rock": commit.get("rock_removed"), "ore": commit.get("ore_collected"),
		"versions": commit.get("chunk_versions")})
	call_deferred("_log", "post_commit_state", _state())

func _reject(id: int, reason: String, _operation: Dictionary) -> void:
	_log("reject", {"request_id": id, "reason": reason})

func _request(peer: int, id: int, operation: Dictionary) -> void:
	if replay_armed and peer > 1:
		replay_armed = false
		_log("replay_scheduled", {"peer": peer, "request_id": id})
		# Exercise the host's existing duplicate-result cache after the first request completes.
		net.call_deferred("_queue_brush_request", peer, id, operation.duplicate(true))
