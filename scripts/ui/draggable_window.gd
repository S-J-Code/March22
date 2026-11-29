class_name DraggableWindow extends PanelContainer

const LAYOUT_CFG_PATH: String = "user://ui_layout.cfg"

@export var window_id: String = "window"
@export var window_title: String = "Окно"
# Смещение при центрировании, если у окна нет сохранённой позиции:
# несколько окон одного типа не ложатся друг на друга (окна осмотра).
var cascade_index: int = 0

var _title_bar: PanelContainer
var _title_label: Label
var _close_btn: Button
var content_box: VBoxContainer

var _dragging: bool = false
var _drag_offset: Vector2 = Vector2.ZERO
var _position_loaded: bool = false
var _refit_pending: bool = false
var _auto_centered: bool = false   # позиция выставлена центрированием, а не сохранена/перетащена

signal window_closed()
signal window_opened()


func _init() -> void:
	_close_btn = Button.new()
	_close_btn.text = "✕"
	_close_btn.flat = true
	_close_btn.focus_mode = Control.FOCUS_NONE
	_close_btn.custom_minimum_size = Vector2(26, 24)
	_close_btn.pressed.connect(close_window)
	mouse_filter = Control.MOUSE_FILTER_STOP
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.08, 0.09, 0.12, 0.94)
	style.border_color = Color(0.28, 0.34, 0.42, 0.95)
	style.set_border_width_all(2)
	style.set_corner_radius_all(6)
	add_theme_stylebox_override("panel", style)

	var root_vbox := VBoxContainer.new()
	root_vbox.add_theme_constant_override("separation", 0)
	add_child(root_vbox)

	# Шапка окна (за неё таскаем)
	_title_bar = PanelContainer.new()
	_title_bar.mouse_filter = Control.MOUSE_FILTER_STOP
	_title_bar.mouse_default_cursor_shape = Control.CURSOR_MOVE
	var bar_style := StyleBoxFlat.new()
	bar_style.bg_color = Color(0.14, 0.17, 0.22, 0.98)
	bar_style.corner_radius_top_left = 4
	bar_style.corner_radius_top_right = 4
	bar_style.content_margin_left = 10
	bar_style.content_margin_right = 6
	bar_style.content_margin_top = 4
	bar_style.content_margin_bottom = 4
	_title_bar.add_theme_stylebox_override("panel", bar_style)
	_title_bar.gui_input.connect(_on_title_bar_input)
	root_vbox.add_child(_title_bar)

	var bar_hbox := HBoxContainer.new()
	bar_hbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title_bar.add_child(bar_hbox)

	_title_label = Label.new()
	_title_label.text = window_title
	_title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title_label.add_theme_font_size_override("font_size", 14)
	bar_hbox.add_child(_title_label)

	_close_btn = Button.new()
	_close_btn.text = "✕"
	_close_btn.flat = true
	_close_btn.custom_minimum_size = Vector2(26, 24)
	_close_btn.pressed.connect(close_window)
	bar_hbox.add_child(_close_btn)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 10)
	margin.add_theme_constant_override("margin_right", 10)
	margin.add_theme_constant_override("margin_top", 8)
	margin.add_theme_constant_override("margin_bottom", 10)
	root_vbox.add_child(margin)

	content_box = VBoxContainer.new()
	content_box.add_theme_constant_override("separation", 8)
	margin.add_child(content_box)


func _ready() -> void:
	_title_label.text = window_title
	call_deferred("_restore_saved_position")


func set_title(new_title: String) -> void:
	window_title = new_title
	if _title_label:
		_title_label.text = new_title


func open_window() -> void:
	visible = true
	move_to_front()
	window_opened.emit()
	if not _position_loaded:
		call_deferred("_restore_saved_position")
	else:
		call_deferred("_fit_and_clamp")


# Окно по размеру содержимого. Первый расчёт делаем сразу, второй — на следующем
# кадре: в кадре открытия дочерние Label/RichTextLabel ещё не знают ширину и
# считают перенос строк при нулевой ширине, из-за чего минимум раздувался и окно
# «растягивалось» пустым объёмом (высота не возвращалась назад сама).
# Кадр первичной укладки прячем: пользователь не видит раздутый прямоугольник.
func _fit_and_clamp() -> void:
	fit_to_content()
	_clamp_to_viewport()
	if _refit_pending or not is_inside_tree():
		return
	_refit_pending = true
	modulate.a = 0.0
	await get_tree().process_frame
	_refit_pending = false
	if not is_instance_valid(self):
		return
	modulate.a = 1.0
	if not visible:
		return
	fit_to_content()
	_recenter_if_auto()
	_clamp_to_viewport()


func fit_to_content() -> void:
	size = Vector2.ZERO
	reset_size()


# Окно, вставшее по центру само, после пересчёта размера центрируется заново.
func _recenter_if_auto() -> void:
	if not _auto_centered:
		return
	global_position = (get_viewport_rect().size - size) * 0.5 + Vector2(cascade_index, cascade_index) * 26.0


func _restore_saved_position() -> void:
	_position_loaded = true
	fit_to_content()
	var cfg := ConfigFile.new()
	if not window_id.is_empty() and cfg.load(LAYOUT_CFG_PATH) == OK and cfg.has_section_key("windows", window_id):
		var saved: Variant = cfg.get_value("windows", window_id)
		if saved is Vector2:
			global_position = saved
			_clamp_to_viewport()
			return
	_auto_centered = true
	_recenter_if_auto()
	_clamp_to_viewport()


func close_window() -> void:
	visible = false
	_dragging = false
	window_closed.emit()


func _on_title_bar_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			_dragging = true
			_auto_centered = false   # окно тащат вручную — автцентрирование больше не применяется
			_drag_offset = get_global_mouse_position() - global_position
			move_to_front()
			accept_event()
		else:
			if _dragging:
				_dragging = false
				_save_position()
				accept_event()
	elif event is InputEventMouseMotion and _dragging:
		global_position = get_global_mouse_position() - _drag_offset
		_clamp_to_viewport()
		accept_event()


func _clamp_to_viewport() -> void:
	var vp_size: Vector2 = get_viewport_rect().size
	var max_x: float = maxf(0.0, vp_size.x - size.x)
	var max_y: float = maxf(0.0, vp_size.y - size.y)
	global_position = Vector2(
		clampf(global_position.x, 0.0, max_x),
		clampf(global_position.y, 0.0, max_y)
	)


func _save_position() -> void:
	if window_id.is_empty():
		return
	var cfg := ConfigFile.new()
	cfg.load(LAYOUT_CFG_PATH)
	cfg.set_value("windows", window_id, global_position)
	cfg.save(LAYOUT_CFG_PATH)
