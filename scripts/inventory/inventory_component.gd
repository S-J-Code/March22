class_name InventoryComponent
extends Node

const ItemDataGd = preload("res://scripts/inventory/item_data.gd")

const HOTBAR_SIZE: int = 5
const BACKPACK_SIZE: int = 32

signal inventory_changed()
signal selected_slot_changed(index: int)
signal canisters_changed(ore_fill: Vector2, slag_fill: Vector2)

const MAX_COMFORTABLE_WEIGHT: float = 25.0
const CANISTER_FULL_EXTRA_WEIGHT: float = 5.0

var backpack_slots: Array[Dictionary] = []
var hotbar_links: Array[int] = [-1, -1, -1, -1, -1]
var selected_index: int = 0:
	set(v):
		selected_index = clampi(v, 0, HOTBAR_SIZE - 1)
		selected_slot_changed.emit(selected_index)
var ore_canister_slot: Dictionary = {"item": null, "count": 0, "meta": {"capacity": 100.0, "total": 0.0, "ores": {}}}
var slag_canister_slot: Dictionary = {"item": null, "count": 0, "meta": {"capacity": 100.0, "slag": 0.0}}
var o2_tank_slot: Dictionary = {"item": null, "count": 0, "meta": {"charge": 0.0, "max_charge": 100.0}}
var battery_slot: Dictionary = {"item": null, "count": 0, "meta": {"charge": 0.0, "max_charge": 100.0}}


func _init() -> void:
	backpack_slots.resize(BACKPACK_SIZE)
	for i in BACKPACK_SIZE:
		backpack_slots[i] = {"item": null, "count": 0, "meta": {}}


func _empty_slot() -> Dictionary:
	return {"item": null, "count": 0, "meta": {}}


func select_slot(idx: int) -> void:
	selected_index = clampi(idx, 0, HOTBAR_SIZE - 1)


func cycle_slot(step: int) -> void:
	var n = (selected_index + step) % HOTBAR_SIZE
	if n < 0:
		n += HOTBAR_SIZE
	selected_index = n


func get_hotbar_backpack_index(hotbar_idx: int) -> int:
	if hotbar_idx < 0 or hotbar_idx >= HOTBAR_SIZE: return -1
	var bp_idx: int = hotbar_links[hotbar_idx]
	if bp_idx < 0 or bp_idx >= BACKPACK_SIZE: return -1
	if backpack_slots[bp_idx]["item"] == null: return -1
	return bp_idx


func get_hotbar_index_for_backpack(bp_idx: int) -> int:
	for i in range(HOTBAR_SIZE):
		if hotbar_links[i] == bp_idx:
			return i
	return -1


func get_slot(container_id: String, idx: int) -> Dictionary:
	match container_id:
		"backpack":
			if idx >= 0 and idx < BACKPACK_SIZE:
				return backpack_slots[idx]
		"hotbar":
			var bp_idx: int = get_hotbar_backpack_index(idx)
			if bp_idx != -1:
				return backpack_slots[bp_idx]
		"ore_canister":
			return ore_canister_slot
		"slag_canister":
			return slag_canister_slot
		"o2_tank":
			return o2_tank_slot
		"battery":
			return battery_slot
	return _empty_slot()


func get_selected_slot() -> Dictionary:
	return get_slot("hotbar", selected_index)


func set_hotbar_link(hotbar_idx: int, bp_idx: int) -> void:
	if hotbar_idx < 0 or hotbar_idx >= HOTBAR_SIZE: return
	if bp_idx < 0 or bp_idx >= BACKPACK_SIZE or backpack_slots[bp_idx]["item"] == null: return
	for i in range(HOTBAR_SIZE):
		if hotbar_links[i] == bp_idx:
			hotbar_links[i] = -1
	hotbar_links[hotbar_idx] = bp_idx
	inventory_changed.emit()


func clear_hotbar_link(hotbar_idx: int) -> void:
	if hotbar_idx < 0 or hotbar_idx >= HOTBAR_SIZE: return
	if hotbar_links[hotbar_idx] != -1:
		hotbar_links[hotbar_idx] = -1
		inventory_changed.emit()


func _relink_or_clear_empty_slot(bp_idx: int, old_item_id: String) -> void:
	for i in range(HOTBAR_SIZE):
		if hotbar_links[i] == bp_idx:
			var replacement: int = -1
			if old_item_id != "":
				for j in range(BACKPACK_SIZE):
					var s: Dictionary = backpack_slots[j]
					if s["item"] != null and s["item"].id == old_item_id and get_hotbar_index_for_backpack(j) == -1:
						replacement = j
						break
			hotbar_links[i] = replacement


func add_item(item, amount: int, meta_data: Dictionary = {}) -> int:
	if amount <= 0: return 0
	var rem := amount
	var stackable: bool = item.max_stack > 1 and meta_data.is_empty()
	if stackable:
		for i in BACKPACK_SIZE:
			var s = backpack_slots[i]
			if s.item != null and s.item.id == item.id and s.count < item.max_stack \
					and (s.get("meta", {}) as Dictionary).is_empty():
				var space = item.max_stack - s.count
				var add = mini(rem, space)
				s.count += add
				rem -= add
				if rem <= 0:
					inventory_changed.emit()
					return 0
	for i in BACKPACK_SIZE:
		var s = backpack_slots[i]
		if s.item == null:
			var add = mini(rem, item.max_stack)
			s.item = item
			s.count = add
			rem -= add
			if not meta_data.is_empty():
				s.meta = meta_data.duplicate(true)
			_init_reusable_meta(s)
			if rem <= 0:
				inventory_changed.emit()
				return 0
	inventory_changed.emit()
	return rem


