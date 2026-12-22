extends RefCounted
const NETWORK_SUIT_PROGRESS = preload("res://scripts/networking/network_suit_progress.gd")

var _pending: Dictionary = {}
var _flush_scheduled: bool = false

func report_received(main, peer_id: int, death_pos: Vector3, location: int, level: int,
		inventory_snapshot: Dictionary, death_id: String) -> void:
	if Net.mode != Net.MODE_HOST:
		return
	if main.current_location != location or main.current_level != level or main.save_manager == null or main._is_transitioning:
		Net.reject_player_death_report(peer_id, "host_location_changed")
		return
	_pending[peer_id] = {"position": death_pos, "location": location, "level": level,
		"inventory": inventory_snapshot, "id": death_id, "world": str(main.save_manager.data.get("world_id", ""))}
	if not _flush_scheduled:
		_flush_scheduled = true
		_flush.call_deferred(main)


func _flush(main) -> void:
	_flush_scheduled = false
	var reports := _pending
	_pending = {}
	if not is_instance_valid(main) or Net.mode != Net.MODE_HOST or main.save_manager == null:
		return
	var events: Array[Dictionary] = []
	var accepted: Dictionary = {}
	for peer_id: int in reports:
		var report: Dictionary = reports[peer_id]
		if not Net.pending_death_peers.has(peer_id):
			continue
		if report.world != main.save_manager.data.get("world_id", "") \
				or main.current_location != report.location or main.current_level != report.level or main._is_transitioning:
			Net.reject_player_death_report(peer_id, "host_location_changed")
			continue
		var event := _apply_report(main, peer_id, report)
		if not event.is_empty():
			events.append(event)
			accepted[peer_id] = event
	if events.is_empty():
		return
	main._commit_entity_deaths(events)
	var world: String = main.save_manager.data.get("world_id", "")
	if not main._save_all_state():
		while true:
			await main.get_tree().create_timer(1.0).timeout
			if not is_instance_valid(main) or Net.mode != Net.MODE_HOST or main.save_manager.data.get("world_id", "") != world:
				return
			if main.save_manager.save_game():
				break
	main._publish_entity_view()
	for peer_id: int in accepted:
		var report: Dictionary = reports[peer_id]
		if peer_id != 1:
			var uuid := Net.talent_uuid(peer_id)
			Net.send_guest_suit_state(peer_id, world, NETWORK_SUIT_PROGRESS.host_state(main, uuid))
		Net.resolve_player_death(peer_id, report.position, report.location, report.level,
			bool(accepted[peer_id].first_mine_death), str(accepted[peer_id].id))


func _apply_report(main, peer_id: int, report: Dictionary) -> Dictionary:
	var event: Dictionary = main._entity_death_event(peer_id, report.location, report.level)
	if event.id != report.id or str(event.actor).is_empty():
		Net.reject_player_death_report(peer_id, "stale_death_id")
		return {}
	var source_inventory: InventoryComponent = null
	if peer_id == 1:
		source_inventory = main.player.inventory if main.player != null else null
	else:
		source_inventory = main._deserialize_network_death_inventory(report.inventory)
	if source_inventory == null:
		Net.reject_player_death_report(peer_id, "invalid_inventory_snapshot")
		return {}
	var guest_uuid := str(event.actor) if peer_id != 1 else ""
	if not main._apply_death_world_consequences(report.position, report.location, report.level, source_inventory, event, guest_uuid):
		if peer_id != 1:
			source_inventory.free()
		Net.reject_player_death_report(peer_id, "death_consequences_failed")
		return {}
	event.lost_free = main.talents.death(peer_id, false)
	var grant_tank: bool = main._should_grant_respawn_tank(source_inventory, report.location)
	source_inventory.clear_all_slots()
	main._grant_respawn_kit(source_inventory, grant_tank)
	if peer_id == 1:
		main.save_manager.player_profile["entity_death_id"] = event.id
		_reset_owner_suit(main)
	else:
		var profile: Dictionary = main.save_manager.guest_profiles.get_or_add(event.actor, {})
		profile.player_inventory = SaveManager.inventory_snapshot(source_inventory)
		profile.player_survival = NETWORK_SUIT_PROGRESS.host_state(main, guest_uuid)
		profile.entity_death_id = event.id
		source_inventory.free()
	return event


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


func death_owner_committed(main, peer_id: int, death_id: String) -> void:
	var local_peer_id: int = 1 if Net.mode == Net.MODE_HOST else main.multiplayer.get_unique_id()
	if peer_id != local_peer_id or main.player == null or main.player.inventory == null:
		return
	if Net.is_client():
		var state := EntityState.migrate(main.save_manager.data)
		var participant: Dictionary = state.participants.get_or_add(Net.local_uuid, {"life": 1, "streak": 0})
		var event: Dictionary = main._entity_death_event(peer_id, main.current_location, main.current_level)
		if event.id != death_id:
			return
		participant.life = int(participant.life) + 1
		main.player.inventory.clear_all_slots()
		main._grant_respawn_kit(main.player.inventory, main._death_respawn_with_tank)
		_reset_owner_suit(main)
		main.save_manager.player_profile["entity_death_id"] = death_id
		ClientChestInventoryRecovery.commit_inventory(main.save_manager, main.player.inventory, death_id,
			Net.client_chest_world_id, 0, main.player.survival)
	main._network_death_owner_ready = true
	if main.death_screen != null:
		main.death_screen.allow_spectator_exit()
	if Net.is_client():
		main._checkpoint_client_inventory_at_safe_point()
		main._submit_guest_profile()


func _reset_owner_suit(main) -> void:
	if main.player.survival:
		if main.current_location == main.Location.SURFACE:
			main.player.survival.set_environment(SuitSurvivalComponent.EnvKind.BASE_HUB, 0.0)
		else:
			main.player.survival.safe_zone = true
		main.player.survival.reset_suit()


func report_rejected(main, peer_id: int, reason: String) -> void:
	var local_peer_id: int = 1 if Net.mode == Net.MODE_HOST else main.multiplayer.get_unique_id()
	if peer_id != local_peer_id:
		return
	main._death_report_pending = false
	push_warning("Хост отклонил сообщение о смерти: %s" % reason)
