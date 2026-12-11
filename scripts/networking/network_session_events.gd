extends RefCounted
class_name NetworkSessionEvents

func handshake_succeeded(main, peer_id: int) -> void:
	if main.network_player_spawner == null or main.player == null:
		return
	# Пока создаём аватар в стартовой зоне рядом с локальным игроком.
	# Точную позицию и движение подключим отдельным этапом репликации.
	var spawn_pos: Vector3 = main.player.global_position + Vector3(2.0, 0.0, 0.0)
	main.network_player_spawner.call("spawn_remote_avatar", peer_id, spawn_pos, 0.0)
	# A peer may reconnect after the host has already entered the expedition.
	# Send the current authoritative world state directly to that peer.
	if Net.mode == Net.MODE_HOST and main._session_active and main.save_manager != null:
		var shared_data: Dictionary = main.save_manager.data.duplicate(true)
		if not shared_data.is_empty():
			Net.send_expedition_loaded_to_peer(peer_id, shared_data)
