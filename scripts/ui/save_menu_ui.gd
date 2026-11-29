class_name SaveMenuUI extends PanelContainer
# Главное меню: 3 карточки экспедиций со статусом слота, сидом и глубиной.

var save_manager: SaveManager
var _selected_slot: String = "slot_1"
var _cards: Dictionary = {}  # slot_id -> PanelContainer
var _continue_btn: Button
var _new_btn: Button
var _delete_btn: Button
var _detail_lbl: Label

signal start_new_game_requested(slot: String)
signal load_game_requested(slot: String)


func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP

	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.03, 0.035, 0.05, 0.98)
	add_theme_stylebox_override("panel", bg)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)

	var shell := PanelContainer.new()
	shell.custom_minimum_size = Vector2(720, 470)
	var shell_st := StyleBoxFlat.new()
	shell_st.bg_color = Color(0.07, 0.085, 0.115, 0.98)
	shell_st.border_color = Color(0.86, 0.62, 0.18, 0.85)
	shell_st.set_border_width_all(2)
	shell_st.set_corner_radius_all(10)
	shell_st.set_content_margin_all(24)
	shell.add_theme_stylebox_override("panel", shell_st)
	center.add_child(shell)

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 14)
	shell.add_child(root)

	var title := Label.new()
	title.text = "ГЛУБИННЫЙ ДИГГЕР"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 28)
	title.modulate = Color(0.95, 0.76, 0.30)
	root.add_child(title)

	var sub := Label.new()
	sub.text = "ПОДЗЕМНАЯ ЭКСПЕДИЦИЯ  •  5 УРОВНЕЙ ГЛУБИНЫ  •  ВЫЖИВАНИЕ"
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sub.add_theme_font_size_override("font_size", 11)
	sub.modulate = Color(0.58, 0.66, 0.78)
	root.add_child(sub)

	root.add_child(HSeparator.new())

	var cards_row := HBoxContainer.new()
	cards_row.add_theme_constant_override("separation", 12)
	cards_row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(cards_row)

	for i in range(1, 4):
		var slot_id: String = "slot_%d" % i
		var card := _make_slot_card(slot_id, i)
		cards_row.add_child(card)
		_cards[slot_id] = card

	_detail_lbl = Label.new()
	_detail_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_detail_lbl.modulate = Color(0.75, 0.82, 0.90)
	_detail_lbl.add_theme_font_size_override("font_size", 12)
	root.add_child(_detail_lbl)

	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 10)
	root.add_child(actions)

	_continue_btn = Button.new()
	_continue_btn.text = "Продолжить экспедицию"
	_continue_btn.custom_minimum_size = Vector2(0, 42)
	_continue_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_continue_btn.focus_mode = Control.FOCUS_NONE
	_continue_btn.pressed.connect(func(): load_game_requested.emit(_selected_slot))
	actions.add_child(_continue_btn)

	_new_btn = Button.new()
	_new_btn.text = "Новая игра"
	_new_btn.custom_minimum_size = Vector2(150, 42)
	_new_btn.focus_mode = Control.FOCUS_NONE
	_new_btn.pressed.connect(func(): start_new_game_requested.emit(_selected_slot))
	actions.add_child(_new_btn)

	_delete_btn = Button.new()
	_delete_btn.text = "Удалить"
	_delete_btn.custom_minimum_size = Vector2(100, 42)
	_delete_btn.focus_mode = Control.FOCUS_NONE
	_delete_btn.pressed.connect(_on_delete_slot)
	actions.add_child(_delete_btn)

	var quit_btn := Button.new()
	quit_btn.text = "Выход"
	quit_btn.custom_minimum_size = Vector2(95, 42)
	quit_btn.focus_mode = Control.FOCUS_NONE
	quit_btn.pressed.connect(func(): get_tree().quit())
	actions.add_child(quit_btn)


func _make_slot_card(slot_id: String, num: int) -> PanelContainer:
	var card := PanelContainer.new()
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.custom_minimum_size = Vector2(200, 210)
	card.mouse_filter = Control.MOUSE_FILTER_STOP
	card.gui_input.connect(func(ev: InputEvent):
		if ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_LEFT:
			_selected_slot = slot_id
			refresh_slot_info()
	)

	var vb := VBoxContainer.new()
	vb.name = "Box"
	vb.add_theme_constant_override("separation", 6)
	card.add_child(vb)

	var h := Label.new()
	h.name = "Header"
	h.text = "ЭКСПЕДИЦИЯ #%d" % num
	h.add_theme_font_size_override("font_size", 15)
	vb.add_child(h)

	var body := Label.new()
	body.name = "Body"
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_font_size_override("font_size", 12)
	vb.add_child(body)

	return card


func get_selected_slot() -> String:
	return _selected_slot


func refresh_slot_info() -> void:
	if save_manager == null or _cards.is_empty():
		return

	for i in range(1, 4):
		var slot_id: String = "slot_%d" % i
		var card: PanelContainer = _cards[slot_id]
		var is_sel: bool = (slot_id == _selected_slot)
		var exists: bool = save_manager.has_save(slot_id)

		var st := StyleBoxFlat.new()
		st.bg_color = Color(0.13, 0.16, 0.22, 0.98) if is_sel else Color(0.09, 0.11, 0.15, 0.95)
		st.border_color = Color(0.95, 0.72, 0.22, 1.0) if is_sel else Color(0.24, 0.30, 0.40, 0.75)
		st.set_border_width_all(2 if is_sel else 1)
		st.set_corner_radius_all(6)
		st.set_content_margin_all(12)
		card.add_theme_stylebox_override("panel", st)

		var body: Label = card.get_node("Box/Body") as Label
		if exists:
			var f := FileAccess.open(save_manager.get_slot_path(slot_id), FileAccess.READ)
			var parsed: Variant = JSON.parse_string(f.get_as_text()) if f else {}
			if f:
				f.close()
			var d: Dictionary = parsed if typeof(parsed) == TYPE_DICTIONARY else {}
			var mseed: int = int(d.get("master_seed", 0))
			var clvl: int = int(d.get("current_level", 0))
			var max_l: int = int(d.get("max_unlocked_level", 1))
			var created: String = str(d.get("created_at", "")).left(16)
			body.text = "Локация: %s\nМакс. глубина: -%d\nСид: %d\nСоздано: %s" % [
				("База" if clvl == 0 else "Уровень -%d" % clvl), max_l, mseed, created
			]
			body.modulate = Color(0.84, 0.90, 0.96)
		else:
			body.text = "Пустой слот\n\nНажмите «Новая игра», чтобы создать новый подземный мир из 5 уровней."
			body.modulate = Color(0.52, 0.58, 0.66)

	var sel_exists: bool = save_manager.has_save(_selected_slot)
	_continue_btn.disabled = not sel_exists
	_delete_btn.disabled = not sel_exists
	_new_btn.text = "Перезаписать" if sel_exists else "Новая игра"
	_detail_lbl.text = "Выбран %s (%s)" % [_selected_slot.to_upper(), "есть сохранение" if sel_exists else "свободен"]


func _on_delete_slot() -> void:
	if save_manager == null or not save_manager.has_save(_selected_slot):
		return
	DirAccess.remove_absolute(save_manager.get_slot_path(_selected_slot))
	refresh_slot_info()
