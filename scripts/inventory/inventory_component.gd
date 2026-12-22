class_name InventoryComponent
extends Node

const ItemDataGd = preload("res://scripts/inventory/item_data.gd")

const HOTBAR_SIZE: int = 9
const CHEST_SIZE: int = 2
const BELT_SIZE: int = 4
const MAX_BACKPACK_BONUS_SLOTS: int = 5
const MAX_COMFORTABLE_WEIGHT: float = 25.0
const CANISTER_FULL_EXTRA_WEIGHT: float = 5.0
const CONTAINER_MAX_UPGRADES: int = 5
const DEFAULT_MAX_DURABILITY: float = 100.0
# Окно усреднения реально списанного заряда аккумулятора для прогноза таймера HUD.
const BATTERY_DRAIN_WINDOW_SEC: float = 5.0

signal inventory_changed()
signal flashlight_changed()

# Installed parts stay with the suit until the corpse transfer is implemented.
# Empty entries represent factory parts and never create inventory items.
var flashlight_modules: Dictionary = {}
var flashlight_owned: Dictionary = {}

var oxygen_slot_action: Callable
signal selected_slot_changed(index: int)
signal canisters_changed(ore_fill: Vector2, slag_fill: Vector2)
signal item_broken(item_name: String)

# Динамическая сетка надетого рюкзака (0 слотов, если рюкзак не надет)
var backpack_slots: Array[Dictionary] = []
var chest_slots: Array[Dictionary] = []
var belt_slots: Array[Dictionary] = []

# Ссылки хотбара 1..9: {"container": "hand_right"|"hand_left"|"chest"|"belt"|"backpack", "index": int}
var hotbar_links: Array[Dictionary] = []
var selected_index: int = 0:
	set(v):
		selected_index = clampi(v, 0, HOTBAR_SIZE - 1)
		selected_slot_changed.emit(selected_index)

# Слоты экипировки костюма (вокруг персонажа + батарея на поясе)
var ore_canister_slot: Dictionary = {"item": null, "count": 0, "meta": {}}
var slag_canister_slot: Dictionary = {"item": null, "count": 0, "meta": {}}
var o2_tank_slot: Dictionary = {"item": null, "count": 0, "meta": {}}
var battery_slot: Dictionary = {"item": null, "count": 0, "meta": {}}
var backpack_equip_slot: Dictionary = {"item": null, "count": 0, "meta": {}}
var hand_right_slot: Dictionary = {"item": null, "count": 0, "meta": {}}
var hand_left_slot: Dictionary = {"item": null, "count": 0, "meta": {}}

# История реально списанного заряда аккумулятора (игровые секунды + списания).
# Используется только прогнозом таймера HUD: замена и зарядка сбрасывают окно.
var _inventory_time: float = 0.0
var _battery_drain_times: PackedFloat64Array = PackedFloat64Array()
var _battery_drain_values: PackedFloat64Array = PackedFloat64Array()
var _battery_seen_item: ItemData = null
var _battery_seen_charge: float = -1.0

const LINKABLE_CONTAINERS: PackedStringArray = ["hand_right", "hand_left", "chest", "belt", "backpack"]
const SINGLE_EQUIP_CONTAINERS: PackedStringArray = [
	"ore_canister", "slag_canister", "o2_tank", "battery", "backpack_equip", "hand_right", "hand_left"
]


static func _db() -> Variant:
	var loop := Engine.get_main_loop()
	if loop is SceneTree and (loop as SceneTree).root != null:
		return (loop as SceneTree).root.get_node_or_null("GameDB")
	return null


func _init() -> void:
	chest_slots.resize(CHEST_SIZE)
	for i in range(CHEST_SIZE):
		chest_slots[i] = _empty_slot()
	belt_slots.resize(BELT_SIZE)
	for i in range(BELT_SIZE):
		belt_slots[i] = _empty_slot()
	hotbar_links.resize(HOTBAR_SIZE)
	for i in range(HOTBAR_SIZE):
		hotbar_links[i] = _empty_link()


func _ready() -> void:
	reset_to_starter()


# Игровое время нужно для скользящего окна расхода аккумулятора. На паузе
# _process не вызывается, поэтому окно не стареет во время реальной паузы.
func _process(delta: float) -> void:
	_inventory_time += maxf(delta, 0.0)
	_prune_battery_drain_history()
	_sync_battery_tracking()


func _empty_slot() -> Dictionary:
	return {"item": null, "count": 0, "meta": {}}


static func _empty_link() -> Dictionary:
	return {"container": "", "index": -1}


static func is_hand_weapon_type(it_type: int) -> bool:
	return it_type == ItemDataGd.ItemType.TOOL_DRILL \
		or it_type == ItemDataGd.ItemType.LASER_PISTOL \
		or it_type == ItemDataGd.ItemType.FLAMETHROWER \
		or it_type == ItemDataGd.ItemType.MELEE_PICKAXE


static func has_durability_type(it_type: int) -> bool:
	return it_type == ItemDataGd.ItemType.TOOL_DRILL \
		or it_type == ItemDataGd.ItemType.LASER_PISTOL \
		or it_type == ItemDataGd.ItemType.FLAMETHROWER \
		or it_type == ItemDataGd.ItemType.MELEE_PICKAXE \
		or it_type == ItemDataGd.ItemType.O2_TANK \
		or it_type == ItemDataGd.ItemType.BATTERY \
		or it_type == ItemDataGd.ItemType.ORE_CANISTER \
		or it_type == ItemDataGd.ItemType.SLAG_CANISTER \
		or it_type == ItemDataGd.ItemType.BACKPACK


static func get_durability_ratio(slot: Dictionary) -> float:
	var it: ItemData = slot.get("item") as ItemData
	if it == null or not has_durability_type(it.item_type):
		return 1.0
	var m: Dictionary = slot.get("meta", {}) as Dictionary
	var max_d: float = maxf(float(m.get("max_durability", DEFAULT_MAX_DURABILITY)), 1.0)
	var cur_d: float = float(m.get("durability", max_d))
	return clampf(cur_d / max_d, 0.0, 1.0)


# Кривая эффективности: 0–30% прочности → 50–75%, 30–100% → 75–100%.
static func get_efficiency_mult(slot: Dictionary) -> float:
	var it: ItemData = slot.get("item") as ItemData
	if it == null or not has_durability_type(it.item_type):
		return 1.0
	return _efficiency_at_durability(get_durability_ratio(slot))


static func _efficiency_at_durability(r: float) -> float:
	if r >= 0.30:
		return lerpf(0.75, 1.0, (r - 0.30) / 0.70)
	return lerpf(0.50, 0.75, clampf(r / 0.30, 0.0, 1.0))


static func get_durability_state_label(slot: Dictionary) -> String:
	var r: float = get_durability_ratio(slot)
	if r >= 0.70:
		return "Исправен"
	if r >= 0.30:
		return "Поношен"
	return "Критичный износ"


static func get_container_display_name(container_id: String) -> String:
	match container_id:
		"hand_right": return "Прав. рука"
		"hand_left": return "Лев. рука"
		"o2_tank": return "Баллон O₂"
		"battery": return "Аккумулятор"
		"ore_canister": return "Канистра руды"
		"slag_canister": return "Бак шлака"
		"backpack_equip": return "Надетый рюкзак"
		"chest": return "Грудь"
		"belt": return "Пояс"
		"backpack": return "Рюкзак"
		_: return container_id


# Эффективность конкретного экипированного слота ("o2_tank", "battery", "ore_canister"...)
func get_equipped_efficiency(container_id: String) -> float:
	return get_efficiency_mult(get_slot(container_id, 0))


static func get_repair_limit_ratio() -> float:
	var db: Variant = _db()
	var config: Dictionary = db.recipes_db.get("item_repair", {}) if db != null else {}
	return clampf(float(config.get("max_durability_ratio", 0.90)), 0.01, 0.99)


static func _get_repairable_durability(slot: Dictionary) -> float:
	var meta: Dictionary = slot.get("meta", {})
	var max_d: float = maxf(float(meta.get("max_durability", DEFAULT_MAX_DURABILITY)), 1.0)
	var cur_d: float = clampf(float(meta.get("durability", max_d)), 0.0, max_d)
	return maxf(get_repair_limit_ratio() * max_d - cur_d, 0.0)


# Стоимость зависит от прочности, которую верстак может восстановить.
static func get_repair_cost(slot: Dictionary) -> Array[Dictionary]:
	var it: ItemData = slot.get("item") as ItemData
	if it == null or not has_durability_type(it.item_type):
		return []
	var missing: float = _get_repairable_durability(slot)
	if missing <= 0.001:
		return []
	var korit_cnt: int = maxi(1, ceili(missing / 10.0))
	var out: Array[Dictionary] = [{"item_id": "ore_korit", "count": korit_cnt}]

	match it.item_type:
		ItemDataGd.ItemType.TOOL_DRILL, ItemDataGd.ItemType.LASER_PISTOL, \
		ItemDataGd.ItemType.FLAMETHROWER, ItemDataGd.ItemType.MELEE_PICKAXE:
			out.append({"item_id": "ore_lumit", "count": maxi(1, ceili(missing / 25.0))})
		ItemDataGd.ItemType.O2_TANK, ItemDataGd.ItemType.ORE_CANISTER, \
		ItemDataGd.ItemType.SLAG_CANISTER, ItemDataGd.ItemType.BACKPACK:
			out.append({"item_id": "ore_vyaznik", "count": maxi(1, ceili(missing / 25.0))})
		_:
			out.append({"item_id": "ore_lumit", "count": maxi(1, ceili(missing / 30.0))})

	return out


