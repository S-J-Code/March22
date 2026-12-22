# T-54.9: Host-authoritative drop and pickup transaction handlers.
extends RefCounted
const ThrowPlacement = preload("res://scripts/player/throw_placement.gd")

func handle_drop_requested(main, peer_id: int, item_id: String, count: int, meta: Dictionary, pos: Vector3, velocity: Vector3, request_id: int) -> void:
	if Net.mode != Net.MODE_HOST or main.world_manager == null or not is_instance_valid(main.world_manager):
		Net.complete_drop_request(peer_id, request_id, false)
		return
	if item_id.is_empty() or count <= 0 or count > 9999 or meta.size() > 32 \
			or not pos.is_finite() or not velocity.is_finite() or velocity.length() > 20.0:
		Net.complete_drop_request(peer_id, request_id, false)
		return
	var avatar: Node3D = null
	if peer_id == 1:
		avatar = main.player
	elif main.network_player_spawner != null:
		var avatars: Dictionary = main.network_player_spawner.get("avatars_by_peer")
		avatar = avatars.get(peer_id) as Node3D
	if avatar == null or not is_instance_valid(avatar) or main._get_network_actor_position(peer_id).distance_to(pos) > 3.2:
		Net.complete_drop_request(peer_id, request_id, false)
		return
	if not ThrowPlacement.is_reachable(avatar, pos, main._get_network_actor_position(peer_id)):
		Net.complete_drop_request(peer_id, request_id, false)
		return
	if Vector2(velocity.x, velocity.z).length_squared() > 0.01 and not ThrowPlacement.has_release_clearance(
			avatar, pos, main._get_network_actor_position(peer_id), velocity):
		Net.complete_drop_request(peer_id, request_id, false)
		return
	var db: Node = main.get_tree().root.get_node_or_null("GameDB")
	if db == null or not db.has_method("make_item_data"):
		Net.complete_drop_request(peer_id, request_id, false)
		return
	var item: ItemData = db.call("make_item_data", item_id) as ItemData
	if item == null or not item.can_drop:
		Net.complete_drop_request(peer_id, request_id, false)
		return
	main.world_manager.spawn_pickup(item, count, pos, velocity, meta)
	if item_id == "entity_cargo":
		main._track_entity_cargo_owner(meta, 0)
	Net.complete_drop_request(peer_id, request_id, true)


func handle_flare_drop_requested(main, peer_id: int, pos: Vector3, velocity: Vector3, burn_left: float, lit: bool) -> void:
	if Net.mode != Net.MODE_HOST or main.world_manager == null or not is_instance_valid(main.world_manager):
		return
	if not pos.is_finite() or not velocity.is_finite() or velocity.length() > 20.0 or burn_left < -1.0 or burn_left > 300.0:
		return
	var avatar: Node3D = null
	if peer_id == 1:
		avatar = main.player
	elif main.network_player_spawner != null:
		var avatars: Dictionary = main.network_player_spawner.get("avatars_by_peer")
		avatar = avatars.get(peer_id) as Node3D
	if avatar == null or not is_instance_valid(avatar) or main._get_network_actor_position(peer_id).distance_to(pos) > 3.2:
		return
	if not ThrowPlacement.is_reachable(avatar, pos, main._get_network_actor_position(peer_id)):
		return
	if Vector2(velocity.x, velocity.z).length_squared() > 0.01 and not ThrowPlacement.has_release_clearance(
			avatar, pos, main._get_network_actor_position(peer_id), velocity):
		return
	main.world_manager.spawn_flare(pos, velocity, burn_left, lit)


