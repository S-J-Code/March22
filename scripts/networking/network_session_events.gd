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


func status_changed(main, status: String) -> void:
	if status.begins_with("handshake_rejected:"):
		var reason: String = status.get_slice(":", 1)
		var messages: Dictionary = {
			"raid_in_progress": "РЕЙД УЖЕ ИДЁТ · подключение запрещено",
			"session_full": "СЕССИЯ ЗАПОЛНЕНА · достигнут лимит игроков",
			"protocol_mismatch": "НЕСОВМЕСТИМАЯ ВЕРСИЯ СЕТЕВОГО ПРОТОКОЛА",
			"game_version_mismatch": "НЕСОВМЕСТИМАЯ ВЕРСИЯ ИГРЫ",
			"generator_version_mismatch": "НЕСОВМЕСТИМАЯ ВЕРСИЯ ГЕНЕРАТОРА МИРА",
			"data_mismatch": "ИГРОВЫЕ ДАННЫЕ НЕ СОВПАДАЮТ",
			"duplicate_player": "ЭТОТ ПРОФИЛЬ УЖЕ ПОДКЛЮЧЁН",
			"invalid_uuid": "ОШИБКА ИДЕНТИФИКАТОРА ИГРОКА",
			"invalid_name": "НЕКОРРЕКТНОЕ ИМЯ ИГРОКА",
			"invalid_handshake": "НЕКОРРЕКТНЫЕ ДАННЫЕ HANDSHAKE"
		}
		if main.save_menu != null:
			main.save_menu.show_network_status(str(messages.get(reason, "ПОДКЛЮЧЕНИЕ ОТКЛОНЕНО: %s" % reason)))
		return
	if status == "handshake_timeout":
		if main.save_menu != null:
			main.save_menu.show_network_status("ТАЙМАУТ HANDSHAKE · хост не ответил за 5 секунд")
		return
	if status == "server_disconnected" and Net.mode == Net.MODE_CLIENT:
		if main.save_menu != null:
			main.save_menu.show_network_status("Соединение с хостом потеряно")
		# Do not capture or save the remote session world into the local slot.
		main._reset_to_main_menu(false)
	if main.save_menu == null:
		return
	match status:
		"connected":
			main.save_menu.show_network_status("Связь установлена · проверяем версию протокола...")
		"handshake_ok":
			main.save_menu.show_network_status("СОЕДИНЕНИЕ УСТАНОВЛЕНО · протокол совместим")
		"connection_failed":
			main.save_menu.show_network_status("ОШИБКА ПОДКЛЮЧЕНИЯ · проверьте IP и брандмауэр")
		"server_disconnected":
			main.save_menu.show_network_status("ХОСТ ОТКЛЮЧИЛСЯ")
