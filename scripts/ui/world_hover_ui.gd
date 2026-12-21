class_name WorldHoverUI extends Control

signal item_dropped_to_world(drag_data: Dictionary)

var _hover_panel: PanelContainer
var _icon_lbl: Label
var _title_lbl: Label
var _sub_lbl: Label


func _init() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE

	_hover_panel = PanelContainer.new()
	_hover_panel.visible = false
	_hover_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hover_panel.z_index = 150

	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.05, 0.06, 0.09, 0.90)
	style.border_color = Color(0.75, 0.62, 0.32, 0.95)
	style.set_border_width_all(1)
	style.set_corner_radius_all(4)
	style.set_content_margin_all(6)
	_hover_panel.add_theme_stylebox_override("panel", style)
	add_child(_hover_panel)

	var hbox := HBoxContainer.new()
	hbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hbox.add_theme_constant_override("separation", 6)
	_hover_panel.add_child(hbox)

	_icon_lbl = Label.new()
	_icon_lbl.add_theme_font_size_override("font_size", 18)
	_icon_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hbox.add_child(_icon_lbl)

	var vbox := VBoxContainer.new()
	vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_theme_constant_override("separation", 0)
	hbox.add_child(vbox)

	_title_lbl = Label.new()
	_title_lbl.add_theme_font_size_override("font_size", 13)
	_title_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(_title_lbl)

	_sub_lbl = Label.new()
	_sub_lbl.add_theme_font_size_override("font_size", 10)
	_sub_lbl.modulate = Color(0.85, 0.8, 0.55)
	_sub_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(_sub_lbl)


func show_world_hint(title: String, sub_text: String, icon_symbol: String) -> void:
	_title_lbl.text = title
	_sub_lbl.text = sub_text
	_sub_lbl.visible = not sub_text.is_empty()
	_icon_lbl.text = icon_symbol
	_icon_lbl.visible = not icon_symbol.is_empty()
	_hover_panel.visible = true
	# PanelContainer сохраняет прежний размер при смене текста.
	_hover_panel.reset_size()
	_hover_panel.global_position = get_global_mouse_position() + Vector2(18, -12)


func hide_world_hint() -> void:
	_hover_panel.visible = false


func _notification(what: int) -> void:
	if what == NOTIFICATION_DRAG_BEGIN:
		var data: Variant = get_viewport().gui_get_drag_data()
		if data is Dictionary and data.has("from_container"):
			# Ловим сброс мимо всех окон (этот узел должен лежать ПЕРВЫМ в CanvasLayer)
			mouse_filter = Control.MOUSE_FILTER_PASS
	elif what == NOTIFICATION_DRAG_END:
		mouse_filter = Control.MOUSE_FILTER_IGNORE


func _can_drop_data(_at_position: Vector2, data: Variant) -> bool:
	if not (data is Dictionary) or not data.has("item"):
		return false
	var item: ItemData = data["item"] as ItemData
	var from_c: String = str(data.get("from_container", ""))
	if from_c == "hotbar":
		return true  # вытягивание из хотбара просто снимает ярлык
	return item != null and item.can_drop


func _drop_data(_at_position: Vector2, data: Variant) -> void:
	if data is Dictionary:
		item_dropped_to_world.emit(data)
