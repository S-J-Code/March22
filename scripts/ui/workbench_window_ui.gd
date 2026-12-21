class_name WorkbenchWindowUI extends DraggableWindow

const RESOURCE_PAYMENT = preload("res://scripts/base/resource_payment.gd")
var commit_host_craft_payment: Callable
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


# Строка процесса на вкладке «Процессы»: иконка + прогресс-бар + подпись.
func _add_process_row(parent: VBoxContainer, rows: Array[HBoxContainer],
		bars: Array[ProgressBar], lbls: Array[Label], icon_id: String = "") -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	parent.add_child(row)

	if not icon_id.is_empty():
		row.add_child(_make_item_icon(icon_id, 24, 1, _item_display_name(icon_id)))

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
		_add_process_row(proc_box, _proc_o2_rows, _proc_o2_bars, _proc_o2_lbls, "o2_tank")
	for i in range(BaseStationsImpl.WorkbenchStation.BAT_SLOTS):
		_add_process_row(proc_box, _proc_bat_rows, _proc_bat_bars, _proc_bat_lbls, "battery")

	var dew_row := HBoxContainer.new()
	dew_row.add_theme_constant_override("separation", 8)
	proc_box.add_child(dew_row)
	dew_row.add_child(_make_item_icon("water_pack", 24, 1, "Фляга воды"))

	_proc_dew_bar = ProgressBar.new()
	_proc_dew_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_proc_dew_bar.custom_minimum_size = Vector2(0, 18)
	_proc_dew_bar.max_value = 100.0
	_proc_dew_bar.show_percentage = false
	dew_row.add_child(_proc_dew_bar)

	_proc_dew_lbl = Label.new()
	_proc_dew_lbl.add_theme_font_size_override("font_size", 11)
	dew_row.add_child(_proc_dew_lbl)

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
		b.text = _db().t("WB_LAMP", cat) if cat == "Фонарь" and _db() != null else cat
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
	dew_row.add_child(_make_item_icon("water_pack", 42, 1, "Фляга воды"))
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
	var hint := Label.new()
	hint.text = "Сначала модернизируйте системы скафандра, затем улучшайте инструменты и предметы."
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.add_theme_font_size_override("font_size", 11)
	hint.modulate = UITheme.COL_TEXT_MUTED
	box.add_child(hint)
	_upgrade_list = _add_list_scroll(box, 270)


# ── Открытие / привязка станции ──────────────────────────────

func open_workbench(inv: InventoryComponent, surv: SuitSurvivalComponent, chest: BaseStationsImpl.BaseChest,
		prog: ProgressionManager = null, station: BaseStationsImpl.WorkbenchStation = null) -> void:
	_inv = inv
	_survival = surv
	_chest = chest
	_progression = prog
	_bind_station(station)
	_bind_icon_baker()
	refresh()
	open_window()


# Иконки пекутся асинхронно в фоне: если окно открыли в первые секунды,
# досыпаем готовые текстуры в уже построенные карточки.
func _bind_icon_baker() -> void:
	var baker: Node = ItemIconBaker.instance()
	if baker == null:
		return
	var cb := Callable(self, "_on_icons_baked")
	if not baker.is_connected("icons_baked", cb):
		baker.connect("icons_baked", cb)


func _unbind_icon_baker() -> void:
	var baker: Node = ItemIconBaker.instance()
	if baker == null:
		return
	var cb := Callable(self, "_on_icons_baked")
	if baker.is_connected("icons_baked", cb):
		baker.disconnect("icons_baked", cb)


func _ready() -> void:
	super._ready()
	# Окно создаётся в _init, а ItemIconBaker — отдельным узлом позже:
	# подписываемся ещё раз здесь, чтобы не пропустить завершение запекания.
	_bind_icon_baker()


func _on_icons_baked() -> void:
	if is_visible_in_tree():
		refresh()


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
	_unbind_icon_baker()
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
	if Net.is_client():
		if _station != null:
			Net.request_base_station_action(_station.network_station_key, "collect_dew")
		return
	if _station == null:
		return
	if _station.start_dew_collection():
		_play_battery_click()
		_status_lbl.text = "Сбор росы запущен (фляга воды через %.0f с)." % _station.get_dew_duration()
	else:
		_status_lbl.text = "Очередь сбора росы заполнена (%d/%d)." % [_station.dew_queue, _station.get_dew_max_queue()]
	_refresh_processes_only()


func _on_take_all_output_pressed() -> void:
	if Net.is_client():
		Net.withdraw_station_range(_station, BaseStationsImpl.WorkbenchStation.OUT_START_IDX, BaseStationsImpl.WorkbenchStation.OUT_START_IDX + BaseStationsImpl.WorkbenchStation.OUT_SLOTS, _inv)
		return
	if _station == null or _inv == null:
		return
	var moved: int = _station.take_all_output(_inv)
	_status_lbl.text = ("Забрано предметов: %d" % moved) if moved > 0 else "Выходной лоток пуст."
	_refresh_processes_only()


func _on_out_slot_double_clicked(idx: int) -> void:
	if Net.is_client():
		Net.withdraw_station_slot(_station, idx, _inv)
		return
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


