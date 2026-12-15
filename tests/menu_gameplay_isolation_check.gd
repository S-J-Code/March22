extends Node

var failures: int = 0


func check(condition: bool, label: String) -> void:
	if not condition:
		failures += 1
		print("FAIL: ", label)


func _ready() -> void:
	call_deferred("run_checks")


func run_checks() -> void:
	var main: Variant = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().process_frame
	var survival: SuitSurvivalComponent = main.player.survival
	check(not main._gameplay_active, "меню запускается без игрового процесса")
	check(not survival.can_process(), "выживание отключено в меню")
	check(not main.hotbar.visible and not main.top_buff_bar.visible, "HUD скрыт в меню")

	main._session_active = true
	main._set_gameplay_active(true)
	main.player.inventory.o2_tank_slot = {"item": null, "count": 0, "meta": {}}
	survival.set_environment(SuitSurvivalComponent.EnvKind.MINE, 1.0)
	await get_tree().create_timer(0.35).timeout
	check(survival.suffocation_timer > 0.0, "в шахте удушье работает")
	check(main.hotbar.visible and main.top_buff_bar.visible, "HUD доступен в игре")

	# Пустые данные сохранения исключают запись пользовательских слотов.
	main._reset_to_main_menu(true)
	var timer_at_exit: float = survival.suffocation_timer
	await get_tree().create_timer(0.35).timeout
	check(is_equal_approx(survival.suffocation_timer, timer_at_exit), "удушье остановлено в меню")
	check(not survival.can_process() and not main.player.visible, "дерево игрока отключено")
	check(not main.hotbar.visible and not main.top_buff_bar.visible and not main.notification_feed.visible, "игровой HUD скрыт")
	check(not main.death_screen._warn_active, "предупреждение удушья скрыто")
	check(main.notification_feed._history.is_empty(), "уведомления сессии очищены")

	main._session_active = true
	main._enter_location_session(main.Location.BASE, 0, false)
	main._reset_to_main_menu(false)
	await get_tree().create_timer(0.2).timeout
	check(main.current_scene_root == null and not main._gameplay_active, "отменённая загрузка не запускает уровень в меню")

	# Полный вход на базу, переход в шахту и выход с сохранением в памяти.
	main.save_manager.write_enabled = false
	main._on_start_new_game("menu_isolation_test", 12345)
	for frame in range(180):
		if not main._is_transitioning:
			break
		await get_tree().process_frame
	check(main.base_world != null and main._gameplay_active, "база загружена и игрок активен")
	if main._gameplay_active:
		main._enter_level_session(1, false)
		for frame in range(300):
			if not main._is_transitioning:
				break
			await get_tree().process_frame
		check(main.mine_level != null and main._gameplay_active, "шахта загружена и игрок активен")
		main.player.inventory.o2_tank_slot = {"item": null, "count": 0, "meta": {}}
		await get_tree().create_timer(0.2).timeout
		check(survival.suffocation_timer > 0.0, "без баллона в шахте идёт отсчёт")
		var old_level: Node = main.current_scene_root
		main._on_save_and_menu_requested()
		await get_tree().create_timer(0.3).timeout
		check(main.current_scene_root == null and main.base_world == null, "локация выгружена после сохранения")
		check(not is_instance_valid(old_level), "узел шахты удалён")
		check(float(main.save_manager.player_profile.get("player_survival", {}).get("suffocation_timer", 0.0)) > 0.0, "состояние сохранено до отключения")
		check(not survival.can_process() and main.save_menu.visible, "после сохранения активно только меню")
		check(main.notification_feed._history.is_empty() and not main.death_screen._warn_active, "предупреждения не появляются после выхода")
	main.queue_free()
	print("menu_gameplay_isolation_check: failures=", failures)
	get_tree().quit(1 if failures > 0 else 0)
