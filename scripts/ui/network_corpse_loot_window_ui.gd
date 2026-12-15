class_name NetworkCorpseLootWindowUI extends DraggableWindow

const SLOT_SIZE := Vector2(58, 58)

var corpse_key: String = ""
var corpse_revision: int = -1
var corpse_slots: Array = []
var request_pending: bool = false
var _take_all_pending: bool = false
var _grid: GridContainer
var _empty_label: Label
var _take_all_btn: Button
var _slot_nodes: Array[PanelContainer] = []

func _init() -> void:
	window_id = "network_corpse_loot"
	window_title = "Обыск"
	super._init()
	visible = false
	custom_minimum_size = Vector2(240, 0)

	_grid = GridContainer.new()
	_grid.columns = 4
	_grid.add_theme_constant_override("h_separation", 6)
	_grid.add_theme_constant_override("v_separation", 6)
	_grid.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	content_box.add_child(_grid)

	_empty_label = Label.new()
	_empty_label.text = "Здесь пусто"
	_empty_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_empty_label.modulate = Color(0.6, 0.65, 0.7)
	_empty_label.visible = false
	_empty_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	content_box.add_child(_empty_label)

	_take_all_btn = Button.new()
	_take_all_btn.text = "Забрать всё"
	_take_all_btn.focus_mode = Control.FOCUS_NONE
	_take_all_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_take_all_btn.pressed.connect(_on_take_all_pressed)
	content_box.add_child(_take_all_btn)
	content_box.size_flags_vertical = Control.SIZE_SHRINK_BEGIN

func open_for_corpse_key(key: String) -> void:
	if key.is_empty():
		return
	corpse_key = key
	corpse_revision = -1
	corpse_slots.clear()
	request_pending = false
	set_title("Обыск трупа")
	_render_snapshot()
	custom_minimum_size = Vector2(240, 0)
	size = Vector2(240, 120)
	open_window()
	call_deferred("_force_compact_size")

func _force_compact_size() -> void:
	if not is_inside_tree():
		return
	await get_tree().process_frame
	if is_inside_tree() and visible:
		size = Vector2(240, 0)
		reset_size()
		_clamp_to_viewport()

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
	if visible:
		_render_snapshot()
		_empty_label.text = "Не удалось получить содержимое от хоста"
		_empty_label.visible = true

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
		if Net.request_corpse_snapshot(corpse_key) <= 0:
			request_pending = false
			_empty_label.text = "Не удалось обновить содержимое"
			_empty_label.visible = true
	elif _take_all_pending:
		if reason != "ok":
			_take_all_pending = false
			_empty_label.text = reason
			_empty_label.visible = true
		else:
			_request_next_take_all_slot()
	elif not reason.is_empty() and reason != "ok":
		_empty_label.text = reason
		_empty_label.visible = true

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

