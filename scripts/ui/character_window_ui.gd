class_name CharacterWindowUI extends DraggableWindow
# Окно диггера: «Инвентарь» (3D-превью, нагрудные карманы, пояс 1+4,
# динамический рюкзак-контейнер) и «Таланты» (XP и специализация).

signal closed()
signal slot_hovered(slot_data: Dictionary, is_loot: bool)
signal slot_unhovered()
signal slot_context_requested(context: Dictionary, screen_pos: Vector2)

var _preview_viewport: SubViewport
var _preview_root: Node3D
var _preview_model: PlayerModelRig
var oxygen_service_pose: Callable
var _preview_oxygen_recovery: float = 0.0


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
var _suit_row: Dictionary
var _breach_row: Dictionary
var _food_row: Dictionary
var _water_row: Dictionary
var _breach_pips: Array[Panel] = []
var _weight_card: PanelContainer
var _weight_lbl: Label
var _weight_bar: ProgressBar

# Характеристики и XP
var tabs: TabContainer
var talent_panel := preload("res://scripts/ui/talent_panel.gd").new()


func _init() -> void:
	window_id = "character_window"
	window_title = GameDB.t("TAL_TITLE")
	super._init()
	UITheme.apply_to(self)
	visible = false
	custom_minimum_size = Vector2.ZERO
	_build_layout()


func open_window() -> void:
	talent_panel.reset()
	# При каждом открытии начинаем с вкладки «Инвентарь», не запоминая последнюю.
	if tabs != null:
		tabs.current_tab = 0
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
	fit_to_content()
	_recenter_if_auto()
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
	tabs.use_hidden_tabs_for_min_size = false
	tabs.tab_changed.connect(func(_index: int) -> void: _fit_compact.call_deferred())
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
	st_tab.name = GameDB.t("TAL_TAB", "Таланты")
	st_tab.add_theme_constant_override("margin_left", 6)
	st_tab.add_theme_constant_override("margin_right", 6)
	st_tab.add_theme_constant_override("margin_top", 6)
	st_tab.add_theme_constant_override("margin_bottom", 6)
	tabs.add_child(st_tab)
	_build_stats_tab(st_tab)
	minimum_size_changed.connect(_refit_talents, CONNECT_DEFERRED)
	GameDB.locale_changed.connect(_localize_tabs)
	_localize_tabs(GameDB.current_locale)


func _refit_talents() -> void:
	if is_visible_in_tree() and talent_panel.is_visible_in_tree():
		fit_to_content()
		_clamp_to_viewport()


func _localize_tabs(_locale: String) -> void:
	set_title(GameDB.t("TAL_TITLE"))
	tabs.set_tab_title(0, GameDB.t("TAL_INVENTORY"))
	tabs.set_tab_title(1, GameDB.t("TAL_TAB"))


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
	vb.add_theme_constant_override("separation", 6)
	_suit_row = _make_stat_row(vb, "🛡", "Костюм", Color("7be6a0"), 100.0,
		"Целостность костюма. Ниже 35% резко растёт риск пробоин.")
	_breach_row = _make_breach_row(vb)
	_food_row = _make_stat_row(vb, "🍖", "Еда", Color(0.95, 0.65, 0.25), 100.0,
		"Сытость. Ниже порога — штраф к скорости и повышенный расход O₂.")
	_water_row = _make_stat_row(vb, "💧", "Вода", Color("54d7ff"), 100.0,
		"Гидратация. Ниже порога — штраф к скорости и повышенный расход O₂.")

	_weight_card = PanelContainer.new()
	_weight_card.mouse_filter = Control.MOUSE_FILTER_STOP
	_weight_card.add_theme_stylebox_override("panel", UITheme.make_box(UITheme.COL_BG_CARD, UITheme.COL_BORDER, 1, 7, 12, 8))
	vb.add_child(_weight_card)

	var wbox := VBoxContainer.new()
	wbox.add_theme_constant_override("separation", 4)
	wbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_weight_card.add_child(wbox)

	var wrow := HBoxContainer.new()
	wrow.add_theme_constant_override("separation", 6)
	wrow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	wbox.add_child(wrow)

	var wicon := Label.new()
	wicon.text = "⚖"
	wicon.add_theme_font_size_override("font_size", 15)
	wicon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	wrow.add_child(wicon)

	_weight_lbl = Label.new()
	_weight_lbl.text = "Вес: 0.0 / 20.0 кг — Норма"
	_weight_lbl.add_theme_font_size_override("font_size", 13)
	_weight_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_weight_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	wrow.add_child(_weight_lbl)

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
	_preview_model = preload("res://scenes/player_model_rig.tscn").instantiate() as PlayerModelRigGLB
	_preview_root.add_child(_preview_model)
	_preview_model.set_equipped_tool(PlayerModelRig.EquippedTool.NONE)


