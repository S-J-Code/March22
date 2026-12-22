# T-54.9: Host-authoritative corpse loot transactions and snapshots.
extends RefCounted
const NETWORK_SUIT_PROGRESS = preload("res://scripts/networking/network_suit_progress.gd")

func track_revision(main, corpse: Node, corpse_key: String) -> void:
	if corpse == null or not is_instance_valid(corpse) or corpse_key.is_empty() or not corpse.has_signal("loot_changed"):
		return
	if bool(main._network_corpse_revision_tracking.get(corpse_key, false)):
		return
	var changed_callable: Callable = loot_changed.bind(main, corpse_key)
	if not corpse.loot_changed.is_connected(changed_callable):
		corpse.loot_changed.connect(changed_callable)
	main._network_corpse_revision_tracking[corpse_key] = true

func loot_changed(main, corpse_key: String) -> void:
	if Net.mode != Net.MODE_HOST or corpse_key.is_empty():
		return
	main._network_corpse_revisions[corpse_key] = int(main._network_corpse_revisions.get(corpse_key, 0)) + 1
	var corpse: Node = find_corpse(main, corpse_key)
	if corpse != null and is_instance_valid(corpse):
		Net.broadcast_corpse_snapshot(corpse_key, serialize_loot(main, corpse), int(main._network_corpse_revisions[corpse_key]))

func find_corpse(main, corpse_key: String) -> Node:
	if corpse_key.is_empty():
		return null
	for node in main.get_tree().get_nodes_in_group("lootable_corpses"):
		if node != null and is_instance_valid(node) and str(node.get("spawn_key")) == corpse_key:
			return node
	return null

func serialize_loot(main, corpse: Node) -> Array:
	var snapshot: Array = []
	if corpse == null or not is_instance_valid(corpse) or not corpse.has_method("get_loot_slot_count") or not corpse.has_method("get_loot_slot"):
		return snapshot
	var count: int = mini(int(corpse.call("get_loot_slot_count")), 128)
	for i in range(count):
		var slot: Dictionary = corpse.call("get_loot_slot", i)
		var item: ItemData = slot.get("item") as ItemData
		snapshot.append({"item_id": item.id if item != null else "",
			"count": int(slot.get("count", 0)), "meta": (slot.get("meta", {}) as Dictionary).duplicate(true)})
	return snapshot

func handle_snapshot_request(main, peer_id: int, corpse_key: String, request_id: int) -> void:
	if Net.mode != Net.MODE_HOST or request_id <= 0:
		return
	var corpse: Node = find_corpse(main, corpse_key)
	if corpse == null or not is_instance_valid(corpse):
		Net.send_corpse_snapshot(peer_id, corpse_key, [], -1)
		return
	# A snapshot is private corpse inventory data; require the requesting peer
	# to be physically near the corpse, just like a mutating transaction.
	var avatar: Node3D = main.player if peer_id == 1 else null
	if peer_id != 1 and main.network_player_spawner != null:
		var avatars: Dictionary = main.network_player_spawner.get("avatars_by_peer")
		avatar = avatars.get(peer_id) as Node3D
	if avatar == null or not is_instance_valid(avatar) or main._get_network_actor_position(peer_id).distance_to(corpse.global_position) > 3.2:
		Net.send_corpse_snapshot(peer_id, corpse_key, [], -1)
		return
	track_revision(main, corpse, corpse_key)
	var revision: int = int(main._network_corpse_revisions.get(corpse_key, 0))
	Net.send_corpse_snapshot(peer_id, corpse_key, serialize_loot(main, corpse), revision)