func consume_from_slot(container_id: String, idx: int, amount: int = 1) -> bool:
	var bp_idx: int = idx
	if container_id == "hotbar":
		bp_idx = get_hotbar_backpack_index(idx)
		if bp_idx == -1: return false
	if bp_idx < 0 or bp_idx >= BACKPACK_SIZE: return false
	var s = backpack_slots[bp_idx]
	if s.item == null or s.count < amount: return false
	s.count -= amount
	var old_id: String = s.item.id if s.item else ""
	if s.count <= 0:
		var it_type: int = s.item.item_type if s.item else -1
		if it_type == ItemDataGd.ItemType.O2_TANK or it_type == ItemDataGd.ItemType.BATTERY:
			pass
		else:
			backpack_slots[bp_idx] = _empty_slot()
			_relink_or_clear_empty_slot(bp_idx, old_id)
	inventory_changed.emit()
	return true


func consume_selected(amount: int = 1) -> bool:
	return consume_from_slot("hotbar", selected_index, amount)


func drain_slot_charge(container_id: String, idx: int, amount: float) -> float:
	var bp_idx: int = idx
	if container_id == "hotbar":
		bp_idx = get_hotbar_backpack_index(idx)
		if bp_idx == -1: return 0.0
	if bp_idx < 0 or bp_idx >= BACKPACK_SIZE: return 0.0
	var s: Dictionary = backpack_slots[bp_idx]
	if s.item == null: return 0.0
	var it_type: int = s.item.item_type
	if it_type != ItemDataGd.ItemType.O2_TANK and it_type != ItemDataGd.ItemType.BATTERY:
		return 0.0
	var charge: float = float(s.meta.get("charge", 0.0))
	if charge <= 0.0: return 0.0
	var drained: float = minf(amount, charge)
	s.meta["charge"] = charge - drained
	inventory_changed.emit()
	return drained


# Масса предмета с учётом количества и содержимого канистры (тара + руда/шлак).
static func compute_item_weight(item, count: int = 1, meta: Dictionary = {}) -> float:
	if item == null:
		return 0.2
	var w: float = item.weight * float(maxi(1, count))
	var cap: float = maxf(float(meta.get("capacity", 100.0)), 1.0)
	if item.item_type == ItemData.ItemType.ORE_CANISTER:
		w += (float(meta.get("total", 0.0)) / cap) * CANISTER_FULL_EXTRA_WEIGHT
	elif item.item_type == ItemData.ItemType.SLAG_CANISTER:
		w += (float(meta.get("slag", 0.0)) / cap) * CANISTER_FULL_EXTRA_WEIGHT
	return maxf(0.05, w)


func get_total_weight() -> float:
	var total: float = 0.0
	for s in backpack_slots:
		if s.item:
			total += compute_item_weight(s.item, s.count, s.meta)
	if ore_canister_slot.item:
		total += compute_item_weight(ore_canister_slot.item, ore_canister_slot.count, ore_canister_slot.meta)
	if slag_canister_slot.item:
		total += compute_item_weight(slag_canister_slot.item, slag_canister_slot.count, slag_canister_slot.meta)
	if o2_tank_slot.item:
		total += compute_item_weight(o2_tank_slot.item, o2_tank_slot.count, o2_tank_slot.meta)
	if battery_slot.item:
		total += compute_item_weight(battery_slot.item, battery_slot.count, battery_slot.meta)
	return total


# Доля от лимита комфортного веса. limit_kg передаёт владелец статов
# (PlayerStatsComponent.get_max_comfortable_weight) — иначе Сила не учитывалась бы.
func get_weight_ratio(limit_kg: float = MAX_COMFORTABLE_WEIGHT) -> float:
	var limit: float = limit_kg if limit_kg > 0.0 else MAX_COMFORTABLE_WEIGHT
	if limit <= 0.0: return 1.0
	return get_total_weight() / limit


func can_mine_rock() -> bool:
	if slag_canister_slot.get("item") == null:
		return false
	var m: Dictionary = slag_canister_slot.get("meta", {}) as Dictionary
	return float(m.get("slag", 0.0)) < float(m.get("capacity", 100.0))


func can_mine_ore() -> bool:
	if ore_canister_slot.get("item") == null:
		return false
	var m: Dictionary = ore_canister_slot.get("meta", {}) as Dictionary
	return float(m.get("total", 0.0)) < float(m.get("capacity", 100.0))


func add_ore(mat_type: int, amount: float) -> float:
	if ore_canister_slot.get("item") == null or amount <= 0.0:
		return 0.0
	var m: Dictionary = ore_canister_slot.get("meta", {}) as Dictionary
	var cap: float = float(m.get("capacity", 100.0))
	var tot: float = float(m.get("total", 0.0))
	if tot >= cap:
		return 0.0
	var add: float = minf(amount, cap - tot)
	if not m.has("ores") or not (m["ores"] is Dictionary):
		m["ores"] = {}
	var ores: Dictionary = m["ores"]
	ores[mat_type] = float(ores.get(mat_type, 0.0)) + add
	m["total"] = tot + add
	m["capacity"] = cap
	ore_canister_slot["meta"] = m
	inventory_changed.emit()
	canisters_changed.emit(get_ore_fill(), get_slag_fill())
	return add


