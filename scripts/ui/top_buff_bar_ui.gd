class_name TopBuffBarUI extends VBoxContainer
# Верхняя строка баффов и дебаффов. Кеширует сигнатуру: плашки пересоздаются
# только при изменении содержимого, поэтому тултипы при наведении не сбрасываются.

var survival: SuitSurvivalComponent = null
var inventory: InventoryComponent = null
var stats: PlayerStatsComponent = null
var _refresh_accum: float = 0.0

var _last_buff_count: int = 0
var _last_debuff_count: int = 0
var _buff_row: HBoxContainer
var _debuff_row: HBoxContainer
var _divider: TextureRect
var _oxygen_panel: PanelContainer
var _oxygen_label: Label
var _oxygen_critical: bool = false
var _oxygen_phase: float = 0.0
var _debuff_phase: float = 0.0
var _badges: Dictionary = {}
var _buff_scroll: ScrollContainer
var _debuff_scroll: ScrollContainer
var _details: Label
var _overflow_buttons: Dictionary = {}


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	alignment = BoxContainer.ALIGNMENT_BEGIN
	add_theme_constant_override("separation", 6)
	anchor_left = 0.0
	anchor_right = 1.0
	anchor_top = 0.0
	anchor_bottom = 0.0
	offset_top = 24.0
	offset_bottom = 24.0

	_buff_row = HBoxContainer.new()
	_debuff_row = HBoxContainer.new()
	for row: HBoxContainer in [_buff_row, _debuff_row]:
		row.alignment = BoxContainer.ALIGNMENT_CENTER
		row.add_theme_constant_override("separation", 12)
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_divider = TextureRect.new()
	var gradient := Gradient.new()
	gradient.offsets = PackedFloat32Array([0.0, 0.15, 0.85, 1.0])
	gradient.colors = PackedColorArray([Color("72808600"), Color("728086"), Color("728086"), Color("72808600")])
	var rail := GradientTexture1D.new()
	rail.gradient = gradient
	_divider.texture = rail
	_divider.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_divider.custom_minimum_size.y = 2
	_divider.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_divider.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_oxygen_panel = PanelContainer.new()
	_oxygen_panel.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_oxygen_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_oxygen_label = Label.new()
	_oxygen_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_oxygen_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_oxygen_panel.add_child(_oxygen_label)
	_buff_scroll = _make_scroll(_buff_row)
	_debuff_scroll = _make_scroll(_debuff_row)
	add_child(_buff_scroll)
	add_child(_divider)
	add_child(_debuff_scroll)
	add_child(_oxygen_panel)
	_details = Label.new()
	_details.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_details.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_details.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_details.visible = false
	add_child(_details)


func _make_scroll(row: HBoxContainer) -> ScrollContainer:
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.mouse_filter = Control.MOUSE_FILTER_PASS
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(row)
	return scroll


func bind_sources(surv: SuitSurvivalComponent, inv: InventoryComponent, st: PlayerStatsComponent) -> void:
	survival = surv
	inventory = inv
	stats = st
	refresh()


func get_buff_count() -> int:
	return _last_buff_count


func get_debuff_count() -> int:
	return _last_debuff_count


func _process(delta: float) -> void:
	_debuff_phase += delta
	for child: Node in _debuff_row.get_children():
		if child is PanelContainer and child.visible:
			child.pivot_offset = child.size * 0.5
			child.scale = Vector2.ONE * (1.0 + 0.05 * (0.5 + 0.5 * sin(_debuff_phase * TAU * 0.7)))
	if _oxygen_critical and _oxygen_panel.visible:
		_oxygen_phase += delta
		var pulse: float = 0.5 + 0.5 * sin(_oxygen_phase * TAU * 1.5)
		_oxygen_label.pivot_offset = _oxygen_label.size * 0.5
		_oxygen_label.scale = Vector2.ONE * (1.0 + 0.035 * pulse)
		_oxygen_label.modulate = Color("ffb4a0").lerp(Color("fff0df"), pulse)
	_refresh_accum += delta
	if _refresh_accum >= 0.25:
		_refresh_accum = 0.0
		refresh()


