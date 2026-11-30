class_name WorkbenchWindowUI extends DraggableWindow
# Верстак и Био-лаборатория: крафт по категориям, полный ремонт костюма
# и обслуживание оружия (заправка огнемёта / зарядка пистолета).


static func _db() -> Variant:
	var loop := Engine.get_main_loop()
	if loop is SceneTree and (loop as SceneTree).root != null:
		return (loop as SceneTree).root.get_node_or_null("GameDB")
	return null

const UPGRADE_TAB: String = "Улучшения"
const REPAIR_TAB: String = "Ремонт"

var _inv: InventoryComponent
var _survival: SuitSurvivalComponent
var _chest: BaseStationsImpl.BaseChest
var _progression: ProgressionManager
var _list_box: VBoxContainer
var _status_lbl: Label
var _filter_row: HBoxContainer
var _filter_buttons: Dictionary = {}
var _filter: String = "Все"


func _init() -> void:
	window_id = "workbench_window"
	window_title = "Верстак и Био-лаборатория"
	super._init()
	visible = false
	custom_minimum_size = Vector2(430, 420)

	var service_row := HBoxContainer.new()
	service_row.add_theme_constant_override("separation", 8)
	content_box.add_child(service_row)

	var repair_btn := Button.new()
	repair_btn.text = "Полный ремонт костюма (Корит ×%d, Хитин ×%d)" % [CraftRecipes.SUIT_REPAIR_KORIT, CraftRecipes.SUIT_REPAIR_CHITIN]
	repair_btn.focus_mode = Control.FOCUS_NONE
	repair_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	repair_btn.pressed.connect(_on_repair_suit)
	service_row.add_child(repair_btn)

	var weapon_btn := Button.new()
	weapon_btn.text = "Заправить / обслужить оружие"
	weapon_btn.focus_mode = Control.FOCUS_NONE
	weapon_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	weapon_btn.pressed.connect(_on_service_weapon)
	service_row.add_child(weapon_btn)

	content_box.add_child(HSeparator.new())

	var filter_lbl := Label.new()
	filter_lbl.text = "Категория:"
	filter_lbl.add_theme_font_size_override("font_size", 12)
	content_box.add_child(filter_lbl)

	_filter_row = HBoxContainer.new()
	_filter_row.add_theme_constant_override("separation", 6)
	content_box.add_child(_filter_row)
	for cat in CraftRecipes.get_categories():
		var b := Button.new()
		b.text = cat
		b.focus_mode = Control.FOCUS_NONE
		b.toggle_mode = true
		b.button_pressed = (cat == _filter)
		b.pressed.connect(_on_filter_pressed.bind(cat))
		_filter_row.add_child(b)
		_filter_buttons[cat] = b

	# Вкладка постоянных улучшений снаряжения и базы
	var up_btn := Button.new()
	up_btn.text = UPGRADE_TAB
	up_btn.focus_mode = Control.FOCUS_NONE
	up_btn.toggle_mode = true
	up_btn.button_pressed = (UPGRADE_TAB == _filter)
	up_btn.pressed.connect(_on_filter_pressed.bind(UPGRADE_TAB))
	_filter_row.add_child(up_btn)
	_filter_buttons[UPGRADE_TAB] = up_btn

	# Вкладка ремонта прочности снаряжения
	var rep_btn := Button.new()
	rep_btn.text = REPAIR_TAB
	rep_btn.focus_mode = Control.FOCUS_NONE
	rep_btn.toggle_mode = true
	rep_btn.button_pressed = (REPAIR_TAB == _filter)
	rep_btn.pressed.connect(_on_filter_pressed.bind(REPAIR_TAB))
	_filter_row.add_child(rep_btn)
	_filter_buttons[REPAIR_TAB] = rep_btn

	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(410, 250)
	content_box.add_child(scroll)

	_list_box = VBoxContainer.new()
	_list_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list_box.add_theme_constant_override("separation", 8)
	scroll.add_child(_list_box)

	_status_lbl = Label.new()
	_status_lbl.text = "Ресурсы берутся из рюкзака и сундука базы."
	_status_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status_lbl.add_theme_font_size_override("font_size", 11)
	_status_lbl.modulate = Color(0.75, 0.85, 0.78)
	content_box.add_child(_status_lbl)


