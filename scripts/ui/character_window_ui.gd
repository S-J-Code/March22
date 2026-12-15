class_name CharacterWindowUI extends DraggableWindow
# Окно диггера: «Инвентарь» (3D-превью, нагрудные карманы, пояс 1+4,
# динамический рюкзак-контейнер) и «Характеристики» (XP + 4 стата).

signal closed()
signal slot_hovered(slot_data: Dictionary, is_loot: bool)
signal slot_unhovered()
signal slot_context_requested(context: Dictionary, screen_pos: Vector2)

var _preview_viewport: SubViewport
var _preview_root: Node3D
var _preview_model: PlayerModelRig


var inventory: InventoryComponent = null
var survival: SuitSurvivalComponent = null
var stats: PlayerStatsComponent = null

var _fixed_slot_uis: Array[InventorySlotUI] = []
var _bp_slot_uis: Array[InventorySlotUI] = []
var _bp_grid: GridContainer
var _bp_title_lbl: Label
var _bp_empty_lbl: Label
var _last_bp_cap: int = -1
# Отложенное/схлопнутое обновление: см. _refresh_all().
var _refresh_pending: bool = false
var _refresh_queued: bool = false

# Параметры и статус
var _int_lbl: Label
var _sta_lbl: Label
var _food_water_lbl: Label
var _weight_card: PanelContainer
var _weight_lbl: Label
var _weight_bar: ProgressBar

# Характеристики и XP
var tabs: TabContainer
var _xp_lbl: Label
var _xp_total_lbl: Label
var _xp_hint_lbl: Label
var _stat_rows: Dictionary = {}

const STAT_IDS: PackedStringArray = ["strength", "agility", "endurance", "engineering"]


func _init() -> void:
	window_id = "character_window"
	window_title = "Диггер — Инвентарь и характеристики"
	super._init()
	UITheme.apply_to(self)
	visible = false
	custom_minimum_size = Vector2.ZERO
	_build_layout()


func open_window() -> void:
	super.open_window()
	call_deferred("_fit_compact")
	# Полное обновление, отложенное пока окно было скрыто, делаем один раз
	# в момент открытия — до этого сотни сигналов копились в одном флаге.
	_ensure_preview_model()
	if _refresh_pending:
		_refresh_pending = false
		_do_refresh_all()


func _fit_compact() -> void:
	if not is_inside_tree():
		return
	size = Vector2.ZERO
	reset_size()
	_clamp_to_viewport()


func close_window() -> void:
	InventorySlotUI.hovered_slot = {}
	super.close_window()
	closed.emit()


func _input(event: InputEvent) -> void:
	if not visible or inventory == null:
		return
	if not (event is InputEventKey) or not event.pressed or event.echo:
		return
	var hov: Dictionary = InventorySlotUI.hovered_slot
	if hov.is_empty():
		return
	var hb_idx: int = -1
	match event.physical_keycode:
		KEY_1: hb_idx = 0
		KEY_2: hb_idx = 1
		KEY_3: hb_idx = 2
		KEY_4: hb_idx = 3
		KEY_5: hb_idx = 4
		KEY_6: hb_idx = 5
		KEY_7: hb_idx = 6
		KEY_8: hb_idx = 7
		KEY_9: hb_idx = 8
	if hb_idx != -1:
		inventory.set_hotbar_link_ref(hb_idx, str(hov["container"]), int(hov["index"]))
		get_viewport().set_input_as_handled()


