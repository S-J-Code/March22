extends Node

var failures: int = 0
var vp: SubViewport
var game: Node
var ctrl: BaseBuildController
var panel: BuildPanelUI
var feedback: Array[String] = []

func _ready() -> void:
	_run.call_deferred()

func _check(ok: bool, label: String) -> void:
	print("PASS " if ok else "FAIL ", label)
	if not ok:
		failures += 1

func _motion(point: Vector2) -> void:
	var e := InputEventMouseMotion.new()
	e.position = point
	e.global_position = point
	vp.push_input(e, true)

func _click(point: Vector2, button: MouseButton = MOUSE_BUTTON_LEFT) -> void:
	_motion(point)
	for pressed in [true, false]:
		var e := InputEventMouseButton.new()
		e.position = point
		e.global_position = point
		e.button_index = button
		e.pressed = pressed
		vp.push_input(e, true)

func _key(key: Key) -> void:
	for pressed in [true, false]:
		var e := InputEventKey.new()
		e.keycode = key
		e.physical_keycode = key
		e.pressed = pressed
		vp.push_input(e, true)

func _settle() -> void:
	for i in range(3):
		await get_tree().process_frame

func _find_target(bp: Dictionary) -> Vector3:
	for z in range(-19, 20):
		for x in range(-19, 20):
			var pos := Vector3(x, 0, z)
			if not ctrl._validate_geometry(pos, bp, 0):
				continue
			var pixel: Vector2 = ctrl.camera.unproject_position(pos)
			if not Rect2(Vector2(150, 150), Vector2(vp.size) - Vector2(300, 400)).has_point(pixel):
				continue
			_motion(pixel)
			if vp.gui_get_hovered_control() == null:
				return pos
	return Vector3.INF

func _run() -> void:
	get_tree().create_timer(60.0).timeout.connect(func() -> void: get_tree().quit(1))
	vp = SubViewport.new()
	vp.size = Vector2i(1600, 900)
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(vp)
	game = preload("res://scenes/main.tscn").instantiate()
	vp.add_child(game)
	game._on_start_new_game("__build_input_check", 424242)
	await get_tree().create_timer(3.0).timeout
	ctrl = game.build_controller
	panel = game.build_panel
	ctrl.build_feedback.connect(func(msg: String, _error: bool) -> void: feedback.append(msg))
	for id in ["ore_korit", "ore_vyaznik", "ore_valf", "ore_lumit"]:
		game.player.inventory.add_item(GameDB.make_item_data(id), 20, {})
	vp.notify_mouse_entered()
	_key(KEY_B)
	await _settle()
	_check(ctrl.is_active and panel.visible, "B opens build mode and panel")
	var solar_tab := panel._tab_row.get_child(2) as Button
	_click(solar_tab.get_global_rect().get_center())
	await _settle()
	_check(panel._category == "Снаружи", "outdoor category receives real LMB")
	if panel._category != "Снаружи":
		print("FEEDBACK ", feedback)
		get_tree().quit(1)
		return
	var solar := panel._bp_buttons["bp_solar_array"] as Button
	_click(solar.get_global_rect().get_center())
	await _settle()
	_check(ctrl.get_selected_blueprint_id() == "bp_solar_array", "real LMB selects outdoor blueprint")
	var station_tab := panel._tab_row.get_child(0) as Button
	_click(station_tab.get_global_rect().get_center())
	await _settle()
	var oxygen := panel._bp_buttons["bp_o2_gen"] as Button
	_click(oxygen.get_global_rect().get_center())
	await _settle()
	_check(ctrl.get_selected_blueprint_id() == "bp_o2_gen", "real LMB selects station blueprint")
	await get_tree().create_timer(0.7).timeout
	var target: Vector3 = _find_target(ctrl._selected_bp)
	_check(target.is_finite(), "free indoor cell exists in camera view")
	if not target.is_finite():
		get_tree().quit(1)
		return
	_motion(ctrl.camera.unproject_position(target))
	await _settle()
	_check(ctrl._can_place and ctrl._snapped_pos.is_equal_approx(target), "cursor maps to valid grid cell")
	var before: int = game.base_world.built_entries.size()
	var rotate_button := panel._place_btn.get_parent().get_child(0) as Button
	_click(rotate_button.get_global_rect().get_center())
	await _settle()
	_check(ctrl._rot_steps == 1 and game.base_world.built_entries.size() == before, "rotate UI works without accidental placement")
	_check(ctrl._snapped_pos.is_equal_approx(target), "hovering UI keeps last world placement target")
	var cost_before: int = game.player.inventory.count_item_id("ore_korit")
	_click(panel._place_btn.get_global_rect().get_center())
	await _settle()
	_check(game.base_world.built_entries.size() == before + 1 and game.base_world.o2_gen != null, "Place UI builds one station")
	_check(game.player.inventory.count_item_id("ore_korit") == cost_before - 6, "construction pays exactly six korit")
	_check((game.base_world.built_entries.back() as Dictionary).get("x") == target.x and (game.base_world.built_entries.back() as Dictionary).get("z") == target.z, "station built at the selected cell")
	_click(solar_tab.get_global_rect().get_center())
	await _settle()
	_click((panel._bp_buttons["bp_solar_array"] as Button).get_global_rect().get_center())
	await _settle()
	var outdoor: Vector3 = _find_target(ctrl._selected_bp)
	_check(outdoor.is_finite(), "free outdoor cell exists in camera view")
	if outdoor.is_finite():
		var pixel: Vector2 = ctrl.camera.unproject_position(outdoor)
		_motion(pixel)
		await _settle()
		_click(pixel)
		await _settle()
		_check(game.base_world.built_entries.size() == before + 2, "world LMB places outdoor construction")
	_click((panel._place_btn.get_parent().get_child(2) as Button).get_global_rect().get_center())
	_check(not ctrl.is_active and not panel.visible, "exit button closes build mode")
	_key(KEY_B)
	await _settle()
	_key(KEY_ESCAPE)
	_check(not ctrl.is_active and not game.pause_menu.visible, "Escape exits build mode without pause menu")
	print("FEEDBACK ", feedback)
	print("RESULT failures=", failures)
	game._unload_current_location()
	await get_tree().process_frame
	get_tree().quit(1 if failures else 0)
