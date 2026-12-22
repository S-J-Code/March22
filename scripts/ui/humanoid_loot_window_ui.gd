class_name HumanoidLootWindowUI extends DraggableWindow
# Особое окно обыска трупа-двойника: гуманоидная карта слотов, рюкзак-контейнер
# и умный забор экипировки сразу в пустые слоты игрока.

const ZOMBIE_PORTRAIT = preload("res://scripts/ui/zombie_loot_portrait.gd")

signal slot_hovered(slot_data: Dictionary, is_loot: bool)
signal slot_unhovered()
signal slot_context_requested(context: Dictionary, screen_pos: Vector2)

var current_corpse: Node = null
var recover_lost_module: Callable
var _player_inventory: InventoryComponent = null
var _fixed_slot_uis: Array[InventorySlotUI] = []
var _bp_slot_uis: Array[InventorySlotUI] = []
var _bp_grid: GridContainer
var _bp_title: Label
var _bp_empty: Label
var _empty_label: Label
var _take_all_btn: Button
var _last_bp_cap: int = -1
var _portrait: ZOMBIE_PORTRAIT


func _init() -> void:
	window_id = "humanoid_loot_window"
	window_title = "Обыск двойника — Твой оживший труп"
	super._init()
	UITheme.apply_to(self)
	visible = false
	_build_layout()


func _build_layout() -> void:
	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", 14)
	content_box.add_child(cols)

	# ── Левая колонка: карточка снаряжения двойника ──
	var col_left := VBoxContainer.new()
	col_left.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	col_left.add_theme_constant_override("separation", 8)
	cols.add_child(col_left)

	var equip_card := _make_card("СНАРЯЖЕНИЕ ДВОЙНИКА")
	col_left.add_child(equip_card["panel"])
	var doll_row := HBoxContainer.new()
	doll_row.alignment = BoxContainer.ALIGNMENT_CENTER
	doll_row.add_theme_constant_override("separation", 8)
	equip_card["box"].add_child(doll_row)

	var left_slots := VBoxContainer.new()
	left_slots.alignment = BoxContainer.ALIGNMENT_CENTER
	left_slots.add_theme_constant_override("separation", 10)
	doll_row.add_child(left_slots)
	_add_equip_tile(left_slots, PlayerZombie.SLOT_ORE, "Канистра руды")
	_add_equip_tile(left_slots, PlayerZombie.SLOT_SLAG, "Бак шлака")
	_add_equip_tile(left_slots, PlayerZombie.SLOT_HAND_RIGHT, "Прав. рука")

	var pic_frame := PanelContainer.new()
	pic_frame.custom_minimum_size = Vector2(140, 220)
	pic_frame.add_theme_stylebox_override("panel", UITheme.make_box(
		Color(0.06, 0.07, 0.10, 0.85), UITheme.COL_BORDER, 1, 6, 4, 4
	))
	doll_row.add_child(pic_frame)

	_portrait = ZOMBIE_PORTRAIT.new()
	_portrait.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_portrait.size_flags_vertical = Control.SIZE_EXPAND_FILL
	pic_frame.add_child(_portrait)

	var right_slots := VBoxContainer.new()
	right_slots.alignment = BoxContainer.ALIGNMENT_CENTER
	right_slots.add_theme_constant_override("separation", 10)
	doll_row.add_child(right_slots)
	_add_equip_tile(right_slots, PlayerZombie.SLOT_BACKPACK_EQUIP, "Рюкзак")
	_add_equip_tile(right_slots, PlayerZombie.SLOT_O2, "Баллон O2")
	_add_equip_tile(right_slots, PlayerZombie.SLOT_HAND_LEFT, "Лев. рука")

	# ── Правая колонка: карманы, пояс, рюкзак ──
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
		chest_row.add_child(_add_fixed_slot(PlayerZombie.SLOT_CHEST_START + i))

	var belt_card := _make_card("ПОЯС (АККУМУЛЯТОР + 4 СЛОТА)")
	col_right.add_child(belt_card["panel"])
	var belt_row := HBoxContainer.new()
	belt_row.add_theme_constant_override("separation", 8)
	belt_card["box"].add_child(belt_row)

	var bat_wrap := VBoxContainer.new()
	bat_wrap.alignment = BoxContainer.ALIGNMENT_CENTER
	bat_wrap.add_theme_constant_override("separation", 2)
	belt_row.add_child(bat_wrap)
	var bat_slot := _add_fixed_slot(PlayerZombie.SLOT_BATTERY)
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
		belt_row.add_child(_add_fixed_slot(PlayerZombie.SLOT_BELT_START + i))

	var bp_card := _make_card("РЮКЗАК")
	bp_card["panel"].size_flags_vertical = Control.SIZE_EXPAND_FILL
	col_right.add_child(bp_card["panel"])
	_bp_title = bp_card["title"]

	_bp_empty = Label.new()
	_bp_empty.text = "Рюкзак снят"
	_bp_empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_bp_empty.modulate = UITheme.COL_TEXT_MUTED
	_bp_empty.visible = false
	bp_card["box"].add_child(_bp_empty)

	var bp_scroll := ScrollContainer.new()
	bp_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	bp_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	bp_scroll.custom_minimum_size = Vector2(326, 150)
	bp_card["box"].add_child(bp_scroll)

	_bp_grid = GridContainer.new()
	_bp_grid.columns = 5
	_bp_grid.add_theme_constant_override("h_separation", 6)
	_bp_grid.add_theme_constant_override("v_separation", 6)
	bp_scroll.add_child(_bp_grid)

	# ── Нижняя панель ──
	var bottom := HBoxContainer.new()
	bottom.add_theme_constant_override("separation", 8)
	content_box.add_child(bottom)

	_empty_label = Label.new()
	_empty_label.text = "Здесь пусто"
	_empty_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_empty_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_empty_label.modulate = Color(0.6, 0.65, 0.7)
	_empty_label.visible = false
	bottom.add_child(_empty_label)

	_take_all_btn = Button.new()
	_take_all_btn.text = "Забрать всё"
	_take_all_btn.focus_mode = Control.FOCUS_NONE
	_take_all_btn.pressed.connect(_on_take_all_pressed)
	bottom.add_child(_take_all_btn)


