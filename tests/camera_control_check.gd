extends Node

var failures := 0

func _check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error(message)

func _motion(view: SubViewport, pos: Vector2, relative: Vector2, rmb: bool = false) -> void:
	var e := InputEventMouseMotion.new()
	e.position = pos
	e.global_position = pos
	e.relative = relative
	e.button_mask = MOUSE_BUTTON_MASK_RIGHT if rmb else 0
	view.push_input(e, true)

func _ready() -> void:
	var view := SubViewport.new()
	view.size = Vector2i(1280, 720)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(view)
	var game: Node = preload("res://scenes/main.tscn").instantiate()
	view.add_child(game)
	game._on_start_new_game("__camera_control_check")
	await get_tree().create_timer(3.0).timeout
	var actor: PlayerController = game.player
	var cam := actor.get_camera()
	var starting_yaw := actor.get_camera_yaw()
	var starting_body_yaw := actor._visuals.global_rotation.y
	var body_turn_speed := actor.visuals_turn_speed
	view.notify_mouse_entered()
	Input.action_press("cam_rotate_drag")
	_motion(view, Vector2(900, 310), Vector2(120, 35), true)
	var expected := starting_yaw - 120.0 * actor.cam_mouse_sensitivity
	print("CAM_MOUSE actual=", actor.get_camera_yaw(), " expected=", expected)
	_check(absf(angle_difference(actor.get_camera_yaw(), expected)) < 0.0001, "RMB motion rotates camera in input event, before next physics tick")
	_check(absf(angle_difference(actor._visuals.global_rotation.y, starting_body_yaw)) < 0.0001, "mouse event does not alter model rotation")
	Input.action_release("cam_rotate_drag")
	await get_tree().physics_frame
	await get_tree().physics_frame
	_check(absf(angle_difference(actor.get_camera_yaw(), expected)) < 0.0001, "no queued extra rotation after mouse release")
	_motion(view, Vector2(1040, 190), Vector2(140, -120))
	_check(absf(angle_difference(actor.get_camera_yaw(), expected)) < 0.0001, "mouse without RMB does not rotate camera")
	actor.set_physics_process(false)
	actor.survival.set_process(false)
	var inv := actor.inventory
	var lamp := actor.flashlight
	actor.is_flashlight_on = true
	inv.battery_slot.meta["charge"] = inv.get_battery_fill().y
	inv.flashlight_owned["lens_spot"] = true
	inv.flashlight_owned["lens_wide"] = true
	var stock := cam.transform
	var stock_yaw := actor.get_camera_yaw()
	for id in ["lens_spot", "lens_wide", ""]:
		_check(inv.change_flashlight_module("lens", id, 1), "installed lens " + id)
		lamp.tick(0.0, true, actor.survival, actor.progression, 1.0)
		_check(lamp.lens_id == id and lamp.main.visible, "lens active with powered flashlight")
		_motion(view, Vector2(1120, 110), Vector2(80, -80))
		actor._process(0.5)
		print("CAM_LENS ", id, " offset=", cam.position - stock.origin)
		_check(cam.transform.is_equal_approx(stock), "lens does not change camera transform: " + id)
		_check(absf(angle_difference(actor.get_camera_yaw(), stock_yaw)) < 0.0001, "lens does not change camera yaw")
	actor.set_build_zoom(true)
	actor._process(1.0)
	_check(not cam.transform.is_equal_approx(stock), "construction zoom still changes camera")
	actor.set_build_zoom(false)
	actor._process(1.0)
	_check(cam.transform.is_equal_approx(stock), "construction zoom restores camera")
	_check(actor.visuals_turn_speed == body_turn_speed, "model rotation speed unchanged")
	print("CAMERA_CHECK ", "PASS" if failures == 0 else "FAIL", " failures=", failures)
	get_tree().quit(0 if failures == 0 else 1)
