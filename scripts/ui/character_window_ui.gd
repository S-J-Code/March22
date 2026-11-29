class_name CharacterWindowUI extends DraggableWindow
# Окно диггера: 2 вкладки — «Инвентарь» (состояние, снаряжение, контейнеры, рюкзак, хотбар)
# и «Характеристики» (свободный опыт + 4 подробные карточки статов с эффектом и прибавкой).
# Баффы/дебаффы переехали на верхнюю панель HUD (TopBuffBarUI).

signal closed()
signal slot_hovered(slot_data: Dictionary, is_loot: bool)
signal slot_unhovered()
signal slot_context_requested(context: Dictionary, screen_pos: Vector2)

var inventory: InventoryComponent = null
var survival: SuitSurvivalComponent = null
var stats: PlayerStatsComponent = null

var _slot_uis: Array[InventorySlotUI] = []

# Параметры и статус
var _o2_lbl: Label
var _int_lbl: Label
var _bat_lbl: Label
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
var _stat_rows: Dictionary = {}  # stat_id -> {lvl_lbl, effect_lbl, next_lbl, btn, title}

# Контейнеры пылесоса
var _slag_line: Label
var _ore_line: Label
var _ore_list: Label

const STAT_IDS: PackedStringArray = ["strength", "agility", "endurance", "engineering"]


func _init() -> void:
	window_id = "character_window"
	window_title = "Диггер — Инвентарь и характеристики"
	super._init()
	UITheme.apply_to(self)
	visible = false
	custom_minimum_size = Vector2(1080, 600)
	_build_layout()


func close_window() -> void:
	super.close_window()
	closed.emit()


func _build_layout() -> void:
	tabs = TabContainer.new()
	tabs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	content_box.add_child(tabs)

	var inv_tab := MarginContainer.new()
	inv_tab.name = "Инвентарь"
	inv_tab.add_theme_constant_override("margin_left", 4)
	inv_tab.add_theme_constant_override("margin_right", 4)
	inv_tab.add_theme_constant_override("margin_top", 8)
	inv_tab.add_theme_constant_override("margin_bottom", 8)
	tabs.add_child(inv_tab)
	_build_inventory_tab(inv_tab)

	var st_tab := MarginContainer.new()
	st_tab.name = "Характеристики"
	st_tab.add_theme_constant_override("margin_left", 4)
	st_tab.add_theme_constant_override("margin_right", 4)
	st_tab.add_theme_constant_override("margin_top", 8)
	st_tab.add_theme_constant_override("margin_bottom", 8)
	tabs.add_child(st_tab)
	_build_stats_tab(st_tab)


