extends Node

var failures := 0

func _check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error(message)


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	var size := Vector2i(1920, 1080) if "--1080" in args else Vector2i(1280, 720)
	if "--en" in args:
		GameDB.set_locale("en")
	var viewport := SubViewport.new()
	viewport.size = size
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(viewport)
	var game: Node = preload("res://scenes/main.tscn").instantiate()
	viewport.add_child(game)
	_check(not game.flashlight_hud.visible, "HUD hidden at main menu")
	game._on_start_new_game("__flashlight_hud_probe", 424242)
	await get_tree().create_timer(3.0).timeout
	var actor: PlayerController = game.player
	var hud: Control = game.flashlight_hud
	_check(hud.visible and not game.lift_beacon.visible, "HUD visible on base without beacon")
	_check(is_equal_approx(hud.offset_top, game.lift_beacon.offset_top), "base uses top-right anchor")
	game.character_window.open_window()
	await get_tree().process_frame
	_check(not "_flashlight_info" in game.character_window, "inventory no longer owns flashlight info label")
	game.character_window.close_window()
	game._enter_level_session(1)
	var timeout := 40.0
	while (game._is_transitioning or game.current_level != 1 or not game._gameplay_active) and timeout > 0.0:
		await get_tree().create_timer(0.2).timeout
		timeout -= 0.2
	if timeout <= 0.0:
		_check(false, "descent did not complete")
		get_tree().quit(1)
		return
	await get_tree().create_timer(0.5).timeout
	var inv: InventoryComponent = actor.inventory
	var lamp := actor.flashlight
	actor.set_physics_process(false)
	actor.survival.set_process(false)
	actor.progression.flashlight_tier = 3
	for id: String in ["lens_spot", "emitter_lumite", "emitter_pyro", "filter_uv", "filter_red"]:
		inv.flashlight_owned[id] = true
	inv.change_flashlight_module("lens", "lens_spot", 3)
	inv.change_flashlight_module("emitter", "emitter_lumite", 3)
	actor.is_flashlight_on = true
	inv.battery_slot.meta["charge"] = inv.get_battery_fill().y
	lamp.tick(0.0, true, actor.survival, actor.progression, 1.0)
	hud.update_hud(1.0, actor, true)
	await get_tree().process_frame
	var beacon_rect: Rect2 = game.lift_beacon.get_global_rect()
	var lamp_rect: Rect2 = hud.get_global_rect()
	_check(game.lift_beacon.visible and hud.visible, "both panels visible in mine")
	_check(is_equal_approx(lamp_rect.position.x, beacon_rect.position.x) and is_equal_approx(lamp_rect.size.x, beacon_rect.size.x), "same horizontal edges and width as beacon")
	_check(is_equal_approx(lamp_rect.position.y, beacon_rect.end.y + 8.0), "panel follows beacon bottom with eight pixel gap")
	_check(lamp_rect.end.y < size.y and lamp_rect.end.x <= size.x, "panel fits viewport")
	_check(hud._lens.text == GameDB.t("HUD_LAMP_PART_LENS_SPOT"), "current lens displayed")
	_check(hud._emitter.text == GameDB.t("HUD_LAMP_PART_EMITTER_LUMITE"), "current emitter displayed")
	_check(hud._filter.text == GameDB.t("HUD_LAMP_STOCK_FILTER"), "white filter displayed")
	_check(hud._flash.text == GameDB.t("HUD_LAMP_FLASH_READY"), "flash ready")
	print("LAMP_LAYOUT beacon=", beacon_rect, " lamp=", lamp_rect)
	if DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		var path := "user://flashlight_hud_%d_%s.png" % [size.x, "en" if "--en" in args else "ru"]
		_check(viewport.get_texture().get_image().save_png(path) == OK, "screenshot saved")
		print("LAMP_CAPTURE ", ProjectSettings.globalize_path(path))

	_check(lamp.try_flash(actor.survival, true, lamp.filter_id) > 0.0, "actual flash triggered")
	hud.update_hud(1.0, actor, true)
	_check(hud._flash_bar.value < 1.0 and hud._flash.text.contains("8"), "real cooldown displayed")
	actor._start_filter_change()
	hud.update_hud(1.0, actor, true)
	_check(actor.get_filter_change_left() > 0.0 and hud._status.text == GameDB.t("HUD_LAMP_SWITCHING") % actor.get_filter_change_left(), "transition status displayed")
	actor._tick_filter_change(2.0)
	hud.update_hud(1.0, actor, true)
	_check(hud._filter.text == GameDB.t("HUD_LAMP_PART_FILTER_UV") and hud._flash.text == GameDB.t("HUD_LAMP_FLASH_BLOCKED"), "active raid filter rather than saved filter and flash lock")
	lamp.select_filter("")
	lamp.select_emitter("emitter_pyro")
	lamp.tick(45.0, true, actor.survival, actor.progression, 1.0)
	hud.update_hud(1.0, actor, true)
	_check(hud._status.text == GameDB.t("HUD_LAMP_OVERHEATED"), "overheat from actual emitter simulation")
	actor.is_flashlight_on = false
	hud.update_hud(1.0, actor, true)
	_check(hud._status.text == GameDB.t("HUD_LAMP_COOLING"), "cooling displayed")
	lamp.tick(10.0, false, actor.survival, actor.progression, 1.0)
	hud.update_hud(1.0, actor, true)
	_check(hud._status.text == GameDB.t("HUD_LAMP_OFF"), "off state displayed")
	actor.is_flashlight_on = true
	inv.battery_slot.meta["charge"] = 1.0
	hud.update_hud(1.0, actor, true)
	_check(hud._status.text == GameDB.t("HUD_LAMP_LOW") and hud._flash.text == GameDB.t("HUD_LAMP_FLASH_LOW_CHARGE"), "low charge and insufficient energy for flash")
	inv.battery_slot.meta["charge"] = 0.0
	hud.update_hud(1.0, actor, true)
	_check(hud._status.text == GameDB.t("HUD_LAMP_NO_POWER"), "empty battery state")
	game._set_gameplay_active(false)
	_check(not hud.visible, "HUD hidden when leaving gameplay")
	print("FLASHLIGHT_HUD ", "PASS" if failures == 0 else "FAIL", " failures=", failures)
	get_tree().quit(0 if failures == 0 else 1)
