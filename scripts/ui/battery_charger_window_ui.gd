class_name BatteryChargerWindowUI extends DraggableWindow

var current_charger: BaseStationsImpl.BatteryChargerStation = null
var _player_inventory: InventoryComponent = null
var _bat_row: HBoxContainer
var _fuel_row: HBoxContainer
var _info_label: Label
var _slots_ui: Array[InventorySlotUI] = []

signal slot_hovered(slot_data: Dictionary, is_loot: bool)
signal slot_unhovered()
signal slot_context_requested(context: Dictionary, screen_pos: Vector2)


func _init() -> void:
	window_id = "battery_charger_window"
	window_title = "Зарядник аккумуляторов"
	super._init()
	visible = false
	custom_minimum_size = Vector2(270, 0)

	var bat_lbl := Label.new()
	bat_lbl.text = "Аккумуляторы / Лазер:"
	bat_lbl.add_theme_font_size_override("font_size", 12)
	content_box.add_child(bat_lbl)

	_bat_row = HBoxContainer.new()
	_bat_row.add_theme_constant_override("separation", 6)
	content_box.add_child(_bat_row)

	var fuel_lbl := Label.new()
	fuel_lbl.text = "Топливо — Люмит (1 шт. = +25%):"
	fuel_lbl.add_theme_font_size_override("font_size", 12)
	content_box.add_child(fuel_lbl)

	_fuel_row = HBoxContainer.new()
	_fuel_row.add_theme_constant_override("separation", 6)
	content_box.add_child(_fuel_row)

	var charge_btn := Button.new()
	charge_btn.text = "Зарядить"
	charge_btn.focus_mode = Control.FOCUS_NONE
	charge_btn.pressed.connect(func():
		if current_charger:
			_play_battery_click()
			_info_label.text = current_charger.charge_all_batteries()
	)
	content_box.add_child(charge_btn)

	_info_label = Label.new()
	_info_label.text = "Положите батареи и Люмит"
	_info_label.add_theme_font_size_override("font_size", 11)
	_info_label.modulate = Color(0.85, 0.90, 0.72)
	content_box.add_child(_info_label)


# Технический «чик-чик-щёлк» станции: зарядка/заправка/обслуживание
func _play_battery_click() -> void:
	if SoundManager.instance != null:
		SoundManager.instance.play_2d("battery_click_sequence", -3.0, 0.04, 150)


func bind_player_inventory(inv: InventoryComponent) -> void:
	_player_inventory = inv


func open_for_charger(charger: BaseStationsImpl.BatteryChargerStation) -> void:
	if current_charger and current_charger.loot_changed.is_connected(refresh):
		current_charger.loot_changed.disconnect(refresh)
	current_charger = charger
	if current_charger == null:
		close_window()
		return
	current_charger.loot_changed.connect(refresh)
	_rebuild_slots()
	refresh()
	InventorySlotUI.active_loot_owner = current_charger
	open_window()


func close_window() -> void:
	if InventorySlotUI.active_loot_owner == current_charger:
		InventorySlotUI.active_loot_owner = null
	super.close_window()


func _rebuild_slots() -> void:
	for s in _slots_ui:
		s.queue_free()
	_slots_ui.clear()
	if current_charger == null:
		return

	for i in range(current_charger.get_loot_slot_count()):
		var slot_ui := InventorySlotUI.new()
		slot_ui.container_id = "loot"
		slot_ui.slot_index = i
		slot_ui.inventory = _player_inventory
		slot_ui.loot_owner = current_charger
		slot_ui.slot_hovered.connect(func(sd: Dictionary, is_l: bool): slot_hovered.emit(sd, is_l))
		slot_ui.slot_unhovered.connect(func(): slot_unhovered.emit())
		slot_ui.slot_right_clicked.connect(func(ctx: Dictionary, pos: Vector2): slot_context_requested.emit(ctx, pos))
		slot_ui.slot_double_clicked.connect(_on_slot_double_clicked)
		if i < BaseStationsImpl.BatteryChargerStation.BATTERY_SLOTS:
			_bat_row.add_child(slot_ui)
		else:
			_fuel_row.add_child(slot_ui)
		_slots_ui.append(slot_ui)


func refresh() -> void:
	if current_charger == null or not is_instance_valid(current_charger):
		close_window()
		return
	for s in _slots_ui:
		s.refresh()


func _on_slot_double_clicked(idx: int) -> void:
	if current_charger == null or _player_inventory == null:
		return
	var sd: Dictionary = current_charger.get_loot_slot(idx)
	var item: ItemData = sd.get("item") as ItemData
	if item == null:
		return
	var cnt: int = int(sd.get("count", 1))
	var rem: int = _player_inventory.add_item(item, cnt, (sd.get("meta", {}) as Dictionary).duplicate(true))
	if rem <= 0:
		current_charger.set_loot_slot(idx, _player_inventory._empty_slot())
	elif rem < cnt:
		sd["count"] = rem
		current_charger.set_loot_slot(idx, sd)
