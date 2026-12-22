# Authoritative shared base chest transaction handlers.
extends RefCounted
const NETWORK_SUIT_PROGRESS = preload("res://scripts/networking/network_suit_progress.gd")

const RESOURCE_PAYMENT = preload("res://scripts/base/resource_payment.gd")

func transaction_result_received(main, _request_id: int, accepted: bool, snapshot: Dictionary, _revision: int, _reason: String) -> void:
	if accepted:
		snapshot_received(main, snapshot)


func snapshot_received(main, snapshot: Dictionary) -> void:
	if main.base_world == null or main.base_world.chest == null:
		return
	main._applying_network_chest_snapshot = true
	main.base_world.chest.load_save_data(snapshot)
	main._applying_network_chest_snapshot = false

func transaction_requested(main, peer_id: int, operation: Dictionary, request_id: int) -> void:
	if Net.mode != Net.MODE_HOST or main.base_world == null or main.base_world.chest == null:
		return
	if main.save_manager == null or operation.get("world_id", "") != main.save_manager.data.get("world_id", ""):
		return
	# Return cached result for duplicate/replayed request IDs without reapplying.
	if main._base_chest_processed_request_ids.has(peer_id) and (main._base_chest_processed_request_ids[peer_id] as Dictionary).has(request_id):
		var cached: Dictionary = main._base_chest_processed_request_ids[peer_id][request_id]
		Net.send_base_chest_transaction_result(peer_id, request_id, bool(cached.get("accepted", false)), main.base_world.chest.get_save_data(), main._base_chest_revision, str(cached.get("reason", "duplicate_request")))
		return
	var owner_id: String = str(operation.get("owner_id", ""))
	var operation_id: String = str(operation.get("operation_id", ""))
	if not Net._is_valid_uuid(owner_id) or not Net._is_valid_uuid(operation_id):
		push_warning("Net chest: transaction missing stable owner/operation UUID; refusing mutation")
		return
	var known_owner_ops: Dictionary = Net._base_chest_host_operation_status.get(owner_id, {})
	if known_owner_ops.has(operation_id):
		var known_status: Dictionary = known_owner_ops[operation_id]
		if bool(known_status.get("resolved", false)):
			Net.send_base_chest_transaction_result(peer_id, request_id, bool(known_status.get("accepted", false)), main.base_world.chest.get_save_data(), int(known_status.get("revision", main._base_chest_revision)), str(known_status.get("reason", "duplicate_operation")))
		else:
			push_warning("Net chest: operation %s remains processing; not executing again" % operation_id)
		return
	if not Net.prepare_base_chest_operation_status(owner_id, operation_id):
		push_warning("Net chest: could not persist operation intent; refusing transaction")
		return
	var previous_snapshot: Dictionary = main.base_world.chest.get_save_data()
	# T-60.5.13: persist the processing intent in the same A/B store as the
	# committed chest snapshot before touching live inventory state. The legacy
	# CFG intent remains for compatibility/status recovery, but is not the commit
	# boundary by itself.
	var world_id: String = str(main.save_manager.data.get("world_id", "")) if main.save_manager != null else ""
	var intent_journal: Dictionary = Net._base_chest_host_operation_status.duplicate(true)
	if not BaseChestTransactionStore.save_state(world_id, main._base_chest_revision, previous_snapshot, intent_journal):
		push_error("Net chest: durable processing intent failed; refusing transaction")
		return
	var accepted := false
	var guest_suit: Dictionary = {}
	var reason := "invalid_operation"
	var changed_station: BaseStation = null
	var previous_station: Dictionary = {}
	# Suppress per-slot chest signals while applying one atomic host transaction.
	main._applying_network_chest_snapshot = true
	# Client requests a single item from a chest slot. Host removes it from canonical state.
	var kind: String = str(operation.get("type", ""))
	var station_key: String = str(operation.get("station_key", ""))
	if kind in ["chest_deposit", "chest_withdraw", "station_ration", "station_refill", "chest_slot_move", "chest_split_stack"] and not station_key.is_empty():
		for station in main.base_world.get_all_stations():
			if station.network_station_key == station_key and station != main.base_world.chest and station.has_method("get_loot_slot") and station.has_method("load_save_data"):
				changed_station = station
				break
		var actor: Vector3 = main._get_network_actor_position(peer_id)
		if int(operation.get("revision", -1)) != main._base_chest_revision:
			reason = "stale_revision"
		elif changed_station == null or not actor.is_finite() or actor.distance_squared_to(changed_station.global_position) > pow(changed_station.interact_range + 1.0, 2):
			reason = "station_unavailable"
		else:
			previous_station = changed_station.call("get_save_data")
			accepted = _apply_station_operation(changed_station, operation, main.base_world.chest)
			reason = "station_operation_rejected"
	elif operation.get("type", "") == "station_filter":
		var actor: Vector3 = main._get_network_actor_position(peer_id)
		for station in main.base_world.get_all_stations():
			if station is BaseStationsImpl.OxygenGeneratorStation and station.network_station_key == operation.get("station_key", ""):
				changed_station = station
				break
		if int(operation.get("revision", -1)) != main._base_chest_revision:
			reason = "stale_revision"
		elif changed_station == null or not actor.is_finite() or actor.distance_squared_to(changed_station.global_position) > pow(changed_station.interact_range + 1.0, 2):
			reason = "station_unavailable"
		else:
			previous_station = changed_station.call("get_save_data")
			accepted = bool(changed_station.call("reload_filter", null, main.base_world.chest))
			reason = "filter_full_or_missing"
	elif operation.get("type", "") == "workbench_craft" and operation.get("recipe_id", "") == "suit_progress":
		guest_suit = _prepare_guest_suit(main, peer_id, operation)
		accepted = not guest_suit.is_empty()
		reason = "suit_progress_rejected"
	elif operation.get("type", "") == "workbench_craft":
		var recipe_id: String = str(operation.get("recipe_id", ""))
		var recipe: Dictionary
		if recipe_id == CraftRecipes.SUIT_REPAIR_ID:
			var steps := CraftRecipes.suit_repair_steps_from_operation(operation)
			recipe = {"ingredients": CraftRecipes.get_suit_repair_batch(steps)}
		else:
			recipe = CraftRecipes.get_recipe(recipe_id)
		var choices: Variant = operation.get("ingredient_choices", {})
		recipe = CraftRecipes.resolve_ingredients(recipe, choices) if choices is Dictionary else {}
		var cost: Dictionary = RESOURCE_PAYMENT.cost(recipe)
		var personal: Variant = operation.get("personal", null)
		var station: BaseStation = null
		for candidate in main.base_world.get_all_stations():
			if (candidate is BaseStationsImpl.WorkbenchStation
					and (candidate is BaseStationsImpl.SuitBenchStation) == (recipe_id == CraftRecipes.SUIT_REPAIR_ID)
					and candidate.network_station_key == operation.get("station_key", "")):
				station = candidate
				break
		var actor: Vector3 = main._get_network_actor_position(peer_id)
		if int(operation.get("revision", -1)) != main._base_chest_revision:
			reason = "stale_revision"
		elif station == null or not actor.is_finite() or actor.distance_squared_to(station.global_position) > pow(station.interact_range + 1.0, 2):
			reason = "workbench_unavailable"
		elif cost.is_empty() or not personal is Dictionary:
			reason = "invalid_recipe"
		else:
			var shared: Variant = RESOURCE_PAYMENT.shared_share(cost, personal)
			var plan: Variant = RESOURCE_PAYMENT.plan(shared, null, main.base_world.chest) if shared is Dictionary else null
			if plan is Array:
				RESOURCE_PAYMENT.apply(plan, null, main.base_world.chest)
				main.base_world.chest._update_label()
				main.base_world.chest.loot_changed.emit()
				accepted = true
			else:
				reason = "insufficient_resources"
	elif str(operation.get("type", "")) in ["chest_withdraw_one", "chest_withdraw"]:
		var expected_revision := int(operation.get("revision", -1))
		var slot_idx := int(operation.get("slot", -1))
		if expected_revision != main._base_chest_revision:
			reason = "stale_revision"
		elif slot_idx < 0 or slot_idx >= 24:
			reason = "slot_out_of_range"
		else:
			var withdraw_sd: Dictionary = main.base_world.chest.get_loot_slot(slot_idx)
			if withdraw_sd.get("item") == null or int(withdraw_sd.get("count", 0)) <= 0:
				reason = "empty_source"
			else:
				var requested_count := 1 if str(operation.get("type", "")) == "chest_withdraw_one" else int(operation.get("count", 0))
				var available_count := int(withdraw_sd.get("count", 0))
				if requested_count <= 0 or requested_count > available_count:
					reason = "invalid_count"
				else:
					var withdraw_count := available_count - requested_count
					withdraw_sd["count"] = withdraw_count
					main.base_world.chest.set_loot_slot(slot_idx, {"item": null, "count": 0, "meta": {}} if withdraw_count <= 0 else withdraw_sd)
					accepted = true
	# Client returns the portion of an accepted withdrawal that did not fit
	# locally. Host validates item/count and restores it to the original slot.
	elif str(operation.get("type", "")) == "chest_withdraw_recovery":
		var expected_revision := int(operation.get("revision", -1))
		var slot_idx := int(operation.get("slot", -1))
		var item_id := str(operation.get("item_id", ""))
		var recovery_count := int(operation.get("count", 0))
		var meta: Dictionary = operation.get("meta", {}) as Dictionary
		var db: Node = main.get_tree().root.get_node_or_null("GameDB")
		var item: ItemData = db.call("make_item_data", item_id) as ItemData if db != null else null
		if expected_revision != main._base_chest_revision:
			reason = "stale_revision"
		elif slot_idx < 0 or slot_idx >= main.base_world.chest.get_loot_slot_count():
			reason = "slot_out_of_range"
		elif item == null or recovery_count <= 0 or recovery_count > item.max_stack:
			reason = "invalid_item_or_count"
		else:
			# Prefer the original slot, but recover into another compatible/free
			# chest slot if it was changed while the client request was in flight.
			var recovery_target := -1
			for candidate_idx in range(main.base_world.chest.get_loot_slot_count()):
				var candidate: Dictionary = main.base_world.chest.get_loot_slot(candidate_idx)
				var candidate_item: ItemData = candidate.get("item") as ItemData
				var candidate_count := int(candidate.get("count", 0))
				var candidate_meta: Dictionary = candidate.get("meta", {}) as Dictionary
				if candidate_idx == slot_idx and candidate_item == null:
					recovery_target = candidate_idx
					break
				if candidate_item != null and candidate_item.id == item.id and candidate_meta == meta and item.max_stack > 1 and candidate_count + recovery_count <= item.max_stack:
					recovery_target = candidate_idx
					break
				if candidate_item == null and recovery_target < 0:
					recovery_target = candidate_idx
			if recovery_target >= 0:
				var target: Dictionary = main.base_world.chest.get_loot_slot(recovery_target)
				var target_item: ItemData = target.get("item") as ItemData
				if target_item == null:
					main.base_world.chest.set_loot_slot(recovery_target, {"item": item, "count": recovery_count, "meta": meta.duplicate(true)})
				else:
					target["count"] = int(target.get("count", 0)) + recovery_count
					main.base_world.chest.set_loot_slot(recovery_target, target)
				accepted = true
			else:
				reason = "recovery_chest_full_or_conflict"
		if accepted:
			main.base_world.chest._update_label()
			main.base_world.chest.loot_changed.emit()
	# Client deposit: host validates item definition/count and inserts into canonical chest.
	elif str(operation.get("type", "")) == "chest_deposit":
		var expected_revision := int(operation.get("revision", -1))
		var item_id := str(operation.get("item_id", ""))
		var deposit_count := int(operation.get("count", 0))
		var meta: Dictionary = operation.get("meta", {}) as Dictionary
		var db: Node = main.get_tree().root.get_node_or_null("GameDB")
		var item: ItemData = db.call("make_item_data", item_id) as ItemData if db != null else null
		if expected_revision != main._base_chest_revision:
			reason = "stale_revision"
		elif item == null or deposit_count <= 0 or deposit_count > item.max_stack or (item.max_stack <= 1 and deposit_count != 1) or (item.max_stack > 1 and not meta.is_empty() and deposit_count != 1):
			reason = "invalid_item_or_count_or_metadata_stack"
		else:
			var target_slot: int = int(operation.get("target_slot", -1))
			if target_slot < 0 or target_slot >= main.base_world.chest.get_loot_slot_count():
				reason = "invalid_target_slot"
			else:
				var target_data: Dictionary = main.base_world.chest.get_loot_slot(target_slot)
				var target_item: ItemData = target_data.get("item") as ItemData
				var target_count: int = int(target_data.get("count", 0))
				var target_meta: Dictionary = (target_data.get("meta", {}) as Dictionary).duplicate(true)
				if target_item == null:
					main.base_world.chest.set_loot_slot(target_slot, {"item": item, "count": deposit_count, "meta": meta.duplicate(true)})
					accepted = true
				elif target_item.id == item.id and target_meta == meta and item.max_stack > 1 and target_count + deposit_count <= item.max_stack:
					target_data["count"] = target_count + deposit_count
					main.base_world.chest.set_loot_slot(target_slot, target_data)
					accepted = true
				else:
					reason = "target_slot_occupied_or_stack_full"
				if accepted:
					main.base_world.chest._update_label()
					main.base_world.chest.loot_changed.emit()
	# Split a plain stack into an empty authoritative chest slot.
	elif str(operation.get("type", "")) == "chest_split_stack":
		var expected_revision := int(operation.get("revision", -1))
		var slot_idx := int(operation.get("slot", -1))
		var amount := int(operation.get("count", 0))
		if expected_revision != main._base_chest_revision:
			reason = "stale_revision"
		elif slot_idx < 0 or slot_idx >= main.base_world.chest.get_loot_slot_count():
			reason = "slot_out_of_range"
		else:
			var source: Dictionary = main.base_world.chest.get_loot_slot(slot_idx)
			var item: ItemData = source.get("item") as ItemData
			var count := int(source.get("count", 0))
			var meta: Dictionary = source.get("meta", {}) as Dictionary
			if item == null or item.max_stack <= 1 or count <= 1 or not meta.is_empty():
				reason = "not_splittable"
			elif amount <= 0 or amount >= count:
				reason = "invalid_count"
			else:
				var destination_idx := -1
				for i in range(main.base_world.chest.get_loot_slot_count()):
					if i == slot_idx:
						continue
					var candidate: Dictionary = main.base_world.chest.get_loot_slot(i)
					if candidate.get("item") == null or int(candidate.get("count", 0)) <= 0:
						destination_idx = i
						break
				if destination_idx < 0:
					reason = "no_space"
				else:
					var remaining := count - amount
					var next_source := source.duplicate(true)
					next_source["count"] = remaining
					main.base_world.chest.set_loot_slot(slot_idx, next_source)
					main.base_world.chest.set_loot_slot(destination_idx, {"item": item, "count": amount, "meta": {}})
					main.base_world.chest._update_label()
					main.base_world.chest.loot_changed.emit()
					accepted = true
	# Initial supported operation: move/swap/merge between two authoritative
	# slots in the shared chest. Client submits indices, never item contents.
	elif str(operation.get("type", "")) == "chest_slot_move":
		var expected_revision := int(operation.get("revision", -1))
		var from_idx := int(operation.get("from", -1))
		var to_idx := int(operation.get("to", -1))
		if expected_revision != main._base_chest_revision:
			reason = "stale_revision"
		elif from_idx < 0 or from_idx >= 24 or to_idx < 0 or to_idx >= 24 or from_idx == to_idx:
			reason = "slot_out_of_range"
		else:
			var src: Dictionary = main.base_world.chest.get_loot_slot(from_idx)
			var dst: Dictionary = main.base_world.chest.get_loot_slot(to_idx)
			var src_item: ItemData = src.get("item") as ItemData
			var dst_item: ItemData = dst.get("item") as ItemData
			if src_item == null or int(src.get("count", 0)) <= 0:
				reason = "empty_source"
			elif dst_item != null and src_item.id == dst_item.id and src_item.max_stack > 1 and src.get("meta", {}).is_empty() and dst.get("meta", {}).is_empty():
				var space := src_item.max_stack - int(dst.get("count", 0))
				if space > 0:
					var moved := mini(int(src.get("count", 0)), space)
					var next_src := src.duplicate(true)
					var next_dst := dst.duplicate(true)
					next_src["count"] = int(src.get("count", 0)) - moved
					next_dst["count"] = int(dst.get("count", 0)) + moved
					main.base_world.chest.set_loot_slot(from_idx, {"item": null, "count": 0, "meta": {}} if int(next_src["count"]) <= 0 else next_src)
					main.base_world.chest.set_loot_slot(to_idx, next_dst)
					accepted = true
			else:
				if dst_item == null or dst_item.max_stack <= 1 or main.base_world.chest.can_accept_loot_slot(from_idx, dst_item):
					main.base_world.chest.set_loot_slot(from_idx, dst)
					main.base_world.chest.set_loot_slot(to_idx, src)
					accepted = true
				else:
					reason = "destination_rejected_item"
	main._applying_network_chest_snapshot = false
	if accepted:
		main._base_chest_revision += 1
	var snapshot: Dictionary = main.base_world.chest.get_save_data()
	if accepted and changed_station != null:
		var latest: Dictionary = BaseChestTransactionStore.load_latest(world_id)
		var station_states: Dictionary = latest.get("chest_snapshot", {}).get("station_states", {}).duplicate(true)
		station_states[changed_station.network_station_key] = changed_station.call("get_save_data")
		snapshot["station_states"] = station_states
	# Commit chest snapshot and terminal operation record together in the A/B store.
	# The old generation remains recoverable if writing the new generation fails.
	world_id = str(main.save_manager.data.get("world_id", "")) if main.save_manager != null else ""
	var durable_journal: Dictionary = Net._base_chest_host_operation_status.duplicate(true)
	var durable_owner_ops: Dictionary = durable_journal.get(owner_id, {}).duplicate(true)
	var previous_intent: Dictionary = durable_owner_ops.get(operation_id, {}).duplicate(true)
	durable_owner_ops[operation_id] = {
		"accepted": accepted, "reason": ("ok" if accepted else reason).substr(0, 64),
		"revision": main._base_chest_revision, "resolved": true,
		"state": "committed" if accepted else "rejected",
		"created_unix": int(previous_intent.get("created_unix", Time.get_unix_time_from_system()))
	}
	durable_journal[owner_id] = durable_owner_ops
	if not guest_suit.is_empty():
		durable_owner_ops[operation_id]["guest_suit"] = guest_suit
	if not BaseChestTransactionStore.save_state(world_id, main._base_chest_revision, snapshot, durable_journal):
		# Store failure must not leave an unjournaled in-memory chest mutation.
		main._applying_network_chest_snapshot = true
		main.base_world.chest.load_save_data(previous_snapshot)
		if changed_station != null and not previous_station.is_empty():
			previous_station.erase("saved_at_unix")
			changed_station.call("load_save_data", previous_station)
		main._applying_network_chest_snapshot = false
		if accepted:
			main._base_chest_revision = maxi(0, main._base_chest_revision - 1)
		snapshot = previous_snapshot
		accepted = false
		reason = "durable_store_failed"
		push_error("Net chest: durable snapshot+journal commit failed; mutation rolled back")
		return
	# A retry must never see an accepted result before the durable commit.
	if not main._base_chest_processed_request_ids.has(peer_id):
		main._base_chest_processed_request_ids[peer_id] = {}
	var peer_cache: Dictionary = main._base_chest_processed_request_ids[peer_id]
	peer_cache[request_id] = {"accepted": accepted, "reason": "ok" if accepted else reason}
	while peer_cache.size() > 128:
		peer_cache.erase(peer_cache.keys()[0])
	# Broadcast only after the combined durable snapshot+journal generation exists.
	if accepted:
		Net.broadcast_base_chest_snapshot(snapshot, main._base_chest_revision)
	# Legacy host journal is kept in sync for status RPC compatibility.
	# Its write is secondary: startup recovery will prefer the committed A/B store.
	if not Net.record_base_chest_operation_status(owner_id, operation_id, accepted, "ok" if accepted else reason, main._base_chest_revision, guest_suit):
		# The A/B generation already committed chest + terminal outcome together.
		# The legacy CFG is only a compatibility mirror, so its failure must not
		# turn a durable transaction into an unnecessary missing-ACK ambiguity.
		Net._base_chest_host_operation_status = durable_journal.duplicate(true)
		push_error("Net chest: legacy CFG status mirror failed; authoritative A/B result retained")
	# A/B store is the commit boundary; publish the result even if the legacy
	# compatibility journal could not be updated.
	if operation.get("recipe_id", "") == "suit_progress":
		var uuid := Net.talent_uuid(peer_id)
		if not guest_suit.is_empty():
			NETWORK_SUIT_PROGRESS.store(main, uuid, guest_suit["state"])
			main.save_manager.save_game()
		if not uuid.is_empty():
			Net.send_guest_suit_state(peer_id, world_id, NETWORK_SUIT_PROGRESS.host_state(main, uuid))
	Net.send_base_chest_transaction_result(peer_id, request_id, accepted, snapshot, main._base_chest_revision, "ok" if accepted else reason)


