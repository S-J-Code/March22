extends Node

var failures: int = 0
var inv: InventoryComponent
var suit: SuitSurvivalComponent
var hud: HotbarUI


func _ck(condition: bool, label: String) -> void:
	if not condition:
		failures += 1
		push_error(label)


func _ready() -> void:
	inv = InventoryComponent.new()
	add_child(inv)
	suit = SuitSurvivalComponent.new()
	add_child(suit)
	suit.bind_inventory(inv)
	suit.safe_zone = false
	suit.env_kind = SuitSurvivalComponent.EnvKind.MINE
	suit.env_o2_drain_mult = 1.0
	suit.food = suit.max_stamina_food
	suit.water = suit.max_stamina_food

	hud = HotbarUI.new()
	add_child(hud)
	hud.bind_inventory(inv)
	hud.bind_survival(suit)
	hud.set_gameplay_active(true)

	_check_gauge_percentages()
	_check_format()
	_check_o2_forecast()
	_check_battery_forecast()
	_check_battery_replacement_and_recharge()
	await _check_update_rate_and_pause()

	print("Oxygen/battery forecast check: ", "PASS" if failures == 0 else "FAIL", " (failures=", failures, ")")
	get_tree().paused = false
	get_tree().quit(1 if failures > 0 else 0)


func _check_gauge_percentages() -> void:
	for bar: ProgressBar in [hud._o2_bar, hud._integrity_bar, hud._battery_bar]:
		var percent: Label = bar.get_parent().get_node("Percent")
		_ck(not bar.show_percentage, "native percentage inside bar disabled")
		bar.max_value = 100.0
		bar.value = 0.0
		_ck(percent.text == "0%", "external percentage at empty")
		bar.value = 57.0
		_ck(percent.text == "57%", "external percentage follows fill")
		bar.max_value = 200.0
		_ck(percent.text == "29%", "external percentage follows max change")
		bar.value = 200.0
		_ck(percent.text == "100%", "external percentage at full")
	_ck(hud._o2_forecast_label.get_parent() == hud._o2_bar, "oxygen ETA overlays bar")
	_ck(hud._battery_forecast_label.get_parent() == hud._battery_bar, "battery ETA overlays bar")
	_ck(hud._integrity_bar.get_child_count() == 0, "integrity bar has no ETA")
	hud._do_refresh_survival_hud()


func _check_format() -> void:
	_ck(HotbarUI.format_forecast_time(272.0) == "04:32", "272 c -> 04:32 (%s)" % HotbarUI.format_forecast_time(272.0))
	_ck(HotbarUI.format_forecast_time(735.0) == "12:15", "735 c -> 12:15")
	_ck(HotbarUI.format_forecast_time(59.2) == "01:00", "меньше минуты округляется вверх")
	_ck(HotbarUI.format_forecast_time(3600.0) == "1:00:00", "час -> Ч:ММ:СС")
	_ck(HotbarUI.format_forecast_time(3661.0) == "1:01:01", "час и секунда -> 1:01:01")


