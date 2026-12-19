extends RefCounted


func report_received(main, peer_id: int, death_pos: Vector3, location: int, level: int, inventory_snapshot: Dictionary) -> void:
	if Net.mode != Net.MODE_HOST:
		return
	if main.current_location != location or main.current_level != level or main.save_manager == null:
		Net.reject_player_death_report(peer_id, "host_location_changed")
		return

	var source_inventory: InventoryComponent = null
	var owns_source_inventory: bool = false
	if peer_id == 1:
		source_inventory = main.player.inventory if main.player != null else null
	else:
		source_inventory = main._deserialize_network_death_inventory(inventory_snapshot)
		owns_source_inventory = source_inventory != null
	if source_inventory == null:
		Net.reject_player_death_report(peer_id, "invalid_inventory_snapshot")
		return

	var consequences_applied: bool = main._apply_network_death_world_consequences(death_pos, location, level, source_inventory)
	if owns_source_inventory and is_instance_valid(source_inventory):
		source_inventory.free()
	if not consequences_applied:
		Net.reject_player_death_report(peer_id, "death_consequences_failed")
		return

	# Confirm only after the world-side loot/corpse/doppelganger result is stored.
	main.talents.death(peer_id)
	Net.resolve_player_death(peer_id, death_pos, location, level)


func death_confirmed(main, peer_id: int, death_pos: Vector3, location: int, level: int) -> void:
	# A stale confirmation for a different location must not affect any avatar.
	if main.current_location != location or main.current_level != level:
		return
	var local_peer_id: int = 1 if Net.mode == Net.MODE_HOST else main.multiplayer.get_unique_id()
	if peer_id != local_peer_id:
		if main.network_player_spawner != null:
			main.network_player_spawner.call("mark_remote_player_dead", peer_id, death_pos)
		return
	main._death_report_pending = false
	if main._is_player_dead:
		return
	main._network_death_owner_ready = false
	main._is_player_dead = true
	main._pending_death_pos = death_pos
	main._set_gameplay_active(false)
	if main.death_screen:
		main.death_screen.show_death(main.current_level, true, main.player.stats.death_summary())


func death_owner_committed(main, peer_id: int) -> void:
	var local_peer_id: int = 1 if Net.mode == Net.MODE_HOST else main.multiplayer.get_unique_id()
	if peer_id != local_peer_id or main.player == null or main.player.inventory == null:
		return
	main.player.inventory.clear_all_slots()
	main._grant_respawn_kit(main.player.inventory)
	if main.player.survival:
		if main.current_location == main.Location.SURFACE:
			main.player.survival.set_environment(SuitSurvivalComponent.EnvKind.BASE_HUB, 0.0)
		else:
			main.player.survival.safe_zone = true
		main.player.survival.reset_suit()
	main._network_death_owner_ready = true
	if main.death_screen != null:
		main.death_screen.allow_spectator_exit()
	if Net.is_client():
		main._checkpoint_client_inventory_at_safe_point()
		main._submit_guest_profile()


func report_rejected(main, peer_id: int, reason: String) -> void:
	var local_peer_id: int = 1 if Net.mode == Net.MODE_HOST else main.multiplayer.get_unique_id()
	if peer_id != local_peer_id:
		return
	main._death_report_pending = false
	push_warning("Хост отклонил сообщение о смерти: %s" % reason)
