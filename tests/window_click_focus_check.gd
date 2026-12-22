extends Node

var failures: int = 0
var vp: SubViewport
var opened: int = 0

func _ready() -> void:
	_run.call_deferred()

func _check(ok: bool, label: String) -> void:
	print("PASS " if ok else "FAIL ", label)
	if not ok:
		failures += 1

func _move(point: Vector2, relative: Vector2 = Vector2.ZERO, held: bool = false) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = point
	motion.global_position = point
	motion.relative = relative
	motion.button_mask = MOUSE_BUTTON_MASK_LEFT if held else 0
	vp.push_input(motion, true)

func _button(point: Vector2, pressed: bool) -> void:
	var event := InputEventMouseButton.new()
	event.position = point
	event.global_position = point
	event.button_index = MOUSE_BUTTON_LEFT
	event.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
	event.pressed = pressed
	vp.push_input(event, true)

func _click(point: Vector2) -> void:
	_move(point)
	_button(point, true)
	_button(point, false)

func _belongs_to(control: Control, win: Control) -> bool:
	return control != null and (control == win or win.is_ancestor_of(control))

func _run() -> void:
	get_tree().create_timer(60.0).timeout.connect(func() -> void: get_tree().quit(1))
	vp = SubViewport.new()
	vp.size = Vector2i(1600, 900)
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(vp)
	var game: Node = preload("res://scenes/main.tscn").instantiate()
	vp.add_child(game)
	game._on_start_new_game("__window_click_focus_check", 424242)
	await get_tree().create_timer(3.0).timeout
	var character: CharacterWindowUI = game.character_window
	character.open_window()
	game._open_inspect({"item": GameDB.make_item_data("mite_chitin"), "count": 1, "meta": {}})
	var inspect := game.inspect_windows[0] as ItemInspectWindowUI
	for i in range(6):
		await get_tree().process_frame
	character.place_at(Vector2(20, 60))
	inspect.place_at(Vector2(character.get_global_rect().end.x - 70.0, 130))
	var saved_position: Vector2 = character.position
	character.window_opened.connect(func() -> void: opened += 1)
	vp.notify_mouse_entered()
	var overlap: Rect2 = character.get_global_rect().intersection(inspect.get_global_rect())
	_check(overlap.has_area(), "actual inventory and inspect windows overlap")
	_click(overlap.get_center())
	_check(game.window_stack._open_order.back() == inspect, "overlap click does not raise obscured window")
	var slot: InventorySlotUI
	for candidate in character._fixed_slot_uis:
		if candidate.is_visible_in_tree() and candidate._get_current_slot_data().get("item") != null and not inspect.get_global_rect().has_point(candidate.get_global_rect().get_center()):
			slot = candidate
			break
	if slot == null:
		_check(false, "exposed populated inventory slot exists")
		get_tree().quit(1)
		return
	var slot_point: Vector2 = slot.get_global_rect().get_center()
	_move(slot_point)
	_check(_belongs_to(vp.gui_get_hovered_control(), character), "hover belongs to actual inventory window")
	_button(slot_point, true)
	_check(game.window_stack._open_order.back() == character and character.get_index() > inspect.get_index(), "LMB on slot raises inventory visually and in stack")
	_check(character.position.is_equal_approx(saved_position) and opened == 0, "raising neither repositions nor reopens inventory")
	_move(slot_point + Vector2(15, 0), Vector2(15, 0), true)
	_check(vp.gui_is_dragging(), "slot can still start normal drag after raising")
	_button(slot_point + Vector2(15, 0), false)
	await get_tree().process_frame
	var tab_bar: TabBar = character.tabs.get_tab_bar()
	_click(tab_bar.global_position + tab_bar.get_tab_rect(1).get_center())
	_check(character.tabs.current_tab == 1, "nested tab receives its original click")
	_click(tab_bar.global_position + tab_bar.get_tab_rect(0).get_center())
	_check(character.tabs.current_tab == 0, "can switch back to inventory")
	var preview_point: Vector2 = inspect._viewport_container.get_global_rect().get_center()
	_move(preview_point)
	_button(preview_point, true)
	_check(game.window_stack._open_order.back() == inspect and inspect._rotating, "click on 3D item preview raises and starts rotation")
	_button(preview_point, false)
	_check(not inspect._rotating, "item rotation releases normally")
	game._on_escape_pressed()
	_check(not inspect.visible and character.visible, "Escape closes activated inspect window first")
	game._open_inspect({"item": GameDB.make_item_data("mite_chitin"), "count": 1, "meta": {}})
	inspect = game.inspect_windows[0] as ItemInspectWindowUI
	for i in range(6):
		await get_tree().process_frame
	inspect.place_at(Vector2(character.get_global_rect().end.x - 70.0, 130))
	_click(slot.get_global_rect().get_center())
	game._on_escape_pressed()
	_check(not character.visible and inspect.visible, "Escape closes activated older inventory before newer inspect")
	game._on_escape_pressed()
	game._unload_current_location()
	await get_tree().process_frame
	print("RESULT failures=", failures)
	get_tree().quit(1 if failures else 0)