# ── Общие UI-хелперы иконок (все вкладки) ───────────────────
#
# Узлы помечены группами: workbench_icon (иконка предмета)
# и workbench_chip (плашка «есть/нужно» у ингредиента).

# Компактная иконка предмета: запечённая текстура, иначе цветной фолбэк с меткой.
func _make_item_icon(item_id: String, px: int = 40, badge_count: int = 1, custom_tooltip: String = "") -> Control:
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(px + 4, px + 4)
	panel.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	panel.mouse_filter = Control.MOUSE_FILTER_PASS
	panel.add_to_group("workbench_icon")
	var item_col: Color = ItemData.icon_color_for_id(item_id)
	var st := StyleBoxFlat.new()
	st.bg_color = Color(0.07, 0.09, 0.12, 0.95)
	st.border_color = item_col.darkened(0.45).lerp(item_col, 0.55)
	st.border_color.a = 0.85
	st.set_border_width_all(1)
	st.set_corner_radius_all(4)
	st.set_content_margin_all(0)
	panel.add_theme_stylebox_override("panel", st)

	var holder := Control.new()
	holder.custom_minimum_size = Vector2(px, px)
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(holder)

	var baked: Texture2D = ItemIconBaker.get_icon(item_id)
	if baked != null:
		var tex := TextureRect.new()
		tex.texture = baked
		tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tex.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		tex.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		tex.mouse_filter = Control.MOUSE_FILTER_IGNORE
		holder.add_child(tex)
	else:
		var fallback := ColorRect.new()
		fallback.color = item_col.darkened(0.35)
		fallback.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		fallback.mouse_filter = Control.MOUSE_FILTER_IGNORE
		holder.add_child(fallback)
		var lbl := Label.new()
		lbl.text = _short_label_for(item_id)
		lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		lbl.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		lbl.add_theme_font_size_override("font_size", 11 if px >= 36 else 10)
		lbl.add_theme_color_override("font_color", Color(0.06, 0.08, 0.10))
		lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		holder.add_child(lbl)

	if badge_count > 1:
		var badge := Label.new()
		badge.text = "×%d" % badge_count
		badge.add_theme_font_size_override("font_size", 10)
		badge.add_theme_color_override("font_color", Color(1.0, 0.92, 0.60))
		badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		badge.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
		badge.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_MINSIZE, -2)
		badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
		holder.add_child(badge)

	panel.tooltip_text = _item_tooltip_text(item_id, custom_tooltip)
	return panel


# Плашки ингредиентов: [иконка 22×22 + «есть/нужно»] в переносимом ряду.
func _make_ingredient_chips(ingredients: Array) -> HFlowContainer:
	var flow := HFlowContainer.new()
	flow.add_theme_constant_override("h_separation", 6)
	flow.add_theme_constant_override("v_separation", 4)
	flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for ing in ingredients:
		if not (ing is Dictionary):
			continue
		var iid: String = str(ing.get("item_id", ""))
		var need: int = int(ing.get("count", 1))
		var have: int = 0
		if _inv != null:
			have = CraftRecipes.count_item_available(iid, _inv, _chest)
		var ok: bool = have >= need
		var ing_name: String = str(ing.get("name", ""))
		if ing_name.is_empty():
			ing_name = _item_display_name(iid)

		var chip := PanelContainer.new()
		chip.add_to_group("workbench_chip")
		var st := StyleBoxFlat.new()
		st.bg_color = Color(0.08, 0.14, 0.10, 0.90) if ok else Color(0.16, 0.08, 0.08, 0.90)
		st.border_color = Color(0.30, 0.62, 0.34, 0.75) if ok else Color(0.68, 0.30, 0.26, 0.75)
		st.set_border_width_all(1)
		st.set_corner_radius_all(3)
		st.content_margin_left = 3
		st.content_margin_right = 5
		st.content_margin_top = 2
		st.content_margin_bottom = 2
		chip.add_theme_stylebox_override("panel", st)

		var hb := HBoxContainer.new()
		hb.add_theme_constant_override("separation", 4)
		hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
		chip.add_child(hb)
		hb.add_child(_make_item_icon(iid, 22, 1, "%s: %d / %d" % [ing_name, have, need]))

		var cnt := Label.new()
		cnt.text = "%d/%d" % [have, need]
		cnt.add_theme_font_size_override("font_size", 11)
		cnt.add_theme_color_override("font_color", Color(0.68, 0.94, 0.68) if ok else Color(0.92, 0.56, 0.52))
		cnt.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		hb.add_child(cnt)

		chip.tooltip_text = _item_tooltip_text(iid, "%s: %d / %d" % [ing_name, have, need])
		cnt.mouse_filter = Control.MOUSE_FILTER_IGNORE
		flow.add_child(chip)
	return flow


# Метка-аббревиатура предмета (2–3 символа) для цветного фолбэка иконки.
func _short_label_for(item_id: String) -> String:
	var db: Variant = _db()
	if db != null:
		var it: ItemData = db.call("make_item_data", item_id) as ItemData
		if it != null and not it.short_label.is_empty():
			return it.short_label
	return item_id.substr(0, 3).to_upper()


