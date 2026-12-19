extends Node
func _ready() -> void:
	var bright := "--bright-en" in OS.get_cmdline_user_args()
	if bright:
		GameDB.set_locale("en")
	var game = preload("res://scenes/main.tscn").instantiate()
	var viewport: Viewport = get_viewport()
	if bright:
		var target := SubViewport.new()
		target.size = Vector2i(3440, 1440) if "--wide" in OS.get_cmdline_user_args() else Vector2i(1280, 720)
		target.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		add_child(target)
		viewport = target
	viewport.add_child(game)
	game._on_start_new_game("__hud_visual_probe")
	await get_tree().create_timer(3.0).timeout
	game.player.survival.apply_buff("adrenaline", 48.0)
	game.player.survival.apply_buff("well_fed", 160.0)
	game.player.survival.food = 10.0
	game.player.survival.breaches = 2
	game.player.survival.set_process(false)
	game.player.survival.safe_zone = false
	game.player.survival.oxygen = 0.0
	if bright:
		var environment := Environment.new()
		environment.background_mode = Environment.BG_COLOR
		environment.background_color = Color.WHITE
		environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
		environment.ambient_light_color = Color.WHITE
		environment.ambient_light_energy = 4.0
		viewport.get_camera_3d().environment = environment
		var backdrop := ColorRect.new()
		backdrop.color = Color("f4f5ec")
		backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
		game.ui_layer.add_child(backdrop)
		game.ui_layer.move_child(backdrop, 0)
		backdrop.set_anchors_preset(Control.PRESET_TOP_WIDE)
		backdrop.offset_bottom = 190
	game.top_buff_bar.refresh()
	await get_tree().create_timer(1.0).timeout
	print("HUD ", viewport.get_texture().get_size(), " ", game.top_buff_bar._oxygen_label.text)
	viewport.get_texture().get_image().save_png("user://hud_visual_probe.png")
	get_tree().quit()


