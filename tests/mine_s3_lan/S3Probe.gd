extends Node3D

var main: Node
var net: Node
var options: Dictionary
var output: FileAccess
var host: bool
var started_ms: int
var load_requested: bool = false
var configured: bool = false
var peer_ready: bool = false
var peer_observed: bool = false
var initial_checked: bool = false
var done: bool = false
var origin: Vector3
var endpoint: Vector3
var control_origin: Vector3
var control_end: Vector3
var target: Vector3
var direction: Vector3
var last_request_us: int = 0
var last_commit_us: int = 0
var first_commit_us: int = 0
var first_miss_us: int = 0
var commits: int = 0
var requests: int = 0
var rejects: int = 0
var finish_at_us: int = 0
var player: Node3D
var selected: bool = false
var stress_index: int = 0
var finishing_remote: bool = false
var client_done: bool = false
var watched_coord: Vector2i

func _ready() -> void:
	host = str(options.get("--s3-role", "")) == "host"
	output = FileAccess.open(str(options.get("--s3-output", "")), FileAccess.WRITE)
	if output == null:
		push_error("S3 LAN: cannot open physics log")
		get_tree().quit(5)
		return
	started_ms = Time.get_ticks_msec()
	net.connect("brush_commit_received", _on_commit)
	net.connect("brush_rejected", _on_reject)
	_log_event("start", {"role": "host" if host else "client"})
	var result: int
	if host:
		result = int(net.call("host_session"))
	else:
		result = int(net.call("join_session", str(options.get("--s3-address", ""))))
	if result != OK:
		_finish("network_start_failed_" + str(result))

func _log_event(event: String, fields: Dictionary = {}) -> void:
	if output == null:
		return
	var row: Dictionary = {"event": event, "us": Time.get_ticks_usec(),
		"physics_tick": Engine.get_physics_frames(), "frame": Engine.get_process_frames()}
	row.merge(fields)
	output.store_line(JSON.stringify(row))

func _vec(v: Vector3) -> Array:
	return [v.x, v.y, v.z]

func _world() -> Node:
	return main.get("world_manager") as Node

func _ready_world() -> bool:
	var world: Node = _world()
	player = main.get("player") as Node3D
	return world != null and player != null and int(main.get("current_level")) == 1 \
		and bool(main.get("_session_active")) and not (world.get("active_chunks") as Dictionary).is_empty()

func _process(_delta: float) -> void:
	if done:
		return
	if not host and finish_at_us > 0 and not finishing_remote and Time.get_ticks_usec() >= finish_at_us:
		finishing_remote = true
		_measurement_complete()
	if first_miss_us == 0 and Time.get_ticks_msec() - started_ms > (600000 if host and not load_requested else 120000):
		_finish("timeout_startup")
		return
	if host and not load_requested and bool(net.get("handshake_complete")):
		load_requested = true
		main.call("_on_network_load_requested", "slot_1")
		_log_event("load_requested")
	if _ready_world() and not configured and host:
		# Physics queries are made only in _physics_process.
		pass

func _ray_hit(a: Vector3, b: Vector3) -> Dictionary:
	var query := PhysicsRayQueryParameters3D.create(a, b, 1)
	if player != null:
		if player is CollisionObject3D:
			query.exclude = [(player as CollisionObject3D).get_rid()]
	return get_world_3d().direct_space_state.intersect_ray(query)

func _is_wall(hit: Dictionary) -> bool:
	if hit.is_empty():
		return false
	var collider: Object = hit.get("collider") as Object
	if collider == null or collider.get_script() == null:
		return false
	var script: Script = collider.get_script() as Script
	return script != null and script.resource_path.ends_with("chunk_node.gd")

func _wall_hit(a: Vector3, b: Vector3) -> Dictionary:
	var hit: Dictionary = _ray_hit(a, b)
	return hit if _is_wall(hit) else {}

