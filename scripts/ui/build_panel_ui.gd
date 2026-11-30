class_name BuildPanelUI extends PanelContainer
# Нижняя панель режима строительства: вкладки чертежей и сенсорные кнопки
# «↻ 90°», «Поставить», «Выход» (работает и на Android, и с клавиатуры).

const CATEGORIES: Array[String] = ["Станки", "Модули", "Снаружи"]

var controller: BaseBuildController = null
var _category: String = "Станки"
var _tab_row: HBoxContainer
var _list_box: VBoxContainer
var _place_btn: Button
var _selected_id: String = ""
var _bp_buttons: Dictionary = {}   # bp_id -> Button


func _init() -> void:
	name = "BuildPanelUI"
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP
	custom_minimum_size = Vector2(360, 0)
	set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	offset_left = -180.0
	offset_right = 180.0
	offset_top = -250.0
	offset_bottom = -12.0
	add_theme_stylebox_override("panel", UITheme.make_box(UITheme.COL_BG_DARK, UITheme.COL_BORDER, 2, 8, 10, 8))

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 6)
	add_child(root)

	var header := Label.new()
	header.text = "СТРОИТЕЛЬСТВО БАЗЫ"
	header.add_theme_font_size_override("font_size", 13)
	header.modulate = UITheme.COL_ACCENT
	root.add_child(header)

	_tab_row = HBoxContainer.new()
	_tab_row.add_theme_constant_override("separation", 4)
	root.add_child(_tab_row)
	for cat in CATEGORIES:
		var tb := Button.new()
		tb.text = cat
		tb.focus_mode = Control.FOCUS_NONE
		tb.toggle_mode = true
		tb.add_theme_font_size_override("font_size", 12)
		tb.pressed.connect(_on_tab_pressed.bind(cat))
		_tab_row.add_child(tb)

	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(0, 150)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	root.add_child(scroll)

	_list_box = VBoxContainer.new()
	_list_box.add_theme_constant_override("separation", 3)
	_list_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_list_box)

	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 6)
	root.add_child(actions)

	var rotate_btn := Button.new()
	rotate_btn.text = "↻ 90°"
	rotate_btn.focus_mode = Control.FOCUS_NONE
	rotate_btn.pressed.connect(func():
		if controller != null:
			controller.rotate_ghost_90()
	)
	actions.add_child(rotate_btn)

	_place_btn = Button.new()
	_place_btn.text = "Поставить"
	_place_btn.focus_mode = Control.FOCUS_NONE
	_place_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_place_btn.pressed.connect(func():
		if controller != null:
			controller.try_confirm_placement()
		refresh()
	)
	actions.add_child(_place_btn)

	var exit_btn := Button.new()
	exit_btn.text = "Выход"
	exit_btn.focus_mode = Control.FOCUS_NONE
	exit_btn.pressed.connect(func():
		if controller != null:
			controller.set_build_mode(false)
	)
	actions.add_child(exit_btn)


func bind_controller(ctrl: BaseBuildController) -> void:
	controller = ctrl
	refresh()


func set_category(cat: String) -> void:
	_category = cat
	refresh()


func get_selected_blueprint_id() -> String:
	return _selected_id


func refresh() -> void:
	if controller == null:
		return
	for i in range(_tab_row.get_child_count()):
		var tb := _tab_row.get_child(i) as Button
		if tb != null:
			tb.set_pressed_no_signal(tb.text == _category)

	for b in _bp_buttons.values():
		if is_instance_valid(b):
			(b as Button).queue_free()
	_bp_buttons.clear()

	var cat_key: String = _category
	for bp in controller.get_blueprints():
		if str(bp.get("category", "")) != cat_key:
			continue
		var bp_id: String = str(bp.get("id", ""))
		var btn := Button.new()
		btn.focus_mode = Control.FOCUS_NONE
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.add_theme_font_size_override("font_size", 11)
		var missing: Dictionary = controller.get_missing_resources(bp)
		var cost: String = ", ".join(_cost_parts(bp))
		btn.text = "%s  [%s]" % [str(bp.get("title", bp_id)), cost]
		if not missing.is_empty():
			btn.modulate = Color(1.0, 0.72, 0.62)
		if bp_id == _selected_id:
			btn.modulate = Color(0.72, 1.0, 0.78)
		btn.pressed.connect(_on_blueprint_pressed.bind(bp_id))
		_list_box.add_child(btn)
		_bp_buttons[bp_id] = btn


func _cost_parts(bp: Dictionary) -> PackedStringArray:
	var parts: PackedStringArray = []
	for ing in bp.get("ingredients", []):
		parts.append("%s×%d" % [str(ing.get("item_id", "")), int(ing.get("count", 0))])
	return parts


func _on_tab_pressed(cat: String) -> void:
	_category = cat
	refresh()


func _on_blueprint_pressed(bp_id: String) -> void:
	_selected_id = bp_id
	if controller != null:
		controller.select_blueprint(bp_id)
	refresh()