# Все повреждённые предметы игрока для вкладки «Ремонт» на Верстаке
func get_damaged_items() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var order_single: PackedStringArray = [
		"hand_right", "hand_left", "o2_tank", "battery", "ore_canister", "slag_canister", "backpack_equip"
	]
	for cid in order_single:
		var sd: Dictionary = get_slot(cid, 0)
		_append_if_damaged(out, cid, 0, sd)

	for cid in ["chest", "belt", "backpack"]:
		var arr: Array[Dictionary] = _get_array_for_container(cid)
		for i in range(arr.size()):
			_append_if_damaged(out, cid, i, arr[i])

	return out


func _append_if_damaged(out: Array[Dictionary], cid: String, idx: int, sd: Dictionary) -> void:
	var it: ItemData = sd.get("item") as ItemData
	if it == null or not has_durability_type(it.item_type):
		return
	var cost: Array[Dictionary] = get_repair_cost(sd)
	if cost.is_empty():
		return
	var m: Dictionary = sd.get("meta", {}) as Dictionary
	var max_d: float = maxf(float(m.get("max_durability", DEFAULT_MAX_DURABILITY)), 1.0)
	var cur_d: float = float(m.get("durability", max_d))
	out.append({
		"container": cid,
		"index": idx,
		"item": it,
		"slot": sd,
		"durability": cur_d,
		"max_durability": max_d,
		"ratio": clampf(cur_d / max_d, 0.0, 1.0),
		"efficiency": get_efficiency_mult(sd),
		"cost": cost,
	})


static func restore_item_durability(sd: Dictionary, amount: float = -1.0) -> bool:
	var it: ItemData = sd.get("item") as ItemData
	if it == null or not has_durability_type(it.item_type) or is_zero_approx(amount):
		return false
	if _get_repairable_durability(sd) <= 0.001:
		return false
	var m: Dictionary = (sd.get("meta", {}) as Dictionary).duplicate(true)
	var max_d: float = maxf(float(m.get("max_durability", DEFAULT_MAX_DURABILITY)), 1.0)
	var limit: float = max_d * get_repair_limit_ratio()
	var cur_d: float = get_durability_ratio(sd) * max_d
	m["max_durability"] = max_d
	m["durability"] = limit if amount < 0.0 else minf(limit, cur_d + amount)
	sd["meta"] = m
	return true


func repair_item_in_slot(container_id: String, idx: int, amount: float = -1.0) -> bool:
	if not restore_item_durability(get_slot(container_id, idx), amount):
		return false
	if container_id == "backpack":
		sync_backpack_meta()
	inventory_changed.emit()
	return true


func damage_item_durability(container_id: String, idx: int, amount: float) -> bool:
	if amount <= 0.0:
		return false
	var c_id: String = container_id
	var c_idx: int = idx
	if c_id == "hotbar":
		var t: Dictionary = get_hotbar_target(idx)
		c_id = str(t.get("container", ""))
		c_idx = int(t.get("index", -1))
		if c_id.is_empty() or c_idx < 0:
			return false
	var norm_idx: int = 0 if c_id in SINGLE_EQUIP_CONTAINERS else c_idx
	var s: Dictionary = get_slot(c_id, norm_idx)
	var it: ItemData = s.get("item") as ItemData
	if it == null or not has_durability_type(it.item_type):
		return false

	var m: Dictionary = s.get("meta", {}) as Dictionary
	var max_d: float = maxf(float(m.get("max_durability", DEFAULT_MAX_DURABILITY)), 1.0)
	var cur_d: float = float(m.get("durability", max_d)) - amount
	m["max_durability"] = max_d
	m["durability"] = maxf(cur_d, 0.0)
	s["meta"] = m

	if cur_d <= 0.0:
		var broken_name: String = it.display_name
		var old_id: String = it.id
		set_slot_direct(c_id, norm_idx, _empty_slot())
		_relink_or_clear_empty_ref(c_id, norm_idx, old_id)
		if c_id == "backpack":
			sync_backpack_meta()
		item_broken.emit(broken_name)
		inventory_changed.emit()
		canisters_changed.emit(get_ore_fill(), get_slag_fill())
		return true

	if c_id == "backpack":
		sync_backpack_meta()
	inventory_changed.emit()
	return false


static func is_backpack_non_empty(slot: Dictionary) -> bool:
	var it: ItemData = slot.get("item") as ItemData
	if it == null or it.item_type != ItemDataGd.ItemType.BACKPACK:
		return false
	var meta: Dictionary = slot.get("meta", {}) as Dictionary
	var inner: Variant = meta.get("slots", [])
	if inner is Array:
		for s in (inner as Array):
			if s is Dictionary and s.get("item") != null:
				return true
	return false


func is_equipped_backpack_non_empty() -> bool:
	for s in backpack_slots:
		if s.get("item") != null:
			return true
	return false


var frame_allowed := false


func frame_locked() -> bool:
	var item: ItemData = backpack_equip_slot.get("item")
	return not frame_allowed and item != null and item.id == "backpack_exoframe"


func get_backpack_capacity() -> int:
	var it: ItemData = backpack_equip_slot.get("item") as ItemData
	if it == null or it.item_type != ItemDataGd.ItemType.BACKPACK:
		return 0
	var base_cap: int = maxi(1, int(round(it.max_capacity)))
	var meta: Dictionary = backpack_equip_slot.get("meta", {}) as Dictionary
	var bonus: int = clampi(int(meta.get("bonus_slots", 0)), 0, MAX_BACKPACK_BONUS_SLOTS)
	return base_cap + bonus + maxi(0, int(meta.get("legacy_extra_slots", 0)))


func get_equipped_backpack_bonus() -> int:
	if backpack_equip_slot.get("item") == null:
		return 0
	var meta: Dictionary = backpack_equip_slot.get("meta", {}) as Dictionary
	return clampi(int(meta.get("bonus_slots", 0)), 0, MAX_BACKPACK_BONUS_SLOTS)


func can_upgrade_equipped_backpack() -> bool:
	return backpack_equip_slot.get("item") != null and get_equipped_backpack_bonus() < MAX_BACKPACK_BONUS_SLOTS


func upgrade_equipped_backpack() -> bool:
	if not can_upgrade_equipped_backpack():
		return false
	var meta: Dictionary = backpack_equip_slot.get("meta", {}) as Dictionary
	meta["bonus_slots"] = get_equipped_backpack_bonus() + 1
	backpack_equip_slot["meta"] = meta
	backpack_slots.append(_empty_slot())
	sync_backpack_meta()
	inventory_changed.emit()
	return true


func sync_backpack_meta() -> void:
	if backpack_equip_slot.get("item") == null:
		return
	var meta: Dictionary = backpack_equip_slot.get("meta", {}) as Dictionary
	var copy_slots: Array[Dictionary] = []
	for s in backpack_slots:
		if s.get("item") != null:
			copy_slots.append({
				"item": s["item"],
				"count": int(s.get("count", 1)),
				"meta": (s.get("meta", {}) as Dictionary).duplicate(true),
			})
		else:
			copy_slots.append(_empty_slot())
	meta["slots"] = copy_slots
	backpack_equip_slot["meta"] = meta


func _load_backpack_from_equip_slot() -> void:
	var cap: int = get_backpack_capacity()
	backpack_slots.clear()
	if cap <= 0:
		_clear_links_for_container("backpack")
		return
	var meta: Dictionary = backpack_equip_slot.get("meta", {}) as Dictionary
	var raw_slots: Variant = meta.get("slots", [])
	backpack_slots.resize(cap)
	for i in range(cap):
		if raw_slots is Array and i < (raw_slots as Array).size() and (raw_slots as Array)[i] is Dictionary:
			var rs: Dictionary = (raw_slots as Array)[i]
			if rs.get("item") != null:
				backpack_slots[i] = {
					"item": rs["item"],
					"count": int(rs.get("count", 1)),
					"meta": (rs.get("meta", {}) as Dictionary).duplicate(true),
				}
			else:
				backpack_slots[i] = _empty_slot()
		else:
			backpack_slots[i] = _empty_slot()


func _clear_links_for_container(c_id: String) -> void:
	for i in range(HOTBAR_SIZE):
		if str(hotbar_links[i].get("container", "")) == c_id:
			hotbar_links[i] = _empty_link()


# Полная очистка инвентаря (смерть игрока / воскрешение на базе без вещей).
func clear_all_slots() -> void:
	backpack_slots.clear()
	chest_slots.resize(CHEST_SIZE)
	for i in range(CHEST_SIZE):
		chest_slots[i] = _empty_slot()
	belt_slots.resize(BELT_SIZE)
	for i in range(BELT_SIZE):
		belt_slots[i] = _empty_slot()

	ore_canister_slot = _empty_slot()
	slag_canister_slot = _empty_slot()
	o2_tank_slot = _empty_slot()
	battery_slot = _empty_slot()
	backpack_equip_slot = _empty_slot()
	hand_right_slot = _empty_slot()
	hand_left_slot = _empty_slot()
	reset_battery_drain_history()

	hotbar_links.resize(HOTBAR_SIZE)
	for i in range(HOTBAR_SIZE):
		hotbar_links[i] = _empty_link()
	selected_index = 0

	inventory_changed.emit()
	canisters_changed.emit(get_ore_fill(), get_slag_fill())


# ─── Доступ к слотам и хотбару ────────────────────────────────
func select_slot(idx: int) -> void:
	selected_index = clampi(idx, 0, HOTBAR_SIZE - 1)


func cycle_slot(step: int) -> void:
	var n: int = (selected_index + step) % HOTBAR_SIZE
	if n < 0:
		n += HOTBAR_SIZE
	selected_index = n


