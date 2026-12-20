class_name PauseMenuUI extends PanelContainer
const GraphicsSettings = preload("res://scripts/ui/graphics_settings.gd")
# Меню паузы по Escape. Работает при get_tree().paused = true (PROCESS_MODE_ALWAYS).

var _title_lbl: Label
var _sub_lbl: Label
var _save_exit_btn: Button
var _discard_exit_btn: Button
var _discard_confirm: ConfirmationDialog
var _center: CenterContainer
var _graphics: PanelContainer
var _preset_option: OptionButton
var _scale_slider: HSlider
var _scale_label: Label
var _exposure_slider: HSlider
var _exposure_label: Label
var _vsync_check: CheckBox
var _status: Label
var _preset_name: LineEdit
var _previous: Dictionary = {}
var _standalone_graphics: bool = false
var _language: OptionButton

signal resume_requested()
signal codex_requested()
signal save_and_menu_requested()
signal discard_and_menu_requested()


func _init() -> void:
	visible = false
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP

	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.03, 0.04, 0.06, 0.78)
	add_theme_stylebox_override("panel", bg)

	var center := CenterContainer.new()
	_center = center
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

	var graphics_btn := Button.new()
	_translate(graphics_btn, "UI_GRAPHICS_SETTINGS")
	graphics_btn.custom_minimum_size.y = 38
	graphics_btn.pressed.connect(_open_graphics)
	vbox.add_child(graphics_btn)

	_save_exit_btn = Button.new()
	_save_exit_btn.text = "Сохранить и выйти в меню"
	_save_exit_btn.custom_minimum_size = Vector2(0, 38)
	_save_exit_btn.focus_mode = Control.FOCUS_NONE
	_save_exit_btn.pressed.connect(func(): save_and_menu_requested.emit())
	vbox.add_child(_save_exit_btn)
	_discard_exit_btn = Button.new()
	_translate(_discard_exit_btn, "UI_RAID_DISCARD_EXIT")
	_discard_exit_btn.custom_minimum_size.y = 38
	_discard_exit_btn.focus_mode = Control.FOCUS_NONE
	_discard_exit_btn.hide()
	_discard_exit_btn.pressed.connect(_confirm_discard_exit)
	vbox.add_child(_discard_exit_btn)
	_discard_confirm = ConfirmationDialog.new()
	_discard_confirm.process_mode = Node.PROCESS_MODE_ALWAYS
	_discard_confirm.confirmed.connect(func(): discard_and_menu_requested.emit())
	add_child(_discard_confirm)
	_build_graphics()


func _confirm_discard_exit() -> void:
	_discard_confirm.title = GameDB.t("UI_RAID_DISCARD_TITLE")
	_discard_confirm.dialog_text = GameDB.t("UI_RAID_DISCARD_WARNING")
	_discard_confirm.ok_button_text = GameDB.t("UI_RAID_DISCARD_EXIT")
	_discard_confirm.cancel_button_text = GameDB.t("UI_RAID_DISCARD_CANCEL")
	_discard_confirm.popup_centered()


func _ready() -> void:
	GameDB.locale_changed.connect(_refresh_language)
	_refresh_language(GameDB.current_locale)


func _translate(control: Control, key: String) -> void:
	control.set_meta("translation_key", key)
	control.set("text", GameDB.t(key))


func _refresh_language(locale: String) -> void:
	if _graphics == null:
		return
	for control in _graphics.find_children("*", "Control", true, false):
		if control.has_meta("translation_key"):
			control.set("text", GameDB.t(str(control.get_meta("translation_key"))))
		if control.has_meta("placeholder_key"):
			control.set("placeholder_text", GameDB.t(str(control.get_meta("placeholder_key"))))
	_language.select(1 if locale == "en" else 0)
	_update_scale_label()
	_update_exposure_label()
	_status.text = ""
	for control in _center.find_children("*", "Control", true, false):
		if control.has_meta("translation_key"):
			control.set("text", GameDB.t(str(control.get_meta("translation_key"))))


func _change_language(index: int) -> void:
	GameDB.set_locale("en" if index == 1 else "ru")


