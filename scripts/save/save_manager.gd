class_name SaveManager extends Node
# Управление сохранениями: сиды 5 уровней, дельты мира, инвентарь, сундук и станки базы.

static func make_world_id() -> String:
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	var a: int = rng.randi()
	var b: int = rng.randi()
	var c: int = rng.randi()
	var d: int = rng.randi()
	# UUID-shaped random identifier; not used as an authentication secret.
	return "%08x-%04x-4%03x-%04x-%012x" % [a, b & 0xffff, c & 0xfff, (d & 0x3fff) | 0x8000, rng.randi() & 0xffffffffffff]


static func is_valid_world_id(value: String) -> bool:
	if value.length() != 36:
		return false
	for index in range(value.length()):
		if index in [8, 13, 18, 23]:
			if value.substr(index, 1) != "-":
				return false
		elif value.substr(index, 1).to_lower() not in "0123456789abcdef":
			return false
	return true


const SAVE_DIR: String = "user://saves"
const SAVE_VERSION: int = 1
const PROFILE_FIELDS = ["player_inventory", "player_stats", "player_survival"]
const MAX_MINE_LEVEL: int = 5

var current_slot: String = "slot_1"
var data: Dictionary = {} # WorldSave
var player_profile: Dictionary = {}
var guest_profiles: Dictionary = {}
# CLIENT keeps session state in memory and must never overwrite local save files.
var write_enabled: bool = true


func get_slot_path(slot: String) -> String:
	return "%s/%s.json" % [SAVE_DIR, slot]


func has_save(slot: String) -> bool:
	var path := get_slot_path(slot)
	return FileAccess.file_exists(path) or FileAccess.file_exists(path + ".bak")


func create_new_game(slot: String, base_seed: int = 0) -> Dictionary:
	current_slot = slot
	_last_delta.clear()
	var rng := RandomNumberGenerator.new()
	player_profile = _new_player_profile()
	guest_profiles = {}
	if base_seed == 0:
		rng.randomize()
		base_seed = rng.randi()

	data = {
		"slot": slot,
		"world_id": make_world_id(),
		"created_at": Time.get_datetime_string_from_system(),
		"master_seed": base_seed,
		"generator_version": WorldManager.GENERATOR_VERSION,
		"current_level": 0,
		"selected_level": 1,
		"max_unlocked_level": 1,
		"level_seeds": {},
		"world_deltas": {},
		"level_flares": {},
		"level_entities": {},
		"progression": {},
		"doppelganger": {},
		"base_corpses": [],
		"base_stations": {},
		"current_location": "base",
		"surface_corpses": [],
		"surface_explored": {},
		"surface_beacons": [],
	}

	for lvl in range(1, MAX_MINE_LEVEL + 1):
		data["level_seeds"][str(lvl)] = _derive_level_seed(base_seed, lvl)

	EntityState.migrate(data)
	save_game()
	return data

func add_doppelganger(level_num: int, death_pos: Vector3, slots: Array[Dictionary], entity_death: Dictionary = {}) -> String:
	var uid: String = make_corpse_uid()
	var list: Array = data.get("doppelgangers", [])
	list.append({
		"uid": uid,
		"spawn_key": uid,
		"level": level_num,
		"x": snappedf(death_pos.x, 0.05),
		"y": snappedf(death_pos.y, 0.05),
		"z": snappedf(death_pos.z, 0.05),
		"slots": serialize_slot_array(slots),
		"entity_death": entity_death,
	})
	data["doppelgangers"] = list
	return uid

func _new_player_profile() -> Dictionary:
	return {"uuid": Net.local_uuid, "name": Net.local_name}