func get_hotbar_target(hotbar_idx: int) -> Dictionary:
	if hotbar_idx < 0 or hotbar_idx >= HOTBAR_SIZE:
		return _empty_link()
	var lnk: Dictionary = hotbar_links[hotbar_idx]
	var c_id: String = str(lnk.get("container", ""))
	var idx: int = int(lnk.get("index", -1))
	if c_id.is_empty() or idx < 0:
		return _empty_link()
	if get_slot(c_id, idx).get("item") == null:
		return _empty_link()
	return {"container": c_id, "index": idx}


func get_selected_target() -> Dictionary:
	return get_hotbar_target(selected_index)


func get_hotbar_index_for(container_id: String, idx: int) -> int:
	var norm_idx: int = 0 if container_id in SINGLE_EQUIP_CONTAINERS else idx
	for i in range(HOTBAR_SIZE):
		var lnk: Dictionary = hotbar_links[i]
		if str(lnk.get("container", "")) == container_id and int(lnk.get("index", -1)) == norm_idx:
			return i
	return -1


# Обратная совместимость со старыми вызовами
func get_hotbar_backpack_index(hotbar_idx: int) -> int:
	var t: Dictionary = get_hotbar_target(hotbar_idx)
	return int(t["index"]) if str(t["container"]) == "backpack" else -1


func get_hotbar_index_for_backpack(bp_idx: int) -> int:
	return get_hotbar_index_for("backpack", bp_idx)


func get_slot(container_id: String, idx: int) -> Dictionary:
	match container_id:
		"backpack":
			if idx >= 0 and idx < backpack_slots.size():
				return backpack_slots[idx]
		"chest":
			if idx >= 0 and idx < chest_slots.size():
				return chest_slots[idx]
		"belt":
			if idx >= 0 and idx < belt_slots.size():
				return belt_slots[idx]
		"hotbar":
			var t: Dictionary = get_hotbar_target(idx)
			var tc: String = str(t["container"])
			if not tc.is_empty():
				return get_slot(tc, int(t["index"]))
		"ore_canister":
			return ore_canister_slot
		"slag_canister":
			return slag_canister_slot
		"o2_tank":
			return o2_tank_slot
		"battery":
			return battery_slot
		"backpack_equip":
			return backpack_equip_slot
		"hand_right":
			return hand_right_slot
		"hand_left":
			return hand_left_slot
	return _empty_slot()


func set_slot_direct(container_id: String, idx: int, sd: Dictionary) -> void:
	match container_id:
		"backpack":
			if idx >= 0 and idx < backpack_slots.size():
				backpack_slots[idx] = sd
		"chest":
			if idx >= 0 and idx < chest_slots.size():
				chest_slots[idx] = sd
		"belt":
			if idx >= 0 and idx < belt_slots.size():
				belt_slots[idx] = sd
		"ore_canister":
			ore_canister_slot = sd
		"slag_canister":
			slag_canister_slot = sd
		"o2_tank":
			o2_tank_slot = sd
		"battery":
			battery_slot = sd
			reset_battery_drain_history()
		"backpack_equip":
			backpack_equip_slot = sd
			_load_backpack_from_equip_slot()
		"hand_right":
			hand_right_slot = sd
		"hand_left":
			hand_left_slot = sd


func get_selected_slot() -> Dictionary:
	return get_slot("hotbar", selected_index)


func set_hotbar_link_ref(hotbar_idx: int, container_id: String, idx: int) -> bool:
	if hotbar_idx < 0 or hotbar_idx >= HOTBAR_SIZE:
		return false
	if not (container_id in LINKABLE_CONTAINERS):
		return false
	var norm_idx: int = 0 if container_id in SINGLE_EQUIP_CONTAINERS else idx
	var sd: Dictionary = get_slot(container_id, norm_idx)
	var it: ItemData = sd.get("item") as ItemData
	if it == null or it.item_type == ItemDataGd.ItemType.BACKPACK:
		return false
	for i in range(HOTBAR_SIZE):
		var lnk: Dictionary = hotbar_links[i]
		if str(lnk.get("container", "")) == container_id and int(lnk.get("index", -1)) == norm_idx:
			hotbar_links[i] = _empty_link()
	hotbar_links[hotbar_idx] = {"container": container_id, "index": norm_idx}
	inventory_changed.emit()
	return true


func set_hotbar_link(hotbar_idx: int, bp_idx: int) -> void:
	set_hotbar_link_ref(hotbar_idx, "backpack", bp_idx)


func clear_hotbar_link(hotbar_idx: int) -> void:
	if hotbar_idx < 0 or hotbar_idx >= HOTBAR_SIZE:
		return
	if not str(hotbar_links[hotbar_idx].get("container", "")).is_empty():
		hotbar_links[hotbar_idx] = _empty_link()
		inventory_changed.emit()


func _relink_or_clear_empty_ref(container_id: String, idx: int, old_item_id: String) -> void:
	var norm_idx: int = 0 if container_id in SINGLE_EQUIP_CONTAINERS else idx
	for i in range(HOTBAR_SIZE):
		var lnk: Dictionary = hotbar_links[i]
		if str(lnk.get("container", "")) == container_id and int(lnk.get("index", -1)) == norm_idx:
			var rep: Dictionary = _empty_link()
			if not old_item_id.is_empty():
				rep = _find_unlinked_same_item(old_item_id)
			hotbar_links[i] = rep


func _relink_or_clear_empty_slot(bp_idx: int, old_item_id: String) -> void:
	_relink_or_clear_empty_ref("backpack", bp_idx, old_item_id)


func _find_unlinked_same_item(item_id: String) -> Dictionary:
	for c_id in ["belt", "chest", "backpack"]:
		var arr: Array[Dictionary] = _get_array_for_container(c_id)
		for j in range(arr.size()):
			var s: Dictionary = arr[j]
			if s.get("item") != null and (s["item"] as ItemData).id == item_id and get_hotbar_index_for(c_id, j) == -1:
				return {"container": c_id, "index": j}
	return _empty_link()


func flashlight_id(slot: String) -> String:
	var item: ItemData = flashlight_modules.get(slot, {}).get("item")
	return item.id if item else ""


func change_flashlight_module(slot: String, id: String, tier: int) -> bool:
	var db: Variant = _db()
	if db == null or flashlight_id(slot) == id:
		return false
	var spec: Dictionary = db.get_weapon("flashlight").get("module_slots", {}).get(slot, {})
	if not spec.get("active", false) or tier < int(spec.tier):
		return false
	if not id.is_empty() and db.get_item_def(id).get("flashlight_slot", "") != slot:
		return false

	if id.is_empty():
		flashlight_modules.erase(slot)
	else:
		if not flashlight_owned.has(id):
			if consume_item_id(id, 1) != 0:
				return false
			flashlight_owned[id] = true
		flashlight_modules[slot] = {"item": db.make_item_data(id), "count": 1, "meta": {}}
	flashlight_changed.emit()
	inventory_changed.emit()
	return true


func _get_array_for_container(c_id: String) -> Array[Dictionary]:
	match c_id:
		"backpack": return backpack_slots
		"belt": return belt_slots
		"chest": return chest_slots
		_: return []


# ─── Добавление / списание предметов ──────────────────────────
# Returns how many items would fit without mutating inventory or emitting signals.
# Keep the slot ordering and stacking rules in sync with add_item().
func get_add_capacity(item: ItemData, amount: int, meta_data: Dictionary = {}) -> int:
	if item == null or amount <= 0:
		return 0
	if item.item_type == ItemDataGd.ItemType.BACKPACK:
		if backpack_equip_slot.get("item") == null and can_accept_in_container("backpack_equip", item):
			return mini(amount, 1)
		if is_backpack_non_empty({"item": item, "meta": meta_data}):
			return 0

	var rem: int = amount
	var stackable: bool = item.max_stack > 1 and meta_data.is_empty()
	if stackable:
		for c_id in ["belt", "chest", "backpack"]:
			if c_id == "backpack" and frame_locked():
				continue
			var arr: Array[Dictionary] = _get_array_for_container(c_id)
			for s in arr:
				if s.get("item") != null and (s["item"] as ItemData).id == item.id \
						and int(s.get("count", 0)) < item.max_stack \
						and (s.get("meta", {}) as Dictionary).is_empty():
					rem -= mini(rem, item.max_stack - int(s.get("count", 0)))
					if rem <= 0:
						return amount

	for c_id in ["backpack", "belt", "chest"]:
		if c_id == "backpack" and frame_locked():
			continue
		var arr: Array[Dictionary] = _get_array_for_container(c_id)
		for s in arr:
			if s.get("item") == null:
				rem -= mini(rem, item.max_stack)
				if rem <= 0:
					return amount
	return amount - rem


