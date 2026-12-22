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
var badge_label: Label
var dur_bar_bg: ColorRect
var dur_bar_fill: ColorRect
var _ui_built: bool = false
var _is_highlighted_slot: bool = false
var _last_state: Array = []

# Открытый внешний контейнер (сундук/сортировщик/зарядник) — цель для Shift+ЛКМ.
static var active_loot_owner: Node = null
# Ячейка под курсором (для быстрого назначения на хотбар клавишами 1..5).
static var hovered_slot: Dictionary = {}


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
	custom_minimum_size = Vector2(58, 58)
	_apply_slot_style()

	var content := Control.new()
	content.custom_minimum_size = Vector2(54, 54)
	content.mouse_filter = Control.MOUSE_FILTER_PASS
	add_child(content)

	icon = ColorRect.new()
	icon.position = Vector2(5, 3)
	icon.size = Vector2(44, 33)
	icon.color = Color(0.18, 0.19, 0.24)
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content.add_child(icon)

	icon_tex = TextureRect.new()
	icon_tex.position = Vector2(5, 3)
	icon_tex.size = Vector2(44, 33)
	icon_tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon_tex.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon_tex.visible = false
	icon_tex.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content.add_child(icon_tex)

	label = Label.new()
	label.position = Vector2(2, 8)
	label.size = Vector2(50, 22)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", 12)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content.add_child(label)

	count_label = Label.new()
	count_label.position = Vector2(2, 36)
	count_label.size = Vector2(50, 15)
	count_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	count_label.add_theme_font_size_override("font_size", 11)
	count_label.add_theme_constant_override("outline_size", 2)
	count_label.add_theme_color_override("font_outline_color", Color(0.03, 0.04, 0.06, 0.95))
	count_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content.add_child(count_label)

	badge_label = Label.new()
	badge_label.position = Vector2(2, -1)
	badge_label.size = Vector2(20, 18)
	badge_label.add_theme_font_size_override("font_size", 13)
	badge_label.add_theme_constant_override("outline_size", 3)
	badge_label.add_theme_color_override("font_outline_color", Color(0.03, 0.04, 0.06, 0.95))
	badge_label.modulate = Color(1.0, 0.88, 0.22)
	badge_label.visible = false
	badge_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content.add_child(badge_label)

	dur_bar_bg = ColorRect.new()
	dur_bar_bg.position = Vector2(4, 51)
	dur_bar_bg.size = Vector2(46, 3)
	dur_bar_bg.color = Color(0.06, 0.07, 0.09, 0.92)
	dur_bar_bg.visible = false
	dur_bar_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content.add_child(dur_bar_bg)

	dur_bar_fill = ColorRect.new()
	dur_bar_fill.position = Vector2(4, 51)
	dur_bar_fill.size = Vector2(46, 3)
	dur_bar_fill.color = Color(0.35, 0.85, 0.45)
	dur_bar_fill.visible = false
	dur_bar_fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content.add_child(dur_bar_fill)


func _apply_slot_style() -> void:
	var style := StyleBoxFlat.new()
	if _is_highlighted_slot:
		style.bg_color = Color(0.19, 0.17, 0.11, 0.96)
		style.border_color = Color(0.95, 0.78, 0.22, 0.95)
		style.set_border_width_all(2)
	else:
		style.bg_color = Color(0.14, 0.15, 0.2, 0.95)
		style.border_color = Color(0.32, 0.36, 0.46, 0.9)
		style.set_border_width_all(1)
	style.set_corner_radius_all(4)
	add_theme_stylebox_override("panel", style)