func add_slag(amount: float) -> float:
	if slag_canister_slot.get("item") == null or amount <= 0.0:
		return 0.0
	var m: Dictionary = slag_canister_slot.get("meta", {}) as Dictionary
	var cap: float = float(m.get("capacity", 100.0))
	var cur: float = float(m.get("slag", 0.0))
	if cur >= cap:
		return 0.0
	var add: float = minf(amount, cap - cur)
	m["slag"] = cur + add
	m["capacity"] = cap
	slag_canister_slot["meta"] = m
	inventory_changed.emit()
	canisters_changed.emit(get_ore_fill(), get_slag_fill())
	return add


func consume_slag(amount: float) -> bool:
	if slag_canister_slot.get("item") == null:
		return false
	var m: Dictionary = slag_canister_slot.get("meta", {}) as Dictionary
	var cur: float = float(m.get("slag", 0.0))
	if cur < amount:
		return false
	m["slag"] = cur - amount
	slag_canister_slot["meta"] = m
	inventory_changed.emit()
	canisters_changed.emit(get_ore_fill(), get_slag_fill())
	return true


func get_ore_fill() -> Vector2:
	if ore_canister_slot.get("item") == null:
		return Vector2.ZERO
	var m: Dictionary = ore_canister_slot.get("meta", {}) as Dictionary
	return Vector2(float(m.get("total", 0.0)), float(m.get("capacity", 100.0)))


func get_slag_fill() -> Vector2:
	if slag_canister_slot.get("item") == null:
		return Vector2.ZERO
	var m: Dictionary = slag_canister_slot.get("meta", {}) as Dictionary
	return Vector2(float(m.get("slag", 0.0)), float(m.get("capacity", 100.0)))


func get_ore_breakdown() -> Dictionary:
	if ore_canister_slot.get("item") == null:
		return {}
	var m: Dictionary = ore_canister_slot.get("meta", {}) as Dictionary
	var ores = m.get("ores", {})
	return (ores as Dictionary).duplicate() if ores is Dictionary else {}


func _init_reusable_meta(s: Dictionary) -> void:
	if not s.item: return
	var it_type: int = s.item.item_type
	if it_type == ItemDataGd.ItemType.O2_TANK or it_type == ItemDataGd.ItemType.BATTERY \
		or it_type == ItemDataGd.ItemType.LASER_PISTOL or it_type == ItemDataGd.ItemType.FLAMETHROWER:
		if s.meta.is_empty():
			s.meta = {"charge": s.item.max_charge, "max_charge": s.item.max_charge}
	elif it_type == ItemDataGd.ItemType.ORE_CANISTER:
		if s.meta.is_empty():
			s.meta = {"capacity": s.item.max_capacity, "total": 0.0, "ores": {}}
	elif it_type == ItemDataGd.ItemType.SLAG_CANISTER:
		if s.meta.is_empty():
			s.meta = {"capacity": s.item.max_capacity, "slag": 0.0}


func can_accept_in_container(container_id: String, item) -> bool:
	if item == null: return true
	if container_id == "ore_canister": return item.item_type == ItemDataGd.ItemType.ORE_CANISTER
	if container_id == "slag_canister": return item.item_type == ItemDataGd.ItemType.SLAG_CANISTER
	if container_id == "o2_tank": return item.item_type == ItemDataGd.ItemType.O2_TANK
	if container_id == "battery": return item.item_type == ItemDataGd.ItemType.BATTERY
	return true


func swap_slots(from_container: String, from_idx: int, to_container: String, to_idx: int) -> bool:
	if from_container == "hotbar" and to_container == "hotbar":
		if from_idx < 0 or from_idx >= HOTBAR_SIZE: return false
		if to_idx < 0 or to_idx >= HOTBAR_SIZE: return false
		var tmp = hotbar_links[from_idx]
		hotbar_links[from_idx] = hotbar_links[to_idx]
		hotbar_links[to_idx] = tmp
		inventory_changed.emit()
		return true
	if to_container == "hotbar" and from_container == "backpack":
		if from_idx < 0 or from_idx >= BACKPACK_SIZE: return false
		if backpack_slots[from_idx]["item"] == null: return false
		set_hotbar_link(to_idx, from_idx)
		return true
	if from_container == "hotbar" and to_container == "backpack":
		clear_hotbar_link(from_idx)
		return true
	if from_container == "backpack" and to_container == "backpack":
		return _swap_backpack_slots(from_idx, to_idx)
	if (from_container == "backpack" and _is_equip_container(to_container)) \
		or (_is_equip_container(from_container) and to_container == "backpack"):
		return _swap_backpack_equip(from_container, from_idx, to_container, to_idx)
	return false


func _is_equip_container(container_id: String) -> bool:
	return container_id == "ore_canister" or container_id == "slag_canister" \
		or container_id == "o2_tank" or container_id == "battery"


func _get_equip_slot(container_id: String) -> Dictionary:
	match container_id:
		"ore_canister": return ore_canister_slot
		"slag_canister": return slag_canister_slot
		"o2_tank": return o2_tank_slot
		"battery": return battery_slot
	return ore_canister_slot


