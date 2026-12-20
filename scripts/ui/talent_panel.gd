extends VBoxContainer

const COLORS := [Color("ffc280"), Color("71e1cb"), Color("8abfff")]
const TITLES := ["TAL_STR", "TAL_AGI", "TAL_ENG"]
const PERKS := ["TAL_EXO", "TAL_ECHO", "TAL_CRAFT"]
const Rules := preload("res://scripts/data/talent_rules.gd")
var stats: PlayerStatsComponent
var plan: Array = []
var selected := 0
var version := -1
var confirm_specialization_loss := false
var last_area := ""
var last_plan: Array = []
const ICONS := ['M7 10V6h18v4M5 10h22v17H5zM10 16h12v7H10zM5 12H2v12h3M27 12h3v12h-3','M16 14a2 2 0 1 0 .1 0M10 10Q4 16 10 22M22 10Q28 16 22 22M6 6Q-4 16 6 26M26 6Q36 16 26 26','M19 5l-5 5 7 7 5-5Q29 23 18 21L9 30 3 24l9-9Q8 4 19 5Z']
const MUTED := Color("a4bbc4")
const TEXT := Color("eaf2f3")
const LINE := Color("33444e")
const MINT := Color("90f4d2")
const SUMMARY := ["TAL_MODE", "TAL_FREE", "TAL_INVESTED", "TAL_DRAFT"]

var captions: Array[Label] = []
var values: Array[Label] = []
var status: Label
var zone_picker := OptionButton.new()
var cards: Array[Button] = []
var bars: Array[ProgressBar] = []
var ranks: Array[Label] = []
var amounts: Array[Label] = []
var distances: Array[Label] = []
var perks: Array[Label] = []
var article := PanelContainer.new()
var perk_box := PanelContainer.new()
var heading: Label
var title: Label
var current: Label
var future: Label
var detail: Label
var description: Label
var requirements: Label
var changes: Label
var controls := VBoxContainer.new()
var recipes := HBoxContainer.new()
var amount := LineEdit.new()
var xp_pattern := RegEx.create_from_string("^[0-9]{1,7}([.,][0-9]{1,3})?$")
var undo: Button
var confirm: Button
var message: Label
var risk: Label
var depth: Label
var rate: Label
var localized: Dictionary[Button, String] = {}
var bold_font := SystemFont.new()


func _label(parent: Control, px: int, color := TEXT, bold := false) -> Label:
	var label := Label.new()
	label.add_theme_font_size_override("font_size", px)
	label.add_theme_color_override("font_color", color)
	if bold:
		label.add_theme_font_override("font", bold_font)
	parent.add_child(label)
	return label


func _panel(parent: Control, bg: Color, x: int, y: int) -> PanelContainer:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", UITheme.make_box(bg, LINE, 1, 11, x, y))
	parent.add_child(panel)
	return panel


func _button(parent: Control, key: String, callback: Callable, primary := false) -> Button:
	var button := Button.new()
	if key.begins_with("TAL_"):
		localized[button] = key
	else:
		button.text = key
	button.pressed.connect(callback)
	button.add_theme_font_size_override("font_size", 15)
	if primary:
		button.add_theme_font_override("font", bold_font)
	for state in ["normal", "hover", "pressed", "disabled"]:
		var fill := Color("a1efd4") if primary else Color("22353f")
		if state == "disabled":
			fill = fill.darkened(0.55)
		var border := Color("cef3ff") if state in ["hover", "pressed"] else fill if primary else Color("425864")
		button.add_theme_stylebox_override(state, UITheme.make_box(fill, border, 1, 7, 10, 5))
		if primary:
			button.add_theme_color_override("font_" + ("" if state == "normal" else state + "_") + "color", Color("0c2725"))
	parent.add_child(button)
	return button


