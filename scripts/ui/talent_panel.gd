extends VBoxContainer

const COLORS := [Color("ffc481"), Color("71e1cb"), Color("89bdff")]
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
var status := Label.new()
var risk := Label.new()
var detail := RichTextLabel.new()
var cards: Array[Button] = []
var bars: Array[ProgressBar] = []
var controls := HBoxContainer.new()
var recipes := HBoxContainer.new()
var confirm := Button.new()
var amount := SpinBox.new()
var message := Label.new()


func _ready() -> void:
	custom_minimum_size = Vector2(720, 390)
	add_theme_constant_override("separation", 10)
	status.add_theme_font_size_override("font_size", 17)
	status.modulate = Color("96ebdb")
	add_child(status)
	var body := HBoxContainer.new()
	body.size_flags_vertical = SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 14)
	add_child(body)
	var left := VBoxContainer.new()
	left.custom_minimum_size.x = 260
	left.add_theme_constant_override("separation", 6)
	body.add_child(left)
	for i in range(3):
		var button := Button.new()
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.size_flags_vertical = SIZE_EXPAND_FILL
		button.add_theme_color_override("font_color", COLORS[i])
		button.pressed.connect(_select.bind(i))
		left.add_child(button)
		cards.append(button)
		var bar := ProgressBar.new()
		bar.show_percentage = false
		bar.custom_minimum_size.y = 6
		bar.add_theme_stylebox_override("fill", UITheme.make_box(COLORS[i], COLORS[i], 0, 2, 0, 0))
		left.add_child(bar)
		bars.append(bar)
	detail.bbcode_enabled = true
	detail.size_flags_horizontal = SIZE_EXPAND_FILL
	detail.add_theme_stylebox_override("normal", UITheme.make_box(Color("121e29"), Color("304354"), 1, 6, 14, 12))
	body.add_child(detail)
	add_child(message)
	add_child(controls)
	amount.min_value = 0.001
	amount.max_value = GameDB.talents.progression.budget_xp
	amount.step = 0.001
	amount.value = 10
	amount.custom_minimum_size.x = 115
	controls.add_child(amount)
	_button(controls, "+ XP", _add.bind(false))
	_button(controls, GameDB.t("TAL_NEXT"), _add.bind(true))
	_button(controls, GameDB.t("TAL_UNDO"), reset)
	confirm.text = GameDB.t("TAL_APPLY")
	confirm.modulate = Color("90f4d2")
	confirm.pressed.connect(_submit)
	controls.add_child(confirm)
	add_child(recipes)
	for id in ["flare", "patch_kit"]:
		_button(recipes, GameDB.get_item_display_name(id), _produce.bind(id))
	risk.modulate = Color("ffc397")
	risk.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(risk)
	reset()


func _button(row: Control, title: String, callback: Callable) -> void:
	var button := Button.new()
	button.text = title
	button.pressed.connect(callback)
	row.add_child(button)


func _submit() -> void:
	if not stats.valid_plan(plan):
		return
	if not confirm_specialization_loss and _blocks_specialization():
		confirm_specialization_loss = true
		message.text = GameDB.t("TAL_WARNING")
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
	version = -1
	refresh()


func _add(auto: bool) -> void:
	var cfg := GameDB.talents
	var next := Rules.rank_for(cfg, plan[selected]) + 1
	if next > 10:
		return
	var target := plan.duplicate()
	target[selected] = roundi(cfg.ranks["rank_%d" % next] * 1000) if auto else plan[selected] + roundi(amount.value * 1000)
	var support := Rules.support_milli(cfg, target[selected])
	if auto:
		for j in range(3):
			target[j] = maxi(target[j], support)
	if not stats.valid_plan(target):
		message.text = GameDB.t("TAL_INVALID") % fmt(support)
		return
	plan = target
	refresh()


static func fmt(value: int) -> String:
	return String.num(value / 1000.0, 3).replace(".", ",")