func _swap_backpack_slots(from_idx: int, to_idx: int) -> bool:
	if from_idx < 0 or from_idx >= BACKPACK_SIZE: return false
	if to_idx < 0 or to_idx >= BACKPACK_SIZE: return false
	if from_idx == to_idx: return false
	var src = backpack_slots[from_idx]
	var dst = backpack_slots[to_idx]
	if src.item != null and dst.item != null and src.item.id == dst.item.id \
		and dst.item.max_stack > 1 \
		and (src.get("meta", {}) as Dictionary).is_empty() \
		and (dst.get("meta", {}) as Dictionary).is_empty():
		var space = dst.item.max_stack - dst.count
		var move = mini(src.count, space)
		if move > 0:
			src.count -= move
			dst.count += move
			var old_id: String = src.item.id if src.item else ""
			if src.count <= 0:
				backpack_slots[from_idx] = _empty_slot()
				_relink_or_clear_empty_slot(from_idx, old_id)
			inventory_changed.emit()
			return true
	var tmp_item = src.item; var tmp_count = src.count; var tmp_meta = src.meta
	src.item = dst.item; src.count = dst.count; src.meta = dst.meta
	dst.item = tmp_item; dst.count = tmp_count; dst.meta = tmp_meta
	for i in range(HOTBAR_SIZE):
		if hotbar_links[i] == from_idx:
			hotbar_links[i] = to_idx
		elif hotbar_links[i] == to_idx:
			hotbar_links[i] = from_idx
	inventory_changed.emit()
	return true


func _swap_backpack_equip(from_cont: String, from_idx: int, to_cont: String, to_idx: int) -> bool:
	var bp_idx: int = from_idx if from_cont == "backpack" else to_idx
	var equip_slot: Dictionary = _get_equip_slot(to_cont if from_cont == "backpack" else from_cont)
	if bp_idx < 0 or bp_idx >= BACKPACK_SIZE: return false
	var bp_slot = backpack_slots[bp_idx]

	if not can_accept_in_container(from_cont, equip_slot.item if from_cont != "backpack" else bp_slot.item): return false
	if not can_accept_in_container(to_cont, bp_slot.item if to_cont != "backpack" else equip_slot.item): return false

	var tmp_item = bp_slot.item; var tmp_count = bp_slot.count; var tmp_meta = bp_slot.meta
	bp_slot.item = equip_slot.item; bp_slot.count = equip_slot.count
	bp_slot.meta = equip_slot.meta.duplicate(true) if equip_slot.meta else {}
	equip_slot.item = tmp_item; equip_slot.count = tmp_count
	equip_slot.meta = tmp_meta.duplicate(true) if tmp_meta else {}

	if bp_slot.item == null or _is_equip_type_item(bp_slot.item.item_type):
		for i in range(HOTBAR_SIZE):
			if hotbar_links[i] == bp_idx:
				hotbar_links[i] = -1

	inventory_changed.emit()
	canisters_changed.emit(get_ore_fill(), get_slag_fill())
	return true


func quick_swap_equipment(bp_idx: int) -> bool:
	if bp_idx < 0 or bp_idx >= BACKPACK_SIZE: return false
	var slot: Dictionary = backpack_slots[bp_idx]
	if slot.item == null: return false
	var it_type: int = slot.item.item_type

	var target_id: String = ""
	match it_type:
		ItemDataGd.ItemType.O2_TANK: target_id = "o2_tank"
		ItemDataGd.ItemType.BATTERY: target_id = "battery"
		ItemDataGd.ItemType.ORE_CANISTER: target_id = "ore_canister"
		ItemDataGd.ItemType.SLAG_CANISTER: target_id = "slag_canister"
		_: return false

	var equip_slot: Dictionary = _get_equip_slot(target_id)
	if equip_slot.item != null and not can_accept_in_container(target_id, slot.item):
		return false

	var tmp_item = slot.item; var tmp_count = slot.count; var tmp_meta = slot.meta
	slot.item = equip_slot.item; slot.count = equip_slot.count
	slot.meta = equip_slot.meta.duplicate(true) if equip_slot.meta else {}
	equip_slot.item = tmp_item; equip_slot.count = tmp_count
	equip_slot.meta = tmp_meta.duplicate(true) if tmp_meta else {}

	if slot.item == null or _is_equip_type_item(slot.item.item_type):
		for i in range(HOTBAR_SIZE):
			if hotbar_links[i] == bp_idx:
				hotbar_links[i] = -1

	inventory_changed.emit()
	canisters_changed.emit(get_ore_fill(), get_slag_fill())
	return true


func _is_equip_type_item(it_type: int) -> bool:
	return it_type == ItemDataGd.ItemType.ORE_CANISTER \
		or it_type == ItemDataGd.ItemType.SLAG_CANISTER \
		or it_type == ItemDataGd.ItemType.O2_TANK \
		or it_type == ItemDataGd.ItemType.BATTERY


func get_o2_fill() -> Vector2:
	if not o2_tank_slot.item:
		return Vector2(0.0, 100.0)
	return Vector2(float(o2_tank_slot.meta.get("charge", 0.0)), float(o2_tank_slot.meta.get("max_charge", 100.0)))


func get_battery_fill() -> Vector2:
	if not battery_slot.item:
		return Vector2(0.0, 100.0)
	return Vector2(float(battery_slot.meta.get("charge", 0.0)), float(battery_slot.meta.get("max_charge", 100.0)))


func drain_equipped_o2(amount: float) -> float:
	if not o2_tank_slot.item:
		return amount
	var charge: float = float(o2_tank_slot.meta.get("charge", 0.0))
	if charge <= 0.0:
		return amount
	var drained: float = minf(amount, charge)
	o2_tank_slot.meta["charge"] = charge - drained
	inventory_changed.emit()
	return amount - drained