func set_accent_highlight(on: bool) -> void:
	_is_highlighted_slot = on
	_apply_slot_style()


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
	# Копание, расход батареи и тик баффов шлют inventory_changed десятки раз
	# за кадр, а перерисовка слота не меняется. Сравниваем «отпечаток» содержимого
	# (предмет, счётчик, прочность/заряд/бонус) и пропускаем пустой проход.
	var item = slot.get("item")
	if not _slot_state_dirty(slot, item):
		return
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
		_update_count_text(slot, item)
		_update_durability_bar(slot, item)
	else:
		icon.color = Color(0.18, 0.19, 0.24)
		label.text = str(slot_index + 1) if container_id == "hotbar" else ""
		count_label.text = ""
		count_label.modulate = Color.WHITE
		dur_bar_bg.visible = false
		dur_bar_fill.visible = false

	if inventory != null and (container_id in InventoryComponent.LINKABLE_CONTAINERS):
		var hk_idx: int = inventory.get_hotbar_index_for(container_id, slot_index)
		if hk_idx != -1:
			badge_label.text = str(hk_idx + 1)
			badge_label.visible = true
		else:
			badge_label.visible = false
	else:
		badge_label.visible = false


func _update_count_text(slot: Dictionary, item) -> void:
	var it_type: int = item.item_type
	var meta: Dictionary = slot.get("meta", {})
	count_label.modulate = Color.WHITE
	if it_type == ItemData.ItemType.ORE_CANISTER or it_type == ItemData.ItemType.SLAG_CANISTER:
		var cap: float = float(meta.get("capacity", 100.0))
		var val: float = float(meta.get("total", 0.0)) if it_type == ItemData.ItemType.ORE_CANISTER else float(meta.get("slag", 0.0))
		count_label.text = "%d/%d" % [int(val), int(cap)]
	elif it_type == ItemData.ItemType.O2_TANK or it_type == ItemData.ItemType.BATTERY \
		or it_type == ItemData.ItemType.LASER_PISTOL or it_type == ItemData.ItemType.FLAMETHROWER:
		var charge: float = float(meta.get("charge", 0.0))
		var max_charge: float = float(meta.get("max_charge", 100.0))
		var pct: float = charge / maxf(max_charge, 1.0) * 100.0
		count_label.text = "ПУСТ" if charge <= 0.1 else "%d%%" % roundi(pct)
		if pct < 15.0:
			count_label.modulate = Color(1.0, 0.35, 0.28)
	elif it_type == ItemData.ItemType.BACKPACK:
		var base_c: int = maxi(1, int(round(item.max_capacity)))
		var bonus_c: int = int(meta.get("bonus_slots", 0))
		count_label.text = "%d сл." % (base_c + bonus_c)
	else:
		var cnt: int = int(slot.get("count", 0))
		count_label.text = str(cnt) if cnt > 1 else ""


func _update_durability_bar(slot: Dictionary, item: ItemData) -> void:
	if item == null or not InventoryComponent.has_durability_type(item.item_type):
		dur_bar_bg.visible = false
		dur_bar_fill.visible = false
		return
	var ratio: float = InventoryComponent.get_durability_ratio(slot)
	dur_bar_bg.visible = true
	dur_bar_fill.visible = true
	dur_bar_fill.size.x = maxf(2.0, 46.0 * ratio)
	if ratio > 0.55:
		dur_bar_fill.color = Color(0.35, 0.85, 0.45)
	elif ratio > 0.25:
		dur_bar_fill.color = Color(0.95, 0.72, 0.20)
	else:
		dur_bar_fill.color = Color(0.95, 0.26, 0.22)


# Отпечаток видимого состояния слота. Вернет true, если с прошлого refresh
# что-то реально изменилось, и запомнит новое состояние.
func _slot_state_dirty(slot: Dictionary, item) -> bool:
	var m: Dictionary = slot.get("meta", {}) as Dictionary
	var hk_idx: int = -1
	if inventory != null and (container_id in InventoryComponent.LINKABLE_CONTAINERS):
		hk_idx = inventory.get_hotbar_index_for(container_id, slot_index)
	var sig := [
		item.id if item != null else "",
		item.item_type if item != null else -1,
		item.short_label if item != null else "",
		int(slot.get("count", 0)),
		float(m.get("durability", -1.0)),
		float(m.get("charge", -1.0)),
		int(m.get("bonus_slots", 0)),
		float(m.get("total", -1.0)),
		float(m.get("slag", -1.0)),
		hk_idx,
	]
	if sig == _last_state:
		return false
	_last_state = sig
	return true


