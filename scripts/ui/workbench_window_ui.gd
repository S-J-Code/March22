class_name WorkbenchWindowUI extends DraggableWindow
# Универсальный Верстак: 6 вкладок (Процессы / Крафт / Еда и вода / Заправка и зарядка /
# Ремонт / Улучшения). Вкладки строятся ОДИН раз в _init(); сигнал станции
# state_changed обновляет только прогресс-бары, подписи и слоты — карточки
# крафта/ремонта/улучшений на каждом тике не пересоздаются.


static func _db() -> Variant:
	var loop := Engine.get_main_loop()
	if loop is SceneTree and (loop as SceneTree).root != null:
		return (loop as SceneTree).root.get_node_or_null("GameDB")
	return null

const UPGRADE_TAB: String = "Улучшения"
const REPAIR_TAB: String = "Ремонт"
const CRAFT_TAB: String = "Крафт"
const FOOD_TAB: String = "Еда и вода"
const O2_TAB: String = "Заправка и зарядка"
const PROC_TAB: String = "Процессы"
const FOOD_CATEGORY: String = "Еда и вода"

signal slot_hovered(slot_data: Dictionary, is_loot: bool)
signal slot_unhovered()
signal slot_context_requested(context: Dictionary, screen_pos: Vector2)

var _inv: InventoryComponent
var _survival: SuitSurvivalComponent
var _chest: BaseStationsImpl.BaseChest
var _progression: ProgressionManager
var _station: BaseStationsImpl.WorkbenchStation

var _tabs: TabContainer
var _status_lbl: Label
var _filter_row: HBoxContainer
var _filter_buttons: Dictionary = {}
var _filter: String = "Все"

var _craft_list: VBoxContainer
var _food_list: VBoxContainer
var _repair_list: VBoxContainer
var _upgrade_list: VBoxContainer

# Вкладка «Процессы»: только индикация (слоты живут на вкладке «Заправка и зарядка»).
var _proc_o2_rows: Array[HBoxContainer] = []
var _proc_o2_bars: Array[ProgressBar] = []
var _proc_o2_lbls: Array[Label] = []
var _proc_bat_rows: Array[HBoxContainer] = []
var _proc_bat_bars: Array[ProgressBar] = []
var _proc_bat_lbls: Array[Label] = []
var _proc_dew_bar: ProgressBar
var _proc_dew_lbl: Label
var _proc_empty_lbl: Label
var _out_slot_uis: Array[InventorySlotUI] = []

# Вкладка «Заправка и зарядка»: блок O2 + блок аккумуляторов.
var _o2_slot_uis: Array[InventorySlotUI] = []
var _o2_state_lbls: Array[Label] = []
var _boost_slot_ui: InventorySlotUI
var _bat_slot_uis: Array[InventorySlotUI] = []
var _bat_state_lbls: Array[Label] = []
var _bat_boost_slot_ui: InventorySlotUI
var _bat_speed_lbl: Label
var _repair_slot_ui: InventorySlotUI
var _repair_cell_name_lbl: Label
var _repair_cell_bar: ProgressBar
var _repair_cell_sub_lbl: Label
var _repair_cell_btn: Button
var _o2_speed_lbl: Label
var _dew_queue_lbl: Label
var _dew_start_btn: Button


func _init() -> void:
	window_id = "workbench_window"
	window_title = "Верстак и Био-лаборатория"
	super._init()
	visible = false
	UITheme.apply_to(self)
	custom_minimum_size = Vector2(760, 540)

	_tabs = TabContainer.new()
	_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_tabs.custom_minimum_size = Vector2(740, 400)
	var tab_sel := UITheme.make_box(UITheme.COL_BG_CARD, UITheme.COL_BORDER, 1, 5, 16, 9)
	tab_sel.border_width_top = 3
	tab_sel.border_color = UITheme.COL_ACCENT
	tab_sel.border_width_bottom = 0
	var tab_unsel := UITheme.make_box(Color(0.065, 0.075, 0.10, 0.95), Color(0.20, 0.24, 0.30, 0.7), 1, 4, 14, 8)
	var tab_hov := UITheme.make_box(Color(0.11, 0.13, 0.18, 0.98), UITheme.COL_BORDER, 1, 4, 14, 8)
	var tab_panel := UITheme.make_box(Color(0.075, 0.085, 0.115, 0.96), UITheme.COL_BORDER, 1, 6, 14, 12)
	_tabs.add_theme_stylebox_override("tab_selected", tab_sel)
	_tabs.add_theme_stylebox_override("tab_unselected", tab_unsel)
	_tabs.add_theme_stylebox_override("tab_hovered", tab_hov)
	_tabs.add_theme_stylebox_override("panel", tab_panel)
	_tabs.add_theme_font_size_override("font_size", 15)
	_tabs.add_theme_color_override("font_selected_color", Color.WHITE)
	_tabs.add_theme_color_override("font_unselected_color", UITheme.COL_TEXT_MUTED)
	_tabs.add_theme_color_override("font_hovered_color", UITheme.COL_TEXT)
	content_box.add_child(_tabs)

	_build_processes_tab()
	_build_craft_tab()
	_build_food_tab()
	_build_o2_tab()
	_build_repair_tab()
	_build_upgrade_tab()

	_tabs.tab_changed.connect(func(_idx: int) -> void: refresh())

	_status_lbl = Label.new()
	_status_lbl.text = "Ресурсы берутся из рюкзака и сундука базы."
	_status_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status_lbl.add_theme_font_size_override("font_size", 11)
	_status_lbl.modulate = Color(0.75, 0.85, 0.78)
	content_box.add_child(_status_lbl)


# ── Каркас вкладок ───────────────────────────────────────────

func _make_tab_vbox(node_name: String, title: String) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.name = node_name
	box.add_theme_constant_override("separation", 6)
	_tabs.add_child(box)
	_tabs.set_tab_title(box.get_index(), title)
	return box


func _add_list_scroll(parent: VBoxContainer, min_h: int) -> VBoxContainer:
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.custom_minimum_size = Vector2(0, 340)
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	parent.add_child(scroll)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 8)
	scroll.add_child(box)
	return box


func _make_slot_ui(idx: int) -> InventorySlotUI:
	var slot_ui := InventorySlotUI.new()
	slot_ui.container_id = "loot"
	slot_ui.slot_index = idx
	slot_ui.inventory = _inv
	slot_ui.loot_owner = _station
	slot_ui.slot_hovered.connect(func(sd: Dictionary, is_l: bool) -> void: slot_hovered.emit(sd, is_l))
	slot_ui.slot_unhovered.connect(func() -> void: slot_unhovered.emit())
	slot_ui.slot_right_clicked.connect(func(ctx: Dictionary, pos: Vector2) -> void: slot_context_requested.emit(ctx, pos))
	slot_ui.slot_double_clicked.connect(_on_out_slot_double_clicked)
	return slot_ui


