class_name NetworkCorpseLootWindowUI extends DraggableWindow

var corpse_key: String = ""
var corpse_revision: int = -1
var corpse_slots: Array = []
var request_pending: bool = false
var _rows: VBoxContainer
var _status: Label

func _init() -> void:
	window_id = "network_corpse_loot"
	window_title = "Обыск (сеть)"
	super._init()
	visible = false
	_rows = VBoxContainer.new()
	_rows.add_theme_constant_override("separation", 5)
	content_box.add_child(_rows)
	_status = Label.new()
	_status.text = "Ожидание снимка хоста…"
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	content_box.add_child(_status)

func open_for_corpse_key(key: String) -> void:
	if key.is_empty():
		return
	corpse_key = key
	corpse_revision = -1
	corpse_slots.clear()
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
	_status.text = "Host не смог обновить содержимое трупа. Проверьте расстояние или состояние трупа и повторите открытие."

func _has_any_item() -> bool:
	for raw_slot in corpse_slots:
		if typeof(raw_slot) == TYPE_DICTIONARY:
			var slot: Dictionary = raw_slot
			if not str(slot.get("item_id", "")).is_empty() and int(slot.get("count", 0)) > 0:
				return true
	return false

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
		# The transaction sequence is stale and the host supplied no usable
		# snapshot. Refresh inventory/revision before enabling another transfer.
		request_pending = true
		_render_snapshot()
		_status.text = "Запрос устарел — обновляю содержимое трупа…"
		if Net.request_corpse_snapshot(corpse_key) <= 0:
			request_pending = false
			_render_snapshot()
			_status.text = "Запрос устарел. Не удалось обновить снимок хоста."
	elif not reason.is_empty() and reason != "ok":
		_status.text = reason

func _render_snapshot() -> void:
	for child in _rows.get_children():
		child.queue_free()
	if corpse_revision < 0:
		_status.text = "Ожидание снимка хоста…"
		return
	var any_item := false
	for i in range(corpse_slots.size()):
		var slot: Dictionary = corpse_slots[i]
		var item_id: String = str(slot.get("item_id", ""))
		var count: int = int(slot.get("count", 0))
		var row := HBoxContainer.new()
		var label := Label.new()
		if item_id.is_empty() or count <= 0:
			label.text = "%02d — пусто" % (i + 1)
		else:
			any_item = true
			var db: Node = get_tree().root.get_node_or_null("GameDB")
			var item: ItemData = db.call("make_item_data", item_id) as ItemData if db != null and db.has_method("make_item_data") else null
			label.text = "%02d — %s × %d" % [i + 1, item.display_name if item != null else item_id, count]
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(label)
		if not item_id.is_empty() and count > 0:
			var amount := SpinBox.new()
			amount.min_value = 1
			amount.max_value = count
			amount.step = 1
			amount.value = count
			amount.custom_minimum_size = Vector2(72, 0)
			amount.editable = not request_pending
			row.add_child(amount)
			var take := Button.new()
			take.text = "Забрать"
			take.disabled = request_pending
			take.pressed.connect(_request_take_slot.bind(i, amount))
			row.add_child(take)
		_rows.add_child(row)
	_status.text = ("Revision %d — запрос переноса отправлен…" % corpse_revision) if request_pending else ("Revision %d — труп пуст" % corpse_revision if not any_item else "Содержимое получено от хоста. Выберите предмет для переноса в свой инвентарь.")
	
func _request_take_slot(slot_idx: int, amount_input: SpinBox) -> void:
	if request_pending or corpse_revision < 0 or corpse_key.is_empty():
		return
	var amount: int = int(amount_input.value)
	if amount <= 0:
		return
	var request_id: int = Net.request_corpse_transaction(corpse_key,
		{"type": "take_slot", "slot": slot_idx, "count": amount}, corpse_revision)
	if request_id <= 0:
		_status.text = "Не удалось отправить запрос хосту."
		return
	request_pending = true
	_render_snapshot()
