class_name NotificationFeedUI extends VBoxContainer
# Лог-терминал событий в правом нижнем углу над панелью «Контейнеры».
# Свёрнутый: 6 последних строк (яркость 8.5 с, затем приглушение до 30%), клики проходят в мир.
# По кнопке или клавише [L] разворачивается история до 40 строк со скроллом.

const MAX_HISTORY: int = 40
const MAX_VISIBLE_COLLAPSED: int = 6
const DEFAULT_HOLD_TIME: float = 8.5
const FADE_TIME: float = 1.6
const IDLE_ALPHA: float = 0.30

var _history: Array[Dictionary] = []  # {tag, text, color, age, hold, row_c, row_e}
var _expanded: bool = false

var _header_row: HBoxContainer
var _toggle_btn: Button
var _collapsed_panel: PanelContainer
var _collapsed_list: VBoxContainer
var _expanded_panel: PanelContainer
var _expanded_scroll: ScrollContainer
var _expanded_list: VBoxContainer


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	alignment = BoxContainer.ALIGNMENT_END
	add_theme_constant_override("separation", 4)
	# Мобы (например, слепыш-ползун) находят лог через группу, без знания о Main.
	add_to_group("notification_feed")

	# Правый нижний угол, зазор над панелью «Контейнеры»
	anchor_left = 1.0
	anchor_right = 1.0
	anchor_top = 1.0
	anchor_bottom = 1.0
	grow_horizontal = Control.GROW_DIRECTION_BEGIN
	grow_vertical = Control.GROW_DIRECTION_BEGIN
	offset_left = -368.0
	offset_right = -16.0
	offset_top = -360.0
	offset_bottom = -132.0

	_build_ui()


func _build_ui() -> void:
	_header_row = HBoxContainer.new()
	_header_row.alignment = BoxContainer.ALIGNMENT_END
	_header_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_header_row)

	_toggle_btn = Button.new()
	_toggle_btn.text = GameDB.t("HUD_LOG", "ЛОГ [L]")
	GameDB.locale_changed.connect(_on_locale_changed)
	_toggle_btn.focus_mode = Control.FOCUS_NONE
	_toggle_btn.custom_minimum_size = Vector2(82, 22)
	_toggle_btn.add_theme_font_size_override("font_size", 11)
	_toggle_btn.modulate = Color(0.82, 0.88, 0.96, 0.78)
	_toggle_btn.pressed.connect(toggle_expanded)
	_header_row.add_child(_toggle_btn)

	_collapsed_panel = PanelContainer.new()
	_collapsed_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_collapsed_panel.visible = false
	_collapsed_panel.add_theme_stylebox_override(
		"panel",
		UITheme.make_box(Color(0.05, 0.06, 0.09, 0.55), Color(0.28, 0.36, 0.48, 0.35), 1, 6, 10, 6)
	)
	add_child(_collapsed_panel)

	_collapsed_list = VBoxContainer.new()
	_collapsed_list.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_collapsed_list.add_theme_constant_override("separation", 3)
	_collapsed_panel.add_child(_collapsed_list)

	_expanded_panel = PanelContainer.new()
	_expanded_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_expanded_panel.visible = false
	_expanded_panel.custom_minimum_size = Vector2(352, 240)
	_expanded_panel.add_theme_stylebox_override(
		"panel",
		UITheme.make_box(Color(0.05, 0.065, 0.095, 0.92), Color(0.36, 0.52, 0.72, 0.65), 1, 6, 10, 8)
	)
	add_child(_expanded_panel)

	_expanded_scroll = ScrollContainer.new()
	_expanded_scroll.custom_minimum_size = Vector2(332, 224)
	_expanded_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_expanded_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_expanded_panel.add_child(_expanded_scroll)

	_expanded_list = VBoxContainer.new()
	_expanded_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_expanded_list.add_theme_constant_override("separation", 4)
	_expanded_scroll.add_child(_expanded_list)


func push_message(text: String, duration: float = DEFAULT_HOLD_TIME, color: Color = Color(0.90, 0.94, 0.98)) -> void:
	var clean: String = text.strip_edges()
	if clean.is_empty():
		return

	var tag_info: Dictionary = _detect_tag(clean, color)
	var tag: String = str(tag_info["tag"])
	var tag_col: Color = tag_info["color"] as Color
	var hold_t: float = maxf(DEFAULT_HOLD_TIME, duration)

	var row_c: HBoxContainer = _make_row(tag, clean, tag_col, color)
	var row_e: HBoxContainer = _make_row(tag, clean, tag_col, color)
	_collapsed_list.add_child(row_c)
	_expanded_list.add_child(row_e)

	_history.append({
		"tag": tag,
		"text": clean,
		"color": color,
		"age": 0.0,
		"hold": hold_t,
		"row_c": row_c,
		"row_e": row_e,
	})

	while _history.size() > MAX_HISTORY:
		var old: Dictionary = _history.pop_front()
		if is_instance_valid(old["row_c"]):
			(old["row_c"] as Node).queue_free()
		if is_instance_valid(old["row_e"]):
			(old["row_e"] as Node).queue_free()

	_sync_collapsed_visibility()
	_update_header_label()

	if _expanded and _expanded_scroll:
		call_deferred("_scroll_to_bottom")