func _make_hint(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_font_size_override("font_size", 11)
	l.modulate = Color(0.72, 0.82, 0.76)
	return l


# Строка процесса на вкладке «Процессы»: прогресс-бар + подпись.
func _add_process_row(parent: VBoxContainer, rows: Array[HBoxContainer],
		bars: Array[ProgressBar], lbls: Array[Label]) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	parent.add_child(row)

	var bar := ProgressBar.new()
	bar.custom_minimum_size = Vector2(0, 18)
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar.max_value = 100.0
	bar.show_percentage = false
	row.add_child(bar)

	var lbl := Label.new()
	lbl.custom_minimum_size = Vector2(250, 0)
	lbl.add_theme_font_size_override("font_size", 11)
	row.add_child(lbl)

	rows.append(row)
	bars.append(bar)
	lbls.append(lbl)


func _build_processes_tab() -> void:
	var box := _make_tab_vbox("ProcTab", PROC_TAB)

	var proc_card := PanelContainer.new()
	proc_card.add_theme_stylebox_override("panel", UITheme.make_box(UITheme.COL_BG_CARD, UITheme.COL_BORDER, 1, 6, 12, 10))
	box.add_child(proc_card)
	var proc_box := VBoxContainer.new()
	proc_box.add_theme_constant_override("separation", 8)
	proc_card.add_child(proc_box)

	for i in range(BaseStationsImpl.WorkbenchStation.O2_SLOTS):
		_add_process_row(proc_box, _proc_o2_rows, _proc_o2_bars, _proc_o2_lbls)
	for i in range(BaseStationsImpl.WorkbenchStation.BAT_SLOTS):
		_add_process_row(proc_box, _proc_bat_rows, _proc_bat_bars, _proc_bat_lbls)

	_proc_dew_bar = ProgressBar.new()
	_proc_dew_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_proc_dew_bar.custom_minimum_size = Vector2(0, 18)
	_proc_dew_bar.max_value = 100.0
	_proc_dew_bar.show_percentage = false
	proc_box.add_child(_proc_dew_bar)

	_proc_dew_lbl = Label.new()
	_proc_dew_lbl.add_theme_font_size_override("font_size", 11)
	proc_box.add_child(_proc_dew_lbl)

	_proc_empty_lbl = Label.new()
	_proc_empty_lbl.text = "Нет активных процессов."
	_proc_empty_lbl.modulate = Color(0.6, 0.65, 0.7)
	proc_box.add_child(_proc_empty_lbl)

	box.add_child(_make_hint("Готовые предметы (двойной клик — забрать в рюкзак):"))
	var out_card := PanelContainer.new()
	out_card.add_theme_stylebox_override("panel", UITheme.make_box(UITheme.COL_BG_CARD, UITheme.COL_BORDER, 1, 6, 12, 10))
	box.add_child(out_card)
	var out_row := HBoxContainer.new()
	out_row.add_theme_constant_override("separation", 6)
	out_card.add_child(out_row)
	for i in range(BaseStationsImpl.WorkbenchStation.OUT_SLOTS):
		var idx: int = BaseStationsImpl.WorkbenchStation.OUT_START_IDX + i
		var slot_ui := _make_slot_ui(idx)
		out_row.add_child(slot_ui)
		_out_slot_uis.append(slot_ui)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	out_row.add_child(spacer)

	var take_all_btn := Button.new()
	take_all_btn.text = "Забрать всё"
	take_all_btn.custom_minimum_size = Vector2(140, 44)
	take_all_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	take_all_btn.focus_mode = Control.FOCUS_NONE
	take_all_btn.pressed.connect(_on_take_all_output_pressed)
	out_row.add_child(take_all_btn)


func _build_craft_tab() -> void:
	var box := _make_tab_vbox("CraftTab", CRAFT_TAB)

	var filter_lbl := Label.new()
	filter_lbl.text = "Категория:"
	filter_lbl.add_theme_font_size_override("font_size", 12)
	box.add_child(filter_lbl)

	_filter_row = HBoxContainer.new()
	_filter_row.add_theme_constant_override("separation", 4)
	box.add_child(_filter_row)
	for cat in CraftRecipes.get_categories():
		var b := Button.new()
		b.text = cat
		b.focus_mode = Control.FOCUS_NONE
		b.toggle_mode = true
		b.button_pressed = (cat == _filter)
		b.pressed.connect(_on_filter_pressed.bind(cat))
		_filter_row.add_child(b)
		_filter_buttons[cat] = b

	_craft_list = _add_list_scroll(box, 240)


func _build_food_tab() -> void:
	var box := _make_tab_vbox("FoodTab", FOOD_TAB)

	var dew_card := PanelContainer.new()
	dew_card.add_theme_stylebox_override("panel", UITheme.make_box(UITheme.COL_BG_CARD, Color(0.25, 0.65, 0.90, 0.8), 1, 6, 12, 10))
	box.add_child(dew_card)
	var dew_row := HBoxContainer.new()
	dew_row.add_theme_constant_override("separation", 10)
	dew_card.add_child(dew_row)
	var dew_info := VBoxContainer.new()
	dew_info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dew_row.add_child(dew_info)

	var dew_title := Label.new()
	dew_title.text = "Конденсатор росы (Фляга воды ×1)"
	dew_title.add_theme_font_size_override("font_size", 14)
	dew_info.add_child(dew_title)

	var dew_desc := Label.new()
	dew_desc.text = "Медленно собирает влагу без затрат ресурсов. Время: 50 с на флягу; прогресс отображается во вкладке «Процессы»."
	dew_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	dew_desc.add_theme_font_size_override("font_size", 12)
	dew_desc.modulate = UITheme.COL_TEXT_MUTED
	dew_info.add_child(dew_desc)

	_dew_queue_lbl = Label.new()
	_dew_queue_lbl.text = "В очереди: 0 / 3"
	_dew_queue_lbl.add_theme_font_size_override("font_size", 12)
	dew_info.add_child(_dew_queue_lbl)

	_dew_start_btn = Button.new()
	_dew_start_btn.text = "Запустить сбор росы"
	_dew_start_btn.custom_minimum_size = Vector2(190, 38)
	_dew_start_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_dew_start_btn.focus_mode = Control.FOCUS_NONE
	_dew_start_btn.pressed.connect(_on_start_dew_pressed)
	dew_row.add_child(_dew_start_btn)

	box.add_child(HSeparator.new())
	_food_list = _add_list_scroll(box, 340)


func _build_o2_tab() -> void:
	var box := _make_tab_vbox("O2Tab", O2_TAB)

	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(scroll)

	var cols := HBoxContainer.new()
	cols.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cols.add_theme_constant_override("separation", 10)
	scroll.add_child(cols)

	cols.add_child(_build_o2_refill_card())

	var sep := VSeparator.new()
	sep.size_flags_vertical = Control.SIZE_EXPAND_FILL
	cols.add_child(sep)

	cols.add_child(_build_battery_charge_card())


func _make_process_card(title_text: String) -> Dictionary:
	var card := PanelContainer.new()
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	card.add_theme_stylebox_override("panel", UITheme.make_box(UITheme.COL_BG_CARD, UITheme.COL_BORDER, 1, 6, 12, 10))

	var vb := VBoxContainer.new()
	vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vb.add_theme_constant_override("separation", 6)
	card.add_child(vb)

	var title := Label.new()
	title.text = title_text
	title.add_theme_font_size_override("font_size", 14)
	vb.add_child(title)

	return {"card": card, "vb": vb}


func _build_o2_refill_card() -> PanelContainer:
	var c: Dictionary = _make_process_card("Заправка O₂")
	var vb: VBoxContainer = c["vb"]
	vb.add_child(_make_hint("Перетащите баллоны O2 из рюкзака в слоты ниже — верстак заправит их сам."))

	var tanks_row := HBoxContainer.new()
	tanks_row.add_theme_constant_override("separation", 10)
	vb.add_child(tanks_row)

	for i in range(BaseStationsImpl.WorkbenchStation.O2_SLOTS):
		var col := VBoxContainer.new()
		col.add_theme_constant_override("separation", 2)
		tanks_row.add_child(col)

		var slot_ui := _make_slot_ui(i)
		col.add_child(slot_ui)
		_o2_slot_uis.append(slot_ui)

		var lbl := Label.new()
		lbl.text = "Баллон #%d" % (i + 1)
		lbl.add_theme_font_size_override("font_size", 11)
		lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		col.add_child(lbl)
		_o2_state_lbls.append(lbl)

	vb.add_child(HSeparator.new())
	vb.add_child(_make_hint("Руда-ускоритель (Корит / Вязник): 1 шт. = +100 O2 ускоренной заправки."))

	var boost_row := HBoxContainer.new()
	boost_row.add_theme_constant_override("separation", 10)
	vb.add_child(boost_row)
	_boost_slot_ui = _make_slot_ui(BaseStationsImpl.WorkbenchStation.BOOST_SLOT_IDX)
	boost_row.add_child(_boost_slot_ui)

	var boost_hint := _make_hint("Ускоряет заправку с 4 до 18 ед/с.")
	boost_hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	boost_row.add_child(boost_hint)

	_o2_speed_lbl = Label.new()
	_o2_speed_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_o2_speed_lbl.add_theme_font_size_override("font_size", 11)
	_o2_speed_lbl.modulate = Color(0.75, 0.90, 0.80)
	vb.add_child(_o2_speed_lbl)

	return c["card"]


func _build_battery_charge_card() -> PanelContainer:
	var c: Dictionary = _make_process_card("Зарядка аккумуляторов")
	var vb: VBoxContainer = c["vb"]
	vb.add_child(_make_hint("Перетащите аккумуляторы из инвентаря — верстак зарядит их сам."))

	var bats_row := HBoxContainer.new()
	bats_row.add_theme_constant_override("separation", 10)
	vb.add_child(bats_row)

	for i in range(BaseStationsImpl.WorkbenchStation.BAT_SLOTS):
		var col := VBoxContainer.new()
		col.add_theme_constant_override("separation", 2)
		bats_row.add_child(col)

		var slot_ui := _make_slot_ui(BaseStationsImpl.WorkbenchStation.BAT_SLOTS_START + i)
		col.add_child(slot_ui)
		_bat_slot_uis.append(slot_ui)

		var lbl := Label.new()
		lbl.text = "Аккум #%d" % (i + 1)
		lbl.add_theme_font_size_override("font_size", 11)
		lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		col.add_child(lbl)
		_bat_state_lbls.append(lbl)

	vb.add_child(HSeparator.new())
	vb.add_child(_make_hint("Руда-ускоритель (Люмит): 1 шт. = +100 заряда ускоренной зарядки."))

	var boost_row := HBoxContainer.new()
	boost_row.add_theme_constant_override("separation", 10)
	vb.add_child(boost_row)

	var boost_col := VBoxContainer.new()
	boost_col.add_theme_constant_override("separation", 2)
	boost_row.add_child(boost_col)
	_bat_boost_slot_ui = _make_slot_ui(BaseStationsImpl.WorkbenchStation.BAT_BOOST_IDX)
	boost_col.add_child(_bat_boost_slot_ui)

	var boost_lbl := Label.new()
	boost_lbl.text = "Люмит"
	boost_lbl.add_theme_font_size_override("font_size", 11)
	boost_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	boost_col.add_child(boost_lbl)

	var boost_hint := _make_hint("Ускоряет зарядку с 1.5 до 18 ед/с.")
	boost_hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	boost_row.add_child(boost_hint)

	_bat_speed_lbl = Label.new()
	_bat_speed_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_bat_speed_lbl.add_theme_font_size_override("font_size", 11)
	_bat_speed_lbl.modulate = Color(0.75, 0.90, 0.80)
	vb.add_child(_bat_speed_lbl)

	return c["card"]


func _build_repair_tab() -> void:
	var box := _make_tab_vbox("RepairTab", REPAIR_TAB)
	_repair_list = _add_list_scroll(box, 270)


func _build_upgrade_tab() -> void:
	var box := _make_tab_vbox("UpgradeTab", UPGRADE_TAB)
	_upgrade_list = _add_list_scroll(box, 270)


# ── Открытие / привязка станции ──────────────────────────────

func open_workbench(inv: InventoryComponent, surv: SuitSurvivalComponent, chest: BaseStationsImpl.BaseChest,
		prog: ProgressionManager = null, station: BaseStationsImpl.WorkbenchStation = null) -> void:
	_inv = inv
	_survival = surv
	_chest = chest
	_progression = prog
	_bind_station(station)
	refresh()
	open_window()


func _bind_station(st: BaseStationsImpl.WorkbenchStation) -> void:
	if _station != null and is_instance_valid(_station) and _station.state_changed.is_connected(_refresh_processes_only):
		_station.state_changed.disconnect(_refresh_processes_only)
	_station = st
	if _station != null:
		_station.state_changed.connect(_refresh_processes_only)
		InventorySlotUI.active_loot_owner = _station
	_rebind_slots()


func _rebind_slots() -> void:
	for s in _o2_slot_uis:
		s.inventory = _inv
		s.loot_owner = _station
	if _boost_slot_ui != null:
		_boost_slot_ui.inventory = _inv
		_boost_slot_ui.loot_owner = _station
	for s in _bat_slot_uis:
		s.inventory = _inv
		s.loot_owner = _station
	if _bat_boost_slot_ui != null:
		_bat_boost_slot_ui.inventory = _inv
		_bat_boost_slot_ui.loot_owner = _station
	if _repair_slot_ui != null:
		_repair_slot_ui.inventory = _inv
		_repair_slot_ui.loot_owner = _station
	for s in _out_slot_uis:
		s.inventory = _inv
		s.loot_owner = _station


func close_window() -> void:
	if _station != null and is_instance_valid(_station) and _station.state_changed.is_connected(_refresh_processes_only):
		_station.state_changed.disconnect(_refresh_processes_only)
	if _station != null and InventorySlotUI.active_loot_owner == _station:
		InventorySlotUI.active_loot_owner = null
	super.close_window()


# Технический «чик-чик-щёлк» станции: зарядка/заправка/обслуживание
func _play_battery_click() -> void:
	if SoundManager.instance != null:
		SoundManager.instance.play_2d("battery_click_sequence", -3.0, 0.04, 150)


# ── Лёгкое обновление вкладки «Процессы» (без пересоздания карточек) ──

func _refresh_processes_only() -> void:
	for s in _o2_slot_uis:
		s.refresh()
	if _boost_slot_ui != null:
		_boost_slot_ui.refresh()
	for s in _bat_slot_uis:
		s.refresh()
	if _bat_boost_slot_ui != null:
		_bat_boost_slot_ui.refresh()
	for s in _out_slot_uis:
		s.refresh()
	_refresh_repair_cell()

	if _station == null or not is_instance_valid(_station):
		for i in range(_proc_o2_rows.size()):
			_proc_o2_rows[i].visible = false
		for i in range(_proc_bat_rows.size()):
			_proc_bat_rows[i].visible = false
		_proc_dew_bar.visible = false
		_proc_dew_lbl.visible = false
		_proc_empty_lbl.visible = true
		return

	var active_cnt: int = _station.get_active_process_count()
	_tabs.set_tab_title(0, ("Процессы (%d)" % active_cnt) if active_cnt > 0 else "Процессы")

	var any_active: bool = false
	var boosted: bool = _station.is_o2_boosted()
	for i in range(BaseStationsImpl.WorkbenchStation.O2_SLOTS):
		var sd: Dictionary = _station.get_loot_slot(i)
		var it: ItemData = sd.get("item") as ItemData
		var show_row: bool = it != null and it.item_type == ItemData.ItemType.O2_TANK
		_proc_o2_rows[i].visible = show_row
		if not show_row:
			_o2_state_lbls[i].text = "Баллон #%d" % (i + 1)
			continue
		var m: Dictionary = sd.get("meta", {})
		var ch: float = float(m.get("charge", 0.0))
		var mx: float = float(m.get("max_charge", 0.0))
		if mx <= 0.0:
			mx = it.max_charge if it.max_charge > 0.0 else 100.0
		var pct: int = roundi(clampf(ch / mx, 0.0, 1.0) * 100.0)
		_proc_o2_bars[i].value = float(pct)
		var spd: String = "18 ед/с [Ускорено]" if boosted else "4 ед/с"
		_proc_o2_lbls[i].text = "Баллон #%d: %d%% (%s)" % [i + 1, pct, "Полон" if ch >= mx - 0.5 else spd]
		_o2_state_lbls[i].text = "Баллон #%d: %d%%" % [i + 1, pct]
		if ch < mx - 0.5:
			any_active = true

	# Аккумуляторы: те же прогресс-бары, что и для баллонов.
	var bcfg: Dictionary = _station._cfg_battery()
	var bat_base_rate: float = float(bcfg.get("base_rate_per_sec", 1.5))
	var bat_boost_rate: float = float(bcfg.get("boost_rate_per_sec", 18.0))
	var bat_boost_sd: Dictionary = _station.get_loot_slot(BaseStationsImpl.WorkbenchStation.BAT_BOOST_IDX)
	var bat_boosted: bool = _station.boost_bat_left > 0.01 or bat_boost_sd.get("item") != null
	for i in range(BaseStationsImpl.WorkbenchStation.BAT_SLOTS):
		var bsd: Dictionary = _station.get_loot_slot(BaseStationsImpl.WorkbenchStation.BAT_SLOTS_START + i)
		var bit: ItemData = bsd.get("item") as ItemData
		var show_bat_row: bool = bit != null and bit.item_type == ItemData.ItemType.BATTERY
		_proc_bat_rows[i].visible = show_bat_row
		if not show_bat_row:
			_bat_state_lbls[i].text = "Аккум #%d" % (i + 1)
			continue
		var bm: Dictionary = bsd.get("meta", {})
		var bch: float = float(bm.get("charge", 0.0))
		var bmx: float = float(bm.get("max_charge", 0.0))
		if bmx <= 0.0:
			bmx = bit.max_charge if bit.max_charge > 0.0 else 100.0
		var bpct: int = roundi(clampf(bch / bmx, 0.0, 1.0) * 100.0)
		_proc_bat_bars[i].value = float(bpct)
		var bspd: String = ("%.0f ед/с [Люмит]" % bat_boost_rate) if bat_boosted else ("%.1f ед/с" % bat_base_rate)
		_proc_bat_lbls[i].text = "Аккум #%d: %d%% (%s)" % [i + 1, bpct, "Полон" if bch >= bmx - 0.5 else bspd]
		_bat_state_lbls[i].text = "Аккум #%d: %d%%" % [i + 1, bpct]
		if bch < bmx - 0.5:
			any_active = true

	var dew_on: bool = _station.dew_queue > 0
	_proc_dew_bar.visible = dew_on
	_proc_dew_lbl.visible = dew_on
	if dew_on:
		any_active = true
		var ratio: float = _station.get_dew_ratio()
		_proc_dew_bar.value = ratio * 100.0
		_proc_dew_lbl.text = "Сбор росы: %d%% (в очереди: %d/%d)" % [
			roundi(ratio * 100.0), _station.dew_queue, _station.get_dew_max_queue()
		]

	_proc_empty_lbl.visible = not any_active and not _station.has_ready_output()
	if _o2_speed_lbl != null:
		_o2_speed_lbl.text = "Скорость: %s | Запас ускорения: %d O₂" % [
			"18 ед/с (руда 1 тира)" if boosted else "4 ед/с (базовая)", roundi(_station.boost_o2_left)
		]
	if _bat_speed_lbl != null:
		_bat_speed_lbl.text = "Скорость: %.1f ед/с (базовая) / %.0f ед/с (Люмит) | Запас ускорения: %d" % [
			bat_base_rate, bat_boost_rate, roundi(_station.boost_bat_left)
		]
	if _dew_queue_lbl != null:
		_dew_queue_lbl.text = "В очереди: %d / %d" % [_station.dew_queue, _station.get_dew_max_queue()]
	if _dew_start_btn != null:
		_dew_start_btn.disabled = _station.dew_queue >= _station.get_dew_max_queue()


# ── Полное обновление (после крафта/ремонта/открытия окна) ────

func refresh() -> void:
	if _tabs == null or _craft_list == null:
		return
	_render_craft_list(_craft_list, _filter, "В этой категории пока нет рецептов.")
	_render_craft_list(_food_list, FOOD_CATEGORY, "Рецептов еды и воды пока нет.")
	_render_repair_list(_repair_list)
	_render_upgrades(_upgrade_list)
	for key in _filter_buttons.keys():
		(_filter_buttons[key] as Button).button_pressed = (str(key) == _filter)
	_refresh_processes_only()


func _on_filter_pressed(cat: String) -> void:
	_filter = cat
	refresh()


func _on_start_dew_pressed() -> void:
	if _station == null:
		return
	if _station.start_dew_collection():
		_play_battery_click()
		_status_lbl.text = "Сбор росы запущен (фляга воды через %.0f с)." % _station.get_dew_duration()
	else:
		_status_lbl.text = "Очередь сбора росы заполнена (%d/%d)." % [_station.dew_queue, _station.get_dew_max_queue()]
	_refresh_processes_only()


func _on_take_all_output_pressed() -> void:
	if _station == null or _inv == null:
		return
	var moved: int = _station.take_all_output(_inv)
	_status_lbl.text = ("Забрано предметов: %d" % moved) if moved > 0 else "Выходной лоток пуст."
	_refresh_processes_only()


func _on_out_slot_double_clicked(idx: int) -> void:
	if _station == null or _inv == null:
		return
	var sd: Dictionary = _station.get_loot_slot(idx)
	var item: ItemData = sd.get("item") as ItemData
	if item == null:
		return
	var cnt: int = int(sd.get("count", 1))
	var rem: int = _inv.add_item(item, cnt, (sd.get("meta", {}) as Dictionary).duplicate(true))
	if rem <= 0:
		_station.set_loot_slot(idx, {"item": null, "count": 0, "meta": {}})
	elif rem < cnt:
		sd["count"] = rem
		_station.set_loot_slot(idx, sd)


# ── Карточки крафта ──────────────────────────────────────────

func _render_craft_list(list: VBoxContainer, cat: String, empty_text: String) -> void:
	if list == null:
		return
	for ch in list.get_children():
		ch.queue_free()

	var shown: int = 0
	for rec in CraftRecipes.get_all_recipes():
		if cat != "Все" and str(rec.get("category", "")) != cat:
			continue
		shown += 1
		list.add_child(_make_craft_card(rec))

	if shown == 0:
		var empty := Label.new()
		empty.text = empty_text
		empty.modulate = Color(0.6, 0.65, 0.7)
		list.add_child(empty)


func _make_craft_card(rec: Dictionary) -> PanelContainer:
	var card := PanelContainer.new()
	var st := StyleBoxFlat.new()
	st.bg_color = Color(0.11, 0.13, 0.17, 0.95)
	st.border_color = Color(0.28, 0.34, 0.42, 0.8)
	st.set_border_width_all(1)
	st.set_corner_radius_all(4)
	st.set_content_margin_all(8)
	card.add_theme_stylebox_override("panel", st)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	card.add_child(row)

	var info := VBoxContainer.new()
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(info)

	var title := Label.new()
	title.text = "%s  [%s]" % [rec["title"], rec["category"]]
	title.add_theme_font_size_override("font_size", 13)
	info.add_child(title)

	var parts: PackedStringArray = []
	var can_craft: bool = true
	for ing in rec["ingredients"]:
		var have: int = CraftRecipes.count_item_available(ing["item_id"], _inv, _chest)
		var need: int = int(ing["count"])
		if have < need:
			can_craft = false
		parts.append("%s: %d/%d" % [ing["name"], have, need])

	var ing_lbl := Label.new()
	ing_lbl.text = ", ".join(parts)
	ing_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	ing_lbl.add_theme_font_size_override("font_size", 11)
	ing_lbl.modulate = Color(0.65, 0.90, 0.65) if can_craft else Color(0.85, 0.55, 0.50)
	info.add_child(ing_lbl)

	var btn := Button.new()
	btn.text = "Создать"
	btn.disabled = not can_craft
	btn.focus_mode = Control.FOCUS_NONE
	btn.pressed.connect(_craft_recipe.bind(rec))
	row.add_child(btn)

	return card


# ── Вкладка «Улучшения»: Бур / Костюм / Сортировщик ──────────

func _make_upgrade_card(title_text: String, bonus_text: String) -> Dictionary:
	var card := PanelContainer.new()
	var st := StyleBoxFlat.new()
	st.bg_color = Color(0.11, 0.13, 0.17, 0.95)
	st.border_color = Color(0.85, 0.68, 0.18, 0.75)
	st.set_border_width_all(1)
	st.set_corner_radius_all(4)
	st.set_content_margin_all(8)
	card.add_theme_stylebox_override("panel", st)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	card.add_child(row)

	var info := VBoxContainer.new()
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(info)

	var title := Label.new()
	title.text = title_text
	title.add_theme_font_size_override("font_size", 13)
	info.add_child(title)

	var bonus := Label.new()
	bonus.text = bonus_text
	bonus.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	bonus.add_theme_font_size_override("font_size", 11)
	bonus.modulate = Color(0.75, 0.85, 0.95)
	info.add_child(bonus)

	var ing := Label.new()
	ing.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	ing.add_theme_font_size_override("font_size", 11)
	info.add_child(ing)

	var btn := Button.new()
	btn.text = "Улучшить"
	btn.focus_mode = Control.FOCUS_NONE
	row.add_child(btn)

	return {"card": card, "ing": ing, "btn": btn, "title": title, "bonus": bonus}


func _upgrade_bonus_text(upgrade_id: String) -> String:
	if _progression == null:
		return ""
	match upgrade_id:
		"drill":
			return "Скорость бурения x%.2f, расход батареи бура x%.2f" % [_progression.get_drill_speed_mult(), _progression.get_drill_battery_mult()]
		"suit":
			return "Целостность %.0f, шанс пробоины x%.2f, урон лавы x%.2f" % [_progression.get_suit_max_integrity(), _progression.get_breach_chance_mult(), _progression.get_lava_damage_mult()]
		"sorter":
			return "Переработка руды %.1f ед/с" % _progression.get_sorter_speed()
	return ""


func _render_upgrades(target: VBoxContainer = null) -> void:
	if target == null:
		target = _upgrade_list
	if target == null:
		return
	for ch in target.get_children():
		ch.queue_free()

	if _progression == null:
		var l := Label.new()
		l.text = "Модуль улучшений недоступен."
		l.modulate = Color(0.6, 0.65, 0.7)
		target.add_child(l)
		return

	var defs: Array = [
		["drill", "Бур-дезинтегратор"],
		["suit", "Скафандр диггера"],
		["sorter", "Рудный сортировщик"],
	]
	for d in defs:
		var uid: String = str(d[0])
		var tier: int = _progression.get_upgrade_tier(uid)
		var card := _make_upgrade_card(
			"%s — Тир %d/%d" % [str(d[1]), tier, ProgressionManager.MAX_UPGRADE_TIER],
			_upgrade_bonus_text(uid)
		)
		var ing_lbl: Label = card["ing"]
		var btn: Button = card["btn"]
		var rec: Array[Dictionary] = _progression.get_upgrade_recipe(uid)
		if rec.is_empty():
			ing_lbl.text = "Максимальный тир достигнут."
			ing_lbl.modulate = Color(0.75, 0.90, 0.75)
			btn.text = "МАКС"
			btn.disabled = true
		else:
			var parts: PackedStringArray = []
			for ing in rec:
				var have: int = CraftRecipes.count_item_available(ing["item_id"], _inv, _chest)
				var need: int = int(ing["count"])
				parts.append("%s: %d/%d" % [ing["name"], have, need])
			var can: bool = _progression.can_buy_upgrade(uid, _inv, _chest)
			ing_lbl.text = "Следующий тир: " + ", ".join(parts)
			ing_lbl.modulate = Color(0.65, 0.90, 0.65) if can else Color(0.85, 0.55, 0.50)
			btn.disabled = not can
			btn.pressed.connect(_on_buy_upgrade.bind(uid))
		target.add_child(card["card"])

	# ── Улучшение надетого рюкзака (+1 ячейка за шаг, макс. +5) ──
	if _inv != null:
		var bp_item: ItemData = _inv.backpack_equip_slot.get("item") as ItemData
		if bp_item == null:
			var empty_card := _make_upgrade_card("Расширение рюкзака", "Наденьте рюкзак, чтобы добавить ячейки (до +5).")
			(empty_card["ing"] as Label).text = "Рюкзак не надет."
			(empty_card["btn"] as Button).disabled = true
			target.add_child(empty_card["card"])
		else:
			var cur_bonus: int = _inv.get_equipped_backpack_bonus()
			var cur_cap: int = _inv.get_backpack_capacity()
			var bp_card := _make_upgrade_card(
				"Расширение рюкзака (%s) — +%d/%d" % [bp_item.display_name, cur_bonus, InventoryComponent.MAX_BACKPACK_BONUS_SLOTS],
				"Текущая вместимость: %d ячеек. Каждый шаг добавляет +1 ячейку." % cur_cap
			)
			var ing_lbl: Label = bp_card["ing"]
			var btn: Button = bp_card["btn"]
			if not _inv.can_upgrade_equipped_backpack():
				ing_lbl.text = "Достигнут максимум расширения (+5 ячеек)."
				ing_lbl.modulate = Color(0.75, 0.90, 0.75)
				btn.text = "МАКС"
				btn.disabled = true
			else:
				var need_korit: int = 3 + cur_bonus * 2
				var need_chitin: int = 1 + cur_bonus
				var have_k: int = CraftRecipes.count_item_available("ore_korit", _inv, _chest)
				var have_c: int = CraftRecipes.count_item_available("mite_chitin", _inv, _chest)
				var can_bp: bool = have_k >= need_korit and have_c >= need_chitin
				ing_lbl.text = "Шаг +%d: Корит: %d/%d, Хитин клеща: %d/%d" % [cur_bonus + 1, have_k, need_korit, have_c, need_chitin]
				ing_lbl.modulate = Color(0.65, 0.90, 0.65) if can_bp else Color(0.85, 0.55, 0.50)
				btn.disabled = not can_bp
				btn.pressed.connect(func() -> void:
					if CraftRecipes.consume_item("ore_korit", need_korit, _inv, _chest) \
						and CraftRecipes.consume_item("mite_chitin", need_chitin, _inv, _chest):
						_inv.upgrade_equipped_backpack()
						_play_battery_click()
						_status_lbl.text = "Рюкзак расширен! Теперь %d ячеек." % _inv.get_backpack_capacity()
						refresh()
				)
			target.add_child(bp_card["card"])

	# ── Улучшение кирки-топорика (+1 уровень за шаг, макс. +4) ──
	if _inv != null:
		var pk_max_tier: int = 4
		var db: Variant = _db()
		if db != null:
			pk_max_tier = int(db.get_weapon("pickaxe_hatchet").get("max_upgrade_tier", 4))
		var pk: Dictionary = _inv.find_upgradable_pickaxe()
		var pk_card := _make_upgrade_card(
			"Улучшение кирки-топорика",
			"Каждый уровень: +урон и −вес кирки (макс. +%d)." % pk_max_tier
		)
		var pk_ing: Label = pk_card["ing"]
		var pk_btn: Button = pk_card["btn"]
		if pk.is_empty():
			# Кирки в инвентаре нет либо уже прокачана до предела — ищем её отдельно,
			# чтобы дать точный статус вместо общего «не найдена или макс.».
			var owned_lvl: int = _find_pickaxe_level(db)
			if owned_lvl < 0:
				pk_ing.text = "Кирка-топорик не найдена"
			else:
				pk_ing.text = "Максимальный уровень (+%d) — доступны все тиры руд" % pk_max_tier
			pk_ing.modulate = Color(0.75, 0.90, 0.75)
			pk_btn.text = "МАКС"
			pk_btn.disabled = true
		else:
			var pk_lvl: int = int(pk["level"])
			var next_lvl: int = pk_lvl + 1
			var pk_item: ItemData = _inv.get_slot(str(pk["container"]), int(pk["index"])).get("item") as ItemData
			var cur_stats: Dictionary = InventoryComponent.get_pickaxe_stats(pk_item, {"upgrade_lvl": pk_lvl})
			var next_stats: Dictionary = InventoryComponent.get_pickaxe_stats(pk_item, {"upgrade_lvl": next_lvl})
			(pk_card["title"] as Label).text = "Улучшение кирки-топорика — +%d -> +%d" % [pk_lvl, next_lvl]
			# Что даёт следующий уровень: урон, вес и новые тиры добычи.
			var unlock_lbl: Label = pk_card["bonus"]
			unlock_lbl.text = "Урон: %.1f -> %.1f  |  Вес: %.2f -> %.2f кг\nОткроется: %s" % [
				float(cur_stats["damage"]), float(next_stats["damage"]),
				float(cur_stats["weight"]), float(next_stats["weight"]),
				InventoryComponent.get_pickaxe_tier_unlock_label(next_lvl)
			]
			unlock_lbl.modulate = Color(0.74, 0.82, 0.92)
			var pk_rec: Array[Dictionary] = _get_base_upgrade_recipe("pickaxe_hatchet", next_lvl)
			if pk_rec.is_empty():
				pk_ing.text = "Максимальный уровень достигнут."
				pk_ing.modulate = Color(0.75, 0.90, 0.75)
				pk_btn.text = "МАКС"
				pk_btn.disabled = true
			else:
				var pk_parts: PackedStringArray = []
				var pk_can: bool = true
				for ing in pk_rec:
					var have: int = CraftRecipes.count_item_available(ing["item_id"], _inv, _chest)
					var need: int = int(ing["count"])
					if have < need:
						pk_can = false
					pk_parts.append("%s: %d/%d" % [ing["name"], have, need])
				pk_ing.text = "Ур. +%d: " % next_lvl + ", ".join(pk_parts)
				pk_ing.modulate = Color(0.65, 0.90, 0.65) if pk_can else Color(0.85, 0.55, 0.50)
				pk_btn.disabled = not pk_can
				pk_btn.pressed.connect(_on_upgrade_pickaxe.bind(str(pk["container"]), int(pk["index"])))
		target.add_child(pk_card["card"])


# Уровень кирки в инвентаре независимо от того, можно ли её ещё улучшать (-1 = нет кирки).
func _find_pickaxe_level(db: Variant) -> int:
	if _inv == null:
		return -1
	for c_id in ["hand_right", "hand_left", "belt", "chest", "backpack"]:
		var slots: Array = []
		if c_id in InventoryComponent.SINGLE_EQUIP_CONTAINERS:
			slots = [_inv.get_slot(c_id, 0)]
		else:
			slots = _inv._get_array_for_container(c_id)
		for s in slots:
			if not (s is Dictionary):
				continue
			var it: ItemData = s.get("item") as ItemData
			if it != null and it.item_type == ItemData.ItemType.MELEE_PICKAXE:
				return int((s.get("meta", {}) as Dictionary).get("upgrade_lvl", 0))
	return -1


# Рецепт постоянного апгрейда из GameDB: {item_id, name, count}
func _get_base_upgrade_recipe(upgrade_id: String, tier: int) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var db: Variant = _db()
	if db == null:
		return out
	var by_id: Dictionary = db.recipes_db.get("base_upgrades", {}).get(upgrade_id, {})
	var raw: Variant = by_id.get(str(tier), [])
	if raw is Array:
		for ing in (raw as Array):
			if ing is Dictionary:
				var iid: String = str(ing.get("item_id", ""))
				out.append({
					"item_id": iid,
					"name": db.get_item_display_name(iid),
					"count": int(ing.get("count", 1)),
				})
	return out


func _on_upgrade_pickaxe(container_id: String, idx: int) -> void:
	if _inv == null:
		return
	var pk_max_tier: int = 4
	var db: Variant = _db()
	if db != null:
		pk_max_tier = int(db.get_weapon("pickaxe_hatchet").get("max_upgrade_tier", 4))
	var lvl: int = int((_inv.get_slot(container_id, idx).get("meta", {}) as Dictionary).get("upgrade_lvl", 0))
	if lvl >= pk_max_tier:
		_status_lbl.text = "Достигнут максимальный уровень кирки (+%d)." % pk_max_tier
		return
	var rec: Array[Dictionary] = _get_base_upgrade_recipe("pickaxe_hatchet", lvl + 1)
	if rec.is_empty():
		_status_lbl.text = "Рецепт улучшения кирки не найден."
		return
	# Сначала проверяем все ингредиенты, чтобы не списать половину ресурсов
	for ing in rec:
		if CraftRecipes.count_item_available(ing["item_id"], _inv, _chest) < int(ing["count"]):
			_status_lbl.text = "Недостаточно ресурсов для улучшения кирки!"
			refresh()
			return
	for ing in rec:
		CraftRecipes.consume_item(ing["item_id"], int(ing["count"]), _inv, _chest)
	if _inv.upgrade_pickaxe_in_slot(container_id, idx):
		_play_battery_click()
		_status_lbl.text = "Кирка-топорик улучшена до +%d." % (lvl + 1)
	refresh()


func _on_buy_upgrade(upgrade_id: String) -> void:
	if _progression == null:
		return
	if _progression.buy_upgrade(upgrade_id, _inv, _chest):
		_status_lbl.text = "Улучшение установлено: %s -> тир %d" % [upgrade_id, _progression.get_upgrade_tier(upgrade_id)]
		_apply_progression_bonuses()
	else:
		_status_lbl.text = "Недостаточно ресурсов для улучшения!"
	refresh()


func _apply_progression_bonuses() -> void:
	if _progression == null:
		return
	if _survival:
		_survival.bind_progression(_progression)


func _craft_recipe(rec: Dictionary) -> void:
	if _inv == null:
		return
	for ing in rec["ingredients"]:
		if CraftRecipes.count_item_available(ing["item_id"], _inv, _chest) < int(ing["count"]):
			_status_lbl.text = "Недостаточно ресурсов!"
			refresh()
			return
	for ing in rec["ingredients"]:
		CraftRecipes.consume_item(ing["item_id"], int(ing["count"]), _inv, _chest)

	var make_fn: Callable = rec["make_item"]
	var item: ItemData = make_fn.call() as ItemData
	var meta: Dictionary = (rec.get("out_meta", {}) as Dictionary).duplicate(true)
	var rem: int = _inv.add_item(item, int(rec.get("out_count", 1)), meta)
	_status_lbl.text = ("Создано: %s" % rec["title"]) if rem == 0 else "Рюкзак переполнен!"
	refresh()


func _on_repair_suit() -> void:
	if _survival == null:
		return
	_play_battery_click()
	if CraftRecipes.count_item_available("ore_korit", _inv, _chest) < CraftRecipes.SUIT_REPAIR_KORIT \
		or CraftRecipes.count_item_available("mite_chitin", _inv, _chest) < CraftRecipes.SUIT_REPAIR_CHITIN:
		_status_lbl.text = "Для ремонта нужны: Корит ×%d и Хитин клеща ×%d" % [CraftRecipes.SUIT_REPAIR_KORIT, CraftRecipes.SUIT_REPAIR_CHITIN]
		return
	CraftRecipes.consume_item("ore_korit", CraftRecipes.SUIT_REPAIR_KORIT, _inv, _chest)
	CraftRecipes.consume_item("mite_chitin", CraftRecipes.SUIT_REPAIR_CHITIN, _inv, _chest)
	_survival.integrity = _survival.max_integrity
	_survival.breaches = 0
	_survival.stats_changed.emit()
	_status_lbl.text = "Костюм полностью восстановлен (100%, пробоин: 0)!"
	refresh()


# ── Вкладка «Ремонт»: восстановление прочности снаряжения ─────

func _render_repair_list(target: VBoxContainer = null) -> void:
	if target == null:
		target = _repair_list
	if target == null:
		return
	for ch in target.get_children():
		ch.queue_free()
	if _inv == null:
		return

	target.add_child(_make_suit_repair_card())
	target.add_child(_make_repair_cell_card())
	target.add_child(HSeparator.new())

	var damaged: Array[Dictionary] = _inv.get_damaged_items()

	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 10)
	var info := Label.new()
	info.text = "Восстановление прочности снаряжения (инвентарь + сундук базы)"
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	info.add_theme_font_size_override("font_size", 11)
	info.modulate = UITheme.COL_TEXT_MUTED
	top.add_child(info)

	var can_repair_any: bool = false
	for entry in damaged:
		if _can_afford_cost(entry["cost"] as Array):
			can_repair_any = true
			break

	var all_btn := Button.new()
	all_btn.text = "Починить всё"
	all_btn.custom_minimum_size = Vector2(120, 30)
	all_btn.focus_mode = Control.FOCUS_NONE
	all_btn.disabled = not can_repair_any
	all_btn.pressed.connect(_on_repair_all_pressed)
	top.add_child(all_btn)
	target.add_child(top)

	if damaged.is_empty():
		var ok_lbl := Label.new()
		ok_lbl.text = "Всё снаряжение полностью исправно (100%)."
		ok_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		ok_lbl.modulate = UITheme.COL_GOOD
		target.add_child(ok_lbl)
		return

	for entry in damaged:
		var can_afford: bool = _can_afford_cost(entry["cost"] as Array)
		target.add_child(_make_repair_card(entry, can_afford))