func _get_current_slot_data() -> Dictionary:
	if container_id == "loot" and loot_owner != null:
		return loot_owner.get_loot_slot(slot_index)
	if inventory != null:
		return inventory.get_slot(container_id, slot_index)
	return {"item": null, "count": 0, "meta": {}}


func _on_mouse_entered() -> void:
	if container_id in InventoryComponent.LINKABLE_CONTAINERS:
		hovered_slot = {"container": container_id, "index": slot_index}
	var sd: Dictionary = _get_current_slot_data()
	if sd.get("item") != null:
		slot_hovered.emit(sd, container_id == "loot")


func _on_mouse_exited() -> void:
	if str(hovered_slot.get("container", "")) == container_id and int(hovered_slot.get("index", -1)) == slot_index:
		hovered_slot = {}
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

	if event.shift_pressed:
		if container_id != "loot" and InventorySlotUI.active_loot_owner is BaseStationsImpl.WorkbenchStation:
			_quick_transfer()
			accept_event()
			return
		var item: ItemData = sd["item"] as ItemData
		if item.item_type == ItemData.ItemType.O2_TANK and container_id != "loot" and inventory != null:
			if container_id == "o2_tank":
				inventory.unequip_to_backpack(container_id)
			else:
				inventory.quick_swap_equipment_from(container_id, slot_index)
			accept_event()
			return
		if _quick_transfer():
			accept_event()
			return

	if event.double_click:
		if not _double_click_action():
			slot_double_clicked.emit(slot_index)
		accept_event()


func _quick_transfer() -> bool:
	if inventory == null:
		return false
	var item: ItemData = _get_current_slot_data().get("item") as ItemData
	if item == null:
		return false
	var workbench := InventorySlotUI.active_loot_owner as BaseStationsImpl.WorkbenchStation
	if container_id != "loot" and workbench != null:
		var target_slot: int = workbench.get_quick_transfer_slot(item)
		if target_slot < 0:
			return false
		var source_container: String = container_id
		var source_index: int = slot_index
		if container_id == "hotbar":
			var target: Dictionary = inventory.get_hotbar_target(slot_index)
			source_container = str(target.get("container", ""))
			source_index = int(target.get("index", -1))
		if source_container.is_empty() or source_index < 0:
			return false
		if Net.mode == Net.MODE_CLIENT:
			var source: Dictionary = inventory.get_slot(source_container, source_index)
			var count: int = maxi(1, int(source.get("count", 1)))
			return Net.request_base_chest_transaction({
				"type": "chest_deposit", "revision": Net.base_chest_revision,
				"item_id": item.id, "count": count, "meta": (source.get("meta", {}) as Dictionary).duplicate(true),
				"source_container": source_container, "source_index": source_index,
				"source_count_before": count, "target_slot": target_slot,
				"station_key": workbench.network_station_key,
			}) > 0
		return inventory.move_slot_to_loot(workbench, source_container, source_index, -1, target_slot)
	if Net.mode == Net.MODE_CLIENT:
		if container_id == "loot":
			if loot_owner == null or not is_instance_valid(loot_owner):
				return false
			var withdraw_window: Variant = loot_owner.get_meta("chest_window_ui", null)
			if withdraw_window == null or not withdraw_window.has_method("request_client_quick_withdraw"):
				return false
			return bool(withdraw_window.call("request_client_quick_withdraw", slot_index))
		var client_owner: Node = InventorySlotUI.active_loot_owner
		if client_owner == null or not is_instance_valid(client_owner):
			return false
		var deposit_window: Variant = client_owner.get_meta("chest_window_ui", null)
		if deposit_window == null or not deposit_window.has_method("request_client_quick_deposit"):
			return false
		var source_container := container_id
		var source_index := slot_index
		if container_id == "hotbar":
			var target: Dictionary = inventory.get_hotbar_target(slot_index)
			source_container = str(target.get("container", ""))
			source_index = int(target.get("index", -1))
		if source_container.is_empty() or source_index < 0:
			return false
		return bool(deposit_window.call("request_client_quick_deposit", source_container, source_index))
	if container_id == "loot":
		if loot_owner == null or not is_instance_valid(loot_owner):
			return false
		if _get_current_slot_data().get("meta", {}).has("suit_loss_token"):
			slot_double_clicked.emit(slot_index)
			return true
		return inventory.move_loot_slot_to_backpack(loot_owner, slot_index)
	var owner: Node = InventorySlotUI.active_loot_owner
	if owner == null or not is_instance_valid(owner):
		return false
	if container_id == "hotbar":
		var t: Dictionary = inventory.get_hotbar_target(slot_index)
		var tc: String = str(t.get("container", ""))
		if tc.is_empty():
			return false
		return inventory.move_slot_to_loot(owner, tc, int(t["index"]))
	return inventory.move_slot_to_loot(owner, container_id, slot_index)


