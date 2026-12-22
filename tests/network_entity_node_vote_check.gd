extends SceneTree

var main: Variant
var net: Variant
var host: bool
var finished := false
var answers := 0


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	var args := OS.get_cmdline_user_args()
	host = args[0] == "host"
	net = root.get_node("Net")
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	create_timer(35.0).timeout.connect(func() -> void: finish(false))
	if not host:
		net.entity_node_vote_requested.connect(on_vote)
	var err: int = net.host_session(int(args[1])) if host else net.join_session("127.0.0.1", int(args[1]))
	if err != OK:
		finish(false)
		return
	while not net.handshake_complete:
		await process_frame
	if host:
		main._on_start_new_game("__entity_node_vote_test", 777003)
		while main._is_transitioning or not main._session_active:
			await process_frame
		while net.handshake_peers.is_empty():
			await process_frame
		await create_timer(0.5).timeout
		# A synthetic node near the host isolates the vote from terrain generation.
		main.set_process(false)
		main.current_location = 2
		main.current_level = 2
		var state: Dictionary = main.save_manager.data.entity
		var key := "2:strata"
		if not main.ENTITY_NODES.place(state, "strata", 2, main.player.global_position):
			finish(false)
			return
		main._on_entity_node_action(1, key, "destroy")
		if main._entity_node_vote.is_empty() or state.nodes[key].status != "available":
			finish(false)
			return
		while not main._entity_node_vote.is_empty():
			await process_frame
		if state.nodes[key].status != "available":
			finish(false)
			return
		main._on_entity_node_action(1, key, "destroy")
		while not main._entity_node_vote.is_empty():
			await process_frame
		var ok: bool = state.nodes[key].status == "destroyed"
		await create_timer(1.0).timeout
		finish(ok)


func on_vote(vote_id: int, _key: String, _action: String) -> void:
	answers += 1
	# Exercise the actual client RPC after the production dialog has opened.
	await create_timer(0.2).timeout
	net.answer_entity_node_vote(vote_id, answers > 1)
	if answers == 2:
		await create_timer(0.5).timeout
		finish(true)


func finish(ok: bool) -> void:
	if finished:
		return
	finished = true
	print("ENTITY_NODE_VOTE_NET ", "host" if host else "guest", " pass=", ok)
	quit(0 if ok else 1)