func refresh() -> void:
	var buffs: Array[Dictionary] = []
	var debuffs: Array[Dictionary] = []

	if survival:
		var db: Node = get_node_or_null("/root/GameDB")
		for bid in survival.active_buffs.keys():
			var left: float = float(survival.active_buffs[bid])
			var definition: Dictionary = survival.get_effect_definition(str(bid))
			if left <= 0.0 or definition.is_empty():
				continue
			var title: String = db.call("t", str(definition.get("name_key", "")), str(bid)) if db != null else str(bid)
			var tip: String = db.call("t", str(definition.get("description_key", "")), title) if db != null else title
			if db != null:
				tip = db.call("format_effect_text", tip, definition)
			var seconds: int = ceili(left)
			buffs.append({"id": str(bid), "text": "+ %s %02d:%02d" % [title, seconds / 60, seconds % 60], "tip": tip, "col": Color(0.35, 0.9, 0.55)})

		if not survival.safe_zone:
			var bat_pct: float = survival.battery / maxf(survival.max_battery, 1.0)
			if inventory != null and inventory.battery_slot.get("item") == null:
				debuffs.append({"id": "battery", "text": _tr("HUD_NO_BATTERY", "🔋 НЕТ БАТАРЕИ"), "tip": _tr("HUD_NO_BATTERY_TIP", "Нет аккумулятора: бур и фонарик не работают."), "col": Color(0.95, 0.52, 0.18)})
			elif bat_pct <= 0.15:
				debuffs.append({"id": "battery", "text": _tr("HUD_BATTERY", "🔋 ЗАРЯД %d%%") % roundi(bat_pct * 100.0), "tip": _tr("HUD_BATTERY_TIP", "Низкий заряд аккумулятора."), "col": Color(1.0, 0.74, 0.20)})

		if not survival.patch_seconds_left.is_empty():
			var next_patch: int = ceili(float(survival.patch_seconds_left.min()))
			buffs.append({
				"id": "suit_patches",
				"text": GameDB.t("HUD_PATCHES") % [survival.patch_seconds_left.size(), next_patch / 60, next_patch % 60],
				"tip": GameDB.t("HUD_PATCHES_TIP"),
				"col": Color(1.0, 0.74, 0.20),
			})

		if survival.breaches > 0:
			debuffs.append({"id": "suit", "text": _tr("HUD_BREACHES", "⚠ ПРОБОИНЫ ×%d") % survival.breaches, "tip": _tr("HUD_BREACHES_TIP", "Утечка O2 и шум! Заклейте заплаткой."), "col": Color(0.98, 0.26, 0.22)})
		if survival.integrity <= 0.0 and survival.can_add_breach():
			var until_breach: int = ceili(survival.get_zero_integrity_interval() - survival.zero_integrity_elapsed)
			debuffs.append({
				"id": "next_breach",
				"text": GameDB.t("HUD_NEXT_BREACH") % [until_breach / 60, until_breach % 60],
				"tip": GameDB.t("HUD_NEXT_BREACH_TIP"),
				"col": Color(0.98, 0.26, 0.22),
			})
		elif survival.breaches == 0 and survival.integrity / maxf(survival.max_integrity, 1.0) <= 0.25:
			debuffs.append({"id": "suit", "text": _tr("HUD_SUIT", "⚠ КОСТЮМ ПОВРЕЖДЁН"), "tip": _tr("HUD_SUIT_TIP", "Критическая целостность костюма."), "col": Color(0.98, 0.26, 0.22)})
		var hunger_threshold: float = float(survival._surv_cfg().get("food_water_penalty_threshold", SuitSurvivalComponent.FOOD_WATER_PENALTY_THRESHOLD))
		if survival.food < hunger_threshold:
			debuffs.append({"id": "hunger", "text": _tr("HUD_HUNGER", "🍖 ГОЛОД"), "tip": _tr("HUD_HUNGER_TIP", "Низкая сытость: штраф к скорости и расходу O2."), "col": Color(0.95, 0.58, 0.18)})
		if survival.water < hunger_threshold:
			debuffs.append({"id": "thirst", "text": _tr("HUD_THIRST", "💧 ЖАЖДА"), "tip": _tr("HUD_THIRST_TIP", "Обезвоживание: штраф к скорости и расходу O2."), "col": Color(0.95, 0.48, 0.20)})
		if survival.is_exhausted:
			debuffs.append({"id": "exhaustion", "text": _tr("HUD_EXHAUSTED", "😮‍💨 ИСТОЩЕНИЕ"), "tip": _tr("HUD_EXHAUSTED_TIP", "Стамина на нуле — бег недоступен до восстановления 20%."), "col": Color(0.92, 0.38, 0.25)})

	if inventory and stats:
		var enc: Dictionary = stats.get_encumbrance_info(inventory.get_total_weight())
		if int(enc.get("tier", 0)) >= 2:
			debuffs.append({
				"id": "encumbrance",
				"text": "⚖ %s" % str(enc["name"]).to_upper(),
				"tip": str(enc["tooltip"]),
				"col": enc["color"] as Color,
			})

	_last_buff_count = buffs.size()
	_last_debuff_count = debuffs.size()


	_sync_row(_buff_row, buffs, true)
	_sync_row(_debuff_row, debuffs, false)
	_buff_scroll.visible = not buffs.is_empty()
	_debuff_scroll.visible = not debuffs.is_empty()
	_divider.visible = not buffs.is_empty() or not debuffs.is_empty()
	_divider.custom_minimum_size.x = maxf(0.0, minf(get_viewport_rect().size.x - 48.0, 800.0))
	_update_oxygen()