func _ready() -> void:
	bold_font.font_names = PackedStringArray(["Segoe UI", "Inter", "Noto Sans", "DejaVu Sans"])
	bold_font.font_weight = 700
	custom_minimum_size.x = 1040
	add_theme_constant_override("separation", 8)
	var summary := _panel(self, Color("101e29"), 16, 8)
	summary.draw.connect(_wash.bind(summary, Color("8fd8ce"), -1))
	var style := summary.get_theme_stylebox("panel") as StyleBoxFlat
	style.border_color = Color("8fd8ce")
	style.set_border_width_all(0)
	style.border_width_top = 2
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	summary.add_child(row)
	for i in 4:
		var cell := VBoxContainer.new()
		cell.size_flags_horizontal = SIZE_EXPAND_FILL
		cell.size_flags_stretch_ratio = [0.75, 1.0, 1.22, 0.85][i]
		row.add_child(cell)
		captions.append(_label(cell, 14, MUTED))
		values.append(_label(cell, 22, MINT if i == 1 else TEXT, true))
	status = values[1]
	status.mouse_filter = MOUSE_FILTER_PASS
	var body := HBoxContainer.new()
	body.add_theme_constant_override("separation", 10)
	add_child(body)
	var left := VBoxContainer.new()
	left.custom_minimum_size.x = 420
	left.add_theme_constant_override("separation", 8)
	body.add_child(left)
	for i in 3:
		_card(left, i)
	_build_article(body)
	var strip := _panel(self, Color("101b25"), 14, 6)
	row = HBoxContainer.new()
	strip.add_child(row)
	depth = _label(row, 15, MUTED)
	depth.size_flags_horizontal = SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", 14)
	row.add_child(zone_picker)
	zone_picker.custom_minimum_size.x = 150
	zone_picker.add_theme_font_size_override("font_size", 15)
	zone_picker.item_selected.connect(_preview_area)
	rate = _label(row, 17, Color("8ee9dc"))
	message = _label(self, 15, Color("ffdb98"))
	message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	message.hide()
	var footer := _panel(self, Color("1d2328"), 12, 8)
	row = HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	footer.add_child(row)
	var forecast := VBoxContainer.new()
	forecast.size_flags_horizontal = SIZE_EXPAND_FILL
	forecast.add_theme_constant_override("separation", 2)
	row.add_child(forecast)
	var caption := _label(forecast, 14, MUTED)
	captions.append(caption)
	risk = _label(forecast, 15, Color("ffc397"))
	risk.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	undo = _button(row, "TAL_UNDO", reset)
	confirm = _button(row, "TAL_APPLY", _submit, true)
	undo.size_flags_vertical = SIZE_SHRINK_CENTER
	confirm.size_flags_vertical = SIZE_SHRINK_CENTER
	GameDB.locale_changed.connect(_localize)
	_localize(GameDB.current_locale)


# A translucent gradient inside the panel's rounded border.
func _wash(surface: Control, tint: Color, branch: int) -> void:
	var w := surface.size.x
	var h := surface.size.y
	if w < 30 or h < 30:
		return
	var points := PackedVector2Array([Vector2(12, 2), Vector2(w - 12, 2), Vector2(w - 2, 12),
		Vector2(w - 2, h - 12), Vector2(w - 12, h - 2), Vector2(12, h - 2), Vector2(4, h - 10), Vector2(4, 10)])
	if branch >= 0:
		surface.draw_line(Vector2(2, 10), Vector2(2, h - 10), tint, 4, true)
		if branch != selected:
			return
	var colors := PackedColorArray()
	for point in points:
		colors.append(Color(tint, 0.13 * (1.0 - point.x / w)))
	surface.draw_polygon(points, colors)