func _process(delta: float) -> void:
	if not is_visible_in_tree() or _preview_model == null or get_tree().paused:
		return
	var state: Dictionary = oxygen_service_pose.call() if oxygen_service_pose.is_valid() else {}
	var starved: bool = is_instance_valid(survival) and survival.can_use_coagulant()
	if not state.is_empty() or starved:
		_preview_oxygen_recovery = 0.25
	elif _preview_oxygen_recovery <= 0.0:
		return
	else:
		_preview_oxygen_recovery = maxf(0.0, _preview_oxygen_recovery - delta)
	var action: PlayerModelRig.ActionAnim = int(state.get("animation", PlayerModelRig.ActionAnim.NONE)) as PlayerModelRig.ActionAnim
	_preview_model.set_action_anim(action, float(state.get("progress", 0.0)))
	if _preview_model is PlayerModelRigGLB:
		(_preview_model as PlayerModelRigGLB).oxygen_starved = starved
	_preview_model.update_animation_v2(delta, Vector3.ZERO, Vector3.FORWARD, false, true, 0.0)


func _on_preview_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and event.button_mask & MOUSE_BUTTON_MASK_LEFT:
		_preview_root.rotate_y(event.relative.x * 0.012)
		accept_event()


# ══════════════════════════════════════════════════════════════
#  Вкладка 2 — Характеристики
# ══════════════════════════════════════════════════════════════
func _build_stats_tab(host: MarginContainer) -> void:
	host.add_child(talent_panel)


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


func _make_fill_style(color: Color) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = color
	s.set_corner_radius_all(3)
	return s


func _make_stat_row(parent: VBoxContainer, icon_text: String, title_text: String, accent: Color, default_max: float, tip: String = "") -> Dictionary:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	row.mouse_filter = Control.MOUSE_FILTER_STOP
	row.tooltip_text = tip
	parent.add_child(row)

	var icon := Label.new()
	icon.text = icon_text
	icon.add_theme_font_size_override("font_size", 16)
	icon.custom_minimum_size = Vector2(22, 0)
	icon.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	icon.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(icon)

	var info := VBoxContainer.new()
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.add_theme_constant_override("separation", 3)
	info.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(info)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 6)
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	info.add_child(head)

	var title := Label.new()
	title.text = title_text
	title.add_theme_font_size_override("font_size", 13)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_child(title)

	var value := Label.new()
	value.text = "%d / %d" % [roundi(default_max), roundi(default_max)]
	value.add_theme_font_size_override("font_size", 13)
	value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	value.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_child(value)

	var bar := ProgressBar.new()
	bar.custom_minimum_size = Vector2(0, 8)
	bar.max_value = default_max
	bar.value = default_max
	bar.show_percentage = false
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar.add_theme_stylebox_override("background", UITheme.make_box(Color(0.06, 0.07, 0.09, 0.95), Color(0.24, 0.28, 0.36, 0.8), 1, 3, 0, 0))
	bar.add_theme_stylebox_override("fill", _make_fill_style(accent))
	info.add_child(bar)

	return {
		"root": row,
		"icon": icon,
		"title": title,
		"value": value,
		"bar": bar,
		"accent": accent,
		"fill_styles": [_make_fill_style(accent), _make_fill_style(UITheme.COL_WARN), _make_fill_style(UITheme.COL_DANGER)],
	}


func _make_breach_row(parent: VBoxContainer) -> Dictionary:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	row.mouse_filter = Control.MOUSE_FILTER_STOP
	row.tooltip_text = "Открытые пробоины костюма: каждая усиливает утечку O₂. Закрываются заплатками."
	parent.add_child(row)

	var icon := Label.new()
	icon.text = "⚠"
	icon.add_theme_font_size_override("font_size", 16)
	icon.custom_minimum_size = Vector2(22, 0)
	icon.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	icon.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(icon)

	var info := VBoxContainer.new()
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.add_theme_constant_override("separation", 3)
	info.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(info)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 6)
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	info.add_child(head)

	var title := Label.new()
	title.text = "Пробоины"
	title.add_theme_font_size_override("font_size", 13)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_child(title)

	var value := Label.new()
	value.text = "0 / %d" % SuitSurvivalComponent.MAX_BREACHES
	value.add_theme_font_size_override("font_size", 13)
	value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	value.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_child(value)

	var pips_box := HBoxContainer.new()
	pips_box.add_theme_constant_override("separation", 4)
	pips_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	info.add_child(pips_box)

	var pip_off := _make_fill_style(Color(0.16, 0.18, 0.22, 0.95))
	pip_off.border_color = Color(0.28, 0.32, 0.40, 0.8)
	pip_off.set_border_width_all(1)
	pip_off.set_corner_radius_all(2)
	var pip_on := _make_fill_style(UITheme.COL_DANGER)
	pip_on.set_corner_radius_all(2)

	return {
		"root": row,
		"icon": icon,
		"title": title,
		"value": value,
		"pips_box": pips_box,
		"pip_on": pip_on,
		"pip_off": pip_off,
	}


