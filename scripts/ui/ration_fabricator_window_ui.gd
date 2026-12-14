class_name RationFabricatorWindowUI extends DraggableWindow
# Окно синтезатора пайков и воды: очередь на 1 рецепт, прогресс и выходной лоток.

var current_station: BaseStationsImpl.RationFabricatorStation = null
var _player_inventory: InventoryComponent = null
var _chest: BaseStationsImpl.BaseChest = null
var _out_grid: GridContainer
var _progress_bar: ProgressBar
var _status_label: Label
var _recipe_buttons: Array[Button] = []
var _slots_ui: Array[InventorySlotUI] = []

signal slot_hovered(slot_data: Dictionary, is_loot: bool)
signal slot_unhovered()
signal slot_context_requested(context: Dictionary, screen_pos: Vector2)


func _init() -> void:
	window_id = "ration_fabricator_window"
	window_title = "Синтезатор пайков и воды"
	super._init()
	visible = false
	custom_minimum_size = Vector2(320, 0)

	var recipes_lbl := Label.new()
	recipes_lbl.text = "Рецепты синтеза:"
	recipes_lbl.add_theme_font_size_override("font_size", 12)
	content_box.add_child(recipes_lbl)

	for rec in BaseStationsImpl.RationFabricatorStation.RECIPES:
		var btn := Button.new()
		btn.focus_mode = Control.FOCUS_NONE
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.text = "%s\n%s" % [str(rec["title"]), _recipe_cost_text(rec)]
		btn.pressed.connect(_on_recipe_pressed.bind(str(rec["id"])))
		content_box.add_child(btn)
		_recipe_buttons.append(btn)

	_progress_bar = ProgressBar.new()
	_progress_bar.min_value = 0.0
	_progress_bar.max_value = 1.0
	_progress_bar.value = 0.0
	_progress_bar.step = 0.001
	_progress_bar.show_percentage = false
	_progress_bar.custom_minimum_size = Vector2(0, 12)
	content_box.add_child(_progress_bar)

	_status_label = Label.new()
	_status_label.text = "Станок свободен"
	_status_label.add_theme_font_size_override("font_size", 11)
	_status_label.modulate = Color(0.72, 0.92, 0.76)
	_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status_label.custom_minimum_size = Vector2(300, 0)
	content_box.add_child(_status_label)

	var out_lbl := Label.new()
	out_lbl.text = "Готово (забрать можно в рюкзак):"
	out_lbl.add_theme_font_size_override("font_size", 12)
	content_box.add_child(out_lbl)

	_out_grid = GridContainer.new()
	_out_grid.columns = 4
	_out_grid.add_theme_constant_override("h_separation", 6)
	_out_grid.add_theme_constant_override("v_separation", 6)
	content_box.add_child(_out_grid)

	var take_btn := Button.new()
	take_btn.text = "Забрать всё"
	take_btn.focus_mode = Control.FOCUS_NONE
	take_btn.pressed.connect(_on_take_all)
	content_box.add_child(take_btn)


func _recipe_cost_text(rec: Dictionary) -> String:
	var parts: PackedStringArray = []
	for ing in rec.get("ingredients", []):
		parts.append("%s×%d" % [str(ing.get("name", ing.get("item_id", ""))), int(ing.get("count", 1))])
	return "%s → %.0f с" % [", ".join(parts), float(rec.get("duration", 0.0))]


func bind_context(inv: InventoryComponent, chest: BaseStationsImpl.BaseChest) -> void:
	_player_inventory = inv
	_chest = chest


func open_for_station(station: BaseStationsImpl.RationFabricatorStation) -> void:
	if current_station != null and current_station.state_changed.is_connected(refresh):
		current_station.state_changed.disconnect(refresh)
	current_station = station
	if current_station == null:
		close_window()
		return
	current_station.state_changed.connect(refresh)
	_rebuild_slots()
	refresh()
	InventorySlotUI.active_loot_owner = current_station
	open_window()


func close_window() -> void:
	if InventorySlotUI.active_loot_owner == current_station:
		InventorySlotUI.active_loot_owner = null
	super.close_window()


func _rebuild_slots() -> void:
	for s in _slots_ui:
		s.queue_free()
	_slots_ui.clear()
	if current_station == null:
		return
	for i in range(current_station.get_loot_slot_count()):
		var slot_ui := InventorySlotUI.new()
		slot_ui.container_id = "loot"
		slot_ui.slot_index = i
		slot_ui.inventory = _player_inventory
		slot_ui.loot_owner = current_station
		slot_ui.slot_hovered.connect(func(sd: Dictionary, is_l: bool): slot_hovered.emit(sd, is_l))
		slot_ui.slot_unhovered.connect(func(): slot_unhovered.emit())
		slot_ui.slot_right_clicked.connect(func(ctx: Dictionary, pos: Vector2): slot_context_requested.emit(ctx, pos))
		slot_ui.slot_double_clicked.connect(_on_slot_double_clicked)
		_out_grid.add_child(slot_ui)
		_slots_ui.append(slot_ui)


func refresh() -> void:
	if current_station == null or not is_instance_valid(current_station):
		close_window()
		return
	for s in _slots_ui:
		s.refresh()

	var busy: bool = current_station.active_recipe_id != ""
	_progress_bar.value = current_station.get_progress_ratio()
	_status_label.text = "Синтез: %d%%" % roundi(current_station.get_progress_ratio() * 100.0) if busy \
		else ("Готово к выдаче" if current_station.has_ready_output() else "Станок свободен")
	for i in range(_recipe_buttons.size()):
		_recipe_buttons[i].disabled = busy


func _on_recipe_pressed(recipe_id: String) -> void:
	if Net.is_client():
		if current_station != null:
			Net.request_base_chest_transaction({"type": "station_ration", "station_key": current_station.network_station_key,
				"recipe_id": recipe_id, "revision": Net.base_chest_revision})
			_status_label.text = "Запрос отправлен хосту."
		return
	if current_station == null:
		return
	if current_station.start_recipe(recipe_id, _player_inventory, _chest):
		_status_label.text = "Синтез запущен"
	else:
		_status_label.text = "Не хватает ресурсов или станок занят"
	refresh()


func _on_take_all() -> void:
	if Net.is_client():
		Net.withdraw_station_range(current_station, 0, BaseStationsImpl.RationFabricatorStation.OUT_SLOTS, _player_inventory)
		return
	if current_station == null or _player_inventory == null:
		return
	var moved: int = current_station.take_all_output(_player_inventory)
	_status_label.text = "Забрано единиц: %d" % moved if moved > 0 else "Лоток пуст или рюкзак полон"
	refresh()


func _on_slot_double_clicked(idx: int) -> void:
	if Net.is_client():
		Net.withdraw_station_slot(current_station, idx, _player_inventory)
		return
	if current_station == null or _player_inventory == null:
		return
	var sd: Dictionary = current_station.get_loot_slot(idx)
	var item: ItemData = sd.get("item") as ItemData
	if item == null:
		return
	var cnt: int = int(sd.get("count", 1))
	var rem: int = _player_inventory.add_item(item, cnt, (sd.get("meta", {}) as Dictionary).duplicate(true))
	if rem <= 0:
		current_station.set_loot_slot(idx, _player_inventory._empty_slot())
	elif rem < cnt:
		sd["count"] = rem
		current_station.set_loot_slot(idx, sd)
