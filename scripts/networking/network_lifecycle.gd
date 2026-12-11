# T-54.9: Cleanup network transaction state on peer/session lifecycle events.
extends RefCounted

func peer_left(main, peer_id: int) -> void:
	main._network_pickaxe_ore_accum.erase(peer_id)
	# Release pickup offers only when their requesting peer disconnects.
	var pickup_offer_prefix: String = "%d:" % peer_id
	for pickup_offer_key in main._network_pickup_offers.keys():
		if not str(pickup_offer_key).begins_with(pickup_offer_prefix):
			continue
		var pickup_offer: Dictionary = main._network_pickup_offers[pickup_offer_key]
		var pickup_net_id: int = int(pickup_offer.get("net_id", 0))
		if str(main._network_pickup_prop_reservations.get(pickup_net_id, "")) == str(pickup_offer_key):
			main._network_pickup_prop_reservations.erase(pickup_net_id)
		var reserved_pickup: WorldPickup = main._find_world_pickup_by_net_id(pickup_net_id)
		if reserved_pickup != null:
			reserved_pickup.network_reserved = false
		main._network_pickup_offers.erase(pickup_offer_key)
	var offer_prefix: String = "%d:" % peer_id
	for offer_key in main._network_corpse_pending_offers.keys():
		if str(offer_key).begins_with(offer_prefix):
			var offer: Dictionary = main._network_corpse_pending_offers[offer_key]
			var reservation_key: String = "%s:%d" % [str(offer.get("corpse_key", "")), int(offer.get("slot", -1))]
			main._network_corpse_slot_reservations.erase(reservation_key)
			main._network_corpse_pending_offers.erase(offer_key)
	var rate_prefix: String = "%d:" % peer_id
	for raw_key in main._network_combat_events._rate_ms.keys():
		if str(raw_key).begins_with(rate_prefix):
			main._network_combat_events._rate_ms.erase(raw_key)
	for rate_key in main._network_brush_rate_ms.keys():
		if str(rate_key).begins_with("%d:" % peer_id):
			main._network_brush_rate_ms.erase(rate_key)
	if main.network_player_spawner != null:
		main.network_player_spawner.call("despawn_remote_avatar", peer_id)

func session_ended(main) -> void:
	if main.save_manager != null:
		main.save_manager.write_enabled = true
	main._network_combat_events._rate_ms.clear()
	main._network_pickup_offers.clear()
	main._network_pickup_prop_reservations.clear()
	main._network_pickup_client_results.clear()
	main._network_pickup_client_result_order.clear()
	main._network_corpse_pending_offers.clear()
	main._network_corpse_slot_reservations.clear()
	main._network_corpse_client_grants.clear()
	main._network_corpse_client_grant_order.clear()
	main._network_corpse_client_pending_items.clear()
	main._network_corpse_client_processed_results.clear()
	main._network_corpse_client_processed_order.clear()
	main._network_corpse_client_snapshots.clear()
	if main.network_corpse_loot_window != null:
		main.network_corpse_loot_window.close_window()
	if main.network_player_spawner != null:
		main.network_player_spawner.call("clear_remote_avatars")
