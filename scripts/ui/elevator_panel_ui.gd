class_name ElevatorPanelUI extends PanelContainer

var current_level: int = 1
var max_unlocked_level: int = 1
var depth_per_level: float = 35.0
var is_in_mine: bool = false

var _lvl_label: Label
var _depth_label: Label
var _entity_forecast: Label
var _finale_btn: Button
var _up_btn: Button
var _down_btn: Button
var _action_btn: Button
var _unlock_box: VBoxContainer
var _unlock_sig: String = ""

signal step_requested(delta_level: int)
signal descend_requested(target_level: int)
signal return_base_requested()
signal unlock_requested()
signal finale_requested()


func _init() -> void:
	visible = false
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.09, 0.11, 0.15, 0.92)
	style.border_color = Color(0.85, 0.68, 0.18, 0.95)
	style.set_border_width_all(2)
	style.set_corner_radius_all(6)
	style.content_margin_left = 12
	style.content_margin_right = 12
	style.content_margin_top = 10
	style.content_margin_bottom = 10
	add_theme_stylebox_override("panel", style)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 6)
	add_child(vbox)

	var title := Label.new()
	title.text = "БУР-ЛИФТ"
	title.add_theme_font_size_override("font_size", 14)
	vbox.add_child(title)

	# 1. Счётчик уровней
	_lvl_label = Label.new()
	_lvl_label.text = "Уровень: 1"
	vbox.add_child(_lvl_label)

	# 2. Глубина погружения
	_depth_label = Label.new()
	_depth_label.text = "Глубина: 35 м"
	vbox.add_child(_depth_label)
	_entity_forecast = Label.new()
	_entity_forecast.visible = false
	_entity_forecast.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_entity_forecast.custom_minimum_size.x = 260
	_entity_forecast.modulate = Color(1.0, 0.69, 0.32)
	vbox.add_child(_entity_forecast)

	var btns := HBoxContainer.new()
	btns.add_theme_constant_override("separation", 6)
	vbox.add_child(btns)

	# 3. Кнопка вверх
	_up_btn = Button.new()
	_up_btn.text = "▲"
	_up_btn.focus_mode = Control.FOCUS_NONE
	_up_btn.custom_minimum_size = Vector2(38, 30)
	_up_btn.pressed.connect(func(): step_requested.emit(1))
	btns.add_child(_up_btn)

	# 4. Кнопка вниз
	_down_btn = Button.new()
	_down_btn.text = "▼"
	_down_btn.focus_mode = Control.FOCUS_NONE
	_down_btn.custom_minimum_size = Vector2(38, 30)
	_down_btn.pressed.connect(func(): step_requested.emit(-1))
	btns.add_child(_down_btn)

	# 5. Кнопка спуска / возврата
	_action_btn = Button.new()
	_action_btn.text = "Спуск"
	_action_btn.focus_mode = Control.FOCUS_NONE
	_action_btn.custom_minimum_size = Vector2(90, 30)
	_action_btn.pressed.connect(_on_action_pressed)
	btns.add_child(_action_btn)

	# 6. Блок пробития бур-лифта на следующий уровень
	_unlock_box = VBoxContainer.new()
	_unlock_box.add_theme_constant_override("separation", 3)
	_unlock_box.visible = false
	vbox.add_child(_unlock_box)
	_finale_btn = Button.new()
	_finale_btn.visible = false
	_finale_btn.focus_mode = Control.FOCUS_NONE
	_finale_btn.pressed.connect(func() -> void: finale_requested.emit())
	vbox.add_child(_finale_btn)


func update_finale_available(available: bool) -> void:
	_finale_btn.visible = available
	if available:
		_finale_btn.text = GameDB.t("ENTITY_FINALE_PREVIEW")


func update_entity_forecast(show_forecast: bool) -> void:
	_entity_forecast.visible = show_forecast
	if show_forecast:
		_entity_forecast.text = GameDB.t("ENTITY_TIDE_FORECAST")


func update_state(level: int, in_mine: bool, max_unlocked: int = 1) -> void:
	current_level = clampi(level, 1, 5)
	max_unlocked_level = clampi(max_unlocked, 1, 5)
	is_in_mine = in_mine
	_lvl_label.text = "Уровень: %d" % current_level
	if current_level > max_unlocked_level:
		_lvl_label.text += "  (ЗАКРЫТ)"
	_depth_label.text = "Глубина: %.0f м" % (float(current_level) * depth_per_level)
	_up_btn.visible = not is_in_mine
	_down_btn.visible = not is_in_mine
	_action_btn.text = "На базу" if is_in_mine else "Спуск"
	# Спуск разрешён только на пробитые уровни
	_action_btn.disabled = (not is_in_mine) and current_level > max_unlocked_level
	_action_btn.tooltip_text = "Уровень -%d закрыт: пробейте бур-лифт" % current_level if _action_btn.disabled else ""
	if is_in_mine:
		_unlock_box.visible = false


# Рецепт пробития следующего уровня + наличие ресурсов (рюкзак + сундук базы).
func update_unlock_info(recipe: Array, available: Dictionary) -> void:
	if _unlock_box == null:
		return
	if is_in_mine:
		_unlock_box.visible = false
		return
	var sig: String = str(recipe.size()) + "|" + str(available)
	if sig == _unlock_sig:
		return
	_unlock_sig = sig

	for ch in _unlock_box.get_children():
		_unlock_box.remove_child(ch)
		ch.queue_free()

	if recipe.is_empty():
		_unlock_box.visible = false
		return
	_unlock_box.visible = true

	var head := Label.new()
	head.text = "ПРОБИТЬ БУР-ЛИФТ"
	head.add_theme_font_size_override("font_size", 12)
	head.modulate = Color(0.95, 0.75, 0.25)
	_unlock_box.add_child(head)

	var can: bool = true
	for ing in recipe:
		var have: int = int(available.get(str(ing["item_id"]), 0))
		var need: int = int(ing["count"])
		if have < need:
			can = false
		var l := Label.new()
		l.text = "%s: %d/%d" % [str(ing["name"]), have, need]
		l.add_theme_font_size_override("font_size", 11)
		l.modulate = Color(0.65, 0.90, 0.65) if have >= need else Color(0.90, 0.55, 0.50)
		_unlock_box.add_child(l)

	var b := Button.new()
	b.text = "Пробить бур-лифт"
	b.disabled = not can
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(func(): unlock_requested.emit())
	_unlock_box.add_child(b)


func _on_action_pressed() -> void:
	if is_in_mine:
		return_base_requested.emit()
	else:
		descend_requested.emit(current_level)
