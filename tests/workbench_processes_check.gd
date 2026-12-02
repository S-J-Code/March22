extends SceneTree
# Верстак (Этап 2): фоновые процессы станции — заправка O2 (базовая/ускоренная),
# сбор росы, интерфейс слотов для InventorySlotUI и сохранение состояния.
# Работаем без кадров: станция выключена через set_process(false), шаги считаем вручную.

const BSI = preload("res://scripts/base/base_stations_impl.gd")

var checks: int = 0
var fails: int = 0


func ck(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  OK   ", label)
	else:
		fails += 1
		print("  FAIL ", label)


func _mk_station() -> BaseStationsImpl.WorkbenchStation:
	var st: BaseStationsImpl.WorkbenchStation = BSI.WorkbenchStation.new()
	root.add_child(st)
	st.set_process(false)
	return st


func _tank(db: Node, charge: float) -> ItemData:
	var it: ItemData = db.call("make_item_data", "o2_tank") as ItemData
	return it


func _initialize() -> void:
	var gdb: Node = root.get_node_or_null("GameDB")
	if gdb != null and (gdb.items_db as Dictionary).is_empty():
		gdb.reload_all()
	ck(gdb != null, "GameDB доступен")

	var st: BaseStationsImpl.WorkbenchStation = _mk_station()

	# ── A. Контейнер слотов ──
	ck(st.get_loot_slot_count() == 11, "у верстака 11 слотов (2 баллона + руда + 4 выхода + 2 аккумулятора + Люмит), got %d" % st.get_loot_slot_count())
	ck(st.get_loot_slot(0).get("item") == null and st.get_loot_slot(6).get("item") == null, "все слоты пусты на старте")

	var tank: ItemData = gdb.call("make_item_data", "o2_tank") as ItemData
	var water: ItemData = gdb.call("make_item_data", "water_pack") as ItemData
	var korit: ItemData = gdb.call("make_item_data", "ore_korit") as ItemData
	var lumit: ItemData = gdb.call("make_item_data", "ore_lumit") as ItemData
	ck(tank != null and tank.item_type == ItemData.ItemType.O2_TANK, "баллон O2 получен из GameDB")

	ck(st.can_accept_loot_slot(0, tank), "в слот баллона можно положить баллон O2")
	ck(not st.can_accept_loot_slot(0, water), "флягу воды в слот баллона не положить")
	ck(st.can_accept_loot_slot(2, korit), "Корит принимается в слот ускорителя")
	ck(not st.can_accept_loot_slot(2, lumit), "Люмит в слот ускорителя не принимается")
	ck(not st.can_accept_loot_slot(3, water), "выходной лоток только на выдачу")
	ck(st.can_accept_loot_slot(3, null), "пустой предмет принимается всегда")

	# ── B. Баланс из data/recipes.json ──
	var dew_cfg: Dictionary = st._cfg_dew()
	var o2_cfg: Dictionary = st._cfg_o2()
	ck(is_equal_approx(float(dew_cfg.get("duration_sec", 0.0)), 50.0), "росы: 50 с на флягу (из GameDB)")
	ck(int(dew_cfg.get("max_queue", 0)) == 3, "росы: очередь 3 (из GameDB)")
	ck(is_equal_approx(float(o2_cfg.get("base_rate_per_sec", 0.0)), 4.0), "O2: базовая скорость 4 ед/с (из GameDB)")
	ck(is_equal_approx(float(o2_cfg.get("boost_rate_per_sec", 0.0)), 18.0), "O2: ускоренная 18 ед/с (из GameDB)")

	# ── C. Базовая заправка без руды ──
	st.set_loot_slot(0, {"item": tank, "count": 1, "meta": {"charge": 10.0, "max_charge": 100.0}})
	ck(st.is_o2_boosted() == false, "без руды ускорения нет")
	var worked: bool = st._step_processes(10.0)
	var ch0: float = float(st.get_loot_slot(0)["meta"].get("charge", -1.0))
	ck(worked, "заправка баллона считается работой станции")
	ck(is_equal_approx(ch0, 50.0), "10 с базовой заправки: 10%% -> 50%% (got %.1f)" % ch0)

	# ── D. Ускорение рудой 1 тира ──
	st.set_loot_slot(2, {"item": korit, "count": 2, "meta": {}})
	st.set_loot_slot(1, {"item": tank, "count": 1, "meta": {"charge": 0.0, "max_charge": 100.0}})
	ck(st.is_o2_boosted(), "руда в слоте ускорителя включает ускорение")
	st._step_processes(2.0)
	var ch0b: float = float(st.get_loot_slot(0)["meta"].get("charge", -1.0))
	var ch1b: float = float(st.get_loot_slot(1)["meta"].get("charge", -1.0))
	ck(is_equal_approx(ch0b, 86.0), "ускоренно: 50%% -> 86%% за 2 с (got %.1f)" % ch0b)
	ck(is_equal_approx(ch1b, 36.0), "второй баллон: 0%% -> 36%% за 2 с (got %.1f)" % ch1b)
	ck(int(st.get_loot_slot(2).get("count", 0)) == 1, "один Корит израсходован на ускорение")
	ck(is_equal_approx(st.boost_o2_left, 28.0), "остаток ускорения 28 O2 (got %.1f)" % st.boost_o2_left)

	# 100 O2 ускорения расходуются только на реально принятый заряд: почти полный
	# баллон тратит 14 из запаса, второй добирает остаток и тоже доходит до 100%.
	st._step_processes(10.0)
	var ch0c: float = float(st.get_loot_slot(0)["meta"].get("charge", -1.0))
	var ch1c: float = float(st.get_loot_slot(1)["meta"].get("charge", -1.0))
	ck(is_equal_approx(ch0c, 100.0), "первый баллон заправлен до 100%% (got %.1f)" % ch0c)
	ck(is_equal_approx(ch1c, 100.0), "второй баллон догнал до 100%% на остатке ускорения (got %.1f)" % ch1c)
	ck(is_equal_approx(st.boost_o2_left, 0.0), "запас ускорения израсходован (got %.1f)" % st.boost_o2_left)
	ck(int(st.get_loot_slot(2).get("count", 0)) == 1, "вторая руда осталась: одной хватило на оба баллона")
	ck(st.is_o2_boosted(), "оставшаяся в слоте руда держит ускорение включённым")

	# ── E. Сбор росы ──
	ck(st.start_dew_collection() and st.start_dew_collection() and st.start_dew_collection(), "очередь росы: 3 запуска приняты")
	ck(not st.start_dew_collection(), "четвёртый запуск отклонён лимитом очереди")
	ck(st.dew_queue == 3, "в очереди 3 фляги")
	st._step_processes(50.1)
	ck(st.dew_queue == 2, "через 50 с одна фляга готова (в очереди 2)")
	var out_sd: Dictionary = st.get_loot_slot(3)
	ck(out_sd.get("item") != null and (out_sd["item"] as ItemData).id == "water_pack",
		"фляга воды появилась в выходном лотке")
	ck(int(out_sd.get("count", 0)) == 1, "в лотке ровно 1 фляга")
	ck(st.has_ready_output(), "станция сообщает о готовой продукции")
	ck(st.get_active_process_count() >= 2, "активных процессов >= 2 (роса + готовая фляга)")

	# ── F. Сохранение / загрузка ──
	var saved: Dictionary = st.get_save_data()
	ck((saved.get("slots", []) as Array).size() == 11, "в сейв попали все 11 слотов")
	var st2: BaseStationsImpl.WorkbenchStation = _mk_station()
	st2.load_save_data(saved)
	var l0: Dictionary = st2.get_loot_slot(0)
	ck(l0.get("item") != null and is_equal_approx(float(l0["meta"].get("charge", 0.0)), 100.0),
		"после загрузки баллон снова на 100%%")
	ck(int(st2.dew_queue) == 2, "после загрузки в очереди те же 2 фляги (got %d)" % st2.dew_queue)
	var l3: Dictionary = st2.get_loot_slot(3)
	ck(l3.get("item") != null and (l3["item"] as ItemData).id == "water_pack", "готовая фляга пережила сейв")

	# ── G. Досчёт во время отсутствия игрока ──
	var saved2: Dictionary = st2.get_save_data()
	saved2["saved_at_unix"] = Time.get_unix_time_from_system() - 60.0
	var st3: BaseStationsImpl.WorkbenchStation = _mk_station()
	st3.set_loot_slot(0, {"item": tank, "count": 1, "meta": {"charge": 0.0, "max_charge": 100.0}})
	st3.start_dew_collection()
	var aged: Dictionary = st3.get_save_data()
	aged["saved_at_unix"] = Time.get_unix_time_from_system() - 60.0
	var st4: BaseStationsImpl.WorkbenchStation = _mk_station()
	st4.load_save_data(aged)
	var ch4: float = float(st4.get_loot_slot(0)["meta"].get("charge", 0.0))
	ck(ch4 >= 100.0 - 0.05, "за 60 с отсутствия баллон дозаряжен до 100%% (got %.1f)" % ch4)
	ck(st4.get_loot_slot(3).get("item") != null, "роса досчитана за время отсутствия игрока")

	print("RESULT checks=%d fails=%d" % [checks, fails])
	quit()