func _make_card(title_text: String) -> Dictionary:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", UITheme.make_box(
		UITheme.COL_BG_CARD, UITheme.COL_BORDER, 1, 7, 12, 9
	))
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 5)
	panel.add_child(box)

	var lbl := Label.new()
	lbl.text = title_text
	lbl.add_theme_font_size_override("font_size", 12)
	lbl.modulate = UITheme.COL_ACCENT
	box.add_child(lbl)

	return {"panel": panel, "box": box, "title": lbl}


func _add_equip_tile(parent: VBoxContainer, slot_idx: int, caption: String) -> void:
	var tile := VBoxContainer.new()
	tile.alignment = BoxContainer.ALIGNMENT_CENTER
	tile.add_theme_constant_override("separation", 3)
	tile.custom_minimum_size = Vector2(82, 78)
	parent.add_child(tile)

	var center := CenterContainer.new()
	tile.add_child(center)
	center.add_child(_add_fixed_slot(slot_idx))

	var lbl := Label.new()
	lbl.text = caption
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.add_theme_font_size_override("font_size", 11)
	lbl.modulate = UITheme.COL_TEXT_MUTED
	tile.add_child(lbl)


func _add_fixed_slot(slot_idx: int) -> InventorySlotUI:
	var s := _new_loot_slot(slot_idx)
	_fixed_slot_uis.append(s)
	return s


func _new_loot_slot(slot_idx: int) -> InventorySlotUI:
	var s := InventorySlotUI.new()
	s.container_id = "loot"
	s.slot_index = slot_idx
	s.inventory = _player_inventory
	s.loot_owner = current_corpse
	s.custom_minimum_size = Vector2(54, 54)
	s.slot_hovered.connect(func(sd: Dictionary, is_l: bool): slot_hovered.emit(sd, is_l))
	s.slot_unhovered.connect(func(): slot_unhovered.emit())
	s.slot_right_clicked.connect(func(ctx: Dictionary, pos: Vector2): slot_context_requested.emit(ctx, pos))
	s.slot_double_clicked.connect(_on_loot_slot_double_clicked)
	return s


