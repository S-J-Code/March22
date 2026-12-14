class_name OreSorterWindowUI extends DraggableWindow

var current_sorter: BaseStationsImpl.OreSorterStation = null
var _player_inventory: InventoryComponent = null
var _input_row: HBoxContainer
var _output_grid: GridContainer
var _toggle_btn: Button
var _status_label: Label
var _slots_ui: Array[InventorySlotUI] = []

signal slot_hovered(slot_data: Dictionary, is_loot: bool)
signal slot_unhovered()
signal slot_context_requested(context: Dictionary, screen_pos: Vector2)


func _init() -> void:
	window_id = "ore_sorter_window"
	window_title = "Рудный сортировщик"
	super._init()
	visible = false
	custom_minimum_size = Vector2(270, 0)

	var in_lbl := Label.new()
	in_lbl.text = "Канистры руды (перетащите сюда):"
	in_lbl.add_theme_font_size_override("font_size", 12)
	content_box.add_child(in_lbl)

	_input_row = HBoxContainer.new()
	_input_row.add_theme_constant_override("separation", 8)
	content_box.add_child(_input_row)

	_toggle_btn = Button.new()
	_toggle_btn.text = "Пуск"
	_toggle_btn.focus_mode = Control.FOCUS_NONE
	_toggle_btn.pressed.connect(func():
		if current_sorter:
			if Net.is_client():
				Net.request_base_station_action(current_sorter.network_station_key, "sorter_stop" if current_sorter.is_running else "sorter_start")
			else:
				current_sorter.toggle_running()
	)
	content_box.add_child(_toggle_btn)

	_status_label = Label.new()
	_status_label.text = "Статус: остановлен"
	_status_label.add_theme_font_size_override("font_size", 11)
	_status_label.modulate = Color(0.75, 0.85, 0.9)
	content_box.add_child(_status_label)

	var out_lbl := Label.new()
	out_lbl.text = "Отсортированная руда:"
	out_lbl.add_theme_font_size_override("font_size", 12)
	content_box.add_child(out_lbl)

	_output_grid = GridContainer.new()
	_output_grid.columns = 4
	_output_grid.add_theme_constant_override("h_separation", 6)
	_output_grid.add_theme_constant_override("v_separation", 6)
	content_box.add_child(_output_grid)

	var take_btn := Button.new()
	take_btn.text = "Забрать всю руду"
	take_btn.focus_mode = Control.FOCUS_NONE
	take_btn.pressed.connect(_on_take_all_ores)
	content_box.add_child(take_btn)


func bind_player_inventory(inv: InventoryComponent) -> void:
	_player_inventory = inv


func open_for_sorter(sorter: BaseStationsImpl.OreSorterStation) -> void:
	if current_sorter:
		if current_sorter.loot_changed.is_connected(refresh):
			current_sorter.loot_changed.disconnect(refresh)
		if current_sorter.state_changed.is_connected(refresh):
			current_sorter.state_changed.disconnect(refresh)
	current_sorter = sorter
	if current_sorter == null:
		close_window()
		return
	current_sorter.loot_changed.connect(refresh)
	current_sorter.state_changed.connect(refresh)
	_rebuild_slots()
	refresh()
	InventorySlotUI.active_loot_owner = current_sorter
	open_window()


func close_window() -> void:
	if InventorySlotUI.active_loot_owner == current_sorter:
		InventorySlotUI.active_loot_owner = null
	super.close_window()


func _rebuild_slots() -> void:
	for s in _slots_ui:
		s.queue_free()
	_slots_ui.clear()
	if current_sorter == null:
		return

	for i in range(current_sorter.get_loot_slot_count()):
		var slot_ui := InventorySlotUI.new()
		slot_ui.container_id = "loot"
		slot_ui.slot_index = i
		slot_ui.inventory = _player_inventory
		slot_ui.loot_owner = current_sorter
		slot_ui.slot_hovered.connect(func(sd: Dictionary, is_l: bool): slot_hovered.emit(sd, is_l))
		slot_ui.slot_unhovered.connect(func(): slot_unhovered.emit())
		slot_ui.slot_right_clicked.connect(func(ctx: Dictionary, pos: Vector2): slot_context_requested.emit(ctx, pos))
		slot_ui.slot_double_clicked.connect(_on_slot_double_clicked)
		if i < BaseStationsImpl.OreSorterStation.INPUT_SLOTS:
			_input_row.add_child(slot_ui)
		else:
			_output_grid.add_child(slot_ui)
		_slots_ui.append(slot_ui)


func refresh() -> void:
	if current_sorter == null or not is_instance_valid(current_sorter):
		close_window()
		return
	for s in _slots_ui:
		s.refresh()
	_toggle_btn.text = "Стоп" if current_sorter.is_running else "Пуск"
	_status_label.text = "Статус: переработка..." if current_sorter.is_running else "Статус: остановлен"


func _on_slot_double_clicked(idx: int) -> void:
	if Net.is_client():
		Net.withdraw_station_slot(current_sorter, idx, _player_inventory)
		return
	if current_sorter == null or _player_inventory == null:
		return
	var sd: Dictionary = current_sorter.get_loot_slot(idx)
	var item: ItemData = sd.get("item") as ItemData
	if item == null:
		return
	var cnt: int = int(sd.get("count", 1))
	var rem: int = _player_inventory.add_item(item, cnt, (sd.get("meta", {}) as Dictionary).duplicate(true))
	if rem <= 0:
		current_sorter.set_loot_slot(idx, _player_inventory._empty_slot())
	elif rem < cnt:
		sd["count"] = rem
		current_sorter.set_loot_slot(idx, sd)


func _on_take_all_ores() -> void:
	if Net.is_client():
		Net.withdraw_station_range(current_sorter, BaseStationsImpl.OreSorterStation.INPUT_SLOTS, BaseStationsImpl.OreSorterStation.TOTAL_SLOTS, _player_inventory)
		return
	if current_sorter == null:
		return
	for i in range(BaseStationsImpl.OreSorterStation.INPUT_SLOTS, BaseStationsImpl.OreSorterStation.TOTAL_SLOTS):
		_on_slot_double_clicked(i)
