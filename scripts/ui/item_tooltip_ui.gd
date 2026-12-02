class_name ItemTooltipUI extends PanelContainer

var _name_label: Label
var _type_label: Label
var _desc_label: Label
var _stats_label: Label
var _hint_label: Label


func _init() -> void:
	visible = false
	top_level = true
	z_index = 200
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(230, 0)

	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.06, 0.07, 0.10, 0.96)
	style.border_color = Color(0.45, 0.65, 0.85, 0.9)
	style.set_border_width_all(1)
	style.set_corner_radius_all(5)
	style.set_content_margin_all(10)
	add_theme_stylebox_override("panel", style)

	var vbox := VBoxContainer.new()
	vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_theme_constant_override("separation", 4)
	add_child(vbox)

	_name_label = Label.new()
	_name_label.add_theme_font_size_override("font_size", 15)
	_name_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(_name_label)

	_type_label = Label.new()
	_type_label.add_theme_font_size_override("font_size", 11)
	_type_label.modulate = Color(0.65, 0.78, 0.9)
	_type_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(_type_label)

	var sep := HSeparator.new()
	sep.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(sep)

	_desc_label = Label.new()
	_desc_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_desc_label.custom_minimum_size = Vector2(220, 0)
	_desc_label.add_theme_font_size_override("font_size", 12)
	_desc_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(_desc_label)

	_stats_label = Label.new()
	_stats_label.add_theme_font_size_override("font_size", 11)
	_stats_label.modulate = Color(0.82, 0.88, 0.72)
	_stats_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(_stats_label)

	_hint_label = Label.new()
	_hint_label.add_theme_font_size_override("font_size", 10)
	_hint_label.modulate = Color(0.55, 0.6, 0.68)
	_hint_label.text = "ПКМ — действия | Перетащить за пределы — выбросить"
	_hint_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(_hint_label)


func show_for_slot(slot_data: Dictionary, is_loot_slot: bool = false) -> void:
	var item: ItemData = slot_data.get("item") as ItemData
	if item == null:
		hide_tooltip()
		return

	var count: int = int(slot_data.get("count", 1))
	var meta: Dictionary = slot_data.get("meta", {})

	_name_label.text = item.display_name
	_name_label.modulate = item.icon_color.lightened(0.35)
	_type_label.text = item.get_type_display_name()
	_desc_label.text = item.short_description if not item.short_description.is_empty() else "Нет описания."

	# Кирка-топорик: уровень улучшения в заголовке, урон и заниженный вес
	var pickaxe: Dictionary = {}
	var shown_weight: float = item.weight
	if item.item_type == ItemData.ItemType.MELEE_PICKAXE:
		pickaxe = InventoryComponent.get_pickaxe_stats(item, meta)
		shown_weight = float(pickaxe.get("weight", shown_weight))
		if int(pickaxe.get("level", 0)) > 0:
			_name_label.text += " +%d" % int(pickaxe["level"])

	var lines: PackedStringArray = []
	lines.append("Вес: %.2f кг (всего: %.2f кг)" % [shown_weight, shown_weight * count])
	if not pickaxe.is_empty():
		lines.append("Урон: %.1f  |  Вес: %.2f кг  (Ур. %d/%d)" % [
			float(pickaxe["damage"]), float(pickaxe["weight"]),
			int(pickaxe["level"]), int(pickaxe["max_level"])
		])
		lines.append("Добыча: %s" % InventoryComponent.get_pickaxe_tier_unlock_label(int(pickaxe["level"])))
	if item.max_stack > 1:
		lines.append("Количество: %d / %d" % [count, item.max_stack])
	if InventoryComponent.has_durability_type(item.item_type) or meta.has("durability"):
		var max_d: float = maxf(float(meta.get("max_durability", InventoryComponent.DEFAULT_MAX_DURABILITY)), 1.0)
		var cur_d: float = float(meta.get("durability", max_d))
		var dur_pct: float = (cur_d / max_d) * 100.0
		var eff_pct: float = InventoryComponent.get_efficiency_mult(slot_data) * 100.0
		var state_txt: String = InventoryComponent.get_durability_state_label(slot_data)
		lines.append("Прочность: %.0f / %.0f (%.0f%%) — %s" % [cur_d, max_d, dur_pct, state_txt])
		if eff_pct < 99.5:
			lines.append("Эффективность: %.0f%% (требуется ремонт на Верстаке)" % eff_pct)
		else:
			lines.append("Эффективность: 100%")
	if meta.has("charge"):
		lines.append("Заряд: %.0f / %.0f" % [float(meta["charge"]), float(meta.get("max_charge", 100.0))])
	elif meta.has("slag"):
		lines.append("Шлак: %.1f / %.0f" % [float(meta["slag"]), float(meta.get("capacity", 100.0))])
	elif meta.has("total"):
		lines.append("Руда: %.1f / %.0f" % [float(meta["total"]), float(meta.get("capacity", 100.0))])
		var ores_dict: Dictionary = meta.get("ores", {}) as Dictionary
		if ores_dict.is_empty():
			lines.append("Состав: пусто")
		else:
			lines.append("Состав:")
			lines.append(OreCatalog.format_ore_breakdown(ores_dict))

	_stats_label.text = "\n".join(lines)
	_hint_label.text = "2x ЛКМ — забрать | ПКМ — меню" if is_loot_slot else "ПКМ — действия | За экран — выбросить"

	visible = true
	_update_position()


func hide_tooltip() -> void:
	visible = false


func _process(_delta: float) -> void:
	if visible:
		_update_position()


func _update_position() -> void:
	var mpos: Vector2 = get_global_mouse_position() + Vector2(18, 18)
	var vp: Vector2 = get_viewport_rect().size
	if mpos.x + size.x > vp.x - 8:
		mpos.x = get_global_mouse_position().x - size.x - 12
	if mpos.y + size.y > vp.y - 8:
		mpos.y = vp.y - size.y - 8
	global_position = Vector2(maxf(4.0, mpos.x), maxf(4.0, mpos.y))