func handle_transaction_request(main, peer_id: int, corpse_key: String, operation: Dictionary, expected_revision: int, request_id: int) -> void:
	if Net.mode != Net.MODE_HOST:
		return
	var corpse: Node = find_corpse(main, corpse_key)
	var revision: int = int(main._network_corpse_revisions.get(corpse_key, 0))
	if corpse == null or not is_instance_valid(corpse) or not corpse.has_method("get_loot_slot_count") or not corpse.has_method("get_loot_slot") or not corpse.has_method("set_loot_slot"):
		Net.send_corpse_transaction_result(peer_id, corpse_key, request_id, false, [], -1, "Corpse not found.")
		return
	if expected_revision != revision:
		Net.send_corpse_transaction_result(peer_id, corpse_key, request_id, false, serialize_loot(main, corpse), revision, "Stale corpse revision.")
		return
	var avatar: Node3D = main.player if peer_id == 1 else null
	if peer_id != 1 and main.network_player_spawner != null:
		var avatars: Dictionary = main.network_player_spawner.get("avatars_by_peer")
		avatar = avatars.get(peer_id) as Node3D
	if avatar == null or not is_instance_valid(avatar) or main._get_network_actor_position(peer_id).distance_to(corpse.global_position) > 3.2:
		Net.send_corpse_transaction_result(peer_id, corpse_key, request_id, false, serialize_loot(main, corpse), revision, "Too far from corpse.")
		return
	if str(operation.get("type", "")) != "take_slot":
		Net.send_corpse_transaction_result(peer_id, corpse_key, request_id, false, serialize_loot(main, corpse), revision, "Unsupported corpse operation.")
		return
	var slot_idx: int = int(operation.get("slot", -1))
	var requested_count: int = int(operation.get("count", 0))
	if slot_idx < 0 or slot_idx >= int(corpse.call("get_loot_slot_count")) or requested_count <= 0 or requested_count > 9999:
		Net.send_corpse_transaction_result(peer_id, corpse_key, request_id, false, serialize_loot(main, corpse), revision, "Invalid slot/count.")
		return
	var slot: Dictionary = corpse.call("get_loot_slot", slot_idx).duplicate(true)
	if slot.get("meta", {}).has("suit_loss_token"):
		_recover_guest_module(main, peer_id, corpse_key, request_id, corpse, slot_idx, slot, revision)
		return
	var item: ItemData = slot.get("item") as ItemData
	var available: int = int(slot.get("count", 0))
	if item == null or available <= 0 or requested_count > available:
		Net.send_corpse_transaction_result(peer_id, corpse_key, request_id, false, serialize_loot(main, corpse), revision, "Slot empty or count unavailable.")
		return
	# A PlayerZombie backpack contains separate loot slots. Do not transfer the
	# backpack itself until those slots are empty: its local loot UI packs them
	# into backpack metadata before removing the equipment slot.
	if corpse is PlayerZombie and slot_idx == PlayerZombie.SLOT_BACKPACK_EQUIP:
		for inner_idx in range(PlayerZombie.SLOT_BP_START, int(corpse.call("get_loot_slot_count"))):
			if corpse.call("get_loot_slot", inner_idx).get("item") != null:
				Net.send_corpse_transaction_result(peer_id, corpse_key, request_id, false, serialize_loot(main, corpse), revision, "Сначала заберите содержимое рюкзака.")
				return
	var reservation_key: String = "%s:%d" % [corpse_key, slot_idx]
	if main._network_corpse_slot_reservations.has(reservation_key):
		Net.send_corpse_transaction_result(peer_id, corpse_key, request_id, false, serialize_loot(main, corpse), revision, "Slot is being transferred.")
		return
	var offer_key: String = "%d:%d" % [peer_id, request_id]
	main._network_corpse_pending_offers[offer_key] = {
		"peer_id": peer_id, "request_id": request_id, "corpse_key": corpse_key,
		"slot": slot_idx, "item_id": item.id, "count": requested_count,
		"meta": (slot.get("meta", {}) as Dictionary).duplicate(true),
		"revision": revision
	}
	main._network_corpse_slot_reservations[reservation_key] = offer_key
	# Prevent host-side loot UI from mutating a slot while a client owns its offer.
	if main.loot_window != null and main.loot_window.visible and main.loot_window.current_corpse == corpse:
		main.loot_window.close_window()
	if main.loot_window != null and main.loot_window.visible and main.loot_window.current_corpse == corpse:
		main.loot_window.close_window()
	Net.send_corpse_item_offer(peer_id, corpse_key, request_id, item.id, requested_count,
		(slot.get("meta", {}) as Dictionary), revision)

func handle_item_offer(main, corpse_key: String, request_id: int, item_id: String, count: int, meta: Dictionary, _revision: int) -> void:
	if not NetUtil.is_client() or request_id <= 0 or corpse_key.is_empty() or item_id.is_empty() or count <= 0:
		return
	if main._network_corpse_client_grants.has(request_id):
		Net.commit_corpse_item(corpse_key, request_id, int(main._network_corpse_client_grants[request_id]))
		return
	var accepted_count: int = 0
	var db: Node = main.get_tree().root.get_node_or_null("GameDB")
	var item: ItemData = db.call("make_item_data", item_id) as ItemData if db != null and db.has_method("make_item_data") else null
	if main.player != null and main.player.inventory != null and item != null:
		accepted_count = main.player.inventory.get_add_capacity(item, clampi(count, 1, 9999), meta)
	# Keep the grant payload locally, but do not mutate inventory until the
	# host confirms that it has consumed the corpse slot.
	main._network_corpse_client_pending_items[request_id] = {
		"item": item, "count": accepted_count, "meta": meta.duplicate(true),
		"corpse_key": corpse_key
	}
	main._network_corpse_client_grants[request_id] = accepted_count
	main._network_corpse_client_grant_order.append(request_id)
	while main._network_corpse_client_grant_order.size() > main.MAX_CORPSE_CLIENT_GRANT_CACHE:
		var expired_id: int = main._network_corpse_client_grant_order.pop_front()
		main._network_corpse_client_grants.erase(expired_id)
	Net.commit_corpse_item(corpse_key, request_id, accepted_count)

