extends SceneTree

var game: Variant
var net: Variant

func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	game = load("res://scenes/main.tscn").instantiate()
	root.add_child(game)
	net = root.get_node("Net")
	game.save_manager.create_new_game("talent_test", 123)
	game._session_active = true
	game._is_transitioning = false
	game.talents.enter_area()
	var args := OS.get_cmdline_user_args()
	if args.size() == 2:
		await _lan(args[0] == "host", int(args[1]))
		return
	var s: Variant = game.player.stats
	var inv: Variant = game.player.inventory
	var db: Variant = root.get_node("GameDB")
	var world: Node3D = load("res://scripts/world/world_manager.gd").new()
	root.add_child(world)
	var mite: Dictionary = db.get_enemy_def("cave_mite")
	for index in range(3):
		var distance: float = [25.0, 150.0, 300.0][index]
		var multiplier: float = [1.0, 1.25, 1.5][index]
		var enemy: Variant = world.call("spawn_enemy_at", Vector3(distance, 1, 0),
			"", "cave_mite", 0, true)
		assert(is_equal_approx(enemy.mine_ring_multiplier, multiplier))
		assert(is_equal_approx(enemy.health.health, mite.max_health * multiplier))
		assert(is_equal_approx(enemy.health.max_health, mite.max_health * multiplier))
		assert(is_equal_approx(enemy.attack.integrity_damage, mite.integrity_damage * multiplier))
		assert(is_equal_approx(enemy.attack.breach_chance, mite.breach_chance * multiplier))
	world.free()
	s.load_save_data({"xp": 12, "strength": 3, "agility": 2, "endurance": 2})
	assert(s.free_milli == 102000)
	s.load_save_data({"xp": 12, "strength": 3, "agility": 2, "endurance": 2}, true)
	assert(s.legacy_pool == 90000 and s.free_milli == 12000)
	s.penalize()
	s.load_save_data(s.get_save_data(), true)
	s.set_area("base")
	assert(s.free_milli == 67500 and s.legacy_pool == 0)
	s.load_save_data({})
	game.current_location = 2
	game.current_level = 1
	game.talents.enter_area()
	game.player._award_dig_xp(1000.0, {})
	game._on_enemy_killed("cave_mite", 25)
	assert(s.free_milli == 1000 and s.reward_remainder == -400)
	assert(not s.allocate([1000, 0, 0], s.revision))
	game.current_location = 0
	game.talents.enter_area()
	s.load_save_data({"xp": 1700})
	game.character_window.open_window()
	game.character_window.show_stats_tab()
	var panel: Variant = game.character_window.talent_panel
	panel._add(true)
	assert(panel.plan[0] == 20000)
	# Example from docs/PLAYER_TALENTS.html. Strength needs 10 XP in Agility.
	s.load_save_data({"schema_version":2, "invested":[960000,310000,400000], "free_milli":150000})
	panel.reset()
	panel._add(true)
	assert(panel.plan == s.invested and panel.confirm.disabled)
	panel._increase(0, true)
	assert(panel.plan == [1000000,320000,400000] and s.free_milli == 150000)
	assert(panel.status.text == "100 XP" and panel.values[3].text == "+50 XP")
	assert(panel.risk.text.count("\n") == 1 and panel.risk.text.contains("430"))
	assert(panel.detail.text.contains(db.t("TAL_AFTER_APPLY")))
	panel.undo.pressed.emit()
	assert(panel.plan == s.invested and panel.confirm.disabled)
	panel.amount.text = "0,001"
	panel._add(false)
	assert(panel.plan[0] == 960001)
	s.load_save_data({"xp":1700})
	panel.reset()
	game.character_window.close_window()
	s.allocation_requested.emit([1000000, 320000, 320000], s.revision)
	assert(s.perk() == "strength" and s.free_milli == 60000)
	assert(game.save_manager.load_game("talent_test"))
	s.load_save_data(game.save_manager.player_profile.player_stats)
	assert(s.perk() == "strength")
	game.current_location = 2
	game.current_level = 4
	game.talents.enter_area()
	inv.reset_to_starter()
	var frame: Variant = db.make_item_data("backpack_exoframe")
	assert(inv.can_accept_in_container("backpack_equip", frame))
	inv.set_slot_direct("backpack_equip", 0, {"item":frame, "count":1, "meta":{}})
	inv.inventory_changed.emit()
	assert(s.frame_active() and inv.get_backpack_capacity() == 27)
	var key := InputEventKey.new()
	key.physical_keycode = KEY_T
	key.pressed = true
	game.player._unhandled_input(key)
	assert(s.boost_until > Time.get_ticks_msec())
	game.talents.death(1)
	game.talents.death(1)
	assert(s.free_milli == 0 and s.invested == [750000,240000,240000] and inv.frame_locked())
	s.load_save_data({"schema_version":2,"invested":[320000,1000000,320000]})
	inv.reset_to_starter()
	s.ability_requested.emit()
	game.talents._process(1.1)
	assert(s.cooldown_until > Time.get_ticks_msec())
	s.load_save_data({"schema_version":2,"invested":[320000,320000,1000000]})
	panel.reset()
	assert(panel.selected == 2 and panel.recipes.visible and not panel.controls.visible)
	assert(panel.zone_picker.disabled and panel.confirm.disabled)
	inv.clear_all_slots()
	inv.add_item(db.make_item_data("torn_cloth"), 3)
	inv.add_item(db.make_item_data("bat_wing"), 6)
	for j in range(3):
		s.craft_requested.emit("flare")
		game.talents._process(5.1)
	assert(inv.count_item_id("flare") == 2 and s.crafts == 2)
	s.set_area("base")
	s.load_save_data({"xp":2250})
	panel.reset()
	panel.plan = [750000,750000,750000]
	panel.refresh()
	panel._submit()
	assert(s.free_milli == 2250000 and panel.confirm_specialization_loss)
	print("PASS talent solo")
	quit()