func _check_o2_forecast() -> void:
	suit.breaches = 0
	suit.patch_seconds_left.clear()
	suit.oxygen = 50.0
	inv.o2_tank_slot.meta["charge"] = 50.0
	var drain: float = suit.get_o2_drain_per_second()
	_ck(is_equal_approx(drain, suit._compute_o2_drain(1.0, false)), "расход O2 берётся из _compute_o2_drain")
	var battery_before: float = inv.get_battery_fill().x
	for i in range(8):
		suit.get_o2_drain_per_second()
	_ck(is_equal_approx(inv.get_battery_fill().x, battery_before), "прогноз O2 не списывает батарею ресайклера")
	hud._refresh_forecasts()
	var expected: String = "~" + HotbarUI.format_forecast_time(50.0 / drain)
	_ck(hud._o2_forecast_label.text == expected,
		"прогноз O2 = остаток / расход (%s != %s)" % [hud._o2_forecast_label.text, expected])

	# Пробоина сокращает прогноз, заплатка возвращает.
	suit.breaches = 1
	suit.breaches_changed.emit(1)
	var drain_breach: float = suit.get_o2_drain_per_second()
	_ck(drain_breach > drain, "пробоина увеличивает расход O2")
	var expected_breach: String = "~" + HotbarUI.format_forecast_time(50.0 / drain_breach)
	_ck(hud._o2_forecast_label.text == expected_breach,
		"пробоина сразу пересчитывает прогноз (%s != %s)" % [hud._o2_forecast_label.text, expected_breach])
	suit.patch_breach()
	_ck(suit.breaches == 0, "заплатка закрывает пробоину")
	_ck(hud._o2_forecast_label.text == expected, "заплатка сразу увеличивает прогноз O2")

	# Замена баллона пересчитывает прогноз сразу (сигнал инвентаря).
	var saved_tank: Dictionary = inv.o2_tank_slot
	var empty_tank: Dictionary = inv._empty_slot()
	inv.set_slot_direct("o2_tank", 0, empty_tank)
	inv.inventory_changed.emit()
	_ck(hud._o2_forecast_label.text == GameDB.t("HUD_ETA_NONE", "—"), "без баллона таймер O2 —")
	hud._do_refresh_survival_hud()
	_ck(hud._o2_no_tank.visible, "предупреждение об отсутствии баллона сохранено")
	inv.set_slot_direct("o2_tank", 0, saved_tank)
	inv.inventory_changed.emit()
	_ck(hud._o2_forecast_label.text == expected, "после установки баллона прогноз O2 сразу вернулся")
	# A replacement must use the new equipped charge before suit._process runs.
	var lesser_tank: Dictionary = saved_tank.duplicate(true)
	lesser_tank["item"] = GameDB.make_item_data("o2_tank")
	lesser_tank.meta["charge"] = 20.0
	inv.set_slot_direct("o2_tank", 0, lesser_tank)
	inv.inventory_changed.emit()
	var new_eta: String = "~" + HotbarUI.format_forecast_time(20.0 / suit.get_o2_drain_per_second())
	_ck(suit.oxygen == 50.0 and hud._o2_forecast_label.text == new_eta, "replacement uses new tank charge immediately, not stale suit cache")
	inv.set_slot_direct("o2_tank", 0, saved_tank)
	inv.inventory_changed.emit()

	# Исчерпанный ресурс.
	suit.oxygen = 0.0
	inv.o2_tank_slot.meta["charge"] = 0.0
	hud._refresh_forecasts()
	_ck(hud._o2_forecast_label.text == GameDB.t("HUD_ETA_DEPLETED", "00:00"), "при O2 = 0 таймер 00:00")
	suit.oxygen = 50.0
	inv.o2_tank_slot.meta["charge"] = 50.0

	# Безопасная база: O2 не расходуется.
	suit.set_environment(SuitSurvivalComponent.EnvKind.BASE_HUB, 0.0, 0.0)
	_ck(hud._o2_forecast_label.text == GameDB.t("HUD_ETA_NONE", "—"), "на безопасной базе O2 —")
	suit.set_environment(SuitSurvivalComponent.EnvKind.MINE, 1.0, 0.0)
	_ck(hud._o2_forecast_label.text == expected, "после выхода с базы прогноз O2 вернулся")

	# Нулевой расход: без деления на ноль.
	suit.set_environment(SuitSurvivalComponent.EnvKind.MINE, 0.0, 0.0)
	_ck(hud._o2_forecast_label.text == GameDB.t("HUD_ETA_NONE", "—"), "при нулевом расходе O2 —")
	suit.set_environment(SuitSurvivalComponent.EnvKind.MINE, 1.0, 0.0)


func _check_battery_forecast() -> void:
	suit.is_dead = false
	inv.reset_battery_drain_history()
	inv._inventory_time = 0.0
	inv.battery_slot.meta["durability"] = 100.0
	inv.battery_slot.meta["max_durability"] = 100.0
	inv.battery_slot.meta["charge"] = 50.0
	inv.battery_slot.meta["max_charge"] = 100.0
	suit.battery = 50.0

	var amount: float = 10.0
	var real_drain: float = amount * inv.get_equipped_battery_loss_multiplier()
	_ck(inv.drain_equipped_battery(amount), "списание заряда прошло")
	suit.battery = inv.get_battery_fill().x
	var avg: float = inv.get_battery_drain_average_5s()
	_ck(is_equal_approx(avg, real_drain / 5.0),
		"средний расход = реально списанное / 5 с (%.4f != %.4f)" % [avg, real_drain / 5.0])
	_ck(avg < real_drain, "импульсная нагрузка усредняется, а не даёт скачок")
	hud._refresh_forecasts()
	var expected: String = "~" + HotbarUI.format_forecast_time(suit.battery / avg)
	_ck(hud._battery_forecast_label.text == expected,
		"прогноз батареи = остаток / средний расход (%s != %s)" % [hud._battery_forecast_label.text, expected])

	# Окно 5 секунд: после прекращения нагрузки расход обнуляется.
	inv._process(4.0)
	_ck(is_equal_approx(inv.get_battery_drain_average_5s(), avg), "в пределах 5 с расход ещё учитывается")
	inv._process(1.1)
	_ck(is_zero_approx(inv.get_battery_drain_average_5s()), "через 5 с без нагрузки средний расход 0")
	hud._refresh_forecasts()
	_ck(hud._battery_forecast_label.text == GameDB.t("HUD_ETA_NONE", "—"), "без расхода таймер батареи —")

	# Потери от износа входят в фактический расход.
	inv.battery_slot.meta["durability"] = 20.0
	inv.battery_slot.meta["charge"] = 80.0
	inv.reset_battery_drain_history()
	suit.battery = 80.0
	var worn_amount: float = 4.0
	var worn_loss: float = inv.get_equipped_battery_loss_multiplier()
	_ck(worn_loss > 1.0, "изношенный аккумулятор имеет потери")
	inv.drain_equipped_battery(worn_amount)
	_ck(is_equal_approx(inv.get_battery_drain_average_5s(), worn_amount * worn_loss / 5.0),
		"в историю попадает заряд с учётом потерь от износа")

	# Исчерпанный аккумулятор.
	inv.battery_slot.meta["charge"] = 0.0
	suit.battery = 80.0 # cached until next simulation tick
	hud._refresh_forecasts()
	_ck(hud._battery_forecast_label.text == GameDB.t("HUD_ETA_DEPLETED", "00:00"), "при нулевом заряде 00:00")

	# Нет аккумулятора: предупреждение сохраняется.
	var saved_battery: Dictionary = inv.battery_slot
	inv.set_slot_direct("battery", 0, inv._empty_slot())
	inv.inventory_changed.emit()
	hud._refresh_forecasts()
	_ck(hud._battery_forecast_label.text == GameDB.t("HUD_ETA_NONE", "—"), "без аккумулятора таймер —")
	hud._do_refresh_survival_hud()
	_ck(hud._battery_no_tank.visible, "предупреждение об отсутствии аккумулятора сохранено")
	inv.set_slot_direct("battery", 0, saved_battery)
	inv.inventory_changed.emit()


