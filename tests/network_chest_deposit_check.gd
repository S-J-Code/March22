extends Node

const PORT: int = 24897
var game: Node


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	game = preload("res://scenes/main.tscn").instantiate()
	add_child(game)
	Net.connection_status_changed.connect(func(status: String): print("CHEST NET ", status))
	if "--host" in OS.get_cmdline_user_args():
		if Net.host_session(PORT) != OK:
			get_tree().quit(1)
			return
		game._on_start_new_game("network_deposit_check")
		for frame in range(120):
			if game.base_world != null:
				break
			await get_tree().process_frame
		if game.base_world == null:
			_fail("host base load")
			return
		for index in range(game.base_world.chest.get_loot_slot_count()):
			game.base_world.chest.set_loot_slot(index, game.player.inventory._empty_slot())
		game.base_world.chest.set_loot_slot(22, {"item": GameDB.make_item_data("ore_lumit"), "count": 1, "meta": {}})
		game.base_world.chest.set_loot_slot(20, {"item": GameDB.make_item_data("ore_valf"), "count": 8, "meta": {}})
		game.base_world.chest.set_loot_slot(23, {"item": GameDB.make_item_data("ore_lumit"), "count": 8, "meta": {}})
		game.base_world.chest.set_loot_slot(19, {"item": GameDB.make_item_data("ore_vyaznik"), "count": 1, "meta": {"test_marker": true}})
		var oxygen: BaseStationsImpl.OxygenGeneratorStation = game.base_world.spawn_built_entry({"bp_id": "bp_o2_gen", "x": 1.0, "z": -2.0, "rot_steps": 0})
		oxygen.reservoir_o2 = 0.0
		game.base_world.spawn_built_entry({"bp_id": "bp_ration_fab", "x": 2.0, "z": -2.0, "rot_steps": 0})
		game.base_world.spawn_built_entry({"bp_id": "bp_chest", "x": 3.0, "z": -2.0, "rot_steps": 0})
		game.base_world.chest.set_loot_slot(15, {"item": GameDB.make_item_data("ore_korit"), "count": 4, "meta": {}})
		game.base_world.chest.set_loot_slot(16, {"item": GameDB.make_item_data("ore_korit"), "count": 2, "meta": {}})
		game.base_world.chest.set_loot_slot(17, {"item": GameDB.make_item_data("ore_korit"), "count": 1, "meta": {}})
		game.base_world.chest.set_loot_slot(18, {"item": GameDB.make_item_data("ore_lumit"), "count": 2, "meta": {}})
		game.save_manager.capture_base_stations(game.base_world)
		print("CHEST HOST READY")
		await get_tree().create_timer(25.0).timeout
		get_tree().quit()
		return

	if Net.join_session("127.0.0.1", PORT) != OK:
		get_tree().quit(1)
		return
	for frame in range(240):
		if Net.handshake_complete and game.base_world != null and not Net.client_chest_world_id.is_empty():
			break
		await get_tree().create_timer(0.025).timeout
	if game.base_world == null:
		_fail("session load")
		return

	var inventory: InventoryComponent = game.player.inventory
	var item: ItemData = GameDB.make_item_data("flare")
	var chest: BaseStationsImpl.BaseChest = game.base_world.chest
	var slot: int = -1
	for index in range(chest.get_loot_slot_count()):
		if chest.get_loot_slot(index).get("item") == null:
			slot = index
			break
	if slot < 0 or inventory.belt_slots.is_empty():
		_fail("fixture slots")
		return
	for accepted in [true, false]:
		inventory.set_slot_direct("belt", 0, {"item": item, "count": 2, "meta": {}})
		var before: int = int(chest.get_loot_slot(slot).get("count", 0))
		var revision: int = Net.base_chest_revision if accepted else -1
		var request_id: int = Net.request_base_chest_transaction({
			"type": "chest_deposit", "item_id": item.id, "count": 2, "meta": {},
			"source_container": "belt", "source_index": 0, "source_count_before": 2,
			"target_slot": slot, "revision": revision
		})
		if request_id <= 0 or inventory.get_slot("belt", 0).get("item") != null:
			_fail("reservation before response")
			return
		for frame in range(240):
			if Net.get_unresolved_base_chest_transactions().is_empty():
				break
			await get_tree().create_timer(0.025).timeout
		var expected_source: int = 0 if accepted else 2
		var expected_chest: int = before + (2 if accepted else 0)
		if not Net.get_unresolved_base_chest_transactions().is_empty() \
				or int(inventory.get_slot("belt", 0).get("count", 0)) != expected_source \
				or int(chest.get_loot_slot(slot).get("count", 0)) != expected_chest:
			_fail("deposit accepted=%s" % accepted)
			return
	var original_world: String = Net.client_chest_world_id
	var before_disconnect: int = int(chest.get_loot_slot(slot).get("count", 0))
	var interrupted_id: int = Net.request_base_chest_transaction({
		"type": "chest_deposit", "item_id": item.id, "count": 2, "meta": {},
		"source_container": "belt", "source_index": 0, "target_slot": slot,
		"revision": Net.base_chest_revision
	})
	if interrupted_id <= 0:
		_fail("interrupted deposit request")
		return
	Net.leave_session()
	await get_tree().create_timer(0.2).timeout
	if Net.join_session("127.0.0.1", PORT) != OK:
		_fail("reconnect")
		return
	for frame in range(240):
		if Net.client_chest_world_id == original_world and Net.get_unresolved_base_chest_transactions().is_empty():
			break
		await get_tree().create_timer(0.025).timeout
	if Net.client_chest_world_id != original_world or not Net.get_unresolved_base_chest_transactions().is_empty():
		_fail("interrupted deposit reconciliation")
		return
	var chest_change: int = int(game.base_world.chest.get_loot_slot(slot).get("count", 0)) - before_disconnect
	var source_after: int = int(inventory.get_slot("belt", 0).get("count", 0))
	if chest_change + source_after != 2 or chest_change not in [0, 2]:
		_fail("item conservation after reconnect")
		return
	chest = game.base_world.chest
	var before_withdraw: int = int(chest.get_loot_slot(slot).get("count", 0))
	for slots in [inventory.backpack_slots, inventory.belt_slots, inventory.chest_slots]:
		for index in range(slots.size()):
			slots[index] = {"item": item, "count": item.max_stack, "meta": {}}
	inventory.get_slot("belt", 0)["count"] = item.max_stack - 1
	var withdrawal_id: int = Net.request_base_chest_transaction({
		"type": "chest_withdraw", "item_id": item.id, "count": 2, "meta": {},
		"slot": slot, "revision": Net.base_chest_revision
	})
	if withdrawal_id <= 0:
		_fail("withdrawal request")
		return
	var withdrawal_uuid: String = str(Net.get_unresolved_base_chest_transactions().keys()[0])
	var partial_saved: bool = false
	for frame in range(240):
		var receipt: Dictionary = ClientChestInventoryRecovery.load_checkpoint(original_world)
		if int(receipt.get("withdrawal_remaining", {}).get(withdrawal_uuid, 0)) == 1:
			partial_saved = true
			break
		await get_tree().create_timer(0.025).timeout
	if not partial_saved or int(inventory.get_slot("belt", 0).get("count", 0)) != item.max_stack:
		_fail("partial withdrawal")
		return
	inventory.set_slot_direct("belt", 0, inventory._empty_slot())
	inventory.inventory_changed.emit()
	for frame in range(240):
		if Net.get_unresolved_base_chest_transactions().is_empty():
			break
		await get_tree().create_timer(0.025).timeout
	if not Net.get_unresolved_base_chest_transactions().is_empty() \
			or int(inventory.get_slot("belt", 0).get("count", 0)) != 1 \
			or int(chest.get_loot_slot(slot).get("count", 0)) != before_withdraw - 2:
		_fail("withdrawal remainder")
		return
	for slots in [inventory.backpack_slots, inventory.belt_slots, inventory.chest_slots]:
		for index in range(slots.size()):
			slots[index] = inventory._empty_slot()
	var ore: ItemData = GameDB.make_item_data("ore_vyaznik")
	for frame in range(180):
		if not game._is_transitioning:
			break
		await get_tree().process_frame
	await _approach(game.base_world.workbench.global_position + Vector3(1.5, 0.8, 0.0))
	for outcome in ["accepted", "stale", "missing_resources"]:
		var craft_accepted: bool = outcome == "accepted"
		inventory.consume_item_id("ore_vyaznik", inventory.count_item_id("ore_vyaznik"))
		inventory.set_slot_direct("belt", 0, {"item": ore, "count": 2, "meta": {}})
		var before_flares: int = inventory.count_item_id("flare")
		var craft_id: int = Net.request_base_chest_transaction({
			"type": "workbench_craft", "recipe_id": "craft_flares",
			"station_key": game.base_world.workbench.network_station_key,
			"revision": -1 if outcome == "stale" else Net.base_chest_revision,
			"personal": {"ore_vyaznik": 1},
		})
		if craft_id <= 0:
			_fail("craft request")
			return
		for frame in range(240):
			if Net.get_unresolved_base_chest_transactions().is_empty():
				break
			await get_tree().create_timer(0.025).timeout
		if not Net.get_unresolved_base_chest_transactions().is_empty() \
				or inventory.count_item_id("flare") != before_flares + (4 if craft_accepted else 0) \
				or inventory.count_item_id("ore_vyaznik") != (1 if craft_accepted else 2) \
				or int(chest.get_loot_slot(18).get("count", 0)) != 0:
			_fail("craft %s (pending %d, flares %d, vyaznik %d, shared lumit %d)" % [
				outcome, Net.get_unresolved_base_chest_transactions().size(),
				inventory.count_item_id("flare"), inventory.count_item_id("ore_vyaznik"),
				int(chest.get_loot_slot(18).get("count", 0)),
			])
			return
	var bench: BaseStationsImpl.WorkbenchStation = game.base_world.workbench
	if not await _check_suit_repair(bench, inventory, chest):
		return
	var queue_before: int = bench.dew_queue
	Net.request_base_station_action(bench.network_station_key, "collect_dew")
	for frame in range(120):
		if bench.dew_queue > queue_before and bench.dew_progress > 0.0:
			break
		await get_tree().create_timer(0.025).timeout
	if bench.dew_queue != queue_before + 1 or bench.dew_progress <= 0.0:
		_fail("host dew queue and replicated progress")
		return
	var oxygen: BaseStationsImpl.OxygenGeneratorStation = game.base_world.o2_gen
	await _approach(oxygen.global_position + Vector3(0.0, 0.8, 1.5))
	var tank: ItemData = GameDB.make_item_data("o2_tank")
	inventory.set_slot_direct("belt", 0, {"item": tank, "count": 1, "meta": {}})
	var deposit: int = Net.request_base_chest_transaction({
		"type": "chest_deposit", "station_key": oxygen.network_station_key, "revision": Net.base_chest_revision,
		"source_container": "belt", "source_index": 0, "target_slot": 0, "item_id": tank.id, "count": 1, "meta": {},
	})
	for frame in range(180):
		if Net.get_unresolved_base_chest_transactions().is_empty() and oxygen.get_loot_slot(0).get("item") != null:
			break
		await get_tree().create_timer(0.025).timeout
	if deposit <= 0 or oxygen.get_loot_slot(0).get("item") == null:
		_fail("station deposit")
		return
	var before_tanks: int = inventory.count_item_id(tank.id)
	Net.withdraw_station_slot(oxygen, 0, inventory)
	for frame in range(180):
		if Net.get_unresolved_base_chest_transactions().is_empty() and oxygen.get_loot_slot(0).get("item") == null:
			break
		await get_tree().create_timer(0.025).timeout
	if inventory.count_item_id(tank.id) != before_tanks + 1 or oxygen.get_loot_slot(0).get("item") != null:
		_fail("station withdrawal")
		return
	var filter_id: int = Net.request_base_chest_transaction({
		"type": "station_filter", "station_key": oxygen.network_station_key, "revision": Net.base_chest_revision,
	})
	if filter_id <= 0:
		_fail("oxygen filter request")
		return
	for frame in range(180):
		if Net.get_unresolved_base_chest_transactions().is_empty() and oxygen.reservoir_o2 > 0.0:
			break
		await get_tree().create_timer(0.025).timeout
	if oxygen.reservoir_o2 <= 0.0 or int(chest.get_loot_slot(19).get("count", 0)) != 0:
		_fail("oxygen filter payment and state")
		return
	var tank_meta: Dictionary = {"charge": 20.0, "max_charge": 100.0}
	inventory.set_slot_direct("o2_tank", 0, {"item": tank, "count": 1, "meta": tank_meta})
	var refill: int = Net.request_base_chest_transaction({
		"type": "station_refill", "station_key": oxygen.network_station_key, "revision": Net.base_chest_revision,
		"source_container": "o2_tank", "source_index": 0, "item_id": tank.id, "count": 1, "meta": tank_meta,
		"refill_amount": 20.0,
	})
	for frame in range(180):
		if Net.get_unresolved_base_chest_transactions().is_empty():
			break
		await get_tree().create_timer(0.025).timeout
	if refill <= 0 or not is_equal_approx(inventory.get_o2_fill().x, 40.0):
		_fail("equipped tank refill")
		return
	var ration: BaseStationsImpl.RationFabricatorStation = game.base_world.ration_fab
	await _approach(ration.global_position + Vector3(0.0, 0.8, 1.5))
	var ration_id: int = Net.request_base_chest_transaction({
		"type": "station_ration", "station_key": ration.network_station_key,
		"revision": Net.base_chest_revision, "recipe_id": "water_condense",
	})
	for frame in range(200):
		if ration.has_ready_output():
			break
		await get_tree().create_timer(0.025).timeout
	if ration_id <= 0 or not ration.has_ready_output() or int(chest.get_loot_slot(17).get("count", 0)) != 0 or int(chest.get_loot_slot(22).get("count", 0)) != 0:
		_fail("ration production and payment")
		return
	var water_before: int = inventory.count_item_id("water_pack")
	Net.withdraw_station_range(ration, 0, BaseStationsImpl.RationFabricatorStation.OUT_SLOTS, inventory)
	for frame in range(160):
		if not ration.has_ready_output() and Net.get_unresolved_base_chest_transactions().is_empty():
			break
		await get_tree().create_timer(0.025).timeout
	if inventory.count_item_id("water_pack") != water_before + 2 or ration.has_ready_output():
		_fail("ration output collection")
		return
	var extra: BaseStationsImpl.BaseChest = null
	for station in game.base_world.get_all_stations():
		if station is BaseStationsImpl.BaseChest and station != chest:
			extra = station
			break
	if extra == null:
		_fail("additional chest replica")
		return
	inventory.set_slot_direct("belt", 0, {"item": item, "count": 1, "meta": {}})
	var primary_count: int = int(chest.get_loot_slot(0).get("count", 0))
	var extra_id: int = Net.request_base_chest_transaction({
		"type": "chest_deposit", "station_key": extra.network_station_key, "revision": Net.base_chest_revision,
		"source_container": "belt", "source_index": 0, "target_slot": 0, "item_id": item.id, "count": 1, "meta": {},
	})
	for frame in range(180):
		if extra.get_loot_slot(0).get("item") != null:
			break
		await get_tree().create_timer(0.025).timeout
	if extra_id <= 0 or int(extra.get_loot_slot(0).get("count", 0)) != 1 or int(chest.get_loot_slot(0).get("count", 0)) != primary_count:
		_fail("additional chest routing")
		return
	var progress: float = bench.dew_progress
	bench._process(1.0)
	if not is_equal_approx(bench.dew_progress, progress):
		_fail("client advanced the authoritative timer")
		return
	var build_pos := Vector3(12.0, 0.0, -2.0)
	var before_build: int = game.base_world.built_entries.size()
	await _approach(build_pos + Vector3(0.0, 0.8, 2.0))
	Net.request_base_construction("bp_solar_array", build_pos, 0)
	for frame in range(180):
		if game.base_world.built_entries.size() == before_build + 1:
			break
		await get_tree().create_timer(0.025).timeout
	if game.base_world.built_entries.size() != before_build + 1 \
			or int(chest.get_loot_slot(20).get("count", 0)) != 0 \
			or int(chest.get_loot_slot(23).get("count", 0)) != 0:
		_fail("authoritative construction and payment")
		return
	print("NETWORK CHEST, CRAFT AND STATIONS PASS")
	get_tree().quit()