func _render_snapshot() -> void:
	for child in _grid.get_children():
		child.queue_free()
	_slot_nodes.clear()
	if corpse_revision < 0:
		_empty_label.text = "Ожидание снимка хоста…"
		_empty_label.visible = true
		_take_all_btn.visible = false
		return

	var any_item := false
	for i in range(corpse_slots.size()):
		var slot: Dictionary = corpse_slots[i] if corpse_slots[i] is Dictionary else {}
		var item_id := str(slot.get("item_id", ""))
		var count := int(slot.get("count", 0))
		var panel := _make_slot(i)
		var content := Control.new()
		content.custom_minimum_size = Vector2(54, 54)
		content.mouse_filter = Control.MOUSE_FILTER_IGNORE
		panel.add_child(content)

		var icon_bg := ColorRect.new()
		icon_bg.position = Vector2(5, 3)
		icon_bg.size = Vector2(44, 33)
		icon_bg.color = Color(0.18, 0.19, 0.24)
		icon_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
		content.add_child(icon_bg)

		var icon_tex := TextureRect.new()
		icon_tex.position = Vector2(5, 3)
		icon_tex.size = Vector2(44, 33)
		icon_tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon_tex.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		icon_tex.mouse_filter = Control.MOUSE_FILTER_IGNORE
		content.add_child(icon_tex)

		var short_label := Label.new()
		short_label.position = Vector2(2, 8)
		short_label.size = Vector2(50, 22)
		short_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		short_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		short_label.add_theme_font_size_override("font_size", 12)
		short_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		content.add_child(short_label)

		var count_label := Label.new()
		count_label.position = Vector2(2, 36)
		count_label.size = Vector2(50, 15)
		count_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		count_label.add_theme_font_size_override("font_size", 11)
		count_label.add_theme_constant_override("outline_size", 2)
		count_label.add_theme_color_override("font_outline_color", Color(0.03, 0.04, 0.06, 0.95))
		count_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		content.add_child(count_label)

		if not item_id.is_empty() and count > 0:
			any_item = true
			var db: Node = get_tree().root.get_node_or_null("GameDB")
			var item: ItemData = db.call("make_item_data", item_id) as ItemData if db != null and db.has_method("make_item_data") else null
			var baked: Texture2D = ItemIconBaker.get_icon(item_id)
			if baked != null:
				icon_tex.texture = baked
				icon_tex.visible = true
				icon_bg.color = Color(0.09, 0.10, 0.13)
			elif item != null:
				icon_bg.color = item.icon_color
				short_label.text = item.short_label
			count_label.text = str(count) if count > 1 else ""
			panel.tooltip_text = "%s × %d" % [item.display_name if item != null else item_id, count]
		else:
			short_label.text = ""
			count_label.text = ""
			panel.modulate = Color(0.62, 0.65, 0.72, 0.65)
		panel.set_meta("slot_index", i)
		panel.gui_input.connect(_on_slot_gui_input.bind(i))
		panel.mouse_filter = Control.MOUSE_FILTER_STOP
		panel.modulate.a = 0.55 if request_pending else 1.0
		_grid.add_child(panel)
		_slot_nodes.append(panel)

	_empty_label.text = "Здесь пусто" if not any_item else ""
	_empty_label.visible = not any_item
	_take_all_btn.visible = any_item
	_take_all_btn.disabled = request_pending
	for panel in _slot_nodes:
		panel.mouse_filter = Control.MOUSE_FILTER_IGNORE if request_pending else Control.MOUSE_FILTER_STOP

func _make_slot(slot_idx: int) -> PanelContainer:
	var panel := PanelContainer.new()
	panel.custom_minimum_size = SLOT_SIZE
	panel.add_theme_stylebox_override("panel", _slot_style(false))
	return panel

func _slot_style(_highlighted: bool) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.14, 0.15, 0.2, 0.95)
	style.border_color = Color(0.32, 0.36, 0.46, 0.9)
	style.set_border_width_all(1)
	style.set_corner_radius_all(4)
	return style

func _on_slot_gui_input(event: InputEvent, slot_idx: int) -> void:
	if request_pending or not (event is InputEventMouseButton) or not event.pressed:
		return
	if event.button_index == MOUSE_BUTTON_LEFT and event.double_click:
		_request_slot(slot_idx, int(corpse_slots[slot_idx].get("count", 1)))
		accept_event()

func _request_slot(slot_idx: int, amount: int) -> void:
	if request_pending or not _slot_has_item(slot_idx) or corpse_revision < 0:
		return
	var request_id: int = Net.request_corpse_transaction(corpse_key, {"type": "take_slot", "slot": slot_idx, "count": amount}, corpse_revision)
	if request_id > 0:
		request_pending = true
		_render_snapshot()

func _on_take_all_pressed() -> void:
	if request_pending or corpse_revision < 0:
		return
	_take_all_pending = true
	_request_next_take_all_slot()

func _request_next_take_all_slot() -> void:
	if request_pending or corpse_revision < 0:
		return
	# A humanoid backpack can be transferred only after its storage is empty.
	var bag := PlayerZombie.SLOT_BACKPACK_EQUIP
	if corpse_slots.size() >= PlayerZombie.SLOT_BP_START and _slot_has_item(bag):
		for i in range(PlayerZombie.SLOT_BP_START, corpse_slots.size()):
			if _slot_has_item(i):
				_request_slot(i, int(corpse_slots[i].get("count", 1)))
				return
	for i in range(corpse_slots.size()):
		if _slot_has_item(i):
			_request_slot(i, int(corpse_slots[i].get("count", 1)))
			return
	_take_all_pending = false
	if not _has_any_item():
		close_window()
	else:
		_render_snapshot()