func bind_player_inventory(inv: InventoryComponent) -> void:
	_player_inventory = inv
	for s in _fixed_slot_uis:
		s.inventory = inv
	for s in _bp_slot_uis:
		s.inventory = inv


func open_for_corpse(corpse: Node) -> void:
	if current_corpse and current_corpse.has_signal("loot_changed"):
		if current_corpse.loot_changed.is_connected(refresh):
			current_corpse.loot_changed.disconnect(refresh)

	current_corpse = corpse
	if current_corpse == null or not is_instance_valid(current_corpse):
		close_window()
		return

	if current_corpse.has_signal("loot_changed"):
		current_corpse.loot_changed.connect(refresh)

	var cname: String = str(current_corpse.get("corpse_display_name"))
	set_title("Обыск двойника — %s" % (cname if not cname.is_empty() else "Твой оживший труп"))
	_bind_owner_to_slots()
	_rebuild_backpack_grid(true)
	refresh()
	open_window()


func _bind_owner_to_slots() -> void:
	for s in _fixed_slot_uis:
		s.loot_owner = current_corpse
		s.inventory = _player_inventory
	for s in _bp_slot_uis:
		s.loot_owner = current_corpse
		s.inventory = _player_inventory


func _rebuild_backpack_grid(force: bool = false) -> void:
	var cap: int = 0
	if current_corpse != null and is_instance_valid(current_corpse) and current_corpse.has_method("get_zombie_backpack_capacity"):
		cap = int(current_corpse.call("get_zombie_backpack_capacity"))
	if current_corpse != null and is_instance_valid(current_corpse):
		cap = maxi(cap, current_corpse.get_loot_slot_count() - PlayerZombie.SLOT_BP_START)
	if not force and cap == _last_bp_cap:
		return
	_last_bp_cap = cap

	for s in _bp_slot_uis:
		s.queue_free()
	_bp_slot_uis.clear()

	if _bp_title:
		_bp_title.text = ("РЮКЗАК (%d СЛОТОВ)" % cap) if cap > 0 else "РЮКЗАК"
	if _bp_empty:
		_bp_empty.visible = cap <= 0
	if _bp_grid:
		_bp_grid.visible = cap > 0
		for i in range(cap):
			var s := _new_loot_slot(PlayerZombie.SLOT_BP_START + i)
			_bp_grid.add_child(s)
			_bp_slot_uis.append(s)


func refresh() -> void:
	if current_corpse == null or not is_instance_valid(current_corpse):
		close_window()
		return

	if _portrait != null:
		_portrait.set_corpse_equipment(current_corpse)
	_rebuild_backpack_grid(false)
	for s in _fixed_slot_uis:
		s.refresh()
	for s in _bp_slot_uis:
		s.refresh()

	var any_item: bool = _has_any_item()
	_empty_label.visible = not any_item
	_take_all_btn.visible = any_item


func _refresh_all() -> void:
	refresh()


func _empty_slot() -> Dictionary:
	return {"item": null, "count": 0, "meta": {}}


func _has_any_item() -> bool:
	if current_corpse == null or not is_instance_valid(current_corpse):
		return false
	for i in range(current_corpse.get_loot_slot_count()):
		if current_corpse.get_loot_slot(i).get("item") != null:
			return true
	return false


func _on_loot_slot_double_clicked(slot_idx: int) -> void:
	take_single_slot(slot_idx)


