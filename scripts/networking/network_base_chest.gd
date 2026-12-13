# Authoritative shared base chest transaction handlers.
extends RefCounted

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
	var reason := "invalid_operation"
	# Suppress per-slot chest signals while applying one atomic host transaction.
	main._applying_network_chest_snapshot = true
	# Client requests a single item from a chest slot. Host removes it from canonical state.
	if str(operation.get("type", "")) in ["chest_withdraw_one", "chest_withdraw"]:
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
	if not main._base_chest_processed_request_ids.has(peer_id):
		main._base_chest_processed_request_ids[peer_id] = {}
	var peer_cache: Dictionary = main._base_chest_processed_request_ids[peer_id]
	peer_cache[request_id] = {"accepted": accepted, "reason": "ok" if accepted else reason}
	while peer_cache.size() > 128:
		peer_cache.erase(peer_cache.keys()[0])
	# Commit chest snapshot and terminal operation record together in the A/B store.
	# The old generation remains recoverable if writing the new generation fails.
	var world_id: String = str(main.save_manager.data.get("world_id", "")) if main.save_manager != null else ""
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
	if not BaseChestTransactionStore.save_state(world_id, main._base_chest_revision, snapshot, durable_journal):
		# Store failure must not leave an unjournaled in-memory chest mutation.
		main._applying_network_chest_snapshot = true
		main.base_world.chest.load_save_data(previous_snapshot)
		main._applying_network_chest_snapshot = false
		if accepted:
			main._base_chest_revision = maxi(0, main._base_chest_revision - 1)
		snapshot = previous_snapshot
		accepted = false
		reason = "durable_store_failed"
		push_error("Net chest: durable snapshot+journal commit failed; mutation rolled back")
		return
	# Broadcast only after the combined durable snapshot+journal generation exists.
	if accepted:
		Net.broadcast_base_chest_snapshot(snapshot, main._base_chest_revision)
	# Legacy host journal is kept in sync for status RPC compatibility.
	# Its write is secondary: startup recovery will prefer the committed A/B store.
	if not Net.record_base_chest_operation_status(owner_id, operation_id, accepted, "ok" if accepted else reason, main._base_chest_revision):
		# The A/B generation already committed chest + terminal outcome together.
		# The legacy CFG is only a compatibility mirror, so its failure must not
		# turn a durable transaction into an unnecessary missing-ACK ambiguity.
		Net._base_chest_host_operation_status = durable_journal.duplicate(true)
		push_error("Net chest: legacy CFG status mirror failed; authoritative A/B result retained")
	# A/B store is the commit boundary; publish the result even if the legacy
	# compatibility journal could not be updated.
	Net.send_base_chest_transaction_result(peer_id, request_id, accepted, snapshot, main._base_chest_revision, "ok" if accepted else reason)


func legacy_change_requested(main, _peer_id: int, _snapshot: Dictionary, _expected_revision: int, request_id: int) -> void:
	if Net.mode != Net.MODE_HOST or main.base_world == null or main.base_world.chest == null:
		return
	# Security boundary: clients must never submit a complete chest snapshot as
	# authority. This legacy endpoint is deliberately reject-only; the new
	# operation endpoint will validate individual moves and update host state.
	Net.reject_base_chest_transaction(request_id)
	Net.broadcast_base_chest_snapshot(main.base_world.chest.get_save_data(), main._base_chest_revision)