# T-60.1: split a plain stack into a new free inventory slot.
# Only stackable, metadata-free items can be split; equipped/container slots are excluded.
func split_stack(container_id: String, idx: int, amount: int) -> Dictionary:
	var source_container: String = container_id
	var source_idx: int = idx
	if source_container == "hotbar":
		var target: Dictionary = get_hotbar_target(source_idx)
		source_container = str(target.get("container", ""))
		source_idx = int(target.get("index", -1))
	if source_container not in ["backpack", "belt", "chest"] or source_idx < 0:
		return {"ok": false, "reason": "invalid_source"}

	var source: Dictionary = get_slot(source_container, source_idx)
	var item: ItemData = source.get("item") as ItemData
	var count: int = int(source.get("count", 0))
	var meta: Dictionary = source.get("meta", {}) as Dictionary
	if item == null or item.max_stack <= 1 or count <= 1 or not meta.is_empty():
		return {"ok": false, "reason": "not_splittable"}
	if amount <= 0 or amount >= count:
		return {"ok": false, "reason": "invalid_amount"}

	# Prefer an empty slot in the same container, then other regular inventory areas.
	var destination_container: String = ""
	var destination_idx: int = -1
	for c_id in [source_container, "backpack", "belt", "chest"]:
		if destination_container != "":
			break
		var slots: Array[Dictionary] = _get_array_for_container(c_id)
		for i in range(slots.size()):
			if c_id == source_container and i == source_idx:
				continue
			if slots[i].get("item") == null:
				destination_container = c_id
				destination_idx = i
				break
	if destination_container.is_empty():
		return {"ok": false, "reason": "no_space"}

	# All validation is complete; commit both slot changes together.
	var destination: Dictionary = _empty_slot()
	destination["item"] = item
	destination["count"] = amount
	destination["meta"] = meta.duplicate(true)
	source["count"] = count - amount
	set_slot_direct(destination_container, destination_idx, destination)
	if source_container == "backpack" or destination_container == "backpack":
		sync_backpack_meta()
	inventory_changed.emit()
	return {
		"ok": true,
		"item_id": item.id,
		"moved": amount,
		"remaining": count - amount,
		"source_container": source_container,
		"source_index": source_idx,
		"destination_container": destination_container,
		"destination_index": destination_idx,
	}


func add_item(item, amount: int, meta_data: Dictionary = {}) -> int:
	if item == null or amount <= 0:
		return 0

	# Если подбираем рюкзак, а слот рюкзака пуст — сразу надеваем его
	if item.item_type == ItemDataGd.ItemType.BACKPACK and backpack_equip_slot.get("item") == null and can_accept_in_container("backpack_equip", item):
		var m: Dictionary = meta_data.duplicate(true)
		if not m.has("bonus_slots"): m["bonus_slots"] = 0
		if not m.has("slots"): m["slots"] = []
		backpack_equip_slot = {"item": item, "count": 1, "meta": m}
		_load_backpack_from_equip_slot()
		inventory_changed.emit()
		return amount - 1

	# Непустой рюкзак нельзя положить внутрь хранилищ
	if item.item_type == ItemDataGd.ItemType.BACKPACK and is_backpack_non_empty({"item": item, "meta": meta_data}):
		return amount

	var rem: int = amount
	var stackable: bool = item.max_stack > 1 and meta_data.is_empty()

	# 1. Добиваем существующие стаки: пояс -> грудь -> рюкзак
	if stackable:
		for c_id in ["belt", "chest", "backpack"]:
			if c_id == "backpack" and frame_locked():
				continue
			var arr: Array[Dictionary] = _get_array_for_container(c_id)
			for i in range(arr.size()):
				var s: Dictionary = arr[i]
				if s.item != null and s.item.id == item.id and s.count < item.max_stack \
						and (s.get("meta", {}) as Dictionary).is_empty():
					var add_n: int = mini(rem, item.max_stack - s.count)
					s.count += add_n
					rem -= add_n
					if rem <= 0:
						inventory_changed.emit()
						return 0

	# 2. Кладём в пустые слоты: рюкзак -> пояс -> грудь
	for c_id in ["backpack", "belt", "chest"]:
		if c_id == "backpack" and frame_locked():
			continue
		var arr: Array[Dictionary] = _get_array_for_container(c_id)
		for i in range(arr.size()):
			var s: Dictionary = arr[i]
			if s.item == null:
				var add_n: int = mini(rem, item.max_stack)
				s.item = item
				s.count = add_n
				rem -= add_n
				if not meta_data.is_empty():
					s.meta = meta_data.duplicate(true)
				_init_reusable_meta(s)
				if rem <= 0:
					inventory_changed.emit()
					return 0

	inventory_changed.emit()
	return rem


func consume_from_slot(container_id: String, idx: int, amount: int = 1) -> bool:
	var c_id: String = container_id
	var c_idx: int = idx
	if c_id == "hotbar":
		var t: Dictionary = get_hotbar_target(idx)
		c_id = str(t["container"])
		c_idx = int(t["index"])
		if c_id.is_empty() or c_idx < 0:
			return false
	var s: Dictionary = get_slot(c_id, c_idx)
	var it: ItemData = s.get("item") as ItemData
	if it == null or int(s.get("count", 0)) < amount:
		return false
	s["count"] = int(s["count"]) - amount
	var old_id: String = it.id
	if int(s["count"]) <= 0:
			set_slot_direct(c_id, c_idx, _empty_slot())
			_relink_or_clear_empty_ref(c_id, c_idx, old_id)
	inventory_changed.emit()
	return true


func consume_selected(amount: int = 1) -> bool:
	return consume_from_slot("hotbar", selected_index, amount)


func count_item_id(item_id: String) -> int:
	var total: int = 0
	for c_id in ["backpack", "belt", "chest", "hand_right", "hand_left"]:
		if c_id in SINGLE_EQUIP_CONTAINERS:
			var s: Dictionary = get_slot(c_id, 0)
			if s.get("item") != null and (s["item"] as ItemData).id == item_id:
				total += int(s.get("count", 0))
		else:
			for s in _get_array_for_container(c_id):
				if s.get("item") != null and (s["item"] as ItemData).id == item_id:
					total += int(s.get("count", 0))
	return total


func consume_item_id(item_id: String, amount: int) -> int:
	var left: int = amount
	for c_id in ["backpack", "belt", "chest"]:
		var arr: Array[Dictionary] = _get_array_for_container(c_id)
		for i in range(arr.size()):
			if left <= 0:
				return 0
			var s: Dictionary = arr[i]
			var it: ItemData = s.get("item") as ItemData
			if it != null and it.id == item_id:
				var take: int = mini(left, int(s.get("count", 0)))
				consume_from_slot(c_id, i, take)
				left -= take
	return left


# ─── Вес груза ────────────────────────────────────────────────
static func compute_item_weight(item, count: int = 1, meta: Dictionary = {}) -> float:
	if item == null:
		return 0.2
	var extra_w: float = CANISTER_FULL_EXTRA_WEIGHT
	var db: Variant = _db()
	if db != null:
		extra_w = float(db.get_rpg_section("throw_ballistics").get("canister_full_extra_weight_kg", extra_w))
	var w: float = item.weight * float(maxi(1, count))
	# Встроенная батарея учитывается и при нулевом заряде, пока она установлена.
	if item.item_type in [ItemData.ItemType.LASER_PISTOL, ItemData.ItemType.FLAMETHROWER]:
		if has_weapon_battery({"meta": meta}) and db != null:
			var battery: ItemData = db.make_item_data("battery") as ItemData
			if battery != null:
				w += battery.weight * float(maxi(1, count))
	if item.item_type in [ItemData.ItemType.O2_TANK, ItemData.ItemType.ORE_CANISTER, ItemData.ItemType.SLAG_CANISTER]:
		var level: int = clampi(int(meta.get("upgrade_lvl", 0)), 0, CONTAINER_MAX_UPGRADES)
		var cfg: Dictionary = db.recipes_db.get("container_upgrades", {}) if db != null else {}
		var reduction: float = float(cfg.get("weight_reduction_per_upgrade", 0.10))
		w *= maxf(0.0, 1.0 - float(level) * reduction)
	var cap: float = maxf(float(meta.get("capacity", item.max_capacity)), 1.0)
	if item.item_type == ItemData.ItemType.ORE_CANISTER:
		w += clampf(float(meta.get("total", 0.0)) / cap, 0.0, 1.0) * extra_w
	elif item.item_type == ItemData.ItemType.SLAG_CANISTER:
		w += clampf(float(meta.get("slag", 0.0)) / cap, 0.0, 1.0) * extra_w
	elif item.item_type == ItemData.ItemType.BACKPACK:
		var inner: Variant = meta.get("slots", [])
		if inner is Array:
			for s in (inner as Array):
				if s is Dictionary and s.get("item") != null:
					w += compute_item_weight(s["item"], int(s.get("count", 1)), s.get("meta", {}) as Dictionary)
	elif item.item_type == ItemData.ItemType.MELEE_PICKAXE:
		var lvl: int = maxi(0, int(meta.get("upgrade_lvl", 0)))
		var red: float = 0.20
		if db != null:
			var cfg: Dictionary = db.get_weapon("pickaxe_hatchet")
			red = float(cfg.get("weight_reduction_per_upgrade", red))
		w = maxf(0.4, w - float(lvl) * red)
	return maxf(0.05, w)

# Разбивка использует тот же расчёт, что и общий вес инвентаря.
static func get_weight_breakdown(item: ItemData, meta: Dictionary = {}) -> Dictionary:
	if item == null:
		return {}
	var empty_meta: Dictionary = meta.duplicate()
	var component: String = ""
	match item.item_type:
		ItemData.ItemType.ORE_CANISTER:
			empty_meta["total"] = 0.0
			component = "Руда"
		ItemData.ItemType.SLAG_CANISTER:
			empty_meta["slag"] = 0.0
			component = "Шлак"
		ItemData.ItemType.BACKPACK:
			empty_meta["slots"] = []
			component = "Содержимое"
		ItemData.ItemType.LASER_PISTOL, ItemData.ItemType.FLAMETHROWER:
			empty_meta["has_battery"] = false
			component = "Батарея"
	var total: float = compute_item_weight(item, 1, meta)
	var base: float = compute_item_weight(item, 1, empty_meta)
	return {"total": total, "base": base, "component": component, "extra": maxf(0.0, total - base)}


