class_name BaseStationsImpl
# Конкретные аппараты базы игрока.


class BaseChest extends BaseStation:
	signal loot_changed()
	signal open_ui_requested(chest: BaseChest)

	var slots: Array[Dictionary] = []
	const SLOT_COUNT: int = 24
	var is_primary_chest: bool = false

	func _init() -> void:
		station_id = "base_chest"
		display_name = "Сундук лута"
		box_size = Vector3(1.4, 1.0, 1.0)
		box_color = Color(0.55, 0.36, 0.16)
		slots.resize(SLOT_COUNT)
		for i in SLOT_COUNT:
			slots[i] = {"item": null, "count": 0, "meta": {}}

	func _get_status_suffix() -> String:
		var used: int = 0
		for s in slots:
			if s.get("item") != null:
				used += 1
		return "[%d/%d]" % [used, SLOT_COUNT]

	func deposit_all_from_inventory(inv: InventoryComponent) -> int:
		if inv == null:
			return 0
		var moved_total: int = 0
		for i in range(inv.backpack_slots.size()):
			var sd: Dictionary = inv.backpack_slots[i]
			var item: ItemData = sd.get("item") as ItemData
			if item == null or item.item_type == ItemData.ItemType.TOOL_DRILL:
				continue
			var cnt: int = int(sd.get("count", 1))
			var meta: Dictionary = (sd.get("meta", {}) as Dictionary).duplicate(true)
			var rem: int = _add_to_chest(item, cnt, meta)
			var taken: int = cnt - rem
			if taken > 0:
				moved_total += taken
				if rem <= 0:
					var old_id: String = item.id
					inv.backpack_slots[i] = inv._empty_slot()
					inv._relink_or_clear_empty_slot(i, old_id)
				else:
					sd["count"] = rem
		if moved_total > 0:
			_update_label()
			inv.inventory_changed.emit()
			loot_changed.emit()
		return moved_total

	func withdraw_all_to_inventory(inv: InventoryComponent) -> int:
		if inv == null:
			return 0
		var moved_total: int = 0
		for i in range(slots.size()):
			var sd: Dictionary = slots[i]
			var item: ItemData = sd.get("item") as ItemData
			if item == null:
				continue
			var cnt: int = int(sd.get("count", 1))
			var meta: Dictionary = (sd.get("meta", {}) as Dictionary).duplicate(true)
			var rem: int = inv.add_item(item, cnt, meta)
			var taken: int = cnt - rem
			if taken > 0:
				moved_total += taken
				if rem <= 0:
					slots[i] = {"item": null, "count": 0, "meta": {}}
				else:
					sd["count"] = rem
		if moved_total > 0:
			_update_label()
			inv.inventory_changed.emit()
			loot_changed.emit()
		return moved_total

	func _add_to_chest(item: ItemData, count: int, meta: Dictionary) -> int:
		var left: int = count
		if item.max_stack > 1 and meta.is_empty():
			for i in range(slots.size()):
				var s: Dictionary = slots[i]
				if s.get("item") != null and (s["item"] as ItemData).id == item.id and (s.get("meta", {}) as Dictionary).is_empty():
					var cur: int = int(s.get("count", 0))
					var space: int = item.max_stack - cur
					if space > 0:
						var add_n: int = mini(space, left)
						s["count"] = cur + add_n
						left -= add_n
						if left <= 0:
							return 0
		for i in range(slots.size()):
			if slots[i].get("item") == null:
				var put_n: int = mini(item.max_stack, left)
				slots[i] = {"item": item, "count": put_n, "meta": meta.duplicate(true)}
				left -= put_n
				if left <= 0:
					return 0
		return left

	# ─── Интерфейс контейнера (для окна сундука и перетаскивания) ───
	func get_loot_slot_count() -> int:
		return SLOT_COUNT

	func get_loot_slot(idx: int) -> Dictionary:
		if idx < 0 or idx >= slots.size():
			return {"item": null, "count": 0, "meta": {}}
		return slots[idx]

	func set_loot_slot(idx: int, sd: Dictionary) -> void:
		if idx < 0 or idx >= slots.size():
			return
		slots[idx] = sd
		_update_label()
		loot_changed.emit()

	func can_accept_loot_slot(_idx: int, _item: ItemData) -> bool:
		return true

	func _on_interact(_player: Node) -> void:
		open_ui_requested.emit(self)

	func get_save_data() -> Dictionary:
		return {"slots": SaveManager.serialize_slot_array(slots)}

	func load_save_data(d: Dictionary) -> void:
		slots = SaveManager.deserialize_slot_array(d.get("slots", []), SLOT_COUNT)
		_update_label()
		loot_changed.emit()