# Обратная совместимость: старый вызов рендерил ремонт в общий список.
func _render_repair() -> void:
	_render_repair_list(_repair_list)


func _can_afford_cost(cost: Array) -> bool:
	if cost.is_empty():
		return false
	for ing in cost:
		var iid: String = str(ing["item_id"])
		var need: int = int(ing["count"])
		if CraftRecipes.count_item_available(iid, _inv, _chest) < need:
			return false
	return true


func _format_repair_cost(cost: Array) -> String:
	var parts: PackedStringArray = []
	for ing in cost:
		var iid: String = str(ing["item_id"])
		var need: int = int(ing["count"])
		var have: int = CraftRecipes.count_item_available(iid, _inv, _chest)
		var label_name: String = iid
		var db: Variant = _db()
		if db != null:
			label_name = str(db.get_item_display_name(iid))
		parts.append("%s %d/%d" % [label_name, have, need])
	return ", ".join(parts)


func _make_service_card(title_text: String, desc: String, btn_text: String) -> Dictionary:
	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", UITheme.make_box(UITheme.COL_BG_CARD, UITheme.COL_BORDER, 1, 6, 10, 8))
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 10)
	card.add_child(hb)
	var vb := VBoxContainer.new()
	vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vb.add_theme_constant_override("separation", 3)
	hb.add_child(vb)
	var title := Label.new()
	title.text = title_text
	title.add_theme_font_size_override("font_size", 13)
	vb.add_child(title)
	var d := Label.new()
	d.text = desc
	d.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	d.add_theme_font_size_override("font_size", 11)
	d.modulate = UITheme.COL_TEXT_MUTED
	vb.add_child(d)
	var btn := Button.new()
	btn.text = btn_text
	btn.custom_minimum_size = Vector2(140, 36)
	btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	btn.focus_mode = Control.FOCUS_NONE
	hb.add_child(btn)
	return {"card": card, "vb": vb, "btn": btn}


