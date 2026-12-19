extends Node

func _ready() -> void:
	var game = preload("res://scenes/main.tscn").instantiate()
	add_child(game)
	game._on_start_new_game("__hud_locale_check")
	await get_tree().create_timer(2.0).timeout
	var failures := 0
	for locale: String in ["ru", "en", "ru"]:
		GameDB.set_locale(locale)
		await get_tree().process_frame
		var header: Label = game.hotbar.find_child("ContainersHeader", true, false)
		var expected: Array = ["Стройка [B]", "КОНТЕЙНЕРЫ", "ЛОГ [L]"] if locale == "ru" else ["Build [B]", "CONTAINERS", "LOG [L]"]
		var actual: Array[String] = [game.build_toggle_btn.text, header.text, game.notification_feed._toggle_btn.text]
		if actual != expected:
			failures += 1
			push_error(str(actual))
		game.notification_feed.set_expanded(true)
		if game.notification_feed._toggle_btn.text != GameDB.t("HUD_LOG_COLLAPSE"):
			failures += 1
		game.notification_feed.set_expanded(false)
	print("HUD locale failures=", failures)
	get_tree().quit(1 if failures else 0)

