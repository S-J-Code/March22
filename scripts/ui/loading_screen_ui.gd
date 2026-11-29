class_name LoadingScreenUI extends PanelContainer

var _title_label: Label
var _status_label: Label
var _bar: ProgressBar


func _init() -> void:
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP
	set_anchors_preset(Control.PRESET_FULL_RECT)

	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.04, 0.05, 0.08, 0.98)
	add_theme_stylebox_override("panel", bg)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)

	var vbox := VBoxContainer.new()
	vbox.custom_minimum_size = Vector2(420, 0)
	vbox.add_theme_constant_override("separation", 12)
	center.add_child(vbox)

	_title_label = Label.new()
	_title_label.text = "ЗАГРУЗКА СЕССИИ"
	_title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title_label.add_theme_font_size_override("font_size", 20)
	vbox.add_child(_title_label)

	_status_label = Label.new()
	_status_label.text = "Подготовка мира..."
	_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status_label.modulate = Color(0.75, 0.80, 0.88)
	vbox.add_child(_status_label)

	_bar = ProgressBar.new()
	_bar.min_value = 0.0
	_bar.max_value = 100.0
	_bar.value = 0.0
	_bar.custom_minimum_size = Vector2(0, 20)
	vbox.add_child(_bar)


func show_loading(title_text: String, status_text: String, progress: float = 15.0) -> void:
	_title_label.text = title_text
	_status_label.text = status_text
	_bar.value = clampf(progress, 0.0, 100.0)
	visible = true
	move_to_front()


func set_progress(status_text: String, progress: float) -> void:
	_status_label.text = status_text
	_bar.value = clampf(progress, 0.0, 100.0)


func hide_loading() -> void:
	_bar.value = 100.0
	visible = false