# ══════════════════════════════════════════════════════════════
#  Вкладка 1 — Инвентарь
# ══════════════════════════════════════════════════════════════
func _build_inventory_tab(host: MarginContainer) -> void:
	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", 14)
	host.add_child(cols)

	# ── Левая компактная панель: состояние, вес, снаряжение, контейнеры ──
	var col_left := VBoxContainer.new()
	col_left.custom_minimum_size = Vector2(300, 0)
	col_left.add_theme_constant_override("separation", 10)
	cols.add_child(col_left)

	var vitals_card := _make_card("СОСТОЯНИЕ ДИГГЕРА")
	col_left.add_child(vitals_card["panel"])
	var vb: VBoxContainer = vitals_card["box"]

	_int_lbl = _add_info_line(vb, "Костюм: 100% | Пробоины: 0")
	_o2_lbl = _add_info_line(vb, "Кислород: 100%")
	_bat_lbl = _add_info_line(vb, "Батарея: 100%")
	_sta_lbl = _add_info_line(vb, "Энергия бега: 100 / 100")
	_food_water_lbl = _add_info_line(vb, "Еда: 100%  •  Вода: 100%")

	# Интерактивная полоска веса (тултип при наведении)
	_weight_card = PanelContainer.new()
	_weight_card.mouse_filter = Control.MOUSE_FILTER_STOP
	_weight_card.add_theme_stylebox_override("panel", UITheme.make_box(Color(0.07, 0.08, 0.11, 0.9), UITheme.COL_BORDER, 1, 5, 8, 6))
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

	var eq_card := _make_card("СНАРЯЖЕНИЕ КОСТЮМА")
	col_left.add_child(eq_card["panel"])
	var eq_grid := GridContainer.new()
	eq_grid.columns = 2
	eq_grid.add_theme_constant_override("h_separation", 14)
	eq_grid.add_theme_constant_override("v_separation", 14)
	eq_card["box"].add_child(eq_grid)

	_add_equip_tile(eq_grid, "ore_canister", "Канистра руды")
	_add_equip_tile(eq_grid, "slag_canister", "Бак шлака")
	_add_equip_tile(eq_grid, "o2_tank", "Баллон O2")
	_add_equip_tile(eq_grid, "battery", "Аккумулятор")

	var can_card := _make_card("КОНТЕЙНЕРЫ ПЫЛЕСОСА")
	can_card["panel"].size_flags_vertical = Control.SIZE_EXPAND_FILL
	col_left.add_child(can_card["panel"])
	var cb: VBoxContainer = can_card["box"]

	_slag_line = _add_info_line(cb, "Бак шлака: —")
	_ore_line = _add_info_line(cb, "Канистра руды: —")
	cb.add_child(HSeparator.new())
	_ore_list = Label.new()
	_ore_list.text = "Внутри пусто"
	_ore_list.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_ore_list.add_theme_font_size_override("font_size", 13)
	_ore_list.modulate = UITheme.COL_TEXT_MUTED
	cb.add_child(_ore_list)

	# ── Правая часть: рюкзак + быстрый доступ ──
	var col_right := VBoxContainer.new()
	col_right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col_right.add_theme_constant_override("separation", 10)
	cols.add_child(col_right)

	var bp_card := _make_card("РЮКЗАК (32 СЛОТА)")
	col_right.add_child(bp_card["panel"])
	var bp_grid := GridContainer.new()
	bp_grid.columns = 8
	bp_grid.add_theme_constant_override("h_separation", 6)
	bp_grid.add_theme_constant_override("v_separation", 6)
	bp_card["box"].add_child(bp_grid)

	for i in range(InventoryComponent.BACKPACK_SIZE):
		var s := _create_slot("backpack", i)
		bp_grid.add_child(s)

	var hb_card := _make_card("БЫСТРЫЙ ДОСТУП (1–5)  •  перетащи из рюкзака, ПКМ — меню")
	col_right.add_child(hb_card["panel"])
	var hb_row := HBoxContainer.new()
	hb_row.add_theme_constant_override("separation", 8)
	hb_card["box"].add_child(hb_row)

	for i in range(InventoryComponent.HOTBAR_SIZE):
		var s := _create_slot("hotbar", i)
		hb_row.add_child(s)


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
	grid.add_theme_constant_override("h_separation", 12)
	grid.add_theme_constant_override("v_separation", 12)
	root_box.add_child(grid)

	_add_stat_card(grid, "strength", "Сила", "Лимит веса (+3 кг), дальность броска (+10%) и смягчение штрафов перегруза (-8%).")
	_add_stat_card(grid, "agility", "Ловкость", "Скорость (+3.5%), экономия стамины, еды, воды и O2 при беге (-5%) и шанс крита (+2.5%, урон x2).")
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
	effect_lbl.custom_minimum_size = Vector2(430, 34)
	box.add_child(effect_lbl)

	var next_lbl := Label.new()
	next_lbl.text = "—"
	next_lbl.add_theme_font_size_override("font_size", 12)
	next_lbl.modulate = UITheme.COL_GOOD
	next_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	next_lbl.custom_minimum_size = Vector2(430, 34)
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
		"lvl_lbl": lvl_lbl,
		"effect_lbl": effect_lbl,
		"next_lbl": next_lbl,
		"btn": btn,
		"title": title,
		"tip": tip,
	}