func handle_item_commit(main, peer_id: int, corpse_key: String, request_id: int, accepted_count: int) -> void:
	if Net.mode != Net.MODE_HOST or peer_id <= 0 or request_id <= 0:
		return
	var offer_key: String = "%d:%d" % [peer_id, request_id]
	if not main._network_corpse_pending_offers.has(offer_key):
		# A repeated commit must replay the original result, never consume the
		# corpse slot a second time. Unknown commits receive no mutation.
		Net.replay_corpse_transaction_result(peer_id, request_id)
		return
	var offer: Dictionary = main._network_corpse_pending_offers[offer_key]
	var offered_corpse_key: String = str(offer.get("corpse_key", ""))
	var offered_count: int = int(offer.get("count", 0))
	# Ignore malformed commits without releasing the valid offer/reservation.
	if corpse_key != offered_corpse_key or accepted_count < 0 or accepted_count > offered_count:
		return
	var corpse: Node = find_corpse(main, offered_corpse_key)
	if corpse == null or not is_instance_valid(corpse):
		# The corpse may be removed while a client is holding an offer.
		# Release the slot reservation and resolve the request instead of
		# leaking pending state until peer/session teardown.
		var missing_reservation_key: String = "%s:%d" % [offered_corpse_key, int(offer.get("slot", -1))]
		main._network_corpse_pending_offers.erase(offer_key)
		main._network_corpse_slot_reservations.erase(missing_reservation_key)
		Net.send_corpse_transaction_result(peer_id, offered_corpse_key, request_id, false, [], -1, "Corpse removed during transfer.")
		return
	var revision: int = int(main._network_corpse_revisions.get(offered_corpse_key, 0))
	var slot_idx: int = int(offer.get("slot", -1))
	if slot_idx < 0 or slot_idx >= int(corpse.call("get_loot_slot_count")):
		main._network_corpse_pending_offers.erase(offer_key)
		main._network_corpse_slot_reservations.erase("%s:%d" % [offered_corpse_key, slot_idx])
		Net.send_corpse_transaction_result(peer_id, offered_corpse_key, request_id, false, serialize_loot(main, corpse), revision, "Corpse changed during transfer.")
		return
	var slot: Dictionary = corpse.call("get_loot_slot", slot_idx).duplicate(true)
	var item: ItemData = slot.get("item") as ItemData
	if item == null or item.id != str(offer.get("item_id", "")) or int(slot.get("count", 0)) < offered_count or (slot.get("meta", {}) as Dictionary) != (offer.get("meta", {}) as Dictionary):
		main._network_corpse_pending_offers.erase(offer_key)
		main._network_corpse_slot_reservations.erase("%s:%d" % [offered_corpse_key, slot_idx])
		Net.send_corpse_transaction_result(peer_id, offered_corpse_key, request_id, false, serialize_loot(main, corpse), revision, "Corpse slot changed during transfer.")
		return
	# All commit identity and slot checks passed; release the reservation once.
	var reservation_key: String = "%s:%d" % [offered_corpse_key, slot_idx]
	main._network_corpse_pending_offers.erase(offer_key)
	main._network_corpse_slot_reservations.erase(reservation_key)
	if accepted_count > 0:
		var remaining: int = int(slot.get("count", 0)) - accepted_count
		if remaining <= 0:
			corpse.call("set_loot_slot", slot_idx, {"item": null, "count": 0, "meta": {}})
		else:
			slot["count"] = remaining
			corpse.call("set_loot_slot", slot_idx, slot)
		revision = int(main._network_corpse_revisions.get(offered_corpse_key, revision + 1))
	var reason: String = "ok" if accepted_count > 0 else "Инвентарь заполнен — предмет остался у трупа."
	Net.send_corpse_transaction_result(peer_id, offered_corpse_key, request_id, accepted_count > 0,
		serialize_loot(main, corpse), revision, reason)


