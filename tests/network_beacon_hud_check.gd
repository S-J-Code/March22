extends SceneTree

var game: Variant
var net: Variant
var host: bool
var commits: int = 0
var done: bool = false
var stage: String = "startup"

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var args := OS.get_cmdline_user_args()
	host = args[0] == "host"
	net = root.get_node("Net")
	game = load("res://scenes/main.tscn").instantiate()
	root.add_child(game)
	create_timer(75.0).timeout.connect(func() -> void: finish(false))
	net.raid.commit_received.connect(func(_token: int, _spawns: Dictionary, _time: float) -> void: commits += 1)
	net.raid.proposal_received.connect(func(token: int, _loc: int, _lvl: int, _peers: Dictionary) -> void: net.raid.set_local_ready(token, true))
	var port := int(args[1])
	var err: int = net.host_session(port) if host else net.join_session("127.0.0.1", port)
	if err != OK:
		finish(false)
		return
	stage = "handshake"
	while not net.handshake_complete:
		await process_frame
	if host:
		game._on_start_new_game("__beacon_network_test", 424242)
		while game._is_transitioning or not game._session_active:
			await process_frame
		var slots: Array[Dictionary] = []
		game.save_manager.add_doppelganger(1, Vector3(18.0, 0.0, 8.0), slots)
		await create_timer(0.8).timeout
		game._enter_level_session(1)
	stage = "descent"
	while commits < 1 or game._is_transitioning or not game._gameplay_active:
		await process_frame
	var actor: Variant = game.player
	var beacon: Variant = game.lift_beacon
	var db: Variant = root.get_node("GameDB")
	actor.set_physics_process(false)
	actor.survival.set_process(false)
	actor.inventory.battery_slot.meta["charge"] = actor.inventory.get_battery_fill().y
	game._update_lift_beacon(0.0)
	beacon._set_mode(1)
	beacon._toggle()
	if host:
		stage = "true double"
		if game._live_doppelgangers.size() != 1:
			finish(false)
			return
		var zombie: Variant = game._live_doppelgangers[0]
		zombie.set_physics_process(false)
		zombie.global_position = actor.global_position + Vector3(20, 0, 10)
		var ordinary: Variant = game.world_manager.spawn_enemy_at(actor.global_position + Vector3(2, 0, 0), "ordinary_beacon_network", "player_zombie", 0, true)
		ordinary.set_physics_process(false)
		game._update_lift_beacon(0.0)
		if not beacon._enabled or beacon._arrow.text == "—" or not game._nearest_doppel_position(actor.global_position).is_equal_approx(zombie.global_position):
			finish(false)
			return
		print("BEACON host target reading=", beacon._distance.text)
		await create_timer(5.0).timeout
		zombie.take_damage(10000.0)
		stage = "double removed"
		await create_timer(3.0).timeout
		finish(game._live_doppelgangers.is_empty() and beacon._reading.text == db.t("BEACON_NO_DOPPEL"))
	else:
		stage = "host target received"
		while not game._remote_doppel_beacon.is_finite() or beacon._arrow.text == "—":
			await process_frame
		if not beacon._enabled or beacon._signal.value <= 0.0:
			finish(false)
			return
		print("BEACON guest target reading=", beacon._distance.text)
		var before: float = actor.inventory.get_battery_fill().x
		await create_timer(0.5).timeout
		if actor.inventory.get_battery_fill().x >= before:
			finish(false)
			return
		stage = "host target cleared"
		while game._remote_doppel_beacon.is_finite() or beacon._reading.text != db.t("BEACON_NO_DOPPEL"):
			await process_frame
		finish(beacon._arrow.text == "—" and beacon._signal.value == 0.0)

func finish(ok: bool) -> void:
	if done:
		return
	done = true
	print("BEACON ", "host" if host else "guest", " ", "PASS" if ok else "FAIL", " stage=", stage)
	quit(0 if ok else 1)