func _item_display_name(item_id: String) -> String:
	var db: Variant = _db()
	if db != null:
		return str(db.call("get_item_display_name", item_id))
	return item_id


# Единый источник описания для карточек и подсказок верстака.
func _item_description(item: ItemData) -> String:
	if item == null:
		return ""
	var lines := PackedStringArray()
	for value: String in [item.short_description, item.detailed_description, item.usage_hint]:
		var line: String = value.strip_edges()
		if not line.is_empty() and not lines.has(line):
			lines.append(line)
	return "\n".join(lines)


func _item_tooltip_text(item_id: String, heading: String = "") -> String:
	var title: String = heading if not heading.is_empty() else _item_display_name(item_id)
	var db: Variant = _db()
	if db == null:
		return title
	var item: ItemData = db.call("make_item_data", item_id) as ItemData
	var description: String = _item_description(item)
	return title if description.is_empty() else title + "\n" + description


# ── Карточки крафта ──────────────────────────────────────────

func _render_flashlight(list: VBoxContainer) -> void:
	var db: Variant = _db()
	if db == null or _inv == null or _progression == null:
		return
	var slots: Dictionary = db.get_weapon("flashlight").get("module_slots", {})
	var tier := _progression.get_upgrade_tier("flashlight")
	var header := Label.new()
	header.text = "%s  ·  %d" % [db.t("WB_LAMP_BODY"), mini(tier, slots.size())]
	header.modulate = Color(0.52, 0.92, 0.94)
	list.add_child(header)
	for slot: String in slots:
		var spec: Dictionary = slots[slot]
		var id := _inv.flashlight_id(slot)
		var row := HFlowContainer.new()
		list.add_child(row)
		var title := Label.new()
		var part: String = db.get_item_display_name(id) if not id.is_empty() else db.t("WB_LAMP_STOCK")
		if tier < int(spec.tier):
			part = db.t("WB_LAMP_LOCKED") % int(spec.tier)
		elif not spec.get("active", false):
			part = db.t("WB_LAMP_PENDING")
		title.text = "%s  ·  %s" % [db.t("WB_LAMP_" + slot.to_upper()), part]
		title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(title)
		if tier < int(spec.tier) or not spec.get("active", false):
			title.modulate = Color(0.65, 0.7, 0.75)
			continue
		if not id.is_empty():
			_add_module_button(row, db.t("WB_LAMP_REMOVE"), slot, "")
		var available: Dictionary = {}
		for cells: Array in [_inv.backpack_slots, _inv.belt_slots, _inv.chest_slots]:
			for cell: Dictionary in cells:
				var it: ItemData = cell.get("item")
				if it != null and it.id != id and db.get_item_def(it.id).get("flashlight_slot", "") == slot:
					available[it.id] = it.display_name
		for candidate: String in available:
			_add_module_button(row, "%s · %s" % [db.t("WB_LAMP_INSTALL"), available[candidate]], slot, candidate)
	list.add_child(_make_hint(db.t("WB_LAMP_HELP")))
	list.add_child(HSeparator.new())


func _add_module_button(row: Control, text: String, slot: String, id: String) -> void:
	var button := Button.new()
	button.text = text
	button.focus_mode = Control.FOCUS_NONE
	button.pressed.connect(_change_flashlight_module.bind(slot, id))
	row.add_child(button)


func _change_flashlight_module(slot: String, id: String) -> void:
	if _inv == null or _progression == null or _db() == null:
		return
	var changed := _inv.change_flashlight_module(slot, id, _progression.get_upgrade_tier("flashlight"))
	_status_lbl.text = "" if changed else _db().t("WB_LAMP_FAILED")
	refresh()