func _lan(host: bool, port: int) -> void:
	net.local_uuid = "12345678-1234-4123-8123-123456789ab1" if host else "12345678-1234-4123-8123-123456789ab2"
	net.connection_status_changed.connect(func(status: String) -> void: print(status))
	if host:
		game.save_manager.guest_profiles["12345678-1234-4123-8123-123456789ab2"] = {"player_stats":{"schema_version":2, "invested":[0,0,0], "free_milli":1700000, "earned_milli":1700000, "revision":0}}
		net.handshake_succeeded.connect(func(peer: int) -> void:
			var id: String = net.talent_uuid(peer)
			net.send_talents(peer, game.save_manager.guest_profiles[id].player_stats, "xp")
		)
	var err: int = net.host_session(port) if host else net.join_session("127.0.0.1", port)
	assert(err == OK)
	var phase := 0
	var branch := port % 3
	var plan := [320000,320000,320000]
	plan[branch] = 1000000
	for i in range(240):
		await create_timer(0.05).timeout
		if i % 40 == 0:
			print("phase ", phase, " active ", game._session_active, " xp ", game.player.stats.free_milli, " peers ", net.handshake_peers)
		if host and not net.handshake_peers.is_empty():
			var peer: int = net.handshake_peers.keys()[0]
			var uuid: String = net.talent_uuid(peer)
			if phase == 0:
				phase = 1
			if phase == 1 and game.save_manager.guest_profiles[uuid].player_stats.get("revision",0) == 1:
				game.current_location = 2
				game.current_level = 5
				game.talents.enter_area()
				net.send_enemy_kill_xp(peer, "cave_mite", 25, 1.5)
				phase = 2
			elif phase == 2:
				var snapshot: Dictionary = game.save_manager.guest_profiles[uuid].player_stats
				assert(snapshot.free_milli == 61000)
				assert(snapshot.reward_remainder == 163)
				if snapshot.revision < 3:
					continue
				if branch == 2:
					assert(snapshot.crafts == 1 and not snapshot.last_craft.is_empty())
				else:
					assert(snapshot.ready_at > Time.get_unix_time_from_system())
				game._on_guest_profile_received(game.save_manager.data.world_id, uuid, {"player_stats":{"xp":9999}})
				assert(game.save_manager.guest_profiles[uuid].player_stats.revision == 3)
				game.talents.death(peer)
				assert(game.save_manager.guest_profiles[uuid].player_stats.free_milli == 0)
				await create_timer(0.5).timeout
				print("PASS talent host")
				quit()
				return
		elif not host:
			var st: Variant = game.player.stats
			if phase == 0 and st.free_milli == 1700000:
				st.allocation_requested.emit(plan, 0)
				phase = 1
			elif phase == 1 and st.free_milli == 61000 and not game._is_transitioning:
				game.current_location = 2
				game.current_level = 5
				game.talents.enter_area()
				var bag: Variant = game.player.inventory
				var db: Variant = root.get_node("GameDB")
				bag.reset_to_starter()
				if branch == 0:
					bag.set_slot_direct("backpack_equip", 0, {"item":db.make_item_data("backpack_exoframe"), "count":1, "meta":{}})
					bag.inventory_changed.emit()
				if branch == 2:
					bag.clear_all_slots()
					bag.add_item(db.make_item_data("torn_cloth"), 1)
					bag.add_item(db.make_item_data("bat_wing"), 2)
					st.craft_requested.emit("flare")
					game.talents._process(5.1)
				else:
					st.ability_requested.emit()
					game.talents._process(1.1)
				phase = 2
			elif phase == 2 and st.penalized:
				if branch == 2:
					assert(game.player.inventory.count_item_id("flare") == 1)
				else:
					assert(game.player.inventory.get_battery_fill().x <= 98.0)
				assert(st.invested[branch] == 750000 and st.free_milli == 0)
				print("PASS talent guest")
				quit()
				return
	print("FAIL timeout")
	quit(1)
