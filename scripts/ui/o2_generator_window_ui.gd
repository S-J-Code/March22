class_name O2GeneratorWindowUI extends DraggableWindow
# Окно кислородного генератора: резервуар-фильтр, быстрая заправка надетого
# баллона и два слота под запасные баллоны (заряжаются в фоне).

var current_station: BaseStationsImpl.OxygenGeneratorStation = null
var _player: Node = null
var _player_inventory: InventoryComponent = null
var _chest: BaseStationsImpl.BaseChest = null
var _reservoir_bar: ProgressBar
var _reservoir_label: Label
var _slot_row: HBoxContainer
var _status_label: Label
var _slots_ui: Array[InventorySlotUI] = []

signal slot_hovered(slot_data: Dictionary, is_loot: bool)
signal slot_unhovered()
signal slot_context_requested(context: Dictionary, screen_pos: Vector2)


func _init() -> void:
	window_id = "o2_generator_window"
	window_title = "Генератор O2"
	super._init()
	visible = false
	custom_minimum_size = Vector2(300, 0)

	var res_lbl := Label.new()
	res_lbl.text = "Резерв фильтра:"
	res_lbl.add_theme_font_size_override("font_size", 12)
	content_box.add_child(res_lbl)

	_reservoir_bar = ProgressBar.new()
	_reservoir_bar.min_value = 0.0
	_reservoir_bar.max_value = BaseStationsImpl.OxygenGeneratorStation.MAX_RESERVOIR
	_reservoir_bar.value = BaseStationsImpl.OxygenGeneratorStation.MAX_RESERVOIR
	_reservoir_bar.show_percentage = false
	_reservoir_bar.custom_minimum_size = Vector2(0, 14)
	content_box.add_child(_reservoir_bar)

	_reservoir_label = Label.new()
	_reservoir_label.text = "300 / 300 ед."
	_reservoir_label.add_theme_font_size_override("font_size", 11)
	_reservoir_label.modulate = Color(0.70, 0.90, 0.98)
	content_box.add_child(_reservoir_label)

	var quick_btn := Button.new()
	quick_btn.text = "Заправить баллон костюма"
	quick_btn.focus_mode = Control.FOCUS_NONE
	quick_btn.pressed.connect(_on_quick_refill)
	content_box.add_child(quick_btn)

	var filter_btn := Button.new()
	filter_btn.text = "Пополнить фильтр (Вязник ×1)"
	filter_btn.focus_mode = Control.FOCUS_NONE
	filter_btn.pressed.connect(_on_reload_filter)
	content_box.add_child(filter_btn)

	var slots_lbl := Label.new()
	slots_lbl.text = "Запасные баллоны (заправляются сами):"
	slots_lbl.add_theme_font_size_override("font_size", 12)
	content_box.add_child(slots_lbl)

	_slot_row = HBoxContainer.new()
	_slot_row.add_theme_constant_override("separation", 6)
	content_box.add_child(_slot_row)

	_status_label = Label.new()
	_status_label.text = "Положите пустой баллон O2"
	_status_label.add_theme_font_size_override("font_size", 11)
	_status_label.modulate = Color(0.70, 0.90, 0.98)
	_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status_label.custom_minimum_size = Vector2(280, 0)
	content_box.add_child(_status_label)


func bind_context(player: Node, inv: InventoryComponent, chest: BaseStationsImpl.BaseChest) -> void:
	_player = player
	_player_inventory = inv
	_chest = chest


func open_for_station(station: BaseStationsImpl.OxygenGeneratorStation) -> void:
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
		_slot_row.add_child(slot_ui)
		_slots_ui.append(slot_ui)


func refresh() -> void:
	if current_station == null or not is_instance_valid(current_station):
		close_window()
		return
	for s in _slots_ui:
		s.refresh()
	_reservoir_bar.max_value = BaseStationsImpl.OxygenGeneratorStation.MAX_RESERVOIR
	_reservoir_bar.value = current_station.reservoir_o2
	_reservoir_label.text = "%d / %d ед." % [
		roundi(current_station.reservoir_o2),
		int(BaseStationsImpl.OxygenGeneratorStation.MAX_RESERVOIR),
	]
	_reservoir_label.modulate = Color(1.0, 0.62, 0.28) if current_station.reservoir_o2 <= 1.0 else Color(0.70, 0.90, 0.98)


func _on_quick_refill() -> void:
	if Net.is_client():
		if current_station == null or _player_inventory == null:
			return
		var tank: Dictionary = _player_inventory.get_slot("o2_tank", 0)
		var item: ItemData = tank.get("item") as ItemData
		var fill: Vector2 = _player_inventory.get_o2_fill()
		var amount: float = minf(fill.y - fill.x, current_station.reservoir_o2)
		if item == null or amount <= 0.5:
			_status_label.text = "Заправка недоступна."
			return
		var request_id: int = Net.request_base_chest_transaction({
			"type": "station_refill", "station_key": current_station.network_station_key, "revision": Net.base_chest_revision,
			"source_container": "o2_tank", "source_index": 0, "item_id": item.id, "count": 1, "meta": tank.get("meta", {}),
			"refill_amount": amount,
		})
		_status_label.text = "Запрос отправлен хосту." if request_id > 0 else "Не удалось отправить запрос."
		return
	if current_station == null:
		return
	if _player == null:
		_status_label.text = "Нет игрока"
		return
	_status_label.text = current_station.quick_refill_equipped(_player)
	refresh()


func _on_reload_filter() -> void:
	if Net.is_client():
		if current_station != null:
			var request_id: int = Net.request_base_chest_transaction({
				"type": "station_filter", "station_key": current_station.network_station_key,
				"revision": Net.base_chest_revision,
			})
			_status_label.text = "Запрос отправлен хосту." if request_id > 0 else "Не удалось отправить запрос."
		return
	if current_station == null:
		return
	if current_station.reservoir_o2 >= BaseStationsImpl.OxygenGeneratorStation.MAX_RESERVOIR - 1.0:
		_status_label.text = "Фильтр уже полон"
		return
	if current_station.reload_filter(_player_inventory, _chest):
		_status_label.text = "Фильтр заряжен: +%d O2" % int(BaseStationsImpl.OxygenGeneratorStation.FILTER_RELOAD_AMOUNT)
	else:
		_status_label.text = "Нужен Вязник ×1 в рюкзаке или сундуке"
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