func _render_craft_list(list: VBoxContainer, cat: String, empty_text: String) -> void:
	if list == null:
		return
	for ch in list.get_children():
		ch.queue_free()

	if cat == "Фонарь":
		_render_flashlight(list)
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
	var is_bio: bool = str(rec.get("category", "")) == "Био-лаб"
	var st := StyleBoxFlat.new()
	st.bg_color = Color(0.075, 0.14, 0.17, 0.98) if is_bio else Color(0.11, 0.13, 0.17, 0.95)
	st.border_color = Color(0.20, 0.72, 0.78, 0.88) if is_bio else Color(0.28, 0.34, 0.42, 0.8)
	st.set_border_width_all(1)
	st.set_corner_radius_all(6)
	st.set_content_margin_all(10)
	card.add_theme_stylebox_override("panel", st)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	card.add_child(row)

	# Иконка результата: out_item_id из JSON, иначе берём id из фабрики рецепта.
	var out_item_id: String = str(rec.get("out_item_id", ""))
	var out_item: ItemData = null
	if rec.get("make_item") is Callable:
		out_item = (rec["make_item"] as Callable).call() as ItemData
	if out_item_id.is_empty() and out_item != null:
		out_item_id = out_item.id
	var out_count: int = int(rec.get("out_count", 1))
	var out_name: String = str(rec["title"])
	if out_item != null and not out_item.display_name.is_empty():
		out_name = out_item.display_name
	row.add_child(_make_item_icon(out_item_id, 42, out_count, out_name))

	var info := VBoxContainer.new()
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(info)

	var title := Label.new()
	title.text = "%s  [%s]" % [rec["title"], rec["category"]]
	title.add_theme_font_size_override("font_size", 13)
	info.add_child(title)

	# Назначение результата берём из той же базы, что и подсказки.
	var description: String = _item_description(out_item)
	if out_item != null and out_item.item_type == ItemData.ItemType.RATION:
		description = out_item.detailed_description
	if not description.is_empty():
		var desc := Label.new()
		desc.text = description
		desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		desc.add_theme_font_size_override("font_size", 11)
		desc.modulate = Color(0.55, 0.88, 0.92) if is_bio else UITheme.COL_TEXT_MUTED
		info.add_child(desc)

	var can_craft: bool = true
	for ing in rec["ingredients"]:
		var have: int = CraftRecipes.count_item_available(ing["item_id"], _inv, _chest)
		if have < int(ing["count"]):
			can_craft = false
			break
	# Иконки ингредиентов с «есть/нужно» вместо длинной текстовой строки.
	info.add_child(_make_ingredient_chips(rec["ingredients"]))

	var btn := Button.new()
	btn.text = "Создать"
	btn.disabled = not can_craft
	btn.focus_mode = Control.FOCUS_NONE
	btn.pressed.connect(_craft_recipe.bind(rec))
	row.add_child(btn)

	return card


# ── Вкладка «Улучшения»: Бур / Костюм / Сортировщик ──────────

func _make_upgrade_card(title_text: String, bonus_text: String, icon_id: String = "") -> Dictionary:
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

	if not icon_id.is_empty():
		var icon := _make_item_icon(icon_id, 42, 1, title_text)
		icon.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		row.add_child(icon)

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

	# Контейнер стоимости: строку заменяем плашками ингредиентов, когда состав известен.
	var ing_row := HBoxContainer.new()
	ing_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.add_child(ing_row)
	var ing := Label.new()
	ing.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	ing.add_theme_font_size_override("font_size", 11)
	ing_row.add_child(ing)

	var btn := Button.new()
	btn.text = "Улучшить"
	btn.focus_mode = Control.FOCUS_NONE
	row.add_child(btn)

	return {"card": card, "ing": ing, "ing_row": ing_row, "btn": btn, "title": title, "bonus": bonus}


# Меняет текстовую цену апгрейда на плашки вида [иконка 22×22 + есть/нужно].
func _swap_cost_to_chips(card: Dictionary, ingredients: Array) -> void:
	var ing: Label = card["ing"]
	var row: HBoxContainer = card["ing_row"]
	ing.hide()
	row.add_child(_make_ingredient_chips(ingredients))


# Оставляет в карточке текстовый статус вместо цены (МАКС / нет предмета).
func _set_cost_text(card: Dictionary, text: String, col: Color) -> void:
	var ing: Label = card["ing"]
	var row: HBoxContainer = card["ing_row"]
	for ch in row.get_children():
		if ch != ing:
			ch.queue_free()
	ing.text = text
	ing.modulate = col
	ing.visible = true


func _upgrade_bonus_text(upgrade_id: String) -> String:
	if _progression == null:
		return ""
	match upgrade_id:
		"drill":
			return "Скорость бурения x%.2f, расход батареи бура x%.2f" % [_progression.get_drill_speed_mult(), _progression.get_drill_battery_mult()]
		"armor", "suit":
			return "Целостность скафандра: %.0f ед. • шанс пробоины снижен на %.0f%%" % [
				_progression.get_suit_max_integrity(),
				(1.0 - _progression.get_breach_chance_mult()) * 100.0
			]
		"flashlight":
			return "Дальность луча: +%.0f%% • сила свечения: +%.0f%%" % [
				(_progression.get_flashlight_range_mult() - 1.0) * 100.0,
				(_progression.get_flashlight_energy_mult() - 1.0) * 100.0
			]
		"boots":
			return "Снижение урона от лавы: %.0f%%" % [(1.0 - _progression.get_lava_damage_mult()) * 100.0]
		"sorter":
			return "Переработка руды %.1f ед/с" % _progression.get_sorter_speed()
	return ""


