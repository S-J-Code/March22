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
		game._on_start_new_game("__resource_forecast_network", 424242)
		while game._is_transitioning or not game._session_active:
			await process_frame
		await create_timer(1.0).timeout
		game._enter_level_session(1)
	stage = "descent"
	while commits < 1 or game._is_transitioning or not game._gameplay_active:
		await process_frame
	stage = "local HUD"
	var suit: Variant = game.player.survival
	var inv: Variant = game.player.inventory
	var hud: Variant = game.hotbar
	var db: Variant = root.get_node("GameDB")
	var format_script: Variant = load("res://scripts/ui/hotbar_ui.gd")
	if game.current_level != 1 or suit.safe_zone or hud.inventory != inv or hud.survival != suit:
		finish(false)
		return
	# Freeze the local simulation for deterministic forecast comparisons.
	suit.set_process(false)
	inv.o2_tank_slot.meta["charge"] = 70.0 if host else 30.0
	inv.battery_slot.meta["charge"] = 70.0 if host else 30.0
	inv.reset_battery_drain_history()
	inv.drain_equipped_battery(2.0 if host else 4.0)
	hud._refresh_forecasts()
	var expected_o2: String = db.t("HUD_ETA_FORMAT", "~%s") % format_script.format_forecast_time(inv.get_o2_fill().x / suit.get_o2_drain_per_second())
	var expected_battery: String = db.t("HUD_ETA_FORMAT", "~%s") % format_script.format_forecast_time(inv.get_battery_fill().x / inv.get_battery_drain_average_5s())
	var ok: bool = hud._o2_forecast_label.text == expected_o2 and hud._battery_forecast_label.text == expected_battery
	print("FORECAST ", "host" if host else "guest", " O2=", hud._o2_forecast_label.text, " battery=", hud._battery_forecast_label.text)
	if not host:
		var replacement: Dictionary = inv.o2_tank_slot.duplicate(true)
		replacement["item"] = db.make_item_data("o2_tank")
		replacement.meta["charge"] = 15.0
		inv.set_slot_direct("o2_tank", 0, replacement)
		inv.inventory_changed.emit()
		var after: String = db.t("HUD_ETA_FORMAT", "~%s") % format_script.format_forecast_time(15.0 / suit.get_o2_drain_per_second())
		ok = ok and hud._o2_forecast_label.text == after and after != expected_o2
		await create_timer(0.5).timeout
	else:
		await create_timer(2.0).timeout
		ok = ok and is_equal_approx(inv.get_o2_fill().x, 70.0)
	finish(ok)


func finish(ok: bool) -> void:
	if done:
		return
	done = true
	print("FORECAST ", "host" if host else "guest", " ", "PASS" if ok else "FAIL", " stage=", stage)
	quit(0 if ok else 1)
