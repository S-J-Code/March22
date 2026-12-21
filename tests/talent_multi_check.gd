extends SceneTree

var game: Variant
var net: Variant
var role := ""
var index := 0
var states := {}
var plans := [[1000000, 320000, 320000], [320000, 1000000, 320000]]
var port := 32871

func uuid_for(i: int) -> String:
	return "12345678-1234-4123-8123-123456789ab%d" % i

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 3:
		quit(2)
		return
	role = args[0]
	index = int(args[1])
	port = int(args[2])
	if port == 32872:
		plans[1] = [320000, 320000, 1000000]
	game = load("res://scenes/main.tscn").instantiate()
	root.add_child(game)
	net = root.get_node("Net")
	game.save_manager.create_new_game("talent_multi", 123)
	game._session_active = true
	game._is_transitioning = false
	game.talents.enter_area()
	net.local_uuid = uuid_for(index)
	if role == "host":
		for i in [1, 2]:
			game.save_manager.guest_profiles[uuid_for(i)] = {"player_stats": {"schema_version": 2, "invested": [0,0,0], "free_milli": 1700000, "earned_milli": 1700000, "revision": 0}}
		net.handshake_succeeded.connect(on_handshake)
		if net.host_session(port) != OK:
			quit(2)
			return
	else:
		if port == 32872 and index == 2:
			net.talent_update.disconnect(game.talents._receive)
			net.talent_update.connect(craft_disconnect)
		if net.join_session("127.0.0.1", port) != OK:
			quit(2)
			return
	for tick in 600:
		await create_timer(0.05).timeout
		if role == "host":
			if host_step():
				print("PASS multi host")
				# Allow reliable death snapshots to reach both guests.
				await create_timer(1.0).timeout
				quit()
				return
		else:
			if guest_step():
				print("PASS multi guest ", index)
				await create_timer(1.5).timeout
				quit()
				return
	print("FAIL multi timeout ", role, " ", index, " states ", states, " stats ", game.player.stats.get_save_data())
	quit(1)

func on_handshake(peer: int) -> void:
	var id: String = net.talent_uuid(peer)
	var profile: Dictionary = game.save_manager.guest_profiles.get(id, {})
	if profile.has("player_stats"):
		net.send_talents(peer, profile.player_stats, "xp")

func host_step() -> bool:
	if port == 32872 and game.save_manager.guest_profiles[uuid_for(2)].player_stats.get("crafts", 0) == 1:
		states.craft_done = true
	if net.handshake_peers.size() != 2:
		if not states.has("craft_done"):
			return false
	var peers := {}
	for peer in net.handshake_peers:
		peers[net.talent_uuid(peer)] = peer
	for i in [1, 2]:
		var id := uuid_for(i)
		if not peers.has(id) and not states.has("craft_done"):
			return false
		var snap: Dictionary = game.save_manager.guest_profiles[id].player_stats
		if snap.get("revision", 0) < 1:
			return false
	if not states.has("raid"):
		for i in [1, 2]:
			var id := uuid_for(i)
			var before: Dictionary = game.save_manager.guest_profiles[id].player_stats.duplicate(true)
			game.talents.command(peers[id], "allocate", 0, plans[i - 1])
			assert(game.save_manager.guest_profiles[id].player_stats == before)
		# Unknown senders must never change either player's progression.
		game.talents.command(999999, "allocate", 0, plans[0])
		game.current_location = 2
		game.current_level = 5
		game.talents.enter_area()
		states.raid = true
		for i in [1, 2]:
			net.send_enemy_kill_xp(peers[uuid_for(i)], "cave_mite", 25)
		return false
	for i in [1, 2]:
		var snap: Dictionary = game.save_manager.guest_profiles[uuid_for(i)].player_stats
		if snap.get("revision", 0) < 3:
			return false
		assert(snap.free_milli == 61000)
		assert(snap.invested == plans[i - 1])
	if port == 32872:
		var profile: Dictionary = game.save_manager.guest_profiles[uuid_for(2)]
		assert(profile.player_stats.crafts == 1 and not profile.player_stats.last_craft.is_empty())
		assert(not profile.get("player_inventory", {}).is_empty())
		# Reload the host slot to verify the result survives the disconnect.
		assert(game.save_manager.load_game("talent_multi"))
		var restored: Dictionary = game.save_manager.guest_profiles[uuid_for(2)]
		assert(restored.player_stats.last_craft == profile.player_stats.last_craft)
		var loader: Variant = game.save_manager
		var original_profile: Dictionary = loader.player_profile
		var bag: Variant = load("res://scripts/inventory/inventory_component.gd").new()
		loader.player_profile = restored
		loader.restore_player_inventory(bag)
		assert(bag.count_item_id("flare") == 1)
		bag.free()
		loader.player_profile = original_profile
		return true
	if not states.has("dead"):
		for i in [1, 2]:
			var id := uuid_for(i)
			var before: Dictionary = game.save_manager.guest_profiles[id].player_stats.duplicate(true)
			game._on_guest_profile_received(game.save_manager.data.world_id, id, {"player_stats": {"xp": 9999}})
			assert(game.save_manager.guest_profiles[id].player_stats == before)
			game.talents.death(peers[id])
			var after: Dictionary = game.save_manager.guest_profiles[id].player_stats
			assert(after.free_milli == 0 and after.invested[i - 1] == 750000)
		states.dead = true
	return true

func guest_step() -> bool:
	var st: Variant = game.player.stats
	var phase := int(states.get("phase", 0))
	if phase == 0 and st.free_milli == 1700000 and not game.talents.waiting:
		st.allocation_requested.emit(plans[index - 1], st.revision)
		states.phase = 1
	elif phase == 1 and st.free_milli == 61000:
		game.current_location = 2
		game.current_level = 5
		game.talents.enter_area()
		var bag: Variant = game.player.inventory
		bag.reset_to_starter()
		if port == 32872 and index == 2:
			bag.clear_all_slots()
			var db: Variant = root.get_node("GameDB")
			bag.add_item(db.make_item_data("torn_cloth"), 1)
			bag.add_item(db.make_item_data("bat_wing"), 2)
			st.craft_requested.emit("flare")
			game.talents._process(5.1)
			states.phase = 2
			return false
		if index == 1:
			var db: Variant = root.get_node("GameDB")
			bag.set_slot_direct("backpack_equip", 0, {"item": db.make_item_data("backpack_exoframe"), "count": 1, "meta": {}})
			bag.inventory_changed.emit()
		st.ability_requested.emit()
		if index == 2:
			game.talents._process(1.1)
		states.phase = 2
	elif phase == 2 and st.penalized:
		assert(st.invested[index - 1] == 750000 and st.free_milli == 0)
		return true
	elif port == 32872 and index == 1 and phase == 2 and st.revision >= 3:
		return true
	return false

func craft_disconnect(snapshot: Dictionary, action: String, payload: Array) -> void:
	if action == "flare":
		# Drop the connection before TalentSession applies the craft locally.
		assert(snapshot.crafts == 1 and not snapshot.last_craft.is_empty())
		net.leave_session()
		print("PASS craft disconnect before owner apply")
		quit()
	else:
		game.talents._receive(snapshot, action, payload)