func _add_progression_upgrade_card(target: VBoxContainer, upgrade_id: String, title_text: String, icon_id: String, prominent: bool = false) -> void:
	var tier: int = _progression.get_upgrade_tier(upgrade_id)
	var card := _make_upgrade_card(
		"%s — Тир %d/%d" % [title_text, tier, ProgressionManager.MAX_UPGRADE_TIER],
		_upgrade_bonus_text(upgrade_id),
		icon_id
	)
	if prominent:
		var st := StyleBoxFlat.new()
		st.bg_color = Color(0.075, 0.15, 0.18, 0.98)
		st.border_color = Color(0.24, 0.78, 0.82, 0.95)
		st.set_border_width_all(2)
		st.set_corner_radius_all(7)
		st.set_content_margin_all(10)
		(card["card"] as PanelContainer).add_theme_stylebox_override("panel", st)
		(card["title"] as Label).add_theme_font_size_override("font_size", 15)
		(card["bonus"] as Label).add_theme_font_size_override("font_size", 12)

	var btn: Button = card["btn"]
	var rec: Array[Dictionary] = _progression.get_upgrade_recipe(upgrade_id)
	if rec.is_empty():
		_set_cost_text(card, "Максимальный тир достигнут.", Color(0.75, 0.90, 0.75))
		btn.text = "МАКС"
		btn.disabled = true
	else:
		var can: bool = _progression.can_buy_upgrade(upgrade_id, _inv, _chest)
		_swap_cost_to_chips(card, rec)
		btn.disabled = not can
		btn.pressed.connect(_on_buy_upgrade.bind(upgrade_id))
	target.add_child(card["card"])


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

	# Главный блок вкладки: три независимых модуля скафандра.
	var suit_panel := PanelContainer.new()
	var suit_style := StyleBoxFlat.new()
	suit_style.bg_color = Color(0.055, 0.105, 0.14, 0.98)
	suit_style.border_color = Color(0.20, 0.72, 0.78, 1.0)
	suit_style.set_border_width_all(2)
	suit_style.set_corner_radius_all(9)
	suit_style.set_content_margin_all(12)
	suit_panel.add_theme_stylebox_override("panel", suit_style)
	target.add_child(suit_panel)

	var suit_box := VBoxContainer.new()
	suit_box.add_theme_constant_override("separation", 9)
	suit_panel.add_child(suit_box)

	var suit_title := Label.new()
	suit_title.text = "МОДЕРНИЗАЦИЯ СКАФАНДРА"
	suit_title.add_theme_font_size_override("font_size", 18)
	suit_title.modulate = Color(0.48, 0.91, 0.91)
	suit_box.add_child(suit_title)

	var suit_desc := Label.new()
	suit_desc.text = "Основные системы выживания: защита корпуса, освещение и термозащита ног. Каждый модуль прокачивается независимо."
	suit_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	suit_desc.add_theme_font_size_override("font_size", 12)
	suit_desc.modulate = Color(0.76, 0.86, 0.90)
	suit_box.add_child(suit_desc)

	_add_progression_upgrade_card(suit_box, "armor", "Усиление корпуса", "o2_tank", true)
	_add_progression_upgrade_card(suit_box, "flashlight", "Оптика фонаря", "battery", true)
	_add_progression_upgrade_card(suit_box, "boots", "Термостойкие ботинки", "ore_kriolit", true)

	var equipment_title := Label.new()
	equipment_title.text = "МОДИФИКАЦИИ ПРЕДМЕТОВ"
	equipment_title.add_theme_font_size_override("font_size", 16)
	equipment_title.modulate = Color(0.94, 0.77, 0.40)
	target.add_child(equipment_title)

	var equipment_desc := Label.new()
	equipment_desc.text = "Улучшения инструментов и оборудования базы."
	equipment_desc.add_theme_font_size_override("font_size", 11)
	equipment_desc.modulate = UITheme.COL_TEXT_MUTED
	target.add_child(equipment_desc)

	_add_progression_upgrade_card(target, "drill", "Бур-дезинтегратор", "tool_drill")
	_add_progression_upgrade_card(target, "sorter", "Рудный сортировщик", "ore_canister")

	# ── Улучшение надетого рюкзака (+1 ячейка за шаг, макс. +5) ──
	if _inv != null:
		var bp_item: ItemData = _inv.backpack_equip_slot.get("item") as ItemData
		var bp_icon_id: String = bp_item.id if bp_item != null else "backpack_basic"
		if bp_item == null:
			var empty_card := _make_upgrade_card(
				"Расширение рюкзака",
				"Наденьте рюкзак, чтобы добавить ячейки (до +5).",
				bp_icon_id
			)
			_set_cost_text(empty_card, "Рюкзак не надет.", Color(0.75, 0.85, 0.95))
			(empty_card["btn"] as Button).disabled = true
			target.add_child(empty_card["card"])
		else:
			var cur_bonus: int = _inv.get_equipped_backpack_bonus()
			var cur_cap: int = _inv.get_backpack_capacity()
			var bp_card := _make_upgrade_card(
				"Расширение рюкзака (%s) — +%d/%d" % [bp_item.display_name, cur_bonus, InventoryComponent.MAX_BACKPACK_BONUS_SLOTS],
				"Текущая вместимость: %d ячеек. Каждый шаг добавляет +1 ячейку." % cur_cap,
				bp_icon_id
			)
			var btn: Button = bp_card["btn"]
			if not _inv.can_upgrade_equipped_backpack():
				_set_cost_text(bp_card, "Достигнут максимум расширения (+5 ячеек).", Color(0.75, 0.90, 0.75))
				btn.text = "МАКС"
				btn.disabled = true
			else:
				var need_korit: int = 3 + cur_bonus * 2
				var need_chitin: int = 1 + cur_bonus
				var have_k: int = CraftRecipes.count_item_available("ore_korit", _inv, _chest)
				var have_c: int = CraftRecipes.count_item_available("mite_chitin", _inv, _chest)
				var can_bp: bool = have_k >= need_korit and have_c >= need_chitin
				_swap_cost_to_chips(bp_card, [
					{"item_id": "ore_korit", "name": _item_display_name("ore_korit"), "count": need_korit},
					{"item_id": "mite_chitin", "name": _item_display_name("mite_chitin"), "count": need_chitin},
				])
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
			"Каждый уровень: +урон и −вес кирки (макс. +%d)." % pk_max_tier,
			"pickaxe_hatchet"
		)
		var pk_btn: Button = pk_card["btn"]
		if pk.is_empty():
			var owned_lvl: int = _find_pickaxe_level(db)
			if owned_lvl < 0:
				_set_cost_text(pk_card, "Кирка-топорик не найдена", Color(0.75, 0.90, 0.75))
			else:
				_set_cost_text(pk_card, "Максимальный уровень (+%d) — доступны все тиры руд" % pk_max_tier, Color(0.75, 0.90, 0.75))
			pk_btn.text = "МАКС"
			pk_btn.disabled = true
		else:
			var pk_lvl: int = int(pk["level"])
			var next_lvl: int = pk_lvl + 1
			var pk_item: ItemData = _inv.get_slot(str(pk["container"]), int(pk["index"])).get("item") as ItemData
			var cur_stats: Dictionary = InventoryComponent.get_pickaxe_stats(pk_item, {"upgrade_lvl": pk_lvl})
			var next_stats: Dictionary = InventoryComponent.get_pickaxe_stats(pk_item, {"upgrade_lvl": next_lvl})
			(pk_card["title"] as Label).text = "Улучшение кирки-топорика — +%d -> +%d" % [pk_lvl, next_lvl]
			var unlock_lbl: Label = pk_card["bonus"]
			unlock_lbl.text = "Урон: %.1f -> %.1f  |  Вес: %.2f -> %.2f кг\nОткроется: %s" % [
				float(cur_stats["damage"]), float(next_stats["damage"]),
				float(cur_stats["weight"]), float(next_stats["weight"]),
				InventoryComponent.get_pickaxe_tier_unlock_label(next_lvl)
			]
			unlock_lbl.modulate = Color(0.74, 0.82, 0.92)
			var pk_rec: Array[Dictionary] = _get_base_upgrade_recipe("pickaxe_hatchet", next_lvl)
			if pk_rec.is_empty():
				_set_cost_text(pk_card, "Максимальный уровень достигнут.", Color(0.75, 0.90, 0.75))
				pk_btn.text = "МАКС"
				pk_btn.disabled = true
			else:
				var pk_can: bool = true
				for ing in pk_rec:
					if CraftRecipes.count_item_available(ing["item_id"], _inv, _chest) < int(ing["count"]):
						pk_can = false
						break
				_swap_cost_to_chips(pk_card, pk_rec)
				pk_btn.disabled = not pk_can
				pk_btn.pressed.connect(_on_upgrade_pickaxe.bind(str(pk["container"]), int(pk["index"])))
		target.add_child(pk_card["card"])