func _scroll_to_bottom() -> void:
	if _expanded_scroll and is_instance_valid(_expanded_scroll):
		var vbar := _expanded_scroll.get_v_scroll_bar()
		if vbar:
			_expanded_scroll.scroll_vertical = int(vbar.max_value)


func _make_row(tag: String, text: String, tag_col: Color, text_col: Color) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 6)

	var tag_lbl := Label.new()
	tag_lbl.text = tag
	tag_lbl.custom_minimum_size = Vector2(44, 0)
	tag_lbl.add_theme_font_size_override("font_size", 11)
	tag_lbl.modulate = tag_col
	tag_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(tag_lbl)

	var msg_lbl := Label.new()
	msg_lbl.text = text
	msg_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	msg_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	msg_lbl.add_theme_font_size_override("font_size", 12)
	msg_lbl.modulate = text_col
	msg_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(msg_lbl)

	return row


func _detect_tag(text: String, fallback_col: Color) -> Dictionary:
	var low: String = text.to_lower()
	for w in ["кислород", "o2", "баллон", "разгермет", "пробо", "удушь"]:
		if low.contains(w):
			var crit: bool = low.contains("крит") or low.contains("пробо") or low.contains("разгермет")
			return {"tag": "[O2]", "color": Color(1.0, 0.42, 0.34) if crit else Color(0.35, 0.88, 1.0)}
	for w in ["двойник", "бьёт", "урон", "атак", "опасн", "уничтожен", "сломан", "лава"]:
		if low.contains(w):
			return {"tag": "[БОЙ]", "color": Color(1.0, 0.38, 0.30)}
	for w in ["опыт", "xp", "уровень", "пробит", "открыт"]:
		if low.contains(w):
			return {"tag": "[XP]", "color": Color(1.0, 0.86, 0.32)}
	for w in ["подобр", "создан", "заправл", "канистр", "шлак", "рюкзак", "нет места", "полн"]:
		if low.contains(w):
			return {"tag": "[ЛУТ]", "color": Color(0.45, 0.92, 0.65)}
	return {"tag": "[СИСТ]", "color": fallback_col.darkened(0.1)}


func _sync_collapsed_visibility() -> void:
	var total: int = _history.size()
	var start_idx: int = maxi(0, total - MAX_VISIBLE_COLLAPSED)
	for i in range(total):
		var rc: Control = _history[i]["row_c"] as Control
		if is_instance_valid(rc):
			rc.visible = (i >= start_idx)
	_collapsed_panel.visible = (not _expanded) and (total > 0)
	_expanded_panel.visible = _expanded


func _on_locale_changed(_locale: String) -> void:
	_update_header_label()


func _update_header_label() -> void:
	if _toggle_btn == null:
		return
	if _expanded:
		_toggle_btn.text = GameDB.t("HUD_LOG_COLLAPSE", "СВЕРНУТЬ [L]")
		_toggle_btn.modulate = Color(0.55, 0.88, 1.0, 0.95)
	else:
		_toggle_btn.text = (GameDB.t("HUD_LOG_COUNT", "ЛОГ (%d) [L]") % _history.size()) if not _history.is_empty() else GameDB.t("HUD_LOG", "ЛОГ [L]")
		_toggle_btn.modulate = Color(0.82, 0.88, 0.96, 0.78)


func toggle_expanded() -> void:
	set_expanded(not _expanded)


func set_expanded(val: bool) -> void:
	_expanded = val
	_sync_collapsed_visibility()
	_update_header_label()
	if _expanded:
		call_deferred("_scroll_to_bottom")


func is_expanded() -> bool:
	return _expanded


func get_message_count() -> int:
	return _history.size()


func get_message_texts() -> PackedStringArray:
	var out := PackedStringArray()
	for e in _history:
		out.append(str(e["text"]))
	return out


func clear_feed() -> void:
	for e in _history:
		if is_instance_valid(e["row_c"]):
			(e["row_c"] as Node).queue_free()
		if is_instance_valid(e["row_e"]):
			(e["row_e"] as Node).queue_free()
	_history.clear()
	_sync_collapsed_visibility()
	_update_header_label()


func _process(delta: float) -> void:
	if _history.is_empty():
		return

	var total: int = _history.size()
	var start_idx: int = maxi(0, total - MAX_VISIBLE_COLLAPSED)
	var max_visible_alpha: float = IDLE_ALPHA

	for i in range(total):
		var e: Dictionary = _history[i]
		e["age"] = float(e["age"]) + delta
		if i < start_idx:
			continue
		var rc: Control = e["row_c"] as Control
		if not is_instance_valid(rc):
			continue
		var age: float = float(e["age"])
		var hold: float = float(e["hold"])
		var a: float = 1.0
		if age < 0.16:
			a = clampf(age / 0.16, 0.0, 1.0)
		elif age > hold:
			var t: float = clampf((age - hold) / FADE_TIME, 0.0, 1.0)
			a = lerpf(1.0, IDLE_ALPHA, t)
		rc.modulate.a = a
		max_visible_alpha = maxf(max_visible_alpha, a)

	if not _expanded and _collapsed_panel.visible:
		_collapsed_panel.modulate.a = lerpf(0.60, 1.0, clampf((max_visible_alpha - IDLE_ALPHA) / (1.0 - IDLE_ALPHA), 0.0, 1.0))
