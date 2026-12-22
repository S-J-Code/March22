extends Node

var failures: int = 0
var vp: SubViewport

func _ready() -> void:
	_run.call_deferred()

func _check(ok: bool, label: String) -> void:
	print("PASS " if ok else "FAIL ", label)
	if not ok:
		failures += 1

func _click(control: Control) -> void:
	var pt := control.get_global_rect().get_center()
	var motion := InputEventMouseMotion.new()
	motion.position = pt
	motion.global_position = pt
	vp.push_input(motion, true)
	for pressed in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = pt
		event.global_position = pt
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = pressed
		vp.push_input(event, true)

func _run() -> void:
	get_tree().create_timer(80.0).timeout.connect(func() -> void: get_tree().quit(1))
	var args := OS.get_cmdline_user_args()
	var size := Vector2i(1920, 1080) if "--1080" in args else Vector2i(1280, 720)
	if "--en" in args:
		GameDB.set_locale("en")
	vp = SubViewport.new()
	vp.size = size
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(vp)
	var game: Node = preload("res://scenes/main.tscn").instantiate()
	vp.add_child(game)
	game._on_start_new_game("__beacon_hud_probe", 424242)
	await get_tree().create_timer(3.0).timeout
	var beacon: Variant = game.lift_beacon
	_check(not beacon.visible and game.flashlight_hud.visible, "receiver hidden on base")
	var empty_slots: Array[Dictionary] = []
	var key: String = game.save_manager.add_doppelganger(1, Vector3(18.0, 0.0, 8.0), empty_slots)
	game._enter_level_session(1)
	while game._is_transitioning or game.current_level != 1 or not game._gameplay_active:
		await get_tree().process_frame
	await get_tree().create_timer(0.5).timeout
	game.set_process(false)
	var actor: PlayerController = game.player
	actor.set_process(false)
	actor.set_physics_process(false)
	actor.survival.set_process(false)
	var inv: InventoryComponent = actor.inventory
	actor.is_flashlight_on = false
	inv.battery_slot.meta["charge"] = inv.get_battery_fill().y
	var original_pos := actor.global_position
	var pad: Node3D = game.mine_return_pad
	var camera: Camera3D = actor.get_camera()
	var right := Vector3(camera.global_transform.basis.x.x, 0.0, camera.global_transform.basis.x.z).normalized()
	var forward := Vector3(-camera.global_transform.basis.z.x, 0.0, -camera.global_transform.basis.z.z).normalized()
	actor.global_position = pad.global_position - forward * 50.0
	game._update_lift_beacon(0.0)
	await get_tree().process_frame
	_check(beacon.visible and not beacon._enabled, "mine receiver is visible and initially off")
	vp.notify_mouse_entered()
	_click(beacon._button)
	game._update_lift_beacon(0.0)
	_check(beacon._enabled and beacon._arrow.text == "↑" and beacon._distance.text.contains("50"), "lift arrow and distance camera-relative")
	var before: float = inv.get_battery_fill().x
	var expected_drain: float = lerpf(0.02, 0.15, pow(50.0 / 150.0, 2)) * actor.stats.get_battery_drain_mult() * inv.get_equipped_battery_loss_multiplier()
	game._update_lift_beacon(1.0)
	_check(is_equal_approx(before - inv.get_battery_fill().x, expected_drain), "lift mode charges one receiver at configured rate")
	_check(beacon._help_body.text.contains("150") and beacon._help_body.text.contains("112.5") and beacon._help_body.text.contains("85°"), "live tooltip explains tier I range and interference")
	_check(game._live_doppelgangers.size() == 1 and game._live_doppelgangers[0].spawn_key == key, "only death-created double is registered")
	var zombie: PlayerZombie = game._live_doppelgangers[0]
	zombie.set_physics_process(false)
	zombie.global_position = actor.global_position + right * 40.0
	var ordinary := game.world_manager.spawn_enemy_at(actor.global_position + right * 2.0, "ordinary_beacon_probe", "player_zombie", 0, true) as PlayerZombie
	ordinary.set_physics_process(false)
	_check(game._nearest_doppel_position(actor.global_position).is_equal_approx(zombie.global_position), "nearer ordinary zombie is ignored")
	_click(beacon._mode_buttons[1])
	game._update_lift_beacon(0.0)
	_check(beacon._mode == beacon.TargetMode.DOPPEL and beacon._arrow.text == "→" and beacon._distance.text.contains("40"), "clicked double tab switches direction and distance")
	before = inv.get_battery_fill().x
	expected_drain = lerpf(0.02, 0.15, pow(40.0 / 150.0, 2)) * actor.stats.get_battery_drain_mult() * inv.get_equipped_battery_loss_multiplier()
	game._update_lift_beacon(1.0)
	_check(is_equal_approx(before - inv.get_battery_fill().x, expected_drain), "double mode draws one battery load, not two")
	_check(not "_beacon_label" in game.hotbar, "obsolete left beacon removed")
	game.flashlight_hud.update_hud(1.0, actor, true)
	await get_tree().process_frame
	var beacon_rect: Rect2 = beacon.get_global_rect()
	var lamp_rect: Rect2 = game.flashlight_hud.get_global_rect()
	print("LAYOUT beacon=", beacon_rect, " lamp=", lamp_rect)
	_check(beacon_rect.size.x == 264.0 and is_equal_approx(beacon_rect.end.y + 8.0, lamp_rect.position.y) and lamp_rect.end.y <= size.y, "receiver and lamp stay aligned and fit screen")
	if DisplayServer.get_name() != "headless":
		# Capture the real loaded mine around the lift, not an isolated HUD in darkness.
		actor.global_position = original_pos
		zombie.global_position = actor.global_position + right * 40.0
		actor.is_flashlight_on = true
		actor.flashlight.tick(0.0, true, actor.survival, actor.progression, 1.0)
		game._update_lift_beacon(0.0)
		game.flashlight_hud.update_hud(1.0, actor, true)
		for i in range(5):
			await RenderingServer.frame_post_draw
		var path := "user://beacon_hud_%d_%s.png" % [size.x, "en" if "--en" in args else "ru"]
		_check(vp.get_texture().get_image().save_png(path) == OK, "beacon screenshot saved")
		print("CAPTURE ", ProjectSettings.globalize_path(path))
		var motion := InputEventMouseMotion.new()
		motion.position = beacon._help.get_global_rect().get_center()
		motion.global_position = motion.position
		vp.push_input(motion, true)
		await get_tree().create_timer(0.25).timeout
		var help_rect: Rect2 = beacon._help_panel.get_global_rect()
		_check(beacon._help_panel.visible and Rect2(Vector2.ZERO, Vector2(size)).encloses(help_rect) and help_rect.end.x < beacon.get_global_rect().position.x, "hover help opens left and fits viewport")
		var tip_path := "user://beacon_help_%d_%s.png" % [size.x, "en" if "--en" in args else "ru"]
		_check(vp.get_texture().get_image().save_png(tip_path) == OK, "help hover screenshot saved")
		print("HELP_CAPTURE ", ProjectSettings.globalize_path(tip_path))
	zombie.global_position = actor.global_position + right * 140.0
	beacon._sample_in = 10.0
	beacon._heading_error = 1.0
	game._update_lift_beacon(0.0)
	_check(beacon._reading.text == GameDB.t("BEACON_WEAK") and beacon._arrow.text != "→" and not beacon._distance.text.contains("140"), "weak signal introduces bearing and range errors")
	zombie.global_position = actor.global_position + right * 151.0
	game._update_lift_beacon(0.0)
	_check(beacon._lost and beacon._arrow.text == "—" and beacon._signal.value == 0.0, "out of range hides bearing and quality")
	zombie.global_position = actor.global_position + right * 148.0
	game._update_lift_beacon(0.0)
	_check(beacon._lost, "reacquisition hysteresis keeps signal lost")
	zombie.global_position = actor.global_position + right * 100.0
	game._update_lift_beacon(0.0)
	_check(not beacon._lost and beacon._reading.text == GameDB.t("BEACON_STABLE"), "stable signal reacquired below threshold")
	game.progression.lift_beacon_tier = 2
	game._update_lift_beacon(0.0)
	_check(beacon._range(2) == 300.0 and beacon._help_body.text.contains("225.0"), "tier II upgrades both modes and help")
	zombie.take_damage(10000.0)
	game._update_lift_beacon(0.0)
	_check(beacon._reading.text == GameDB.t("BEACON_NO_DOPPEL") and beacon._arrow.text == "—", "killed double removed, ordinary zombie still ignored")
	beacon.update_receiver(0.0, actor, pad, actor.survival, camera, 2, 1.0, Vector3.INF, false)
	_check(beacon._reading.text == GameDB.t("LIFT_BEACON_SEARCHING"), "unknown/expired remote sample displays searching")
	_click(beacon._button)
	before = inv.get_battery_fill().x
	game._update_lift_beacon(1.0)
	_check(not beacon._enabled and is_equal_approx(inv.get_battery_fill().x, before), "off receiver consumes no charge")
	inv.battery_slot.meta["charge"] = 0.0
	game._update_lift_beacon(0.0)
	_check(beacon._button.disabled and beacon._reading.text == GameDB.t("LIFT_BEACON_NO_POWER"), "no battery disables receiver")
	game._set_gameplay_active(false)
	_check(not beacon.visible, "receiver hides when gameplay ends")
	game._unload_current_location()
	await get_tree().process_frame
	print("RESULT failures=", failures)
	get_tree().quit(1 if failures else 0)