# Материалы, которые кирка-топорик может копать на данном уровне улучшения.
# Массивы в JSON приходят как float — приводим к int, иначе сравнение id ломается.
static func get_pickaxe_allowed_materials(upgrade_lvl: int) -> Array[int]:
	var out: Array[int] = []
	var lvl: int = clampi(upgrade_lvl, 0, 4)
	var db: Variant = _db()
	if db != null:
		var cfg: Dictionary = db.get_weapon("pickaxe_hatchet")
		var by_level: Variant = cfg.get("allowed_materials_by_level", {})
		if by_level is Dictionary:
			var raw: Variant = (by_level as Dictionary).get(str(lvl), null)
			if raw is Array:
				for raw_mat in (raw as Array):
					out.append(int(raw_mat))
	if not out.is_empty():
		return out
	# Фолбэк для headless/отсутствующего GameDB — та же прогрессия, что в weapons_tools.json.
	match lvl:
		0: out = [1, 5, 3, 7, 9]
		1: out = [1, 5, 3, 7, 9, 6, 10]
		2: out = [1, 5, 3, 7, 9, 6, 10, 2, 8, 11]
		3: out = [1, 5, 3, 7, 9, 6, 10, 2, 8, 11, 12]
		_: out = [1, 5, 3, 7, 9, 6, 10, 2, 8, 11, 12, 13, 14]
	return out


# Что открывает уровень улучшения — строка для тултипа и карточки Верстака.
static func get_pickaxe_tier_unlock_label(upgrade_lvl: int) -> String:
	match clampi(upgrade_lvl, 0, 4):
		0: return "Порода, шлак + руды Тира 1 (Корит, Вязник, Люмит)"
		1: return "+ Базальт и руды Тира 2 (Вальф)"
		2: return "+ Твёрдая порода и руды Тира 3 (Пирокласт, Аурит)"
		3: return "+ Руды Тира 4 (Криолит)"
		_: return "+ Руды Тира 5 (Некрит, Сингулит)"


# Статы кирки-топорика с учётом уровня улучшения (тултип и Верстак)
static func get_pickaxe_stats(item: ItemData, meta: Dictionary = {}) -> Dictionary:
	var lvl: int = maxi(0, int(meta.get("upgrade_lvl", 0)))
	var base_dmg: float = 8.0
	var dmg_step: float = 1.5
	var max_tier: int = 4
	var db: Variant = _db()
	if db != null:
		var cfg: Dictionary = db.get_weapon("pickaxe_hatchet")
		if not cfg.is_empty():
			base_dmg = float(cfg.get("damage", base_dmg))
			dmg_step = float(cfg.get("damage_per_upgrade", dmg_step))
			max_tier = int(cfg.get("max_upgrade_tier", max_tier))
	return {
		"level": lvl,
		"max_level": max_tier,
		"damage": base_dmg + float(lvl) * dmg_step,
		"weight": compute_item_weight(item, 1, meta),
	}


func get_total_weight() -> float:
	var player := get_parent() as PlayerController
	var total: float = player.survival.suit_module_mass() if player and player.survival else 0.0
	for c_id in ["backpack", "belt", "chest"]:
		for s in _get_array_for_container(c_id):
			if s.get("item") != null:
				total += compute_item_weight(s["item"], int(s.get("count", 1)), s.get("meta", {}) as Dictionary)
	for eq_id in ["ore_canister", "slag_canister", "o2_tank", "battery", "hand_right", "hand_left"]:
		var es: Dictionary = get_slot(eq_id, 0)
		if es.get("item") != null:
			total += compute_item_weight(es["item"], int(es.get("count", 1)), es.get("meta", {}) as Dictionary)
	# Сам надетый рюкзак считаем без повторного суммирования его содержимого (оно уже в backpack_slots)
	if backpack_equip_slot.get("item") != null:
		var bp_eff: float = get_efficiency_mult(backpack_equip_slot)
		var bp_wear_mult: float = 1.0 + (1.0 - bp_eff) * 2.0  # до x2.0 собственного веса
		total += (backpack_equip_slot["item"] as ItemData).weight * bp_wear_mult
	return total


func get_weight_ratio(limit_kg: float = MAX_COMFORTABLE_WEIGHT) -> float:
	var limit: float = limit_kg if limit_kg > 0.0 else MAX_COMFORTABLE_WEIGHT
	if limit <= 0.0:
		return 1.0
	return get_total_weight() / limit


# ─── Канистры, O2, Батарея ────────────────────────────────────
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
	amount *= get_efficiency_mult(ore_canister_slot)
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
	amount *= get_efficiency_mult(slag_canister_slot)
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
	damage_item_durability("o2_tank", 0, drained * 0.08)
	inventory_changed.emit()
	return amount - drained


func get_equipped_battery_loss_multiplier() -> float:
	return _battery_loss_multiplier(get_efficiency_mult(battery_slot))


static func _battery_loss_multiplier(efficiency: float) -> float:
	return 1.0 + (1.0 - efficiency) * 0.70


func drain_equipped_battery(amount: float) -> bool:
	if not battery_slot.item:
		return false
	var charge: float = float(battery_slot.meta.get("charge", 0.0))
	if charge <= 0.0:
		return false
	var real_drain: float = amount * get_equipped_battery_loss_multiplier()
	var drained: float = minf(real_drain, charge)
	battery_slot.meta["charge"] = maxf(charge - real_drain, 0.0)
	# В историю прогноза попадает только реально списанный заряд (с учётом износа).
	_record_battery_drain(drained)
	damage_item_durability("battery", 0, amount * 0.05)
	_sync_battery_tracking()
	inventory_changed.emit()
	return true


# Средний реально списанный заряд за последние 5 игровых секунд.
# При нулевом расходе возвращает 0 — HUD показывает «—» вместо деления на ноль.
func get_battery_drain_average_5s() -> float:
	_prune_battery_drain_history()
	var total: float = 0.0
	for value: float in _battery_drain_values:
		total += value
	return total / BATTERY_DRAIN_WINDOW_SEC


func reset_battery_drain_history() -> void:
	_battery_drain_times.clear()
	_battery_drain_values.clear()
	var item: ItemData = battery_slot.get("item") as ItemData
	_battery_seen_item = item
	_battery_seen_charge = _equipped_battery_charge() if item != null else -1.0


func _equipped_battery_charge() -> float:
	if battery_slot.get("item") == null:
		return 0.0
	return float((battery_slot.get("meta", {}) as Dictionary).get("charge", 0.0))


func _record_battery_drain(amount: float) -> void:
	if amount <= 0.0:
		return
	var last: int = _battery_drain_times.size() - 1
	if last >= 0 and absf(_battery_drain_times[last] - _inventory_time) < 0.0001:
		# Несколько списаний за один игровой кадр — одна точка окна.
		_battery_drain_values[last] += amount
		return
	_battery_drain_times.append(_inventory_time)
	_battery_drain_values.append(amount)


func _prune_battery_drain_history() -> void:
	var cutoff: float = _inventory_time - BATTERY_DRAIN_WINDOW_SEC
	var drop: int = 0
	while drop < _battery_drain_times.size() and _battery_drain_times[drop] < cutoff:
		drop += 1
	if drop > 0:
		_battery_drain_times = _battery_drain_times.slice(drop)
		_battery_drain_values = _battery_drain_values.slice(drop)


# Замена аккумулятора (другой предмет) и зарядка (рост заряда) обнуляют окно.
func _sync_battery_tracking() -> void:
	var item: ItemData = battery_slot.get("item") as ItemData
	if item != _battery_seen_item:
		reset_battery_drain_history()
		return
	if item == null:
		if not _battery_drain_times.is_empty():
			_battery_drain_times.clear()
			_battery_drain_values.clear()
		_battery_seen_charge = -1.0
		return
	var charge: float = _equipped_battery_charge()
	if charge > _battery_seen_charge + 0.0001:
		reset_battery_drain_history()
		return
	_battery_seen_charge = charge


func refill_equipped_o2_full() -> void:
	if not o2_tank_slot.item:
		return
	o2_tank_slot.meta["charge"] = float(o2_tank_slot.meta.get("max_charge", 100.0))
	inventory_changed.emit()


func refill_equipped_battery_full() -> void:
	if not battery_slot.item:
		return
	battery_slot.meta["charge"] = float(battery_slot.meta.get("max_charge", 100.0))
	reset_battery_drain_history()
	inventory_changed.emit()


func _init_reusable_meta(s: Dictionary) -> void:
	if not s.item:
		return
	var it_type: int = s.item.item_type
	if it_type == ItemDataGd.ItemType.O2_TANK or it_type == ItemDataGd.ItemType.BATTERY:
		if s.meta.is_empty():
			s.meta = {"charge": s.item.max_charge, "max_charge": s.item.max_charge}
	elif it_type == ItemDataGd.ItemType.LASER_PISTOL or it_type == ItemDataGd.ItemType.FLAMETHROWER:
		if s.meta.is_empty():
			s.meta = {"charge": s.item.max_charge, "max_charge": s.item.max_charge, "has_battery": true}
		elif not s.meta.has("has_battery"):
			s.meta["has_battery"] = float(s.meta.get("charge", 0.0)) > 0.001
	elif it_type == ItemDataGd.ItemType.ORE_CANISTER:
		if s.meta.is_empty():
			s.meta = {"capacity": s.item.max_capacity, "total": 0.0, "ores": {}}
	elif it_type == ItemDataGd.ItemType.SLAG_CANISTER:
		if s.meta.is_empty():
			s.meta = {"capacity": s.item.max_capacity, "slag": 0.0}
	elif it_type == ItemDataGd.ItemType.BACKPACK:
		if not s.meta.has("bonus_slots"):
			s.meta["bonus_slots"] = 0
		if not s.meta.has("slots"):
			s.meta["slots"] = []

	if has_durability_type(it_type):
		if not s.meta.has("max_durability"):
			s.meta["max_durability"] = DEFAULT_MAX_DURABILITY
		if not s.meta.has("durability"):
			s.meta["durability"] = float(s.meta["max_durability"])


