class_name InventorySlotUI extends PanelContainer

signal slot_hovered(slot_data: Dictionary, is_loot: bool)
signal slot_unhovered()
signal slot_right_clicked(context: Dictionary, screen_pos: Vector2)
signal slot_double_clicked(slot_index: int)

var container_id: String = ""
var slot_index: int = 0
var inventory
var loot_owner: Node = null
var icon: ColorRect
var icon_tex: TextureRect
var label: Label
var count_label: Label
var progress: ProgressBar
var badge_label: Label
var _ui_built: bool = false

# Открытый внешний контейнер (сундук/сортировщик/зарядник) — цель для Shift+ЛКМ.
static var active_loot_owner: Node = null


func _init() -> void:
	_ensure_ui()


func _ready() -> void:
	_ensure_ui()
	if not mouse_entered.is_connected(_on_mouse_entered):
		mouse_entered.connect(_on_mouse_entered)
	if not mouse_exited.is_connected(_on_mouse_exited):
		mouse_exited.connect(_on_mouse_exited)


func _ensure_ui() -> void:
	if _ui_built:
		return
	_ui_built = true
	custom_minimum_size = Vector2(56, 58)

	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.14, 0.15, 0.2, 0.95)
	style.border_color = Color(0.32, 0.36, 0.46, 0.9)
	style.set_border_width_all(1)
	style.set_corner_radius_all(4)
	add_theme_stylebox_override("panel", style)

	var content := Control.new()
	content.custom_minimum_size = Vector2(54, 56)
	content.mouse_filter = Control.MOUSE_FILTER_PASS
	add_child(content)

	icon = ColorRect.new()
	icon.position = Vector2(5, 4)
	icon.size = Vector2(44, 28)
	icon.color = Color(0.18, 0.19, 0.24)
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content.add_child(icon)

	icon_tex = TextureRect.new()
	icon_tex.position = Vector2(3, 2)
	icon_tex.size = Vector2(50, 32)
	icon_tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon_tex.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon_tex.visible = false
	icon_tex.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content.add_child(icon_tex)

	label = Label.new()
	label.position = Vector2(2, 6)
	label.size = Vector2(50, 22)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", 12)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content.add_child(label)

	count_label = Label.new()
	count_label.position = Vector2(2, 33)
	count_label.size = Vector2(50, 16)
	count_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	count_label.add_theme_font_size_override("font_size", 11)
	count_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content.add_child(count_label)

	progress = ProgressBar.new()
	progress.position = Vector2(4, 49)
	progress.size = Vector2(46, 5)
	progress.max_value = 100.0
	progress.show_percentage = false
	progress.visible = false
	progress.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content.add_child(progress)

	badge_label = Label.new()
	badge_label.position = Vector2(3, 1)
	badge_label.size = Vector2(18, 16)
	badge_label.add_theme_font_size_override("font_size", 11)
	badge_label.modulate = Color(1.0, 0.9, 0.2)
	badge_label.visible = false
	badge_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content.add_child(badge_label)


func setup(container: String, idx: int, inv) -> void:
	_ensure_ui()
	container_id = container
	slot_index = idx
	inventory = inv


func refresh() -> void:
	_ensure_ui()
	if container_id != "loot" and not inventory:
		return
	var slot: Dictionary = _get_current_slot_data()
	var item = slot.get("item")
	# Запечённая 3D-иконка (если бейкер успел её сделать) перекрывает цветной фон
	var baked: Texture2D = ItemIconBaker.get_icon(item.id) if item else null
	if item and baked != null:
		icon_tex.texture = baked
		icon_tex.visible = true
		icon.color = Color(0.09, 0.10, 0.13)
		label.text = ""
	else:
		icon_tex.visible = false
		icon_tex.texture = null

	if item:
		if baked == null:
			icon.color = item.icon_color
			label.text = item.short_label
		_update_progress(slot, item)
	else:
		icon.color = Color(0.18, 0.19, 0.24)
		label.text = str(slot_index + 1) if container_id == "hotbar" else ""
		count_label.text = ""
		progress.visible = false

	if container_id == "backpack" and inventory:
		var hk_idx: int = inventory.get_hotbar_index_for_backpack(slot_index)
		if hk_idx != -1:
			badge_label.text = str(hk_idx + 1)
			badge_label.visible = true
		else:
			badge_label.visible = false
	else:
		badge_label.visible = false