func drain_equipped_battery(amount: float) -> bool:
	if not battery_slot.item:
		return false
	var charge: float = float(battery_slot.meta.get("charge", 0.0))
	if charge <= 0.0:
		return false
	battery_slot.meta["charge"] = maxf(charge - amount, 0.0)
	inventory_changed.emit()
	return true


func refill_equipped_o2_full() -> void:
	if not o2_tank_slot.item:
		return
	var max_ch: float = float(o2_tank_slot.meta.get("max_charge", 100.0))
	o2_tank_slot.meta["charge"] = max_ch
	inventory_changed.emit()


func refill_equipped_battery_full() -> void:
	if not battery_slot.item:
		return
	var max_ch: float = float(battery_slot.meta.get("max_charge", 100.0))
	battery_slot.meta["charge"] = max_ch
	inventory_changed.emit()


# ─── Лазерный пистолет ────────────────────────────────────────
func _is_pistol_slot(bp_idx: int) -> bool:
	if bp_idx < 0 or bp_idx >= BACKPACK_SIZE: return false
	var s: Dictionary = backpack_slots[bp_idx]
	return s.item != null and s.item.item_type == ItemDataGd.ItemType.LASER_PISTOL


func drain_pistol_shot(bp_idx: int, percent: float = 1.0) -> bool:
	if not _is_pistol_slot(bp_idx): return false
	var m: Dictionary = backpack_slots[bp_idx].meta
	var max_ch: float = float(m.get("max_charge", 100.0))
	var cost: float = max_ch * percent * 0.01
	var charge: float = float(m.get("charge", 0.0))
	if charge < cost - 0.0001: return false
	m["charge"] = maxf(charge - cost, 0.0)
	inventory_changed.emit()
	return true


func get_slot_charge_fill(slot: Dictionary) -> Vector2:
	if slot.get("item") == null: return Vector2.ZERO
	var m: Dictionary = slot.get("meta", {})
	return Vector2(float(m.get("charge", 0.0)), float(m.get("max_charge", 100.0)))


func reload_pistol(bp_idx: int) -> bool:
	if not _is_pistol_slot(bp_idx): return false
	var pm: Dictionary = backpack_slots[bp_idx].meta
	var cur: float = float(pm.get("charge", 0.0))
	var best: int = -1
	var best_ch: float = cur + 1.0
	for i in range(BACKPACK_SIZE):
		var s: Dictionary = backpack_slots[i]
		if s.item == null or s.item.item_type != ItemDataGd.ItemType.BATTERY:
			continue
		var ch: float = float(s.meta.get("charge", 0.0))
		if ch > best_ch:
			best_ch = ch
			best = i
	if best == -1: return false
	var bm: Dictionary = backpack_slots[best].meta
	pm["charge"] = minf(best_ch, float(pm.get("max_charge", 100.0)))
	bm["charge"] = cur
	inventory_changed.emit()
	return true


# Установка конкретной батареи перетаскиванием на оружие: заряды честно меняются местами
# (пистолет/огнемёт получает заряд батареи, а батарея — старый заряд оружия).
func swap_battery_with_weapon(battery_bp_idx: int, weapon_bp_idx: int) -> bool:
	if battery_bp_idx < 0 or battery_bp_idx >= BACKPACK_SIZE:
		return false
	if weapon_bp_idx < 0 or weapon_bp_idx >= BACKPACK_SIZE:
		return false
	if battery_bp_idx == weapon_bp_idx:
		return false

	var bat_slot: Dictionary = backpack_slots[battery_bp_idx]
	var wep_slot: Dictionary = backpack_slots[weapon_bp_idx]
	var bat_item: ItemData = bat_slot.get("item") as ItemData
	var wep_item: ItemData = wep_slot.get("item") as ItemData

	if bat_item == null or bat_item.item_type != ItemDataGd.ItemType.BATTERY:
		return false
	if wep_item == null or (wep_item.item_type != ItemDataGd.ItemType.LASER_PISTOL \
			and wep_item.item_type != ItemDataGd.ItemType.FLAMETHROWER):
		return false

	var b_meta: Dictionary = (bat_slot.get("meta", {}) as Dictionary).duplicate(true)
	var w_meta: Dictionary = (wep_slot.get("meta", {}) as Dictionary).duplicate(true)

	var bat_charge: float = float(b_meta.get("charge", bat_item.max_charge))
	var wep_charge: float = float(w_meta.get("charge", 0.0))
	var wep_max: float = float(w_meta.get("max_charge", wep_item.max_charge))
	if wep_max <= 0.0:
		wep_max = wep_item.max_charge

	w_meta["charge"] = clampf(bat_charge, 0.0, wep_max)
	w_meta["max_charge"] = wep_max
	b_meta["charge"] = wep_charge
	b_meta["max_charge"] = float(b_meta.get("max_charge", bat_item.max_charge))

	wep_slot["meta"] = w_meta
	bat_slot["meta"] = b_meta

	inventory_changed.emit()
	return true


# ─── Снятие батареи из оружия («Разрядить») ───────────────────
func is_charge_weapon(bp_idx: int) -> bool:
	if bp_idx < 0 or bp_idx >= BACKPACK_SIZE:
		return false
	var it: ItemData = backpack_slots[bp_idx].get("item") as ItemData
	if it == null:
		return false
	return it.item_type == ItemDataGd.ItemType.LASER_PISTOL \
		or it.item_type == ItemDataGd.ItemType.FLAMETHROWER