class OxygenGeneratorStation extends BaseStation:
	# Заправочная станция с картриджем-фильтром: внутренний резервуар O2 (300 ед.)
	# и 2 слота, в которых в фоне заряжаются запасные баллоны.
	signal state_changed()
	signal open_ui_requested(station)

	const TANK_SLOTS: int = 2
	const MAX_RESERVOIR: float = 300.0
	const REFILL_RATE_PER_SEC: float = 25.0
	const FILTER_RELOAD_AMOUNT: float = 300.0
	const FILTER_ITEM_ID: String = "ore_vyaznik"

	var reservoir_o2: float = MAX_RESERVOIR
	var tank_slots: Array[Dictionary] = []
	var _was_working: bool = false
	var _last_emit_ms: int = 0

	func _init() -> void:
		station_id = "o2_gen"
		display_name = "Генератор O2"
		box_size = Vector3(1.2, 1.3, 1.0)
		box_color = Color(0.18, 0.42, 0.56)
		tank_slots.resize(TANK_SLOTS)
		for i in range(TANK_SLOTS):
			tank_slots[i] = {"item": null, "count": 0, "meta": {}}

	func _process(delta: float) -> void:
		if Net.mode == Net.MODE_CLIENT:
			return
		var working: bool = false
		if reservoir_o2 > 0.01:
			for i in range(TANK_SLOTS):
				var sd: Dictionary = tank_slots[i]
				var it: ItemData = sd.get("item") as ItemData
				if it == null or it.item_type != ItemData.ItemType.O2_TANK:
					continue
				var meta: Dictionary = sd.get("meta", {})
				var ch: float = float(meta.get("charge", 0.0))
				var max_ch: float = float(meta.get("max_charge", 100.0))
				if ch >= max_ch - 0.05:
					continue
				var add: float = minf(REFILL_RATE_PER_SEC * delta, minf(max_ch - ch, reservoir_o2))
				if add <= 0.0:
					continue
				meta["charge"] = ch + add
				sd["meta"] = meta
				reservoir_o2 = maxf(0.0, reservoir_o2 - add)
				working = true
		var now_ms: int = Time.get_ticks_msec()
		if working and now_ms - _last_emit_ms >= 200:
			_last_emit_ms = now_ms
			state_changed.emit()
		if working != _was_working:
			_was_working = working
			state_changed.emit()
		_refresh_indicator(working)

	func _get_status_suffix() -> String:
		return "Резерв %d/%d ед." % [roundi(reservoir_o2), int(MAX_RESERVOIR)]

	func _on_interact(_player: Node) -> void:
		open_ui_requested.emit(self)

	# Быстрая заправка надетого баллона одним нажатием (режим 1).
	func quick_refill_equipped(player: Node) -> String:
		if player == null:
			return "Нет игрока"
		var inv: InventoryComponent = player.get("inventory") as InventoryComponent
		var surv: Variant = player.get("survival")
		if inv == null:
			return "Нет костюма"
		if inv.o2_tank_slot.get("item") == null:
			return "В костюме нет баллона O2"
		var fill: Vector2 = inv.get_o2_fill()
		var need: float = fill.y - fill.x
		if need <= 0.5:
			return "Баллон уже полон"
		if reservoir_o2 <= 0.5:
			return "Фильтр пуст — загрузите Вязник ×1"
		var given: float = 0.0
		if surv != null and surv is SuitSurvivalComponent:
			given = (surv as SuitSurvivalComponent).refill_oxygen(minf(need, reservoir_o2))
		if given <= 0.0:
			return "Баллон уже полон"
		reservoir_o2 = maxf(0.0, reservoir_o2 - given)
		state_changed.emit()
		return "Заправлено +%d%% O2" % roundi(given)

	# Подпитка фильтра: +300 O2 за Вязник ×1 (из рюкзака или сундука).
	func reload_filter(inv: InventoryComponent, chest: BaseStationsImpl.BaseChest) -> bool:
		if reservoir_o2 >= MAX_RESERVOIR - 1.0:
			return false
		if not CraftRecipes.consume_item(FILTER_ITEM_ID, 1, inv, chest):
			return false
		reservoir_o2 = minf(MAX_RESERVOIR, reservoir_o2 + FILTER_RELOAD_AMOUNT)
		state_changed.emit()
		return true

	# ─── Интерфейс контейнера (слоты под запасные баллоны) ───
	func get_loot_slot_count() -> int:
		return TANK_SLOTS

	func get_loot_slot(idx: int) -> Dictionary:
		if idx < 0 or idx >= TANK_SLOTS:
			return {"item": null, "count": 0, "meta": {}}
		return tank_slots[idx]

	func set_loot_slot(idx: int, sd: Dictionary) -> void:
		if idx < 0 or idx >= TANK_SLOTS:
			return
		tank_slots[idx] = sd
		state_changed.emit()

	func can_accept_loot_slot(_idx: int, item: ItemData) -> bool:
		if item == null:
			return true
		return item.item_type == ItemData.ItemType.O2_TANK

	func _refresh_indicator(working: bool) -> void:
		if _indicator_mat == null:
			return
		if reservoir_o2 <= 1.0:
			var pulse: float = 0.6 + 0.4 * sin(Time.get_ticks_msec() * 0.008)
			_indicator_mat.emission = Color(1.0, 0.45, 0.12)
			_indicator_mat.emission_energy_multiplier = 2.2 * pulse
		else:
			_indicator_mat.emission = Color(0.22, 0.85, 1.0)
			_indicator_mat.emission_energy_multiplier = 2.8 if working else 1.2

	func get_save_data() -> Dictionary:
		return {
			"reservoir_o2": reservoir_o2,
			"tank_slots": SaveManager.serialize_slot_array(tank_slots),
			"saved_at_unix": Time.get_unix_time_from_system(),
		}

	func load_save_data(d: Dictionary) -> void:
		reservoir_o2 = clampf(float(d.get("reservoir_o2", MAX_RESERVOIR)), 0.0, MAX_RESERVOIR)
		tank_slots = SaveManager.deserialize_slot_array(d.get("tank_slots", []), TANK_SLOTS)
		# Досчитываем заправку баллонов за время отсутствия игрока (до 1 часа).
		if Net.mode != Net.MODE_CLIENT and d.has("saved_at_unix") and reservoir_o2 > 0.01:
			var elapsed: float = clampf(Time.get_unix_time_from_system() - float(d["saved_at_unix"]), 0.0, 3600.0)
			var step: float = 1.0
			while elapsed > 0.0 and reservoir_o2 > 0.01:
				var dt: float = minf(step, elapsed)
				var any: bool = false
				for i in range(TANK_SLOTS):
					var sd: Dictionary = tank_slots[i]
					var it: ItemData = sd.get("item") as ItemData
					if it == null or it.item_type != ItemData.ItemType.O2_TANK:
						continue
					var meta: Dictionary = sd.get("meta", {})
					var ch: float = float(meta.get("charge", 0.0))
					var max_ch: float = float(meta.get("max_charge", 100.0))
					if ch >= max_ch - 0.05:
						continue
					var add: float = minf(REFILL_RATE_PER_SEC * dt, minf(max_ch - ch, reservoir_o2))
					meta["charge"] = ch + add
					sd["meta"] = meta
					reservoir_o2 = maxf(0.0, reservoir_o2 - add)
					any = true
				if not any:
					break
				elapsed -= dt
		state_changed.emit()