# ─── Фильтры контейнеров и обмен слотами ──────────────────────
func can_accept_in_container(container_id: String, item, slot_meta: Dictionary = {}) -> bool:
	if item == null:
		return true
	if container_id == "backpack" and frame_locked():
		return false
	match container_id:
		"ore_canister": return item.item_type == ItemDataGd.ItemType.ORE_CANISTER
		"slag_canister": return item.item_type == ItemDataGd.ItemType.SLAG_CANISTER
		"o2_tank": return item.item_type == ItemDataGd.ItemType.O2_TANK
		"battery": return item.item_type == ItemDataGd.ItemType.BATTERY
		"backpack_equip": return item.item_type == ItemDataGd.ItemType.BACKPACK and (item.id != "backpack_exoframe" or frame_allowed)
		"hand_right", "hand_left": return is_hand_weapon_type(item.item_type)
		"hotbar": return item.item_type != ItemDataGd.ItemType.BACKPACK
		"backpack", "belt", "chest":
			if item.item_type == ItemDataGd.ItemType.BACKPACK:
				return not is_backpack_non_empty({"item": item, "meta": slot_meta})
			return true
	return true


func swap_slots(from_container: String, from_idx: int, to_container: String, to_idx: int, oxygen_service_complete: bool = false) -> bool:
	# 1. Хотбар <-> Хотбар
	if from_container == "hotbar" and to_container == "hotbar":
		if from_idx < 0 or from_idx >= HOTBAR_SIZE or to_idx < 0 or to_idx >= HOTBAR_SIZE:
			return false
		var tmp_l: Dictionary = hotbar_links[from_idx]
		hotbar_links[from_idx] = hotbar_links[to_idx]
		hotbar_links[to_idx] = tmp_l
		inventory_changed.emit()
		return true

	# 2. Назначение на хотбар из любого линкуемого контейнера
	if to_container == "hotbar":
		return set_hotbar_link_ref(to_idx, from_container, from_idx)

	# 3. Снятие с хотбара
	if from_container == "hotbar":
		if to_container == "o2_tank":
			var linked: Dictionary = get_hotbar_target(from_idx)
			var linked_container: String = str(linked.get("container", ""))
			if linked_container.is_empty():
				return false
			return swap_slots(linked_container, int(linked["index"]), to_container, to_idx, oxygen_service_complete)
		clear_hotbar_link(from_idx)
		return true

	var f_idx: int = 0 if from_container in SINGLE_EQUIP_CONTAINERS else from_idx
	var t_idx: int = 0 if to_container in SINGLE_EQUIP_CONTAINERS else to_idx
	if from_container == to_container and f_idx == t_idx:
		return false

	# Если затрагивается слот надетого рюкзака — синхронизируем его содержимое
	if from_container == "backpack_equip" or to_container == "backpack_equip":
		sync_backpack_meta()
		# Нельзя положить непустой надетый рюкзак в другой контейнер (рюкзак/пояс/грудь)
		if from_container == "backpack_equip" and is_equipped_backpack_non_empty():
			return false
		if to_container == "backpack_equip" and is_equipped_backpack_non_empty():
			return false

	var src: Dictionary = get_slot(from_container, f_idx)
	var dst: Dictionary = get_slot(to_container, t_idx)
	var s_item: ItemData = src.get("item") as ItemData
	var d_item: ItemData = dst.get("item") as ItemData
	var s_meta: Dictionary = src.get("meta", {}) as Dictionary
	var d_meta: Dictionary = dst.get("meta", {}) as Dictionary

	if not can_accept_in_container(to_container, s_item, s_meta):
		return false
	if not can_accept_in_container(from_container, d_item, d_meta):
		return false

	if not oxygen_service_complete and oxygen_slot_action.is_valid() and (from_container == "o2_tank" or to_container == "o2_tank"):
		return bool(oxygen_slot_action.call(from_container, f_idx, to_container, t_idx))

	# Стакание одинаковых предметов без meta
	if s_item != null and d_item != null and s_item.id == d_item.id \
			and d_item.max_stack > 1 and s_meta.is_empty() and d_meta.is_empty():
		var space: int = d_item.max_stack - int(dst.get("count", 0))
		var move: int = mini(int(src.get("count", 0)), space)
		if move > 0:
			src["count"] = int(src["count"]) - move
			dst["count"] = int(dst["count"]) + move
			if int(src["count"]) <= 0:
				set_slot_direct(from_container, f_idx, _empty_slot())
				_relink_or_clear_empty_ref(from_container, f_idx, s_item.id)
			inventory_changed.emit()
			return true

	# Прямой обмен
	var src_copy: Dictionary = {"item": s_item, "count": int(src.get("count", 0)), "meta": s_meta.duplicate(true)}
	var dst_copy: Dictionary = {"item": d_item, "count": int(dst.get("count", 0)), "meta": d_meta.duplicate(true)}
	set_slot_direct(to_container, t_idx, src_copy)
	set_slot_direct(from_container, f_idx, dst_copy)

	# Переносим ссылки хотбара вслед за предметами
	for i in range(HOTBAR_SIZE):
		var lnk: Dictionary = hotbar_links[i]
		var lc: String = str(lnk.get("container", ""))
		var li: int = int(lnk.get("index", -1))
		if lc == from_container and li == f_idx:
			if to_container in LINKABLE_CONTAINERS and s_item != null and s_item.item_type != ItemDataGd.ItemType.BACKPACK:
				hotbar_links[i] = {"container": to_container, "index": t_idx}
			else:
				hotbar_links[i] = _empty_link()
		elif lc == to_container and li == t_idx:
			if from_container in LINKABLE_CONTAINERS and d_item != null and d_item.item_type != ItemDataGd.ItemType.BACKPACK:
				hotbar_links[i] = {"container": from_container, "index": f_idx}
			else:
				hotbar_links[i] = _empty_link()

	inventory_changed.emit()
	canisters_changed.emit(get_ore_fill(), get_slag_fill())
	return true


func quick_swap_equipment_from(container_id: String, idx: int) -> bool:
	var slot: Dictionary = get_slot(container_id, idx)
	var it: ItemData = slot.get("item") as ItemData
	if it == null:
		return false
	var target_id: String = ""
	match it.item_type:
		ItemDataGd.ItemType.O2_TANK: target_id = "o2_tank"
		ItemDataGd.ItemType.BATTERY: target_id = "battery"
		ItemDataGd.ItemType.ORE_CANISTER: target_id = "ore_canister"
		ItemDataGd.ItemType.SLAG_CANISTER: target_id = "slag_canister"
		ItemDataGd.ItemType.BACKPACK: target_id = "backpack_equip"
		ItemDataGd.ItemType.TOOL_DRILL, ItemDataGd.ItemType.LASER_PISTOL, ItemDataGd.ItemType.FLAMETHROWER, \
		ItemDataGd.ItemType.MELEE_PICKAXE:
			target_id = "hand_right" if hand_right_slot.get("item") == null else "hand_left"
		_:
			return false
	return swap_slots(container_id, idx, target_id, 0)


func quick_swap_equipment(bp_idx: int) -> bool:
	return quick_swap_equipment_from("backpack", bp_idx)


func _is_equip_type_item(it_type: int) -> bool:
	return it_type == ItemDataGd.ItemType.ORE_CANISTER \
		or it_type == ItemDataGd.ItemType.SLAG_CANISTER \
		or it_type == ItemDataGd.ItemType.O2_TANK \
		or it_type == ItemDataGd.ItemType.BATTERY \
		or it_type == ItemDataGd.ItemType.BACKPACK


# ─── Кирка-топорик: поиск и апгрейд уровня ────────────────────

func find_container_upgrade_target(item_id: String) -> Dictionary:
	var maxed: Dictionary = {}
	for c_id: String in ["o2_tank", "ore_canister", "slag_canister", "hand_right", "hand_left", "belt", "chest", "backpack"]:
		var slots_to_check: Array = [get_slot(c_id, 0)] if c_id in SINGLE_EQUIP_CONTAINERS else _get_array_for_container(c_id)
		for i in slots_to_check.size():
			var sd: Dictionary = slots_to_check[i]
			var item := sd.get("item") as ItemData
			var level: int = int((sd.get("meta", {}) as Dictionary).get("upgrade_lvl", 0))
			if item != null and item.id == item_id:
				var target := {"container": c_id, "index": i, "level": level}
				if level < CONTAINER_MAX_UPGRADES:
					return target
				maxed = target
	return maxed


func upgrade_container_in_slot(container_id: String, idx: int, expected_id: String) -> bool:
	var sd: Dictionary = get_slot(container_id, idx)
	var item := sd.get("item") as ItemData
	if item == null or item.id != expected_id or item.item_type not in [ItemData.ItemType.O2_TANK, ItemData.ItemType.ORE_CANISTER, ItemData.ItemType.SLAG_CANISTER]:
		return false
	var meta: Dictionary = (sd.get("meta", {}) as Dictionary).duplicate(true)
	var level: int = int(meta.get("upgrade_lvl", 0))
	if level >= CONTAINER_MAX_UPGRADES:
		return false
	meta["upgrade_lvl"] = level + 1
	sd["meta"] = meta
	inventory_changed.emit()
	return true