func _find_pickaxe_level(db: Variant) -> int:
	if _inv == null:
		return -1
	for c_id in ["hand_right", "hand_left", "belt", "chest", "backpack"]:
		var slots: Array = []
		if c_id in InventoryComponent.SINGLE_EQUIP_CONTAINERS:
			slots = [_inv.get_slot(c_id, 0)]
		else:
			slots = _inv._get_array_for_container(c_id)
		for slot in slots:
			if not (slot is Dictionary):
				continue
			var it: ItemData = slot.get("item") as ItemData
			if it != null and it.item_type == ItemData.ItemType.MELEE_PICKAXE:
				return int((slot.get("meta", {}) as Dictionary).get("upgrade_lvl", 0))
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
	if Net.is_client():
		_status_lbl.text = "Это действие доступно хосту."
		return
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
	# Сначала проверяем все ингредиенты, чтобы не списать половину ресурсов.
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
	if Net.is_client():
		_status_lbl.text = "Это действие доступно хосту."
		return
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
	var amounts: Dictionary = RESOURCE_PAYMENT.cost(rec)
	if amounts.is_empty():
		return
	if Net.is_client():
		var request_id: int = Net.request_base_chest_transaction({
			"type": "workbench_craft", "recipe_id": str(rec["id"]),
			"station_key": _station.network_station_key if _station != null else "",
			"revision": Net.base_chest_revision, "personal": RESOURCE_PAYMENT.personal_share(amounts, _inv),
		})
		_status_lbl.text = "Запрос отправлен хосту." if request_id > 0 else "Не удалось отправить крафт."
		refresh()
		return
	var plan: Variant = RESOURCE_PAYMENT.plan(amounts, _inv, _chest)
	if not plan is Array:
		_status_lbl.text = "Недостаточно ресурсов!"
		refresh()
		return
	var make_fn: Callable = rec["make_item"]
	var item: ItemData = make_fn.call() as ItemData
	var meta: Dictionary = (rec.get("out_meta", {}) as Dictionary).duplicate(true)
	var count: int = int(rec.get("out_count", 1))
	if item == null or _inv.get_add_capacity(item, count, meta) < count:
		_status_lbl.text = "Рюкзак переполнен!"
		return
	var spent_shared: bool = false
	for step in plan:
		if step.get("source", "") == "base":
			spent_shared = true
			break
	var checkpoint: SaveManager = null
	var previous_chest: Dictionary = {}
	if Net.mode == Net.MODE_HOST and spent_shared:
		checkpoint = SaveManager.new()
		checkpoint.capture_player_inventory(_inv)
		previous_chest = _chest.get_save_data()
	RESOURCE_PAYMENT.apply(plan, _inv, _chest)
	if checkpoint != null:
		var committed: bool = commit_host_craft_payment.is_valid() and bool(commit_host_craft_payment.call())
		if not committed:
			checkpoint.restore_player_inventory(_inv)
			_chest.slots = SaveManager.deserialize_slot_array(previous_chest.get("slots", []), _chest.get_loot_slot_count())
			checkpoint.free()
			_status_lbl.text = "Не удалось сохранить оплату крафта."
			return
		checkpoint.free()
	_inv.add_item(item, count, meta)
	if spent_shared:
		_chest._update_label()
		_chest.loot_changed.emit()
	_status_lbl.text = "Создано: %s" % rec["title"]
	refresh()