func _sync_row(row: HBoxContainer, entries: Array[Dictionary], is_buff: bool) -> void:
	var active: Dictionary = {}
	for entry: Dictionary in entries:
		var id: String = str(entry["id"])
		active[id] = true
		var badge: PanelContainer = _badges.get(id)
		if not is_instance_valid(badge):
			badge = _make_badge(str(entry["text"]), str(entry["tip"]), entry["col"], is_buff)
			_badges[id] = badge
			row.add_child(badge)
		var content: HBoxContainer = badge.get_child(0)
		var words: PackedStringArray = str(entry["text"]).split(" ", false)
		var marker: Label = content.get_child(0)
		var title: Label = content.get_child(1)
		var value: Label = content.get_child(2)
		marker.text = "+" if is_buff else "!"
		words.remove_at(0)
		var last: String = words[-1] if not words.is_empty() else ""
		value.visible = last.contains(":") or last.begins_with("×") or last.ends_with("%")
		if value.visible:
			value.text = last
			words.remove_at(words.size() - 1)
		title.text = " ".join(words).capitalize()
		badge.tooltip_text = str(entry["tip"])
	for child: Node in row.get_children():
		var old_id: String = str(child.get_meta("effect_id", ""))
		if not active.has(old_id) and not old_id.is_empty():
			_badges.erase(old_id)
			row.remove_child(child)
			child.queue_free()
	for index: int in entries.size():
		var badge: PanelContainer = _badges[str(entries[index]["id"])]
		badge.set_meta("effect_id", str(entries[index]["id"]))
		row.move_child(badge, index)
	_update_overflow(row, entries)


func _update_overflow(row: HBoxContainer, entries: Array[Dictionary]) -> void:
	var button: Button = _overflow_buttons.get(row)
	if not is_instance_valid(button):
		button = Button.new()
		button.focus_mode = Control.FOCUS_ALL
		button.mouse_filter = Control.MOUSE_FILTER_PASS
		button.focus_entered.connect(func() -> void:
			_details.text = button.tooltip_text
			_details.visible = true
		)
		button.mouse_entered.connect(func() -> void:
			_details.text = button.tooltip_text
			_details.visible = true
		)
		button.focus_exited.connect(func() -> void: _details.visible = false)
		button.mouse_exited.connect(func() -> void:
			if not button.has_focus():
				_details.visible = false
		)
		row.add_child(button)
		_overflow_buttons[row] = button
	row.move_child(button, row.get_child_count() - 1)
	var width: float = minf(get_viewport_rect().size.x - 48.0, 800.0)
	var total: float = 0.0
	for entry: Dictionary in entries:
		var badge: Control = _badges[str(entry["id"])]
		badge.visible = true
		total += badge.get_combined_minimum_size().x + 6.0
	var used: float = 0.0
	var hidden: PackedStringArray = []
	for entry: Dictionary in entries:
		var badge: Control = _badges[str(entry["id"])]
		var badge_width: float = badge.get_combined_minimum_size().x + 6.0
		var fits: bool = total <= width or (hidden.is_empty() and used + badge_width + 56.0 <= width)
		badge.visible = fits
		if fits:
			used += badge_width
		else:
			hidden.append("%s — %s" % [entry["text"], entry["tip"]])
	button.visible = not hidden.is_empty()
	button.text = "+%d" % hidden.size()
	button.tooltip_text = "\n".join(hidden)