class RationFabricatorStation extends BaseStation:
	# Пищевой синтезатор: сухпайки и фляги воды из руды и трофеев.
	# Работает в фоне (и досчитывается за время отсутствия игрока), готовое уходит
	# в выходной лоток на 4 слота, откуда забирается кнопкой «Забрать всё».
	signal state_changed()
	signal open_ui_requested(station)

	const OUT_SLOTS: int = 4
	const RECIPES: Array[Dictionary] = [
		{
			"id": "bio_ration",
			"title": "Сухпаёк ×2 (Био-синтез)",
			"out_item_id": "ration",
			"out_count": 2,
			"duration": 4.0,
			"ingredients": [
				{"item_id": "mite_legs", "name": "Лапки клеща", "count": 1},
				{"item_id": "ore_vyaznik", "name": "Вязник", "count": 1},
			],
		},
		{
			"id": "chem_ration",
			"title": "Сухпаёк ×1 (Хим-синтез)",
			"out_item_id": "ration",
			"out_count": 1,
			"duration": 5.0,
			"ingredients": [
				{"item_id": "ore_vyaznik", "name": "Вязник", "count": 2},
				{"item_id": "ore_lumit", "name": "Люмит", "count": 1},
			],
		},
		{
			"id": "water_condense",
			"title": "Фляга воды ×2 (Конденсатор)",
			"out_item_id": "water_pack",
			"out_count": 2,
			"duration": 3.0,
			"ingredients": [
				{"item_id": "ore_korit", "name": "Корит", "count": 1},
				{"item_id": "ore_lumit", "name": "Люмит", "count": 1},
			],
		},
	]

	var output_slots: Array[Dictionary] = []
	var active_recipe_id: String = ""
	var progress: float = 0.0
	var duration: float = 0.0
	var _last_emit_ms: int = 0

	func _init() -> void:
		station_id = "ration_fab"
		display_name = "Синтезатор пайков и воды"
		box_size = Vector3(1.4, 1.25, 1.0)
		box_color = Color(0.24, 0.48, 0.34)
		output_slots.resize(OUT_SLOTS)
		for i in range(OUT_SLOTS):
			output_slots[i] = {"item": null, "count": 0, "meta": {}}

	func _process(delta: float) -> void:
		if Net.mode == Net.MODE_CLIENT:
			return
		if active_recipe_id == "":
			_refresh_indicator()
			return
		progress += delta
		if progress >= duration:
			_finish_active_recipe()
		var now_ms: int = Time.get_ticks_msec()
		if now_ms - _last_emit_ms >= 200:
			_last_emit_ms = now_ms
			state_changed.emit()
		_refresh_indicator()

	func get_recipe_list() -> Array[Dictionary]:
		return RECIPES

	func get_progress_ratio() -> float:
		if active_recipe_id == "":
			return 0.0
		return clampf(progress / maxf(duration, 0.01), 0.0, 1.0)

	func start_recipe(recipe_id: String, inv: InventoryComponent, chest: BaseStationsImpl.BaseChest) -> bool:
		if active_recipe_id != "":
			return false
		var rec: Dictionary = _find_recipe(recipe_id)
		if rec.is_empty():
			return false
		for ing in rec["ingredients"]:
			if CraftRecipes.count_item_available(str(ing["item_id"]), inv, chest) < int(ing["count"]):
				return false
		for ing in rec["ingredients"]:
			CraftRecipes.consume_item(str(ing["item_id"]), int(ing["count"]), inv, chest)
		active_recipe_id = recipe_id
		progress = 0.0
		duration = float(rec["duration"])
		state_changed.emit()
		return true

	func has_ready_output() -> bool:
		for s in output_slots:
			if s.get("item") != null:
				return true
		return false

	func take_all_output(inv: InventoryComponent) -> int:
		if inv == null:
			return 0
		var moved: int = 0
		for i in range(OUT_SLOTS):
			var sd: Dictionary = output_slots[i]
			var it: ItemData = sd.get("item") as ItemData
			if it == null:
				continue
			var cnt: int = int(sd.get("count", 1))
			var left: int = inv.add_item(it, cnt, (sd.get("meta", {}) as Dictionary).duplicate(true))
			moved += cnt - left
			if left <= 0:
				output_slots[i] = {"item": null, "count": 0, "meta": {}}
			else:
				sd["count"] = left
		if moved > 0:
			state_changed.emit()
		return moved

	func _finish_active_recipe() -> void:
		var rec: Dictionary = _find_recipe(active_recipe_id)
		active_recipe_id = ""
		progress = 0.0
		duration = 0.0
		if rec.is_empty():
			return
		var db: Node = get_node_or_null("/root/GameDB")
		if db == null:
			return
		var it: ItemData = db.call("make_item_data", str(rec["out_item_id"])) as ItemData
		if it != null:
			_put_in_output(it, int(rec["out_count"]))
		state_changed.emit()

	func _put_in_output(it: ItemData, amount: int) -> void:
		var rem: int = amount
		for i in range(OUT_SLOTS):
			var sd: Dictionary = output_slots[i]
			if sd.get("item") != null and (sd["item"] as ItemData).id == it.id:
				var space: int = it.max_stack - int(sd.get("count", 0))
				var add: int = mini(rem, space)
				sd["count"] = int(sd.get("count", 0)) + add
				rem -= add
				if rem <= 0:
					return
		for i in range(OUT_SLOTS):
			if output_slots[i].get("item") == null:
				var add: int = mini(rem, it.max_stack)
				output_slots[i] = {"item": it, "count": add, "meta": {}}
				rem -= add
				if rem <= 0:
					return

	func _find_recipe(recipe_id: String) -> Dictionary:
		for r in RECIPES:
			if str(r["id"]) == recipe_id:
				return r
		return {}

	func _get_status_suffix() -> String:
		if active_recipe_id != "":
			return "Синтез %d%%" % roundi(get_progress_ratio() * 100.0)
		return "Готово к выдаче" if has_ready_output() else "Ожидает заказ"

	func _on_interact(_player: Node) -> void:
		open_ui_requested.emit(self)

	# ─── Интерфейс контейнера: только выходной лоток, класть внутрь нельзя ───
	func get_loot_slot_count() -> int:
		return OUT_SLOTS

	func get_loot_slot(idx: int) -> Dictionary:
		if idx < 0 or idx >= OUT_SLOTS:
			return {"item": null, "count": 0, "meta": {}}
		return output_slots[idx]

	func set_loot_slot(idx: int, sd: Dictionary) -> void:
		if idx < 0 or idx >= OUT_SLOTS:
			return
		output_slots[idx] = sd
		state_changed.emit()

	func can_accept_loot_slot(_idx: int, item: ItemData) -> bool:
		return item == null

	func _refresh_indicator() -> void:
		if _indicator_mat == null:
			return
		if active_recipe_id != "":
			var pulse: float = 0.65 + 0.35 * sin(Time.get_ticks_msec() * 0.01)
			_indicator_mat.emission = Color(0.32, 0.95, 0.45)
			_indicator_mat.emission_energy_multiplier = 2.8 * pulse
		else:
			_indicator_mat.emission = Color(0.30, 0.92, 0.95) if has_ready_output() else Color(0.22, 0.55, 0.32)
			_indicator_mat.emission_energy_multiplier = 2.2 if has_ready_output() else 0.9

	func get_save_data() -> Dictionary:
		return {
			"active_recipe_id": active_recipe_id,
			"progress": progress,
			"duration": duration,
			"output_slots": SaveManager.serialize_slot_array(output_slots),
			"saved_at_unix": Time.get_unix_time_from_system(),
		}

	func load_save_data(d: Dictionary) -> void:
		active_recipe_id = str(d.get("active_recipe_id", ""))
		progress = float(d.get("progress", 0.0))
		duration = float(d.get("duration", 0.0))
		output_slots = SaveManager.deserialize_slot_array(d.get("output_slots", []), OUT_SLOTS)
		if active_recipe_id != "" and d.has("saved_at_unix"):
			var elapsed: float = clampf(Time.get_unix_time_from_system() - float(d["saved_at_unix"]), 0.0, 3600.0)
			if elapsed >= maxf(duration - progress, 0.0):
				progress = duration
				_finish_active_recipe()
		state_changed.emit()


class SolarArrayStation extends BaseStation:
	# Наружный фотомассив: пассивно заряжает батареи в 2 слотах без топлива.
	signal state_changed()
	signal open_ui_requested(station)

	const CHARGE_SLOTS: int = 2
	const CHARGE_PER_SEC: float = 1.2

	var slots: Array[Dictionary] = []

	func _init() -> void:
		station_id = "solar_array"
		display_name = "Фотомассив"
		box_size = Vector3(2.6, 0.45, 1.6)
		box_color = Color(0.20, 0.30, 0.55)
		slots.resize(CHARGE_SLOTS)
		for i in range(CHARGE_SLOTS):
			slots[i] = {"item": null, "count": 0, "meta": {}}

	func _process(delta: float) -> void:
		if Net.mode == Net.MODE_CLIENT:
			return
		var working: bool = false
		for i in range(CHARGE_SLOTS):
			var sd: Dictionary = slots[i]
			var it: ItemData = sd.get("item") as ItemData
			if it == null:
				continue
			if it.item_type != ItemData.ItemType.BATTERY and it.item_type != ItemData.ItemType.LASER_PISTOL and it.item_type != ItemData.ItemType.FLAMETHROWER:
				continue
			var meta: Dictionary = sd.get("meta", {})
			var ch: float = float(meta.get("charge", 0.0))
			var max_ch: float = float(meta.get("max_charge", it.max_charge))
			if ch >= max_ch - 0.05:
				continue
			meta["charge"] = minf(max_ch, ch + CHARGE_PER_SEC * delta)
			sd["meta"] = meta
			working = true
		if _indicator_mat != null:
			_indicator_mat.emission_energy_multiplier = 2.6 if working else 0.9

	func _on_interact(_player: Node) -> void:
		open_ui_requested.emit(self)

	func get_loot_slot_count() -> int:
		return CHARGE_SLOTS

	func get_loot_slot(idx: int) -> Dictionary:
		if idx < 0 or idx >= CHARGE_SLOTS:
			return {"item": null, "count": 0, "meta": {}}
		return slots[idx]

	func set_loot_slot(idx: int, sd: Dictionary) -> void:
		if idx < 0 or idx >= CHARGE_SLOTS:
			return
		slots[idx] = sd
		state_changed.emit()

	func can_accept_loot_slot(_idx: int, item: ItemData) -> bool:
		if item == null:
			return true
		return item.item_type == ItemData.ItemType.BATTERY 			or item.item_type == ItemData.ItemType.LASER_PISTOL 			or item.item_type == ItemData.ItemType.FLAMETHROWER

	func get_save_data() -> Dictionary:
		return {"slots": SaveManager.serialize_slot_array(slots)}

	func load_save_data(d: Dictionary) -> void:
		slots = SaveManager.deserialize_slot_array(d.get("slots", []), CHARGE_SLOTS)
		state_changed.emit()