func _build_graphics() -> void:
	_graphics = PanelContainer.new()
	_graphics.visible = false
	_graphics.custom_minimum_size.x = 420
	var panel := StyleBoxFlat.new()
	panel.bg_color = UITheme.COL_BG_CARD
	panel.border_color = UITheme.COL_ACCENT
	panel.set_border_width_all(2)
	panel.set_corner_radius_all(8)
	panel.set_content_margin_all(20)
	_graphics.add_theme_stylebox_override("panel", panel)
	_graphics.theme = UITheme.get_theme()
	var overlay := CenterContainer.new()
	overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(overlay)
	overlay.add_child(_graphics)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 12)
	_graphics.add_child(column)
	var title := Label.new()
	_translate(title, "UI_GRAPHICS")
	title.add_theme_font_size_override("font_size", 22)
	column.add_child(title)
	var language_label := Label.new()
	_translate(language_label, "UI_LANGUAGE")
	column.add_child(language_label)
	_language = OptionButton.new()
	_language.add_item("Русский")
	_language.add_item("English")
	_language.item_selected.connect(_change_language)
	column.add_child(_language)
	var preset_label := Label.new()
	_translate(preset_label, "UI_QUALITY")
	column.add_child(preset_label)
	_preset_option = OptionButton.new()
	for preset_name in GraphicsSettings.PRESETS:
		_preset_option.add_item(preset_name)
	_refresh_presets()
	column.add_child(_preset_option)
	_preset_option.item_selected.connect(_select_graphics_preset)
	_scale_label = Label.new()
	column.add_child(_scale_label)
	_scale_slider = HSlider.new()
	_scale_slider.min_value = 0.5
	_scale_slider.max_value = 1.0
	_scale_slider.step = 0.05
	column.add_child(_scale_slider)
	_scale_slider.value_changed.connect(_change_scale)
	_exposure_label = Label.new()
	column.add_child(_exposure_label)
	_exposure_slider = HSlider.new()
	_exposure_slider.min_value = -0.5
	_exposure_slider.max_value = 0.5
	_exposure_slider.step = 0.1
	column.add_child(_exposure_slider)
	_exposure_slider.value_changed.connect(_change_exposure)
	_vsync_check = CheckBox.new()
	_translate(_vsync_check, "UI_VSYNC")
	column.add_child(_vsync_check)
	_vsync_check.toggled.connect(func(value: bool) -> void:
		GraphicsSettings.vsync = value
		_clear_custom_selection()
		GraphicsSettings.apply_viewport(get_viewport())
	)
	_status = Label.new()
	_status.modulate = UITheme.COL_TEXT_MUTED
	column.add_child(_status)
	var save := Button.new()
	_translate(save, "UI_SAVE_SETTINGS")
	save.pressed.connect(_save_graphics)
	column.add_child(save)
	_preset_name = LineEdit.new()
	_preset_name.placeholder_text = "Название своего пресета"
	_preset_name.set_meta("placeholder_key", "UI_PRESET_NAME")
	_preset_name.max_length = 32
	column.add_child(_preset_name)
	var store := Button.new()
	_translate(store, "UI_STORE_PRESET")
	store.pressed.connect(_store_preset)
	column.add_child(store)
	var back := Button.new()
	_translate(back, "UI_BACK")
	back.pressed.connect(close_graphics)
	column.add_child(back)


func _open_graphics() -> void:
	GraphicsSettings.load_settings()
	_refresh_presets()
	_previous = GraphicsSettings.snapshot()
	_select_current_option()
	_scale_slider.set_value_no_signal(GraphicsSettings.render_scale)
	_exposure_slider.set_value_no_signal(GraphicsSettings.exposure_compensation)
	_vsync_check.set_pressed_no_signal(GraphicsSettings.vsync)
	_update_scale_label()
	_update_exposure_label()
	_status.text = ""
	_center.hide()
	_graphics.show()


func open_standalone_graphics() -> void:
	_standalone_graphics = true
	visible = true
	move_to_front()
	_open_graphics()


