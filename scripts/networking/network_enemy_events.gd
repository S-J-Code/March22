extends RefCounted
## T-54.9: клиентская репликация сетевых врагов и выдача XP.

func spawn_received(main, net_id: int, enemy_id: String, spawn_key: String,
		position: Vector3, yaw: float) -> void:
	if not NetUtil.is_client() or main.current_location != main.Location.MINE 			or main.world_manager == null or not is_instance_valid(main.world_manager):
		return
	main.world_manager.spawn_network_enemy(net_id, enemy_id, spawn_key, position, yaw)

func despawn_received(main, net_id: int, reason: String) -> void:
	if not NetUtil.is_client() or main.current_location != main.Location.MINE 			or main.world_manager == null or not is_instance_valid(main.world_manager):
		return
	main.world_manager.remove_network_enemy(net_id, reason)

func snapshot_requested(main, peer_id: int) -> void:
	if not NetUtil.is_authority() or NetUtil.is_offline():
		return
	var enemies: Array = []
	if main.current_location == main.Location.MINE and main.world_manager != null 			and is_instance_valid(main.world_manager):
		enemies = main.world_manager.get_network_enemy_snapshot()
	Net.send_enemy_snapshot(peer_id, enemies)

func snapshot_received(main, enemies: Array) -> void:
	if not NetUtil.is_client() or main.current_location != main.Location.MINE 			or main.world_manager == null or not is_instance_valid(main.world_manager):
		return
	main.world_manager.apply_network_enemy_snapshot(enemies)

func states_received(main, sequence: int, states: Array) -> void:
	if not NetUtil.is_client() or main.current_location != main.Location.MINE 			or main.world_manager == null or not is_instance_valid(main.world_manager):
		return
	main.world_manager.apply_network_enemy_states(sequence, states)

func died_received(main, net_id: int, enemy_id: String, spawn_key: String,
		death_position: Vector3, yaw: float, dismembered: bool) -> void:
	if not NetUtil.is_client() or main.current_location != main.Location.MINE 			or main.world_manager == null or not is_instance_valid(main.world_manager):
		return
	main.world_manager.apply_network_enemy_death(net_id, enemy_id, spawn_key,
		death_position, yaw, dismembered)

func damaged_received(main, net_id: int, amount: float, direction: Vector3,
		hit_position: Vector3, damage_type: int, crit: bool,
		current_health: float, max_health: float) -> void:
	if not NetUtil.is_client() or main.current_location != main.Location.MINE 			or main.world_manager == null or not is_instance_valid(main.world_manager):
		return
	main.world_manager.apply_network_enemy_hit(net_id, amount, direction, hit_position,
		damage_type, crit, current_health, max_health)

func kill_xp_received(main, enemy_id: String, xp_reward: int) -> void:
	if not NetUtil.is_client() or main.player == null or main.player.stats == null:
		return
	main.player.stats.add_xp(xp_reward if xp_reward > 0 else 25, "kill:" + enemy_id)

func combat_result_received(main, request_id: int, accepted: bool, reason: String) -> void:
	if main.player != null:
		main.player.handle_network_combat_result(request_id, accepted, reason)