class WaterPurifierStation extends BaseStation:
	func _init() -> void:
		station_id = "water_purifier"
		display_name = "Очиститель воды"
		box_size = Vector3(1.2, 1.3, 1.2)
		box_color = Color(0.20, 0.45, 0.85)

	func _on_interact(player: Node) -> void:
		var inv: InventoryComponent = player.get("inventory") as InventoryComponent
		var surv: SuitSurvivalComponent = player.get("survival") as SuitSurvivalComponent
		if surv:
			surv.restore_food_water(0.0, 35.0)
		if inv == null:
			return
		var water := ItemData.new()
		water.id = "water_pack"
		water.display_name = "Фляга воды"
		water.item_type = ItemData.ItemType.WATER_PACK
		water.max_stack = 8
		water.icon_color = Color(0.3, 0.6, 0.9)
		water.short_label = "H2O"
		water.weight = 0.35
		water.short_description = "Герметичный пакет очищенной воды."
		water.detailed_description = "Восстанавливает +50 гидратации, предотвращая обезвоживание в глубоких шахтах."
		water.usage_hint = "ПКМ → «Выпить» или ЛКМ из хотбара."
		var rem: int = inv.add_item(water, 2, {})
		if player.has_signal("status_message"):
			if rem < 2:
				player.status_message.emit("Вода очищена и добавлена в рюкзак (%d шт.)!" % (2 - rem), 1.8)
			else:
				player.status_message.emit("Жажда утолена, но в рюкзаке нет места под фляги!", 1.8)


class DrillElevatorPad extends BaseStation:
	@export var min_level: int = 1
	@export var max_level: int = 5
	@export var depth_per_level: float = 35.0

	var selected_level: int = 1
	var player_on_pad: bool = false
	var _pad_area: Area3D
	var _pad_visuals: ElevatorPadVisuals

	signal level_selected_changed(level: int, depth_meters: float)
	signal descend_requested(target_level: int)
	signal return_to_base_requested()

	func _init() -> void:
		station_id = "drill_elevator"
		display_name = "Бур-лифт"
		box_size = Vector3(2.8, 0.25, 2.8)
		box_color = Color(0.82, 0.65, 0.16)

	# Общая модель площадки для базы и шахты.
	func _build_placeholder_visuals() -> void:
		var col := CollisionShape3D.new()
		var shape := BoxShape3D.new()
		shape.size = box_size
		col.shape = shape
		col.position.y = box_size.y * 0.5
		add_child(col)

		_pad_visuals = ElevatorPadVisuals.new()
		_pad_visuals.name = "PadVisuals"
		_pad_visuals.setup(false)
		_pad_visuals.position = Vector3(0.0, 0.11, 0.0)
		add_child(_pad_visuals)

	func _ready() -> void:
		super._ready()
		_pad_area = Area3D.new()
		_pad_area.name = "PadZone"
		_pad_area.collision_layer = 0
		_pad_area.collision_mask = 4  # Layer 3: Player (в player.tscn collision_layer = 4)
		var col := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(2.3, 1.6, 2.3)
		col.shape = box
		col.position.y = 0.9
		_pad_area.add_child(col)
		add_child(_pad_area)
		_pad_area.body_entered.connect(_on_body_entered)
		_pad_area.body_exited.connect(_on_body_exited)

	func get_depth_meters() -> float:
		return float(selected_level) * depth_per_level

	func step_level(delta_lvl: int) -> void:
		selected_level = clampi(selected_level + delta_lvl, min_level, max_level)
		_update_label()
		level_selected_changed.emit(selected_level, get_depth_meters())

	func _get_status_suffix() -> String:
		var stand_txt: String = "ИГРОК НА ПЛОЩАДКЕ" if player_on_pad else "Встаньте на площадку"
		return "Ур. %d | Глубина %.0f м\n%s" % [selected_level, get_depth_meters(), stand_txt]

	func _on_interact(player: Node) -> void:
		level_selected_changed.emit(selected_level, get_depth_meters())
		if player.has_signal("status_message"):
			player.status_message.emit("Выбран уровень %d (%.0f м). Нажмите «Спуск» на панели." % [selected_level, get_depth_meters()], 2.0)

	func _on_body_entered(body: Node) -> void:
		if body is CharacterBody3D:
			player_on_pad = true
			_update_label()
			level_selected_changed.emit(selected_level, get_depth_meters())

	func _on_body_exited(body: Node) -> void:
		if body is CharacterBody3D:
			player_on_pad = false
			_update_label()
			level_selected_changed.emit(selected_level, get_depth_meters())