func _prepare_guest_suit(main, peer_id: int, operation: Dictionary) -> Dictionary:
	var uuid := Net.talent_uuid(peer_id)
	var actor: Vector3 = main._get_network_actor_position(peer_id)
	var bench: BaseStation = main.base_world.suit_bench
	if uuid.is_empty() or main.current_level != 0 or Net.pending_death_peers.has(peer_id) or not is_instance_valid(bench) or not actor.is_finite():
		return {}
	if operation.get("station_key", "") != bench.network_station_key or actor.distance_squared_to(bench.global_position) > pow(bench.interact_range + 1.0, 2) or operation.get("revision", -1) != main._base_chest_revision:
		return {}
	var state := NETWORK_SUIT_PROGRESS.host_state(main, uuid)
	var id := str(operation.get("suit_id", ""))
	var action := str(operation.get("suit_action", ""))
	var previous_rank := int(state["suit_ranks"].get(id, 0))
	if not NETWORK_SUIT_PROGRESS.apply_action(state, operation):
		return {}
	var cost: Dictionary = {}
	if action == "rank":
		cost = GameDB.suit_db["prices"][previous_rank]
	elif action == "craft":
		cost = GameDB.suit_db["modules"][id]["cost"]
	var personal: Variant = operation.get("personal")
	var share: Variant = RESOURCE_PAYMENT.shared_share(cost, personal) if personal is Dictionary else null
	var payment: Variant = RESOURCE_PAYMENT.plan(share, null, main.base_world.chest) if share is Dictionary else null
	if not payment is Array:
		return {}
	RESOURCE_PAYMENT.apply(payment, null, main.base_world.chest)
	main.base_world.chest._update_label()
	return {"uuid": uuid, "state": state}