func _ensure_breach_pips(limit: int) -> void:
	limit = maxi(1, limit)
	if _breach_pips.size() == limit:
		return
	var pips_box: HBoxContainer = _breach_row["pips_box"] as HBoxContainer
	for pip in _breach_pips:
		pips_box.remove_child(pip)
		pip.queue_free()
	_breach_pips.clear()
	var pip_off: StyleBox = _breach_row["pip_off"] as StyleBox
	for i in range(limit):
		var pip := Panel.new()
		pip.custom_minimum_size = Vector2(0, 6)
		pip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		pip.mouse_filter = Control.MOUSE_FILTER_IGNORE
		pip.add_theme_stylebox_override("panel", pip_off)
		pips_box.add_child(pip)
		_breach_pips.append(pip)


func _update_stat_row(row: Dictionary, value: float, max_value: float, warn_ratio: float, danger_ratio: float, force_danger: bool = false) -> void:
	var bar: ProgressBar = row["bar"] as ProgressBar
	var m: float = maxf(max_value, 1.0)
	var v: float = clampf(value, 0.0, m)
	var ratio: float = v / m
	var state: int = 0
	if force_danger or ratio <= danger_ratio:
		state = 2
	elif ratio <= warn_ratio:
		state = 1
	var styles: Array = row["fill_styles"] as Array
	bar.max_value = m
	bar.value = v
	bar.add_theme_stylebox_override("fill", styles[state] as StyleBox)
	var value_lbl: Label = row["value"] as Label
	value_lbl.text = "%d / %d" % [roundi(v), roundi(m)]
	if state == 2:
		value_lbl.modulate = UITheme.COL_DANGER
	elif state == 1:
		value_lbl.modulate = UITheme.COL_WARN
	else:
		value_lbl.modulate = UITheme.COL_TEXT


func _update_breach_row(count: int, limit: int) -> void:
	_ensure_breach_pips(limit)
	var max_b: int = maxi(1, limit)
	var b: int = clampi(count, 0, max_b)
	var active: bool = b > 0
	var value_lbl: Label = _breach_row["value"] as Label
	value_lbl.text = "%d / %d" % [b, max_b]
	value_lbl.modulate = UITheme.COL_DANGER if active else UITheme.COL_TEXT_MUTED
	(_breach_row["title"] as Label).modulate = UITheme.COL_TEXT if active else UITheme.COL_TEXT_MUTED
	(_breach_row["icon"] as Label).modulate = Color.WHITE if active else Color(1.0, 1.0, 1.0, 0.35)
	var pip_on: StyleBox = _breach_row["pip_on"] as StyleBox
	var pip_off: StyleBox = _breach_row["pip_off"] as StyleBox
	for i in range(_breach_pips.size()):
		_breach_pips[i].add_theme_stylebox_override("panel", pip_on if i < b else pip_off)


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
	talent_panel.stats = st
	if stats == null:
		return
	if not stats.stats_changed.is_connected(_on_stats_changed):
		stats.stats_changed.connect(_on_stats_changed)
	talent_panel.reset()
	_refresh_all()


func _on_stats_changed() -> void:
	if visible:
		talent_panel.refresh()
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
		_update_stat_row(_suit_row, survival.integrity, survival.max_integrity, 0.60, 0.35)
		_update_breach_row(survival.breaches, survival.get_breach_limit())
		var fw_max: float = maxf(survival.max_stamina_food, 1.0)
		var fw_threshold: float = float(survival._surv_cfg().get("food_water_penalty_threshold", SuitSurvivalComponent.FOOD_WATER_PENALTY_THRESHOLD))
		var fw_danger: float = clampf(fw_threshold / fw_max, 0.0, 1.0)
		var fw_warn: float = clampf(fw_threshold * 2.0 / fw_max, 0.0, 1.0)
		_update_stat_row(_food_row, survival.food, fw_max, fw_warn, fw_danger)
		_update_stat_row(_water_row, survival.water, fw_max, fw_warn, fw_danger)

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


func show_stats_tab() -> void:
	if tabs:
		tabs.current_tab = 1


func show_inventory_tab() -> void:
	if tabs:
		tabs.current_tab = 0