func find_upgradable_pickaxe() -> Dictionary:
	var max_tier: int = 4
	var db: Variant = _db()
	if db != null:
		max_tier = int(db.get_weapon("pickaxe_hatchet").get("max_upgrade_tier", 4))
	for c_id in ["hand_right", "hand_left", "belt", "chest", "backpack"]:
		if c_id in SINGLE_EQUIP_CONTAINERS:
			var s: Dictionary = get_slot(c_id, 0)
			var it: ItemData = s.get("item") as ItemData
			if it != null and it.item_type == ItemDataGd.ItemType.MELEE_PICKAXE:
				var lvl: int = int((s.get("meta", {}) as Dictionary).get("upgrade_lvl", 0))
				if lvl < max_tier:
					return {"container": c_id, "index": 0, "level": lvl, "max_level": max_tier}
		else:
			var arr: Array[Dictionary] = _get_array_for_container(c_id)
			for i in range(arr.size()):
				var s: Dictionary = arr[i]
				var it: ItemData = s.get("item") as ItemData
				if it != null and it.item_type == ItemDataGd.ItemType.MELEE_PICKAXE:
					var lvl: int = int((s.get("meta", {}) as Dictionary).get("upgrade_lvl", 0))
					if lvl < max_tier:
						return {"container": c_id, "index": i, "level": lvl, "max_level": max_tier}
	return {}


func upgrade_pickaxe_in_slot(container_id: String, idx: int) -> bool:
	var s: Dictionary = get_slot(container_id, idx)
	var it: ItemData = s.get("item") as ItemData
	if it == null or it.item_type != ItemDataGd.ItemType.MELEE_PICKAXE:
		return false
	var max_tier: int = 4
	var db: Variant = _db()
	if db != null:
		max_tier = int(db.get_weapon("pickaxe_hatchet").get("max_upgrade_tier", 4))
	var meta: Dictionary = (s.get("meta", {}) as Dictionary).duplicate(true)
	var lvl: int = int(meta.get("upgrade_lvl", 0))
	if lvl >= max_tier:
		return false
	meta["upgrade_lvl"] = lvl + 1
	s["meta"] = meta
	if container_id == "backpack":
		sync_backpack_meta()
	inventory_changed.emit()
	return true


# ─── Оружие и батареи (работает для рук, пояса, груди и рюкзака) ───
static func has_weapon_battery(slot: Dictionary) -> bool:
	var meta: Dictionary = slot.get("meta", {}) as Dictionary
	if meta.has("has_battery"):
		return bool(meta["has_battery"])
	return float(meta.get("charge", 0.0)) > 0.001


func is_charge_weapon_slot(container_id: String, idx: int) -> bool:
	var it: ItemData = get_slot(container_id, idx).get("item") as ItemData
	if it == null:
		return false
	return it.item_type == ItemDataGd.ItemType.LASER_PISTOL \
		or it.item_type == ItemDataGd.ItemType.FLAMETHROWER


func is_charge_weapon(bp_idx: int) -> bool:
	return is_charge_weapon_slot("backpack", bp_idx)


func drain_pistol_shot_ref(container_id: String, idx: int, percent: float = 1.0) -> bool:
	var s: Dictionary = get_slot(container_id, idx)
	var it: ItemData = s.get("item") as ItemData
	if it == null or it.item_type != ItemDataGd.ItemType.LASER_PISTOL:
		return false
	if not has_weapon_battery(s):
		return false
	var m: Dictionary = s.meta
	var max_ch: float = float(m.get("max_charge", 100.0))
	var battery_meta: Dictionary = m.get("battery_durability", {})
	var battery_max: float = maxf(float(battery_meta.get("max_durability", DEFAULT_MAX_DURABILITY)), 1.0)
	var battery_dur: float = float(battery_meta.get("durability", battery_max))
	var efficiency: float = _efficiency_at_durability(clampf(battery_dur / battery_max, 0.0, 1.0))
	var base_cost: float = max_ch * percent * 0.01
	var cost: float = base_cost * _battery_loss_multiplier(efficiency)
	var charge: float = float(m.get("charge", 0.0))
	if charge < cost - 0.0001:
		return false
	m["charge"] = maxf(charge - cost, 0.0)
	m["has_battery"] = true
	battery_dur -= base_cost * 0.05
	if battery_dur <= 0.0:
		m["charge"] = 0.0
		m["has_battery"] = false
		m.erase("battery_durability")
	else:
		m["battery_durability"] = {"durability": battery_dur, "max_durability": battery_max}
	inventory_changed.emit()
	return true


func drain_pistol_shot(bp_idx: int, percent: float = 1.0) -> bool:
	return drain_pistol_shot_ref("backpack", bp_idx, percent)


func reload_pistol_ref(container_id: String, idx: int) -> bool:
	var wep_slot: Dictionary = get_slot(container_id, idx)
	var it: ItemData = wep_slot.get("item") as ItemData
	if it == null or it.item_type != ItemDataGd.ItemType.LASER_PISTOL:
		return false
	var pm: Dictionary = wep_slot.meta
	var had_battery: bool = has_weapon_battery(wep_slot)
	var cur: float = float(pm.get("charge", 0.0)) if had_battery else 0.0
	var best_c: String = ""
	var best_i: int = -1
	var best_ch: float = cur + 1.0 if had_battery else 0.001

	for c_id in ["belt", "chest", "backpack"]:
		var arr: Array[Dictionary] = _get_array_for_container(c_id)
		for i in range(arr.size()):
			var s: Dictionary = arr[i]
			if s.item == null or s.item.item_type != ItemDataGd.ItemType.BATTERY:
				continue
			var ch: float = float(s.meta.get("charge", 0.0))
			if ch > best_ch:
				best_ch = ch
				best_c = c_id
				best_i = i

	if best_i == -1:
		return false

	return swap_battery_with_weapon_ref(best_c, best_i, container_id, idx)


func reload_pistol(bp_idx: int) -> bool:
	return reload_pistol_ref("backpack", bp_idx)


func swap_battery_with_weapon_ref(bat_c: String, bat_i: int, wep_c: String, wep_i: int) -> bool:
	if bat_c == wep_c and bat_i == wep_i:
		return false
	var bat_slot: Dictionary = get_slot(bat_c, bat_i)
	var wep_slot: Dictionary = get_slot(wep_c, wep_i)
	var bat_item: ItemData = bat_slot.get("item") as ItemData
	var wep_item: ItemData = wep_slot.get("item") as ItemData

	if bat_item == null or bat_item.item_type != ItemDataGd.ItemType.BATTERY:
		return false
	if wep_item == null or (wep_item.item_type != ItemDataGd.ItemType.LASER_PISTOL \
			and wep_item.item_type != ItemDataGd.ItemType.FLAMETHROWER):
		return false

	var had_battery: bool = has_weapon_battery(wep_slot)
	var b_meta: Dictionary = (bat_slot.get("meta", {}) as Dictionary).duplicate(true)
	var w_meta: Dictionary = (wep_slot.get("meta", {}) as Dictionary).duplicate(true)
	var old_durability: Dictionary = w_meta.get("battery_durability", {})

	var bat_charge: float = float(b_meta.get("charge", bat_item.max_charge))
	var wep_charge: float = float(w_meta.get("charge", 0.0)) if had_battery else 0.0
	var wep_max: float = float(w_meta.get("max_charge", wep_item.max_charge))
	if wep_max <= 0.0:
		wep_max = wep_item.max_charge

	w_meta["charge"] = clampf(bat_charge, 0.0, wep_max)
	w_meta["max_charge"] = wep_max
	w_meta["has_battery"] = true
	var battery_max: float = float(b_meta.get("max_durability", DEFAULT_MAX_DURABILITY))
	w_meta["battery_durability"] = {
		"max_durability": battery_max,
		"durability": float(b_meta.get("durability", battery_max)),
	}
	wep_slot["meta"] = w_meta

	if had_battery:
		b_meta["charge"] = wep_charge
		b_meta["max_charge"] = float(b_meta.get("max_charge", bat_item.max_charge))
		b_meta["max_durability"] = float(old_durability.get("max_durability", DEFAULT_MAX_DURABILITY))
		b_meta["durability"] = float(old_durability.get("durability", b_meta["max_durability"]))
		bat_slot["meta"] = b_meta
	else:
		var old_id: String = bat_item.id
		set_slot_direct(bat_c, bat_i, _empty_slot())
		_relink_or_clear_empty_ref(bat_c, bat_i, old_id)

	inventory_changed.emit()
	return true


func swap_battery_with_weapon(battery_bp_idx: int, weapon_bp_idx: int) -> bool:
	return swap_battery_with_weapon_ref("backpack", battery_bp_idx, "backpack", weapon_bp_idx)


func unload_weapon_ref(container_id: String, idx: int) -> Dictionary:
	if not is_charge_weapon_slot(container_id, idx):
		return {"ok": false, "msg": "Из этого предмета нельзя снять батарею"}
	var slot: Dictionary = get_slot(container_id, idx)
	if not has_weapon_battery(slot):
		return {"ok": false, "msg": "В оружии нет батареи"}
	var meta: Dictionary = slot.get("meta", {})
	var charge: float = float(meta.get("charge", 0.0))
	var max_ch: float = float(meta.get("max_charge", 100.0))

	var db: Variant = _db()
	var bat_item: ItemData = db.make_item_data("battery") if db != null else null
	if bat_item == null:
		return {"ok": false, "msg": "Ошибка базы данных (battery)"}

	var battery_meta: Dictionary = (meta.get("battery_durability", {}) as Dictionary).duplicate()
	battery_meta["charge"] = charge
	battery_meta["max_charge"] = max_ch
	var rem: int = add_item(bat_item, 1, battery_meta)
	if rem > 0:
		return {"ok": false, "msg": "Нет свободного места под батарею"}

	meta["charge"] = 0.0
	meta["max_charge"] = max_ch
	meta["has_battery"] = false
	meta.erase("battery_durability")
	slot["meta"] = meta
	inventory_changed.emit()
	return {"ok": true, "msg": "Батарея снята с оружия (заряд %d%%)" % int(round(charge))}