func _localize(_locale: String) -> void:
	var previous := zone_picker.selected
	zone_picker.clear()
	for area in Rules.AREAS:
		zone_picker.add_item(GameDB.t("TAL_SURFACE") if area == "outdoors" else GameDB.t("TAL_DEPTH") % area.get_slice("_", 1).to_int())
	zone_picker.select(maxi(0, previous))
	for button in localized:
		button.text = GameDB.t(localized[button])
	for i in 4:
		captions[i].text = GameDB.t(SUMMARY[i]).to_upper()
	captions[4].text = GameDB.t("TAL_DEATH").to_upper()
	recipes.get_child(0).text = GameDB.get_item_display_name("flare")
	recipes.get_child(1).text = GameDB.get_item_display_name("patch_kit")
	refresh()


func _card(left: VBoxContainer, i: int) -> void:
	var card := Button.new()
	var tint: Color = COLORS[i]
	card.alignment = HORIZONTAL_ALIGNMENT_LEFT
	card.custom_minimum_size.y = 126
	card.size_flags_vertical = SIZE_EXPAND_FILL
	card.add_theme_font_size_override("font_size", 20)
	card.add_theme_font_override("font", bold_font)
	card.draw.connect(_wash.bind(card, tint, i))
	card.add_theme_constant_override("h_separation", 8)
	var icon := Image.new()
	icon.load_svg_from_string('<svg xmlns="http://www.w3.org/2000/svg" width="36" height="36" viewBox="0 0 32 32"><path fill="none" stroke="#%s" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" d="%s"/></svg>' % [tint.to_html(false), ICONS[i]], 2.0)
	card.icon = ImageTexture.create_from_image(icon)
	card.add_theme_constant_override("icon_max_width", 30)
	card.pressed.connect(_select.bind(i))
	left.add_child(card)
	cards.append(card)
	for state in ["normal", "hover", "pressed"]:
		var box := UITheme.make_box(Color("111f29"), LINE if state == "normal" else Color("cef3ff"), 1, 12, 14, 10)
		box.border_width_left = 4
		box.content_margin_bottom = 72
		card.add_theme_stylebox_override(state, box)
	card.add_theme_color_override("font_color", tint)
	card.add_theme_color_override("font_hover_color", tint)
	card.add_theme_color_override("font_pressed_color", tint)
	var info := VBoxContainer.new()
	card.add_child(info)
	info.set_anchors_and_offsets_preset(PRESET_FULL_RECT, PRESET_MODE_MINSIZE, 14)
	info.mouse_filter = MOUSE_FILTER_IGNORE
	info.add_theme_constant_override("separation", 4)
	var rank := _label(info, 15)
	rank.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	ranks.append(rank)
	var gap := Control.new()
	gap.mouse_filter = MOUSE_FILTER_IGNORE
	gap.size_flags_vertical = SIZE_EXPAND_FILL
	info.add_child(gap)
	var bar := ProgressBar.new()
	bar.mouse_filter = MOUSE_FILTER_IGNORE
	bar.custom_minimum_size.y = 8
	bar.show_percentage = false
	bar.add_theme_stylebox_override("background", UITheme.make_box(Color("071116"), LINE, 0, 4, 0, 0))
	bar.add_theme_stylebox_override("fill", UITheme.make_box(tint, tint, 0, 4, 0, 0))
	info.add_child(bar)
	bars.append(bar)
	for n in range(2, 10):
		var mark := ColorRect.new()
		mark.mouse_filter = MOUSE_FILTER_IGNORE
		mark.color = Color("10191d")
		bar.add_child(mark)
		mark.anchor_left = float(GameDB.talents.ranks["rank_%d" % n]) / GameDB.talents.ranks.rank_10
		mark.anchor_right = mark.anchor_left
		mark.anchor_bottom = 1
		mark.offset_right = 2
	var row := HBoxContainer.new()
	row.mouse_filter = MOUSE_FILTER_IGNORE
	info.add_child(row)
	var xp := _label(row, 16)
	xp.size_flags_horizontal = SIZE_EXPAND_FILL
	amounts.append(xp)
	distances.append(_label(row, 15, MUTED))
	perks.append(_label(info, 15, MUTED))