func handle_pickup_requested(main, peer_id: int, net_id: int, requested_count: int, request_id: int) -> void:
	if Net.mode != Net.MODE_HOST or main.world_manager == null or not is_instance_valid(main.world_manager):
		Net.complete_pickup_request(peer_id, request_id, false)
		return
	var avatar: Node3D = main.player if peer_id == 1 else null
	if peer_id != 1 and main.network_player_spawner != null:
		var avatars: Dictionary = main.network_player_spawner.get("avatars_by_peer")
		avatar = avatars.get(peer_id) as Node3D
	var pickup: WorldPickup = null
	for node in main.get_tree().get_nodes_in_group("world_pickups"):
		if int(node.get("net_id")) == net_id and node is WorldPickup:
			pickup = node as WorldPickup
			break
	if avatar == null or not is_instance_valid(avatar) or pickup == null or not is_instance_valid(pickup):
		Net.complete_pickup_request(peer_id, request_id, false)
		return
	if main._get_network_actor_position(peer_id).distance_to(pickup.global_position) > 3.2:
		Net.complete_pickup_request(peer_id, request_id, false)
		return
	# One live offer per prop prevents two clients from receiving the same stack.
	if main._network_pickup_prop_reservations.has(net_id):
		Net.complete_pickup_request(peer_id, request_id, false)
		return
	# Offer the current stack first. The client reports the accepted amount via
	# pickup_commit; the host remains authoritative and only consumes that amount.
	var payload: Dictionary = {"net_id": net_id, "item_id": pickup.item_data.id,
		"count": mini(pickup.count, requested_count), "meta": pickup.meta_data.duplicate(true)}
	var offer_key: String = "%d:%d" % [peer_id, request_id]
	main._network_pickup_offers[offer_key] = {"net_id": net_id, "offered_count": mini(pickup.count, requested_count),
		"created_ms": Time.get_ticks_msec(), "peer_id": peer_id}
	main._network_pickup_prop_reservations[net_id] = offer_key
	pickup.network_reserved = true
	Net.complete_pickup_request(peer_id, request_id, true, payload)


func handle_pickup_commit(main, peer_id: int, request_id: int, accepted_count: int) -> void:
	if Net.mode != Net.MODE_HOST or main.world_manager == null or not is_instance_valid(main.world_manager):
		return
	# The pending offer is keyed by peer/request and resolved against the live prop.
	# Replayed ACKs are harmless because an already-consumed amount is capped at zero.
	var key: String = "%d:%d" % [peer_id, request_id]
	if not main._network_pickup_offers.has(key):
		return
	var offer: Dictionary = main._network_pickup_offers[key]
	main._network_pickup_offers.erase(key)
	var net_id: int = int(offer.get("net_id", 0))
	if str(main._network_pickup_prop_reservations.get(net_id, "")) == key:
		main._network_pickup_prop_reservations.erase(net_id)
	var pickup: WorldPickup = main._find_world_pickup_by_net_id(net_id)
	if pickup != null:
		pickup.network_reserved = false
	if pickup == null or not is_instance_valid(pickup):
		return
	var accepted: int = clampi(accepted_count, 0, int(offer.get("offered_count", 0)))
	if accepted <= 0:
		return
	if pickup.item_data != null and pickup.item_data.id == "entity_cargo":
		main._track_entity_cargo_owner(pickup.meta_data, peer_id)
	pickup.count -= accepted
	if pickup.count <= 0:
		pickup.queue_free()
		Net.broadcast_prop_remove(net_id)
	else:
		Net.broadcast_prop_state({"net_id": net_id, "position": pickup.global_position,
			"rotation": pickup.global_rotation, "velocity": pickup.linear_velocity,
			"count": pickup.count})


func handle_pickup_result(main, request_id: int, accepted: bool, prop: Dictionary) -> void:
	# Reliable RPC retries or a cached host response must never grant the same
	# offered stack twice on this client.
	if main._network_pickup_client_results.has(request_id):
		return
	main._network_pickup_client_results[request_id] = true
	main._network_pickup_client_result_order.append(request_id)
	while main._network_pickup_client_result_order.size() > main.MAX_PICKUP_CLIENT_RESULT_CACHE:
		main._network_pickup_client_results.erase(main._network_pickup_client_result_order.pop_front())
	if NetUtil.is_client():
		for node in main.get_tree().get_nodes_in_group("world_pickups"):
			if node is WorldPickup and int(node.get("pickup_request_id")) == request_id:
				(node as WorldPickup).pickup_request_pending = false
				(node as WorldPickup).pickup_request_id = 0
	if not NetUtil.is_client() or main.player == null or main.player.inventory == null:
		return
	if not accepted:
		main.player.status_message.emit("Не удалось подобрать предмет", 1.5)
		return
	var db: Node = main.get_tree().root.get_node_or_null("GameDB")
	if db == null or not db.has_method("make_item_data"):
		return
	var item: ItemData = db.call("make_item_data", str(prop.get("item_id", ""))) as ItemData
	if item == null:
		return
	var count: int = clampi(int(prop.get("count", 1)), 1, 9999)
	var leftover: int = main.player.inventory.add_item(item, count, prop.get("meta", {}) as Dictionary)
	var accepted_count: int = clampi(count - leftover, 0, count)
	Net.commit_pickup(request_id, accepted_count)
	if accepted_count == 0:
		main.player.status_message.emit("Нет места в рюкзаке!", 1.5)
	elif accepted_count < count:
		main.player.status_message.emit("Не хватает места: предмет получен частично.", 2.0)
	else:
		main.player.status_message.emit("Предмет подобран", 1.2)