func make_battery_item(_charge: float, max_charge: float = 100.0) -> ItemData:
	var it := ItemDataGd.new()
	it.id = "battery"
	it.display_name = "Аккумулятор"
	it.item_type = ItemDataGd.ItemType.BATTERY
	it.max_stack = 1
	it.weight = 1.0
	it.icon_color = Color(1.0, 0.85, 0.2)
	it.short_label = "BAT"
	it.max_charge = max_charge
	it.can_drop = true
	it.short_description = "Съёмная энергоячейка, снятая с оружия."
	it.detailed_description = "Заряжается на базе (зарядник). Ставится обратно в оружие клавишей R."
	it.usage_hint = "Держите в рюкзаке: с оружием в руках нажмите R для перезарядки."
	return it


# Возвращает {"ok": bool, "msg": String}
func unload_weapon(bp_idx: int) -> Dictionary:
	if not is_charge_weapon(bp_idx):
		return {"ok": false, "msg": "Из этого предмета нельзя снять батарею"}
	var slot: Dictionary = backpack_slots[bp_idx]
	var meta: Dictionary = slot.get("meta", {})
	var charge: float = float(meta.get("charge", 0.0))
	var max_ch: float = float(meta.get("max_charge", 100.0))
	if charge <= 0.001:
		return {"ok": false, "msg": "Оружие уже разряжено"}
	var rem: int = add_item(make_battery_item(charge, max_ch), 1, {"charge": charge, "max_charge": max_ch})
	if rem > 0:
		return {"ok": false, "msg": "Нет места в рюкзаке под батарею"}
	meta["charge"] = 0.0
	meta["max_charge"] = max_ch
	slot["meta"] = meta
	inventory_changed.emit()
	return {"ok": true, "msg": "Батарея снята с оружия (заряд %d%%)" % int(round(charge))}


# ─── Выброс, снятие и фабрика лута ────────────────────────────
func extract_slot_for_drop(container_id: String, idx: int) -> Dictionary:
	var slot: Dictionary = get_slot(container_id, idx)
	var item: ItemData = slot.get("item") as ItemData
	if item == null or not item.can_drop:
		return {}

	var extracted: Dictionary = {
		"item": item,
		"count": int(slot.get("count", 1)),
		"meta": (slot.get("meta", {}) as Dictionary).duplicate(true),
	}

	match container_id:
		"backpack":
			var old_id: String = item.id
			backpack_slots[idx] = _empty_slot()
			_relink_or_clear_empty_slot(idx, old_id)
		"ore_canister":
			ore_canister_slot = _empty_slot()
		"slag_canister":
			slag_canister_slot = _empty_slot()
		"o2_tank":
			o2_tank_slot = _empty_slot()
		"battery":
			battery_slot = _empty_slot()
		_:
			return {}

	inventory_changed.emit()
	canisters_changed.emit(get_ore_fill(), get_slag_fill())
	return extracted


func unequip_to_backpack(container_id: String) -> bool:
	var slot: Dictionary = get_slot(container_id, 0)
	if slot.get("item") == null:
		return false
	for i in range(BACKPACK_SIZE):
		if backpack_slots[i]["item"] == null:
			return swap_slots(container_id, 0, "backpack", i)
	return false


# ─── Быстрый перенос рюкзак <-> внешний контейнер (Shift+ЛКМ, двойной клик) ───
func move_backpack_slot_to_loot(owner: Node, bp_idx: int) -> bool:
	if owner == null or not is_instance_valid(owner) or not owner.has_method("get_loot_slot_count"):
		return false
	if bp_idx < 0 or bp_idx >= BACKPACK_SIZE:
		return false
	var slot: Dictionary = backpack_slots[bp_idx]
	var item: ItemData = slot.get("item") as ItemData
	if item == null or not item.can_drop:
		return false
	var src: Dictionary = {
		"item": item,
		"count": int(slot.get("count", 0)),
		"meta": (slot.get("meta", {}) as Dictionary).duplicate(true),
	}
	if int(src["count"]) <= 0:
		return false
	if not _deposit_into_loot(owner, src):
		return false
	var old_id: String = item.id
	if int(src.get("count", 0)) <= 0:
		backpack_slots[bp_idx] = _empty_slot()
		_relink_or_clear_empty_slot(bp_idx, old_id)
	else:
		slot["count"] = int(src.get("count", 0))
	inventory_changed.emit()
	return true


func _deposit_into_loot(owner: Node, src: Dictionary) -> bool:
	var item: ItemData = src.get("item") as ItemData
	if item == null:
		return false
	var count: int = int(src.get("count", 0))
	var meta: Dictionary = src.get("meta", {}) as Dictionary
	var moved_any: bool = false

	if item.max_stack > 1 and meta.is_empty():
		for i in range(owner.get_loot_slot_count()):
			if count <= 0:
				break
			var s: Dictionary = owner.get_loot_slot(i)
			var it: ItemData = s.get("item") as ItemData
			if it == null or it.id != item.id:
				continue
			if not (s.get("meta", {}) as Dictionary).is_empty():
				continue
			var cur: int = int(s.get("count", 0))
			var space: int = it.max_stack - cur
			if space <= 0:
				continue
			var add_n: int = mini(space, count)
			s["count"] = cur + add_n
			count -= add_n
			owner.set_loot_slot(i, s)
			moved_any = true

	while count > 0:
		var idx: int = _find_loot_accept_empty(owner, item)
		if idx == -1:
			break
		var put_n: int = mini(item.max_stack, count)
		owner.set_loot_slot(idx, {"item": item, "count": put_n, "meta": meta.duplicate(true)})
		count -= put_n
		moved_any = true

	src["count"] = count
	return moved_any