func _update_progress(slot: Dictionary, item) -> void:
	var it_type: int = item.item_type
	var meta: Dictionary = slot.get("meta", {})
	progress.modulate = Color.WHITE
	if it_type == 5 or it_type == 6:
		var cap: float = float(meta.get("capacity", 100.0))
		var val: float = float(meta.get("total", 0.0)) if it_type == 5 else float(meta.get("slag", 0.0))
		count_label.text = str(int(val)) + "/" + str(int(cap))
		progress.visible = true
		progress.value = (val / maxf(cap, 1.0)) * 100.0
	elif it_type == 8 or it_type == 3 or it_type == ItemData.ItemType.LASER_PISTOL \
		or it_type == ItemData.ItemType.FLAMETHROWER:
		var charge: float = float(meta.get("charge", 0.0))
		var max_charge: float = float(meta.get("max_charge", 100.0))
		var pct: float = charge / maxf(max_charge, 1.0) * 100.0
		count_label.text = "ПУСТ" if charge <= 0.1 else str(roundi(pct)) + "%"
		progress.visible = true
		progress.value = pct
		if it_type == ItemData.ItemType.LASER_PISTOL:
			progress.modulate = Color(1.0, 0.3, 0.25) if pct < 15.0 else Color(0.4, 0.75, 1.0)
	else:
		var cnt: int = int(slot.get("count", 0))
		count_label.text = str(cnt) if cnt > 1 else ""
		progress.visible = false


func _get_current_slot_data() -> Dictionary:
	if container_id == "loot" and loot_owner != null:
		return loot_owner.get_loot_slot(slot_index)
	if inventory != null:
		return inventory.get_slot(container_id, slot_index)
	return { "item": null, "count": 0, "meta": {} }


func _on_mouse_entered() -> void:
	var sd: Dictionary = _get_current_slot_data()
	if sd.get("item") != null:
		slot_hovered.emit(sd, container_id == "loot")


func _on_mouse_exited() -> void:
	slot_unhovered.emit()


func _gui_input(event: InputEvent) -> void:
	if not (event is InputEventMouseButton) or not event.pressed:
		return
	var sd: Dictionary = _get_current_slot_data()
	if event.button_index == MOUSE_BUTTON_RIGHT:
		if sd.get("item") != null:
			slot_right_clicked.emit({
				"container_id": container_id,
				"slot_index": slot_index,
				"slot_data": sd,
				"loot_owner": loot_owner,
			}, get_global_mouse_position())
			accept_event()
		return
	if event.button_index != MOUSE_BUTTON_LEFT:
		return
	if sd.get("item") == null:
		return

	# Shift + ЛКМ — быстрый перенос стака между рюкзаком и открытым контейнером
	if event.shift_pressed and _quick_transfer():
		accept_event()
		return

	if event.double_click:
		if not _double_click_action():
			slot_double_clicked.emit(slot_index)
		accept_event()


# ─── QoL: быстрый перенос и двойной клик ───────────────────────
func _resolve_backpack_index() -> int:
	if container_id == "backpack":
		return slot_index
	if container_id == "hotbar" and inventory != null:
		return inventory.get_hotbar_backpack_index(slot_index)
	return -1


func _quick_transfer() -> bool:
	if inventory == null:
		return false
	var item: ItemData = _get_current_slot_data().get("item") as ItemData
	if item == null:
		return false
	# Из внешнего контейнера -> в рюкзак
	if container_id == "loot":
		if loot_owner == null or not is_instance_valid(loot_owner):
			return false
		return inventory.move_loot_slot_to_backpack(loot_owner, slot_index)
	# Из рюкзака/хотбара -> в открытый контейнер
	if container_id == "backpack" or container_id == "hotbar":
		var owner: Node = InventorySlotUI.active_loot_owner
		if owner == null or not is_instance_valid(owner):
			return false
		var bp_idx: int = _resolve_backpack_index()
		if bp_idx == -1:
			return false
		return inventory.move_backpack_slot_to_loot(owner, bp_idx)
	return false


func _double_click_action() -> bool:
	if inventory == null or (container_id != "backpack" and container_id != "hotbar"):
		return false
	var bp_idx: int = _resolve_backpack_index()
	if bp_idx == -1:
		return false
	var it: ItemData = inventory.get_slot("backpack", bp_idx).get("item") as ItemData
	if it == null:
		return false
	# Двойной клик по экипировке (баллон/батарея/канистры) — быстрая замена с надетой
	if inventory._is_equip_type_item(it.item_type):
		return inventory.quick_swap_equipment(bp_idx)
	return false