func refresh() -> void:
	if not stats or cards.size() != 3 or GameDB.talents.is_empty():
		return
	if version != stats.revision or last_area != stats.area or plan != last_plan:
		confirm_specialization_loss = false
		confirm.text = GameDB.t("TAL_APPLY")
	if version != stats.revision or last_area != stats.area:
		plan = stats.invested.duplicate()
		version = stats.revision
		last_area = stats.area
	last_plan = plan.duplicate()
	var cfg := GameDB.talents
	var p: Dictionary = cfg.progression
	var total: int = plan[0] + plan[1] + plan[2]
	var left := stats.held() - stats.legacy_pool - total
	var base := stats.area == "base"
	controls.visible = base
	confirm.disabled = not stats.valid_plan(plan)
	recipes.visible = not base and stats.perk() == "engineering"
	status.text = GameDB.t("TAL_STATUS") % [fmt(left), fmt(total), int(p.budget_xp), fmt(stats.raid_xp)]
	var lost := left - stats.remaining(left, p.free_loss_pct)
	var lost_invested := stats.legacy_pool - stats.remaining(stats.legacy_pool, p.death_loss_pct)
	var dropped := ""
	for i in range(3):
		var level := Rules.rank_for(cfg, plan[i])
		var after := stats.remaining(plan[i], p.death_loss_pct)
		lost_invested += plan[i] - after
		if level >= p.perk_rank and Rules.rank_for(cfg, after) < p.perk_rank:
			dropped = "   ↓ " + GameDB.t(PERKS[i])
		var tint: Color = COLORS[i]
		cards[i].add_theme_stylebox_override("normal", UITheme.make_box(Color("1c3340") if i == selected else Color("13212c"), tint if selected == i else Color("304050"), 1, 5, 10, 5))
		var bonus := stats.get_effective_stat_level(stats.IDS[i]) - stats.get_stat_level(stats.IDS[i])
		cards[i].text = "%s  %d%s     %s XP\n%s  %s" % [GameDB.t(TITLES[i]), level, " (+%d)" % bonus if bonus else "", fmt(plan[i]), "◆" if level >= p.perk_rank else "◇", GameDB.t(PERKS[i])]
		bars[i].max_value = cfg.ranks.rank_10
		bars[i].value = plan[i] / 1000.0
		cards[i].tooltip_text = GameDB.t("TAL_AFTER") % [fmt(stats.invested[i]), fmt(plan[i]), fmt(after), Rules.rank_for(cfg, after)]
	risk.text = GameDB.t("TAL_RISK") % [fmt(lost), fmt(lost_invested)] + dropped
	status.tooltip_text = GameDB.t("TAL_TOTAL") % fmt(stats.earned_milli)
	var rank := Rules.rank_for(cfg, plan[selected])
	var next := roundi(cfg.ranks["rank_%d" % mini(rank + 1, 10)] * 1000)
	var step := rank - 1
	var r := PlayerStatsComponent.get_rpg_cfg()
	var effects := [
		GameDB.t("TAL_WEIGHT") % [r.base_weight_limit + step * r.weight_per_str, r.base_stamina + step * r.stamina_per_end, step * r.str_throw_bonus_per_lvl * 100],
		GameDB.t("TAL_SPEED") % [step * r.agi_speed_bonus_per_lvl * 100, step * r.crit_chance_per_agi * 100, step * r.agi_sprint_cost_reduction_per_lvl * 100],
		GameDB.t("TAL_DRILL") % [step * r.eng_dig_speed_per_lvl * 100, step * r.eng_battery_reduction_per_lvl * 100, step * r.end_survival_drain_reduction_per_lvl * 100]]
	var w: Dictionary = cfg.workshop
	var descriptions := [
		GameDB.t("TAL_EXO_INFO") % [cfg.exoframe.extra_slots, cfg.exoframe.carry_kg, cfg.exoframe.boost_sec, cfg.exoframe.boost_relief_pct, cfg.exoframe.boost_cooldown_sec],
		GameDB.t("TAL_ECHO_INFO") % [cfg.echo.listen_sec, cfg.echo.targets, cfg.echo.range_m, cfg.echo.cooldown_sec],
		GameDB.t("TAL_CRAFT_INFO") % [w.craft_sec, w.crafts_per_raid - stats.crafts, w.cloth_each, w.flare_count, GameDB.get_item_display_name(w.flare_material), w.patch_count, GameDB.get_item_display_name(w.patch_material)]]
	var heading := "[color=#%s][b]%s   /   %d[/b][/color]" % [COLORS[selected].to_html(false), GameDB.t(TITLES[selected]), rank]
	var perk_xp := roundi(cfg.ranks["rank_%d" % int(p.perk_rank)] * 1000)
	detail.text = heading + "\n" + effects[selected] + "\n\n" + (GameDB.t("TAL_THRESHOLD") % [fmt(next - plan[selected]), fmt(Rules.support_milli(cfg, next))] if rank < 10 else "MAX") + "\n\n[b][T]  " + GameDB.t(PERKS[selected]) + "   ·   " + (GameDB.t("TAL_READY") if rank >= p.perk_rank else fmt(perk_xp - plan[selected]) + " XP") + "[/b]\n" + descriptions[selected]
	if base:
		if confirm_specialization_loss:
			message.text = GameDB.t("TAL_WARNING")
			return
		message.text = GameDB.t("TAL_PLAN") % [fmt(stats.free_milli - left), p.lead_xp]
	else:
		if stats.legacy_pool > 0:
			message.text = GameDB.t("TAL_REFUND") % fmt(stats.legacy_pool)
			return
		message.text = GameDB.t("TAL_RAID") % [Rules.rate(cfg, stats.area, stats.held()) * 100, cfg[stats.area].cap_xp]