class OreSorterStation extends BaseStation:
	# Слоты 0..1: входные канистры руды | Слоты 2..9: выходная очищенная руда (8 ячеек)
	const INPUT_SLOTS: int = 2
	const OUTPUT_SLOTS: int = 8
	const TOTAL_SLOTS: int = INPUT_SLOTS + OUTPUT_SLOTS

	var slots: Array[Dictionary] = []
	var is_running: bool = false
	var sort_speed: float = 12.0  # единиц руды в секунду
	var _accum: Dictionary = {}   # дробные остатки по mat_id

	signal loot_changed()
	signal state_changed()
	signal open_ui_requested(sorter: OreSorterStation)

	func _init() -> void:
		station_id = "ore_sorter"
		display_name = "Рудный сортировщик"
		box_size = Vector3(1.6, 1.3, 1.2)
		box_color = Color(0.24, 0.56, 0.62)
		slots.resize(TOTAL_SLOTS)
		for i in TOTAL_SLOTS:
			slots[i] = {"item": null, "count": 0, "meta": {}}

	func _get_status_suffix() -> String:
		return "[РАБОТАЕТ]" if is_running else "[ОСТАНОВЛЕН]"

	func _on_interact(_player: Node) -> void:
		open_ui_requested.emit(self)

	func toggle_running() -> void:
		is_running = not is_running
		_update_label()
		state_changed.emit()

	func get_loot_slot_count() -> int:
		return TOTAL_SLOTS

	func get_loot_slot(idx: int) -> Dictionary:
		if idx < 0 or idx >= TOTAL_SLOTS:
			return {"item": null, "count": 0, "meta": {}}
		return slots[idx]

	func set_loot_slot(idx: int, sd: Dictionary) -> void:
		if idx < 0 or idx >= TOTAL_SLOTS:
			return
		slots[idx] = sd
		loot_changed.emit()

	func can_accept_loot_slot(idx: int, item: ItemData) -> bool:
		if item == null:
			return true
		if idx < INPUT_SLOTS:
			return item.item_type == ItemData.ItemType.ORE_CANISTER
		return false  # в выходные ячейки вручную класть нельзя

	func _process(delta: float) -> void:
		if Net.mode == Net.MODE_CLIENT:
			return
		if not is_running:
			return

		var processed_any: bool = false
		var budget: float = sort_speed * delta

		for i in range(INPUT_SLOTS):
			var sd: Dictionary = slots[i]
			var item: ItemData = sd.get("item") as ItemData
			if item == null or item.item_type != ItemData.ItemType.ORE_CANISTER:
				continue
			var meta: Dictionary = sd.get("meta", {}) as Dictionary
			var ores: Dictionary = meta.get("ores", {}) as Dictionary
			if ores.is_empty():
				continue

			for raw_k in ores.keys():
				var amt: float = float(ores[raw_k])
				if amt <= 0.001:
					ores.erase(raw_k)
					continue
				var mat_id: int = int(raw_k)
				var take: float = minf(amt, budget)
				if not _can_fit_output_ore(mat_id):
					continue

				ores[raw_k] = amt - take
				if float(ores[raw_k]) <= 0.01:
					ores.erase(raw_k)

				meta["total"] = maxf(0.0, float(meta.get("total", 0.0)) - take)
				budget -= take
				processed_any = true

				_accum[mat_id] = float(_accum.get(mat_id, 0.0)) + take
				var whole: int = int(floor(_accum[mat_id]))
				if whole > 0:
					_accum[mat_id] = float(_accum[mat_id]) - float(whole)
					var unplaced: int = _add_to_output(mat_id, whole)
					if unplaced > 0:
						# Возвращаем не поместившуюся руду обратно в канистру
						ores[raw_k] = float(ores.get(raw_k, 0.0)) + float(unplaced)
						meta["total"] = float(meta.get("total", 0.0)) + float(unplaced)

				if budget <= 0.001:
					break
			if budget <= 0.001:
				break

		if processed_any:
			loot_changed.emit()
		else:
			# Все канистры пусты или выход заполнен — авто-стоп
			is_running = false
			_update_label()
			state_changed.emit()

	func _has_input_ore() -> bool:
		for i in range(INPUT_SLOTS):
			var sd: Dictionary = slots[i]
			var item: ItemData = sd.get("item") as ItemData
			if item == null or item.item_type != ItemData.ItemType.ORE_CANISTER:
				continue
			var ores: Dictionary = (sd.get("meta", {}) as Dictionary).get("ores", {}) as Dictionary
			for k in ores.keys():
				if float(ores[k]) > 0.001:
					return true
		return false

	func _can_fit_output_ore(mat_id: int) -> bool:
		var ore_item: ItemData = OreCatalog.make_ore_item(mat_id)
		for i in range(INPUT_SLOTS, TOTAL_SLOTS):
			var s: Dictionary = slots[i]
			if s.get("item") == null:
				return true
			var it: ItemData = s["item"] as ItemData
			if it.id == ore_item.id and int(s.get("count", 0)) < it.max_stack:
				return true
		return false

	func _add_to_output(mat_id: int, count: int) -> int:
		var ore_item: ItemData = OreCatalog.make_ore_item(mat_id)
		var left: int = count
		for i in range(INPUT_SLOTS, TOTAL_SLOTS):
			var s: Dictionary = slots[i]
			if s.get("item") != null and (s["item"] as ItemData).id == ore_item.id:
				var cur: int = int(s.get("count", 0))
				var space: int = ore_item.max_stack - cur
				if space > 0:
					var add_n: int = mini(space, left)
					s["count"] = cur + add_n
					left -= add_n
					if left <= 0:
						return 0
		for i in range(INPUT_SLOTS, TOTAL_SLOTS):
			if slots[i].get("item") == null:
				var put_n: int = mini(ore_item.max_stack, left)
				slots[i] = {"item": ore_item, "count": put_n, "meta": {}}
				left -= put_n
				if left <= 0:
					return 0
		return left

	func get_save_data() -> Dictionary:
		var acc_str: Dictionary = {}
		for k in _accum.keys():
			acc_str[str(k)] = float(_accum[k])
		return {
			"slots": SaveManager.serialize_slot_array(slots),
			"is_running": is_running,
			"accum": acc_str,
			"saved_at_unix": Time.get_unix_time_from_system(),
		}

	func load_save_data(d: Dictionary) -> void:
		slots = SaveManager.deserialize_slot_array(d.get("slots", []), TOTAL_SLOTS)
		is_running = bool(d.get("is_running", false))
		_accum.clear()
		var acc_raw: Dictionary = d.get("accum", {})
		for k in acc_raw.keys():
			_accum[int(k)] = float(acc_raw[k])

		# Досчитываем переработку руды за время отсутствия игрока на базе
		if Net.mode != Net.MODE_CLIENT and is_running and d.has("saved_at_unix"):
			var elapsed: float = clampf(Time.get_unix_time_from_system() - float(d["saved_at_unix"]), 0.0, 3600.0)
			var step: float = 1.0
			while elapsed > 0.0 and is_running:
				var dt: float = minf(step, elapsed)
				_process(dt)
				elapsed -= dt
			# Досчёт мог опустошить канистру на последнем шаге — не ждём кадра, стопим сразу
			if is_running and not _has_input_ore():
				is_running = false

		_update_label()
		loot_changed.emit()
		state_changed.emit()


