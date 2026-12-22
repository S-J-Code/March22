extends SceneTree

var main: Variant
var net: Variant
var host: bool
var finished := false
var stage := "startup"


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	var args := OS.get_cmdline_user_args()
	host = args[0] == "host"
	net = root.get_node("Net")
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	create_timer(30.0).timeout.connect(func() -> void: finish(false))
	var err: int = net.host_session(int(args[1])) if host else net.join_session("127.0.0.1", int(args[1]))
	if err != OK:
		finish(false)
		return
	while not net.handshake_complete:
		await process_frame
	stage = "handshake"
	if host:
		main._on_start_new_game("__entity_finale_network_test", 777002)
		while main._is_transitioning or not main._session_active:
			await process_frame
		main.progression.max_unlocked_level = 5
		var state: Dictionary = main.save_manager.data.entity
		state.deepest_unlocked = 5
		state.minimum = 20
		state.power = 80
		state.stage = 4
		state["seals"] = {"strata": true}
		state.revision = int(state.revision) + 1
		main._publish_entity_view()
		stage = "await begin"
		await host_cycle(state)
	else:
		await guest_cycle()


func host_cycle(state: Dictionary) -> void:
	# Position the host's test avatar at the lift while exercising the real RPC.
	while (state.get("final_attempt", {}) as Dictionary).is_empty():
		place_guest_at_lift()
		await process_frame
	if int(state.final_attempt.power) != 80 or (state.final_attempt.threats as Array).has("strata"):
		finish(false)
		return
	state.power = 20
	state.stage = 1
	state.seals["reaper"] = true
	state.revision = int(state.revision) + 1
	main._publish_entity_view()
	stage = "await retreat"
	while not (state.get("final_attempt", {}) as Dictionary).is_empty():
		place_guest_at_lift()
		await process_frame
	while (state.get("final_attempt", {}) as Dictionary).is_empty():
		place_guest_at_lift()
		await process_frame
	stage = "second attempt"
	var attempt: Dictionary = state.final_attempt
	var ok := int(attempt.power) == 20 and not (attempt.threats as Array).has("reaper")
	await create_timer(1.0).timeout
	finish(ok)


func place_guest_at_lift() -> void:
	if main.network_player_spawner != null:
		for avatar in (main.network_player_spawner.get("avatars_by_peer") as Dictionary).values():
			avatar.target_position = main.base_world.elevator_pad.global_position


func guest_cycle() -> void:
	while not main._session_active or main.save_manager == null or main.save_manager.data.is_empty():
		await process_frame
	stage = "await snapshot"
	while main.base_world == null or main._is_transitioning \
			or int((main.save_manager.data.get("entity", {}) as Dictionary).get("deepest_unlocked", 1)) < 5:
		await process_frame
	main.player.global_position = main.base_world.elevator_pad.global_position
	# Allow the host to receive the position before the first request.
	await create_timer(1.0).timeout
	var state: Dictionary = main.save_manager.data.entity
	net.request_entity_final_action("begin", int(state.revision) - 1)
	await create_timer(0.4).timeout
	if not (state.get("final_attempt", {}) as Dictionary).is_empty():
		finish(false)
		return
	net.request_entity_final_action("begin", int(state.revision))
	stage = "await begin"
	while (state.get("final_attempt", {}) as Dictionary).is_empty():
		await process_frame
	while int(state.power) != 20:
		await process_frame
	if int(state.final_attempt.power) != 80 or (state.final_attempt.threats as Array).has("strata") \
			or not (state.final_attempt.threats as Array).has("reaper"):
		finish(false)
		return
	net.request_entity_final_action("retreat", int(state.final_attempt.id))
	stage = "await retreat"
	while not (state.get("final_attempt", {}) as Dictionary).is_empty():
		await process_frame
	await create_timer(0.5).timeout
	net.request_entity_final_action("begin", int(state.revision))
	stage = "await second attempt"
	while (state.get("final_attempt", {}) as Dictionary).is_empty():
		await process_frame
	finish(int(state.final_attempt.power) == 20 and not (state.final_attempt.threats as Array).has("reaper"))


func finish(ok: bool) -> void:
	if finished:
		return
	finished = true
	print("ENTITY_FINALE_NET ", "host" if host else "guest", " stage=", stage, " pass=", ok)
	quit(0 if ok else 1)