func _build_article(body: Control) -> void:
	body.add_child(article)
	article.size_flags_horizontal = SIZE_EXPAND_FILL
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 7)
	article.add_child(column)
	heading = _label(column, 14, MUTED)
	title = _label(column, 21, TEXT, true)
	current = _label(column, 17)
	future = _label(column, 15, MUTED)
	column.add_child(perk_box)
	perk_box.draw.connect(func() -> void: _wash(perk_box, COLORS[selected], -1))
	var perk := VBoxContainer.new()
	perk_box.add_child(perk)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	perk.add_child(row)
	var key := _label(row, 16)
	key.text = "T"
	var key_style := UITheme.make_box(Color("243644"), Color("627689"), 1, 5, 8, 2)
	key_style.border_width_bottom = 3
	key.add_theme_stylebox_override("normal", key_style)
	detail = _label(row, 17, TEXT, true)
	detail.size_flags_horizontal = SIZE_EXPAND_FILL
	description = _label(perk, 16)
	requirements = _label(column, 17)
	changes = _label(column, 16, Color("bccbd7"))
	for label in [current, future, detail, description, requirements, changes]:
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	changes.size_flags_vertical = SIZE_EXPAND_FILL
	column.add_child(controls)
	row = HBoxContainer.new()
	row.add_theme_constant_override("separation", 5)
	controls.add_child(row)
	_button(row, "+1", _increase.bind(1000))
	_button(row, "+10", _increase.bind(10000))
	_button(row, "TAL_TO_GOAL", _add.bind(true))
	_button(row, "TAL_SUPPORT", _increase.bind(0, true))
	amount.text = "10"
	amount.alignment = HORIZONTAL_ALIGNMENT_CENTER
	amount.size_flags_horizontal = SIZE_EXPAND_FILL
	amount.custom_minimum_size.x = 76
	amount.add_theme_font_size_override("font_size", 15)
	amount.add_theme_stylebox_override("normal", UITheme.make_box(Color("0c171f"), LINE, 1, 7, 6, 4))
	amount.text_submitted.connect(func(_text: String) -> void: _add(false))
	row.add_child(amount)
	_button(row, "+ XP", _add.bind(false))
	column.add_child(recipes)
	for id in ["flare", "patch_kit"]:
		_button(recipes, "", _produce.bind(id))


func _set_message(text: String) -> void:
	message.text = text
	message.visible = not text.is_empty()


func _submit() -> void:
	if not stats.valid_plan(plan):
		return
	if not confirm_specialization_loss and _blocks_specialization():
		confirm_specialization_loss = true
		_set_message(GameDB.t("TAL_WARNING"))
		confirm.text = GameDB.t("TAL_SURE")
		return
	confirm.disabled = true
	stats.allocation_requested.emit(plan.duplicate(), version)


func _blocks_specialization() -> bool:
	var cfg := GameDB.talents
	var goal := roundi(cfg.ranks["rank_%d" % int(cfg.progression.perk_rank)] * 1000)
	var support := Rules.support_milli(cfg, goal)
	for i in range(3):
		var minimum := maxi(goal, plan[i]) + maxi(support, plan[(i + 1) % 3]) + maxi(support, plan[(i + 2) % 3])
		if minimum <= roundi(cfg.progression.budget_xp * 1000):
			return false
	return true


func _produce(id: String) -> void:
	stats.craft_requested.emit(id)


func _select(index: int) -> void:
	selected = index
	refresh()


func reset() -> void:
	if stats and stats.area != "base" and stats.perk() == "engineering":
		selected = 2
	version = -1
	refresh()


func _threshold(rank: int) -> int:
	return roundi(GameDB.talents.ranks["rank_%d" % rank] * 1000)


func _add(to_threshold: bool) -> void:
	if to_threshold:
		_increase(0)
		return
	var input := amount.text.strip_edges().replace(",", ".")
	if not xp_pattern.search(input) or input.to_float() <= 0:
		_set_message(GameDB.t("TAL_BAD_AMOUNT"))
		return
	_increase(roundi(input.to_float() * 1000))