func _build_layout() -> void:
	tabs = TabContainer.new()
	tabs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	content_box.add_child(tabs)

	var inv_tab := MarginContainer.new()
	inv_tab.name = "Инвентарь"
	inv_tab.add_theme_constant_override("margin_left", 6)
	inv_tab.add_theme_constant_override("margin_right", 6)
	inv_tab.add_theme_constant_override("margin_top", 8)
	inv_tab.add_theme_constant_override("margin_bottom", 8)
	tabs.add_child(inv_tab)
	_build_inventory_tab(inv_tab)

	var st_tab := MarginContainer.new()
	st_tab.name = "Характеристики"
	st_tab.add_theme_constant_override("margin_left", 6)
	st_tab.add_theme_constant_override("margin_right", 6)
	st_tab.add_theme_constant_override("margin_top", 8)
	st_tab.add_theme_constant_override("margin_bottom", 8)
	tabs.add_child(st_tab)
	_build_stats_tab(st_tab)


# ══════════════════════════════════════════════════════════════
#  Вкладка 1 — Инвентарь
# ══════════════════════════════════════════════════════════════
func _build_inventory_tab(host: MarginContainer) -> void:
	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", 12)
	host.add_child(cols)

	# ── Левая колонка: кукла + состояние + вес ──
	var col_left := VBoxContainer.new()
	col_left.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	col_left.add_theme_constant_override("separation", 8)
	cols.add_child(col_left)

	var doll_card := _make_card("СНАРЯЖЕНИЕ КОСТЮМА")
	col_left.add_child(doll_card["panel"])
	var doll_row := HBoxContainer.new()
	doll_row.alignment = BoxContainer.ALIGNMENT_CENTER
	doll_row.add_theme_constant_override("separation", 8)
	doll_card["box"].add_child(doll_row)

	var left_slots := VBoxContainer.new()
	left_slots.alignment = BoxContainer.ALIGNMENT_CENTER
	left_slots.add_theme_constant_override("separation", 10)
	doll_row.add_child(left_slots)
	_add_equip_tile(left_slots, "ore_canister", "Канистра руды")
	_add_equip_tile(left_slots, "slag_canister", "Бак шлака")
	_add_equip_tile(left_slots, "hand_right", "Прав. рука")

	var pic_frame := PanelContainer.new()
	pic_frame.custom_minimum_size = Vector2(168, 256)
	pic_frame.add_theme_stylebox_override("panel", UITheme.make_box(Color(0.06, 0.07, 0.10, 0.85), UITheme.COL_BORDER, 1, 6, 4, 4))
	doll_row.add_child(pic_frame)

	_build_preview(pic_frame)

	var right_slots := VBoxContainer.new()
	right_slots.alignment = BoxContainer.ALIGNMENT_CENTER
	right_slots.add_theme_constant_override("separation", 10)
	doll_row.add_child(right_slots)
	_add_equip_tile(right_slots, "backpack_equip", "Рюкзак")
	_add_equip_tile(right_slots, "o2_tank", "Баллон O2")
	_add_equip_tile(right_slots, "hand_left", "Лев. рука")

	var vitals_card := _make_card("СОСТОЯНИЕ ДИГГЕРА")
	col_left.add_child(vitals_card["panel"])
	var vb: VBoxContainer = vitals_card["box"]
	_int_lbl = _add_info_line(vb, "Костюм: 100 / 100%  •  Пробоины: 0")
	_sta_lbl = _add_info_line(vb, "Энергия бега: 100 / 100")
	_food_water_lbl = _add_info_line(vb, "Еда: 100%  •  Вода: 100%")

	_weight_card = PanelContainer.new()
	_weight_card.mouse_filter = Control.MOUSE_FILTER_STOP
	_weight_card.add_theme_stylebox_override("panel", UITheme.make_box(UITheme.COL_BG_CARD, UITheme.COL_BORDER, 1, 7, 12, 8))
	vb.add_child(_weight_card)

	var wbox := VBoxContainer.new()
	wbox.add_theme_constant_override("separation", 4)
	wbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_weight_card.add_child(wbox)

	_weight_lbl = Label.new()
	_weight_lbl.text = "Вес: 0.0 / 20.0 кг — Норма"
	_weight_lbl.add_theme_font_size_override("font_size", 13)
	_weight_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	wbox.add_child(_weight_lbl)

	_weight_bar = ProgressBar.new()
	_weight_bar.custom_minimum_size = Vector2(0, 10)
	_weight_bar.max_value = 150.0
	_weight_bar.show_percentage = false
	_weight_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	wbox.add_child(_weight_bar)

	# ── Правая колонка: нагрудные карманы, пояс, динамический рюкзак ──
	var col_right := VBoxContainer.new()
	col_right.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	col_right.custom_minimum_size = Vector2(354, 0)
	col_right.add_theme_constant_override("separation", 8)
	cols.add_child(col_right)

	var chest_card := _make_card("НАГРУДНЫЕ КАРМАНЫ (2)")
	col_right.add_child(chest_card["panel"])
	var chest_row := HBoxContainer.new()
	chest_row.add_theme_constant_override("separation", 8)
	chest_card["box"].add_child(chest_row)
	for i in range(InventoryComponent.CHEST_SIZE):
		chest_row.add_child(_create_fixed_slot("chest", i))

	var belt_card := _make_card("ПОЯС (АККУМУЛЯТОР + 4 СЛОТА)")
	col_right.add_child(belt_card["panel"])
	var belt_row := HBoxContainer.new()
	belt_row.add_theme_constant_override("separation", 8)
	belt_card["box"].add_child(belt_row)

	var bat_wrap := VBoxContainer.new()
	bat_wrap.alignment = BoxContainer.ALIGNMENT_CENTER
	bat_wrap.add_theme_constant_override("separation", 2)
	belt_row.add_child(bat_wrap)
	var bat_slot := _create_fixed_slot("battery", 0)
	bat_slot.set_accent_highlight(true)
	bat_wrap.add_child(bat_slot)
	var bat_cap := Label.new()
	bat_cap.text = "Аккум."
	bat_cap.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	bat_cap.add_theme_font_size_override("font_size", 10)
	bat_cap.modulate = Color(1.0, 0.85, 0.25)
	bat_wrap.add_child(bat_cap)

	belt_row.add_child(VSeparator.new())

	for i in range(InventoryComponent.BELT_SIZE):
		var wrap := VBoxContainer.new()
		wrap.alignment = BoxContainer.ALIGNMENT_CENTER
		wrap.add_theme_constant_override("separation", 2)
		belt_row.add_child(wrap)
		wrap.add_child(_create_fixed_slot("belt", i))
		var sp := Label.new()
		sp.text = " "
		sp.add_theme_font_size_override("font_size", 10)
		wrap.add_child(sp)

	var bp_card := _make_card("РЮКЗАК (0 СЛОТОВ)")
	bp_card["panel"].size_flags_vertical = Control.SIZE_EXPAND_FILL
	col_right.add_child(bp_card["panel"])
	_bp_title_lbl = bp_card["title"]

	_bp_empty_lbl = Label.new()
	_bp_empty_lbl.text = "Рюкзак не надет. Поместите рюкзак в слот справа от диггера."
	_bp_empty_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_bp_empty_lbl.modulate = UITheme.COL_TEXT_MUTED
	_bp_empty_lbl.visible = false
	bp_card["box"].add_child(_bp_empty_lbl)

	var bp_scroll := ScrollContainer.new()
	bp_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	bp_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	bp_scroll.custom_minimum_size = Vector2(326, 184)
	bp_card["box"].add_child(bp_scroll)

	_bp_grid = GridContainer.new()
	_bp_grid.columns = 5
	_bp_grid.add_theme_constant_override("h_separation", 6)
	_bp_grid.add_theme_constant_override("v_separation", 6)
	bp_scroll.add_child(_bp_grid)