func _select_graphics_preset(index: int) -> void:
	if index < GraphicsSettings.PRESETS.size():
		GraphicsSettings.select_preset(index)
	else:
		GraphicsSettings.select_custom(_preset_option.get_item_text(index))
	_vsync_check.set_pressed_no_signal(GraphicsSettings.vsync)
	_scale_slider.set_value_no_signal(GraphicsSettings.render_scale)
	_exposure_slider.set_value_no_signal(GraphicsSettings.exposure_compensation)
	_update_scale_label()
	_update_exposure_label()
	GraphicsSettings.apply_live(get_viewport())
	_status.text = GameDB.t("UI_SETTINGS_APPLIED")


func _refresh_presets() -> void:
	if _preset_option == null:
		return
	_preset_option.clear()
	for preset_name in GraphicsSettings.PRESETS:
		_preset_option.add_item(preset_name)
	for preset_name in GraphicsSettings.custom_presets:
		_preset_option.add_item(str(preset_name))


func _store_preset() -> void:
	var result: Error = GraphicsSettings.store_preset(_preset_name.text)
	if result == OK:
		_previous = GraphicsSettings.snapshot()
		_refresh_presets()
		_select_current_option()
		_status.text = GameDB.t("UI_PRESET_SAVED")
	else:
		_status.text = GameDB.t("UI_PRESET_FAILED")


func _change_scale(value: float) -> void:
	GraphicsSettings.render_scale = value
	_clear_custom_selection()
	_update_scale_label()
	GraphicsSettings.apply_viewport(get_viewport())
	_status.text = GameDB.t("UI_SETTINGS_APPLIED")


func _update_scale_label() -> void:
	_scale_label.text = "%s  %d%%" % [GameDB.t("UI_SCALE"), roundi(GraphicsSettings.render_scale * 100.0)]


func _update_exposure_label() -> void:
	if _exposure_label != null:
		_exposure_label.text = "%s  %+.1f EV" % [GameDB.t("UI_EXPOSURE"), GraphicsSettings.exposure_compensation]


func _change_exposure(value: float) -> void:
	GraphicsSettings.exposure_compensation = value
	_clear_custom_selection()
	_update_exposure_label()
	GraphicsSettings.apply_live(get_viewport())
	_status.text = GameDB.t("UI_SETTINGS_APPLIED")


func _select_current_option() -> void:
	for index in range(_preset_option.item_count):
		if not GraphicsSettings.selected_custom.is_empty() and _preset_option.get_item_text(index) == GraphicsSettings.selected_custom:
			_preset_option.select(index)
			return
	_preset_option.select(GraphicsSettings.preset)


func _clear_custom_selection() -> void:
	GraphicsSettings.selected_custom = ""
	_select_current_option()


func _save_graphics() -> void:
	var result: Error = GraphicsSettings.save_settings()
	if result == OK:
		_previous = GraphicsSettings.snapshot()
	_status.text = GameDB.t("UI_SETTINGS_SAVED" if result == OK else "UI_SETTINGS_FAILED")


func close_graphics() -> void:
	if not _graphics.visible:
		return
	GraphicsSettings.restore(_previous)
	GraphicsSettings.apply_live(get_viewport())
	_graphics.hide()
	_center.show()
	if _standalone_graphics:
		_standalone_graphics = false
		visible = false


func graphics_open() -> bool:
	return _graphics != null and _graphics.visible


func open_pause(in_mine: bool, level_num: int, is_surface: bool = false, allow_discard: bool = false) -> void:
	if is_surface:
		_title_lbl.text = "ПАУЗА — ПОКРОВ"
		_sub_lbl.text = "Открытая поверхность. Возврат в кратер через Ворота Периметра."
	else:
		_title_lbl.text = "ПАУЗА — ПОДЗЕМЕЛЬЕ" if in_mine else "МЕНЮ БАЗЫ"
		_sub_lbl.text = ("Уровень -%d | Возврат на базу через бур-лифт" % level_num) if in_mine else "Безопасная зона. Прогресс можно сохранить."
	_save_exit_btn.visible = not in_mine
	_discard_exit_btn.visible = in_mine and not is_surface and allow_discard
	visible = true
	move_to_front()


func close_pause() -> void:
	_discard_confirm.hide()
	close_graphics()
	visible = false