class WorkbenchStation extends BaseStation:
	# Универсальный Верстак: крафт, ремонт, улучшения + фоновые процессы
	# (заправка O2 с ускорением рудой 1 тира и медленный сбор росы).
	# Слоты: 0..1 = баллоны O2 | 2 = руда-ускоритель | 3..6 = выходной лоток | 7 = ячейка ремонта.
	signal state_changed()
	signal open_ui_requested(station: WorkbenchStation)

	const O2_SLOTS: int = 2
	const BOOST_SLOT_IDX: int = 2
	const OUT_START_IDX: int = 3
	const OUT_SLOTS: int = 4
	const REPAIR_SLOT_IDX: int = 7
	const BAT_SLOTS_START: int = 8
	const BAT_SLOTS: int = 2
	const BAT_BOOST_IDX: int = 10
	const TOTAL_SLOTS: int = 11
	var quick_transfer_tab: String = ""

	var slots: Array[Dictionary] = []
	var boost_o2_left: float = 0.0
	var boost_bat_left: float = 0.0
	var dew_queue: int = 0
	var dew_progress: float = 0.0

	var _was_working: bool = false
	var _last_emit_ms: int = 0

	func _init() -> void:
		station_id = "workbench"
		display_name = "Универсальный Верстак"
		box_size = Vector3(1.8, 1.2, 1.1)
		box_color = Color(0.28, 0.62, 0.38)
		slots.resize(TOTAL_SLOTS)
		for i in range(TOTAL_SLOTS):
			slots[i] = {"item": null, "count": 0, "meta": {}}

	func _cfg_dew() -> Dictionary:
		var db: Node = get_node_or_null("/root/GameDB")
		if db != null and "recipes_db" in db:
			var wp: Dictionary = db.recipes_db.get("workbench_processes", {})
			if wp.has("dew_collection"):
				return wp["dew_collection"] as Dictionary
		return {"duration_sec": 50.0, "max_queue": 3, "out_count": 1, "out_item_id": "water_pack"}

	func _cfg_o2() -> Dictionary:
		var db: Node = get_node_or_null("/root/GameDB")
		if db != null and "recipes_db" in db:
			var wp: Dictionary = db.recipes_db.get("workbench_processes", {})
			if wp.has("o2_refill"):
				return wp["o2_refill"] as Dictionary
		return {"base_rate_per_sec": 4.0, "boost_rate_per_sec": 18.0, "boost_ores": ["ore_korit", "ore_vyaznik"], "boost_o2_per_ore": 100.0}

	func _cfg_battery() -> Dictionary:
		var db: Node = get_node_or_null("/root/GameDB")
		if db != null and "recipes_db" in db:
			var wp: Dictionary = db.recipes_db.get("workbench_processes", {})
			if wp.has("battery_recharge"):
				return wp["battery_recharge"] as Dictionary
		return {"base_rate_per_sec": 1.5, "boost_rate_per_sec": 18.0, "boost_bat_per_ore": 100.0, "boost_ores": ["ore_lumit"]}

	func _process(delta: float) -> void:
		if Net.mode == Net.MODE_CLIENT:
			return
		var working: bool = _step_processes(delta)
		var now_ms: int = Time.get_ticks_msec()
		if working and now_ms - _last_emit_ms >= 200:
			_last_emit_ms = now_ms
			state_changed.emit()
		if working != _was_working:
			_was_working = working
			state_changed.emit()
		_refresh_indicator(working)
		_update_label()

	func _step_processes(delta: float) -> bool:
		var working: bool = false

		# 1. Медленный сбор росы
		var dew_cfg: Dictionary = _cfg_dew()
		var dew_dur: float = maxf(float(dew_cfg.get("duration_sec", 50.0)), 0.1)
		var dew_item_id: String = str(dew_cfg.get("out_item_id", "water_pack"))
		if dew_queue > 0 and _can_fit_output(dew_item_id):
			dew_progress += delta
			working = true
			while dew_queue > 0 and dew_progress >= dew_dur:
				if not _can_fit_output(dew_item_id):
					dew_progress = dew_dur
					break
				dew_progress -= dew_dur
				dew_queue -= 1
				_spawn_output_item(dew_item_id, int(dew_cfg.get("out_count", 1)))
			if dew_queue <= 0:
				dew_progress = 0.0

		# 2. Заправка баллонов O2 (базовая 4 ед/с, с рудой 1 тира — 18 ед/с)
		var o2_cfg: Dictionary = _cfg_o2()
		var base_rate: float = float(o2_cfg.get("base_rate_per_sec", 4.0))
		var boost_rate: float = float(o2_cfg.get("boost_rate_per_sec", 18.0))
		var per_ore: float = float(o2_cfg.get("boost_o2_per_ore", 100.0))

		for i in range(O2_SLOTS):
			var sd: Dictionary = slots[i]
			var it: ItemData = sd.get("item") as ItemData
			if it == null or it.item_type != ItemData.ItemType.O2_TANK:
				continue
			var meta: Dictionary = sd.get("meta", {})
			var ch: float = float(meta.get("charge", 0.0))
			var max_ch: float = _max_charge_of(sd)
			if ch >= max_ch - 0.05:
				continue
			if boost_o2_left <= 0.01 and _consume_one_boost_ore():
				boost_o2_left += per_ore
			var boosted: bool = boost_o2_left > 0.01
			var rate: float = boost_rate if boosted else base_rate
			var add: float = minf(rate * delta, max_ch - ch)
			if add <= 0.0:
				continue
			meta["charge"] = ch + add
			sd["meta"] = meta
			if boosted:
				boost_o2_left = maxf(0.0, boost_o2_left - add)
			working = true

		# 3. Зарядка аккумуляторов (пассивно медленно, с Люмитом — быстро)
		if _tick_battery_recharge(delta):
			working = true

		return working

	# Шаг зарядки аккумуляторов (слоты BAT_SLOTS_START..+BAT_SLOTS).
	# Возвращает true, если хотя бы один аккумулятор заряжался.
	func _tick_battery_recharge(dt: float) -> bool:
		var cfg: Dictionary = _cfg_battery()
		var base_rate: float = float(cfg.get("base_rate_per_sec", 1.5))
		var boost_rate: float = float(cfg.get("boost_rate_per_sec", 18.0))
		var per_ore: float = float(cfg.get("boost_bat_per_ore", 100.0))
		var charged: bool = false
		for i in range(BAT_SLOTS):
			var sd: Dictionary = slots[BAT_SLOTS_START + i]
			var it: ItemData = sd.get("item") as ItemData
			if it == null or it.item_type != ItemData.ItemType.BATTERY:
				continue
			var meta: Dictionary = sd.get("meta", {})
			var ch: float = float(meta.get("charge", 0.0))
			var max_ch: float = _max_charge_of(sd)
			if ch >= max_ch - 0.05:
				continue
			if boost_bat_left <= 0.01 and _consume_one_boost_bat_ore(cfg):
				boost_bat_left += per_ore
			var boosted: bool = boost_bat_left > 0.01
			var rate: float = boost_rate if boosted else base_rate
			var add: float = minf(rate * dt, max_ch - ch)
			if boosted:
				add = minf(add, boost_bat_left)
			if add <= 0.0:
				continue
			meta["charge"] = ch + add
			sd["meta"] = meta
			if boosted:
				boost_bat_left = maxf(0.0, boost_bat_left - add)
			charged = true
		return charged

	func _consume_one_boost_bat_ore(cfg: Dictionary) -> bool:
		var bs: Dictionary = slots[BAT_BOOST_IDX]
		var it: ItemData = bs.get("item") as ItemData
		if it == null or int(bs.get("count", 0)) <= 0:
			return false
		var allowed: Array = cfg.get("boost_ores", ["ore_lumit"])
		if not allowed.has(it.id):
			return false
		bs["count"] = int(bs["count"]) - 1
		if int(bs["count"]) <= 0:
			slots[BAT_BOOST_IDX] = {"item": null, "count": 0, "meta": {}}
		return true

	func _max_charge_of(sd: Dictionary) -> float:
		var meta: Dictionary = sd.get("meta", {})
		var mx: float = float(meta.get("max_charge", 0.0))
		if mx > 0.0:
			return mx
		var it: ItemData = sd.get("item") as ItemData
		if it != null and it.max_charge > 0.0:
			return it.max_charge
		return 100.0

	func start_dew_collection() -> bool:
		var max_q: int = int(_cfg_dew().get("max_queue", 3))
		if dew_queue >= max_q:
			return false
		dew_queue += 1
		state_changed.emit()
		return true

	func get_dew_max_queue() -> int:
		return int(_cfg_dew().get("max_queue", 3))

	func get_dew_duration() -> float:
		return maxf(float(_cfg_dew().get("duration_sec", 50.0)), 0.1)

	func get_dew_ratio() -> float:
		if dew_queue <= 0:
			return 0.0
		return clampf(dew_progress / get_dew_duration(), 0.0, 1.0)

	func is_o2_boosted() -> bool:
		if boost_o2_left > 0.01:
			return true
		var bs: Dictionary = slots[BOOST_SLOT_IDX]
		return bs.get("item") != null and int(bs.get("count", 0)) > 0

	func has_ready_output() -> bool:
		for i in range(OUT_START_IDX, OUT_START_IDX + OUT_SLOTS):
			if slots[i].get("item") != null:
				return true
		return false

	func get_active_process_count() -> int:
		var n: int = 0
		if dew_queue > 0:
			n += 1
		for i in range(O2_SLOTS):
			var sd: Dictionary = slots[i]
			var it: ItemData = sd.get("item") as ItemData
			if it != null and it.item_type == ItemData.ItemType.O2_TANK:
				var m: Dictionary = sd.get("meta", {})
				if float(m.get("charge", 0.0)) < _max_charge_of(sd) - 0.05:
					n += 1
		for i in range(OUT_START_IDX, OUT_START_IDX + OUT_SLOTS):
			if slots[i].get("item") != null:
				n += 1
		for i in range(BAT_SLOTS_START, BAT_SLOTS_START + BAT_SLOTS):
			var bsd: Dictionary = slots[i]
			var bit: ItemData = bsd.get("item") as ItemData
			if bit != null and bit.item_type == ItemData.ItemType.BATTERY:
				if float((bsd.get("meta", {}) as Dictionary).get("charge", 0.0)) < _max_charge_of(bsd) - 0.05:
					n += 1
		return n

	func take_all_output(inv: InventoryComponent) -> int:
		if inv == null:
			return 0
		var moved: int = 0
		for i in range(OUT_START_IDX, OUT_START_IDX + OUT_SLOTS):
			var sd: Dictionary = slots[i]
			var it: ItemData = sd.get("item") as ItemData
			if it == null:
				continue
			var cnt: int = int(sd.get("count", 1))
			var left: int = inv.add_item(it, cnt, (sd.get("meta", {}) as Dictionary).duplicate(true))
			moved += cnt - left
			if left <= 0:
				slots[i] = {"item": null, "count": 0, "meta": {}}
			else:
				sd["count"] = left
		if moved > 0:
			state_changed.emit()
		return moved

	func _consume_one_boost_ore() -> bool:
		var bs: Dictionary = slots[BOOST_SLOT_IDX]
		var it: ItemData = bs.get("item") as ItemData
		if it == null or int(bs.get("count", 0)) <= 0:
			return false
		var allowed: Array = _cfg_o2().get("boost_ores", ["ore_korit", "ore_vyaznik"])
		if not allowed.has(it.id):
			return false
		bs["count"] = int(bs["count"]) - 1
		if int(bs["count"]) <= 0:
			slots[BOOST_SLOT_IDX] = {"item": null, "count": 0, "meta": {}}
		return true

	func _can_fit_output(item_id: String) -> bool:
		for i in range(OUT_START_IDX, OUT_START_IDX + OUT_SLOTS):
			var s: Dictionary = slots[i]
			if s.get("item") == null:
				return true
			var it: ItemData = s["item"] as ItemData
			if it.id == item_id and int(s.get("count", 0)) < it.max_stack:
				return true
		return false

	func _spawn_output_item(item_id: String, amount: int) -> void:
		var it: ItemData = null
		var db: Node = get_node_or_null("/root/GameDB")
		if db != null:
			it = db.call("make_item_data", item_id) as ItemData
		if it == null:
			it = ItemData.new()
			it.id = item_id
			it.display_name = "Фляга воды"
			it.item_type = ItemData.ItemType.WATER_PACK
			it.max_stack = 8
			it.short_label = "H2O"
			it.icon_color = Color(0.3, 0.6, 0.9)
		var rem: int = amount
		for i in range(OUT_START_IDX, OUT_START_IDX + OUT_SLOTS):
			var s: Dictionary = slots[i]
			if s.get("item") != null and (s["item"] as ItemData).id == it.id:
				var add: int = mini(rem, it.max_stack - int(s.get("count", 0)))
				if add > 0:
					s["count"] = int(s.get("count", 0)) + add
					rem -= add
					if rem <= 0:
						return
		for i in range(OUT_START_IDX, OUT_START_IDX + OUT_SLOTS):
			if slots[i].get("item") == null:
				var add: int = mini(rem, it.max_stack)
				slots[i] = {"item": it, "count": add, "meta": {}}
				rem -= add
				if rem <= 0:
					return

	func _on_interact(_player: Node) -> void:
		open_ui_requested.emit(self)

	func _get_status_suffix() -> String:
		var n: int = get_active_process_count()
		return ("Процессов: %d" % n) if n > 0 else "Готов"

	# ─── Интерфейс контейнера для InventorySlotUI ───
	func get_loot_slot_count() -> int:
		return TOTAL_SLOTS

	func get_loot_slot(idx: int) -> Dictionary:
		if idx < 0 or idx >= TOTAL_SLOTS:
			return {"item": null, "count": 0, "meta": {}}
		return slots[idx]

	func set_loot_slot(idx: int, sd: Dictionary) -> void:
		if idx < 0 or idx >= TOTAL_SLOTS:
			return
		slots[idx] = sd
		state_changed.emit()

	func can_accept_loot_slot(idx: int, item: ItemData) -> bool:
		if item == null:
			return true
		if idx < O2_SLOTS:
			return item.item_type == ItemData.ItemType.O2_TANK
		if idx == BOOST_SLOT_IDX:
			var allowed: Array = _cfg_o2().get("boost_ores", ["ore_korit", "ore_vyaznik"])
			return allowed.has(item.id)
		if idx == REPAIR_SLOT_IDX:
			return item.item_type != null and InventoryComponent.has_durability_type(item.item_type)
		if idx >= BAT_SLOTS_START and idx < BAT_SLOTS_START + BAT_SLOTS:
			return item.item_type == ItemData.ItemType.BATTERY
		if idx == BAT_BOOST_IDX:
			var allowed_b: Array = _cfg_battery().get("boost_ores", ["ore_lumit"])
			return allowed_b.has(item.id)
		return false  # выходной лоток только на выдачу

	func get_quick_transfer_slot(item: ItemData) -> int:
		var candidates: Array[int] = []
		match quick_transfer_tab:
			"O2Tab":
				if item.item_type == ItemData.ItemType.O2_TANK:
					candidates.assign(range(O2_SLOTS))
				elif item.item_type == ItemData.ItemType.BATTERY:
					candidates.assign(range(BAT_SLOTS_START, BAT_SLOTS_START + BAT_SLOTS))
				else:
					candidates.assign([BOOST_SLOT_IDX, BAT_BOOST_IDX])
			"RepairTab": candidates.assign([REPAIR_SLOT_IDX])
		for idx in candidates:
			if can_accept_loot_slot(idx, item):
				var slot: Dictionary = slots[idx]
				var existing := slot.get("item") as ItemData
				if existing == null or (existing.id == item.id and item.max_stack > int(slot.get("count", 0))):
					return idx
		return -1

	# Ремонт предмета из ячейки REPAIR_SLOT_IDX: цена из InventoryComponent.get_repair_cost,
	# ресурсы списываются из инвентаря игрока и сундука базы.
	func repair_item_in_repair_slot(inv: InventoryComponent, chest: BaseStationsImpl.BaseChest) -> String:
		if inv == null:
			return ""
		var sd: Dictionary = slots[REPAIR_SLOT_IDX]
		var it: ItemData = sd.get("item") as ItemData
		if it == null:
			return "Положите предмет в ячейку ремонта"
		var cost: Array[Dictionary] = InventoryComponent.get_repair_cost(sd)
		if cost.is_empty():
			return "Ремонт предмета «%s» не требуется" % it.display_name
		for ing in cost:
			if CraftRecipes.count_item_available(str(ing["item_id"]), inv, chest) < int(ing["count"]):
				return "Недостаточно ресурсов для ремонта %s" % it.display_name
		for ing in cost:
			CraftRecipes.consume_item(str(ing["item_id"]), int(ing["count"]), inv, chest)
		InventoryComponent.restore_item_durability(sd)
		state_changed.emit()
		return "%s отремонтирован до %d%% прочности" % [
			it.display_name, roundi(InventoryComponent.get_durability_ratio(sd) * 100.0)
		]

	func _refresh_indicator(working: bool) -> void:
		if _indicator_mat == null:
			return
		if working:
			var pulse: float = 0.65 + 0.35 * sin(Time.get_ticks_msec() * 0.01)
			_indicator_mat.emission = Color(0.28, 0.92, 0.48)
			_indicator_mat.emission_energy_multiplier = 2.8 * pulse
		elif has_ready_output():
			_indicator_mat.emission = Color(0.25, 0.90, 1.0)
			_indicator_mat.emission_energy_multiplier = 2.2
		else:
			_indicator_mat.emission = Color(0.24, 0.62, 0.36)
			_indicator_mat.emission_energy_multiplier = 1.0

	func get_save_data() -> Dictionary:
		return {
			"slots": SaveManager.serialize_slot_array(slots),
			"boost_o2_left": boost_o2_left,
			"boost_bat_left": boost_bat_left,
			"dew_queue": dew_queue,
			"dew_progress": dew_progress,
			"saved_at_unix": Time.get_unix_time_from_system(),
		}

	func load_save_data(d: Dictionary) -> void:
		slots = SaveManager.deserialize_slot_array(d.get("slots", []), TOTAL_SLOTS)
		boost_o2_left = maxf(0.0, float(d.get("boost_o2_left", 0.0)))
		boost_bat_left = maxf(0.0, float(d.get("boost_bat_left", 0.0)))
		dew_queue = maxi(0, int(d.get("dew_queue", 0)))
		dew_progress = maxf(0.0, float(d.get("dew_progress", 0.0)))
		if Net.mode != Net.MODE_CLIENT and d.has("saved_at_unix"):
			var elapsed: float = clampf(Time.get_unix_time_from_system() - float(d["saved_at_unix"]), 0.0, 3600.0)
			var step: float = 1.0
			while elapsed > 0.0:
				var dt: float = minf(step, elapsed)
				if not _step_processes(dt):
					break
				elapsed -= dt
		state_changed.emit()