func _repair_pending() -> bool:
	if not Net.is_client():
		return false
	for record: Dictionary in Net.get_unresolved_base_chest_transactions().values():
		var operation: Dictionary = record.get("operation", {})
		if record.get("world_id") == Net.client_chest_world_id and operation.get("type") == "workbench_craft" and operation.get("recipe_id") == CraftRecipes.SUIT_REPAIR_ID:
			return true
	return false


func show_repair_result(accepted: bool) -> void:
	if _survival == null:
		return
	_status_lbl.text = GameDB.t("WB_SUIT_DONE") % _suit_integrity_percent() if accepted else GameDB.t("WB_REPAIR_REJECTED")
	if visible:
		refresh()


func _on_repair_suit() -> void:
	if _survival == null or _inv == null or _repair_pending():
		return
	_play_battery_click()
	if _survival.integrity >= _survival.max_integrity:
		_status_lbl.text = GameDB.t("WB_SUIT_FULL")
		return
	var ingredients: Array[Dictionary] = CraftRecipes.get_suit_repair_ingredients()
	if Net.is_client():
		var amounts: Dictionary = RESOURCE_PAYMENT.cost({"ingredients": ingredients})
		if _station == null or amounts.is_empty() or not RESOURCE_PAYMENT.plan(amounts, _inv, _chest) is Array:
			_status_lbl.text = GameDB.t("WB_REPAIR_UNAVAILABLE")
			return
		var request_id: int = Net.request_base_chest_transaction({
			"type": "workbench_craft", "recipe_id": CraftRecipes.SUIT_REPAIR_ID,
			"station_key": _station.network_station_key, "revision": Net.base_chest_revision,
			"personal": RESOURCE_PAYMENT.personal_share(amounts, _inv),
		})
		_status_lbl.text = GameDB.t("WB_REPAIR_PENDING" if request_id > 0 else "WB_REPAIR_UNAVAILABLE")
		refresh()
		return
	for ing in ingredients:
		if CraftRecipes.count_item_available(ing.item_id, _inv, _chest) < ing.count:
			var name_parts: Array[String] = []
			for item in ingredients:
				name_parts.append("%s ×%d" % [item.item_id, item.count])
			_status_lbl.text = "Недостаточно ресурсов: %s" % ", ".join(name_parts)
			return
	for ing in ingredients:
		CraftRecipes.consume_item(ing.item_id, ing.count, _inv, _chest)
	_survival.repair_suit_step()
	_status_lbl.text = GameDB.t("WB_SUIT_DONE") % _suit_integrity_percent()
	refresh()


func _on_seal_breaches() -> void:
	if _survival == null or (_survival.breaches == 0 and _survival.patch_seconds_left.is_empty()):
		return
	# Личный костюм владельца. Общие ресурсы станции не расходуются.
	_play_battery_click()
	_survival.seal_all_breaches()
	_status_lbl.text = GameDB.t("WB_SEALED")
	refresh()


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
	target.add_child(_make_seal_card())
	target.add_child(_make_repair_cell_card())
	target.add_child(HSeparator.new())
	var damaged: Array[Dictionary] = _inv.get_damaged_items()
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 10)
	var info := Label.new()
	info.text = "Ремонт снаряжения до %d%% прочности" % roundi(
		InventoryComponent.get_repair_limit_ratio() * 100.0
	)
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
		ok_lbl.text = "Снаряжение в инвентаре не требует ремонта."
		ok_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		ok_lbl.modulate = UITheme.COL_GOOD
		target.add_child(ok_lbl)
		return
	for entry in damaged:
		var can_afford: bool = _can_afford_cost(entry["cost"] as Array)
		target.add_child(_make_repair_card(entry, can_afford))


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
		_repair_cell_sub_lbl.text = "Прочность: %d%%  |  Эффективность: %d%%  |  Ремонт не требуется" % [roundi(ratio * 100.0), roundi(eff * 100.0)]
		_repair_cell_sub_lbl.modulate = UITheme.COL_TEXT_MUTED
		_repair_cell_btn.disabled = true
		return
	var affordable: bool = _can_afford_cost(cost)
	_repair_cell_sub_lbl.text = "Прочность: %d%%  |  Эффективность: %d%%  |  Цена: %s" % [roundi(ratio * 100.0), roundi(eff * 100.0), _format_repair_cost(cost)]
	_repair_cell_sub_lbl.modulate = UITheme.COL_TEXT_MUTED if affordable else UITheme.COL_DANGER
	_repair_cell_btn.disabled = not affordable


