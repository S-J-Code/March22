extends SceneTree

var main: Variant
var net: Variant
var stage := "startup"
var host := false
var commits := 0
var finished := false

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var args := OS.get_cmdline_user_args()
	host = args[0] == "host"
	net = root.get_node("Net")
	# Fix the death-loot roll so the fixture always includes backpack contents.
	if host:
		net.player_death_report_received.connect(func(_peer: int, _pos: Vector3, _loc: int, _lvl: int, _inv: Dictionary, _id: String) -> void: seed(39))
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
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
		main._on_start_new_game("__doppel_network_test", 777001)
		while main._is_transitioning:
			await process_frame
		await create_timer(0.8).timeout
		main._enter_level_session(1)
	stage = "first descent"
	while commits < 1:
		await process_frame
	if host:
		await host_cycle()
	else:
		await guest_cycle()

func host_cycle() -> void:
	stage = "guest death"
	while net.confirmed_death_peers.is_empty():
		await process_frame
	var records: Array = main.save_manager.get_doppelgangers_for_level(1)
	if records.size() != 1 or int(main._entity_view().power) != 10 or int(records[0].entity_death.gain) != 10:
		finish(false)
		return
	var key: String = records[0].spawn_key
	var death_id: String = records[0].entity_death.id
	var dead_peer: int = net.confirmed_death_peers.keys()[0]
	await create_timer(0.5).timeout
	stage = "return to base"
	main._enter_level_session(0)
	while commits < 2:
		await process_frame
	await create_timer(0.5).timeout
	stage = "return to mine"
	main._enter_level_session(1)
	while commits < 3:
		await process_frame
	stage = "replayed death after respawn"
	net._queue_player_death_report(dead_peer, Vector3.ZERO, 2, 1, {}, death_id)
	await process_frame
	if net.confirmed_death_peers.has(dead_peer) or int(main._entity_view().power) != 10:
		finish(false)
		return
	var zombies: Array = main._live_doppelgangers
	if zombies.size() != 1 or zombies[0].spawn_key != key:
		finish(false)
		return
	var zombie: Variant = zombies[0]
	await create_timer(1.5).timeout
	zombie.take_damage(1000.0)
	stage = "host corpse emptied"
	while zombie.has_any_loot():
		await process_frame
	await create_timer(0.75).timeout
	finish(main.save_manager.get_doppelgangers_for_level(1).is_empty() and int(main._entity_view().power) == 3)

func guest_cycle() -> void:
	var inv: Variant = main.player.inventory
	var db: Variant = root.get_node("GameDB")
	inv.clear_all_slots()
	inv.set_slot_direct("backpack_equip", 0, {"item": db.make_item_data("backpack_basic"), "count": 1, "meta": {}})
	inv.set_slot_direct("ore_canister", 0, {"item": db.make_item_data("ore_canister"), "count": 1, "meta": {}})
	for i in range(inv.get_backpack_capacity()):
		inv.set_slot_direct("backpack", i, {"item": db.make_item_data("flare"), "count": 2, "meta": {}})
	var suit: Variant = main.player.survival
	suit.oxygen = 0.0
	suit.suffocation_timer = suit.SUFFOCATION_GRACE + 0.1
	suit._process(0.02)
	stage = "owner death and kit"
	while not main._is_player_dead or inv.hand_right_slot.get("item") == null:
		await process_frame
	if inv.backpack_equip_slot.get("item") != null or inv.hand_right_slot.item.id != "pickaxe_hatchet" \
			or int(main._entity_view().power) != 10 or not main._pending_entity_wake:
		finish(false)
		return
	stage = "respawn"
	while commits < 2:
		await process_frame
	if main._is_player_dead or main.current_level != 0 or int(main._entity_view().power) != 10:
		finish(false)
		return
	while commits < 3:
		await process_frame
	stage = "replicated living double"
	var zombie: Variant
	while zombie == null:
		for enemy in get_nodes_in_group("enemies"):
			if enemy.enemy_id == "player_zombie":
				zombie = enemy
		await process_frame
	stage = "replicated corpse"
	while not is_instance_valid(zombie) or not zombie.is_dead():
		for corpse in get_nodes_in_group("lootable_corpses"):
			if corpse.enemy_id == "player_zombie":
				zombie = corpse
		await process_frame
	main.player.global_position = zombie.global_position + Vector3.UP
	await create_timer(0.6).timeout
	stage = "corpse snapshot"
	main._on_corpse_loot_requested(zombie)
	var win: Variant = main.network_corpse_loot_window
	while win.corpse_revision < 0:
		await process_frame
	stage = "transfers"
	var flares := 0
	for slot in win.corpse_slots:
		if slot.get("item_id") == "flare":
			flares += int(slot.count)
	if flares == 0:
		finish(false)
		return
	print("recovering flares=", flares)
	win._on_take_all_pressed()
	while win.visible:
		await process_frame
	finish(inv.count_item_id("flare") == flares and inv.backpack_equip_slot.get("item") != null and inv.backpack_equip_slot.item.id == "backpack_basic" and inv.count_item_id("ore_canister") == 1 and int(main._entity_view().power) == 3)

func finish(ok: bool) -> void:
	if finished:
		return
	finished = true
	print("DOPPEL ", "host" if host else "guest", " stage=", stage, " pass=", ok)
	quit(0 if ok else 1)
