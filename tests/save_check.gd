extends SceneTree
# Проверка сохранения: сериализация слотов, инвентарь, станки, проматывание времени
# в сортировщике, сиды 5 уровней, а также 4 правки (глаза трупов, файер, панель лифта).

var checks: int = 0
var fails: int = 0

var mite: CaveMite = null
var flare: FlareEntity = null


func ck(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  OK   ", label)
	else:
		fails += 1
		print("  FAIL ", label)


func _initialize() -> void:
	var CD = preload("res://scripts/world/chunk_data.gd")
	var ID = preload("res://scripts/inventory/item_data.gd")
	var OC = preload("res://scripts/inventory/ore_catalog.gd")
	var INV = preload("res://scripts/inventory/inventory_component.gd")
	var SS = preload("res://scripts/player/suit_survival_component.gd")
	var SM = preload("res://scripts/save/save_manager.gd")
	var BS = preload("res://scripts/base/base_station.gd")
	var BSI = preload("res://scripts/base/base_stations_impl.gd")
	var BCFG = preload("res://scripts/world/biome_config.gd")
	var CN = preload("res://scripts/world/chunk_node.gd")
	var CM = preload("res://scripts/world/chunk_mesher.gd")
	var WM = preload("res://scripts/world/world_manager.gd")
	var EP = preload("res://scripts/ui/elevator_panel_ui.gd")
	var FE = preload("res://scripts/items/flare_entity.gd")
	var HB = preload("res://scripts/enemies/enemy_base.gd")
	var HC = preload("res://scripts/enemies/components/health_component.gd")
	var EC = preload("res://scripts/enemies/components/enemy_component.gd")
	var AC = preload("res://scripts/enemies/components/attack_component.gd")
	var MC = preload("res://scripts/enemies/components/movement_component.gd")
	var GM = preload("res://scripts/enemies/components/ground_movement_component.gd")
	var FM = preload("res://scripts/enemies/components/flying_movement_component.gd")
	var PC = preload("res://scripts/enemies/components/perception_component.gd")
	var LF = preload("res://scripts/enemies/components/light_fear_component.gd")
	var MA = preload("res://scripts/enemies/components/melee_attack_component.gd")
	var RG = preload("res://scripts/enemies/enemy_registry.gd")
	var MITE = preload("res://scripts/enemies/cave_mite.gd")
	print("PARSE: скрипты сохранения и правок загружены")

	# ── A. Сериализация одного слота (в т.ч. JSON-круг) ──
	var can_item: ItemData = OC.make_ore_item(CD.MaterialType.ORE_LUMIT)
	var canister := ID.new()
	canister.id = "ore_canister"
	canister.display_name = "Канистра руды"
	canister.item_type = ID.ItemType.ORE_CANISTER
	canister.icon_color = Color(0.2, 0.6, 0.9, 1.0)
	canister.short_label = "ORE"
	canister.weight = 0.8
	canister.short_description = "Описание"

	var slot: Dictionary = {"item": canister, "count": 1,
		"meta": {"capacity": 100.0, "total": 42.5, "ores": {CD.MaterialType.ORE_LUMIT: 30.0, CD.MaterialType.ORE_NEKRIT: 12.5}}}
	var ser: Dictionary = SM.serialize_slot(slot)
	ck(not ser.is_empty() and ser["item"]["id"] == "ore_canister", "serialize_slot пишет предмет")
	ck(ser["meta"]["ores"].has("3") and ser["meta"]["ores"].has("13"), "ключи руд сериализуются строками")

	var round: Variant = JSON.parse_string(JSON.stringify(ser))
	var back: Dictionary = SM.deserialize_slot(round)
	var back_item: ItemData = back["item"]
	ck(back_item != null and back_item.id == "ore_canister" and back_item.item_type == ID.ItemType.ORE_CANISTER,
		"deserialize_slot восстанавливает предмет и тип")
	ck(is_equal_approx(back_item.icon_color.r, 0.2) and is_equal_approx(back_item.icon_color.b, 0.9),
		"цвет предмета переживает JSON")
	ck(back_item.short_description == "Описание" and is_equal_approx(back_item.weight, 0.8),
		"описание и вес переживают JSON")
	var back_ores: Dictionary = back["meta"]["ores"]
	ck(back_ores.has(CD.MaterialType.ORE_LUMIT) and back_ores.has(CD.MaterialType.ORE_NEKRIT),
		"ключи руд снова числовые (int), а не строки")
	ck(is_equal_approx(float(back_ores.get(CD.MaterialType.ORE_NEKRIT, 0.0)), 12.5), "количество руды сохранилось")
	ck(is_equal_approx(float(back["meta"]["total"]), 42.5), "total канистры сохранился")
	ck(SM.deserialize_slot({})["item"] == null, "пустой слот -> пустой слот")
	ck(SM.deserialize_slot(ser)["item"] != null, "повторный десериализатор стабилен")

	var arr_back: Array[Dictionary] = SM.deserialize_slot_array([ser, {}], 4)
	ck(arr_back.size() == 4 and arr_back[0]["item"] != null and arr_back[1]["item"] == null and arr_back[3]["item"] == null,
		"deserialize_slot_array добивает массив до нужного размера")

	# ── B. Сиды ровно на 5 уровней ──
	ck(SM.MAX_MINE_LEVEL == 5, "MAX_MINE_LEVEL == 5")
	var sm: SaveManager = SM.new()
	sm.create_new_game("__save_unit")
	ck((sm.data["level_seeds"] as Dictionary).size() == 5, "сидов ровно 5 (got %d)" % (sm.data["level_seeds"] as Dictionary).size())
	var s1: int = sm.get_level_seed(1)
	var s5: int = sm.get_level_seed(5)
	ck(s1 != s5, "сиды уровней 1 и 5 различаются")
	ck(sm.get_level_seed(9) == s5, "уровень 9 прижимается к 5")
	ck(sm.get_level_seed(0) == int(sm.data["master_seed"]), "уровень 0 = мастер-сид")

	# ── C. Инвентарь: сохранение и восстановление ──
	# Стартовый набор теперь строго из GameDB: автолоад в _initialize ещё не прогрелся,
	# поэтому форсируем загрузку data/items.json до ручного вызова _ready().
	var gdb: Node = root.get_node_or_null("GameDB")
	if gdb != null and (gdb.items_db as Dictionary).is_empty():
		gdb.reload_all()
	var inv: InventoryComponent = INV.new()
	inv._ready()
	inv.add_ore(CD.MaterialType.ORE_KORIT, 18.0)
	inv.add_item(OC.make_ore_item(CD.MaterialType.ORE_AURIT), 6, {})
	inv.battery_slot.meta["charge"] = 33.0
	sm.capture_player_inventory(inv)
	sm.save_game()

	var sm2: SaveManager = SM.new()
	ck(sm2.load_game("__save_unit"), "файл сейва читается")
	ck((sm2.player_profile.get("player_inventory", {}) as Dictionary).size() == 11, "в сейве 11 записей инвентаря")
	var inv2: InventoryComponent = INV.new()   # пустой, без стартового набора
	sm2.restore_player_inventory(inv2)
	ck(inv2.ore_canister_slot.get("item") != null, "канистра восстановлена в слот экипировки")
	ck(is_equal_approx(float(inv2.ore_canister_slot["meta"]["total"]), 18.0), "руда в канистре восстановлена (%.1f)" % float(inv2.ore_canister_slot["meta"]["total"]))
	ck((inv2.ore_canister_slot["meta"]["ores"] as Dictionary).has(CD.MaterialType.ORE_KORIT), "ключ Корита снова int")
	ck(is_equal_approx(float(inv2.battery_slot["meta"]["charge"]), 33.0), "заряд аккумулятора восстановлен")
	var aurit_found: bool = false
	for i in range(inv2.backpack_slots.size()):
		var sd: Dictionary = inv2.backpack_slots[i]
		if sd.get("item") != null and (sd["item"] as ItemData).id == "ore_aurit" and int(sd["count"]) == 6:
			aurit_found = true
	ck(aurit_found, "Аурит (6 шт.) найден в рюкзаке после загрузки")
	ck(str(inv2.hotbar_links[0].get("container", "")) == "hand_right" \
		and str(inv2.hotbar_links[1].get("container", "")) == "hand_left" \
		and int(inv2.hotbar_links[0].get("index", -1)) == 0, "ссылки хотбара восстановлены (словари container/index)")

	# ── D. Станки: сохранение и восстановление ──
	var chest: BaseStationsImpl.BaseChest = BSI.BaseChest.new()
	chest.set_loot_slot(0, {"item": OC.make_ore_item(CD.MaterialType.ORE_VALF), "count": 23, "meta": {}})
	chest.set_loot_slot(5, {"item": canister, "count": 1, "meta": {"capacity": 100.0, "total": 7.5, "ores": {CD.MaterialType.ORE_VALF: 7.5}}})
	var chest_saved: Dictionary = JSON.parse_string(JSON.stringify(chest.get_save_data()))
	var chest2: BaseStationsImpl.BaseChest = BSI.BaseChest.new()
	chest2.load_save_data(chest_saved)
	ck(chest2.get_loot_slot(0).get("item") != null and (chest2.get_loot_slot(0)["item"] as ItemData).id == "ore_valf" \
		and int(chest2.get_loot_slot(0)["count"]) == 23, "сундук: руда и количество восстановлены")
	ck(is_equal_approx(float(chest2.get_loot_slot(5)["meta"]["total"]), 7.5), "сундук: канистра с содержимым восстановлена")
	ck(chest2.get_loot_slot(1).get("item") == null, "сундук: пустые ячейки остались пустыми")

	var sorter: BaseStationsImpl.OreSorterStation = BSI.OreSorterStation.new()
	sorter.set_loot_slot(0, {"item": canister, "count": 1,
		"meta": {"capacity": 100.0, "total": 60.0, "ores": {CD.MaterialType.ORE_LUMIT: 60.0}}})
	sorter.is_running = true
	var sorter_saved: Dictionary = sorter.get_save_data()
	ck(sorter_saved["is_running"] == true and sorter_saved.has("saved_at_unix"), "сортировщик сохраняет статус и время")
	# эмулируем 5 секунд отсутствия игрока: 5 * 12 ед/сек = 60 ед
	sorter_saved["saved_at_unix"] = Time.get_unix_time_from_system() - 5.0
	var sorter_round: Variant = JSON.parse_string(JSON.stringify(sorter_saved))
	var sorter2: BaseStationsImpl.OreSorterStation = BSI.OreSorterStation.new()
	sorter2.load_save_data(sorter_round)
	var produced: int = 0
	for i in range(BSI.OreSorterStation.INPUT_SLOTS, BSI.OreSorterStation.TOTAL_SLOTS):
		var s: Dictionary = sorter2.get_loot_slot(i)
		if s.get("item") != null:
			produced += int(s.get("count", 0))
	ck(produced == 60, "сортировщик досчитал 60 ед за 5 сек простоя (got %d)" % produced)
	ck(is_equal_approx(float(sorter2.get_loot_slot(0)["meta"]["total"]), 0.0), "входная канистра опустошена досчётом")
	ck(not sorter2.is_running, "после опустошения канистры сортировщик остановился")
	ck((sorter2.get_loot_slot(0)["meta"]["ores"] as Dictionary).is_empty(), "словарь руд пуст")

	# долгий простой не подвешивает загрузку (кламп 3600 сек)
	var long_saved: Dictionary = sorter.get_save_data()
	long_saved["saved_at_unix"] = Time.get_unix_time_from_system() - 86400.0
	var t0: int = Time.get_ticks_msec()
	var sorter3: BaseStationsImpl.OreSorterStation = BSI.OreSorterStation.new()
	sorter3.load_save_data(long_saved)
	ck(Time.get_ticks_msec() - t0 < 3000, "сутки простоя обрабатываются быстро (%d мс)" % (Time.get_ticks_msec() - t0))

	var charger: BaseStationsImpl.BatteryChargerStation = BSI.BatteryChargerStation.new()
	var bat_item: ItemData = inv.battery_slot.item
	charger.set_loot_slot(0, {"item": bat_item, "count": 1, "meta": {"charge": 12.0, "max_charge": 100.0}})
	charger.set_loot_slot(5, {"item": OC.make_ore_item(CD.MaterialType.ORE_LUMIT), "count": 4, "meta": {}})
	var charger2: BaseStationsImpl.BatteryChargerStation = BSI.BatteryChargerStation.new()
	charger2.load_save_data(JSON.parse_string(JSON.stringify(charger.get_save_data())))
	ck(is_equal_approx(float(charger2.get_loot_slot(0)["meta"]["charge"]), 12.0), "зарядник: заряд батареи сохранён")
	ck(int(charger2.get_loot_slot(5)["count"]) == 4, "зарядник: Люмит в топливе сохранён")
	var msg: String = charger2.charge_all_batteries()
	ck(is_equal_approx(float(charger2.get_loot_slot(0)["meta"]["charge"]), 100.0) and charger2.get_loot_slot(5).get("item") == null,
		"после загрузки зарядник работает: 12% -> 100%, 4 Люмита израсходованы (%s)" % msg)

	# ── E. Старый сейв без новых ключей не ломает загрузку ──
	DirAccess.make_dir_recursive_absolute(SM.SAVE_DIR)
	var lf := FileAccess.open("%s/__legacy_test.json" % SM.SAVE_DIR, FileAccess.WRITE)
	lf.store_string(JSON.stringify({"slot": "__legacy_test", "master_seed": 777, "current_level": 1, "level_seeds": {"1": 555}}))
	lf.close()
	var sm3: SaveManager = SM.new()
	ck(sm3.load_game("__legacy_test"), "старый сейв читается")
	ck((sm3.data.get("base_stations", {}) as Dictionary).is_empty() and (sm3.player_profile.get("player_inventory", {}) as Dictionary).is_empty(),
		"отсутствующие разделы подставляются пустыми")
	var inv3: InventoryComponent = INV.new()
	inv3._ready()
	sm3.restore_player_inventory(inv3)
	ck(inv3.ore_canister_slot.get("item") != null, "старый сейв не затирает стартовый набор игрока")
	DirAccess.remove_absolute("%s/__legacy_test.json" % SM.SAVE_DIR)

	# ── F. Правка В: панель бур-лифта 1..5 ──
	var panel: ElevatorPanelUI = EP.new()
	panel.update_state(9, false)
	ck(panel.current_level == 5, "панель лифта прижимает уровень 9 к 5 (got %d)" % panel.current_level)
	panel.update_state(0, false)
	ck(panel.current_level == 1, "панель лифта прижимает уровень 0 к 1")
	panel.update_state(3, true)
	ck(panel.current_level == 3 and panel._action_btn.text == "На базу", "в шахте панель предлагает «На базу»")

	# ── G. Правка А: гашение свечения трупа (на реальной модели клеща) ──
	var mite_fake: CaveMite = MITE.new()
	var fake_root := Node3D.new()
	mite_fake._build_model(fake_root)
	var emissive_before: int = _count_emissive(fake_root)
	ck(emissive_before == 2, "у модели клеща 2 светящихся глаза (got %d)" % emissive_before)
	mite_fake._extinguish_corpse_glow(fake_root)
	ck(_count_emissive(fake_root) == 0, "после гашения светящихся мешей не осталось")
	var plain_kept: bool = true
	for ch in fake_root.get_children():
		var mi := ch as MeshInstance3D
		if mi != null and mi.material_override is StandardMaterial3D:
			var m := mi.material_override as StandardMaterial3D
			if m.albedo_color.r > 0.9 and m.albedo_color.g > 0.9:
				plain_kept = false
	ck(plain_kept, "материалы тела/лапок не перекрашены в трупный цвет")

	# ── H. Правка Б: файер горит 2–3 минуты ──
	var f: FlareEntity = FE.new()
	ck(is_equal_approx(f.min_lifetime, 120.0) and is_equal_approx(f.max_lifetime, 180.0),
		"файер: 120–180 сек, затухание %.0f сек" % f.fade_duration)
	ck(is_equal_approx(f.fade_duration, 10.0), "файер: затухание 10 сек")
	flare = f
	root.add_child(flare)

	# ── I. Живой враг: смерть гасит глаза (фаза 2) ──
	var fl := StaticBody3D.new()
	fl.collision_layer = 2
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(50, 0.5, 50)
	cs.shape = box
	fl.add_child(cs)
	fl.position = Vector3(0, -0.25, 0)
	root.add_child(fl)

	mite = MITE.new()
	root.add_child(mite)
	mite.global_position = Vector3(0, 0.1, 3)


func _count_emissive(node: Node) -> int:
	var n: int = 0
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		if mi.material_override is StandardMaterial3D and (mi.material_override as StandardMaterial3D).emission_enabled:
			n += 1
	for ch in node.get_children():
		n += _count_emissive(ch)
	return n


func _physics_process(_delta: float) -> bool:
	if checks < 40:
		return false

	ck(flare != null and flare._time_left >= 119.0 and flare._time_left <= 181.0,
		"живой файер получил случайный срок %.0f сек" % (flare._time_left if flare else -1.0))
	if flare != null:
		flare.freeze = true
		flare.queue_free()
		flare = null

	# Правка А на живом враге: умирает -> глаза гаснут, лут выпадает
	if mite != null:
		ck(_count_emissive(mite._model) == 2, "живой клещ светит глазами")
		# Лут роллится по шансам (0.55/0.30/0.45) — фиксируем сид, иначе ~17% прогонов дают пустой труп
		seed(20261129)
		mite.take_damage(999.0)
		ck(mite.is_dead(), "клещ убит")
		ck(_count_emissive(mite._model) == 0, "у трупа клеща глаза погасли")
		ck(mite.get_loot_slot_count() == 8, "у трупа 8 ячеек лута (got %d)" % mite.get_loot_slot_count())
		ck(mite.has_any_loot(), "у трупа есть лут после детерминированного ролла")
		mite.queue_free()
		mite = null

	DirAccess.remove_absolute("%s/__save_unit.json" % SaveManager.SAVE_DIR)
	print("RESULT checks=%d fails=%d" % [checks, fails])
	return true