func legacy_change_requested(main, _peer_id: int, _snapshot: Dictionary, _expected_revision: int, request_id: int) -> void:
	if Net.mode != Net.MODE_HOST or main.base_world == null or main.base_world.chest == null:
		return
	# Security boundary: clients must never submit a complete chest snapshot as
	# authority. This legacy endpoint is deliberately reject-only; the new
	# operation endpoint will validate individual moves and update host state.
	Net.reject_base_chest_transaction(request_id)
	Net.broadcast_base_chest_snapshot(main.base_world.chest.get_save_data(), main._base_chest_revision)


func _apply_station_operation(station: BaseStation, operation: Dictionary, chest: BaseStationsImpl.BaseChest) -> bool:
	var kind: String = str(operation["type"])
	if kind == "station_ration":
		return station is BaseStationsImpl.RationFabricatorStation and bool(station.call("start_recipe", str(operation.get("recipe_id", "")), null, chest))
	if kind == "station_refill":
		if not station is BaseStationsImpl.OxygenGeneratorStation or operation.get("item_id", "") != "o2_tank":
			return false
		var oxygen: BaseStationsImpl.OxygenGeneratorStation = station
		var meta: Variant = operation.get("meta", {})
		if not meta is Dictionary:
			return false
		var charge: float = float(meta.get("charge", 0.0))
		var amount: float = float(operation.get("refill_amount", 0.0))
		var limit: float = float(meta.get("max_charge", 100.0))
		if not is_finite(charge) or not is_finite(amount) or not is_finite(limit) or charge < 0.0 or amount <= 0.0 or limit > 1000.0:
			return false
		if charge + amount > limit + 0.001 or amount > oxygen.reservoir_o2 + 0.001:
			return false
		oxygen.reservoir_o2 = maxf(0.0, oxygen.reservoir_o2 - amount)
		oxygen.state_changed.emit()
		return true
	if kind == "chest_split_stack":
		if not station is BaseStationsImpl.BaseChest:
			return false
		var container: BaseStationsImpl.BaseChest = station
		var index: int = int(operation.get("slot", -1))
		var count: int = int(operation.get("count", 0))
		var source: Dictionary = container.get_loot_slot(index)
		var item: ItemData = source.get("item") as ItemData
		if item == null or item.max_stack <= 1 or count <= 0 or count >= int(source["count"]) or not source.get("meta", {}).is_empty():
			return false
		for free_index in range(container.slots.size()):
			if container.get_loot_slot(free_index).get("item") == null:
				container.set_loot_slot(index, {"item": item, "count": int(source["count"]) - count, "meta": {}})
				container.set_loot_slot(free_index, {"item": item, "count": count, "meta": {}})
				return true
		return false
	if kind == "chest_slot_move":
		if not station is BaseStationsImpl.BaseChest:
			return false
		var source_index: int = int(operation.get("from", -1))
		var target_index: int = int(operation.get("to", -1))
		var container: BaseStationsImpl.BaseChest = station
		if source_index < 0 or target_index < 0 or source_index >= container.slots.size() or target_index >= container.slots.size() or source_index == target_index:
			return false
		var source: Dictionary = container.get_loot_slot(source_index)
		var target: Dictionary = container.get_loot_slot(target_index)
		var source_item: ItemData = source.get("item") as ItemData
		var target_item: ItemData = target.get("item") as ItemData
		var source_count := int(source.get("count", 0))
		if source_item == null or source_count <= 0:
			return false
		# Merge plain matching stacks as in the primary chest; retain overflow.
		if target_item != null and source_item.id == target_item.id and source_item.max_stack > 1 and source.get("meta", {}).is_empty() and target.get("meta", {}).is_empty():
			var target_count := int(target.get("count", 0))
			var moved := mini(source_count, source_item.max_stack - target_count)
			if target_count <= 0 or moved <= 0:
				return false
			var next_source := source.duplicate(true)
			var next_target := target.duplicate(true)
			next_source["count"] = source_count - moved
			next_target["count"] = target_count + moved
			container.set_loot_slot(source_index, {"item": null, "count": 0, "meta": {}} if int(next_source["count"]) <= 0 else next_source)
			container.set_loot_slot(target_index, next_target)
			return true
		container.set_loot_slot(source_index, target)
		container.set_loot_slot(target_index, source)
		return true
	var index: int = int(operation.get("target_slot" if kind == "chest_deposit" else "slot", -1))
	var count: int = int(operation.get("count", 0))
	var meta: Variant = operation.get("meta", {})
	if index < 0 or index >= int(station.call("get_loot_slot_count")) or count <= 0 or not meta is Dictionary:
		return false
	var slot: Dictionary = station.call("get_loot_slot", index)
	var existing: ItemData = slot.get("item") as ItemData
	if kind == "chest_withdraw":
		if existing == null or existing.id != operation.get("item_id", "") or slot.get("meta", {}) != meta or int(slot["count"]) < count:
			return false
		slot = slot.duplicate(true)
		slot["count"] = int(slot["count"]) - count
		station.call("set_loot_slot", index, slot if int(slot["count"]) > 0 else {"item": null, "count": 0, "meta": {}})
		return true
	var item: ItemData = GameDB.make_item_data(str(operation.get("item_id", "")))
	if item == null or count > item.max_stack or not bool(station.call("can_accept_loot_slot", index, item)):
		return false
	# Preserve exclusive equipment slots; constructed chests accept bounded
	# stack deposits with the same item and metadata as the primary chest.
	if station is BaseStationsImpl.BaseChest and not meta.is_empty() and count != 1:
		return false
	if existing == null:
		station.call("set_loot_slot", index, {"item": item, "count": count, "meta": meta.duplicate(true)})
		return true
	if not station is BaseStationsImpl.BaseChest or existing.id != item.id or item.max_stack <= 1 or slot.get("meta", {}) != meta:
		return false
	var existing_count := int(slot.get("count", 0))
	if existing_count <= 0 or existing_count + count > item.max_stack:
		return false
	var merged := slot.duplicate(true)
	merged["count"] = existing_count + count
	station.call("set_loot_slot", index, merged)
	return true