func _make_repair_cell_card() -> PanelContainer:
	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", UITheme.make_box(UITheme.COL_BG_CARD, UITheme.COL_BORDER, 1, 6, 10, 8))
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 10)
	card.add_child(hb)

	_repair_slot_ui = _make_slot_ui(BaseStationsImpl.WorkbenchStation.REPAIR_SLOT_IDX)
	hb.add_child(_repair_slot_ui)

	var vb := VBoxContainer.new()
	vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vb.add_theme_constant_override("separation", 3)
	hb.add_child(vb)

	var title := Label.new()
	title.text = "Ячейка ремонта снаряжения"
	title.add_theme_font_size_override("font_size", 13)
	vb.add_child(title)

	_repair_cell_name_lbl = Label.new()
	_repair_cell_name_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_repair_cell_name_lbl.add_theme_font_size_override("font_size", 12)
	vb.add_child(_repair_cell_name_lbl)

	_repair_cell_bar = ProgressBar.new()
	_repair_cell_bar.custom_minimum_size = Vector2(0, 8)
	_repair_cell_bar.max_value = 100.0
	_repair_cell_bar.show_percentage = false
	vb.add_child(_repair_cell_bar)

	_repair_cell_sub_lbl = Label.new()
	_repair_cell_sub_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_repair_cell_sub_lbl.add_theme_font_size_override("font_size", 11)
	vb.add_child(_repair_cell_sub_lbl)

	_repair_cell_btn = Button.new()
	_repair_cell_btn.text = "Починить"
	_repair_cell_btn.custom_minimum_size = Vector2(120, 36)
	_repair_cell_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_repair_cell_btn.focus_mode = Control.FOCUS_NONE
	_repair_cell_btn.pressed.connect(_on_repair_cell_pressed)
	hb.add_child(_repair_cell_btn)

	_refresh_repair_cell()
	return card


