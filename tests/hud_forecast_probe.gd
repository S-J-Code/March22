extends Node


func _ready() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	var bright: bool = "--bright-en" in args
	var size := Vector2i(1280, 720)
	if "--1080" in args:
		size = Vector2i(1920, 1080)
	elif "--wide" in args:
		size = Vector2i(3440, 1440)
	if bright:
		GameDB.set_locale("en")
	var game: Node = preload("res://scenes/main.tscn").instantiate()
	var target := SubViewport.new()
	target.size = size
	target.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(target)
	target.add_child(game)
	game._on_start_new_game("__hud_forecast_probe")
	await get_tree().create_timer(3.0).timeout

	var suit: SuitSurvivalComponent = game.player.survival
	var inv: InventoryComponent = game.player.inventory
	suit.set_process(false)
	suit.set_environment(SuitSurvivalComponent.EnvKind.MINE, 1.0, 0.0)
	suit.breaches = 0
	suit.patch_seconds_left.clear()
	suit.food = suit.max_stamina_food
	suit.water = suit.max_stamina_food
	suit.oxygen = suit.max_oxygen * 0.65
	inv.o2_tank_slot.meta["charge"] = suit.oxygen
	suit.battery = suit.max_battery * 0.48
	inv.battery_slot.meta["charge"] = suit.max_battery * 0.48
	inv.battery_slot.meta["max_charge"] = suit.max_battery
	inv.reset_battery_drain_history()
	inv.drain_equipped_battery(10.0)
	suit.battery = inv.get_battery_fill().x

	if bright:
		var environment := Environment.new()
		environment.background_mode = Environment.BG_COLOR
		environment.background_color = Color.WHITE
		environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
		environment.ambient_light_color = Color.WHITE
		environment.ambient_light_energy = 4.0
		target.get_camera_3d().environment = environment
		var backdrop := ColorRect.new()
		backdrop.color = Color("f4f5ec")
		backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
		game.ui_layer.add_child(backdrop)
		game.ui_layer.move_child(backdrop, 0)
		backdrop.set_anchors_preset(Control.PRESET_TOP_WIDE)
		backdrop.offset_bottom = 190

	await get_tree().create_timer(1.0).timeout
	var hud: HotbarUI = game.hotbar
	hud._do_refresh_survival_hud()
	await get_tree().process_frame
	await RenderingServer.frame_post_draw
	print("HUD_PROBE size=", size, " o2=", hud._o2_forecast_label.text, " battery=", hud._battery_forecast_label.text,
		" o2_rect=", hud._o2_forecast_label.get_global_rect(), " battery_rect=", hud._battery_forecast_label.get_global_rect())
	var layout_ok: bool = _verify_gauge_layout(hud)
	var out: String = "user://hud_forecast_probe_%dx%d_%s.png" % [size.x, size.y, "en" if bright else "ru"]
	var err: int = target.get_texture().get_image().save_png(out)
	print("HUD_PROBE saved ", ProjectSettings.globalize_path(out), " err=", err)
	get_tree().quit(0 if err == OK and layout_ok else 1)


func _verify_gauge_layout(hud: HotbarUI) -> bool:
	var bars: Array[ProgressBar] = [hud._o2_bar, hud._integrity_bar, hud._battery_bar]
	var reference: Rect2 = bars[0].get_global_rect()
	var percent_reference: Rect2 = bars[0].get_parent().get_node("Percent").get_global_rect()
	var ok := true
	for bar: ProgressBar in bars:
		var rect: Rect2 = bar.get_global_rect()
		var percent: Label = bar.get_parent().get_node("Percent")
		var percent_rect: Rect2 = percent.get_global_rect()
		ok = ok and is_equal_approx(rect.position.x, reference.position.x)
		ok = ok and rect.size.is_equal_approx(reference.size)
		ok = ok and is_equal_approx(percent_rect.position.x, percent_reference.position.x)
		ok = ok and percent_rect.size.is_equal_approx(percent_reference.size)
		ok = ok and percent_rect.position.x >= rect.end.x
		ok = ok and percent.text == "%d%%" % roundi(bar.value * 100.0 / maxf(bar.max_value, 1.0))
		print("HUD_GAUGE bar=", rect, " percent=", percent.text, " column=", percent_rect)
	for forecast: Label in [hud._o2_forecast_label, hud._battery_forecast_label]:
		ok = ok and forecast.get_global_rect().is_equal_approx(forecast.get_parent().get_global_rect())
		ok = ok and forecast.horizontal_alignment == HORIZONTAL_ALIGNMENT_CENTER
		ok = ok and forecast.vertical_alignment == VERTICAL_ALIGNMENT_CENTER
		ok = ok and forecast.get_theme_color("font_color") == Color.WHITE
	print("HUD_LAYOUT ", "PASS" if ok else "FAIL")
	return ok