func apply_snapshot(main, corpse_key: String, snapshot: Array, revision: int) -> void:
	if Net.mode != Net.MODE_CLIENT or corpse_key.is_empty():
		return
	if revision < 0:
		if main.network_corpse_loot_window != null:
			main.network_corpse_loot_window.apply_snapshot_error(corpse_key)
		return
	var safe_snapshot: Array = []
	for raw_slot in snapshot:
		if typeof(raw_slot) != TYPE_DICTIONARY:
			return
		var slot: Dictionary = raw_slot
		var item_id: String = str(slot.get("item_id", ""))
		var count: int = int(slot.get("count", 0))
		var meta: Variant = slot.get("meta", {})
		if item_id.length() > 128 or count < 0 or count > 9999 or typeof(meta) != TYPE_DICTIONARY or (meta as Dictionary).size() > 32:
			return
		safe_snapshot.append({"item_id": item_id, "count": count, "meta": (meta as Dictionary).duplicate(true)})
	main._network_corpse_client_snapshots[corpse_key] = {"revision": revision, "slots": safe_snapshot}
	if main.network_corpse_loot_window != null:
		main.network_corpse_loot_window.apply_snapshot(corpse_key, safe_snapshot, revision)
	if main.player != null:
		main.player.status_message.emit("Получен снимок лута трупа от хоста.", 2.5)

func apply_transaction_result(main, corpse_key: String, request_id: int, accepted: bool, snapshot: Array, revision: int, reason: String) -> void:
	if Net.mode != Net.MODE_CLIENT or corpse_key.is_empty():
		return
	# A reliable result may be replayed after a retry; grant the inventory once.
	if not main._network_corpse_client_processed_results.has(request_id):
		var pending: Dictionary = main._network_corpse_client_pending_items.get(request_id, {}) as Dictionary
		if accepted and str(pending.get("corpse_key", "")) == corpse_key:
			var item: ItemData = pending.get("item") as ItemData
			var grant_count: int = int(pending.get("count", 0))
			var meta: Dictionary = pending.get("meta", {}) as Dictionary
			if item != null and grant_count > 0 and main.player != null and main.player.inventory != null:
				var remainder: int = main.player.inventory.add_item(item, grant_count, meta)
				if remainder > 0:
					main.player.status_message.emit("Не удалось разместить подтверждённый лут целиком.", 3.0)
		main._network_corpse_client_processed_results[request_id] = true
		main._network_corpse_client_processed_order.append(request_id)
		main._network_corpse_client_pending_items.erase(request_id)
		while main._network_corpse_client_processed_order.size() > main.MAX_CORPSE_CLIENT_GRANT_CACHE:
			main._network_corpse_client_processed_results.erase(main._network_corpse_client_processed_order.pop_front())
	if revision >= 0:
		apply_snapshot(main, corpse_key, snapshot, revision)
	if main.network_corpse_loot_window != null:
		main.network_corpse_loot_window.apply_transaction_result(corpse_key, snapshot, revision, reason)
	if main.player != null and not reason.is_empty():
		main.player.status_message.emit("Лут: " + reason, 2.5)

func _recover_guest_module(main, peer_id: int, corpse_key: String, request_id: int, corpse: Node, index: int, slot: Dictionary, revision: int) -> void:
	var uuid := Net.talent_uuid(peer_id)
	var item := slot.get("item") as ItemData
	if uuid.is_empty() or Net.pending_death_peers.has(peer_id) or item == null or not item.id.begins_with("suit_module_"):
		Net.send_corpse_transaction_result(peer_id, corpse_key, request_id, false, serialize_loot(main, corpse), revision, "Модуль недоступен.")
		return
	var id := item.id.trim_prefix("suit_module_")
	var state := NETWORK_SUIT_PROGRESS.host_state(main, uuid)
	var lost: Dictionary = state["suit_lost"].get(id, {})
	if lost.is_empty() or lost.get("token", "") != slot["meta"]["suit_loss_token"] or state["suit_owned"].has(id):
		Net.send_corpse_transaction_result(peer_id, corpse_key, request_id, false, serialize_loot(main, corpse), revision, "Модуль недоступен.")
		return
	var previous := state.duplicate(true)
	state["suit_lost"].erase(id)
	state["suit_owned"][id] = true
	state["suit_revision"] += 1
	NETWORK_SUIT_PROGRESS.store(main, uuid, state)
	corpse.call("set_loot_slot", index, {"item": null, "count": 0, "meta": {}})
	var saved: bool = main._save_all_state()
	if saved:
		Net.send_guest_suit_state(peer_id, str(main.save_manager.data.get("world_id", "")), state)
	else:
		NETWORK_SUIT_PROGRESS.store(main, uuid, previous)
		corpse.call("set_loot_slot", index, slot)
		main.save_manager.capture_level_entities(main.current_level, main.world_manager)
	var latest := int(main._network_corpse_revisions.get(corpse_key, revision))
	Net.send_corpse_transaction_result(peer_id, corpse_key, request_id, saved, serialize_loot(main, corpse), latest, "ok" if saved else "Не удалось сохранить возврат модуля.")