func _find_loot_accept_empty(owner: Node, item: ItemData) -> int:
	for i in range(owner.get_loot_slot_count()):
		var s: Dictionary = owner.get_loot_slot(i)
		if s.get("item") != null:
			continue
		if owner.has_method("can_accept_loot_slot"):
			if not bool(owner.call("can_accept_loot_slot", i, item)):
				continue
		return i
	return -1


func move_loot_slot_to_backpack(owner: Node, loot_idx: int) -> bool:
	if owner == null or not is_instance_valid(owner) or not owner.has_method("get_loot_slot"):
		return false
	var sd: Dictionary = owner.get_loot_slot(loot_idx)
	var item: ItemData = sd.get("item") as ItemData
	if item == null:
		return false
	var cnt: int = int(sd.get("count", 0))
	if cnt <= 0:
		return false
	var meta: Dictionary = (sd.get("meta", {}) as Dictionary).duplicate(true)
	var rem: int = add_item(item, cnt, meta)
	if rem >= cnt:
		return false
	if rem <= 0:
		owner.set_loot_slot(loot_idx, _empty_slot())
	else:
		sd["count"] = rem
		owner.set_loot_slot(loot_idx, sd)
	inventory_changed.emit()
	return true


static func make_loot_item(
	p_id: String, p_name: String, p_short: String, p_color: Color,
	p_weight: float, p_short_desc: String, p_detail_desc: String, p_usage: String
) -> ItemData:
	var it := ItemData.new()
	it.id = p_id
	it.display_name = p_name
	it.item_type = ItemData.ItemType.MONSTER_LOOT
	it.max_stack = 16
	it.can_drop = true
	it.icon_color = p_color
	it.short_label = p_short
	it.weight = p_weight
	it.short_description = p_short_desc
	it.detailed_description = p_detail_desc
	it.usage_hint = p_usage
	return it


# ─── Стартовый набор ──────────────────────────────────────────
func _make_item(
	p_id: String, p_name: String, p_type: int, p_short: String, p_color: Color,
	p_stack: int, p_weight: float, p_short_d: String, p_detail_d: String, p_usage: String,
	p_can_drop: bool = true, p_max_charge: float = 100.0
) -> ItemData:
	var it := ItemDataGd.new()
	it.id = p_id
	it.display_name = p_name
	it.item_type = p_type
	it.short_label = p_short
	it.icon_color = p_color
	it.max_stack = p_stack
	it.weight = p_weight
	it.can_drop = p_can_drop
	it.max_charge = p_max_charge
	it.short_description = p_short_d
	it.detailed_description = p_detail_d
	it.usage_hint = p_usage
	return it