func _double_click_action() -> bool:
	if inventory == null or not (container_id in ["backpack", "belt", "chest"]):
		return false
	var it: ItemData = inventory.get_slot(container_id, slot_index).get("item") as ItemData
	if it == null:
		return false
	if inventory._is_equip_type_item(it.item_type) or InventoryComponent.is_hand_weapon_type(it.item_type):
		return inventory.quick_swap_equipment_from(container_id, slot_index)
	return false


func _get_drag_data(_at_position: Vector2) -> Variant:
	var sd: Dictionary = _get_current_slot_data()
	if sd.get("meta", {}).has("suit_loss_token"):
		return null
	var item: ItemData = sd.get("item") as ItemData
	if item == null:
		return null

	set_drag_preview(make_item_drag_preview(item))
	return {
		"from_container": container_id,
		"from_index": slot_index,
		"item": item,
		"meta": (sd.get("meta", {}) as Dictionary).duplicate(true),
		"loot_owner": loot_owner,
	}

static func make_item_drag_preview(item: ItemData) -> Control:
	var preview := Control.new()
	preview.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# Превью должно оставаться поверх окон при изменении порядка их отрисовки.
	preview.z_as_relative = false
	preview.z_index = RenderingServer.CANVAS_ITEM_Z_MAX
	var baked: Texture2D = ItemIconBaker.get_icon(item.id)
	if baked != null:
		var image := TextureRect.new()
		image.texture = baked
		image.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		image.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		image.mouse_filter = Control.MOUSE_FILTER_IGNORE
		image.size = Vector2(64, 64)
		image.position = Vector2(-32, -32)
		preview.add_child(image)
	else:
		var fallback := ColorRect.new()
		fallback.color = item.icon_color
		fallback.mouse_filter = Control.MOUSE_FILTER_IGNORE
		fallback.size = Vector2(44, 44)
		fallback.position = Vector2(-22, -22)
		preview.add_child(fallback)
		var caption := Label.new()
		caption.text = item.short_label
		caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		caption.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		caption.mouse_filter = Control.MOUSE_FILTER_IGNORE
		caption.size = fallback.size
		fallback.add_child(caption)
	return preview


func _can_drop_data(_at_position: Vector2, data: Variant) -> bool:
	if _get_current_slot_data().get("meta", {}).has("suit_loss_token"):
		return false
	if not (data is Dictionary) or not data.has("from_container"):
		return false
	var from_c: String = str(data["from_container"])
	var item: ItemData = data.get("item") as ItemData
	var drag_meta: Dictionary = data.get("meta", {}) as Dictionary
	if item == null:
		return false

	# Перетаскивание батареи на оружие в любом слоте инвентаря
	if item.item_type == ItemData.ItemType.BATTERY and from_c != "loot" and container_id != "loot" and inventory != null:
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
		if container_id != "loot":
			return inventory != null and inventory.can_accept_in_container(container_id, item, drag_meta)
		return true

	return inventory != null and inventory.can_accept_in_container(container_id, item, drag_meta)


