class_name NetworkCorpseLootWindowUI extends DraggableWindow

const SLOT_SIZE := Vector2(54, 54)
const GRID_COLUMNS := 4

var corpse_key: String = ""
var corpse_revision: int = -1
var corpse_slots: Array = []
var request_pending: bool = false
var _grid: GridContainer
var _status: Label
var _selected_slot: int = -1
var _selected_amount: SpinBox
var _take_button: Button
var _detail_label: Label
var _slot_buttons: Array[Button] = []

func _init() -> void:
	window_id = "network_corpse_loot"
	window_title = "Обыск трупа"
	super._init()
	UITheme.apply_to(self)
	visible = false
	content_box.add_theme_constant_override("separation", 8)

	_grid = GridContainer.new()
	_grid.columns = GRID_COLUMNS
	_grid.add_theme_constant_override("h_separation", 6)
	_grid.add_theme_constant_override("v_separation", 6)
	content_box.add_child(_grid)

	var divider := HSeparator.new()
	content_box.add_child(divider)

	_detail_label = Label.new()
	_detail_label.text = "Выберите предмет"
	_detail_label.add_theme_color_override("font_color", UITheme.COL_TEXT_MUTED)
	_detail_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	content_box.add_child(_detail_label)

	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 6)
	content_box.add_child(actions)

	_selected_amount = SpinBox.new()
	_selected_amount.min_value = 1
	_selected_amount.max_value = 1
	_selected_amount.value = 1
	_selected_amount.step = 1
	_selected_amount.custom_minimum_size = Vector2(82, 0)
	_selected_amount.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	actions.add_child(_selected_amount)

	_take_button = Button.new()
	_take_button.text = "Забрать"
	_take_button.disabled = true
	_take_button.pressed.connect(_request_selected_slot)
	actions.add_child(_take_button)

	_status = Label.new()
	_status.text = "Ожидание снимка хоста…"
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_color_override("font_color", UITheme.COL_TEXT_MUTED)
	content_box.add_child(_status)

func open_for_corpse_key(key: String) -> void:
	if key.is_empty():
		return
	corpse_key = key
	corpse_revision = -1
	corpse_slots.clear()
	_selected_slot = -1
	request_pending = false
	set_title("Обыск трупа")
	_render_snapshot()
	open_window()

func apply_snapshot(key: String, snapshot: Array, revision: int) -> void:
	if key != corpse_key or revision < 0 or revision < corpse_revision:
		return
	corpse_slots = snapshot.duplicate(true)
	corpse_revision = revision
	request_pending = false
	if _selected_slot >= corpse_slots.size() or not _slot_has_item(_selected_slot):
		_selected_slot = -1
	_render_snapshot()
	if not _has_any_item():
		close_window()

func apply_snapshot_error(key: String) -> void:
	if key != corpse_key:
		return
	request_pending = false
	if not visible:
		return
	_render_snapshot()
	_status.text = "Не удалось обновить содержимое трупа. Проверьте расстояние и повторите открытие."

func _has_any_item() -> bool:
	for i in range(corpse_slots.size()):
		if _slot_has_item(i):
			return true
	return false

func _slot_has_item(slot_idx: int) -> bool:
	if slot_idx < 0 or slot_idx >= corpse_slots.size():
		return false
	var raw: Variant = corpse_slots[slot_idx]
	if not raw is Dictionary:
		return false
	var slot: Dictionary = raw
	return not str(slot.get("item_id", "")).is_empty() and int(slot.get("count", 0)) > 0

func apply_transaction_result(key: String, snapshot: Array, revision: int, reason: String) -> void:
	if key != corpse_key:
		return
	request_pending = false
	if revision >= 0:
		apply_snapshot(key, snapshot, revision)
	if not visible:
		return
	_render_snapshot()
	if reason == "stale_request":
		request_pending = true
		_render_snapshot()
		_status.text = "Запрос устарел — обновляю содержимое…"
		if Net.request_corpse_snapshot(corpse_key) <= 0:
			request_pending = false
			_render_snapshot()
			_status.text = "Не удалось обновить снимок хоста."
	elif not reason.is_empty() and reason != "ok":
		_status.text = reason

func _make_slot_button(slot_idx: int) -> Button:
	var button := Button.new()
	button.custom_minimum_size = SLOT_SIZE
	button.focus_mode = Control.FOCUS_NONE
	button.clip_contents = true
	button.pressed.connect(_select_slot.bind(slot_idx))
	return button

