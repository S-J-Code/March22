class_name NotificationFeedUI extends VBoxContainer
# Чат-лента событий по центру над хотбаром: до 4 строк, новые снизу, старые плавно гаснут.
# Заменяет одиночную строку статуса.

const MAX_MESSAGES: int = 4
const DEFAULT_HOLD_TIME: float = 4.2
const FADE_TIME: float = 0.75

var _entries: Array[Dictionary] = []  # {node: PanelContainer, age: float, hold: float}


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	alignment = BoxContainer.ALIGNMENT_END
	add_theme_constant_override("separation", 4)
	# Якорь по центру снизу — прямо над хотбаром и полоской стамины
	anchor_left = 0.5
	anchor_right = 0.5
	anchor_top = 1.0
	anchor_bottom = 1.0
	offset_left = -260.0
	offset_right = 260.0
	offset_top = -245.0
	offset_bottom = -112.0


func push_message(text: String, duration: float = DEFAULT_HOLD_TIME, color: Color = Color(0.92, 0.95, 0.98)) -> void:
	if text.strip_edges().is_empty():
		return

	var pill := PanelContainer.new()
	pill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pill.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	pill.add_theme_stylebox_override(
		"panel",
		UITheme.make_box(Color(0.05, 0.06, 0.085, 0.78), Color(color.r, color.g, color.b, 0.42), 1, 5, 12, 4)
	)

	var lbl := Label.new()
	lbl.text = text
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.add_theme_font_size_override("font_size", 13)
	lbl.modulate = color
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pill.add_child(lbl)

	add_child(pill)
	_entries.append({
		"node": pill,
		"age": 0.0,
		"hold": maxf(1.2, duration),
	})

	# Оставляем максимум 4 сообщения (самые старые убираем сверху)
	while _entries.size() > MAX_MESSAGES:
		var old: Dictionary = _entries.pop_front()
		if is_instance_valid(old["node"]):
			(old["node"] as Node).queue_free()


# Сколько сообщений сейчас в ленте (для тестов и внешних проверок).
func get_message_count() -> int:
	return _entries.size()


func get_message_texts() -> PackedStringArray:
	var out := PackedStringArray()
	for e in _entries:
		var n: Node = e["node"] as Node
		if is_instance_valid(n) and n.get_child_count() > 0:
			out.append((n.get_child(0) as Label).text)
	return out


func clear_feed() -> void:
	for e in _entries:
		var n: Node = e["node"] as Node
		if is_instance_valid(n):
			n.queue_free()
	_entries.clear()


func _process(delta: float) -> void:
	if _entries.is_empty():
		return

	var keep: Array[Dictionary] = []
	for e in _entries:
		var node: Control = e["node"] as Control
		if not is_instance_valid(node):
			continue
		e["age"] = float(e["age"]) + delta
		var hold: float = float(e["hold"])
		var age: float = float(e["age"])

		if age >= hold + FADE_TIME:
			node.queue_free()
			continue

		if age > hold:
			var a: float = clampf(1.0 - (age - hold) / FADE_TIME, 0.0, 1.0)
			node.modulate.a = a
		else:
			node.modulate.a = clampf(age / 0.14, 0.0, 1.0)
		keep.append(e)

	_entries = keep