func _check_battery_replacement_and_recharge() -> void:
	# Накапливаем историю на текущем аккумуляторе.
	inv.battery_slot.meta["charge"] = 60.0
	inv.reset_battery_drain_history()
	inv._inventory_time = 10.0
	suit.battery = 60.0
	inv.drain_equipped_battery(5.0)
	_ck(inv.get_battery_drain_average_5s() > 0.0, "история расхода накоплена")

	# Замена через обмен слотов не создаёт ложного расхода.
	var fresh: Dictionary = {
		"item": GameDB.make_item_data("battery"),
		"count": 1,
		"meta": {"charge": 90.0, "max_charge": 100.0, "durability": 100.0, "max_durability": 100.0},
	}
	inv.belt_slots[0] = fresh
	_ck(inv.swap_slots("belt", 0, "battery", 0), "аккумулятор заменён через слот пояса")
	_ck(inv.battery_slot.get("item") != null, "новый аккумулятор надет")
	_ck(is_zero_approx(inv.get_battery_drain_average_5s()), "замена аккумулятора сбрасывает историю")
	hud._refresh_forecasts()
	_ck(hud._battery_forecast_label.text == GameDB.t("HUD_ETA_NONE", "—"), "после замены нет ложного скачка расхода")

	# Зарядка сбрасывает историю.
	suit.battery = inv.get_battery_fill().x
	inv.drain_equipped_battery(5.0)
	_ck(inv.get_battery_drain_average_5s() > 0.0, "перед зарядкой история есть")
	suit.battery = inv.get_battery_fill().x
	suit.recharge_battery(20.0)
	_ck(is_zero_approx(inv.get_battery_drain_average_5s()), "зарядка сбрасывает историю расхода")
	hud._refresh_forecasts()
	_ck(hud._battery_forecast_label.text == GameDB.t("HUD_ETA_NONE", "—"), "после зарядки нет ложного расхода")


func _check_update_rate_and_pause() -> void:
	suit.oxygen = 50.0
	inv.o2_tank_slot.meta["charge"] = 50.0
	hud._refresh_forecasts()
	var first: String = hud._o2_forecast_label.text
	suit.oxygen = 25.0
	inv.o2_tank_slot.meta["charge"] = 25.0
	hud._forecast_accum = 0.0
	hud._process(0.1)
	_ck(hud._o2_forecast_label.text == first, "прогноз не обновляется чаще 4 раз в секунду")
	hud._process(0.15)
	_ck(hud._o2_forecast_label.text != first, "через 0.25 с игрового времени прогноз обновился")
	var before_pause: String = hud._o2_forecast_label.text
	var time_before: float = inv._inventory_time
	get_tree().paused = true
	await get_tree().create_timer(0.35, true).timeout
	get_tree().paused = false
	_ck(is_equal_approx(inv._inventory_time, time_before), "на паузе игровое время инвентаря не идёт")
	_ck(hud._o2_forecast_label.text == before_pause, "на паузе прогноз не обновляется")