func _get_drag_data(_at_position: Vector2) -> Variant:
	var sd: Dictionary = _get_current_slot_data()
	var item: ItemData = sd.get("item") as ItemData
	if item == null:
		return null

	var preview := ColorRect.new()
	preview.custom_minimum_size = Vector2(44, 44)
	preview.color = item.icon_color
	preview.color.a = 0.85
	preview.z_as_relative = false
	preview.z_index = 4000
	set_drag_preview(preview)

	return {
		"from_container": container_id,
		"from_index": slot_index,
		"item": item,
		"loot_owner": loot_owner,
	}


func _can_drop_data(_at_position: Vector2, data: Variant) -> bool:
	if not (data is Dictionary) or not data.has("from_container"):
		return false
	var from_c: String = str(data["from_container"])
	var item: ItemData = data.get("item") as ItemData
	if item == null:
		return false

	# Перетаскивание батареи на лазерный пистолет / огнемёт в рюкзаке или хотбаре
	if item.item_type == ItemData.ItemType.BATTERY and container_id in ["backpack", "hotbar"] and inventory != null:
		var target_sd: Dictionary = _get_current_slot_data()
		var target_item: ItemData = target_sd.get("item") as ItemData
		if target_item != null and (
			target_item.item_type == ItemData.ItemType.LASER_PISTOL
			or target_item.item_type == ItemData.ItemType.FLAMETHROWER
		):
			return true

	if container_id == "loot" or from_c == "loot":
		if container_id == "hotbar" or from_c == "hotbar":
			return false
		if container_id == "loot" and loot_owner != null and loot_owner.has_method("can_accept_loot_slot"):
			if not loot_owner.call("can_accept_loot_slot", slot_index, item):
				return false
		if container_id in ["ore_canister", "slag_canister", "o2_tank", "battery"]:
			return inventory != null and inventory.can_accept_in_container(container_id, item)
		return true

	return inventory != null and inventory.can_accept_in_container(container_id, item)


