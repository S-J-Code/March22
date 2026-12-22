extends SceneTree

var net: Node
var received_poses: int = 0
var received_batches: int = 0
var invalid_pose: bool = false
var applied_epoch: bool = false
var saw_powered: bool = false
var saw_optics: bool = false
var saw_flash: bool = false
var saw_unpowered: bool = false

func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	net = root.get_node("Net")
	var args: PackedStringArray = OS.get_cmdline_user_args()
	var host: bool = args[0] == "host"
	var port: int = int(args[1])
	net.local_uuid = "12345678-1234-4123-8123-123456789ab1" if host else "12345678-1234-4123-8123-123456789ab2"
	net.connection_status_changed.connect(func(status: String) -> void: print(status))
	net.player_pose_received.connect(_pose_received)
	net.flashlight_validate = func(_peer: int, optics: Array) -> Array: return optics
	net.flashlight_pose_received.connect(func(peer: int, optics: Array) -> void:
		if peer != net.multiplayer.get_unique_id() and optics == ["lens_spot", "emitter_eco", ""]:
			saw_optics = true)
	net.flashlight_flash_requested.connect(func(peer: int) -> void:
		saw_flash = true
		net.broadcast_flashlight_flash(peer))
	net.flashlight_flash_played.connect(func(_peer: int) -> void: saw_flash = true)
	net.enemy_states_received.connect(_batch_received)
	net.raid.commit_received.connect(_commit_received)
	var result: int = net.host_session(port) if host else net.join_session("127.0.0.1", port)
	if result != OK:
		quit(2)
		return
	if host:
		net.raid.motion_epoch = 4
		net.set_authoritative_location_state(0, 0)
	for attempt in range(110):
		if net.handshake_complete:
			break
		await create_timer(0.05).timeout
	if not net.handshake_complete or net.raid.motion_epoch != 4:
		print("Handshake failed: ", net.session_status, " epoch=", net.raid.motion_epoch)
		quit(3)
		return
	var remote: int = 1
	if host:
		remote = int(net.handshake_peers.keys()[0])
	for i in range(145):
		if i == 25 and not host:
			net.request_flashlight_flash()
		if i == 45:
			net.raid.token = 5
			net.raid.step = 2 # LOADING
		if host and i == 54:
			net.raid.expected_peers.assign([1, remote])
			net.raid.load_by_peer = {1: true, remote: true}
			net.raid.spawn_by_peer = {1: {"position": Vector3.ZERO}, remote: {"position": Vector3.ZERO}}
			net.raid._try_commit()
		if i < 45 or applied_epoch:
			var position := Vector3(float(i if i < 45 else i - 54) * 0.12, 0.0, 0.0)
			net.send_player_pose(position, 0.0, true, true, 0, false, false, false, 0.0, false, 0.0, false, i % 2 == 0, -1.0, false, false, ["lens_spot", "emitter_eco", ""])
			if host:
				var states: Array = []
				for enemy_id in range(1, 4):
					states.append({"net_id": enemy_id, "position": position, "velocity": Vector3.RIGHT,
						"yaw": 0.0, "state": 1, "attack_winding_up": false, "health": 10.0, "max_health": 10.0})
				net.broadcast_enemy_states(i, states)
			elif applied_epoch:
				if i % 5 == 0:
					# A plausible stale sample and an implausible current-generation jump.
					net._rpc_submit_player_pose.rpc_id(1, 4, Vector3(0.0, 0.0, 0.25), 0.0, true, true, 0,
						false, false, false, 0.0, false, 0.0, false)
					net._rpc_submit_player_pose.rpc_id(1, 5, Vector3(100.0, 0.0, 0.0), 0.0, true, true, 0,
						false, false, false, 0.0, false, 0.0, false)
		await create_timer(0.05).timeout
	var ok: bool = applied_epoch and received_poses > 80 and not invalid_pose and saw_powered and saw_unpowered and saw_optics and saw_flash and (host or received_batches > 80)
	print("T37 ", "host" if host else "guest", " poses=", received_poses,
		" batches=", received_batches, " committed=", applied_epoch, " invalid_pose=", invalid_pose, " pass=", ok)
	quit(0 if ok else 1)


func _commit_received(_token: int, _spawn_points: Dictionary, _server_time: float) -> void:
	applied_epoch = true


func _batch_received(_sequence: int, _states: Array) -> void:
	received_batches += 1


func _pose_received(peer_id: int, _stamp: int, position: Vector3, _yaw: float, _flashlight: bool,
		_moving: bool, _tool: int, _sneaking: bool, _battery: bool, _ore: bool, _ore_fill: float,
		_slag: bool, _slag_fill: float, _backpack: bool, suit_powered: bool,
		_patch_progress: float, _suit_leaking: bool, _helping: bool) -> void:
	if peer_id == net.multiplayer.get_unique_id():
		return
	received_poses += 1
	saw_powered = saw_powered or suit_powered
	saw_unpowered = saw_unpowered or not suit_powered
	invalid_pose = invalid_pose or absf(position.x) >= 50.0 or position.z != 0.0