# Телепорт между станками отбрасывается проверкой скорости гостя на хосте.
func _approach(target: Vector3) -> void:
	var start: Vector3 = game.player.global_position
	var steps: int = maxi(1, ceili(start.distance_to(target) / 0.5))
	for i in range(1, steps + 1):
		game.player.global_position = start.lerp(target, float(i) / steps)
		await get_tree().create_timer(0.08).timeout
	await get_tree().create_timer(0.2).timeout


func _press_service(window: WorkbenchWindowUI, key: String) -> bool:
	for button: Button in window._repair_list.find_children("*", "Button", true, false):
		if button.text == GameDB.t(key) and not button.disabled:
			button.pressed.emit()
			return true
	return false


func _check_suit_repair(bench: BaseStationsImpl.WorkbenchStation, inventory: InventoryComponent, chest: BaseStationsImpl.BaseChest) -> bool:
	var suit: SuitSurvivalComponent = game.player.survival
	var window: WorkbenchWindowUI = game.workbench_window
	for slots in [inventory.backpack_slots, inventory.belt_slots, inventory.chest_slots]:
		for index in range(slots.size()):
			slots[index] = inventory._empty_slot()
	suit.integrity = 0.0
	suit.breaches = 2
	suit.patch_breach()
	bench.interact(game.player)
	if not window.visible or window._survival != suit:
		_fail("client workbench interaction")
		return false
	if not _press_service(window, "WB_SEAL"):
		_fail("client seal button")
		return false
	if suit.breaches != 0 or not suit.patch_seconds_left.is_empty() or suit.integrity != 0.0 or not Net.get_unresolved_base_chest_transactions().is_empty():
		_fail("free client sealing")
		return false
	suit.breaches = 1
	suit.patch_breach()
	inventory.add_item(GameDB.make_item_data("mite_chitin"), 1)
	inventory.add_item(GameDB.make_item_data("ore_vyaznik"), 1)
	for stale in [true, false]:
		var revision: int = Net.base_chest_revision
		if stale:
			Net.base_chest_revision = -1
		window.refresh()
		await get_tree().process_frame
		if not _press_service(window, "WB_SUIT_REPAIR"):
			_fail("client repair button")
			return false
		Net.base_chest_revision = revision
		window._on_repair_suit()
		if not window._repair_pending() or inventory.count_item_id("mite_chitin") != 0 or suit.integrity != 0.0:
			_fail("repair reservation")
			return false
		for frame in range(240):
			if not window._repair_pending():
				break
			await get_tree().create_timer(0.025).timeout
		var expected: float = 0.0 if stale else suit.max_integrity * CraftRecipes.get_suit_repair_ratio_per_step()
		if window._repair_pending() or not is_equal_approx(suit.integrity, expected) or suit.patch_seconds_left.size() != 1 \
				or inventory.count_item_id("mite_chitin") != (1 if stale else 0) or inventory.count_item_id("ore_vyaznik") != (1 if stale else 0) \
				or int(chest.get_loot_slot(16).get("count", 0)) != (2 if stale else 0):
			_fail("repair result stale=%s integrity=%s" % [stale, suit.integrity])
			return false
	window.close_window()
	game.character_window.close_window()
	print("CLIENT SUIT REPAIR PASS")
	return true


func _fail(reason: String) -> void:
	push_error("NETWORK CHEST DEPOSIT FAIL: " + reason)
	get_tree().quit(1)