func _on_repair_cell_pressed() -> void:
	if Net.is_client():
		_status_lbl.text = "Это действие доступно хосту."
		return
	if _station == null or not is_instance_valid(_station) or _inv == null:
		return
	_play_battery_click()
	var msg: String = _station.repair_item_in_repair_slot(_inv, _chest)
	if _status_lbl != null:
		_status_lbl.text = msg
	_refresh_repair_cell()
	refresh()


func _suit_integrity_percent() -> int:
	if _survival == null:
		return 100
	return roundi(_survival.integrity / maxf(_survival.max_integrity, 0.01) * 100.0)


func _make_suit_repair_card() -> PanelContainer:
	var repair_percent: float = CraftRecipes.get_suit_repair_ratio_per_step() * 100.0
	var c: Dictionary = _make_service_card(
		GameDB.t("WB_SUIT_TITLE") % _suit_integrity_percent(),
		GameDB.t("WB_SUIT_DESC") % String.num(repair_percent, 2),
		GameDB.t("WB_SUIT_REPAIR")
	)
	var ingredients: Array[Dictionary] = CraftRecipes.get_suit_repair_ingredients()
	var vb: VBoxContainer = c["vb"]
	vb.add_child(_make_ingredient_chips(ingredients))
	var btn: Button = c["btn"]
	btn.disabled = _survival == null or _survival.integrity >= _survival.max_integrity or not _can_afford_cost(ingredients) or _repair_pending()
	btn.pressed.connect(_on_repair_suit)
	return c["card"] as PanelContainer


func _make_seal_card() -> PanelContainer:
	var breaches: int = _survival.breaches if _survival != null else 0
	var patched: int = _survival.patch_seconds_left.size() if _survival != null else 0
	var c: Dictionary = _make_service_card(
		GameDB.t("WB_SEAL_TITLE") % [breaches, patched],
		GameDB.t("WB_SEAL_DESC"),
		GameDB.t("WB_SEAL")
	)
	var btn: Button = c["btn"]
	btn.disabled = breaches + patched == 0
	btn.pressed.connect(_on_seal_breaches)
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

	var icon_box := _make_item_icon(item.id, 36, 1, item.display_name)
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
	sub.text = "Прочность: %d%%  |  Эффективность: %d%%" % [roundi(ratio * 100.0), roundi(eff * 100.0)]
	sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sub.add_theme_font_size_override("font_size", 11)
	sub.modulate = UITheme.COL_TEXT_MUTED
	vb.add_child(sub)

	# Цена ремонта — иконками: видно, что можно позволить, не читая строку.
	vb.add_child(_make_ingredient_chips(cost))

	var btn := Button.new()
	btn.text = "Починить"
	btn.custom_minimum_size = Vector2(96, 34)
	btn.focus_mode = Control.FOCUS_NONE
	btn.disabled = not can_afford
	btn.pressed.connect(_on_repair_single_pressed.bind(cid, idx))
	hb.add_child(btn)

	return card


func _on_repair_single_pressed(cid: String, idx: int) -> void:
	if Net.is_client():
		_status_lbl.text = "Это действие доступно хосту."
		return
	if _inv == null:
		return
	var sd: Dictionary = _inv.get_slot(cid, idx)
	var item: ItemData = sd.get("item") as ItemData
	if item == null:
		return
	var cost: Array = InventoryComponent.get_repair_cost(sd)
	if cost.is_empty():
		return
	if not _can_afford_cost(cost):
		_status_lbl.text = "Недостаточно ресурсов для ремонта %s" % item.display_name
		return
	for ing in cost:
		CraftRecipes.consume_item(str(ing["item_id"]), int(ing["count"]), _inv, _chest)
	_inv.repair_item_in_slot(cid, idx)
	_play_battery_click()
	_status_lbl.text = "%s отремонтирован до %d%% прочности" % [
		item.display_name, roundi(InventoryComponent.get_durability_ratio(sd) * 100.0)
	]
	refresh()


func _on_repair_all_pressed() -> void:
	if Net.is_client():
		_status_lbl.text = "Это действие доступно хосту."
		return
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
		refresh()
