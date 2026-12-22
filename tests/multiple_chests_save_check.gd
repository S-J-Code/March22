extends Node

const SLOT := "__multiple_chests_save_check"
var failures := 0
var game: Node
var view: SubViewport

func _check(ok: bool, label: String) -> void:
	print("PASS " if ok else "FAIL ", label)
	if not ok:
		failures += 1

func _chests() -> Array[BaseStationsImpl.BaseChest]:
	var result: Array[BaseStationsImpl.BaseChest] = []
	for station in game.base_world.get_all_stations():
		if station is BaseStationsImpl.BaseChest:
			result.append(station)
	return result

func _deposit(chest: BaseStationsImpl.BaseChest, id: String, count: int, slot: int, meta: Dictionary = {}) -> void:
	var inv: InventoryComponent = game.player.inventory
	inv.set_slot_direct("backpack", 0, {"item": GameDB.make_item_data(id), "count": count, "meta": meta})
	_check(inv.move_slot_to_loot(chest, "backpack", 0, count, slot), "deposit " + id + " into " + chest.network_station_key)
	_check(inv.get_slot("backpack", 0).get("item") == null, "deposit removes source exactly once")

func _build() -> BaseStationsImpl.BaseChest:
	var ctrl: BaseBuildController = game.build_controller
	game.player.inventory.set_slot_direct("backpack", 0, {"item": GameDB.make_item_data("ore_korit"), "count": 5, "meta": {}})
	ctrl.set_build_mode(true)
	ctrl.select_blueprint("bp_chest")
	var target := Vector3.INF
	for z in range(-6, 3):
		for x in range(-5, 6):
			var pos := Vector3(x, 0, z)
			if ctrl._validate_geometry(pos, ctrl._selected_bp, 0):
				target = pos
				break
		if target.is_finite():
			break
	if not target.is_finite():
		_check(false, "valid build location")
		return null
	ctrl._snapped_pos = target
	var feedback: Array[String] = []
	var receive := func(msg: String, _error: bool) -> void: feedback.append(msg)
	ctrl.build_feedback.connect(receive)
	var built := ctrl.try_confirm_placement()
	ctrl.build_feedback.disconnect(receive)
	if not built:
		print("BUILD_FEEDBACK ", feedback)
	ctrl.set_build_mode(false)
	_check(built, "build chest using placement controller")
	return _chests().back() if built else null

func _matches(chest: BaseStationsImpl.BaseChest, slot: int, id: String, count: int, meta: Dictionary = {}) -> bool:
	var sd := chest.get_loot_slot(slot)
	var item := sd.get("item") as ItemData
	return item != null and item.id == id and int(sd.get("count", 0)) == count and sd.get("meta", {}) == meta

func _verify_contents(second_count: int = 3, guest_deposit: bool = false) -> void:
	var chests := _chests()
	_check(chests.size() == 3, "three independent chests restored")
	if chests.size() != 3:
		return
	_check(game.base_world.chest == chests[0] and chests[0].is_primary_chest, "starter chest is the canonical primary")
	_check(not chests[1].is_primary_chest and not chests[2].is_primary_chest, "built chests are not primary")
	_check(_matches(chests[0], 4, "ore_lumit", 7), "starter loot survives")
	_check(_matches(chests[1], 9, "ore_vyaznik", second_count), "second chest loot survives")
	if guest_deposit:
		_check(_matches(chests[1], 10, "ore_vyaznik", 1), "guest deposit survives in second chest")
	_check(_matches(chests[2], 17, "battery", 1, {"charge": 47.0, "max_charge": 100.0}), "third chest battery metadata survives")
	_check(chests[0].get_loot_slot(9).get("item") == null and chests[1].get_loot_slot(4).get("item") == null and chests[2].get_loot_slot(4).get("item") == null, "contents are not duplicated or merged")
	for chest in chests:
		print("CHEST ", chest.network_station_key, " primary=", chest.is_primary_chest, " used=", chest._get_status_suffix())