func _update_oxygen() -> void:
	_oxygen_panel.visible = false
	_oxygen_critical = false
	if survival == null or survival.safe_zone or survival.is_dead:
		return
	var fraction: float = survival.oxygen / maxf(survival.max_oxygen, 1.0)
	var no_tank: bool = inventory != null and inventory.o2_tank_slot.get("item") == null
	var color: Color = Color(1.0, 0.48, 0.05)
	var message: String = ""
	if survival.oxygen <= 0.0:
		var grace: float = float(survival._surv_cfg().get("suffocation_grace_sec", SuitSurvivalComponent.SUFFOCATION_GRACE))
		var remaining: float = maxf(grace - survival.suffocation_timer, 0.0)
		var action: String = _tr("HUD_INSTALL_TANK", "Установите баллон") if no_tank else _tr("HUD_RESTORE_OXYGEN", "Восстановите подачу кислорода")
		if survival.has_buff("coagulant"):
			action = _tr("HUD_PAUSED", "Отсчёт приостановлен")
		_oxygen_critical = not survival.has_buff("coagulant")
		color = Color("ff5145") if _oxygen_critical else Color("ffc572")
		message = _tr("HUD_SUFFOCATION", "УДУШЬЕ · %.1f с   %s") % [remaining, action]
	elif no_tank:
		message = _tr("HUD_NO_TANK", "НЕТ БАЛЛОНА · Установите баллон")
	elif fraction <= 0.15:
		color = Color(1.0, 0.3, 0.25)
		message = _tr("HUD_OXYGEN_CRITICAL", "O₂ %d%% · Замените баллон") % roundi(fraction * 100.0)
	elif fraction <= 0.30:
		message = _tr("HUD_OXYGEN_LOW", "O₂ %d%% · Подготовьте запасной баллон") % roundi(fraction * 100.0)
	if message.is_empty():
		return
	_oxygen_label.text = message
	_oxygen_label.add_theme_font_size_override("font_size", 22 if survival.oxygen <= 0.0 else 16)
	if not _oxygen_critical:
		_oxygen_label.scale = Vector2.ONE
		_oxygen_phase = 0.0
	if not _oxygen_critical:
		_oxygen_label.modulate = color.lightened(0.25)
	_oxygen_panel.add_theme_stylebox_override("panel", UITheme.make_box(Color(0.18, 0.075, 0.025, 0.96), color, 3 if _oxygen_critical else 2, 6, 24 if _oxygen_critical else 14, 12 if _oxygen_critical else 7))
	_oxygen_panel.visible = true


func _make_badge(_label_text: String, tip: String, _accent: Color, is_buff: bool) -> PanelContainer:
	var p := PanelContainer.new()
	p.tooltip_text = tip
	p.mouse_filter = Control.MOUSE_FILTER_PASS
	p.focus_mode = Control.FOCUS_ALL
	p.focus_entered.connect(func() -> void:
		_details.text = p.tooltip_text
		_details.visible = true
	)
	p.focus_exited.connect(func() -> void: _details.visible = false)
	var ink := Color("82e5ad") if is_buff else Color("ff9c8f")
	var style := UITheme.make_box(Color("14251f") if is_buff else Color("2b1d21"), Color("3a6050") if is_buff else Color("604146"), 1, 4, 10, 6)
	style.content_margin_left = 13
	p.add_theme_stylebox_override("panel", style)
	var content := HBoxContainer.new()
	content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content.add_theme_constant_override("separation", 9)
	p.add_child(content)
	for i: int in 3:
		var label := Label.new()
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		label.add_theme_font_size_override("font_size", 15)
		label.add_theme_color_override("font_color", Color("eaf0f5") if i == 1 else ink)
		content.add_child(label)
	p.draw.connect(func() -> void: p.draw_rect(Rect2(0, 2, 3, p.size.y - 4), ink))
	return p


func _unhandled_key_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel") and _details.visible:
		_details.visible = false
		var focused: Control = get_viewport().gui_get_focus_owner()
		if focused != null and is_ancestor_of(focused):
			focused.release_focus()
		get_viewport().set_input_as_handled()


func _tr(key: String, fallback: String) -> String:
	var db: Node = get_node_or_null("/root/GameDB")
	return db.call("t", key, fallback) if db != null else fallback