func _build_preview(frame: PanelContainer) -> void:
	frame.mouse_filter = Control.MOUSE_FILTER_STOP
	frame.mouse_default_cursor_shape = Control.CURSOR_DRAG
	frame.gui_input.connect(_on_preview_input)
	var container := SubViewportContainer.new()
	container.stretch = true
	container.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frame.add_child(container)
	_preview_viewport = SubViewport.new()
	_preview_viewport.own_world_3d = true
	_preview_viewport.transparent_bg = false
	_preview_viewport.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	container.add_child(_preview_viewport)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.045, 0.055, 0.075)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.65, 0.72, 0.82)
	env.ambient_light_energy = 0.8
	var world_env := WorldEnvironment.new()
	world_env.environment = env
	_preview_viewport.add_child(world_env)
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-30, 145, 0)
	light.light_energy = 1.4
	_preview_viewport.add_child(light)
	_preview_root = Node3D.new()
	_preview_viewport.add_child(_preview_root)
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 2.2
	camera.position = Vector3(0.0, 0.9, -4.0)
	camera.transform = Transform3D(Basis.IDENTITY, camera.position).looking_at(Vector3(0.0, 0.9, 0.0), Vector3.UP)
	_preview_viewport.add_child(camera)


func _ensure_preview_model() -> void:
	if _preview_model != null or DisplayServer.get_name() == "headless":
		return
	_preview_model = PlayerModelRigGLB.new()
	_preview_root.add_child(_preview_model)
	_preview_model.set_equipped_tool(PlayerModelRig.EquippedTool.NONE)