func _increase(delta: int, support_all := false) -> void:
	if stats.area != "base" or stats.penalized:
		return
	var cfg := GameDB.talents
	var rank := Rules.rank_for(cfg, plan[selected])
	var target := plan.duplicate()
	if rank == 10 or target[selected] + delta > _threshold(10):
		_set_message(GameDB.t("TAL_MAX"))
		return
	target[selected] = target[selected] + delta if delta else _threshold(rank + 1)
	var support := Rules.support_milli(cfg, target[selected])
	if support_all:
		for j in 3:
			target[j] = maxi(target[j], support)
	if not stats.valid_plan(target):
		var total: int = target[0] + target[1] + target[2] + stats.legacy_pool
		if target.min() < support:
			_set_message(GameDB.t("TAL_INVALID") % fmt(support))
		elif total > roundi(cfg.progression.budget_xp * 1000):
			_set_message(GameDB.t("TAL_BUDGET"))
		else:
			_set_message(GameDB.t("TAL_LOW") % fmt(total - stats.held()))
		return
	plan = target
	refresh()


func fmt(value: int) -> String:
	var parts := ("%.3f" % (value / 1000.0)).split(".")
	var whole := parts[0]
	var fraction := parts[1].rstrip("0")
	var ru := GameDB.current_locale == "ru"
	for i in range(whole.length() - 3, 0, -3):
		whole = whole.insert(i, " " if ru else ",")
	return whole if fraction.is_empty() else whole + ("," if ru else ".") + fraction


func _forecast(branches: Array, free: int) -> String:
	var p: Dictionary = GameDB.talents.progression
	var loss := stats.legacy_pool - stats.remaining(stats.legacy_pool, p.death_loss_pct)
	var state := GameDB.t("TAL_STAYS") % GameDB.t("TAL_NONE")
	var goal := _threshold(int(p.perk_rank))
	for i in 3:
		var after := stats.remaining(branches[i], p.death_loss_pct)
		loss += branches[i] - after
		if branches[i] >= goal:
			state = GameDB.t("TAL_OFF" if after < goal else "TAL_STAYS") % GameDB.t(PERKS[i])
	return GameDB.t("TAL_LOSSES") % [fmt(free - stats.remaining(free, p.free_loss_pct)), fmt(loss)] + "  ·  " + state


func _effects(rank: int) -> String:
	var step := rank - 1
	var r := PlayerStatsComponent.get_rpg_cfg()
	var effects := [
		GameDB.t("TAL_WEIGHT") % [r.base_weight_limit + step * r.weight_per_str, r.base_stamina + step * r.stamina_per_end, step * r.str_throw_bonus_per_lvl * 100] + "  ·  " + GameDB.t("TAL_PENALTY") % (step * r.str_penalty_mitigation_per_lvl * 100),
		GameDB.t("TAL_SPEED") % [step * r.agi_speed_bonus_per_lvl * 100, step * r.crit_chance_per_agi * 100, step * r.agi_sprint_cost_reduction_per_lvl * 100] + "  ·  " + GameDB.t("TAL_REGEN") % (step * r.end_stamina_regen_per_lvl * 100),
		GameDB.t("TAL_DRILL") % [step * r.eng_dig_speed_per_lvl * 100, step * r.eng_battery_reduction_per_lvl * 100, step * r.end_survival_drain_reduction_per_lvl * 100]]
	return effects[selected]