func _refresh_repair_cell() -> void:
	if _repair_cell_name_lbl == null or not is_instance_valid(_repair_cell_name_lbl):
		return
	if _repair_slot_ui != null:
		_repair_slot_ui.refresh()
	var sd: Dictionary = {}
	if _station != null and is_instance_valid(_station):
		sd = _station.get_loot_slot(BaseStationsImpl.WorkbenchStation.REPAIR_SLOT_IDX)
	var it: ItemData = sd.get("item") as ItemData
	if it == null:
		_repair_cell_name_lbl.text = "Перетащите сюда баллон, аккумулятор, оружие, канистру или рюкзак"
		_repair_cell_name_lbl.modulate = UITheme.COL_TEXT_MUTED
		_repair_cell_bar.visible = false
		_repair_cell_sub_lbl.text = ""
		_repair_cell_btn.disabled = true
		return
	var ratio: float = InventoryComponent.get_durability_ratio(sd)
	var eff: float = InventoryComponent.get_efficiency_mult(sd)
	var cost: Array = InventoryComponent.get_repair_cost(sd)
	_repair_cell_name_lbl.text = it.display_name
	_repair_cell_name_lbl.modulate = UITheme.COL_TEXT
	_repair_cell_bar.visible = true
	_repair_cell_bar.value = ratio * 100.0
	_repair_cell_bar.modulate = UITheme.COL_GOOD if ratio > 0.55 else (UITheme.COL_WARN if ratio > 0.25 else UITheme.COL_DANGER)
	if cost.is_empty():
		_repair_cell_sub_lbl.text = "Прочность: %d%%  |  Эффективность: %d%%  |  Ремонт не требуется" % [
			roundi(ratio * 100.0), roundi(eff * 100.0)]
		_repair_cell_sub_lbl.modulate = UITheme.COL_TEXT_MUTED
		_repair_cell_btn.disabled = true
		return
	var affordable: bool = _can_afford_cost(cost)
	_repair_cell_sub_lbl.text = "Прочность: %d%%  |  Эффективность: %d%%  |  Цена: %s" % [
		roundi(ratio * 100.0), roundi(eff * 100.0), _format_repair_cost(cost)]
	_repair_cell_sub_lbl.modulate = UITheme.COL_TEXT_MUTED if affordable else UITheme.COL_DANGER
	_repair_cell_btn.disabled = not affordable