func open_workbench(inv: InventoryComponent, surv: SuitSurvivalComponent, chest: BaseStationsImpl.BaseChest,
		prog: ProgressionManager = null) -> void:
	_inv = inv
	_survival = surv
	_chest = chest
	_progression = prog
	refresh()
	open_window()


# Технический «чик-чик-щёлк» станции: зарядка/заправка/обслуживание
func _play_battery_click() -> void:
	if SoundManager.instance != null:
		SoundManager.instance.play_2d("battery_click_sequence", -3.0, 0.04, 150)


func _on_filter_pressed(cat: String) -> void:
	_filter = cat
	for key in _filter_buttons.keys():
		(_filter_buttons[key] as Button).button_pressed = (str(key) == cat)
	refresh()


func refresh() -> void:
	if _list_box == null:
		return
	for ch in _list_box.get_children():
		ch.queue_free()

	if _filter == UPGRADE_TAB:
		_render_upgrades()
		return

	if _filter == REPAIR_TAB:
		_render_repair()
		return

	var shown: int = 0
	for rec in CraftRecipes.get_all_recipes():
		if _filter != "Все" and str(rec.get("category", "")) != _filter:
			continue
		shown += 1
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

		_list_box.add_child(card)

	if shown == 0:
		var empty := Label.new()
		empty.text = "В этой категории пока нет рецептов."
		empty.modulate = Color(0.6, 0.65, 0.7)
		_list_box.add_child(empty)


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

	return {"card": card, "ing": ing, "btn": btn, "title": title}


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


func _render_upgrades() -> void:
	if _progression == null:
		var l := Label.new()
		l.text = "Модуль улучшений недоступен."
		l.modulate = Color(0.6, 0.65, 0.7)
		_list_box.add_child(l)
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
		_list_box.add_child(card["card"])
	# ── Улучшение надетого рюкзака (+1 ячейка за шаг, макс. +5) ──
	if _inv != null:
		var bp_item: ItemData = _inv.backpack_equip_slot.get("item") as ItemData
		if bp_item == null:
			var empty_card := _make_upgrade_card("Расширение рюкзака", "Наденьте рюкзак, чтобы добавить ячейки (до +5).")
			(empty_card["ing"] as Label).text = "Рюкзак не надет."
			(empty_card["btn"] as Button).disabled = true
			_list_box.add_child(empty_card["card"])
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
				btn.pressed.connect(func():
					if CraftRecipes.consume_item("ore_korit", need_korit, _inv, _chest) \
						and CraftRecipes.consume_item("mite_chitin", need_chitin, _inv, _chest):
						_inv.upgrade_equipped_backpack()
						_play_battery_click()
						_status_lbl.text = "Рюкзак расширен! Теперь %d ячеек." % _inv.get_backpack_capacity()
						refresh()
				)
			_list_box.add_child(bp_card["card"])

	# ── Улучшение кирки-топорика (+1 уровень за шаг, макс. +3) ──
	if _inv != null:
		var pk_max_tier: int = 3
		var db: Variant = _db()
		if db != null:
			pk_max_tier = int(db.get_weapon("pickaxe_hatchet").get("max_upgrade_tier", 3))
		var pk: Dictionary = _inv.find_upgradable_pickaxe()
		var pk_card := _make_upgrade_card(
			"Улучшение кирки-топорика",
			"Каждый уровень: +урон и −вес кирки (макс. +%d)." % pk_max_tier
		)
		var pk_ing: Label = pk_card["ing"]
		var pk_btn: Button = pk_card["btn"]
		if pk.is_empty():
			pk_ing.text = "Кирка не найдена или макс. уровень (+%d)." % pk_max_tier
			pk_ing.modulate = Color(0.75, 0.90, 0.75)
			pk_btn.text = "МАКС"
			pk_btn.disabled = true
		else:
			var pk_lvl: int = int(pk["level"])
			(pk_card["title"] as Label).text = "Улучшение кирки-топорика — +%d/%d" % [pk_lvl, int(pk["max_level"])]
			var pk_rec: Array[Dictionary] = _get_base_upgrade_recipe("pickaxe_hatchet", pk_lvl + 1)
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
				pk_ing.text = "Ур. +%d: " % [pk_lvl + 1] + ", ".join(pk_parts)
				pk_ing.modulate = Color(0.65, 0.90, 0.65) if pk_can else Color(0.85, 0.55, 0.50)
				pk_btn.disabled = not pk_can
				pk_btn.pressed.connect(_on_upgrade_pickaxe.bind(str(pk["container"]), int(pk["index"])))
		_list_box.add_child(pk_card["card"])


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
	var pk_max_tier: int = 3
	var db: Variant = _db()
	if db != null:
		pk_max_tier = int(db.get_weapon("pickaxe_hatchet").get("max_upgrade_tier", 3))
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

