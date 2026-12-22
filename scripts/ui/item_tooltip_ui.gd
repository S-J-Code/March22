class_name ItemTooltipUI extends PanelContainer

var _name_label: Label
var _type_label: Label
var _desc_label: Label
var _effect_label: Label
var _stats_label: Label
var _hint_label: Label
var _body: VBoxContainer
var _fit_serial: int = 0
var _fit_viewport_width: float = 0.0
const MAX_TEXT_WIDTH: float = 360.0
const MIN_TEXT_WIDTH: float = 140.0


func _init() -> void:
	visible = false
	top_level = true
	z_index = 200
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2.ZERO

	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.06, 0.07, 0.10, 0.96)
	style.border_color = Color(0.45, 0.65, 0.85, 0.9)
	style.set_border_width_all(1)
	style.set_corner_radius_all(5)
	style.set_content_margin_all(10)
	add_theme_stylebox_override("panel", style)

	var vbox := VBoxContainer.new()
	_body = vbox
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
	_desc_label.add_theme_font_size_override("font_size", 12)
	_desc_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(_desc_label)

	_effect_label = Label.new()
	_effect_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_effect_label.add_theme_font_size_override("font_size", 12)
	_effect_label.modulate = Color(0.72, 0.9, 0.68)
	_effect_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_effect_label.visible = false
	vbox.add_child(_effect_label)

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

	# Что предмет даёт: подробное описание (эффекты еды/воды, баффы) из GameDB.
	var detail: String = item.detailed_description.strip_edges()
	if detail.is_empty() or detail == item.short_description.strip_edges():
		_effect_label.visible = false
	else:
		_effect_label.text = detail
		_effect_label.visible = true

	# Кирка-топорик: уровень улучшения в заголовке, урон и заниженный вес
	var pickaxe: Dictionary = {}
	var weight_parts: Dictionary = InventoryComponent.get_weight_breakdown(item, meta)
	var shown_weight: float = float(weight_parts.get("total", item.weight))
	if item.item_type == ItemData.ItemType.MELEE_PICKAXE:
		pickaxe = InventoryComponent.get_pickaxe_stats(item, meta)
		if int(pickaxe.get("level", 0)) > 0:
			_name_label.text += " +%d" % int(pickaxe["level"])
	elif item.item_type in [ItemData.ItemType.O2_TANK, ItemData.ItemType.ORE_CANISTER, ItemData.ItemType.SLAG_CANISTER]:
		var level: int = clampi(int(meta.get("upgrade_lvl", 0)), 0, InventoryComponent.CONTAINER_MAX_UPGRADES)
		if level > 0:
			_name_label.text += " +%d" % level

	var lines: PackedStringArray = []
	lines.append("Вес: %.2f кг (всего: %.2f кг)" % [shown_weight, shown_weight * count])
	var extra_weight: float = float(weight_parts.get("extra", 0.0))
	if extra_weight > 0.0001:
		lines.append("  Сам предмет: %.2f кг" % float(weight_parts.get("base", 0.0)))
		lines.append("  %s: %.2f кг" % [str(weight_parts.get("component", "Содержимое")), extra_weight])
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
	_fit_to_text()


# Containers grow automatically, but do not shrink on a shorter text assignment.
# Choose a bounded width from the actual font metrics, wrap long text, then reset
# the panel after the child containers have finished recalculating their height.
func _fit_to_text() -> void:
	var natural_width: float = 0.0
	var labels: Array[Label] = [_name_label, _type_label, _desc_label, _effect_label, _stats_label, _hint_label]
	for label in labels:
		if not label.visible:
			continue
		var font: Font = label.get_theme_font("font")
		var font_size: int = label.get_theme_font_size("font_size")
		for line in label.text.split("\n"):
			var line_width := font.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
			# Prose is more readable as a short paragraph; one long sentence should
			# not force a wide tooltip when the other fields are compact.
			if label == _desc_label or label == _effect_label or label == _hint_label:
				line_width = minf(line_width, 260.0)
			natural_width = maxf(natural_width, line_width)
	_fit_viewport_width = get_viewport_rect().size.x
	var max_width := maxf(1.0, minf(MAX_TEXT_WIDTH, _fit_viewport_width - 36.0))
	var width := clampf(ceilf(natural_width) + 2.0, minf(MIN_TEXT_WIDTH, max_width), max_width)
	for label in labels:
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.custom_minimum_size = Vector2(width, 0.0)
		label.size = Vector2(width, 0.0)
	_body.custom_minimum_size = Vector2(width, 0.0)
	_body.reset_size()
	reset_size()
	_update_position()
	_fit_serial += 1
	if is_inside_tree():
		_finish_fit.call_deferred(_fit_serial)


func _finish_fit(serial: int) -> void:
	if not is_inside_tree():
		return
	await get_tree().process_frame
	if serial != _fit_serial or not is_inside_tree() or not visible:
		return
	_body.reset_size()
	reset_size()
	_update_position()


func hide_tooltip() -> void:
	visible = false


func _process(_delta: float) -> void:
	if visible:
		if not is_equal_approx(_fit_viewport_width, get_viewport_rect().size.x):
			_fit_to_text()
		else:
			_update_position()


func _update_position() -> void:
	var mpos: Vector2 = get_global_mouse_position() + Vector2(18, 18)
	var vp: Vector2 = get_viewport_rect().size
	if mpos.x + size.x > vp.x - 8:
		mpos.x = get_global_mouse_position().x - size.x - 12
	if mpos.y + size.y > vp.y - 8:
		mpos.y = vp.y - size.y - 8
	global_position = Vector2(maxf(4.0, mpos.x), maxf(4.0, mpos.y))