func _on_repair_cell_pressed() -> void:
	if _station == null or not is_instance_valid(_station) or _inv == null:
		return
	_play_battery_click()
	var msg: String = _station.repair_item_in_repair_slot(_inv, _chest)
	if _status_lbl != null:
		_status_lbl.text = msg
	_refresh_repair_cell()
	refresh()


func _make_suit_repair_card() -> PanelContainer:
	var c: Dictionary = _make_service_card(
		"Полный ремонт скафандра",
		"Восстанавливает целостность костюма до 100% и полностью герметизирует все пробоины.",
		"Отремонтировать"
	)
	var have_k: int = CraftRecipes.count_item_available("ore_korit", _inv, _chest)
	var have_c: int = CraftRecipes.count_item_available("mite_chitin", _inv, _chest)
	var enough: bool = have_k >= CraftRecipes.SUIT_REPAIR_KORIT and have_c >= CraftRecipes.SUIT_REPAIR_CHITIN
	var pct: int = 100
	var breaches: int = 0
	var full: bool = true
	if _survival != null:
		pct = roundi(_survival.integrity / maxf(_survival.max_integrity, 0.01) * 100.0)
		breaches = int(_survival.breaches)
		full = pct >= 100 and breaches == 0
	var st := Label.new()
	st.text = "Костюм: %d%%, пробоин: %d  |  Цена: Корит %d/%d, Хитин клеща %d/%d" % [
		pct, breaches, have_k, CraftRecipes.SUIT_REPAIR_KORIT, have_c, CraftRecipes.SUIT_REPAIR_CHITIN
	]
	st.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	st.add_theme_font_size_override("font_size", 11)
	st.modulate = UITheme.COL_GOOD if enough else UITheme.COL_DANGER
	(c["vb"] as VBoxContainer).add_child(st)
	var btn: Button = c["btn"]
	btn.disabled = not enough or full
	btn.pressed.connect(_on_repair_suit)
	return c["card"] as PanelContainer


