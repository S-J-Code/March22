class_name PauseMenuUI extends PanelContainer
# Меню паузы по Escape. Работает при get_tree().paused = true (PROCESS_MODE_ALWAYS).

var _title_lbl: Label
var _sub_lbl: Label
var _save_exit_btn: Button

signal resume_requested()
signal codex_requested()
signal save_and_menu_requested()


func _init() -> void:
	visible = false
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP

	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.03, 0.04, 0.06, 0.78)
	add_theme_stylebox_override("panel", bg)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)

	var card := PanelContainer.new()
	card.custom_minimum_size = Vector2(320, 0)
	var st := StyleBoxFlat.new()
	st.bg_color = Color(0.09, 0.11, 0.15, 0.98)
	st.border_color = Color(0.85, 0.65, 0.22, 0.9)
	st.set_border_width_all(2)
	st.set_corner_radius_all(8)
	st.set_content_margin_all(20)
	card.add_theme_stylebox_override("panel", st)
	center.add_child(card)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 10)
	card.add_child(vbox)

	_title_lbl = Label.new()
	_title_lbl.text = "ПАУЗА"
	_title_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title_lbl.add_theme_font_size_override("font_size", 20)
	vbox.add_child(_title_lbl)

	_sub_lbl = Label.new()
	_sub_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_sub_lbl.modulate = Color(0.70, 0.76, 0.85)
	_sub_lbl.add_theme_font_size_override("font_size", 12)
	vbox.add_child(_sub_lbl)

	vbox.add_child(HSeparator.new())

	var resume_btn := Button.new()
	resume_btn.text = "Продолжить"
	resume_btn.custom_minimum_size = Vector2(0, 38)
	resume_btn.focus_mode = Control.FOCUS_NONE
	resume_btn.pressed.connect(func(): resume_requested.emit())
	vbox.add_child(resume_btn)

	var codex_btn := Button.new()
	codex_btn.text = "База знаний (руды и биомы)"
	codex_btn.custom_minimum_size = Vector2(0, 38)
	codex_btn.focus_mode = Control.FOCUS_NONE
	codex_btn.pressed.connect(func(): codex_requested.emit())
	vbox.add_child(codex_btn)

	_save_exit_btn = Button.new()
	_save_exit_btn.text = "Сохранить и выйти в меню"
	_save_exit_btn.custom_minimum_size = Vector2(0, 38)
	_save_exit_btn.focus_mode = Control.FOCUS_NONE
	_save_exit_btn.pressed.connect(func(): save_and_menu_requested.emit())
	vbox.add_child(_save_exit_btn)


func open_pause(in_mine: bool, level_num: int, is_surface: bool = false) -> void:
	if is_surface:
		_title_lbl.text = "ПАУЗА — ПОКРОВ"
		_sub_lbl.text = "Открытая поверхность. Возврат в кратер через Ворота Периметра."
	else:
		_title_lbl.text = "ПАУЗА — ПОДЗЕМЕЛЬЕ" if in_mine else "МЕНЮ БАЗЫ"
		_sub_lbl.text = ("Уровень -%d | Возврат на базу через бур-лифт" % level_num) if in_mine else "Безопасная зона. Прогресс можно сохранить."
	_save_exit_btn.visible = not in_mine
	visible = true
	move_to_front()


func close_pause() -> void:
	visible = false