func _make_card(title_text: String) -> Dictionary:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", UITheme.make_box(UITheme.COL_BG_CARD, UITheme.COL_BORDER, 1, 7, 12, 10))
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	panel.add_child(box)

	var lbl := Label.new()
	lbl.text = title_text
	lbl.add_theme_font_size_override("font_size", 12)
	lbl.modulate = UITheme.COL_ACCENT
	box.add_child(lbl)

	return {"panel": panel, "box": box}


func _add_info_line(parent: VBoxContainer, text: String) -> Label:
	var lbl := Label.new()
	lbl.text = text
	lbl.add_theme_font_size_override("font_size", 13)
	parent.add_child(lbl)
	return lbl


func _add_equip_tile(parent: GridContainer, container_id: String, caption: String) -> void:
	var tile := VBoxContainer.new()
	tile.alignment = BoxContainer.ALIGNMENT_CENTER
	tile.add_theme_constant_override("separation", 6)
	tile.custom_minimum_size = Vector2(90, 92)
	parent.add_child(tile)

	var center := CenterContainer.new()
	tile.add_child(center)

	var slot := _create_slot(container_id, 0)
	center.add_child(slot)

	var lbl := Label.new()
	lbl.text = caption
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.add_theme_font_size_override("font_size", 12)
	lbl.modulate = UITheme.COL_TEXT_MUTED
	tile.add_child(lbl)


func _create_slot(container_id: String, idx: int) -> InventorySlotUI:
	var s := InventorySlotUI.new()
	s.setup(container_id, idx, inventory)
	s.slot_hovered.connect(func(sd: Dictionary, is_l: bool): slot_hovered.emit(sd, is_l))
	s.slot_unhovered.connect(func(): slot_unhovered.emit())
	s.slot_right_clicked.connect(func(ctx: Dictionary, pos: Vector2): slot_context_requested.emit(ctx, pos))
	_slot_uis.append(s)
	return s


func bind_inventory(inv: InventoryComponent) -> void:
	inventory = inv
	for s in _slot_uis:
		s.inventory = inv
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
	if not stats.stats_changed.is_connected(_refresh_all):
		stats.stats_changed.connect(_refresh_all)
	_refresh_all()


func _on_canisters_changed(_ore: Vector2, _slag: Vector2) -> void:
	_refresh_all()


func _refresh_all() -> void:
	for s in _slot_uis:
		s.refresh()

	# 1. Выживание
	if survival:
		_int_lbl.text = "Костюм: %.0f / %.0f%%  •  Пробоины: %d" % [survival.integrity, survival.max_integrity, survival.breaches]
		_int_lbl.modulate = UITheme.COL_DANGER if survival.breaches > 0 or survival.integrity < 35.0 else UITheme.COL_TEXT
		_o2_lbl.text = "Кислород (O2): %.0f%%" % survival.oxygen
		_bat_lbl.text = "Батарея: %.0f%%" % survival.battery
		_sta_lbl.text = "Энергия бега: %.0f / %.0f" % [survival.stamina, survival.max_stamina]
		_food_water_lbl.text = "Еда: %.0f%%  •  Вода: %.0f%%" % [survival.food, survival.water]

	# 2. Вес и перегруз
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

	# 3. Характеристики и XP
	if stats:
		_xp_lbl.text = "Свободный опыт: %d XP" % stats.xp
		_xp_total_lbl.text = "Всего заработано: %d XP" % stats.total_xp_earned
		for stat_id in _stat_rows.keys():
			var row: Dictionary = _stat_rows[stat_id]
			var lvl: int = stats.get_stat_level(stat_id)
			var cost: int = stats.get_upgrade_cost(stat_id)
			var title: String = str(row["title"])
			(row["lvl_lbl"] as Label).text = "%s: %d" % [title, lvl]
			(row["effect_lbl"] as Label).text = _stat_effect_text(stat_id, lvl)
			(row["next_lbl"] as Label).text = _stat_next_text(stat_id, lvl)
			var btn: Button = row["btn"] as Button
			btn.text = "Улучшить (+1) — %d XP" % cost
			btn.disabled = not stats.can_upgrade(stat_id)

	# 4. Контейнеры пылесоса
	if inventory:
		var slag: Vector2 = inventory.get_slag_fill()
		if inventory.slag_canister_slot.get("item") == null:
			_slag_line.text = "Бак шлака: не установлен"
		else:
			_slag_line.text = "Бак шлака: %.1f / %.0f (%.0f%%)" % [slag.x, slag.y, (slag.x / maxf(slag.y, 1.0)) * 100.0]

		var ore: Vector2 = inventory.get_ore_fill()
		if inventory.ore_canister_slot.get("item") == null:
			_ore_line.text = "Канистра руды: не установлена"
			_ore_list.text = "Установите канистру в слот выше."
		else:
			_ore_line.text = "Канистра руды: %.1f / %.0f (%.0f%%)" % [ore.x, ore.y, (ore.x / maxf(ore.y, 1.0)) * 100.0]
			_ore_list.text = OreCatalog.format_ore_breakdown(inventory.get_ore_breakdown())