func _render_snapshot() -> void:
	for child in _grid.get_children():
		child.queue_free()
	_slot_buttons.clear()
	if corpse_revision < 0:
		_detail_label.text = "Ожидание данных от хоста…"
		_take_button.disabled = true
		_status.text = "Ожидание снимка хоста…"
		return

	var any_item := false
	for i in range(corpse_slots.size()):
		var slot: Dictionary = corpse_slots[i] if corpse_slots[i] is Dictionary else {}
		var item_id := str(slot.get("item_id", ""))
		var count := int(slot.get("count", 0))
		var button := _make_slot_button(i)
		if not item_id.is_empty() and count > 0:
			any_item = true
			var db: Node = get_tree().root.get_node_or_null("GameDB")
			var item: ItemData = db.call("make_item_data", item_id) as ItemData if db != null and db.has_method("make_item_data") else null
			var short_name := item.short_label if item != null else "?"
			var tint := item.icon_color if item != null else UITheme.COL_TEXT_MUTED
			button.text = "%s\n%d" % [short_name, count]
			button.add_theme_color_override("font_color", tint)
			button.add_theme_font_size_override("font_size", 13)
			button.tooltip_text = "%s × %d" % [item.display_name if item != null else item_id, count]
			button.add_theme_stylebox_override("normal", UITheme.make_box(UITheme.COL_BG_SLOT, UITheme.COL_ACCENT if i == _selected_slot else UITheme.COL_BORDER, 2 if i == _selected_slot else 1, 5, 2, 2))
			button.add_theme_stylebox_override("hover", UITheme.make_box(Color(0.19, 0.22, 0.29, 1.0), UITheme.COL_ACCENT, 1, 5, 2, 2))
			button.add_theme_stylebox_override("pressed", UITheme.make_box(Color(0.12, 0.15, 0.21, 1.0), UITheme.COL_ACCENT, 2, 5, 2, 2))
		else:
			button.text = "%02d" % (i + 1)
			button.disabled = true
			button.add_theme_color_override("font_color", UITheme.COL_TEXT_MUTED)
			button.add_theme_stylebox_override("normal", UITheme.make_box(Color(0.07, 0.08, 0.11, 0.7), Color(0.20, 0.24, 0.31, 0.65), 1, 5, 2, 2))
		button.disabled = request_pending or not _slot_has_item(i)
		_grid.add_child(button)
		_slot_buttons.append(button)

	_update_selection()
	if request_pending:
		_status.text = "Запрос переноса отправлен хосту…"
	elif not any_item:
		_status.text = "Труп пуст."
	else:
		_status.text = "Выберите слот и количество предметов для переноса."

func _select_slot(slot_idx: int) -> void:
	if request_pending or not _slot_has_item(slot_idx):
		return
	_selected_slot = slot_idx
	_render_snapshot()

func _update_selection() -> void:
	var valid := _slot_has_item(_selected_slot)
	if not valid:
		_detail_label.text = "Выберите предмет"
		_selected_amount.min_value = 1
		_selected_amount.max_value = 1
		_selected_amount.value = 1
		_selected_amount.editable = false
		_take_button.disabled = true
		return
	var slot: Dictionary = corpse_slots[_selected_slot]
	var item_id := str(slot.get("item_id", ""))
	var count := int(slot.get("count", 0))
	var db: Node = get_tree().root.get_node_or_null("GameDB")
	var item: ItemData = db.call("make_item_data", item_id) as ItemData if db != null and db.has_method("make_item_data") else null
	_detail_label.text = "%s × %d" % [item.display_name if item != null else item_id, count]
	_selected_amount.min_value = 1
	_selected_amount.max_value = count
	_selected_amount.value = mini(int(_selected_amount.value), count)
	_selected_amount.editable = not request_pending
	_take_button.disabled = request_pending

func _request_selected_slot() -> void:
	if request_pending or corpse_revision < 0 or corpse_key.is_empty() or not _slot_has_item(_selected_slot):
		return
	var amount := int(_selected_amount.value)
	if amount <= 0:
		return
	var request_id: int = Net.request_corpse_transaction(corpse_key, {"type": "take_slot", "slot": _selected_slot, "count": amount}, corpse_revision)
	if request_id <= 0:
		_status.text = "Не удалось отправить запрос хосту."
		return
	request_pending = true
	_render_snapshot()