func _show_detail(rank: int, goal: int) -> void:
	var cfg := GameDB.talents
	var w: Dictionary = cfg.workshop
	var descriptions := [
		GameDB.t("TAL_EXO_INFO") % [cfg.exoframe.extra_slots, cfg.exoframe.carry_kg, cfg.exoframe.boost_sec, cfg.exoframe.boost_relief_pct, cfg.exoframe.boost_cooldown_sec],
		GameDB.t("TAL_ECHO_INFO") % [cfg.echo.listen_sec, cfg.echo.targets, cfg.echo.range_m, cfg.echo.cooldown_sec],
		GameDB.t("TAL_CRAFT_INFO") % [w.craft_sec, w.crafts_per_raid - stats.crafts, w.cloth_each, w.flare_count, GameDB.get_item_display_name(w.flare_material), w.patch_count, GameDB.get_item_display_name(w.patch_material)]]
	var tint: Color = COLORS[selected]
	var box := UITheme.make_box(Color("121e29"), tint, 0, 12, 14, 10)
	box.border_width_top = 2
	article.add_theme_stylebox_override("panel", box)
	box = UITheme.make_box(Color("101c25"), tint, 0, 6, 10, 8)
	box.border_width_left = 3
	perk_box.add_theme_stylebox_override("panel", box)
	heading.text = GameDB.t("TAL_PREVIEW" if stats.area == "base" else "TAL_CURRENT").to_upper()
	title.add_theme_color_override("font_color", tint)
	title.text = GameDB.t(TITLES[selected]) + "  ·  " + str(rank)
	current.text = _effects(rank)
	future.visible = rank < 10
	if rank < 10:
		future.text = GameDB.t("TAL_AT") % (rank + 1) + "  ·  " + _effects(rank + 1)
	var state := GameDB.t("TAL_ACTIVE" if stats.invested[selected] >= goal else "TAL_AFTER_APPLY")
	if plan[selected] < goal:
		state = GameDB.t("TAL_NEED") % fmt(goal - plan[selected])
	detail.add_theme_color_override("font_color", tint)
	detail.text = GameDB.t(PERKS[selected]) + "  ·  " + state
	description.text = descriptions[selected]
	if selected != 2:
		description.text += " " + GameDB.t("TAL_CHARGE") % (cfg.exoframe.boost_cost_pct if selected == 0 else cfg.echo.cost_pct)
	var next := _threshold(mini(rank + 1, 10))
	var need := Rules.support_milli(cfg, next)
	var support: PackedStringArray = []
	var draft: PackedStringArray = []
	for i in 3:
		var branch := GameDB.t(TITLES[i])
		if i != selected:
			support.append(branch + (" ✓" if plan[i] >= need else " +" + fmt(need - plan[i])))
		var change := branch + " " + fmt(stats.invested[i])
		if plan[i] != stats.invested[i]:
			change += " → " + fmt(plan[i])
		draft.append(change)
	requirements.text = GameDB.t("TAL_FOR") % fmt(next) + "     " + "  ·  ".join(support) if rank < 10 else GameDB.t("TAL_MAX")
	changes.text = "  /  ".join(draft)


func _show_card(i: int, goal: int) -> void:
	var cfg := GameDB.talents
	var level := Rules.rank_for(cfg, plan[i])
	var after := stats.remaining(plan[i], cfg.progression.death_loss_pct)
	var tint: Color = COLORS[i]
	var bonus := stats.get_effective_stat_level(stats.IDS[i]) - stats.get_stat_level(stats.IDS[i])
	var style := cards[i].get_theme_stylebox("normal") as StyleBoxFlat
	style.bg_color = Color("101c25") if selected == i else Color("111f29")
	style.border_color = tint if selected == i else LINE
	cards[i].text = GameDB.t(TITLES[i])
	ranks[i].text = GameDB.t("TAL_RANK") % level + (" (%+d)" % bonus if bonus else "")
	amounts[i].text = fmt(plan[i]) + " XP"
	distances[i].text = GameDB.t("TAL_TO_RANK") % [level + 1, fmt(_threshold(level + 1) - plan[i])] if level < 10 else GameDB.t("TAL_MAX")
	perks[i].text = ("◆ " if plan[i] >= goal else "◇ ") + GameDB.t(PERKS[i]) + " · " + (GameDB.t("TAL_REACHED") if plan[i] >= goal else GameDB.t("TAL_FROM") % cfg.progression.perk_rank)
	bars[i].max_value = _threshold(10)
	bars[i].value = plan[i]
	cards[i].tooltip_text = GameDB.t("TAL_AFTER") % [fmt(stats.invested[i]), fmt(plan[i]), fmt(after), Rules.rank_for(cfg, after)]