func _find_site() -> bool:
	var start: Vector3 = player.global_position + Vector3.UP * 0.9
	var best_score: float = INF
	for i in range(96):
		var dir := Vector3(cos(TAU * i / 96.0), 0.0, sin(TAU * i / 96.0))
		var hit: Dictionary = _wall_hit(start, start + dir * 12.0)
		if hit.is_empty():
			continue
		var p: Vector3 = hit["position"]
		var tangent := Vector3(-dir.z, 0.0, dir.x)
		for side: float in [-3.0, 3.0]:
			var shift: Vector3 = tangent * side
			var a: Vector3 = p - dir * 1.5
			var b: Vector3 = p + dir * 1.5
			if _wall_hit(a + shift, b + shift).is_empty():
				continue
			var dx: float = absf(p.x - roundf(p.x / 16.0) * 16.0)
			var dz: float = absf(p.z - roundf(p.z / 16.0) * 16.0)
			var score: float = minf(dx, dz) + start.distance_to(p) * 0.04
			if score < best_score:
				best_score = score
				origin = a
				endpoint = b
				control_origin = a + shift
				control_end = b + shift
				target = Vector3(p.x + dir.x * 0.25, 0.0, p.z + dir.z * 0.25)
				direction = dir
	return is_finite(best_score)

func _equip_and_position() -> bool:
	var inventory: Variant = player.get("inventory")
	if inventory == null or not bool(inventory.call("set_hotbar_link_ref", 0, "belt", 2)):
		return false
	inventory.call("select_slot", 0)
	var visuals: Node3D = player.get("_visuals") as Node3D
	if visuals == null:
		return false
	var pos: Vector3 = player.global_position
	pos.x = target.x - direction.x * 1.25
	pos.z = target.z - direction.z * 1.25
	player.global_position = pos
	var rot: Vector3 = visuals.global_rotation
	rot.y = atan2(-direction.x, -direction.z)
	visuals.global_rotation = rot
	return true

@rpc("authority", "call_remote", "reliable")
func _configure_site(a: Vector3, b: Vector3, ca: Vector3, cb: Vector3, t: Vector3, d: Vector3) -> void:
	origin = a
	endpoint = b
	control_origin = ca
	control_end = cb
	target = t
	direction = d
	configured = true
	_log_event("site_received", {"origin": _vec(a), "end": _vec(b), "target": _vec(t)})

@rpc("any_peer", "call_remote", "reliable")
func _site_ready(ok: bool) -> void:
	if not host:
		return
	peer_ready = ok
	_log_event("client_site_ready", {"ok": ok})
	if not ok:
		_finish("client_initial_ray_failed")

@rpc("any_peer", "call_remote", "reliable")
func _physical_ready() -> void:
	if host:
		peer_observed = true
		_log_event("client_physical_miss")

@rpc("any_peer", "call_remote", "reliable")
func _measurement_done() -> void:
	if host and peer_observed:
		client_done = true
		_log_event("client_measurement_done")

func _measurement_complete() -> void:
	_measurement_done.rpc_id(1)
	# Let the reliable acknowledgement leave the client before closing.
	await get_tree().create_timer(1.0).timeout
	_finish("completed")