func _on_preview_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and event.button_mask & MOUSE_BUTTON_MASK_LEFT:
		_preview_root.rotate_y(event.relative.x * 0.012)
		accept_event()


# ══════════════════════════════════════════════════════════════
#  Вкладка 2 — Характеристики
# ══════════════════════════════════════════════════════════════
func _build_stats_tab(host: MarginContainer) -> void:
	var root_box := VBoxContainer.new()
	root_box.add_theme_constant_override("separation", 10)
	host.add_child(root_box)

	var xp_card := _make_card("ОПЫТ (XP)")
	root_box.add_child(xp_card["panel"])
	var xb: VBoxContainer = xp_card["box"]

	_xp_lbl = Label.new()
	_xp_lbl.text = "Свободный опыт: 0 XP"
	_xp_lbl.modulate = UITheme.COL_ACCENT
	_xp_lbl.add_theme_font_size_override("font_size", 18)
	xb.add_child(_xp_lbl)

	_xp_total_lbl = Label.new()
	_xp_total_lbl.text = "Всего заработано: 0 XP"
	_xp_total_lbl.add_theme_font_size_override("font_size", 14)
	_xp_total_lbl.modulate = UITheme.COL_TEXT
	xb.add_child(_xp_total_lbl)

	_xp_hint_lbl = Label.new()
	_xp_hint_lbl.text = "Источники XP: копка породы, добыча руды и убийство врагов в шахте."
	_xp_hint_lbl.add_theme_font_size_override("font_size", 12)
	_xp_hint_lbl.modulate = UITheme.COL_TEXT_MUTED
	xb.add_child(_xp_hint_lbl)

	var grid := GridContainer.new()
	grid.columns = 2
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 10)
	root_box.add_child(grid)

	_add_stat_card(grid, "strength", "Сила", "Лимит веса (+3 кг), дальность броска (+10%) и смягчение штрафов перегруза (-8%).")
	_add_stat_card(grid, "agility", "Ловкость", "Скорость (+3.5%), экономия стамины/еды/воды/O2 при беге (-5%) и шанс крита (+2.5%, урон x2).")
	_add_stat_card(grid, "endurance", "Выносливость", "Запас стамины (+15), регенерация стамины (+8%) и базовый расход еды/воды/O2 (-4%).")
	_add_stat_card(grid, "engineering", "Инженерия", "Скорость бурения (+6%) и экономия заряда батареи (-4%).")