func _drop_data(_at_position: Vector2, data: Variant) -> void:
	if not (data is Dictionary) or inventory == null:
		return
	var from_c: String = str(data["from_container"])
	var from_i: int = int(data["from_index"])
	var src_loot: Node = data.get("loot_owner")

	# 0. Батарея -> оружие (в рюкзаке или хотбаре): меняем заряды местами
	var drag_item: ItemData = data.get("item") as ItemData
	if drag_item != null and drag_item.item_type == ItemData.ItemType.BATTERY and container_id in ["backpack", "hotbar"]:
		var dst_sd: Dictionary = _get_current_slot_data()
		var dst_item: ItemData = dst_sd.get("item") as ItemData
		if dst_item != null and (
			dst_item.item_type == ItemData.ItemType.LASER_PISTOL
			or dst_item.item_type == ItemData.ItemType.FLAMETHROWER
		):
			var bat_bp_idx: int = -1
			if from_c == "backpack":
				bat_bp_idx = from_i
			elif from_c == "hotbar":
				bat_bp_idx = inventory.get_hotbar_backpack_index(from_i)
			var wep_bp_idx: int = slot_index if container_id == "backpack" else inventory.get_hotbar_backpack_index(slot_index)
			if bat_bp_idx != -1 and wep_bp_idx != -1 and bat_bp_idx != wep_bp_idx:
				if inventory.swap_battery_with_weapon(bat_bp_idx, wep_bp_idx):
					if SoundManager.instance != null:
						SoundManager.instance.play_2d("battery_click_sequence", -3.0, 0.04, 150)
					return

	# 1. Внутри инвентаря игрока
	if from_c != "loot" and container_id != "loot":
		inventory.swap_slots(from_c, from_i, container_id, slot_index)
		return

	# 2. Между двумя внешними слотами (стакаем одинаковые предметы без meta, иначе меняем)
	if from_c == "loot" and container_id == "loot" and src_loot != null and loot_owner != null:
		var a: Dictionary = src_loot.get_loot_slot(from_i)
		var b: Dictionary = loot_owner.get_loot_slot(slot_index)
		if _try_merge_slot_dicts(a, b):
			if int(a.get("count", 0)) <= 0:
				src_loot.set_loot_slot(from_i, {"item": null, "count": 0, "meta": {}})
			else:
				src_loot.set_loot_slot(from_i, a)
			loot_owner.set_loot_slot(slot_index, b)
			return
		if b.get("item") != null and src_loot.has_method("can_accept_loot_slot"):
			if not src_loot.call("can_accept_loot_slot", from_i, b["item"]):
				return
		src_loot.set_loot_slot(from_i, b)
		loot_owner.set_loot_slot(slot_index, a)
		return

	# 3. Из внешнего контейнера -> в рюкзак или слот экипировки
	if from_c == "loot" and src_loot != null:
		var loot_sd: Dictionary = src_loot.get_loot_slot(from_i)
		if container_id == "backpack":
			var target_sd: Dictionary = inventory.backpack_slots[slot_index]
			if _try_merge_slot_dicts(loot_sd, target_sd):
				if int(loot_sd.get("count", 0)) <= 0:
					src_loot.set_loot_slot(from_i, {"item": null, "count": 0, "meta": {}})
				else:
					src_loot.set_loot_slot(from_i, loot_sd)
				inventory.inventory_changed.emit()
				return
			if target_sd.get("item") != null and src_loot.has_method("can_accept_loot_slot"):
				if not src_loot.call("can_accept_loot_slot", from_i, target_sd["item"]):
					return
			inventory.backpack_slots[slot_index] = loot_sd
			src_loot.set_loot_slot(from_i, target_sd)
			inventory.inventory_changed.emit()
		elif container_id in ["ore_canister", "slag_canister", "o2_tank", "battery"]:
			var cur_eq: Dictionary = inventory.get_slot(container_id, 0)
			if cur_eq.get("item") != null and src_loot.has_method("can_accept_loot_slot"):
				if not src_loot.call("can_accept_loot_slot", from_i, cur_eq["item"]):
					return
			_set_equip_slot_raw(container_id, loot_sd)
			src_loot.set_loot_slot(from_i, cur_eq)
			inventory.inventory_changed.emit()
			inventory.canisters_changed.emit(inventory.get_ore_fill(), inventory.get_slag_fill())
		return

	# 4. Из рюкзака или экипировки -> во внешний контейнер (с поддержкой стакания)
	if container_id == "loot" and loot_owner != null:
		var target_loot: Dictionary = loot_owner.get_loot_slot(slot_index)
		if from_c == "backpack":
			var bp_sd: Dictionary = inventory.backpack_slots[from_i]
			var old_id: String = bp_sd["item"].id if bp_sd.get("item") else ""
			if _try_merge_slot_dicts(bp_sd, target_loot):
				if int(bp_sd.get("count", 0)) <= 0:
					inventory.backpack_slots[from_i] = inventory._empty_slot()
					inventory._relink_or_clear_empty_slot(from_i, old_id)
				loot_owner.set_loot_slot(slot_index, target_loot)
				inventory.inventory_changed.emit()
				return
			if target_loot.get("item") != null and not inventory.can_accept_in_container("backpack", target_loot["item"]):
				return
			inventory.backpack_slots[from_i] = target_loot
			loot_owner.set_loot_slot(slot_index, bp_sd)
			if target_loot.get("item") == null:
				inventory._relink_or_clear_empty_slot(from_i, old_id)
			inventory.inventory_changed.emit()
		elif from_c in ["ore_canister", "slag_canister", "o2_tank", "battery"]:
			if target_loot.get("item") != null and not inventory.can_accept_in_container(from_c, target_loot["item"]):
				return
			var eq_sd: Dictionary = inventory.get_slot(from_c, 0)
			_set_equip_slot_raw(from_c, target_loot)
			loot_owner.set_loot_slot(slot_index, eq_sd)
			inventory.inventory_changed.emit()
			inventory.canisters_changed.emit(inventory.get_ore_fill(), inventory.get_slag_fill())


# Объединяет src в dst, если это стакаемые предметы одного id с пустыми meta.
# Возвращает true, если объединение произошло (src может быть полностью или частично исчерпан).
static func _try_merge_slot_dicts(src: Dictionary, dst: Dictionary) -> bool:
	var s_item: ItemData = src.get("item") as ItemData
	var d_item: ItemData = dst.get("item") as ItemData
	if s_item == null or d_item == null:
		return false
	if s_item.id != d_item.id or d_item.max_stack <= 1:
		return false
	var s_meta: Dictionary = src.get("meta", {}) as Dictionary
	var d_meta: Dictionary = dst.get("meta", {}) as Dictionary
	if not s_meta.is_empty() or not d_meta.is_empty():
		return false

	var s_cnt: int = int(src.get("count", 0))
	var d_cnt: int = int(dst.get("count", 0))
	var space: int = d_item.max_stack - d_cnt
	if s_cnt <= 0 or space <= 0:
		return false

	var moved: int = mini(s_cnt, space)
	dst["count"] = d_cnt + moved
	src["count"] = s_cnt - moved
	return true


func _set_equip_slot_raw(c_id: String, sd: Dictionary) -> void:
	match c_id:
		"ore_canister": inventory.ore_canister_slot = sd
		"slag_canister": inventory.slag_canister_slot = sd
		"o2_tank": inventory.o2_tank_slot = sd
		"battery": inventory.battery_slot = sd