func _ready() -> void:
	get_tree().create_timer(60.0).timeout.connect(func() -> void: get_tree().quit(1))
	view = SubViewport.new()
	view.size = Vector2i(1280, 720)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(view)
	game = preload("res://scenes/main.tscn").instantiate()
	view.add_child(game)
	var args := OS.get_cmdline_user_args()
	if "--guest" in args:
		_check(Net.join_session("127.0.0.1", 24899) == OK, "guest connects")
		for i in range(200):
			if Net.handshake_complete and game.base_world != null and not Net.client_chest_world_id.is_empty():
				break
			await get_tree().create_timer(0.05).timeout
		if game.base_world == null or _chests().size() != 3:
			_check(false, "guest receives all three chests")
			get_tree().quit(1)
			return
		_verify_contents()
		var extra := _chests()[1]
		var start: Vector3 = game.player.global_position
		var target := extra.global_position + Vector3(0.0, 0.9, 1.1)
		var steps := maxi(1, ceili(start.distance_to(target) / 0.5))
		for i in range(1, steps + 1):
			game.player.global_position = start.lerp(target, float(i) / steps)
			await get_tree().create_timer(0.08).timeout
		await get_tree().create_timer(0.5).timeout
		Net.base_chest_transaction_result_received.connect(func(_request: int, accepted: bool, _snapshot: Dictionary, _revision: int, reason: String) -> void: print("GUEST_TX ", accepted, " ", reason))
		var inv: InventoryComponent = game.player.inventory
		inv.set_slot_direct("belt", 0, {"item": GameDB.make_item_data("ore_vyaznik"), "count": 1, "meta": {}})
		var request_id: int = Net.request_base_chest_transaction({
			"type": "chest_deposit", "station_key": extra.network_station_key, "revision": Net.base_chest_revision,
			"source_container": "belt", "source_index": 0, "source_count_before": 1, "target_slot": 10,
			"item_id": "ore_vyaznik", "count": 1, "meta": {},
		})
		_check(request_id > 0, "guest requests deposit into second chest")
		for i in range(200):
			if _matches(extra, 10, "ore_vyaznik", 1) and Net.get_unresolved_base_chest_transactions().is_empty():
				break
			await get_tree().create_timer(0.05).timeout
		_verify_contents(3, true)
		_check(inv.get_slot("belt", 0).get("item") == null and Net.get_unresolved_base_chest_transactions().is_empty(), "guest transaction settled exactly once")
		print("MULTI_CHEST_GUEST ", "PASS" if failures == 0 else "FAIL", " failures=", failures)
		Net.leave_session()
		get_tree().quit(0 if failures == 0 else 1)
		return
	if "--host" in args:
		_check(Net.host_session(24899 if "--peer" in args else 0) == OK, "started ENet host")
	if "--read" in args:
		game._on_load_game(SLOT)
		await get_tree().create_timer(3.0).timeout
		var count := 4 if "--expectchanged" in args else 3
		_verify_contents(count, "--expectguest" in args)
		if "--mutate" in args:
			_deposit(_chests()[1], "ore_vyaznik", 1, 9)
			count = 4
		# Save and return to the menu through the same path as the player, then load again.
		game._on_save_and_menu_requested()
		await get_tree().process_frame
		game._on_load_game(SLOT)
		await get_tree().create_timer(3.0).timeout
		_verify_contents(count, "--expectguest" in args)
		if "--legacy" in args:
			# Recreate the old solo format in a separate, new test-only world.
			var legacy: Dictionary = game.save_manager.data.duplicate(true)
			var legacy_stations: Dictionary = legacy["base_stations"]
			legacy_stations["base_chest"] = legacy_stations["extra_chests"][_chests()[2].network_station_key]
			legacy_stations.erase("extra_chests")
			legacy["world_id"] = SaveManager.make_world_id()
			game._reset_to_main_menu(false)
			await get_tree().process_frame
			game.save_manager.current_slot = SLOT + "_legacy"
			game.save_manager.data = legacy
			_check(game.save_manager.save_game(), "old-format fixture written")
			game._on_load_game(SLOT + "_legacy")
			await get_tree().create_timer(3.0).timeout
			var chests := _chests()
			_check(chests.size() == 3 and game.base_world.chest == chests[0], "legacy buildings and primary restored")
			_check(_matches(chests[2], 17, "battery", 1, {"charge": 47.0, "max_charge": 100.0}), "old surviving snapshot stays with the last chest")
			_check(chests[0].get_loot_slot(17).get("item") == null and chests[1].get_loot_slot(17).get("item") == null, "legacy snapshot is not duplicated")
			_deposit(chests[0], "ore_lumit", 7, 4)
			game._on_save_and_menu_requested()
			await get_tree().process_frame
			game._on_load_game(SLOT + "_legacy")
			await get_tree().create_timer(3.0).timeout
			chests = _chests()
			_check(_matches(chests[0], 4, "ore_lumit", 7) and _matches(chests[2], 17, "battery", 1, {"charge": 47.0, "max_charge": 100.0}), "legacy save upgrades to independent chest format")
	else:
		game._on_start_new_game(SLOT, 424242)
		await get_tree().create_timer(3.0).timeout
		var first: BaseStationsImpl.BaseChest = game.base_world.chest
		_deposit(first, "ore_lumit", 7, 4)
		var second := _build()
		if second == null:
			get_tree().quit(1)
			return
		_deposit(second, "ore_vyaznik", 3, 9)
		await get_tree().physics_frame
		await get_tree().physics_frame
		var third := _build()
		if third == null:
			get_tree().quit(1)
			return
		_deposit(third, "battery", 1, 17, {"charge": 47.0, "max_charge": 100.0})
		_verify_contents()
		if "--peer" in args:
			_check(game._save_all_state(), "host initial save")
			print("MULTI_CHEST_HOST_READY")
			for i in range(300):
				if _matches(second, 10, "ore_vyaznik", 1):
					break
				await get_tree().create_timer(0.1).timeout
			_verify_contents(3, true)
			await get_tree().create_timer(1.0).timeout
		game._on_save_and_menu_requested()
		_check(game.save_manager.has_save(SLOT), "save written to disk")
	print("MULTI_CHEST ", "PASS" if failures == 0 else "FAIL", " failures=", failures)
	game._unload_current_location()
	await get_tree().process_frame
	get_tree().quit(0 if failures == 0 else 1)
