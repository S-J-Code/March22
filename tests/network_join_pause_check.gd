extends SceneTree

const PAUSE_MS: int = 11000

var _net: Node
var _waiting_seen: bool
var _verified_seen: bool
var _connected_msec: int


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_net = root.get_node("Net")
	if "--host" in OS.get_cmdline_user_args():
		_net.peer_joined.connect(_pause_before_handshake, CONNECT_ONE_SHOT)
		if _net.host_session() != OK:
			quit(2)
			return
		_net.set_authoritative_location_state(0, 0)
		print("JOIN PAUSE LISTENING")
		await create_timer(28).timeout
		quit()
		return

	var game: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(game)
	var notice: Label = game.save_menu.get("_notice") as Label
	var db: Node = root.get_node("GameDB")
	_net.connection_status_changed.connect(func(status: String) -> void:
		if status == "connected":
			_connected_msec = Time.get_ticks_msec()
			_waiting_seen = notice.text == db.t("NET_VERIFYING", "")
		if status == "handshake_ok":
			_verified_seen = notice.text == db.t("NET_WAITING_FOR_HOST_START", ""))
	game.call("_on_network_join_requested", "127.0.0.1")
	var connecting: bool = notice.text == db.t("NET_CONNECTING_WAIT", "") % ["127.0.0.1", _net.DEFAULT_PORT, _net.HANDSHAKE_TIMEOUT_MS / 1000.0]
	var deadline: int = Time.get_ticks_msec() + 26000
	while not _net.handshake_complete and _net.mode == NetUtil.MODE_CLIENT and Time.get_ticks_msec() < deadline:
		await create_timer(0.05).timeout
	var waited: int = Time.get_ticks_msec() - _connected_msec
	if not _net.handshake_complete or not connecting or not _waiting_seen or not _verified_seen or waited < 5000:
		push_error("Join did not survive the pause or did not show all wait states. status=%s elapsed=%d connecting=%s verifying=%s ready=%s" %
			[_net.session_status, waited, connecting, _waiting_seen, _verified_seen])
		quit(1)
		return
	print("JOIN PAUSE PASS, handshake waited %d ms" % waited)
	quit()


func _pause_before_handshake(_peer_id: int) -> void:
	OS.delay_msec(PAUSE_MS)
