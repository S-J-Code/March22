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
		if is_instance_valid(main.base_world):
			main.save_manager.capture_base_stations(main.base_world)
		var shared_data: Dictionary = main.save_manager.data.duplicate(true)
		if not shared_data.is_empty():
			Net.send_expedition_loaded_to_peer(peer_id, shared_data, main.save_manager.guest_profiles)
			if is_instance_valid(main.base_world) and main.base_world.chest != null:
				Net.send_base_chest_snapshot_to_peer(peer_id, main.base_world.chest.get_save_data(), main._base_chest_revision)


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
			main.save_menu.show_network_status(
				GameDB.t("NET_HANDSHAKE_TIMEOUT", "Хост не ответил за %d с. Попробуйте подключиться снова.")
				% (Net.HANDSHAKE_TIMEOUT_MS / 1000.0))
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
			main.save_menu.show_network_status(GameDB.t("NET_VERIFYING", "Проверяем совместимость игры, ждём ответа хоста…"))
		"handshake_ok":
			main.save_menu.show_network_status(GameDB.t("NET_WAITING_FOR_HOST_START", "Подключено. Ждём, пока хост запустит экспедицию…"))
		"connection_failed":
			main.save_menu.show_network_status("ОШИБКА ПОДКЛЮЧЕНИЯ · проверьте IP и брандмауэр")
		"server_disconnected":
			main.save_menu.show_network_status("ХОСТ ОТКЛЮЧИЛСЯ")


func peer_joined(main, peer_id: int) -> void:
	if main.save_menu != null and Net.mode == Net.MODE_HOST:
		main.save_menu.show_network_status("КЛИЕНТ %d ПОДКЛЮЧИЛСЯ · проверяем протокол..." % peer_id)

func host_requested(main) -> void:
	var result: Error = Net.host_session()
	if result == OK:
		main.save_menu.show_network_status("ХОСТ ЗАПУЩЕН · порт %d · ожидаем подключение" % Net.DEFAULT_PORT)
	else:
		main.save_menu.show_network_status("Не удалось создать сервер (код %d)" % result)

func start_requested(main) -> void:
	if Net.mode == Net.MODE_CLIENT:
		main.save_menu.show_network_status("СОЕДИНЕНИЕ УСТАНОВЛЕНО · сохранение выбирает HOST")
		return
	if Net.mode != Net.MODE_HOST:
		main.save_menu.show_network_status("СНАЧАЛА СОЗДАЙТЕ HOST ИЛИ ПОДКЛЮЧИТЕСЬ К СЕССИИ")
		return
	if not Net.handshake_complete:
		main.save_menu.show_network_status("HOST ЗАПУЩЕН · ДОЖДИТЕСЬ ПОДКЛЮЧЕНИЯ И ПРОВЕРКИ КЛИЕНТА")
		return
	main.save_menu.show_slots("network")

func load_requested(main, slot: String) -> void:
	if Net.mode != Net.MODE_HOST or not Net.handshake_complete:
		main.save_menu.show_network_status("Для загрузки сетевого сохранения нужен HOST и подключённый клиент")
		return
	if main.save_manager == null or not main.save_manager.load_game(slot):
		main.save_menu.show_network_status("Не удалось загрузить сохранение %s" % slot)
		return
	Net.broadcast_expedition_loaded(main.save_manager.data, main.save_manager.guest_profiles)
	main._start_loaded_game(true)

func session_started(main, mode: int) -> void:
	if main.save_manager != null:
		main.save_manager.write_enabled = mode != Net.MODE_CLIENT
	if mode == Net.MODE_HOST:
		Net.set_authoritative_location_state(int(main.current_location), main.current_level)

func join_requested(main, address: String) -> void:
	var result: Error = Net.join_session(address)
	if result == OK:
		main.save_menu.show_network_status(
			GameDB.t("NET_CONNECTING_WAIT", "Ждём подключения к %s:%d (до %d с)…")
			% [address, Net.DEFAULT_PORT, Net.HANDSHAKE_TIMEOUT_MS / 1000.0])
	else:
		main.save_menu.show_network_status("Не удалось подключиться (код %d)" % result)

func player_pose_received(main, peer_id: int, stamp: int, world_position: Vector3, yaw: float, flashlight_on: bool, moving: bool, equipped_tool: int, sneaking: bool, pistol_battery_present: bool, has_ore_canister: bool, ore_fill_ratio: float, has_slag_canister: bool, slag_fill_ratio: float, has_backpack: bool, suit_powered: bool, patch_progress: float = -1.0, suit_leaking: bool = false, helping: bool = false) -> void:
	if main.network_player_spawner != null and peer_id != main.get_tree().get_multiplayer().get_unique_id():
		main.network_player_spawner.call("update_remote_pose", peer_id, world_position, yaw, flashlight_on, moving, equipped_tool, sneaking, pistol_battery_present, has_ore_canister, ore_fill_ratio, has_slag_canister, slag_fill_ratio, has_backpack, stamp, suit_powered, patch_progress, suit_leaking, helping)