func take_single_slot(slot_idx: int) -> void:
	if current_corpse == null or not is_instance_valid(current_corpse) or _player_inventory == null:
		return
	var sd: Dictionary = current_corpse.get_loot_slot(slot_idx)
	var item: ItemData = sd.get("item") as ItemData
	if item == null:
		return
	var count: int = int(sd.get("count", 1))
	var meta: Dictionary = (sd.get("meta", {}) as Dictionary).duplicate(true)
	if meta.has("suit_loss_token"):
		if recover_lost_module.is_valid():
			recover_lost_module.call(current_corpse, slot_idx)
		refresh()
		return

	# 1. Рюкзак: упаковываем всё содержимое внутрь и сразу надеваем, если слот пуст.
	if slot_idx == PlayerZombie.SLOT_BACKPACK_EQUIP:
		meta = _packed_backpack_meta(meta)
		if _player_inventory.backpack_equip_slot.get("item") == null:
			_player_inventory.set_slot_direct("backpack_equip", 0, {"item": item, "count": 1, "meta": meta})
			_player_inventory.inventory_changed.emit()
		else:
			var rem_bp: int = _player_inventory.add_item(item, 1, meta)
			if rem_bp > 0:
				return
		_clear_corpse_backpack_slots()
		current_corpse.set_loot_slot(slot_idx, _empty_slot())
		refresh()
		return

	# 2. Экипировка: сразу в пустой слот игрока, иначе в инвентарь.
	var equip_target := _equip_container_for_slot(slot_idx)
	if not equip_target.is_empty():
		if _player_inventory.get_slot(equip_target, 0).get("item") == null:
			_player_inventory.set_slot_direct(equip_target, 0, sd.duplicate(true))
			_player_inventory.inventory_changed.emit()
			current_corpse.set_loot_slot(slot_idx, _empty_slot())
			refresh()
			return
		var rem_eq: int = _player_inventory.add_item(item, count, meta)
		if rem_eq <= 0:
			current_corpse.set_loot_slot(slot_idx, _empty_slot())
		elif rem_eq < count:
			sd["count"] = rem_eq
			current_corpse.set_loot_slot(slot_idx, sd)
		refresh()
		return

	# 3. Остальные слоты: обычное добавление в инвентарь.
	var rem: int = _player_inventory.add_item(item, count, meta)
	if rem <= 0:
		current_corpse.set_loot_slot(slot_idx, _empty_slot())
	elif rem < count:
		sd["count"] = rem
		current_corpse.set_loot_slot(slot_idx, sd)
	refresh()


func _equip_container_for_slot(slot_idx: int) -> String:
	match slot_idx:
		PlayerZombie.SLOT_ORE: return "ore_canister"
		PlayerZombie.SLOT_SLAG: return "slag_canister"
		PlayerZombie.SLOT_O2: return "o2_tank"
		PlayerZombie.SLOT_BATTERY: return "battery"
	return ""


func _packed_backpack_meta(meta: Dictionary) -> Dictionary:
	var out: Dictionary = meta.duplicate(true)
	var inner: Array = []
	if current_corpse != null and is_instance_valid(current_corpse):
		var capacity := int(current_corpse.get_zombie_backpack_capacity())
		for i in range(PlayerZombie.SLOT_BP_START, mini(current_corpse.get_loot_slot_count(), PlayerZombie.SLOT_BP_START + capacity)):
			var sd: Dictionary = current_corpse.get_loot_slot(i)
			if sd.get("item") != null:
				inner.append({
					"item": sd["item"],
					"count": int(sd.get("count", 1)),
					"meta": (sd.get("meta", {}) as Dictionary).duplicate(true),
				})
			else:
				inner.append(_empty_slot())
	out["slots"] = inner
	return out


func _clear_corpse_backpack_slots() -> void:
	if current_corpse == null or not is_instance_valid(current_corpse):
		return
	var capacity := int(current_corpse.get_zombie_backpack_capacity())
	for i in range(PlayerZombie.SLOT_BP_START, mini(current_corpse.get_loot_slot_count(), PlayerZombie.SLOT_BP_START + capacity)):
		if current_corpse.get_loot_slot(i).get("item") != null:
			current_corpse.set_loot_slot(i, _empty_slot())


func _on_take_all_pressed() -> void:
	if current_corpse == null or not is_instance_valid(current_corpse) or _player_inventory == null:
		return

	var order: Array[int] = [
		PlayerZombie.SLOT_BACKPACK_EQUIP,
		PlayerZombie.SLOT_ORE,
		PlayerZombie.SLOT_SLAG,
		PlayerZombie.SLOT_O2,
		PlayerZombie.SLOT_BATTERY,
	]
	for i in range(current_corpse.get_loot_slot_count()):
		if not order.has(i):
			order.append(i)

	for idx in order:
		take_single_slot(idx)

	if not _has_any_item():
		close_window()