func _make_repair_card(entry: Dictionary, can_afford: bool) -> PanelContainer:
	var item: ItemData = entry["item"] as ItemData
	var ratio: float = float(entry["ratio"])
	var eff: float = float(entry["efficiency"])
	var cid: String = str(entry["container"])
	var idx: int = int(entry["index"])
	var cost: Array = entry["cost"] as Array

	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", UITheme.make_box(UITheme.COL_BG_CARD, UITheme.COL_BORDER, 1, 6, 10, 8))

	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 10)
	card.add_child(hb)

	var icon_box := TextureRect.new()
	icon_box.custom_minimum_size = Vector2(40, 40)
	icon_box.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon_box.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon_box.texture = ItemIconBaker.get_icon(item.id)
	hb.add_child(icon_box)

	var vb := VBoxContainer.new()
	vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vb.add_theme_constant_override("separation", 3)
	hb.add_child(vb)

	var title := Label.new()
	title.text = "%s  [%s]" % [item.display_name, InventoryComponent.get_container_display_name(cid)]
	title.add_theme_font_size_override("font_size", 13)
	vb.add_child(title)

	var bar := ProgressBar.new()
	bar.custom_minimum_size = Vector2(0, 8)
	bar.max_value = 100.0
	bar.value = ratio * 100.0
	bar.show_percentage = false
	var bar_col: Color = UITheme.COL_GOOD if ratio > 0.55 else (UITheme.COL_WARN if ratio > 0.25 else UITheme.COL_DANGER)
	bar.modulate = bar_col
	vb.add_child(bar)

	var sub := Label.new()
	sub.text = "Прочность: %d%%  |  Эффективность: %d%%  |  Цена: %s" % [
		roundi(ratio * 100.0), roundi(eff * 100.0), _format_repair_cost(cost)
	]
	sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sub.add_theme_font_size_override("font_size", 11)
	sub.modulate = UITheme.COL_TEXT_MUTED if can_afford else UITheme.COL_DANGER
	vb.add_child(sub)

	var btn := Button.new()
	btn.text = "Починить"
	btn.custom_minimum_size = Vector2(96, 34)
	btn.focus_mode = Control.FOCUS_NONE
	btn.disabled = not can_afford
	btn.pressed.connect(_on_repair_single_pressed.bind(cid, idx))
	hb.add_child(btn)

	return card