func _add_stat_card(parent: GridContainer, stat_id: String, title: String, tip: String) -> void:
	var card := _make_card(title.to_upper())
	card["panel"].size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card["panel"].tooltip_text = tip
	parent.add_child(card["panel"])
	var box: VBoxContainer = card["box"]

	var lvl_lbl := Label.new()
	lvl_lbl.text = "%s: 1" % title
	lvl_lbl.add_theme_font_size_override("font_size", 15)
	lvl_lbl.modulate = UITheme.COL_TEXT
	box.add_child(lvl_lbl)

	var effect_lbl := Label.new()
	effect_lbl.text = "—"
	effect_lbl.add_theme_font_size_override("font_size", 12)
	effect_lbl.modulate = UITheme.COL_TEXT_MUTED
	effect_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	effect_lbl.custom_minimum_size = Vector2(310, 34)
	box.add_child(effect_lbl)

	var next_lbl := Label.new()
	next_lbl.text = "—"
	next_lbl.add_theme_font_size_override("font_size", 12)
	next_lbl.modulate = UITheme.COL_GOOD
	next_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	next_lbl.custom_minimum_size = Vector2(310, 34)
	box.add_child(next_lbl)

	var btn := Button.new()
	btn.text = "Улучшить (+1) — 50 XP"
	btn.custom_minimum_size = Vector2(0, 28)
	btn.focus_mode = Control.FOCUS_NONE
	btn.tooltip_text = tip
	btn.pressed.connect(func():
		if stats and stats.upgrade_stat(stat_id):
			_refresh_all()
	)
	box.add_child(btn)

	_stat_rows[stat_id] = {
		"lvl_lbl": lvl_lbl, "effect_lbl": effect_lbl, "next_lbl": next_lbl, "btn": btn, "title": title,
	}


func _make_card(title_text: String) -> Dictionary:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", UITheme.make_box(Color(0.075, 0.09, 0.115, 0.98), Color(0.24, 0.30, 0.38, 0.95), 1, 5, 12, 10))
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	panel.add_child(box)

	var lbl := Label.new()
	lbl.text = title_text
	lbl.add_theme_font_size_override("font_size", 12)
	lbl.modulate = UITheme.COL_ACCENT
	box.add_child(lbl)

	return {"panel": panel, "box": box, "title": lbl}


func _add_info_line(parent: VBoxContainer, text: String) -> Label:
	var lbl := Label.new()
	lbl.text = text
	lbl.add_theme_font_size_override("font_size", 13)
	parent.add_child(lbl)
	return lbl


func _add_equip_tile(parent: VBoxContainer, container_id: String, caption: String) -> void:
	var tile := VBoxContainer.new()
	tile.alignment = BoxContainer.ALIGNMENT_CENTER
	tile.add_theme_constant_override("separation", 3)
	tile.custom_minimum_size = Vector2(82, 78)
	parent.add_child(tile)

	var center := CenterContainer.new()
	tile.add_child(center)
	center.add_child(_create_fixed_slot(container_id, 0))

	var lbl := Label.new()
	lbl.text = caption
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.add_theme_font_size_override("font_size", 11)
	lbl.modulate = UITheme.COL_TEXT_MUTED
	tile.add_child(lbl)


func _create_fixed_slot(container_id: String, idx: int) -> InventorySlotUI:
	var s := _make_slot_ui(container_id, idx)
	_fixed_slot_uis.append(s)
	return s


func _make_slot_ui(container_id: String, idx: int) -> InventorySlotUI:
	var s := InventorySlotUI.new()
	s.setup(container_id, idx, inventory)
	s.slot_hovered.connect(func(sd: Dictionary, is_l: bool): slot_hovered.emit(sd, is_l))
	s.slot_unhovered.connect(func(): slot_unhovered.emit())
	s.slot_right_clicked.connect(func(ctx: Dictionary, pos: Vector2): slot_context_requested.emit(ctx, pos))
	return s