func _all_player_weapon_slots() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if _inv == null:
		return out
	out.append(_inv.hand_right_slot)
	out.append(_inv.hand_left_slot)
	out.append_array(_inv.chest_slots)
	out.append_array(_inv.belt_slots)
	out.append_array(_inv.backpack_slots)
	return out

# Вязник ×1 — заправка огнемёта до 100%; Люмит ×1 — зарядка лазерного пистолета до 100%.
func _on_service_weapon() -> void:
	if _inv == null:
		return
	_play_battery_click()
	# Обслуживаем любой слот, где лежит оружие: руки, карманы, пояс, рюкзак
	var slots: Array[Dictionary] = _all_player_weapon_slots()
	for slot_ref in slots:
		var it: ItemData = slot_ref.get("item") as ItemData
		if it == null or it.item_type != ItemData.ItemType.FLAMETHROWER:
			continue
		var meta: Dictionary = slot_ref.get("meta", {})
		var max_fuel: float = float(meta.get("max_charge", 100.0))
		if float(meta.get("charge", 0.0)) >= max_fuel - 0.1:
			continue
		if not CraftRecipes.consume_item("ore_vyaznik", 1, _inv, _chest):
			_status_lbl.text = "Нужен Вязник ×1, чтобы заправить огнемёт"
			return
		meta["charge"] = max_fuel
		slot_ref["meta"] = meta
		_inv.inventory_changed.emit()
		_status_lbl.text = "Огнемёт заправлен до 100% (Вязник: -1)"
		refresh()
		return

	for slot_ref2 in slots:
		var it2: ItemData = slot_ref2.get("item") as ItemData
		if it2 == null or it2.item_type != ItemData.ItemType.LASER_PISTOL:
			continue
		var meta2: Dictionary = slot_ref2.get("meta", {})
		var max_ch: float = float(meta2.get("max_charge", 100.0))
		if float(meta2.get("charge", 0.0)) >= max_ch - 0.1:
			continue
		if not CraftRecipes.consume_item("ore_lumit", 1, _inv, _chest):
			_status_lbl.text = "Нужен Люмит ×1, чтобы зарядить лазерный пистолет"
			return
		meta2["charge"] = max_ch
		slot_ref2["meta"] = meta2
		_inv.inventory_changed.emit()
		_status_lbl.text = "Лазерный пистолет заряжен до 100% (Люмит: -1)"
		refresh()
		return

	_status_lbl.text = "Нет оружия, требующего обслуживания (огнемёт и пистолет уже полны)"

# ── Вкладка «Ремонт»: восстановление прочности снаряжения ─────

func _render_repair() -> void:
	if _inv == null:
		return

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
	_list_box.add_child(top)

	if damaged.is_empty():
		var ok_lbl := Label.new()
		ok_lbl.text = "Всё снаряжение полностью исправно (100%)."
		ok_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		ok_lbl.modulate = UITheme.COL_GOOD
		_list_box.add_child(ok_lbl)
		return

	for entry in damaged:
		var can_afford: bool = _can_afford_cost(entry["cost"] as Array)
		_list_box.add_child(_make_repair_card(entry, can_afford))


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