func unload_weapon(bp_idx: int) -> Dictionary:
	return unload_weapon_ref("backpack", bp_idx)


# ─── Выброс на пол и снятие экипировки ────────────────────────
func extract_slot_for_drop(container_id: String, idx: int) -> Dictionary:
	if container_id == "backpack_equip":
		sync_backpack_meta()

	var slot: Dictionary = get_slot(container_id, idx)
	var item: ItemData = slot.get("item") as ItemData
	if item == null or not item.can_drop:
		return {}

	var extracted: Dictionary = {
		"item": item,
		"count": int(slot.get("count", 1)),
		"meta": (slot.get("meta", {}) as Dictionary).duplicate(true),
	}

	var norm_idx: int = 0 if container_id in SINGLE_EQUIP_CONTAINERS else idx
	set_slot_direct(container_id, norm_idx, _empty_slot())
	_relink_or_clear_empty_ref(container_id, norm_idx, item.id)

	inventory_changed.emit()
	canisters_changed.emit(get_ore_fill(), get_slag_fill())
	return extracted


func unequip_to_backpack(container_id: String) -> bool:
	var slot: Dictionary = get_slot(container_id, 0)
	var item: ItemData = slot.get("item") as ItemData
	if item == null:
		return false
	if container_id == "backpack_equip" and is_equipped_backpack_non_empty():
		return false
	for c_id in ["backpack", "belt", "chest"]:
		if container_id == "backpack_equip" and c_id == "backpack":
			continue
		if not can_accept_in_container(c_id, item, slot.get("meta", {})):
			continue
		var arr: Array[Dictionary] = _get_array_for_container(c_id)
		for i in range(arr.size()):
			if arr[i]["item"] == null:
				return swap_slots(container_id, 0, c_id, i)
	return false


# ─── Быстрый перенос <-> внешний контейнер (Shift+ЛКМ) ────────
func move_slot_to_loot(owner: Node, container_id: String, idx: int, requested_count: int = -1, target_slot: int = -1) -> bool:
	if owner == null or not is_instance_valid(owner) or not owner.has_method("get_loot_slot_count"):
		return false
	var slot: Dictionary = get_slot(container_id, idx)
	var item: ItemData = slot.get("item") as ItemData
	if item == null or not item.can_drop:
		return false
	if container_id == "backpack_equip":
		sync_backpack_meta()
	var source_count := int(slot.get("count", 0))
	var count := source_count if requested_count == -1 else requested_count
	var meta: Dictionary = slot.get("meta", {})
	if count <= 0 or count > source_count:
		return false
	if requested_count != -1 and _loot_deposit_capacity(owner, item, meta) < count:
		return false
	var src: Dictionary = {
		"item": item,
		"count": count,
		"meta": meta.duplicate(true),
	}
	if not _deposit_into_loot(owner, src, target_slot):
		return false
	var old_id: String = item.id
	var norm_idx: int = 0 if container_id in SINGLE_EQUIP_CONTAINERS else idx
	var remaining := source_count - count + int(src.get("count", 0))
	if remaining <= 0:
		set_slot_direct(container_id, norm_idx, _empty_slot())
		_relink_or_clear_empty_ref(container_id, norm_idx, old_id)
	else:
		slot["count"] = remaining
	inventory_changed.emit()
	return true


func _loot_deposit_capacity(owner: Node, item: ItemData, meta: Dictionary) -> int:
	var capacity := 0
	for i in range(owner.get_loot_slot_count()):
		var target: Dictionary = owner.get_loot_slot(i)
		var target_item := target.get("item") as ItemData
		if target_item == null:
			if not owner.has_method("can_accept_loot_slot") or owner.call("can_accept_loot_slot", i, item):
				capacity += item.max_stack
		elif item.max_stack > 1 and target_item.id == item.id and meta.is_empty() \
				and (target.get("meta", {}) as Dictionary).is_empty():
			capacity += maxi(0, target_item.max_stack - int(target.get("count", 0)))
	return capacity


func move_backpack_slot_to_loot(owner: Node, bp_idx: int) -> bool:
	return move_slot_to_loot(owner, "backpack", bp_idx)


func _deposit_into_loot(owner: Node, src: Dictionary, target_slot: int = -1) -> bool:
	var item: ItemData = src.get("item") as ItemData
	if item == null:
		return false
	var count: int = int(src.get("count", 0))
	var meta: Dictionary = src.get("meta", {}) as Dictionary
	var moved_any: bool = false

	if item.max_stack > 1 and meta.is_empty():
		for i in range(owner.get_loot_slot_count()):
			if target_slot >= 0 and i != target_slot:
				continue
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
		var idx: int = _find_loot_accept_empty(owner, item, target_slot)
		if idx == -1:
			break
		var put_n: int = mini(item.max_stack, count)
		owner.set_loot_slot(idx, {"item": item, "count": put_n, "meta": meta.duplicate(true)})
		count -= put_n
		moved_any = true

	src["count"] = count
	return moved_any


func _find_loot_accept_empty(owner: Node, item: ItemData, target_slot: int = -1) -> int:
	for i in range(owner.get_loot_slot_count()):
		if target_slot >= 0 and i != target_slot:
			continue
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
	if sd.get("meta", {}).has("suit_loss_token"):
		return false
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


# ─── Стартовый набор (строго из GameDB res://data/items.json) ─
func reset_to_starter() -> void:
	flashlight_modules.clear()
	flashlight_owned.clear()
	flashlight_changed.emit()
	chest_slots.resize(CHEST_SIZE)
	for i in range(CHEST_SIZE):
		chest_slots[i] = _empty_slot()
	belt_slots.resize(BELT_SIZE)
	for i in range(BELT_SIZE):
		belt_slots[i] = _empty_slot()
	hotbar_links.resize(HOTBAR_SIZE)
	for i in range(HOTBAR_SIZE):
		hotbar_links[i] = _empty_link()
	selected_index = 0

	ore_canister_slot = _empty_slot()
	slag_canister_slot = _empty_slot()
	o2_tank_slot = _empty_slot()
	battery_slot = _empty_slot()
	backpack_equip_slot = _empty_slot()
	hand_right_slot = _empty_slot()
	hand_left_slot = _empty_slot()
	reset_battery_drain_history()
	backpack_slots.clear()

	var db: Variant = _db()
	if db == null:
		push_error("InventoryComponent: GameDB не найден, стартовый набор не загружен.")
		inventory_changed.emit()
		canisters_changed.emit(get_ore_fill(), get_slag_fill())
		return

	# 1. Экипировка костюма (включая рюкзак и слоты рук)
	var eq: Dictionary = db.items_db.get("starter_equipment", {})
	for eq_key in SINGLE_EQUIP_CONTAINERS:
		if not eq.has(eq_key) or not (eq[eq_key] is Dictionary):
			continue
		var ed: Dictionary = eq[eq_key]
		var it: ItemData = db.make_item_data(str(ed.get("id", eq_key)))
		if it == null:
			continue
		var meta: Dictionary = (ed.get("meta", {}) as Dictionary).duplicate(true)
		var slot_dict: Dictionary = {"item": it, "count": 1, "meta": meta}
		_init_reusable_meta(slot_dict)
		set_slot_direct(eq_key, 0, slot_dict)
		if ed.has("hotbar"):
			var hb: int = int(ed["hotbar"])
			if hb >= 0 and hb < HOTBAR_SIZE:
				hotbar_links[hb] = {"container": eq_key, "index": 0}

	# 2. Нагрудные карманы, пояс и рюкзак
	_fill_starter_array(db, "chest", db.items_db.get("starter_chest", []))
	_fill_starter_array(db, "belt", db.items_db.get("starter_belt", []))
	var starter_bp: Variant = db.items_db.get("starter_backpack", [])
	_fill_starter_array(db, "backpack", starter_bp)
	if starter_bp is Array and (starter_bp as Array).size() > 0 and get_backpack_capacity() <= 0:
		push_error("InventoryComponent: starter_backpack задан, но стартовый рюкзак не экипирован — "
			+ "проверь starter_equipment.backpack_equip и предмет типа BACKPACK в res://data/items.json")

	sync_backpack_meta()
	inventory_changed.emit()
	canisters_changed.emit(get_ore_fill(), get_slag_fill())


func _fill_starter_array(db: Variant, container_id: String, raw_list: Variant) -> void:
	if not (raw_list is Array):
		return
	var arr: Array[Dictionary] = _get_array_for_container(container_id)
	for raw in (raw_list as Array):
		if not (raw is Dictionary):
			continue
		var s_idx: int = int(raw.get("slot", -1))
		if s_idx < 0 or s_idx >= arr.size():
			continue
		var it: ItemData = db.make_item_data(str(raw.get("id", "")))
		if it == null:
			continue
		var meta: Dictionary = (raw.get("meta", {}) as Dictionary).duplicate(true)
		var sd: Dictionary = {"item": it, "count": maxi(1, int(raw.get("count", 1))), "meta": meta}
		_init_reusable_meta(sd)
		arr[s_idx] = sd
		if raw.has("hotbar"):
			var hb: int = int(raw["hotbar"])
			if hb >= 0 and hb < HOTBAR_SIZE:
				hotbar_links[hb] = {"container": container_id, "index": s_idx}
