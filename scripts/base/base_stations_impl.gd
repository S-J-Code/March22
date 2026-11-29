class_name BaseStationsImpl
# Конкретные аппараты базы игрока.


class BaseChest extends BaseStation:
	signal loot_changed()
	signal open_ui_requested(chest: BaseChest)

	var slots: Array[Dictionary] = []
	const SLOT_COUNT: int = 24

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
	func _init() -> void:
		station_id = "o2_generator"
		display_name = "Генератор кислорода"
		box_size = Vector3(1.2, 1.5, 1.2)
		box_color = Color(0.18, 0.62, 0.85)

	func _on_interact(player: Node) -> void:
		var inv: InventoryComponent = player.get("inventory") as InventoryComponent
		var surv: SuitSurvivalComponent = player.get("survival") as SuitSurvivalComponent
		if surv:
			surv.oxygen = surv.max_oxygen
			surv.stats_changed.emit()
		if inv and inv.o2_tank_slot.get("item") != null:
			var m: Dictionary = inv.o2_tank_slot.get("meta", {})
			var max_ch: float = float(m.get("max_charge", 100.0))
			m["charge"] = max_ch
			inv.o2_tank_slot["meta"] = m
			inv.inventory_changed.emit()
		if player.has_signal("status_message"):
			player.status_message.emit("Кислород костюма и баллон O2 заправлены!", 2.0)


class RationFabricatorStation extends BaseStation:
	func _init() -> void:
		station_id = "ration_fabricator"
		display_name = "Создатель пайков"
		box_size = Vector3(1.2, 1.3, 1.2)
		box_color = Color(0.75, 0.55, 0.20)

	func _on_interact(player: Node) -> void:
		var inv: InventoryComponent = player.get("inventory") as InventoryComponent
		if inv == null:
			return
		var ration := ItemData.new()
		ration.id = "ration"
		ration.display_name = "Сухпаёк"
		ration.item_type = ItemData.ItemType.RATION
		ration.max_stack = 8
		ration.icon_color = Color(0.7, 0.5, 0.2)
		ration.short_label = "FD"
		ration.weight = 0.25
		ration.short_description = "Концентрированный питательный брикет."
		ration.detailed_description = "Восстанавливает +45 сытости и +5 гидратации. Голод замедляет бег и ускоряет расход O2."
		ration.usage_hint = "ПКМ → «Съесть» или ЛКМ из хотбара."
		var rem: int = inv.add_item(ration, 2, {})
		if player.has_signal("status_message"):
			if rem < 2:
				player.status_message.emit("Создано пайков: %d шт." % (2 - rem), 1.8)
			else:
				player.status_message.emit("Нет места в рюкзаке для пайков!", 1.8)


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

	# Индустриальная площадка вместо плоского бокса-плейсхолдера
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

		_label_3d = Label3D.new()
		_label_3d.text = display_name
		_label_3d.position = Vector3(0.0, 1.25, 0.0)
		_label_3d.font_size = 34
		_label_3d.outline_size = 8
		_label_3d.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		add_child(_label_3d)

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
		box_size = Vector3(1.6, 1.4, 1.2)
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
		if is_running and d.has("saved_at_unix"):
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


class BatteryChargerStation extends BaseStation:
	# Слоты 0..3: аккумуляторы / лазерный пистолет | Слоты 4..5: топливо (Люмит)
	const BATTERY_SLOTS: int = 4
	const FUEL_SLOTS: int = 2
	const TOTAL_SLOTS: int = BATTERY_SLOTS + FUEL_SLOTS
	const CHARGE_PER_LUMIT: float = 25.0  # 1 шт. Люмита даёт +25% заряда

	var slots: Array[Dictionary] = []

	signal loot_changed()
	signal charge_feedback(msg: String)
	signal open_ui_requested(charger: BatteryChargerStation)

	func _init() -> void:
		station_id = "battery_charger"
		display_name = "Зарядник аккумуляторов"
		box_size = Vector3(1.4, 1.4, 1.1)
		box_color = Color(0.88, 0.72, 0.16)
		slots.resize(TOTAL_SLOTS)
		for i in TOTAL_SLOTS:
			slots[i] = {"item": null, "count": 0, "meta": {}}

	func _on_interact(_player: Node) -> void:
		open_ui_requested.emit(self)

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
		if idx < BATTERY_SLOTS:
			return item.item_type == ItemData.ItemType.BATTERY or item.item_type == ItemData.ItemType.LASER_PISTOL
		return item.id == "ore_lumit"

	func charge_all_batteries() -> String:
		var charged_any: bool = false
		var fuel_used: int = 0

		for i in range(BATTERY_SLOTS):
			var sd: Dictionary = slots[i]
			var item: ItemData = sd.get("item") as ItemData
			if item == null:
				continue
			var meta: Dictionary = sd.get("meta", {}) as Dictionary
			var cur: float = float(meta.get("charge", 0.0))
			var max_ch: float = float(meta.get("max_charge", item.max_charge))
			while cur < max_ch - 0.1:
				if not _consume_one_lumit():
					if charged_any:
						loot_changed.emit()
						var partial_msg: String = "Частично заряжено (израсходован Люмит: %d шт.)" % fuel_used
						charge_feedback.emit(partial_msg)
						return partial_msg
					var no_fuel_msg: String = "Нужен Люмит в ячейке топлива!"
					charge_feedback.emit(no_fuel_msg)
					return no_fuel_msg
				fuel_used += 1
				cur = minf(max_ch, cur + CHARGE_PER_LUMIT)
				meta["charge"] = cur
				sd["meta"] = meta
				charged_any = true

		loot_changed.emit()
		var msg: String = ("Зарядка завершена (Люмит: -%d шт.)" % fuel_used) if charged_any else "Нет разряженных аккумуляторов"
		charge_feedback.emit(msg)
		return msg

	func _consume_one_lumit() -> bool:
		for i in range(BATTERY_SLOTS, TOTAL_SLOTS):
			var s: Dictionary = slots[i]
			var it: ItemData = s.get("item") as ItemData
			if it != null and it.id == "ore_lumit" and int(s.get("count", 0)) > 0:
				s["count"] = int(s["count"]) - 1
				if int(s["count"]) <= 0:
					slots[i] = {"item": null, "count": 0, "meta": {}}
				return true
		return false

	func get_save_data() -> Dictionary:
		return {"slots": SaveManager.serialize_slot_array(slots)}

	func load_save_data(d: Dictionary) -> void:
		slots = SaveManager.deserialize_slot_array(d.get("slots", []), TOTAL_SLOTS)
		_update_label()
		loot_changed.emit()


class WorkbenchStation extends BaseStation:
	# Верстак и Био-лаборатория: крафт из трофеев/руд и полный ремонт костюма.

	signal open_ui_requested(station: WorkbenchStation)

	func _init() -> void:
		station_id = "workbench"
		display_name = "Верстак / Био-лаборатория"
		box_size = Vector3(1.8, 1.2, 1.1)
		box_color = Color(0.28, 0.62, 0.38)

	func _on_interact(_player: Node) -> void:
		open_ui_requested.emit(self)
