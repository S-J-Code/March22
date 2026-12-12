class_name LootWindowUI extends DraggableWindow

var current_corpse: Node = null
var _player_inventory: InventoryComponent = null
var _grid: GridContainer
var _slots_ui: Array[InventorySlotUI] = []
var _empty_label: Label
var _take_all_btn: Button

signal slot_hovered(slot_data: Dictionary, is_loot: bool)
signal slot_unhovered()
signal slot_context_requested(context: Dictionary, screen_pos: Vector2)


func _init() -> void:
	window_id = "loot_window"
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


func bind_player_inventory(inv: InventoryComponent) -> void:
	_player_inventory = inv


func open_for_corpse(corpse: Node) -> void:
	if current_corpse and current_corpse.has_signal("loot_changed"):
		if current_corpse.loot_changed.is_connected(refresh):
			current_corpse.loot_changed.disconnect(refresh)

	current_corpse = corpse
	if current_corpse == null or not is_instance_valid(current_corpse):
		close_window()
		return

	if current_corpse.has_signal("loot_changed"):
		current_corpse.loot_changed.connect(refresh)

	var cname: String = str(current_corpse.get("corpse_display_name"))
	set_title("Обыск: %s" % (cname if not cname.is_empty() else "Труп"))
	_rebuild_slots()
	refresh()

	# Жёстко обнуляем текущий размер перед показом
	custom_minimum_size = Vector2(240, 0)
	size = Vector2(240, 120)
	open_window()
	call_deferred("_force_compact_size")


func _force_compact_size() -> void:
	if not is_inside_tree():
		return
	# Ждём один кадр обновления лэйаута дочерних контролов
	await get_tree().process_frame
	if not is_inside_tree() or not visible:
		return
	size = Vector2(240, 0)
	reset_size()
	_clamp_to_viewport()


func refresh() -> void:
	if current_corpse == null or not is_instance_valid(current_corpse):
		close_window()
		return

	var any_item: bool = false
	for s in _slots_ui:
		s.refresh()
		var sd: Dictionary = current_corpse.get_loot_slot(s.slot_index)
		if sd.get("item") != null:
			any_item = true

	_empty_label.visible = not any_item
	_take_all_btn.visible = any_item


func _rebuild_slots() -> void:
	for s in _slots_ui:
		s.queue_free()
	_slots_ui.clear()

	if current_corpse == null or not is_instance_valid(current_corpse) or not current_corpse.has_method("get_loot_slot_count"):
		return

	var count: int = current_corpse.get_loot_slot_count()
	for i in range(count):
		var slot_ui := InventorySlotUI.new()
		slot_ui.container_id = "loot"
		slot_ui.slot_index = i
		slot_ui.inventory = _player_inventory
		slot_ui.loot_owner = current_corpse
		slot_ui.custom_minimum_size = Vector2(54, 54)
		slot_ui.slot_hovered.connect(func(sd: Dictionary, is_l: bool): slot_hovered.emit(sd, is_l))
		slot_ui.slot_unhovered.connect(func(): slot_unhovered.emit())
		slot_ui.slot_right_clicked.connect(func(ctx: Dictionary, pos: Vector2): slot_context_requested.emit(ctx, pos))
		slot_ui.slot_double_clicked.connect(_on_loot_slot_double_clicked)
		_grid.add_child(slot_ui)
		_slots_ui.append(slot_ui)


func _has_any_item() -> bool:
	if current_corpse == null or not is_instance_valid(current_corpse):
		return false
	for s in _slots_ui:
		var sd: Dictionary = current_corpse.get_loot_slot(s.slot_index)
		if sd.get("item") != null:
			return true
	return false





func take_single_slot(slot_idx: int, requested_amount: int = -1) -> void:
	if current_corpse == null or not is_instance_valid(current_corpse) or _player_inventory == null:
		return
	var sd: Dictionary = current_corpse.get_loot_slot(slot_idx)
	var item: ItemData = sd.get("item") as ItemData
	if item == null:
		return
	var available: int = int(sd.get("count", 1))
	var count: int = available if requested_amount <= 0 else mini(requested_amount, available)
	if count <= 0:
		return
	var meta: Dictionary = (sd.get("meta", {}) as Dictionary).duplicate(true)
	var leftover: int = _player_inventory.add_item(item, count, meta)
	var moved: int = count - leftover
	if moved > 0:
		var remaining: int = available - moved
		if remaining <= 0:
			current_corpse.set_loot_slot(slot_idx, _player_inventory._empty_slot())
		else:
			sd["count"] = remaining
			current_corpse.set_loot_slot(slot_idx, sd)
	refresh()


func _on_loot_slot_double_clicked(slot_idx: int) -> void:
	take_single_slot(slot_idx)


func _on_take_all_pressed() -> void:
	if current_corpse == null or not is_instance_valid(current_corpse) or _player_inventory == null:
		return
	for i in range(current_corpse.get_loot_slot_count()):
		take_single_slot(i)
	# Если после забора в трупе не осталось предметов — закрываем окно
	if not _has_any_item():
		close_window()