func _physics_process(_delta: float) -> void:
	if done or not _ready_world():
		return
	if host and not configured:
		if not _find_site():
			return
		if not _equip_and_position():
			_finish("pickaxe_unavailable")
			return
		configured = true
		_configure_site.rpc(origin, endpoint, control_origin, control_end, target, direction)
		_log_event("site_selected", {"origin": _vec(origin), "end": _vec(endpoint),
			"control_origin": _vec(control_origin), "control_end": _vec(control_end), "target": _vec(target)})
	if not configured:
		return
	var hit: Dictionary = _ray_hit(origin, endpoint)
	if not hit.is_empty() and not _is_wall(hit):
		_log_event("ray_occluded")
		return
	var control: bool = not _wall_hit(control_origin, control_end).is_empty()
	var wall: bool = not hit.is_empty()
	if not initial_checked:
		if not wall or not control:
			if not host:
				# Allow the client's streamed chunk to become active.
				return
			_finish("host_initial_ray_failed")
			return
		initial_checked = true
		var body: Node3D = hit.get("collider") as Node3D
		watched_coord = Vector2i(floori(body.global_position.x / 16.0), floori(body.global_position.z / 16.0))
		_log_event("initial_hit", {"wall": wall, "control": control})
		if not host:
			_site_ready.rpc_id(1, true)
	var world: Node = _world()
	var chunks: Dictionary = world.get("active_chunks") as Dictionary
	var chunk: Node = chunks.get(watched_coord) as Node
	var shape_id: int = 0
	if chunk != null:
		var shape_node: CollisionShape3D = chunk.get("collision_shape") as CollisionShape3D
		if shape_node != null and shape_node.shape != null:
			shape_id = shape_node.shape.get_instance_id()
	_log_event("ray", {"wall": wall, "control": control, "commits": commits,
		"last_commit_us": last_commit_us, "shape_id": shape_id,
		"chunk_x": watched_coord.x, "chunk_z": watched_coord.y})
	var now: int = Time.get_ticks_usec()
	if not control:
		_finish("control_ray_changed")
		return
	if not wall and commits > 0 and first_miss_us == 0:
		first_miss_us = now
		_log_event("first_physical_miss", {"last_commit_us": last_commit_us,
			"first_commit_us": first_commit_us, "commits": commits})
		finish_at_us = now + 15_000_000
		if not host:
			_physical_ready.rpc_id(1)
	if host and peer_ready and (finish_at_us == 0 or now < finish_at_us) and now - last_request_us >= 500_000:
		var visuals: Node3D = player.get("_visuals") as Node3D
		if visuals != null:
			var rot: Vector3 = visuals.global_rotation
			rot.y = atan2(-direction.x, -direction.z)
			visuals.global_rotation = rot
		var strike: Vector3 = target
		if first_miss_us > 0:
			var tangent := Vector3(-direction.z, 0.0, direction.x)
			var offsets: Array[float] = [0.0, 0.65, -0.65, 1.2, -1.2]
			strike += tangent * offsets[stress_index % offsets.size()]
			strike += direction * (float((stress_index / offsets.size()) % 5) * 0.3)
			var pos: Vector3 = player.global_position
			pos.x = strike.x - direction.x * 1.25
			pos.z = strike.z - direction.z * 1.25
			player.global_position = pos
			stress_index += 1
		var operation: Dictionary = {"kind": "pickaxe", "pos": strike,
			"radius": float(player.get("_pickaxe_dig_radius")),
			"strength": -float(player.get("_pickaxe_dig_strength")),
			"upgrade_lvl": 0, "slot_index": 0, "durability_cost": 1.8}
		var id: int = int(net.call("request_brush", operation))
		requests += 1
		last_request_us = now
		_log_event("request", {"request_id": id})
	if host and finish_at_us > 0 and now >= finish_at_us and client_done and not finishing_remote:
		finishing_remote = true
		_finish_both()

func _finish_both() -> void:
	_finish_remote.rpc()
	# Allow ENet to flush the reliable completion message before closing the host.
	await get_tree().create_timer(1.0).timeout
	_finish("completed")

func _on_commit(commit: Dictionary) -> void:
	if not configured or str(commit.get("kind", "")) != "pickaxe":
		return
	commits += 1
	last_commit_us = Time.get_ticks_usec()
	if first_commit_us == 0:
		first_commit_us = last_commit_us
	_log_event("commit", {"op_id": commit.get("op_id"), "request_id": commit.get("request_id"),
		"versions": commit.get("chunk_versions", {})})

func _on_reject(id: int, reason: String, _operation: Dictionary) -> void:
	rejects += 1
	_log_event("reject", {"request_id": id, "reason": reason})

@rpc("authority", "call_remote", "reliable")
func _finish_remote() -> void:
	_finish("host_finished")

func _finish(reason: String) -> void:
	if done:
		return
	done = true
	_log_event("finish", {"reason": reason, "requests": requests, "commits": commits,
		"rejects": rejects, "initial_checked": initial_checked, "physical_miss": first_miss_us > 0})
	if output != null:
		output.flush()
		output.close()
	print("S3 LAN finished: ", reason)
	get_tree().quit()