# ── Текст эффектов статов (текущий уровень и прибавка следующего) ──

static func _stat_effect_text(stat_id: String, lvl: int) -> String:
	var steps: int = maxi(0, lvl - 1)
	match stat_id:
		"strength":
			var limit: float = PlayerStatsComponent.BASE_WEIGHT_LIMIT + float(steps) * PlayerStatsComponent.WEIGHT_PER_STR
			var mitigation: int = mini(56, steps * 8)
			return "Лимит веса: %.1f кг | Дальность броска: +%d%% | Штраф перегруза: -%d%%" % [limit, steps * 10, mitigation]
		"agility":
			return "Скорость: +%.1f%% | Расход стамины, еды, воды и O2 при беге: -%d%% | Шанс крита: %.1f%%" % [
				float(steps) * 3.5, mini(50, steps * 5), minf(PlayerStatsComponent.CRIT_CHANCE_MAX, float(steps) * PlayerStatsComponent.CRIT_CHANCE_PER_AGI) * 100.0]
		"endurance":
			var stam: float = PlayerStatsComponent.BASE_STAMINA + float(steps) * PlayerStatsComponent.STAMINA_PER_END
			return "Запас стамины: %.0f | Реген стамины: +%d%% | Базовый расход еды/воды/O2: -%d%%" % [stam, steps * 8, mini(45, steps * 4)]
		"engineering":
			return "Скорость бура: +%d%% | Расход батареи: -%d%%" % [steps * 6, mini(45, steps * 4)]
	return ""


static func _stat_next_text(stat_id: String, lvl: int) -> String:
	var d: int = maxi(0, lvl - 1)
	match stat_id:
		"strength":
			var d_mit: int = 8 if d < 7 else 0
			return "След. уровень (+1): +%.1f кг веса, +10%% дальность броска, -%d%% к штрафам" % [PlayerStatsComponent.WEIGHT_PER_STR, d_mit]
		"agility":
			var d_cost: int = 5 if d < 10 else 0
			var d_crit: float = 0.0 if d >= int(PlayerStatsComponent.CRIT_CHANCE_MAX / PlayerStatsComponent.CRIT_CHANCE_PER_AGI) else PlayerStatsComponent.CRIT_CHANCE_PER_AGI * 100.0
			return "След. уровень (+1): +3.5%% скорость, -%d%% расход стамины, еды, воды и O2, +%.1f%% шанс крита" % [d_cost, d_crit]
		"endurance":
			var d_drain: int = 4 if d < 11 else 0
			return "След. уровень (+1): +%.0f стамины, +8%% реген, -%d%% базовый расход" % [PlayerStatsComponent.STAMINA_PER_END, d_drain]
		"engineering":
			var d_bat: int = 4 if d < 11 else 0
			return "След. уровень (+1): +6%% скорость бура, -%d%% расход батареи" % d_bat
	return ""


# Активная вкладка: 0 — Инвентарь, 1 — Характеристики (для тестов и внешних вызовов).
func show_stats_tab() -> void:
	if tabs:
		tabs.current_tab = 1


func show_inventory_tab() -> void:
	if tabs:
		tabs.current_tab = 0