func refresh() -> void:
	if not stats or cards.size() != 3 or GameDB.talents.is_empty():
		return
	if version != stats.revision or last_area != stats.area or plan != last_plan:
		confirm_specialization_loss = false
		confirm.text = GameDB.t("TAL_APPLY")
	if version != stats.revision or last_area != stats.area:
		if stats.area == "base":
			for i in Rules.AREAS.size():
				zone_picker.select(i)
				if stats.held() < roundi(GameDB.talents[Rules.AREAS[i]].cap_xp * 1000):
					break
		else:
			zone_picker.select(Rules.AREAS.find(stats.area))
		plan = stats.invested.duplicate()
		version = stats.revision
		last_area = stats.area
	last_plan = plan.duplicate()
	var cfg := GameDB.talents
	var p: Dictionary = cfg.progression
	var total: int = plan[0] + plan[1] + plan[2]
	var left := stats.held() - stats.legacy_pool - total
	var base := stats.area == "base"
	var cost := stats.free_milli - left
	var goal := _threshold(int(p.perk_rank))
	controls.visible = base and not stats.penalized
	confirm.disabled = not stats.valid_plan(plan)
	undo.disabled = not base or cost == 0
	recipes.visible = not base and stats.perk() == "engineering" and selected == 2
	for recipe in recipes.get_children():
		recipe.disabled = stats.crafts >= cfg.workshop.crafts_per_raid or stats.penalized
	values[0].text = GameDB.t("TAL_BASE" if base else "TAL_FIELD")
	status.text = fmt(left) + " XP"
	status.tooltip_text = GameDB.t("TAL_TOTAL") % fmt(stats.earned_milli)
	values[2].text = fmt(total) + " / " + fmt(roundi(p.budget_xp * 1000))
	captions[3].text = GameDB.t("TAL_DRAFT" if base else "TAL_EARNED").to_upper()
	values[3].text = "+" + fmt(cost if base else stats.raid_xp) + " XP"
	for i in 3:
		_show_card(i, goal)
	var rank := Rules.rank_for(cfg, plan[selected])
	_show_detail(rank, goal)
	risk.text = _forecast(stats.invested, stats.free_milli)
	if cost:
		risk.text += "\n" + GameDB.t("TAL_PLANNED") + "    " + _forecast(plan, left)
	depth.text = GameDB.t("TAL_RATE").to_upper()
	zone_picker.disabled = not base
	_preview_area(zone_picker.selected)
	if base:
		var limit := roundi(p.lead_xp * 1000 + p.support_factor * mini(plan[(selected + 1) % 3], plan[(selected + 2) % 3]))
		if confirm_specialization_loss:
			_set_message(GameDB.t("TAL_WARNING"))
		else:
			_set_message(GameDB.t("TAL_LIMIT") % fmt(limit) if rank < 10 and _threshold(rank + 1) > limit else "")
	else:
		_set_message(GameDB.t("TAL_REFUND") % fmt(stats.legacy_pool) if stats.legacy_pool else GameDB.t("TAL_READ_ONLY"))


func _preview_area(index: int) -> void:
	if index < 0:
		rate.text = "—"
		return
	var zone: String = Rules.AREAS[index]
	var cfg := GameDB.talents
	var pct := Rules.rate(cfg, zone, stats.held()) * 100
	rate.text = "%s / %s XP  ·  %.1f%%" % [fmt(stats.held()), fmt(roundi(cfg[zone].cap_xp * 1000)), pct]
	if pct == 0 and zone != Rules.AREAS[-1]:
		rate.text += "  ·  " + GameDB.t("TAL_DEEPER")