func _ready() -> void:
	# Экипировка на костюме (4 слота)
	var ore_can := _make_item(
		"ore_canister", "Канистра руды", ItemDataGd.ItemType.ORE_CANISTER, "ORE", Color(0.2, 0.6, 0.9),
		1, 1.0,
		"Съёмный контейнер для сбора ценной руды.",
		"Устанавливается в дезинтегратор. Автоматически втягивает выпиленную руду. Полная канистра ощутимо утяжеляет костюм.",
		"Установите в слот снаряжения. При заполнении замените на запасную."
	)
	ore_canister_slot.item = ore_can
	ore_canister_slot.count = 1
	ore_canister_slot.meta = {"capacity": 100.0, "total": 0.0, "ores": {}}

	var slag_can := _make_item(
		"slag_canister", "Бак шлака", ItemDataGd.ItemType.SLAG_CANISTER, "SLG", Color(0.9, 0.45, 0.15),
		1, 0.9,
		"Ёмкость для спрессованной пустой породы.",
		"Наполняется при бурении камня. Содержимое используется для мгновенного возведения заграждений и плотин.",
		"Зажмите V / СКМ, чтобы выплевывать раскалённый шлак."
	)
	slag_canister_slot.item = slag_can
	slag_canister_slot.count = 1
	slag_canister_slot.meta = {"capacity": 100.0, "slag": 30.0}

	var o2_eq := _make_item(
		"o2_tank", "Баллон O2", ItemDataGd.ItemType.O2_TANK, "O2", Color(0.3, 0.85, 1.0),
		1, 1.2,
		"Многоразовый баллон сжатого кислорода.",
		"Обеспечивает дыхание в шахте. При разрядке не исчезает — можно заправить на базе или сбросить ради места.",
		"Перетащите в слот костюма или выберите в хотбаре и нажмите ЛКМ для быстрой замены."
	)
	o2_tank_slot.item = o2_eq
	o2_tank_slot.count = 1
	o2_tank_slot.meta = {"charge": 100.0, "max_charge": 100.0}

	var bat_eq := _make_item(
		"battery", "Аккумулятор", ItemDataGd.ItemType.BATTERY, "BAT", Color(1.0, 0.85, 0.2),
		1, 1.0,
		"Многоразовая энергоячейка костюма.",
		"Питает налобный фонарь, дезинтегратор и перезаряжает лазерный пистолет.",
		"Установите в слот питания или нажмите R с лазером в руках для перезарядки."
	)
	battery_slot.item = bat_eq
	battery_slot.count = 1
	battery_slot.meta = {"charge": 100.0, "max_charge": 100.0}

	# Рюкзак + стартовые ссылки хотбара
	var drill := _make_item(
		"tool_drill", "Дезинтегратор", ItemDataGd.ItemType.TOOL_DRILL, "BUR", Color(0.85, 0.65, 0.15),
		1, 1.4,
		"Шахтёрский пылесос-дезинтегратор.",
		"Разрушает породу и распределяет её по бакам шлака и руды. Работает от аккумулятора костюма.",
		"Удерживайте ЛКМ для бурения, V / СКМ — для сброса шлака.",
		false
	)
	backpack_slots[0] = {"item": drill, "count": 1, "meta": {}}
	hotbar_links[0] = 0

	var flare := _make_item(
		"flare", "Файер", ItemDataGd.ItemType.FLARE, "FLR", Color(1.0, 0.6, 0.1),
		16, 0.06,
		"Химическая сигнальная шашка.",
		"Ярко освещает тоннель в течение 2–3 минут и отпугивает светобоязливых тварей.",
		"Бросайте вперёд клавишей Q или через меню ПКМ."
	)
	backpack_slots[1] = {"item": flare, "count": 6, "meta": {}}
	hotbar_links[1] = 1

	var patch := _make_item(
		"patch_kit", "Заплатка костюма", ItemDataGd.ItemType.PATCH_KIT, "PAT", Color(0.3, 0.8, 0.3),
		8, 0.08,
		"Полевой герметизирующий пластырь.",
		"Заделывает одну пробоину скафандра, останавливая утечку кислорода и шипение.",
		"Выберите в хотбаре (ЛКМ, 1.5 сек) или нажмите «Использовать» через ПКМ."
	)
	backpack_slots[2] = {"item": patch, "count": 3, "meta": {}}
	hotbar_links[2] = 2

	var o2_spare := o2_eq.duplicate() as ItemData
	backpack_slots[3] = {"item": o2_spare, "count": 1, "meta": {"charge": 100.0, "max_charge": 100.0}}
	hotbar_links[3] = 3

	var bat_spare := bat_eq.duplicate() as ItemData
	backpack_slots[4] = {"item": bat_spare, "count": 1, "meta": {"charge": 100.0, "max_charge": 100.0}}
	hotbar_links[4] = 4

	var bp_ore := ore_can.duplicate() as ItemData
	backpack_slots[5] = {"item": bp_ore, "count": 1, "meta": {"capacity": 100.0, "total": 0.0, "ores": {}}}

	var bp_slag := slag_can.duplicate() as ItemData
	backpack_slots[6] = {"item": bp_slag, "count": 1, "meta": {"capacity": 100.0, "slag": 0.0}}

	var ration := _make_item(
		"ration", "Сухпаёк", ItemDataGd.ItemType.RATION, "FD", Color(0.7, 0.5, 0.2),
		8, 0.25,
		"Концентрированный питательный брикет.",
		"Восстанавливает +45 сытости и +5 гидратации. Голод замедляет бег и ускоряет расход O2.",
		"ПКМ → «Съесть» или ЛКМ из хотбара."
	)
	backpack_slots[7] = {"item": ration, "count": 2, "meta": {}}

	var water := _make_item(
		"water_pack", "Фляга воды", ItemDataGd.ItemType.WATER_PACK, "H2O", Color(0.3, 0.6, 0.9),
		8, 0.35,
		"Герметичный пакет очищенной воды.",
		"Восстанавливает +50 гидратации, предотвращая обезвоживание в глубоких шахтах.",
		"ПКМ → «Выпить» или ЛКМ из хотбара."
	)
	backpack_slots[8] = {"item": water, "count": 2, "meta": {}}

	var adr := _make_item(
		"injector_adrenaline", "Инъектор «Адреналин»", ItemDataGd.ItemType.INJECTOR_ADRENALINE, "ADR", Color(1.0, 0.2, 0.15),
		4, 0.10,
		"Стимулятор скорости и бурения.",
		"На 45 сек даёт +30% к скорости бега и +35% к скорости копания. Побочка: +25% к расходу кислорода.",
		"ПКМ → «Использовать» или ЛКМ из хотбара."
	)
	backpack_slots[9] = {"item": adr, "count": 2, "meta": {}}

	var cog := _make_item(
		"injector_coagulant", "Инъектор «Коагулянт»", ItemDataGd.ItemType.INJECTOR_COAGULANT, "COG", Color(0.2, 0.85, 0.7),
		4, 0.10,
		"Аварийный состав от утечек O2.",
		"На 60 сек снижает утечку кислорода через пробоины на 60%.",
		"ПКМ → «Использовать» или ЛКМ из хотбара."
	)
	backpack_slots[10] = {"item": cog, "count": 2, "meta": {}}

	var pistol := _make_item(
		"laser_pistol", "Лазерный пистолет", ItemDataGd.ItemType.LASER_PISTOL, "LAS", Color(0.3, 0.6, 1.0),
		1, 1.2,
		"Компактный импульсный лазер.",
		"Стреляет энергоимпульсами, отбрасывая и уничтожая подземных тварей. Питается от встроенного аккумулятора.",
		"Перетащите на хотбар. ЛКМ — огонь, R — перезарядка из аккумулятора в рюкзаке."
	)
	backpack_slots[11] = {"item": pistol, "count": 1, "meta": {"charge": 100.0, "max_charge": 100.0}}
