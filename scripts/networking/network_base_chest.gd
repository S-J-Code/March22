# Authoritative shared base chest transaction handlers.
extends RefCounted

func transaction_result_received(main, _request_id: int, accepted: bool, snapshot: Dictionary, _revision: int, _reason: String) -> void:
	if accepted:
		snapshot_received(main, snapshot)


func snapshot_received(main, snapshot: Dictionary) -> void:
	if main.main.base_world == null or main.base_world.chest == null:
		return
	main.main._applying_network_chest_snapshot = true
	main.base_world.chest.load_save_data(snapshot)
	main._applying_network_chest_snapshot = false

func transaction_requested(main, peer_id: int, operation: Dictionary, request_id: int) -> void:
	if Net.mode != Net.MODE_HOST or main.base_world == null or main.base_world.chest == null:
		return
	var accepted := false
	var reason := "invalid_operation"
	# Suppress per-slot chest signals while applying one atomic host transaction.
	main._applying_network_chest_snapshot = true
	# Client requests a single item from a chest slot. Host removes it from canonical state.
	if str(operation.get("type", "")) in ["chest_withdraw_one", "chest_withdraw"]:
		var expected_revision := int(operation.get("revision", -1))
		var slot_idx := int(operation.get("slot", -1))
		if expected_revision != main.main._base_chest_revision:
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
	if accepted:
		Net.broadcast_base_chest_snapshot(snapshot, main._base_chest_revision)
	Net.send_base_chest_transaction_result(peer_id, request_id, accepted, snapshot, main._base_chest_revision, "ok" if accepted else reason)


func legacy_change_requested(main, _peer_id: int, _snapshot: Dictionary, _expected_revision: int, request_id: int) -> void:
	if Net.mode != Net.MODE_HOST or main.base_world == null or main.base_world.chest == null:
		return
	# Security boundary: clients must never submit a complete chest snapshot as
	# authority. This legacy endpoint is deliberately reject-only; the new
	# operation endpoint will validate individual moves and update host state.
	Net.reject_base_chest_transaction(request_id)
	Net.broadcast_base_chest_snapshot(main.base_world.chest.get_save_data(), main._base_chest_revision)