func _drop_data(_at_position: Vector2, data: Variant) -> void:
	if not (data is Dictionary) or inventory == null:
		return
	var from_c: String = str(data["from_container"])
	var from_i: int = int(data["from_index"])
	var src_loot: Node = data.get("loot_owner")
	var drag_item: ItemData = data.get("item") as ItemData

	# Network clients must not mutate shared chest or personal inventory locally.
	# Chest-internal moves go through the host's revision-checked transaction.
	if Net.mode == Net.MODE_CLIENT and (from_c == "loot" or container_id == "loot"):
		if from_c == "loot" and container_id == "loot" and src_loot == loot_owner and src_loot is BaseStationsImpl.BaseChest:
			Net.request_base_chest_transaction({
				"type": "chest_slot_move",
				"station_key": "" if src_loot.is_primary_chest else src_loot.network_station_key,
				"revision": Net.base_chest_revision,
				"from": from_i,
				"to": slot_index,
			})
		elif from_c == "loot" and container_id != "loot" and src_loot != null:
			var chest_window: Variant = src_loot.get_meta("chest_window_ui", null)
			if chest_window != null and chest_window.has_method("request_client_drag_withdraw"):
				chest_window.call("request_client_drag_withdraw", from_i, container_id, slot_index)
			elif src_loot is BaseStation and not src_loot is BaseStationsImpl.BaseChest:
				Net.withdraw_station_slot(src_loot, from_i, inventory)
		elif container_id == "loot" and from_c not in ["loot", "hotbar"] and loot_owner is BaseStation:
			var player_slot: Dictionary = inventory.get_slot(from_c, from_i)
			var player_item: ItemData = player_slot.get("item") as ItemData
			var source_count: int = int(player_slot.get("count", 0))
			if player_item != null and source_count <= 0 and from_c in ["battery", "o2_tank", "ore_canister", "slag_canister", "backpack_equip", "hand_right", "hand_left"]:
				source_count = 1
			if player_item != null and source_count > 0:
				var source_meta: Dictionary = (player_slot.get("meta", {}) as Dictionary).duplicate(true)
				var deposit_count := source_count
				# Reserve only what fits; the host still checks item, revision and capacity.
				if loot_owner is BaseStationsImpl.BaseChest:
					var target: Dictionary = loot_owner.get_loot_slot(slot_index)
					var target_item: ItemData = target.get("item") as ItemData
					if target_item != null:
						if target_item.id != player_item.id or target_item.max_stack <= 1 or target.get("meta", {}) != source_meta:
							return
						deposit_count = mini(source_count, target_item.max_stack - int(target.get("count", 0)))
						if deposit_count <= 0:
							return
				Net.request_base_chest_transaction({
					"type": "chest_deposit",
					"revision": Net.base_chest_revision,
					"item_id": player_item.id,
					"count": deposit_count,
					"meta": source_meta.duplicate(true),
					"source_container": from_c,
					"source_index": from_i,
					"source_count_before": source_count,
					"target_slot": slot_index,
					"station_key": "" if loot_owner is BaseStationsImpl.BaseChest and loot_owner.is_primary_chest else (loot_owner as BaseStation).network_station_key,
				})
		return

	# 0. Батарея -> оружие
	if drag_item != null and drag_item.item_type == ItemData.ItemType.BATTERY and from_c != "loot" and container_id != "loot":
		var dst_sd: Dictionary = _get_current_slot_data()
		var dst_item: ItemData = dst_sd.get("item") as ItemData
		if dst_item != null and (
			dst_item.item_type == ItemData.ItemType.LASER_PISTOL
			or dst_item.item_type == ItemData.ItemType.FLAMETHROWER
		):
			var bc: String = from_c
			var bi: int = from_i
			if bc == "hotbar":
				var t: Dictionary = inventory.get_hotbar_target(from_i)
				bc = str(t["container"]); bi = int(t["index"])
			var wc: String = container_id
			var wi: int = slot_index
			if wc == "hotbar":
				var tw: Dictionary = inventory.get_hotbar_target(slot_index)
				wc = str(tw["container"]); wi = int(tw["index"])
			if not bc.is_empty() and not wc.is_empty():
				if inventory.swap_battery_with_weapon_ref(bc, bi, wc, wi):
					if SoundManager.instance != null:
						SoundManager.instance.play_2d("battery_click_sequence", -3.0, 0.04, 150)
					return

	# 1. Внутри инвентаря игрока
	if from_c != "loot" and container_id != "loot":
		inventory.swap_slots(from_c, from_i, container_id, slot_index)
		return

	# 2. Внешний контейнер <-> Внешний контейнер
	if from_c == "loot" and container_id == "loot" and src_loot != null and loot_owner != null:
		var a: Dictionary = src_loot.get_loot_slot(from_i)
		var b: Dictionary = loot_owner.get_loot_slot(slot_index)
		if _try_merge_slot_dicts(a, b):
			src_loot.set_loot_slot(from_i, {"item": null, "count": 0, "meta": {}} if int(a.get("count", 0)) <= 0 else a)
			loot_owner.set_loot_slot(slot_index, b)
			return
		if b.get("item") != null and src_loot.has_method("can_accept_loot_slot"):
			if not src_loot.call("can_accept_loot_slot", from_i, b["item"]):
				return
		src_loot.set_loot_slot(from_i, b)
		loot_owner.set_loot_slot(slot_index, a)
		return

	# 3. Внешний контейнер -> Инвентарь игрока
	if from_c == "loot" and src_loot != null:
		var loot_sd: Dictionary = src_loot.get_loot_slot(from_i)
		if container_id == "backpack_equip":
			inventory.sync_backpack_meta()
		var target_sd: Dictionary = inventory.get_slot(container_id, slot_index)
		if container_id in ["backpack", "belt", "chest"] and _try_merge_slot_dicts(loot_sd, target_sd):
			src_loot.set_loot_slot(from_i, {"item": null, "count": 0, "meta": {}} if int(loot_sd.get("count", 0)) <= 0 else loot_sd)
			inventory.inventory_changed.emit()
			return
		if target_sd.get("item") != null and src_loot.has_method("can_accept_loot_slot"):
			if not src_loot.call("can_accept_loot_slot", from_i, target_sd["item"]):
				return
		inventory.set_slot_direct(container_id, slot_index, loot_sd)
		src_loot.set_loot_slot(from_i, target_sd)
		inventory.inventory_changed.emit()
		inventory.canisters_changed.emit(inventory.get_ore_fill(), inventory.get_slag_fill())
		return

	# 4. Инвентарь игрока -> Внешний контейнер
	if container_id == "loot" and loot_owner != null:
		if from_c == "backpack_equip":
			inventory.sync_backpack_meta()
		var target_loot: Dictionary = loot_owner.get_loot_slot(slot_index)
		var player_sd: Dictionary = inventory.get_slot(from_c, from_i)
		var old_id: String = (player_sd["item"] as ItemData).id if player_sd.get("item") else ""
		if from_c in ["backpack", "belt", "chest"] and _try_merge_slot_dicts(player_sd, target_loot):
			if int(player_sd.get("count", 0)) <= 0:
				inventory.set_slot_direct(from_c, from_i, inventory._empty_slot())
				inventory._relink_or_clear_empty_ref(from_c, from_i, old_id)
			loot_owner.set_loot_slot(slot_index, target_loot)
			inventory.inventory_changed.emit()
			return
		if target_loot.get("item") != null and not inventory.can_accept_in_container(from_c, target_loot["item"], target_loot.get("meta", {})):
			return
		inventory.set_slot_direct(from_c, from_i, target_loot)
		loot_owner.set_loot_slot(slot_index, player_sd)
		if target_loot.get("item") == null:
			inventory._relink_or_clear_empty_ref(from_c, from_i, old_id)
		inventory.inventory_changed.emit()
		inventory.canisters_changed.emit(inventory.get_ore_fill(), inventory.get_slag_fill())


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