func _rebuild_backpack_grid_if_needed() -> void:
	var cap: int = inventory.get_backpack_capacity() if inventory != null else 0
	if cap == _last_bp_cap:
		return
	_last_bp_cap = cap
	for s in _bp_slot_uis:
		s.queue_free()
	_bp_slot_uis.clear()

	if _bp_title_lbl:
		var bonus: int = inventory.get_equipped_backpack_bonus() if inventory != null else 0
		var suffix: String = " (+%d ур.)" % bonus if bonus > 0 else ""
		_bp_title_lbl.text = "РЮКЗАК (%d СЛОТОВ%s)" % [cap, suffix]

	if _bp_empty_lbl:
		_bp_empty_lbl.visible = (cap <= 0)
	if _bp_grid:
		_bp_grid.visible = (cap > 0)
		for i in range(cap):
			var s := _make_slot_ui("backpack", i)
			_bp_grid.add_child(s)
			_bp_slot_uis.append(s)


func bind_inventory(inv: InventoryComponent) -> void:
	inventory = inv
	for s in _fixed_slot_uis:
		s.inventory = inv
	_last_bp_cap = -1
	if not inventory.inventory_changed.is_connected(_refresh_all):
		inventory.inventory_changed.connect(_refresh_all)
	if not inventory.canisters_changed.is_connected(_on_canisters_changed):
		inventory.canisters_changed.connect(_on_canisters_changed)
	_refresh_all()


func bind_survival(surv: SuitSurvivalComponent) -> void:
	survival = surv
	if not survival.stats_changed.is_connected(_refresh_all):
		survival.stats_changed.connect(_refresh_all)
	_refresh_all()


func bind_stats(st: PlayerStatsComponent) -> void:
	stats = st
	if stats == null:
		return
	if not stats.stats_changed.is_connected(_on_stats_changed):
		stats.stats_changed.connect(_on_stats_changed)
	_refresh_all()


# Статы изменились (апгрейд, перезагрузка сейв-данных): кэш строк сбрасываем,
# чтобы не показать устаревший текст эффекта/следующего уровня.
func _on_stats_changed() -> void:
	clear_stat_text_cache()
	_refresh_all()


func _on_canisters_changed(_ore: Vector2, _slag: Vector2) -> void:
	_refresh_all()


# Точка входа для всех сигналов инвентаря/статов/костюма.
# Окно скрыто большую часть игры: копание руды и бой сыпят
# inventory_changed / stats_changed десятки раз за кадр, и раньше каждый
# сигнал перестраивал все слоты и подписи. Теперь:
#  • скрытое окно — только ставим флаг, обновление делается при открытии;
#  • видимое — не чаще одного раза за кадр, остальные сигналы схлопываются.
func _refresh_all() -> void:
	if not visible:
		_refresh_pending = true
		return
	if _refresh_queued:
		return
	_refresh_queued = true
	call_deferred("_flush_refresh")


func _flush_refresh() -> void:
	_refresh_queued = false
	if not visible:
		_refresh_pending = true
		return
	_do_refresh_all()


