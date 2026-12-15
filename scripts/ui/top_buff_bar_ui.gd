class_name TopBuffBarUI extends HBoxContainer
# Верхняя строка баффов и дебаффов. Кеширует сигнатуру: плашки пересоздаются
# только при изменении содержимого, поэтому тултипы при наведении не сбрасываются.

var survival: SuitSurvivalComponent = null
var inventory: InventoryComponent = null
var stats: PlayerStatsComponent = null
var _refresh_accum: float = 0.0

var _last_buff_count: int = 0
var _last_debuff_count: int = 0
var _last_signature: String = ""


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	alignment = BoxContainer.ALIGNMENT_CENTER
	add_theme_constant_override("separation", 8)
	anchor_left = 0.0
	anchor_right = 1.0
	anchor_top = 0.0
	anchor_bottom = 0.0
	offset_top = 12.0
	offset_bottom = 44.0


func bind_sources(surv: SuitSurvivalComponent, inv: InventoryComponent, st: PlayerStatsComponent) -> void:
	survival = surv
	inventory = inv
	stats = st
	_last_signature = ""
	refresh()


func get_buff_count() -> int:
	return _last_buff_count


func get_debuff_count() -> int:
	return _last_debuff_count


func _process(delta: float) -> void:
	_refresh_accum += delta
	if _refresh_accum >= 0.25:
		_refresh_accum = 0.0
		refresh()


func refresh() -> void:
	var buffs: Array[Dictionary] = []
	var debuffs: Array[Dictionary] = []

	if survival:
		for bid in survival.active_buffs.keys():
			var left: float = float(survival.active_buffs[bid])
			if left <= 0.0:
				continue
			match str(bid):
				"well_fed":
					var db: Node = get_node_or_null("/root/GameDB")
					var title: String = db.call("t", "BUFF_WELL_FED_NAME", "СЫТОСТЬ") if db != null else "СЫТОСТЬ"
					var tip: String = db.call("t", "BUFF_WELL_FED_TIP", "+1 к силе и выносливости") if db != null else "+1 к силе и выносливости"
					buffs.append({"text": "● %s %dс" % [title, ceili(left)], "tip": tip, "col": Color(0.28, 0.88, 0.62)})
				"adrenaline":
					buffs.append({"text": "⚡ АДРЕНАЛИН %dс" % ceili(left), "tip": "+30% скорость, +35% бурение", "col": Color(0.28, 0.88, 0.62)})
				"coagulant":
					buffs.append({"text": "🛡 КОАГУЛЯНТ %dс" % ceili(left), "tip": "Отсчёт до смерти приостановлен", "col": Color(0.25, 0.82, 0.96)})
				_:
					buffs.append({"text": "✦ %s %dс" % [str(bid).to_upper(), ceili(left)], "tip": "Активный бафф", "col": Color(0.35, 0.90, 0.55)})

		if not survival.safe_zone:
			var o2_pct: float = survival.oxygen / maxf(survival.max_oxygen, 1.0)
			if inventory != null and inventory.o2_tank_slot.get("item") == null:
				debuffs.append({"text": "⚠ НЕТ БАЛЛОНА O2", "tip": "Установите баллон O2 в слот костюма!", "col": Color(1.0, 0.22, 0.20)})
			elif o2_pct <= 0.15:
				debuffs.append({"text": "⚠ O2 КРИТИЧНО %d%%" % roundi(o2_pct * 100.0), "tip": "Запас кислорода почти на нуле! Срочно замените баллон.", "col": Color(1.0, 0.22, 0.20)})
			elif o2_pct <= 0.30:
				debuffs.append({"text": "💨 O2 НИЗКИЙ %d%%" % roundi(o2_pct * 100.0), "tip": "Запас кислорода ниже 30%. Подготовьте запасной баллон.", "col": Color(1.0, 0.72, 0.18)})

			var bat_pct: float = survival.battery / maxf(survival.max_battery, 1.0)
			if inventory != null and inventory.battery_slot.get("item") == null:
				debuffs.append({"text": "🔋 НЕТ БАТАРЕИ", "tip": "Нет аккумулятора: бур и фонарик не работают.", "col": Color(0.95, 0.52, 0.18)})
			elif bat_pct <= 0.15:
				debuffs.append({"text": "🔋 ЗАРЯД %d%%" % roundi(bat_pct * 100.0), "tip": "Низкий заряд аккумулятора.", "col": Color(1.0, 0.74, 0.20)})

		if survival.breaches > 0:
			debuffs.append({"text": "⚠ ПРОБОИНЫ ×%d" % survival.breaches, "tip": "Утечка O2 и шум! Заклейте заплаткой.", "col": Color(0.98, 0.26, 0.22)})
		if survival.food < 20.0:
			debuffs.append({"text": "🍖 ГОЛОД", "tip": "Низкая сытость: штраф к скорости и расходу O2.", "col": Color(0.95, 0.58, 0.18)})
		if survival.water < 20.0:
			debuffs.append({"text": "💧 ЖАЖДА", "tip": "Обезвоживание: штраф к скорости и расходу O2.", "col": Color(0.95, 0.48, 0.20)})
		if survival.is_exhausted:
			debuffs.append({"text": "😮‍💨 ИСТОЩЕНИЕ", "tip": "Стамина на нуле — бег недоступен до восстановления 20%.", "col": Color(0.92, 0.38, 0.25)})

	if inventory and stats:
		var enc: Dictionary = stats.get_encumbrance_info(inventory.get_total_weight())
		if int(enc.get("tier", 0)) >= 2:
			debuffs.append({
				"text": "⚖ %s" % str(enc["name"]).to_upper(),
				"tip": str(enc["tooltip"]),
				"col": enc["color"] as Color,
			})

	_last_buff_count = buffs.size()
	_last_debuff_count = debuffs.size()

	var sig_parts: PackedStringArray = []
	for b in buffs:
		sig_parts.append("B:" + str(b["text"]))
	for d in debuffs:
		sig_parts.append("D:" + str(d["text"]))
	var sig: String = "|".join(sig_parts)
	if sig == _last_signature:
		return
	_last_signature = sig

	for ch in get_children():
		ch.queue_free()

	for b in buffs:
		add_child(_make_badge(b["text"], b["tip"], b["col"], true))

	if not buffs.is_empty() and not debuffs.is_empty():
		var sep := VSeparator.new()
		sep.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(sep)

	for d in debuffs:
		add_child(_make_badge(d["text"], d["tip"], d["col"], false))


func _make_badge(label_text: String, tip: String, accent: Color, is_buff: bool) -> PanelContainer:
	var p := PanelContainer.new()
	p.tooltip_text = tip
	p.mouse_filter = Control.MOUSE_FILTER_PASS
	var bg: Color = Color(0.05, 0.14, 0.12, 0.88) if is_buff else Color(0.18, 0.06, 0.06, 0.88)
	p.add_theme_stylebox_override("panel", UITheme.make_box(bg, accent, 1, 5, 10, 4))

	var lbl := Label.new()
	lbl.text = label_text
	lbl.modulate = accent.lightened(0.22)
	lbl.add_theme_font_size_override("font_size", 12)
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(lbl)
	return p
