extends Node

const PORT: int = 24938
var received_target: bool = false
var received_empty: bool = false


func _ready() -> void:
	Net.doppel_beacon_received.connect(_on_beacon)
	_run.call_deferred()


func _run() -> void:
	var host: bool = OS.get_cmdline_user_args().has("--host")
	if host:
		Net.local_uuid = "87654321-1234-4123-8123-123456789abc"
		Net.handshake_rejected.connect(func(_peer: int, reason: String): print("BEACON rejected ", reason))
		Net.handshake_succeeded.connect(_on_host_handshake)
		if Net.host_session(PORT) != OK:
			get_tree().quit(1)
			return
		Net.set_authoritative_location_state(0, 0)
	else:
		Net.handshake_rejected.connect(func(_peer: int, reason: String): print("BEACON rejected ", reason))
		Net.local_uuid = "12345678-1234-4123-8123-123456789abc"
		if Net.join_session("127.0.0.1", PORT) != OK:
			get_tree().quit(1)
			return
	await get_tree().create_timer(15.0).timeout
	if host:
		get_tree().quit(1)
	elif not (received_target and received_empty):
		print("BEACON FAIL timeout")
		get_tree().quit(1)


func _on_host_handshake(peer_id: int) -> void:
	_send_test.call_deferred(peer_id)


func _send_test(peer_id: int) -> void:
	for i in range(10):
		Net.send_doppel_beacon(peer_id, 2, Vector3(12, 3, -7))
		await get_tree().create_timer(0.1).timeout
	for i in range(10):
		Net.send_doppel_beacon(peer_id, 2, Vector3.INF)
		await get_tree().create_timer(0.1).timeout


func _on_beacon(level: int, target: Vector3) -> void:
	if level != 2:
		return
	if target.is_equal_approx(Vector3(12, 3, -7)):
		received_target = true
	elif not target.is_finite():
		received_empty = true
	if received_target and received_empty:
		print("BEACON PASS")
		get_tree().quit()