func _do_refresh_all() -> void:
	_rebuild_backpack_grid_if_needed()
	for s in _fixed_slot_uis:
		s.refresh()
	for s in _bp_slot_uis:
		s.refresh()

	if survival:
		_int_lbl.text = "Костюм: %.0f / %.0f%%  •  Пробоины: %d" % [survival.integrity, survival.max_integrity, survival.breaches]
		_int_lbl.modulate = UITheme.COL_DANGER if survival.breaches > 0 or survival.integrity < 35.0 else UITheme.COL_TEXT
		_sta_lbl.text = "Энергия бега: %.0f / %.0f" % [survival.stamina, survival.max_stamina]
		_food_water_lbl.text = "Еда: %.0f%%  •  Вода: %.0f%%" % [survival.food, survival.water]

	var total_w: float = inventory.get_total_weight() if inventory else 0.0
	var enc: Dictionary = stats.get_encumbrance_info(total_w) if stats else {
		"tier": 0, "name": "Норма", "ratio": total_w / 20.0, "limit": 20.0,
		"color": UITheme.COL_GOOD, "tooltip": "Вес: %.1f / 20.0 кг" % total_w
	}
	_weight_lbl.text = "Вес: %.1f / %.1f кг — %s" % [total_w, float(enc["limit"]), str(enc["name"])]
	_weight_lbl.modulate = enc["color"] as Color
	_weight_bar.value = clampf(float(enc["ratio"]) * 100.0, 0.0, 150.0)
	_weight_bar.modulate = enc["color"] as Color
	_weight_card.tooltip_text = str(enc["tooltip"])

	if stats:
		_xp_lbl.text = "Свободный опыт: %d XP" % stats.xp
		_xp_total_lbl.text = "Всего заработано: %d XP" % stats.total_xp_earned
		for stat_id in _stat_rows.keys():
			var row: Dictionary = _stat_rows[stat_id]
			var lvl: int = stats.get_stat_level(stat_id)
			var cost: int = stats.get_upgrade_cost(stat_id)
			var title: String = str(row["title"])
			var effective: int = stats.get_effective_stat_level(stat_id)
			(row["lvl_lbl"] as Label).text = ("%s: %d (+%d)" % [title, lvl, effective - lvl]) if effective > lvl else ("%s: %d" % [title, lvl])
			(row["effect_lbl"] as Label).text = _cached_stat_text(0, stat_id, effective)
			(row["next_lbl"] as Label).text = _cached_stat_text(1, stat_id, effective)
			var btn: Button = row["btn"] as Button
			btn.text = "Улучшить (+1) — %d XP" % cost
			btn.disabled = not stats.can_upgrade(stat_id)


# Строки эффекта и «следующего уровня» зависят только от (stat_id, level):
# при каждом обновлении окна они собирались заново и дёргали десятки
# db_rpg_val на строку. Кэш живёт на процесс и переживает закрытие окна.
static var _stat_text_cache: Dictionary = {}


static func clear_stat_text_cache() -> void:
	_stat_text_cache.clear()


static func _cached_stat_text(kind: int, stat_id: String, lvl: int) -> String:
	var key: String = "%d|%s|%d" % [kind, stat_id, lvl]
	var hit: Variant = _stat_text_cache.get(key)
	if hit != null:
		return hit as String
	var out: String = _stat_effect_text(stat_id, lvl) if kind == 0 else _stat_next_text(stat_id, lvl)
	_stat_text_cache[key] = out
	return out