func _read_slot_file(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {}
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	file.close()
	return parsed if parsed is Dictionary else {}


func _read_slot(slot: String) -> Dictionary:
	var path := get_slot_path(slot)
	var saved := _read_slot_file(path)
	if saved.is_empty():
		saved = _read_slot_file(path + ".bak")
	if saved.has("save_version"):
		if saved["save_version"] != SAVE_VERSION or not (saved.get("world_save") is Dictionary) \
				or not (saved.get("player_profile") is Dictionary):
			return {}
		return saved
	if not saved.has("master_seed"):
		return {}
	var profile := _new_player_profile()
	for field: String in PROFILE_FIELDS:
		if saved.get(field) is Dictionary:
			profile[field] = saved[field]
		saved.erase(field)
	return {"world_save": saved, "player_profile": profile}


func get_slot_world(slot: String) -> Dictionary:
	return _read_slot(slot).get("world_save", {})


func load_game(slot: String) -> bool:
	var saved := _read_slot(slot)
	if saved.is_empty():
		return false
	current_slot = slot
	_last_delta.clear()
	data = saved["world_save"]
	player_profile = saved["player_profile"]
	guest_profiles = saved.get("guest_profiles", {}) if saved.get("guest_profiles") is Dictionary else {}
	if not data.has("level_seeds"):
		data["level_seeds"] = {}
	if not data.has("world_deltas"):
		data["world_deltas"] = {}
	if not data.has("level_flares"):
		data["level_flares"] = {}
	if not data.has("level_entities"):
		data["level_entities"] = {}
	if not data.has("base_stations"):
		data["base_stations"] = {}
	if not data.has("progression"):
		data["progression"] = {}
	if not data.has("doppelganger"):
		data["doppelganger"] = {}
	EntityState.migrate(data)
	_migrate_legacy_doppelganger()
	if not data.has("base_corpses"):
		data["base_corpses"] = []
	if not data.has("current_location"):
		data["current_location"] = "mine" if int(data.get("current_level", 0)) > 0 else "base"
	if not data.has("surface_corpses"):
		data["surface_corpses"] = []
	if not data.has("surface_explored"):
		data["surface_explored"] = {}
	if not data.has("surface_beacons"):
		data["surface_beacons"] = []
	if not (data.get("surface_explored", {}) is Dictionary):
		data["surface_explored"] = {}
	# Stable identity isolates durable multiplayer transaction history from reused save-slot names.
	if not is_valid_world_id(str(data.get("world_id", ""))):
		data["world_id"] = make_world_id()
		save_game() # one-time migration for pre-identity saves
	return true


func get_level_seed(level_num: int) -> int:
	if level_num <= 0:
		return int(data.get("master_seed", 12345))
	var clamped: int = clampi(level_num, 1, MAX_MINE_LEVEL)
	var key: String = str(clamped)
	var seeds: Dictionary = data.get("level_seeds", {})
	if seeds.has(key):
		return int(seeds[key])
	var derived: int = _derive_level_seed(int(data.get("master_seed", 12345)), clamped)
	seeds[key] = derived
	data["level_seeds"] = seeds
	save_game()
	return derived


func get_surface_seed() -> int:
	return _derive_level_seed(int(data.get("master_seed", 12345)), 99)


# ── Дельты копания мира ──────────────────────────────────────

const DELTA_MIN_DISTANCE: float = 0.45   # м: дальше — новая запись
const DELTA_MIN_INTERVAL: float = 0.4    # с: не чаще одной записи при медленном движении
const DELTA_MOVE_EPSILON: float = 0.05   # м: меньше — считаем, что игрок стоит на месте

var _last_delta: Dictionary = {}         # level, pos, sign, mat, time последней записи


func record_dig_event(level_num: int, world_pos: Vector3, radius: float, strength: float, mat_id: int = -1, op_seed: int = -1) -> void:
	if level_num <= 0 or is_zero_approx(strength):
		return
	var lkey: String = str(clampi(level_num, 1, MAX_MINE_LEVEL))
	var deltas: Dictionary = data.get("world_deltas", {})
	var list: Array = deltas.get(lkey, [])
	var now: float = float(Time.get_ticks_msec()) / 1000.0
	var sign_val: float = signf(strength)

	var same_target: bool = op_seed < 0 and not list.is_empty() \
		and int(_last_delta.get("op_seed", -1)) < 0 \
		and str(_last_delta.get("level", "")) == lkey \
		and is_equal_approx(float(_last_delta.get("sign", 0.0)), sign_val) \
		and int(_last_delta.get("mat", -2)) == mat_id

	if same_target:
		var last_pos: Vector3 = _last_delta.get("pos", Vector3.ZERO)
		var moved: float = Vector2(world_pos.x - last_pos.x, world_pos.z - last_pos.z).length()
		var elapsed: float = now - float(_last_delta.get("time", 0.0))
		if moved < DELTA_MIN_DISTANCE and (moved < DELTA_MOVE_EPSILON or elapsed < DELTA_MIN_INTERVAL):
			var e: Dictionary = list[list.size() - 1]
			e["s"] = float(e.get("s", 0.0)) + strength
			e["r"] = maxf(float(e.get("r", radius)), radius)
			_last_delta["time"] = now
			deltas[lkey] = list
			data["world_deltas"] = deltas
			return

	var event: Dictionary = {
		"x": snappedf(world_pos.x, 0.05),
		"y": snappedf(world_pos.y, 0.05),
		"z": snappedf(world_pos.z, 0.05),
		"r": snappedf(radius, 0.05),
		"s": strength,
		"mat": mat_id,
	}
	if op_seed >= 0:
		event["op_seed"] = op_seed
	list.append(event)
	deltas[lkey] = list
	data["world_deltas"] = deltas
	_last_delta = {"level": lkey, "pos": world_pos, "sign": sign_val, "mat": mat_id, "time": now, "op_seed": op_seed}


func get_level_delta_count(level_num: int) -> int:
	var deltas: Dictionary = data.get("world_deltas", {})
	return (deltas.get(str(clampi(level_num, 1, MAX_MINE_LEVEL)), []) as Array).size()


func apply_saved_deltas_to_world(level_num: int, world_mgr: WorldManager) -> void:
	if level_num <= 0 or world_mgr == null or not is_instance_valid(world_mgr):
		return
	var lkey: String = str(clampi(level_num, 1, MAX_MINE_LEVEL))
	var deltas: Dictionary = data.get("world_deltas", {})
	var list: Array = deltas.get(lkey, [])
	world_mgr.set_level_deltas(list)
	var all_versions: Dictionary = data.get("world_chunk_versions", {})
	var saved_versions: Variant = all_versions.get(lkey, {})
	world_mgr.set_saved_chunk_versions(saved_versions if saved_versions is Dictionary else {})


# T-43/D-06: persist the world's known per-chunk versions alongside its dig deltas.
func capture_level_chunk_versions(level_num: int, world_mgr: WorldManager) -> void:
	if level_num <= 0 or world_mgr == null or not is_instance_valid(world_mgr):
		return
	var all_versions: Dictionary = data.get("world_chunk_versions", {})
	all_versions[str(clampi(level_num, 1, MAX_MINE_LEVEL))] = world_mgr.get_saved_chunk_versions()
	data["world_chunk_versions"] = all_versions


# ── Маркеры файеров по уровням ───────────────────────────────

func capture_level_flares(level_num: int, world_mgr: WorldManager) -> void:
	if level_num <= 0 or world_mgr == null or not is_instance_valid(world_mgr):
		return
	var all_flares: Dictionary = data.get("level_flares", {})
	var lkey: String = str(clampi(level_num, 1, MAX_MINE_LEVEL))
	all_flares[lkey] = world_mgr.export_flare_markers()
	data["level_flares"] = all_flares


func restore_level_flares(level_num: int, world_mgr: WorldManager) -> void:
	if level_num <= 0 or world_mgr == null or not is_instance_valid(world_mgr):
		return
	var all_flares: Dictionary = data.get("level_flares", {})
	var list: Array = all_flares.get(str(clampi(level_num, 1, MAX_MINE_LEVEL)), [])
	if not list.is_empty():
		world_mgr.restore_flare_markers(list)


# ── Сущности уровня: убитые, трупы с лутом, выброшенные предметы ──

func capture_level_entities(level_num: int, world_mgr: WorldManager) -> void:
	if level_num <= 0 or world_mgr == null or not is_instance_valid(world_mgr):
		return
	var all_ent: Dictionary = data.get("level_entities", {})
	all_ent[str(clampi(level_num, 1, MAX_MINE_LEVEL))] = world_mgr.export_level_entities()
	data["level_entities"] = all_ent


func restore_level_entities(level_num: int, world_mgr: WorldManager) -> void:
	if level_num <= 0 or world_mgr == null or not is_instance_valid(world_mgr):
		return
	var all_ent: Dictionary = data.get("level_entities", {})
	var ent: Dictionary = all_ent.get(str(clampi(level_num, 1, MAX_MINE_LEVEL)), {})
	await world_mgr.restore_level_entities(ent)


# ── Сериализация слотов и предметов ──────────────────────────

static func serialize_slot(sd: Dictionary) -> Dictionary:
	var item: ItemData = sd.get("item") as ItemData
	if item == null:
		return {}
	var meta_copy: Dictionary = (sd.get("meta", {}) as Dictionary).duplicate(true)
	if meta_copy.has("ores") and meta_copy["ores"] is Dictionary:
		var str_ores: Dictionary = {}
		for k in (meta_copy["ores"] as Dictionary).keys():
			str_ores[str(k)] = float(meta_copy["ores"][k])
		meta_copy["ores"] = str_ores
	if meta_copy.has("slots") and meta_copy["slots"] is Array:
		var ser_inner: Array = []
		for inner_sd in (meta_copy["slots"] as Array):
			ser_inner.append(serialize_slot(inner_sd) if inner_sd is Dictionary else {})
		meta_copy["slots"] = ser_inner
	return {
		"count": int(sd.get("count", 1)),
		"meta": meta_copy,
		"item": {
			"id": item.id,
			"display_name": item.display_name,
			"item_type": int(item.item_type),
			"max_stack": item.max_stack,
			"can_drop": item.can_drop,
			"icon_color": [item.icon_color.r, item.icon_color.g, item.icon_color.b, item.icon_color.a],
			"short_label": item.short_label,
			"max_capacity": item.max_capacity,
			"max_charge": item.max_charge,
			"weight": item.weight,
			"short_description": item.short_description,
			"detailed_description": item.detailed_description,
			"usage_hint": item.usage_hint,
		},
	}


static func _db() -> Variant:
	var loop := Engine.get_main_loop()
	if loop is SceneTree and (loop as SceneTree).root != null:
		return (loop as SceneTree).root.get_node_or_null("GameDB")
	return null


static func deserialize_slot(raw: Variant) -> Dictionary:
	if typeof(raw) != TYPE_DICTIONARY or (raw as Dictionary).is_empty():
		return {"item": null, "count": 0, "meta": {}}
	var d: Dictionary = raw
	var idata: Dictionary = d.get("item", {})
	if idata.is_empty():
		return {"item": null, "count": 0, "meta": {}}

	var item_id: String = str(idata.get("id", ""))
	var item: ItemData = null
	var db: Variant = _db()
	if db != null and not item_id.is_empty():
		item = db.make_item_data(item_id)

	if item == null:
		item = ItemData.new()
		item.id = item_id
		item.display_name = str(idata.get("display_name", "Предмет"))
		item.item_type = int(idata.get("item_type", ItemData.ItemType.GENERIC))
		item.max_stack = int(idata.get("max_stack", 16))
		item.can_drop = bool(idata.get("can_drop", true))
		var col_arr: Array = idata.get("icon_color", [1.0, 1.0, 1.0, 1.0])
		if col_arr.size() >= 3:
			item.icon_color = Color(
				float(col_arr[0]), float(col_arr[1]), float(col_arr[2]),
				float(col_arr[3]) if col_arr.size() >= 4 else 1.0
			)
		item.short_label = str(idata.get("short_label", "ITM"))
		item.max_capacity = float(idata.get("max_capacity", 100.0))
		item.max_charge = float(idata.get("max_charge", 100.0))
		item.weight = float(idata.get("weight", 0.5))
		item.short_description = str(idata.get("short_description", ""))
		item.detailed_description = str(idata.get("detailed_description", ""))
		item.usage_hint = str(idata.get("usage_hint", ""))

	var meta: Dictionary = (d.get("meta", {}) as Dictionary).duplicate(true)
	# Старые базовые рюкзаки сохраняли 10 ячеек. Оставляем их содержимое доступным.
	if item_id == "backpack_basic" and float(idata.get("max_capacity", 0.0)) == 10.0 and item.max_capacity < 10.0:
		meta["legacy_extra_slots"] = 10 - int(round(item.max_capacity))
	if meta.has("ores") and meta["ores"] is Dictionary:
		var int_ores: Dictionary = {}
		for k in (meta["ores"] as Dictionary).keys():
			int_ores[int(k)] = float(meta["ores"][k])
		meta["ores"] = int_ores
	if meta.has("slots") and meta["slots"] is Array:
		var raw_inner: Array = meta["slots"] as Array
		meta["slots"] = deserialize_slot_array(raw_inner, raw_inner.size())

	return {
		"item": item,
		"count": int(d.get("count", 1)),
		"meta": meta,
	}


static func serialize_slot_array(arr: Array[Dictionary]) -> Array:
	var out: Array = []
	for sd in arr:
		out.append(serialize_slot(sd))
	return out


static func deserialize_slot_array(raw: Variant, target_size: int) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	out.resize(target_size)
	for i in range(target_size):
		out[i] = {"item": null, "count": 0, "meta": {}}
	if typeof(raw) == TYPE_ARRAY:
		var arr: Array = raw
		for i in range(mini(arr.size(), target_size)):
			out[i] = deserialize_slot(arr[i])
	return out


# ── Сохранение / загрузка инвентаря и станков базы ───────────

func capture_player_inventory(inv: InventoryComponent) -> void:
	if inv == null:
		return
	player_profile["player_inventory"] = inventory_snapshot(inv)
	var equipped: Dictionary = {}
	for slot: String in inv.flashlight_modules:
		var id := inv.flashlight_id(slot)
		if not id.is_empty():
			equipped[slot] = id
	player_profile["flashlight_equipped"] = equipped
	player_profile["flashlight_owned"] = inv.flashlight_owned.keys()


static func inventory_snapshot(inv: InventoryComponent) -> Dictionary:
	inv.sync_backpack_meta()
	return {
		"backpack_equip": serialize_slot(inv.backpack_equip_slot),
		"backpack": serialize_slot_array(inv.backpack_slots),
		"chest": serialize_slot_array(inv.chest_slots),
		"belt": serialize_slot_array(inv.belt_slots),
		"hand_right": serialize_slot(inv.hand_right_slot),
		"hand_left": serialize_slot(inv.hand_left_slot),
		"hotbar_links": inv.hotbar_links.duplicate(true),
		"ore_canister": serialize_slot(inv.ore_canister_slot),
		"slag_canister": serialize_slot(inv.slag_canister_slot),
		"o2_tank": serialize_slot(inv.o2_tank_slot),
		"battery": serialize_slot(inv.battery_slot),
	}


func _restore_flashlight_equipped(inv: InventoryComponent, saved: Dictionary) -> void:
	var db: Variant = _db()
	if db == null:
		return
	var equipped: Variant = player_profile.get("flashlight_equipped")
	var legacy: Variant = saved.get("flashlight_modules", {})
	inv.flashlight_modules.clear()
	inv.flashlight_owned.clear()
	var owned: Variant = player_profile.get("flashlight_owned")
	if owned is Array:
		for value: Variant in owned:
			var id := str(value)
			var slot := str(db.get_item_def(id).get("flashlight_slot", ""))
			if db.get_weapon("flashlight").get("module_slots", {}).has(slot):
				inv.flashlight_owned[id] = true
	for slot: String in db.get_weapon("flashlight").get("module_slots", {}):
		var id := ""
		if equipped is Dictionary:
			id = str(equipped.get(slot, ""))
		elif legacy is Dictionary:
			var entry: Variant = legacy.get(slot)
			if entry is Dictionary and entry.get("item") is Dictionary and int(entry.get("count", 0)) == 1:
				id = str(entry.item.get("id", ""))
		if db.get_item_def(id).get("flashlight_slot", "") == slot:
			var item: ItemData = db.make_item_data(id)
			if item != null:
				inv.flashlight_modules[slot] = {"item": item, "count": 1, "meta": {}}
				inv.flashlight_owned[id] = true
	inv.flashlight_changed.emit()


func restore_player_inventory(inv: InventoryComponent) -> void:
	if inv == null:
		return
	var saved: Dictionary = player_profile.get("player_inventory", {})
	if saved.is_empty():
		inv.reset_to_starter()
		_restore_flashlight_equipped(inv, saved)
		return

	_restore_flashlight_equipped(inv, saved)
	inv.ore_canister_slot = deserialize_slot(saved.get("ore_canister", {}))
	inv.slag_canister_slot = deserialize_slot(saved.get("slag_canister", {}))
	inv.o2_tank_slot = deserialize_slot(saved.get("o2_tank", {}))
	inv.battery_slot = deserialize_slot(saved.get("battery", {}))
	inv.hand_right_slot = deserialize_slot(saved.get("hand_right", {}))
	inv.hand_left_slot = deserialize_slot(saved.get("hand_left", {}))
	inv.chest_slots = deserialize_slot_array(saved.get("chest", []), InventoryComponent.CHEST_SIZE)
	inv.belt_slots = deserialize_slot_array(saved.get("belt", []), InventoryComponent.BELT_SIZE)

	inv.backpack_equip_slot = deserialize_slot(saved.get("backpack_equip", {}))
	var bp_cap: int = inv.get_backpack_capacity()
	if bp_cap > 0:
		inv.backpack_slots = deserialize_slot_array(saved.get("backpack", []), bp_cap)
	else:
		inv.backpack_slots.clear()

	# Older saves stored modules as loose items. Move them into the suit once.
	var db: Variant = _db()
	if db != null:
		for cells: Array in [inv.backpack_slots, inv.belt_slots, inv.chest_slots]:
			for index in cells.size():
				var item: ItemData = cells[index].get("item")
				if item and db.get_item_def(item.id).has("flashlight_slot"):
					inv.flashlight_owned[item.id] = true
					cells[index] = inv._empty_slot()
		for container: String in ["hand_left", "hand_right"]:
			var item: ItemData = inv.get_slot(container, 0).get("item")
			if item and db.get_item_def(item.id).has("flashlight_slot"):
				inv.flashlight_owned[item.id] = true
				inv.set_slot_direct(container, 0, inv._empty_slot())
		inv.sync_backpack_meta()

	inv.hotbar_links.resize(InventoryComponent.HOTBAR_SIZE)
	for i in range(InventoryComponent.HOTBAR_SIZE):
		inv.hotbar_links[i] = InventoryComponent._empty_link()
	var links: Array = saved.get("hotbar_links", [])
	for i in range(mini(links.size(), InventoryComponent.HOTBAR_SIZE)):
		var entry: Variant = links[i]
		if entry is Dictionary:
			inv.hotbar_links[i] = {
				"container": str(entry.get("container", "")),
				"index": int(entry.get("index", -1)),
			}
		elif typeof(entry) == TYPE_INT or typeof(entry) == TYPE_FLOAT:
			var old_idx: int = int(entry)
			if old_idx >= 0 and old_idx < inv.backpack_slots.size():
				inv.hotbar_links[i] = {"container": "backpack", "index": old_idx}

	# Старые сейвы писали рюкзак фиксированного размера (20+ ячеек). Сейчас ёмкость
	# рюкзака динамическая (5 у backpack_basic), поэтому ссылку на несуществующую
	# ячейку надо сбросить — иначе UI и перенос вещей спотыкаются о невалидный индекс.
	for i in range(InventoryComponent.HOTBAR_SIZE):
		var lnk: Dictionary = inv.hotbar_links[i]
		var c_id: String = str(lnk.get("container", ""))
		if c_id.is_empty():
			continue
		var l_idx: int = int(lnk.get("index", -1))
		if c_id in ["backpack", "chest", "belt"]:
			var arr: Array[Dictionary] = inv._get_array_for_container(c_id)
			if l_idx < 0 or l_idx >= arr.size():
				inv.hotbar_links[i] = InventoryComponent._empty_link()

	inv.selected_index = 0
	inv.reset_battery_drain_history()
	inv.inventory_changed.emit()
	inv.canisters_changed.emit(inv.get_ore_fill(), inv.get_slag_fill())


# ── Состояние костюма и выживания ────────────────────────────

func capture_player_survival(surv: SuitSurvivalComponent) -> void:
	if surv == null:
		return
	var buffs_copy: Dictionary = {}
	for k in surv.active_buffs.keys():
		buffs_copy[str(k)] = float(surv.active_buffs[k])
	player_profile["player_survival"] = {
		"integrity": snappedf(surv.integrity, 0.1),
		"breaches": int(surv.breaches),
		"patch_seconds_left": surv.patch_seconds_left.duplicate(),
		"zero_integrity_elapsed": surv.zero_integrity_elapsed,
		"food": snappedf(surv.food, 0.1),
		"water": snappedf(surv.water, 0.1),
		"stamina": snappedf(surv.stamina, 0.1),
		"is_exhausted": surv.is_exhausted,
		"active_buffs": buffs_copy,
		"effects_schema": 1,
		"suffocation_timer": surv.suffocation_timer,
		"suit_ranks": surv.suit_ranks.duplicate(),
		"suit_owned": surv.suit_owned.duplicate(),
		"suit_lost": surv.suit_lost.duplicate(true),
		"suit_revision": surv.suit_revision,
		"suit_equipped": surv.suit_equipped.duplicate(),
		"suit_plate_used": surv.suit_plate_used,
		"spore_contamination": snappedf(surv.spore_contamination, 0.01),
	}


func restore_player_survival(surv: SuitSurvivalComponent) -> void:
	if surv == null:
		return
	var saved: Dictionary = player_profile.get("player_survival", {})
	surv.zero_integrity_elapsed = 0.0
	surv.suit_ranks = (saved.get("suit_ranks", {}) as Dictionary).duplicate()
	surv.suit_owned = (saved.get("suit_owned", {}) as Dictionary).duplicate()
	surv.suit_lost = (saved.get("suit_lost", {}) as Dictionary).duplicate(true)
	surv.suit_revision = int(saved.get("suit_revision", 0))
	surv.suit_equipped = (saved.get("suit_equipped", {}) as Dictionary).duplicate()
	surv.suit_plate_used = bool(saved.get("suit_plate_used", false))
	if saved.is_empty():
		surv.integrity = surv.max_integrity
		surv.breaches = 0
		surv.patch_seconds_left.clear()
		surv.food = surv.max_stamina_food
		surv.water = surv.max_stamina_food
		surv.stamina = surv.max_stamina
		surv.active_buffs.clear()
		surv.spore_contamination = 0.0
	else:
		surv.integrity = clampf(float(saved.get("integrity", surv.max_integrity)), 0.0, surv.max_integrity)
		surv.breaches = clampi(int(saved.get("breaches", 0)), 0, surv.get_breach_limit())
		surv.restore_patches(saved.get("patch_seconds_left", []))
		if surv.integrity <= 0.0:
			surv.zero_integrity_elapsed = clampf(float(saved.get("zero_integrity_elapsed", 0.0)), 0.0, surv.get_zero_integrity_interval())
		surv.food = clampf(float(saved.get("food", surv.max_stamina_food)), 0.0, surv.max_stamina_food)
		surv.water = clampf(float(saved.get("water", surv.max_stamina_food)), 0.0, surv.max_stamina_food)
		surv.stamina = clampf(float(saved.get("stamina", surv.max_stamina)), 0.0, surv.max_stamina)
		surv.active_buffs.clear()
		var raw_buffs: Variant = saved.get("active_buffs", {})
		if typeof(raw_buffs) == TYPE_DICTIONARY:
			for k in (raw_buffs as Dictionary).keys():
				# Старый коагулянт защищал от утечек и спор.
				if str(k) == "coagulant" and not saved.has("suffocation_timer"):
					continue
				var definition: Dictionary = surv.get_effect_definition(str(k))
				if definition.is_empty() or typeof(raw_buffs[k]) not in [TYPE_INT, TYPE_FLOAT]:
					continue
				var rem: float = float(raw_buffs[k])
				if is_finite(rem) and rem > 0.0:
					if definition.get("reapply", "refresh") == "refresh":
						rem = minf(rem, float(definition.get("duration_sec", rem)))
					surv.active_buffs[str(k)] = rem
		surv.spore_contamination = clampf(float(saved.get("spore_contamination", 0.0)), 0.0, 1.0)

	surv.sync_stat_buffs()
	surv.stamina = clampf(float(saved.get("stamina", surv.max_stamina)), 0.0, surv.max_stamina)
	# Синхронизируем O2 и BAT из уже восстановленного инвентаря (без дозаправки до 100%)
	if surv.inventory:
		var of: Vector2 = surv.inventory.get_o2_fill()
		surv.oxygen = of.x
		surv.max_oxygen = maxf(of.y, 1.0)
		var bf: Vector2 = surv.inventory.get_battery_fill()
		surv.battery = bf.x
		surv.max_battery = maxf(bf.y, 1.0)
	surv.is_sprinting = false
	surv.is_exhausted = bool(saved.get("is_exhausted", surv.stamina <= 0.0))
	surv.sprint_intent = false
	surv.is_dead = false
	surv.restore_suffocation_timer(float(saved.get("suffocation_timer", 0.0)))
	surv.breaches_changed.emit(surv.breaches)
	surv.buffs_changed.emit(surv.active_buffs.duplicate())
	surv.contamination_changed.emit(surv.spore_contamination)
	surv.stats_changed.emit()


# ── Опыт и характеристики игрока (XP, сила, ловкость, выносливость, инженерия) ──

func capture_player_stats(st: PlayerStatsComponent) -> void:
	if st == null:
		return
	player_profile["player_stats"] = st.get_save_data()


func restore_player_stats(st: PlayerStatsComponent) -> void:
	if st == null:
		return
	st.load_save_data(player_profile.get("player_stats", {}))


# ── Прогрессия: открытые уровни и тиры апгрейдов ─────────────

func capture_progression(p: ProgressionManager) -> void:
	if p == null:
		return
	data["progression"] = p.get_save_data()
	data["max_unlocked_level"] = p.max_unlocked_level


func restore_progression(p: ProgressionManager) -> void:
	if p == null:
		return
	var d: Dictionary = data.get("progression", {})
	if d.is_empty():
		d = {"max_unlocked_level": int(data.get("max_unlocked_level", 1))}
	p.load_save_data(d)
	data["max_unlocked_level"] = p.max_unlocked_level


# ── Резонанс Сущности и оживший двойник ──────────────────────

func get_resonance() -> int:
	return clampi(roundi(float(EntityState.migrate(data).power) / 20.0), 0, 5)


func _migrate_legacy_doppelganger() -> void:
	if not has_doppelganger():
		return
	var legacy := get_doppelganger()
	var key := str(legacy.get("spawn_key", ""))
	if key.is_empty():
		key = "legacy_doppelganger_%d" % int(legacy.level)
	var list: Array = data.get_or_add("doppelgangers", [])
	for raw in list:
		if raw is Dictionary and str(raw.get("spawn_key", "")) == key:
			clear_doppelganger()
			return
	var level_state: Dictionary = data.level_entities.get(str(int(legacy.level)), {})
	if not (level_state.get("dead_spawns", []) as Array).has(key):
		legacy["spawn_key"] = key
		legacy["legacy_floor"] = not legacy.has("y")
		list.append(legacy)
	clear_doppelganger()


func has_doppelganger() -> bool:
	var d: Dictionary = data.get("doppelganger", {})
	return not d.is_empty() and int(d.get("level", 0)) > 0


func get_doppelganger() -> Dictionary:
	return data.get("doppelganger", {})

func get_doppelgangers_for_level(level_num: int) -> Array:
	var out: Array = []
	for raw in data.get("doppelgangers", []):
		if typeof(raw) == TYPE_DICTIONARY and int((raw as Dictionary).get("level", 0)) == level_num:
			out.append(raw)
	return out
	
	
func remove_doppelganger_by_key(spawn_key: String) -> Dictionary:
	if spawn_key.is_empty():
		return {}
	var list: Array = data.get("doppelgangers", [])
	var removed: Dictionary = {}
	for i in range(list.size() - 1, -1, -1):
		var raw: Variant = list[i]
		if raw is Dictionary and str(raw.get("spawn_key", "")) == spawn_key:
			list.remove_at(i)
			removed = raw
	return removed

static func make_corpse_uid() -> String:
	return "player_corpse_%d_%d" % [Time.get_ticks_usec(), randi() % 10000]


func set_doppelganger(level_num: int, death_pos: Vector3, slots: Array[Dictionary]) -> void:
	data["doppelganger"] = {
		"level": level_num,
		"spawn_key": make_corpse_uid(),
		"x": snappedf(death_pos.x, 0.05),
		"z": snappedf(death_pos.z, 0.05),
		"slots": serialize_slot_array(slots),
	}


# Переводит текущего живого двойника в постоянный труп в level_entities[old_level],
# чтобы многократные смерти никогда не удаляли предыдущие тела.
func archive_doppelganger_as_corpse(override_pos: Vector3 = Vector3.INF) -> void:
	if not has_doppelganger():
		return
	var rec: Dictionary = get_doppelganger()
	var lvl: int = int(rec.get("level", 0))
	if lvl <= 0:
		clear_doppelganger()
		return
	var lkey: String = str(clampi(lvl, 1, MAX_MINE_LEVEL))
	var all_ent: Dictionary = data.get("level_entities", {})
	var ent: Dictionary = all_ent.get(lkey, {"dead_spawns": [], "corpses": [], "pickups": []})
	var corpses: Array = ent.get("corpses", [])
	var px: float = override_pos.x if override_pos.is_finite() else float(rec.get("x", 0.0))
	var pz: float = override_pos.z if override_pos.is_finite() else float(rec.get("z", 0.0))
	corpses.append({
		"enemy_id": "player_zombie",
		"spawn_key": str(rec.get("spawn_key", make_corpse_uid())),
		"x": snappedf(px, 0.02),
		"y": 0.0,
		"z": snappedf(pz, 0.02),
		"ry": 0.0,
		"slots": rec.get("slots", []),
	})
	ent["corpses"] = corpses
	all_ent[lkey] = ent
	data["level_entities"] = all_ent
	clear_doppelganger()


func add_base_corpse(death_pos: Vector3, slots: Array[Dictionary]) -> void:
	var list: Array = data.get("base_corpses", [])
	list.append({
		"enemy_id": "player_zombie",
		"spawn_key": make_corpse_uid(),
		"x": snappedf(death_pos.x, 0.02),
		"y": 0.0,
		"z": snappedf(death_pos.z, 0.02),
		"ry": 0.0,
		"slots": serialize_slot_array(slots),
	})
	data["base_corpses"] = list


func get_base_corpses() -> Array:
	return data.get("base_corpses", []) as Array


func capture_base_corpses(base_world: BaseWorld) -> void:
	if base_world == null or not is_instance_valid(base_world):
		return
	var out: Array = []
	for node in get_tree().get_nodes_in_group("lootable_corpses"):
		if not is_instance_valid(node) or not base_world.is_ancestor_of(node):
			continue
		var n3 := node as Node3D
		var slots_raw: Array[Dictionary] = []
		var raw_slots: Variant = node.get("loot_slots")
		if raw_slots is Array:
			slots_raw.assign(raw_slots)
		var key: String = str(node.get("spawn_key"))
		if key.is_empty():
			key = make_corpse_uid()
			node.set("spawn_key", key)
		out.append({
			"enemy_id": str(node.get("enemy_id")),
			"spawn_key": key,
			"x": snappedf(n3.global_position.x, 0.02),
			"y": snappedf(n3.global_position.y, 0.02),
			"z": snappedf(n3.global_position.z, 0.02),
			"ry": snappedf(n3.global_rotation.y, 0.02),
			"slots": serialize_slot_array(slots_raw),
		})
	data["base_corpses"] = out


func add_surface_corpse(death_pos: Vector3, slots: Array[Dictionary]) -> void:
	var list: Array = data.get("surface_corpses", [])
	list.append({
		"enemy_id": "player_zombie",
		"spawn_key": make_corpse_uid(),
		"x": snappedf(death_pos.x, 0.02),
		"y": snappedf(death_pos.y, 0.02),
		"z": snappedf(death_pos.z, 0.02),
		"ry": 0.0,
		"slots": serialize_slot_array(slots),
	})
	data["surface_corpses"] = list


func get_surface_corpses() -> Array:
	return data.get("surface_corpses", []) as Array


# ── Покров: собранные обломки/детали и прочитанные логи ──────
# Каждая точка обломков имеет детерминированный uid (wreck_XX_part_N,
# wreck_XX_log), поэтому после перезагрузки лут и логи не дублируются.

func _surface_explored_bucket(category: String) -> Dictionary:
	var ex: Dictionary = data.get("surface_explored", {})
	if not (ex is Dictionary):
		ex = {}
	if not ex.has(category) or not (ex[category] is Dictionary):
		ex[category] = {}
	data["surface_explored"] = ex
	return ex[category]


func is_surface_uid_done(category: String, uid: String) -> bool:
	if uid.is_empty():
		return false
	var ex: Variant = data.get("surface_explored", {})
	if not (ex is Dictionary):
		return false
	var bucket: Variant = (ex as Dictionary).get(category, {})
	return bucket is Dictionary and (bucket as Dictionary).has(uid)


func mark_surface_uid_done(category: String, uid: String) -> void:
	if uid.is_empty():
		return
	var bucket: Dictionary = _surface_explored_bucket(category)
	if bucket.has(uid):
		return
	bucket[uid] = true
	# Сейв на диск делает обычная точка сохранения (_save_all_state при выходе
	# с Покрова), чтобы подбор мелкого лута не писал файл на каждый клик.


func capture_surface_corpses(surf_world: Node3D) -> void:
	if surf_world == null or not is_instance_valid(surf_world):
		return
	var out: Array = []
	for node in get_tree().get_nodes_in_group("lootable_corpses"):
		if not is_instance_valid(node) or not surf_world.is_ancestor_of(node):
			continue
		var n3 := node as Node3D
		var slots_raw: Array[Dictionary] = []
		var raw_slots: Variant = node.get("loot_slots")
		if raw_slots is Array:
			slots_raw.assign(raw_slots)
		var key: String = str(node.get("spawn_key"))
		if key.is_empty():
			key = make_corpse_uid()
			node.set("spawn_key", key)
		out.append({
			"enemy_id": str(node.get("enemy_id")),
			"spawn_key": key,
			"x": snappedf(n3.global_position.x, 0.02),
			"y": snappedf(n3.global_position.y, 0.02),
			"z": snappedf(n3.global_position.z, 0.02),
			"ry": snappedf(n3.global_rotation.y, 0.02),
			"slots": serialize_slot_array(slots_raw),
		})
	data["surface_corpses"] = out


func clear_doppelganger() -> void:
	data["doppelganger"] = {}


func capture_base_stations(base_world: BaseWorld) -> void:
	if base_world == null or not is_instance_valid(base_world):
		return
	var st: Dictionary = data.get("base_stations", {})
	# Постройки игрока сохраняются построчно: bp_id + позиция + поворот.
	st["built_entries"] = base_world.built_entries.duplicate(true)
	if base_world.chest:
		st["base_chest"] = base_world.chest.get_save_data()
	# Keep the primary chest field for compatibility; each constructed chest
	# has its own state under the same station key used by network snapshots.
	var extra_chests: Dictionary = {}
	for station in base_world.get_all_stations():
		if is_instance_valid(station) and station is BaseStationsImpl.BaseChest and station != base_world.chest:
			extra_chests[station.network_station_key] = station.get_save_data()
	st["extra_chests"] = extra_chests
	if base_world.ore_sorter:
		st["ore_sorter"] = base_world.ore_sorter.get_save_data()
	# Верстаков на базе может быть несколько (стартовый + построенные игроком):
	# сохраняем по порядку создания, чтобы при загрузке восстановить тем же порядком.
	var benches: Array = []
	for stn in base_world.get_all_stations():
		if stn is BaseStationsImpl.WorkbenchStation:
			benches.append(stn.get_save_data())
	st["workbenches"] = benches
	if base_world.o2_gen:
		st["o2_gen"] = base_world.o2_gen.get_save_data()
	if base_world.ration_fab:
		st["ration_fab"] = base_world.ration_fab.get_save_data()
	if base_world.elevator_pad:
		data["selected_level"] = clampi(base_world.elevator_pad.selected_level, 1, MAX_MINE_LEVEL)
	data["base_stations"] = st


func restore_base_stations(base_world: BaseWorld) -> void:
	if base_world == null or not is_instance_valid(base_world):
		return
	var st: Dictionary = data.get("base_stations", {})
	# 1. Сначала восстанавливаем сами постройки (модули и станки по чертежам),
	#    иначе загружать состояние станков будет некуда.
	var built_raw: Variant = st.get("built_entries", [])
	if built_raw is Array:
		for raw in (built_raw as Array):
			if raw is Dictionary:
				base_world.spawn_built_entry((raw as Dictionary).duplicate(true))
	# 2. Затем — состояние каждого станка.
	var extra_chests: Variant = st.get("extra_chests")
	if extra_chests is Dictionary:
		if base_world.chest and st.get("base_chest") is Dictionary:
			base_world.chest.load_save_data(st["base_chest"])
		for station in base_world.get_all_stations():
			if station is BaseStationsImpl.BaseChest and station != base_world.chest and extra_chests.get(station.network_station_key) is Dictionary:
				station.load_save_data(extra_chests[station.network_station_key])
	elif base_world.chest and st.get("base_chest") is Dictionary:
		# Old solo saves recorded ONLY the last constructed chest, not the
		# starter. Recover that surviving data once, at its original location.
		# Old host saves used the true primary and have a durable host journal.
		var legacy_target := base_world.chest
		if not Net.is_client() and not BaseChestTransactionStore.has_valid_state(str(data.get("world_id", ""))):
			for station in base_world.get_all_stations():
				if station is BaseStationsImpl.BaseChest:
					legacy_target = station
		legacy_target.load_save_data(st["base_chest"])
	if base_world.ore_sorter and st.has("ore_sorter"):
		base_world.ore_sorter.load_save_data(st["ore_sorter"])
	var bench_data: Variant = st.get("workbenches", [])
	if bench_data is Array:
		var idx: int = 0
		for stn in base_world.get_all_stations():
			if not (stn is BaseStationsImpl.WorkbenchStation):
				continue
			if idx < (bench_data as Array).size() and (bench_data as Array)[idx] is Dictionary:
				(stn as BaseStationsImpl.WorkbenchStation).load_save_data((bench_data as Array)[idx])
			idx += 1
	if base_world.o2_gen and st.has("o2_gen"):
		base_world.o2_gen.load_save_data(st["o2_gen"])
	if base_world.ration_fab and st.has("ration_fab"):
		base_world.ration_fab.load_save_data(st["ration_fab"])
	if base_world.elevator_pad:
		base_world.elevator_pad.selected_level = clampi(int(data.get("selected_level", 1)), 1, MAX_MINE_LEVEL)
		base_world.elevator_pad._update_label()


func save_game() -> bool:
	if not write_enabled:
		return false
	DirAccess.make_dir_recursive_absolute(SAVE_DIR)
	var target_path: String = get_slot_path(current_slot)
	var tmp_path: String = target_path + ".tmp"
	var backup_path: String = target_path + ".bak"
	var f := FileAccess.open(tmp_path, FileAccess.WRITE)
	if f == null:
		push_error("SaveManager: failed to open temporary save file: %s" % tmp_path)
		return false
	data.get_or_add("generator_version", WorldManager.GENERATOR_VERSION)
	var written := f.store_string(JSON.stringify({
		"save_version": SAVE_VERSION,
		"world_save": data,
		"player_profile": player_profile,
		"guest_profiles": guest_profiles,
	}, "\t"))
	f.flush()
	var write_error := f.get_error()
	f.close()
	if not written or write_error != OK:
		DirAccess.remove_absolute(tmp_path)
		push_error("SaveManager: failed to write temporary save file")
		return false

	# Keep the previous valid save as a backup while replacing the target.
	var target_exists: bool = FileAccess.file_exists(target_path)
	if target_exists and _read_slot_file(target_path).is_empty():
		var remove_error := DirAccess.remove_absolute(target_path)
		if remove_error != OK:
			DirAccess.remove_absolute(tmp_path)
			push_error("SaveManager: failed to remove unreadable save (error %d)" % remove_error)
			return false
		target_exists = false
	if target_exists:
		if FileAccess.file_exists(backup_path):
			DirAccess.remove_absolute(backup_path)
		var backup_error: Error = DirAccess.rename_absolute(target_path, backup_path)
		if backup_error != OK:
			DirAccess.remove_absolute(tmp_path)
			push_error("SaveManager: failed to backup existing save (error %d)" % backup_error)
			return false

	var replace_error: Error = DirAccess.rename_absolute(tmp_path, target_path)
	if replace_error != OK:
		if target_exists and FileAccess.file_exists(backup_path):
			DirAccess.rename_absolute(backup_path, target_path)
		DirAccess.remove_absolute(tmp_path)
		push_error("SaveManager: failed to atomically replace save (error %d)" % replace_error)
		return false
	return true


func _derive_level_seed(master_seed: int, level_num: int) -> int:
	var h: int = int((master_seed * 1664525 + level_num * 1013904223) & 0x7fffffff)
	return h if h != 0 else 987654321