func _on_repair_single_pressed(cid: String, idx: int) -> void:
	if _inv == null:
		return
	var sd: Dictionary = _inv.get_slot(cid, idx)
	var item: ItemData = sd.get("item") as ItemData
	if item == null:
		return
	var cost: Array = InventoryComponent.get_repair_cost(sd)
	if not _can_afford_cost(cost):
		_status_lbl.text = "Недостаточно ресурсов для ремонта %s" % item.display_name
		return
	for ing in cost:
		CraftRecipes.consume_item(str(ing["item_id"]), int(ing["count"]), _inv, _chest)
	_inv.repair_item_in_slot(cid, idx)
	_play_battery_click()
	_status_lbl.text = "%s отремонтирован до 100%%" % item.display_name
	refresh()


func _on_repair_all_pressed() -> void:
	if _inv == null:
		return
	var repaired_count: int = 0
	for entry in _inv.get_damaged_items():
		var cost: Array = entry["cost"] as Array
		if not _can_afford_cost(cost):
			continue
		for ing in cost:
			CraftRecipes.consume_item(str(ing["item_id"]), int(ing["count"]), _inv, _chest)
		if _inv.repair_item_in_slot(str(entry["container"]), int(entry["index"])):
			repaired_count += 1
	if repaired_count > 0:
		_play_battery_click()
		_status_lbl.text = "Отремонтировано предметов: %d" % repaired_count
		refresh()
	else:
		_status_lbl.text = "Недостаточно ресурсов для ремонта"