static func _stat_effect_text(stat_id: String, lvl: int) -> String:
	var steps: int = maxi(0, lvl - 1)
	# Коэффициенты берём из GameDB (источник правды), константы — только фолбэк
	var base_w: float = PlayerStatsComponent.db_rpg_val("base_weight_limit", PlayerStatsComponent.BASE_WEIGHT_LIMIT)
	var per_str: float = PlayerStatsComponent.db_rpg_val("weight_per_str", PlayerStatsComponent.WEIGHT_PER_STR)
	var agi_speed: float = PlayerStatsComponent.db_rpg_val("agi_speed_bonus_per_lvl", 0.01) * 100.0
	var agi_sprint: float = PlayerStatsComponent.db_rpg_val("agi_sprint_cost_reduction_per_lvl", 0.02) * 100.0
	var crit_agi: float = PlayerStatsComponent.db_rpg_val("crit_chance_per_agi", 0.01)
	var crit_max: float = PlayerStatsComponent.db_rpg_val("crit_chance_max", PlayerStatsComponent.CRIT_CHANCE_MAX)
	var base_st: float = PlayerStatsComponent.db_rpg_val("base_stamina", PlayerStatsComponent.BASE_STAMINA)
	var per_end: float = PlayerStatsComponent.db_rpg_val("stamina_per_end", PlayerStatsComponent.STAMINA_PER_END)
	var end_regen: float = PlayerStatsComponent.db_rpg_val("end_stamina_regen_per_lvl", 0.05) * 100.0
	var end_drain: float = PlayerStatsComponent.db_rpg_val("end_survival_drain_reduction_per_lvl", 0.02) * 100.0
	var eng_dig: float = PlayerStatsComponent.db_rpg_val("eng_dig_speed_per_lvl", 0.05) * 100.0
	var eng_bat: float = PlayerStatsComponent.db_rpg_val("eng_battery_reduction_per_lvl", 0.02) * 100.0
	match stat_id:
		"strength":
			var limit: float = base_w + float(steps) * per_str
			return "Лимит веса: %.1f кг | Дальность броска: +%d%% | Штраф перегруза: -%d%%" % [limit, roundi(float(steps) * PlayerStatsComponent.db_rpg_val("str_throw_bonus_per_lvl", 0.05) * 100.0), mini(56, steps * 8)]
		"agility":
			return "Скорость: +%.1f%% | Расход при беге: -%d%% | Шанс крита: %.1f%%" % [
				float(steps) * agi_speed, mini(50, roundi(float(steps) * agi_sprint)),
				minf(crit_max, float(steps) * crit_agi) * 100.0]
		"endurance":
			var stam: float = base_st + float(steps) * per_end
			return "Запас стамины: %.0f | Реген стамины: +%d%% | Базовый расход: -%d%%" % [stam, roundi(float(steps) * end_regen), mini(45, roundi(float(steps) * end_drain))]
		"engineering":
			return "Скорость бура: +%d%% | Расход батареи: -%d%%" % [roundi(float(steps) * eng_dig), mini(45, roundi(float(steps) * eng_bat))]
	return ""


static func _stat_next_text(stat_id: String, lvl: int) -> String:
	var d: int = maxi(0, lvl - 1)
	var per_str: float = PlayerStatsComponent.db_rpg_val("weight_per_str", PlayerStatsComponent.WEIGHT_PER_STR)
	var crit_agi: float = PlayerStatsComponent.db_rpg_val("crit_chance_per_agi", 0.01)
	var crit_max: float = PlayerStatsComponent.db_rpg_val("crit_chance_max", PlayerStatsComponent.CRIT_CHANCE_MAX)
	match stat_id:
		"strength":
			return "След. уровень (+1): +%.1f кг веса, +%d%% дальность броска, -%d%% к штрафам" % [
				per_str, roundi(PlayerStatsComponent.db_rpg_val("str_throw_bonus_per_lvl", 0.05) * 100.0), 8 if d < 7 else 0]
		"agility":
			var d_crit: float = 0.0 if d >= int(crit_max / maxf(crit_agi, 0.0001)) else crit_agi * 100.0
			return "След. уровень (+1): +%.1f%% скорость, -%d%% расход при беге, +%.1f%% шанс крита" % [
				PlayerStatsComponent.db_rpg_val("agi_speed_bonus_per_lvl", 0.01) * 100.0, 5 if d < 10 else 0, d_crit]
		"endurance":
			return "След. уровень (+1): +%.0f стамины, +%d%% реген, -%d%% базовый расход" % [
				PlayerStatsComponent.db_rpg_val("stamina_per_end", PlayerStatsComponent.STAMINA_PER_END),
				roundi(PlayerStatsComponent.db_rpg_val("end_stamina_regen_per_lvl", 0.05) * 100.0), 4 if d < 11 else 0]
		"engineering":
			return "След. уровень (+1): +%d%% скорость бура, -%d%% расход батареи" % [
				roundi(PlayerStatsComponent.db_rpg_val("eng_dig_speed_per_lvl", 0.05) * 100.0), 4 if d < 11 else 0]
	return ""


func show_stats_tab() -> void:
	if tabs:
		tabs.current_tab = 1


func show_inventory_tab() -> void:
	if tabs:
		tabs.current_tab = 0
