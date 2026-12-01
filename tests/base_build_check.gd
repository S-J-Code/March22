extends SceneTree
# Проверка режима строительства базы и новых станков (генератор O2 + синтезатор пайков).
# Гоняет реальный main.tscn на отдельном слоте сохранения.

var main: Node = null
var t: int = 0
var checks: int = 0
var fails: int = 0

var phase: int = 0
var base_checked: bool = false
var saved_entries: int = 0
var saved_reservoir: float = 0.0
var saved_out: int = 0
var leaving: bool = false
var mine_visited: bool = false

const TEST_SLOT: String = "__build_test"


func ck(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  OK   ", label)
	else:
		fails += 1
		print("  FAIL ", label)


func _initialize() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _db_item(id: String) -> ItemData:
	var gdb: Node = root.get_node_or_null("GameDB")
	return gdb.call("make_item_data", id) as ItemData


func _grant(inv: InventoryComponent, id: String, count: int) -> void:
	var it: ItemData = _db_item(id)
	if it != null:
		inv.add_item(it, count, {})


func _physics_process(_delta: float) -> bool:
	t += 1
	if t < 5:
		return false

	if t == 5:
		main.save_manager.create_new_game(TEST_SLOT)
		main._enter_level_session(0)
		return false

	if main._is_transitioning:
		return false

	# ── Фаза A: стартовая база и чертежи ──
	if main.current_level == 0 and main.base_world != null and not base_checked:
		base_checked = true
		_check_start_layout()
		_check_blueprints()
		_check_validation()
		_check_built_station()
		_check_o2_station()
		_check_ration_fab()
		_check_save_snapshot()
		leaving = true
		main._enter_level_session(1)
		return false

	# ── Фаза B: спуск в шахту выгружает базу, возврат восстанавливает постройки ──
	if leaving and not mine_visited and main.current_level == 1 and main.mine_level != null:
		mine_visited = true
		ck(main.base_world == null, "база выгружена при спуске в шахту")
		main._enter_level_session(0)
		return false

	if mine_visited and main.current_level == 0 and main.base_world != null:
		var bw = main.base_world
		ck(bw.built_entries.size() == saved_entries,
			"после возврата построек: %d (ожидалось %d)" % [bw.built_entries.size(), saved_entries])
		ck(bw.built_modules.size() == 0, "модулей на базе после возврата: 0 (Мастерская отключена)")
		ck(bw.o2_gen != null and bw.ration_fab != null, "генератор O2 и синтезатор восстановлены")
		if bw.o2_gen != null:
			# Резервуар мог слегка уменьшиться: за время перехода станок дозаряжал баллон в слоте.
			ck(bw.o2_gen.reservoir_o2 <= saved_reservoir + 0.01 and bw.o2_gen.reservoir_o2 > saved_reservoir - 100.0,
				"резервуар O2 восстановлен: %.0f (было %.0f)" % [bw.o2_gen.reservoir_o2, saved_reservoir])
		if bw.ration_fab != null:
			var out_total: int = 0
			for i in range(bw.ration_fab.get_loot_slot_count()):
				var sd: Dictionary = bw.ration_fab.get_loot_slot(i)
				if sd.get("item") != null:
					out_total += int(sd.get("count", 0))
			ck(out_total == saved_out, "лоток синтезатора восстановлен: %d" % out_total)
		ck(main.o2_window != null and main.ration_window != null, "окна новых станков созданы")
		if bw.o2_gen != null:
			bw.o2_gen.interact(main.player)
			ck(main.o2_window.visible and main.o2_window.current_station == bw.o2_gen,
				"ЛКМ по генератору O2 открывает его окно")
		if bw.ration_fab != null:
			bw.ration_fab.interact(main.player)
			ck(main.ration_window.visible and main.ration_window.current_station == bw.ration_fab,
				"ЛКМ по синтезатору открывает его окно")
		DirAccess.remove_absolute("user://saves/%s.json" % TEST_SLOT)
		print("RESULT checks=%d fails=%d" % [checks, fails])
		return true

	if t > 3000:
		ck(false, "таймаут: переходы не завершились")
		print("RESULT checks=%d fails=%d" % [checks, fails])
		return true

	return false


# ─── Проверки ────────────────────────────────────────────────
func _check_blueprints() -> void:
	var bw = main.base_world
	var bps: Array = bw.get_blueprints()
	ck(bps.size() == 6, "доступных чертежей (без enabled:false): %d" % bps.size())
	ck(not bw.get_blueprint("bp_o2_gen").is_empty(), "чертёж O2-генератора найден")
	ck(bw.get_blueprint("bp_module_workshop").is_empty() and bw.get_blueprint("bp_module_biolab").is_empty(),
		"модули Мастерская/Био-лаб отключены (enabled:false) и не в списке")
	var fab_bp: Dictionary = bw.get_blueprint("bp_ration_fab")
	var ings: Array = fab_bp.get("ingredients", [])
	ck(ings.size() == 3 and str(fab_bp.get("placement", "")) == "indoor",
		"чертёж синтезатора: indoor и 3 ингредиента")


func _check_start_layout() -> void:
	var bw = main.base_world
	ck(bw.chest != null and bw.ore_sorter != null and bw.elevator_pad != null and bw.workbench != null,
		"стартовый минимум: сундук, сортировщик, бур-лифт, верстак")
	ck(bw.o2_gen == null and bw.battery_charger == null,
		"зарядник/генератор O2 на старте отсутствуют (их строит игрок)")
	ck(bw.built_entries.is_empty(), "список построек на старте пуст")
	ck(main.build_controller != null and is_instance_valid(main.build_controller),
		"контроллер строительства создан вместе с базой")


func _check_validation() -> void:
	var ctrl = main.build_controller
	var inv: InventoryComponent = main.player.inventory
	_grant(inv, "ore_korit", 40)
	_grant(inv, "ore_vyaznik", 20)
	_grant(inv, "ore_lumit", 12)
	_grant(inv, "ore_valf", 24)
	_grant(inv, "mite_legs", 4)

	ctrl.select_blueprint("bp_o2_gen")
	ck(ctrl.get_selected_blueprint_id() == "bp_o2_gen", "призрак переключился на генератор O2")
	ck(ctrl._validate_placement(Vector3(2.0, 0.0, -4.0)), "станок внутри Хаба — зелёный")
	ck(not ctrl._validate_placement(Vector3(12.0, 0.0, 8.0)), "станок снаружи модуля — красный")

	ctrl.select_blueprint("bp_solar_array")
	ck(not ctrl._validate_placement(Vector3(2.0, 0.0, -4.0)), "солнечный массив внутри модуля ставить нельзя")
	ck(ctrl._validate_placement(Vector3(12.0, 0.0, 8.0)), "солнечный массив снаружи ставится")
	ck(not ctrl._validate_placement(Vector3(25.0, 0.0, 0.0)), "за валом кратера строить нельзя")


func _check_built_station() -> void:
	var bw = main.base_world
	var ctrl = main.build_controller
	var inv: InventoryComponent = main.player.inventory
	ctrl.set_build_mode(true)
	ck(ctrl.is_active and main.build_panel.visible, "режим строительства включён, панель видна")
	ck(main.player.build_mode_active, "ЛКМ-инструменты игрока заблокированы в стройке")

	var korit_before: int = inv.count_item_id("ore_korit")
	ctrl.select_blueprint("bp_o2_gen")
	ctrl._snapped_pos = Vector3(2.0, 0.0, -4.0)
	ctrl._can_place = true
	var placed: bool = ctrl.try_confirm_placement()
	ck(placed, "генератор O2 построен в Хабе")
	ck(bw.o2_gen != null and bw.o2_gen.global_position.distance_to(Vector3(2.0, 0.0, -4.0)) < 0.05,
		"генератор стоит в точке (2, 0, -4)")
	ck(inv.count_item_id("ore_korit") == korit_before - 6, "списано 6 Корита за постройку")
	ck(bw.built_entries.size() == 1, "запись постройки добавлена в built_entries")

	# Модуль «Мастерская» снаружи кратера
	ctrl.select_blueprint("bp_module_workshop")
	ck(ctrl.get_selected_blueprint_id() != "bp_module_workshop", "отключённый чертёж не выбирается")
	ck(bw.built_modules.size() == 0 and bw.get_all_modules().size() == 1, "модулей на базе: 1 (только Хаб)")

	# Синтезатор пайков внутри Хаба — нужен для следующей проверки
	ctrl.select_blueprint("bp_ration_fab")
	ctrl._snapped_pos = Vector3(-2.0, 0.0, -4.5)
	ctrl._can_place = true
	ck(ctrl.try_confirm_placement(), "синтезатор пайков построен в Хабе")

	ctrl.set_build_mode(false)
	ck(not ctrl.is_active and not main.build_panel.visible, "режим строительства выключен")


func _check_o2_station() -> void:
	var bw = main.base_world
	var inv: InventoryComponent = main.player.inventory
	var surv: SuitSurvivalComponent = main.player.survival
	var st = bw.o2_gen
	if st == null:
		ck(false, "генератор O2 отсутствует — проверки заправки пропущены")
		return

	if inv.o2_tank_slot.get("item") == null:
		inv.o2_tank_slot = {"item": _db_item("o2_tank"), "count": 1, "meta": {"charge": 10.0, "max_charge": 100.0}}
	else:
		inv.o2_tank_slot["meta"]["charge"] = 10.0
		inv.o2_tank_slot["meta"]["max_charge"] = 100.0
	surv.oxygen = 10.0

	var res_before: float = st.reservoir_o2
	var msg: String = st.quick_refill_equipped(main.player)
	ck(float(inv.o2_tank_slot["meta"].get("charge", 0.0)) > 99.0,
		"быстрая заправка надетого баллона: %s" % msg)
	ck(st.reservoir_o2 < res_before - 80.0, "резервуар израсходован на заправку")
	ck(surv.oxygen > 99.0, "O2 костюма синхронизирован с баллоном")

	# Пустой резервуар — фильтр требует Вязник
	st.reservoir_o2 = 0.0
	var before_pack: int = inv.count_item_id("ore_vyaznik")
	ck(st.reload_filter(inv, bw.chest), "фильтр подпитан Вязником")
	ck(st.reservoir_o2 >= BaseStationsImpl.OxygenGeneratorStation.MAX_RESERVOIR - 0.5,
		"резервуар снова полон: %.0f" % st.reservoir_o2)
	ck(inv.count_item_id("ore_vyaznik") == before_pack - 1, "списан 1 Вязник")

	# Запасной баллон заряжается в фоне
	var spare: ItemData = _db_item("o2_tank")
	st.tank_slots[0] = {"item": spare, "count": 1, "meta": {"charge": 0.0, "max_charge": 100.0}}
	st._process(1.0)
	var fill: float = float(st.tank_slots[0]["meta"].get("charge", 0.0))
	ck(fill > 20.0 and fill < 30.0, "запасной баллон заряжается со скоростью ~25 ед./с (got %.1f)" % fill)


func _check_ration_fab() -> void:
	var bw = main.base_world
	var inv: InventoryComponent = main.player.inventory
	var st = bw.ration_fab
	if st == null:
		ck(false, "синтезатор пайков отсутствует — проверки синтеза пропущены")
		return
	ck(st.get_recipe_list().size() == 3, "у синтезатора 3 рецепта")

	var korit_before: int = inv.count_item_id("ore_korit")
	var lumit_before: int = inv.count_item_id("ore_lumit")
	ck(st.start_recipe("water_condense", inv, bw.chest), "запущен синтез фляг воды")
	ck(inv.count_item_id("ore_korit") == korit_before - 1 and inv.count_item_id("ore_lumit") == lumit_before - 1,
		"ингредиенты воды списаны")
	ck(not st.start_recipe("bio_ration", inv, bw.chest), "второй заказ не запускается поверх активного")
	st._process(3.1)
	var out_total: int = 0
	var has_water: bool = false
	for i in range(st.get_loot_slot_count()):
		var sd: Dictionary = st.get_loot_slot(i)
		if sd.get("item") != null:
			out_total += int(sd.get("count", 0))
			if (sd["item"] as ItemData).id == "water_pack":
				has_water = true
	ck(out_total == 2 and has_water, "синтез выдал 2 фляги воды в лоток")

	var in_pack_before: int = inv.count_item_id("water_pack")
	var moved: int = st.take_all_output(inv)
	ck(moved == 2 and inv.count_item_id("water_pack") == in_pack_before + 2, "«Забрать всё» переложило фляги в рюкзак")

	# Оставляем батончик в лотке, чтобы проверить сохранение
	_grant(inv, "mite_legs", 3)
	_grant(inv, "ore_vyaznik", 3)
	ck(st.start_recipe("bio_ration", inv, bw.chest), "запущен синтез сухпайков")
	st._process(4.1)


func _check_save_snapshot() -> void:
	var bw = main.base_world
	main.save_manager.capture_base_stations(bw)
	var st: Dictionary = main.save_manager.data.get("base_stations", {})
	saved_entries = (st.get("built_entries", []) as Array).size()
	ck(saved_entries >= 2, "в сейв попало построек: %d" % saved_entries)
	ck(st.has("o2_gen") and st.has("ration_fab"), "состояние новых станков сохраняется")
	if bw.o2_gen != null:
		saved_reservoir = bw.o2_gen.reservoir_o2
	saved_out = 0
	if bw.ration_fab != null:
		for i in range(bw.ration_fab.get_loot_slot_count()):
			var sd: Dictionary = bw.ration_fab.get_loot_slot(i)
			if sd.get("item") != null:
				saved_out += int(sd.get("count", 0))
	ck(saved_out == 2, "в лотке синтезатора 2 сухпайка перед сохранением (got %d)" % saved_out)