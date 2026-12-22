extends Node

@onready var root := get_tree().root
# Проверка RPG-слоя: XP и цена апгрейда, стамина/бег, прогрессирующий перегруз,
# прыжок клеща, таблица весов предметов и сохранение характеристик.
# Запуск: godot --headless --path <proj> res://tests/rpg_stats_check.tscn

const TEST_SLOT: String = "__rpg_stats_test"
const MITE_SPAWN_Z: float = 3.5

var checks: int = 0
var fails: int = 0

var _stage: int = 0
var _ticks: int = 0
var _started_ms: int = 0

var _player: PlayerController = null
var _mite: CaveMite = null
var _mite_z_start: float = 0.0
var _leap_seen: bool = false

var _inv: InventoryComponent = null
var _stats: PlayerStatsComponent = null
var _surv: SuitSurvivalComponent = null
var _sm: SaveManager = null

var _xp_signal_hits: int = 0
var _stats_signal_hits: int = 0


func ck(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  OK   ", label)
	else:
		fails += 1
		print("  FAIL ", label)


func _on_xp_gained(_amount: int, _reason: String) -> void:
	_xp_signal_hits += 1


func _on_stats_changed() -> void:
	_stats_signal_hits += 1


func _ready() -> void:
	set_physics_process(false)
	_initialize.call_deferred()


func _initialize() -> void:
	set_physics_process(true)
	print("── RPG: XP, характеристики, стамина, перегруз, прыжок ──")
	_inv = InventoryComponent.new()
	_inv.name = "TestInventory"
	root.add_child(_inv)

	_stats = PlayerStatsComponent.new()
	_stats.name = "TestStats"
	root.add_child(_stats)

	_surv = SuitSurvivalComponent.new()
	_surv.name = "TestSurvival"
	root.add_child(_surv)
	_surv.set_process(false)   # тикаем вручную, детерминированно

	_sm = SaveManager.new()
	_sm.name = "TestSaveManager"
	root.add_child(_sm)

	# Пол + игрок + клещ для проверки прыжка
	var floor_body := StaticBody3D.new()
	floor_body.collision_layer = 2
	floor_body.collision_mask = 0
	var fcol := CollisionShape3D.new()
	var fbox := BoxShape3D.new()
	fbox.size = Vector3(60.0, 0.5, 60.0)
	fcol.shape = fbox
	floor_body.add_child(fcol)
	floor_body.position = Vector3(0.0, -0.25, 0.0)
	root.add_child(floor_body)

	var pscene: PackedScene = load("res://scenes/player.tscn")
	_player = pscene.instantiate() as PlayerController
	_player.name = "TestPlayer"
	root.add_child(_player)
	_player.add_to_group("player")
	_player.global_position = Vector3(0.0, 0.8, 0.0)

	_mite = CaveMite.new()
	_mite.name = "TestMite"
	root.add_child(_mite)
	_mite.global_position = Vector3(0.0, 0.1, MITE_SPAWN_Z)
	_mite._leap_cd = 0.0     # прыжок доступен сразу
	_mite_z_start = MITE_SPAWN_Z

	_started_ms = Time.get_ticks_msec()
	_stage = 1


func _physics_process(_delta: float) -> void:
	if _step():
		get_tree().quit(1 if fails else 0)


func _step() -> bool:
	if _stage == 1:
		_stage = 2
		_data_checks()
		_stamina_checks()
		_weight_checks()
		_ui_checks()
		_save_checks()
		return false

	if _stage == 2:
		_ticks += 1
		if _mite != null and is_instance_valid(_mite) and _mite._leap_phase != CaveMite.LeapPhase.NONE:
			_leap_seen = true
		if _ticks >= 200 or Time.get_ticks_msec() - _started_ms > 60000:
			_stage = 3
		return false

	if _stage == 3:
		_stage = 4
		_leap_checks()
		_cleanup()
		print("")
		print("RESULT checks=%d fails=%d" % [checks, fails])
		return true

	return true


# ── Чтение баланса из GameDB (тесты не должны пинить устаревшие числа) ──
func _rpg_cfg() -> Dictionary:
	var db: Node = root.get_node_or_null("GameDB")
	if db == null:
		return {}
	return db.player_rpg.get("rpg_stats", {}) as Dictionary


func _item_w(id: String) -> float:
	var db: Node = root.get_node_or_null("GameDB")
	if db == null:
		return -1.0
	var it: ItemData = db.make_item_data(id)
	return it.weight if it != null else -1.0


# ── XP, цена апгрейда, производные бонусы ─────────────────────
func _data_checks() -> void:
	var st := PlayerStatsComponent.new()
	root.add_child(st)
	st.xp_gained.connect(_on_xp_gained)
	st.stats_changed.connect(_on_stats_changed)

	ck(st.xp == 0 and st.total_xp_earned == 0, "новый диггер: 0 XP")
	ck(st.strength == 1 and st.agility == 1 and st.engineering == 1, "все характеристики стартуют с 1")
	var rpg: Dictionary = _rpg_cfg()
	var base_cost: int = roundi(GameDB.talents.ranks.rank_2)

	var base_w: float = float(rpg.get("base_weight_limit", 20.0))
	var wps: float = float(rpg.get("weight_per_str", 1.5))
	ck(st.get_upgrade_cost("strength") == base_cost,
		"первый апгрейд стоит %d XP (порог GameDB)" % base_cost)

	st.set_area("depth_1")
	st.award("kill", 0)
	st.award("kill", -10)
	ck(st.xp == 0 and _xp_signal_hits == 0, "нулевой и отрицательный XP игнорируются")
	for i in 4:
		st.award("kill", 25)
	ck(st.xp == base_cost and _xp_signal_hits == 4, "XP начислен")
	ck(not st.allocate([20000,0,0], st.revision), "в рейде нельзя тратить XP")
	st.set_area("base")
	ck(st.allocate([20000,0,0], st.revision), "вложение в силу")
	ck(st.strength == 2 and st.xp == 0, "сила 2")
	ck(st.get_upgrade_cost("strength") == 40, "до следующего ранга 40 XP")
	st.load_save_data({"schema_version":2,"invested":[120000,30000,30000]})
	ck(st.strength == 4, "сила 4 по порогу")

	ck(is_equal_approx(st.get_max_comfortable_weight(), base_w + wps * float(st.strength - 1)),
		"комфортный вес: %.0f + %.1f/ур. Силы = %.1f кг" % [base_w, wps, st.get_max_comfortable_weight()])
	ck(is_equal_approx(st.get_max_stamina(), 106.0), "стамина от силы")

	st.load_save_data({})
	ck(st.strength == 1 and st.xp == 0, "load_save_data({}) сбрасывает диггера к старту (новая игра)")
	st.load_save_data({"strength": 1, "endurance": 2, "xp": 40, "total_xp_earned": 90})
	ck(st.strength == 1 and st.agility == 1 and st.xp == 90, "load_save_data читает значения")
	var base_st: float = float(rpg.get("base_stamina", 100.0))
	var per_end: float = float(rpg.get("stamina_per_end", 2.0))
	ck(is_equal_approx(st.get_max_stamina(), base_st + per_end * float(st.strength - 1)),
		"Выносливость 2 даёт %.0f стамины" % st.get_max_stamina())
	var regen_lvl: float = float(rpg.get("end_stamina_regen_per_lvl", 0.05))
	ck(is_equal_approx(st.get_stamina_regen_mult(), 1.0 + regen_lvl * float(st.agility - 1)),
		"реген стамины +%.0f%%/ур. Выносливости" % (regen_lvl * 100.0))

	st.load_save_data({"schema_version":2,"invested":[0,20000,20000]})
	ck(is_equal_approx(st.get_agility_speed_mult(), 1.0 + float(rpg.get("agi_speed_bonus_per_lvl", 0.01))),
		"Ловкость 2: +%.0f%% скорости" % (float(rpg.get("agi_speed_bonus_per_lvl", 0.01)) * 100.0))
	ck(is_equal_approx(st.get_dig_speed_mult(), 1.0 + float(rpg.get("eng_dig_speed_per_lvl", 0.05))),
		"Инженерия 2: +%.0f%% к бурению" % (float(rpg.get("eng_dig_speed_per_lvl", 0.05)) * 100.0))
	ck(is_equal_approx(st.get_battery_drain_mult(), 1.0 - float(rpg.get("eng_battery_reduction_per_lvl", 0.02))),
		"Инженерия 2: -%.0f%% к расходу батареи" % (float(rpg.get("eng_battery_reduction_per_lvl", 0.02)) * 100.0))
	ck(is_equal_approx(st.get_base_survival_drain_mult(), 0.98), "инженерия снижает расход")

	# ── Ловкость: шанс крита (x2 урон) ──
	st.load_save_data({"agility": 1})
	ck(is_equal_approx(st.get_crit_chance(), 0.0), "Ловкость 1: шанса крита нет")
	var per_agi: float = float(rpg.get("crit_chance_per_agi", 0.01))
	st.load_save_data({"schema_version":2,"invested":[10000,60000,10000]})
	ck(is_equal_approx(st.get_crit_chance(), per_agi * 2.0),
		"Ловкость 3: шанс крита %.1f%% (получено %.3f)" % [per_agi * 200.0, st.get_crit_chance()])
	ck(is_equal_approx(st.get_crit_damage_mult(), 2.0), "критический удар бьёт вдвое сильнее")
	seed(424242)
	var crits: int = 0
	for i in range(4000):
		if st.roll_crit():
			crits += 1
	var expected_crits: float = 4000.0 * per_agi * 2.0
	ck(float(crits) > expected_crits * 0.5 and float(crits) < expected_crits * 1.5,
		"на 4000 выстрелов крит срабатывает ~%.1f%% (%d)" % [per_agi * 200.0, crits])
	var cap_agi: int = int(ceil(float(rpg.get("crit_chance_max", 0.5)) / maxf(per_agi, 0.0001))) + 5
	st.set_stat_bonuses({"agility":cap_agi})
	ck(is_equal_approx(st.get_crit_chance(), float(rpg.get("crit_chance_max", 0.5))),
		"шанс крита упирается в потолок %.0f%%" % (float(rpg.get("crit_chance_max", 0.5)) * 100.0))
	st.set_stat_bonuses({})
	st.load_save_data({})

	# Перегруз: границы 5 ступеней при лимите 20 кг (Сила 1)
	var e0: Dictionary = st.get_encumbrance_info(16.0)
	var e1: Dictionary = st.get_encumbrance_info(17.5)
	var e2: Dictionary = st.get_encumbrance_info(21.0)
	var e3: Dictionary = st.get_encumbrance_info(26.0)
	var e4: Dictionary = st.get_encumbrance_info(31.0)
	ck(int(e0["tier"]) == 0 and str(e0["name"]) == "Норма", "16/20 кг — Норма")
	ck(int(e1["tier"]) == 1 and str(e1["name"]) == "Нагрузка", "17.5/20 кг — Нагрузка")
	ck(int(e2["tier"]) == 2 and str(e2["name"]) == "Перегруз I", "21/20 кг — Перегруз I")
	ck(int(e3["tier"]) == 3 and str(e3["name"]) == "Тяжёлый перегруз II", "26/20 кг — Тяжёлый перегруз II")
	ck(int(e4["tier"]) == 4 and str(e4["name"]) == "Критичный перегруз III", "31/20 кг — Критичный перегруз III")
	ck(bool(e0["can_sprint"]) and bool(e2["can_sprint"]), "бег доступен до tier 2")
	ck(not bool(e3["can_sprint"]) and not bool(e4["can_sprint"]), "бег заблокирован с tier 3")
	ck(float(e2["speed_mult"]) < 1.0 and float(e3["speed_mult"]) < float(e2["speed_mult"]), "скорость падает с ростом перегруза")
	ck(str(e4["tooltip"]).contains("Вес:"), "тултип перегруза заполнен")

	# Сила смягчает штрафы
	var strong := PlayerStatsComponent.new()
	root.add_child(strong)
	strong.load_save_data({"schema_version":2,"invested":[200000,60000,60000]})
	var se4: Dictionary = strong.get_encumbrance_info(31.0)
	ck(float(se4["speed_mult"]) > float(e4["speed_mult"]), "Сила 5 смягчает штраф скорости (%.3f > %.3f)" % [float(se4["speed_mult"]), float(e4["speed_mult"])])
	ck(is_equal_approx(strong.get_max_comfortable_weight(), base_w + wps * 4.0),
		"Сила 5: комфортный вес %.1f кг" % strong.get_max_comfortable_weight())


# ── Стамина, бег и расход ─────────────────────────────────────
func _stamina_checks() -> void:
	_surv.bind_inventory(_inv)
	_surv.bind_stats(_stats)
	_stats.load_save_data({"strength": 1, "agility": 1, "endurance": 1, "engineering": 1})
	_surv.reset_suit()

	ck(is_equal_approx(_surv.max_stamina, 100.0), "стамина синхронизирована со статами (100)")

	# 1. Бег тратит sprint_stamina_drain стамины в секунду (из GameDB)
	var sp_cfg: Dictionary = {}
	var dbn: Node = root.get_node_or_null("GameDB")
	if dbn != null:
		sp_cfg = dbn.player_rpg.get("sprint_and_dodge", {}) as Dictionary
	var sprint_drain: float = float(sp_cfg.get("sprint_stamina_drain", 20.0))
	var stamina_regen: float = float(sp_cfg.get("stamina_regen", 2.0))
	_surv.set_external_factors(0.5, true, true)
	for i in range(60):
		_surv._process(1.0 / 60.0)
	ck(_surv.is_sprinting, "бег активен при полной стамине")
	ck(absf(_surv.stamina - (100.0 - sprint_drain)) < 0.7,
		"за 1 с бега стамина упала на ~%.0f (%.1f)" % [sprint_drain, _surv.stamina])
	ck(_surv._survival_o2_mult > 1.5, "бег усиливает расход O2 (x%.2f)" % _surv._survival_o2_mult)
	ck(_surv._survival_food_mult > 2.0, "бег усиливает расход еды/воды (x%.2f)" % _surv._survival_food_mult)

	# 2. Критичный перегруз блокирует бег
	_surv.set_external_factors(0.5, true, true)
	_surv.current_weight_kg = 31.0
	_surv._process(1.0 / 60.0)
	ck(not _surv.is_sprinting, "критичный перегруз запрещает бег")
	ck(absf(_surv._survival_o2_mult - 2.0) < 0.35, "перегруз увеличивает расход O2 (x%.2f)" % _surv._survival_o2_mult)

	# 3. Долгий бег -> истощение (ловиим момент срабатывания: дальше стамина
	# уже восстанавливается, а истощение снимается само при 20%)
	_surv.set_external_factors(0.5, true, true)
	var exhausted_seen: bool = false
	var ticks_to_exhaust: int = 0
	for i in range(60 * 20):
		_surv._process(1.0 / 60.0)
		ticks_to_exhaust += 1
		if _surv.is_exhausted:
			exhausted_seen = true
			break
	ck(exhausted_seen, "длительный бег приводит к истощению (%.1f с)" % (float(ticks_to_exhaust) / 60.0))
	ck(_surv.stamina <= 0.01, "стамина обнулилась в момент истощения (%.2f)" % _surv.stamina)
	ck(not _surv.is_sprinting, "истощённый диггер не бежит")

	# 4. Восстановление
	_surv.set_external_factors(0.5, true, false)
	for i in range(60):
		_surv._process(1.0 / 60.0)
	ck(absf(_surv.stamina - stamina_regen) < 1.0,
		"реген стамины ~%.0f/с (%.1f)" % [stamina_regen, _surv.stamina])
	ck(_surv.is_exhausted, "истощение держится, пока стамина < 20%")
	for i in range(60 * 30):
		_surv._process(1.0 / 60.0)
		if not _surv.is_exhausted:
			break
	ck(not _surv.is_exhausted, "истощение снято при стамине >= 20%")

	# 5. Без привязанных статов система не ломается
	_surv.player_stats = null
	_surv.set_external_factors(0.5, true, true)
	_surv._process(1.0 / 60.0)
	ck(not _surv.is_sprinting and is_equal_approx(_surv._survival_o2_mult, 1.0), "без статов бег отключён, расход базовый")
	_surv.bind_stats(_stats)


# ── Таблица весов ─────────────────────────────────────────────
func _weight_checks() -> void:
	var drill: ItemData = _inv.hand_right_slot.get("item") as ItemData
	ck(drill != null and drill.id == "tool_drill" and is_equal_approx(drill.weight, _item_w("tool_drill")), "вес дезинтегратора из GameDB (лежит в правой руке)")
	ck(is_equal_approx((_inv.belt_slots[0].get("item") as ItemData).weight, 0.06), "вес файера 0.06 кг (пояс)")
	ck(is_equal_approx((_inv.belt_slots[1].get("item") as ItemData).weight, 0.08), "вес заплатки 0.08 кг (пояс)")
	ck(is_equal_approx((_inv.hand_left_slot.get("item") as ItemData).weight, 1.2), "вес лазерного пистолета 1.2 кг (левая рука)")
	# Стартовый рюкзак кладёт батарею в слот 4 — ищем по id, а не по индексу.
	var bp_battery: ItemData = null
	for s in _inv.backpack_slots:
		var it: ItemData = s.get("item") as ItemData
		if it != null and it.id == "battery":
			bp_battery = it
			break
	ck(bp_battery != null and is_equal_approx(bp_battery.weight, 1.0), "вес запасного аккумулятора 1.0 кг (рюкзак)")
	ck(is_equal_approx(_inv.o2_tank_slot.item.weight, 1.2), "вес баллона O2 1.2 кг")
	ck(is_equal_approx(_inv.battery_slot.item.weight, 1.0), "вес аккумулятора 1.0 кг")
	var ore_can_w: float = _item_w("ore_canister")
	var slag_can_w: float = _item_w("slag_canister")
	ck(is_equal_approx(_inv.ore_canister_slot.item.weight, ore_can_w), "вес канистры руды %.1f кг" % ore_can_w)
	ck(is_equal_approx(_inv.slag_canister_slot.item.weight, slag_can_w), "вес бака шлака %.1f кг" % slag_can_w)
	ck(is_equal_approx(InventoryComponent.CANISTER_FULL_EXTRA_WEIGHT, 5.0), "полная канистра добавляет до 5 кг")

	var all_light: bool = true
	for def_id in OreCatalog.ORE_DEFS.keys():
		var w: float = float(OreCatalog.ORE_DEFS[def_id]["weight"])
		if w < 0.15 or w > 0.25:
			all_light = false
	var ore_it: ItemData = OreCatalog.make_ore_item(ChunkData.MaterialType.ORE_LUMIT)
	ck(all_light and ore_it.weight >= 0.15 and ore_it.weight <= 0.25, "вес всех руд в диапазоне 0.15-0.25 кг")

	var start_weight: float = _inv.get_total_weight()
	ck(start_weight > 8.0 and start_weight < 20.0, "стартовый вес диггера ~%.1f кг (ниже лимита 20)" % start_weight)
	ck(_inv.get_weight_ratio() < 1.0, "стартовый набор не перегружен")

	# ── Один и тот же контейнер весит одинаково на спине и в рюкзаке ──
	var inv2 := InventoryComponent.new()
	root.add_child(inv2)
	ck(inv2.ore_canister_slot.item != null, "второй инвентарь получил стартовый набор")
	var base_w: float = inv2.get_total_weight()
	inv2.ore_canister_slot.meta["total"] = 100.0
	var full_equipped: float = inv2.get_total_weight()
	ck(absf(full_equipped - base_w - 5.0) < 0.001,
		"полная канистра на спине добавляет 5 кг руды поверх тары (%.2f)" % (full_equipped - base_w))
	ck(absf(InventoryComponent.compute_item_weight(inv2.ore_canister_slot.item, 1, inv2.ore_canister_slot.meta) - (ore_can_w + 5.0)) < 0.001,
		"экипированная канистра считается как тара %.1f + руда 5.0 = %.1f кг" % [ore_can_w, ore_can_w + 5.0])
	ck(inv2.unequip_to_backpack("ore_canister"), "канистра руды снята в рюкзак")
	ck(absf(inv2.get_total_weight() - full_equipped) < 0.001,
		"та же канистра в рюкзаке весит столько же (%.2f vs %.2f)" % [inv2.get_total_weight(), full_equipped])
	var bp_full_w: float = -1.0
	for s in inv2.backpack_slots:
		if s.item != null and s.item.id == "ore_canister" and float(s.meta.get("total", 0.0)) > 99.0:
			bp_full_w = InventoryComponent.compute_item_weight(s.item, s.count, s.meta)
	ck(absf(bp_full_w - (ore_can_w + 5.0)) < 0.001,
		"вес полной канистры в рюкзаке = %.1f кг (получено %.2f)" % [ore_can_w + 5.0, bp_full_w])

	# Доля веса считается от лимита Силы, а не от старой константы 25 кг
	var st_lim := PlayerStatsComponent.new()
	root.add_child(st_lim)
	var limit: float = st_lim.get_max_comfortable_weight()
	ck(absf(_inv.get_weight_ratio(limit) - _inv.get_total_weight() / limit) < 0.0001,
		"доля веса считается от лимита Силы (%.1f кг)" % limit)
	ck(not is_equal_approx(_inv.get_weight_ratio(), _inv.get_weight_ratio(limit)),
		"лимит 25 кг по умолчанию больше не подменяет лимит Силы (%.2f кг)" % limit)
	root.remove_child(inv2)
	inv2.free()



# ── Окно персонажа и HUD: 3 колонки, полоска STA, бейдж перегруза ──
func _ui_checks() -> void:
	var win := CharacterWindowUI.new()
	root.add_child(win)
	win.bind_inventory(_inv)
	win.bind_survival(_surv)
	win.bind_stats(_stats)
	win._do_refresh_all()

	ck(win._fixed_slot_uis.size() == InventoryComponent.CHEST_SIZE + InventoryComponent.BELT_SIZE + 1 + 6,
		"окно персонажа собрало %d фиксированных слотов (2 кармана + 4 пояс + батарея + 6 плиток снаряжения)" % win._fixed_slot_uis.size())
	ck(win._bp_slot_uis.size() == _inv.get_backpack_capacity(),
		"сетка рюкзака построена по ёмкости предмета (%d ячеек)" % win._bp_slot_uis.size())
	ck(win.talent_panel.cards.size() == 3, "три ветки талантов")
	ck(str(win._weight_lbl.text).contains("Вес:"), "полоска веса подписана (%s)" % str(win._weight_lbl.text))
	ck(str(win._weight_lbl.text).contains("Норма"), "стартовый вес — Норма")
	ck(str((win._suit_row["value"] as Label).text).contains("/"), "строка состояния костюма заполнена значением через / (%s)" % str((win._suit_row["value"] as Label).text))
	ck(str((win._breach_row["value"] as Label).text) == "0 / %d" % _surv.get_breach_limit(), "строка пробоин показывает 0 / лимит (%s)" % str((win._breach_row["value"] as Label).text))
	ck(str((win._food_row["title"] as Label).text) == "Еда" and str((win._water_row["title"] as Label).text) == "Вода", "строки еды и воды подписаны")
	ck(is_equal_approx((win._suit_row["bar"] as ProgressBar).value, _surv.integrity), "прогрессбар костюма синхронизирован")
	ck(is_equal_approx((win._food_row["bar"] as ProgressBar).value, _surv.food), "прогрессбар еды синхронизирован")
	ck(is_equal_approx((win._water_row["bar"] as ProgressBar).value, _surv.water), "прогрессбар воды синхронизирован")
	ck(str(win.talent_panel.status.text).contains("XP"), "строка опыта заполнена (%s)" % str(win.talent_panel.status.text))

	# Перегруз делает строку веса красной и добавляет дебафф на верхнюю панель
	_inv.ore_canister_slot.meta.total = 100.0
	_inv.slag_canister_slot.meta.slag = 100.0
	win._do_refresh_all()
	ck(str(win._weight_lbl.text).contains("Перегруз"), "при перегрузе подпись меняется (%s)" % str(win._weight_lbl.text))

	# Баффы и дебаффы переехали на верхнюю панель HUD (в окне персонажа их больше нет)
	var buff_bar := TopBuffBarUI.new()
	root.add_child(buff_bar)
	buff_bar.bind_sources(_surv, _inv, _stats)
	ck(buff_bar.get_debuff_count() >= 1, "верхняя панель показывает дебафф перегруза (%d)" % buff_bar.get_debuff_count())
	ck(buff_bar.get_buff_count() == 0, "без инъекторов баффов нет")
	_surv.apply_buff("adrenaline", 30.0)
	buff_bar.refresh()
	ck(buff_bar.get_buff_count() == 1, "адреналин показан баффом на верхней панели")
	_surv.remove_buff("adrenaline")
	buff_bar.refresh()
	ck(buff_bar.get_buff_count() == 0, "после снятия бафф исчез")
	_inv.ore_canister_slot.meta.total = 0.0
	_inv.slag_canister_slot.meta.slag = 0.0
	win._do_refresh_all()
	root.remove_child(buff_bar)
	buff_bar.free()

	# HUD: полоска стамины и бейдж перегруза
	var hud := HotbarUI.new()
	root.add_child(hud)
	hud.bind_inventory(_inv)
	hud.bind_survival(_surv)
	hud.bind_stats(_stats)
	hud.set_gameplay_active(true)
	hud._do_refresh_survival_hud()
	ck(hud._sta_bar != null, "в HUD появилась полоска STA")
	ck(hud._sta_bar != null and is_equal_approx(hud._sta_bar.value, _surv.stamina), "полоска STA показывает стамину (%.1f)" % _surv.stamina)
	ck(hud._enc_label != null and not hud._enc_label.visible, "бейдж перегруза скрыт без перегруза")
	_inv.ore_canister_slot.meta.total = 100.0
	_inv.slag_canister_slot.meta.slag = 100.0
	hud._do_refresh_survival_hud()
	ck(hud._enc_label.visible and str(hud._enc_label.text).contains("ПЕРЕГРУЗ"), "бейдж перегруза виден и подписан")
	_inv.ore_canister_slot.meta.total = 0.0
	_inv.slag_canister_slot.meta.slag = 0.0
	hud._do_refresh_survival_hud()

	root.remove_child(win)
	win.free()
	root.remove_child(hud)
	hud.free()


# ── Сохранение характеристик ──────────────────────────────────
func _save_checks() -> void:
	var st := PlayerStatsComponent.new()
	root.add_child(st)
	st.load_save_data({"xp":300})
	st.allocate([0,20000,0], st.revision)
	var xp_now: int = st.xp
	var total_now: int = st.total_xp_earned

	_sm.create_new_game(TEST_SLOT, 777001)
	_sm.capture_player_stats(st)
	_sm.save_game()

	var restored := PlayerStatsComponent.new()
	root.add_child(restored)
	ck(_sm.load_game(TEST_SLOT), "тестовый слот загружается")
	_sm.restore_player_stats(restored)
	ck(restored.xp == xp_now and restored.agility == 2, "XP и Ловкость пережили JSON-круг (xp=%d, agi=%d)" % [restored.xp, restored.agility])
	ck(restored.total_xp_earned == total_now, "total_xp_earned сохранён")
	ck(restored.strength == 1 and restored.engineering == 1, "остальные характеристики остались 1")

	# Старый сейв без раздела player_stats
	_sm.player_profile.erase("player_stats")
	_sm.save_game()
	_sm.load_game(TEST_SLOT)
	ck(not _sm.data.has("player_stats"), "характеристики не дублируются в мире")
	var legacy := PlayerStatsComponent.new()
	root.add_child(legacy)
	_sm.restore_player_stats(legacy)
	ck(legacy.xp == 0 and legacy.strength == 1, "отсутствие player_stats не ломает загрузку")

	var st2 := PlayerStatsComponent.new()
	root.add_child(st2)
	st2.load_save_data({"xp":137})
	var d: Dictionary = st2.get_save_data()
	var round: Variant = JSON.parse_string(JSON.stringify(d))
	var st3 := PlayerStatsComponent.new()
	root.add_child(st3)
	st3.load_save_data(round)
	ck(st3.xp == 137 and st3.total_xp_earned == 137, "get_save_data/load_save_data проходят JSON-круг")


# ── Прыжок клеща ──────────────────────────────────────────────
func _leap_checks() -> void:
	if _mite == null or not is_instance_valid(_mite):
		ck(false, "клещ существует")
		return
	ck(_leap_seen, "клещ выполнил прыжок (фаза WINDUP/AIR наблюдалась)")
	ck(_mite.global_position.z < _mite_z_start - 1.0, "клещ прыгнул вперёд (z %.2f -> %.2f)" % [_mite_z_start, _mite.global_position.z])
	ck(_mite._leap_cd > 0.0, "после прыжка взят кулдаун (%.2f с)" % _mite._leap_cd)
	if _player != null and is_instance_valid(_player) and _player.survival != null:
		ck(_player.survival.integrity <= 90.5, "прыжок повредил скафандр (целостность %.0f)" % _player.survival.integrity)
	else:
		ck(false, "у игрока есть компонент выживания")


func _cleanup() -> void:
	DirAccess.remove_absolute("user://saves/%s.json" % TEST_SLOT)