class SuitBenchStation extends WorkbenchStation:
	const MODEL := "res://assets/models/base/suit_bench/suit_bench.glb"
	const MODULES := "res://assets/models/base/suit_bench/suit_modules.glb"
	const PLAYER_MODEL := "res://assets/models/player/player.glb"
	const RING_SHADER = preload("res://shaders/suit_bench_ring.gdshader")
	const MODULE_NAMES := ["helmet_wide", "helmet_filter", "chest_sealant", "chest_plate",
		"back_recycler", "back_harness", "legs_soft", "legs_thermal"]
	var _animations: AnimationPlayer
	var _player: PlayerController
	var _hologram: Node3D
	var _ring: ShaderMaterial
	var _status: StandardMaterial3D
	var _sparks: GPUParticles3D
	var _steam: GPUParticles3D
	var _effect_fired := false
	var _pending_clip: StringName

	func bind_player(player: PlayerController) -> void:
		_player = player

	func _init() -> void:
		super()
		station_id = "suit_bench"
		display_name = GameDB.t("WB_SUIT_BENCH", "Стенд обслуживания")
		box_size = Vector3(2.37, 2.38, 1.45)
		box_color = Color(0.85, 0.38, 0.12)

	func _build_placeholder_visuals() -> void:
		var scene: PackedScene
		if DisplayServer.get_name() != "headless" and ResourceLoader.exists(MODEL):
			scene = load(MODEL) as PackedScene
		if scene == null:
			super._build_placeholder_visuals()
			return
		var shape := BoxShape3D.new()
		shape.size = box_size
		var collider := CollisionShape3D.new()
		collider.shape = shape
		collider.position.y = box_size.y * 0.5
		add_child(collider)
		var model := scene.instantiate()
		add_child(model)
		_animations = model.find_child("AnimationPlayer", true, false) as AnimationPlayer
		if _animations != null:
			_animations.animation_finished.connect(_on_animation_finished)
			_play_idle()
		_build_service_effects(model)
		if not ResourceLoader.exists(MODULES):
			return
		var modules := load(MODULES) as PackedScene
		if modules == null:
			return
		var props := modules.instantiate()
		for i in range(MODULE_NAMES.size()):
			var slot := model.find_child("RackSlot_%02d" % (i + 1), true, false) as Node3D
			var part := props.find_child("Mod_" + MODULE_NAMES[i], true, false) as Node3D
			if slot != null and part != null and model.find_child("Mod_" + MODULE_NAMES[i], true, false) == null:
				part.reparent(slot, false)
		props.free()

	func play_repair() -> void:
		_play_service(&"repair")

	func play_upgrade() -> void:
		_play_service(&"upgrade")

	func play_module(module_id: String) -> void:
		var index := MODULE_NAMES.find(module_id)
		if index < 0:
			return
		var clip := &"module_install" if index == 2 else StringName("module_install_%02d" % (index + 1))
		if _animations != null and not _animations.has_animation(clip):
			clip = &"module_install"
		_play_service(clip)

	func _play_service(clip: StringName) -> void:
		if _animations == null or not _animations.has_animation(clip):
			return
		if _service_active():
			_pending_clip = clip
			return
		_effect_fired = false
		_animations.play(clip)
		_animations.advance(0.0)

	func _service_active() -> bool:
		return _animations != null and _animations.is_playing() and _animations.current_animation != &"idle"

	func _play_idle() -> void:
		if _animations.has_animation(&"idle"):
			_animations.play(&"idle")

	func _on_animation_finished(clip: StringName) -> void:
		if clip == &"idle":
			_play_idle()
			return
		if _sparks != null:
			_sparks.emitting = false
		var next := _pending_clip
		_pending_clip = &""
		_play_idle()
		if not next.is_empty():
			_play_service(next)

	func _process(delta: float) -> void:
		super._process(delta)
		if _hologram == null and _ring == null and _status == null:
			return
		var active := _service_active()
		var nearby := is_instance_valid(_player) and _player.global_position.distance_squared_to(global_position) <= interact_range * interact_range
		if _hologram != null:
			_hologram.visible = nearby or active
		var color := Color(0.12, 0.95, 0.52)
		var pulse := false
		if active:
			color = Color(0.10, 0.65, 1.0)
		elif nearby and _player.survival:
			var suit := _player.survival
			if suit.breaches > 0 or suit.integrity < suit.max_integrity * 0.4:
				color = Color(1.0, 0.09, 0.04)
				pulse = true
			elif suit.integrity < suit.max_integrity:
				color = Color(1.0, 0.62, 0.11)
		if _ring != null:
			_ring.set_shader_parameter("status_color", color)
			_ring.set_shader_parameter("busy", active)
			_ring.set_shader_parameter("pulse", pulse)
		if _status != null:
			_status.emission = color
			_status.albedo_color = color
			_status.emission_energy_multiplier = 1.5 + 0.55 * sin(Time.get_ticks_msec() * 0.004) if pulse else 1.5
		if active and _animations.current_animation == &"repair":
			var phase := _animations.current_animation_position / maxf(_animations.current_animation_length, 0.01)
			if _sparks != null:
				_sparks.emitting = phase > 0.22 and phase < 0.65
			if phase > 0.62 and not _effect_fired:
				_effect_fired = true
				if _steam != null:
					_steam.restart()
					_steam.emitting = true

	func _build_service_effects(model: Node) -> void:
		var ring_mesh := model.find_child("PlatformRing", true, false) as MeshInstance3D
		if ring_mesh != null:
			_ring = ShaderMaterial.new()
			_ring.shader = RING_SHADER
			ring_mesh.material_override = _ring
		var lamp := model.find_child("Light_Status", true, false) as MeshInstance3D
		if lamp != null:
			_status = StandardMaterial3D.new()
			_status.emission_enabled = true
			lamp.material_override = _status
		var spark_point := model.find_child("Marker_SparkL", true, false) as Node3D
		if spark_point != null:
			_sparks = _make_service_particles(spark_point, Color(1.0, 0.53, 0.14), 0.009, false)
		var anchor := model.find_child("Marker_Hologram", true, false) as Node3D
		if anchor == null:
			return
		_steam = _make_service_particles(anchor, Color(0.68, 0.83, 0.9, 0.25), 0.04, true)
		_steam.position = Vector3(0.0, 1.15, -0.24)
		if not ResourceLoader.exists(PLAYER_MODEL):
			return
		var source := load(PLAYER_MODEL) as PackedScene
		if source == null:
			return
		_hologram = source.instantiate() as Node3D
		if _hologram == null:
			return
		anchor.add_child(_hologram)
		_hologram.rotation.y = PI
		_hologram.visible = false
		var material := StandardMaterial3D.new()
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.albedo_color = Color(0.08, 0.76, 1.0, 0.42)
		for mesh in _hologram.find_children("*", "MeshInstance3D", true, false):
			var instance := mesh as MeshInstance3D
			instance.material_override = material
			instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		for node in _hologram.find_children("*", "AnimationPlayer", true, false):
			var animation := node as AnimationPlayer
			animation.stop()
			animation.active = false

	func _make_service_particles(parent: Node3D, color: Color, radius: float, steam: bool) -> GPUParticles3D:
		var particles := GPUParticles3D.new()
		particles.emitting = false
		particles.one_shot = steam
		particles.amount = 12 if steam else 24
		particles.lifetime = 0.42 if steam else 0.24
		var motion := ParticleProcessMaterial.new()
		motion.direction = Vector3.UP
		motion.spread = 32.0 if steam else 75.0
		motion.initial_velocity_min = 0.18 if steam else 0.75
		motion.initial_velocity_max = 0.55 if steam else 1.8
		motion.gravity = Vector3(0.0, 0.28 if steam else -4.0, 0.0)
		particles.process_material = motion
		var mesh := SphereMesh.new()
		mesh.radius = radius
		mesh.height = radius * 2.0
		mesh.radial_segments = 6
		mesh.rings = 3
		var material := StandardMaterial3D.new()
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		if steam:
			material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		material.albedo_color = color
		mesh.material = material
		particles.draw_pass_1 = mesh
		parent.add_child(particles)
		return particles
