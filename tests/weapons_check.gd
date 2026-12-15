extends Node
# Запуск: godot --headless --path . res://tests/weapons_check.tscn
# Проверка нового оружия и верстака: динамит (вырезает породу, бьёт врагов, пишется в сейв,
# задевает игрока) и огнемёт (конус, расход топлива, поджог, заправка Вязником) + крафт.

const CD = preload("res://scripts/world/chunk_data.gd")
const OC = preload("res://scripts/inventory/ore_catalog.gd")
const INV = preload("res://scripts/inventory/inventory_component.gd")
const ISO: int = 128

var main: Node = null
var t: int = 0
var checks: int = 0
var fails: int = 0
var phase: String = ""
var started_ms: int = 0

const TEST_SLOT: String = "__weapons_test"


func ck(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  OK   ", label)
	else:
		fails += 1
		print("  FAIL ", label)


# Заправка/перезарядка теперь идут через таймер действия PlayerController —
# в тесте домалываем его вручную, чтобы получить результат сразу.
func _finish_timed_action(player) -> void:
	var guard: int = 0
	while player._action_timer > 0.0 and guard < 900:
		player._tick_timed_action(1.0 / 60.0)
		guard += 1


func _crit_per_agi() -> float:
	var db: Node = get_tree().root.get_node_or_null("GameDB")
	if db == null:
		return 0.01
	return float((db.player_rpg.get("rpg_stats", {}) as Dictionary).get("crit_chance_per_agi", 0.01))


func _loot(id: String, name: String) -> ItemData:
	return INV.make_loot_item(id, name, "TST", Color(0.6, 0.6, 0.6), 0.2, "", "", "")


func _recipe(rid: String) -> Dictionary:
	for r in CraftRecipes.get_all_recipes():
		if str(r["id"]) == rid:
			return r
	return {}


func _density(wm, gx: int, gz: int) -> int:
	return wm._get_global_density(gx, gz)


# Живые болты лазера в мире.
func _count_bolts(wm) -> int:
	var n: int = 0
	for ch in wm.get_children():
		if ch is LaserBolt:
			n += 1
	return n


func _find_rock(wm, start: Vector2i, ring: int) -> Vector2i:
	for r in range(0, ring + 1):
		for dz in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if r > 0 and absi(dx) != r and absi(dz) != r:
					continue
				var c := Vector2i(start.x + dx, start.y + dz)
				if _density(wm, c.x, c.y) >= ISO and wm._get_or_create_data(
						Vector2i(floori(float(c.x) / 16.0), floori(float(c.y) / 16.0))
					).get_material(c.x - floori(float(c.x) / 16.0) * 16, c.y - floori(float(c.y) / 16.0) * 16) == CD.MaterialType.ROCK:
					return c
	return Vector2i(-1, -1)


func _ready() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	started_ms = Time.get_ticks_msec()


func _physics_process(_delta: float) -> void:
	t += 1
	if t < 5:
		return

	if t == 5:
		main.save_manager.create_new_game(TEST_SLOT, 777333)
		main.save_menu.visible = false
		main._enter_level_session(1)
		phase = "mine"
		return

	if main._is_transitioning:
		return

	if phase == "mine" and main.current_level == 1 and main.world_manager != null:
		phase = "mine_done"
		var wm = main.world_manager
		var player = main.player
		var inv = player.inventory
		var chest = null   # на уровне шахты сундука нет

		# ══════════ A. Динамит: порода, враг, дельта в сейве ══════════
		var rock := _find_rock(wm, Vector2i(roundi(player.global_position.x) + 6, roundi(player.global_position.z) + 6), 8)
		ck(rock.x >= 0, "найдена каменная порода для подрыва %s" % str(rock))
		if rock.x < 0:
			main._enter_level_session(0)
			return

		var blast_pos := Vector3(float(rock.x), 0.3, float(rock.y))
		var enemy = wm.spawn_enemy_at(blast_pos + Vector3(1.0, 0.0, 0.0), "wpn_enemy", "cave_mite")
		enemy.set_physics_process(false)
		var hp_before: float = enemy.health.health
		var deltas_before: int = main.save_manager.get_level_delta_count(1)
		ck(_density(wm, rock.x, rock.y) >= ISO, "порода до взрыва цела (плотность %d)" % _density(wm, rock.x, rock.y))

		wm.spawn_dynamite(blast_pos, Vector3.ZERO)
		var dyn = null
		for ch in wm.get_children():
			if ch is DynamiteEntity:
				dyn = ch
		ck(dyn != null, "динамит создан в мире")
		dyn.freeze = true
		ck(dyn.fuse_time > 0.0 and not dyn._exploded, "фитиль горит (%.1f с)" % dyn.fuse_time)
		dyn.explode()

		ck(_density(wm, rock.x, rock.y) < ISO, "взрыв вырезал породу (плотность %d)" % _density(wm, rock.x, rock.y))
		ck(enemy.health.health < hp_before, "враг в радиусе получил урон (%.0f -> %.0f)" % [hp_before, enemy.health.health])
		ck(main.save_manager.get_level_delta_count(1) > deltas_before,
			"воронка записана в сейв как дельта (%d -> %d)" % [deltas_before, main.save_manager.get_level_delta_count(1)])
		ck(not wm._is_spawn_cell_ok(wm._get_or_create_data(Vector2i(floori(float(rock.x) / 16.0), floori(float(rock.y) / 16.0))),
			rock.x - floori(float(rock.x) / 16.0) * 16, rock.y - floori(float(rock.y) / 16.0) * 16,
			floori(float(rock.x) / 16.0) * 16, floori(float(rock.y) / 16.0) * 16),
			"воронка закрыта для спавна монстров")

		# ══════════ B. Динамит задевает игрока ══════════
		player.survival.integrity = 100.0
		player.survival.breaches = 0
		var self_pos := Vector3(float(rock.x) + 8.0, 0.3, float(rock.y))
		player.global_position = self_pos + Vector3(1.5, 0.0, 0.0)
		wm.spawn_dynamite(self_pos, Vector3.ZERO)
		var dyn2 = null
		for ch in wm.get_children():
			if ch is DynamiteEntity and ch != dyn:
				dyn2 = ch
		if dyn2 != null:
			dyn2.freeze = true
			dyn2.explode()
		# Самоповреждение берётся из data/weapons_tools.json -> dynamite.self_damage
		# (world_manager.spawn_dynamite перекрывает @export значением из конфига).
		var self_dmg: float = 25.0
		var db_node: Node = get_tree().root.get_node_or_null("GameDB")
		if db_node != null:
			self_dmg = float(db_node.get_weapon("dynamite").get("self_damage", self_dmg))
		ck(is_equal_approx(player.survival.integrity, 100.0 - self_dmg),
			"игрок в 1.5 м получил %.0f урона по костюму (целостность %.0f)" % [self_dmg, player.survival.integrity])

		# ══════════ C. Огнемёт ══════════
		var fl_rec := _recipe("craft_flamethrower")
		ck(not fl_rec.is_empty(), "рецепт огнемёта есть в реестре")
		var flame_item: ItemData = (fl_rec["make_item"] as Callable).call()
		ck(flame_item.item_type == ItemData.ItemType.FLAMETHROWER, "огнемёт имеет свой тип предмета")
		inv.add_item(flame_item, 1, {"charge": 100.0, "max_charge": 100.0})
		var fl_idx: int = -1
		for i in range(inv.backpack_slots.size()):
			var s: Dictionary = inv.backpack_slots[i]
			if s.get("item") != null and (s["item"] as ItemData).id == "flamethrower":
				fl_idx = i
		ck(fl_idx != -1, "огнемёт лёг в рюкзак (слот %d)" % fl_idx)
		inv.set_hotbar_link(4, fl_idx)
		inv.select_slot(4)
		ck(player._is_flamethrower_selected(), "огнемёт выбран в хотбаре")

		# враг прямо по курсу игрока
		var forward: Vector3 = -player._visuals.global_transform.basis.z
		forward.y = 0.0
		forward = forward.normalized()
		var target = wm.spawn_enemy_at(player.global_position + forward * 3.0, "wpn_flame", "cave_mite")
		target.set_physics_process(false)
		var flame_hp: float = target.health.health

		player._tick_flamethrower(0.5)
		var fuel_after: float = float(inv.backpack_slots[fl_idx]["meta"].get("charge", 0.0))
		ck(is_equal_approx(fuel_after, 100.0 - 14.0 * 0.5), "топливо ушло на %.0f%% (осталось %.0f)" % [14.0 * 0.5, fuel_after])
		ck(target.health.health < flame_hp, "враг в конусе получил урон (%.0f -> %.0f)" % [flame_hp, target.health.health])
		ck(target.is_burning_body(), "враг подожжён")
		ck(player._flame_particles.emitting, "струя пламени включена")

		var burn_hp: float = target.health.health
		target._tick_burn(0.5)
		target._tick_burn(0.5)
		ck(target.health.health < burn_hp, "горение продолжает жечь (%.0f -> %.0f)" % [burn_hp, target.health.health])

		# враг позади — не должен получать урон
		var behind = wm.spawn_enemy_at(player.global_position - forward * 3.0, "wpn_behind", "cave_mite")
		behind.set_physics_process(false)
		var behind_hp: float = behind.health.health
		player._tick_flamethrower(0.3)
		ck(is_equal_approx(behind.health.health, behind_hp), "враг за спиной не горит (%.0f)" % behind.health.health)

		# заправка Вязником
		inv.backpack_slots[fl_idx]["meta"]["charge"] = 10.0
		inv.add_item(OC.make_ore_item(CD.MaterialType.ORE_VYAZNIK), 1, {})
		var vyaz_before: int = CraftRecipes.count_item_available("ore_vyaznik", inv, null)
		main.player._reload_flamethrower()
		_finish_timed_action(main.player)
		var expect_fuel: float = 10.0 + player.flame_refuel_amount
		ck(is_equal_approx(float(inv.backpack_slots[fl_idx]["meta"].get("charge", 0.0)), expect_fuel),
			"Вязник заправил огнемёт 10%% -> %.0f%% (refuel_amount из weapons_tools.json)" % expect_fuel)
		ck(CraftRecipes.count_item_available("ore_vyaznik", inv, null) == vyaz_before - 1, "Вязник израсходован")

		# пустой бак — нет урона и струя гаснет
		inv.backpack_slots[fl_idx]["meta"]["charge"] = 0.0
		var empty_hp: float = target.health.health
		player._tick_flamethrower(0.5)
		ck(is_equal_approx(target.health.health, empty_hp), "на пустом баке урона нет")
		ck(not player._flame_particles.emitting, "на пустом баке струя выключена")

		# ══════════ C2. «Разрядить» — снять батарею из оружия ══════════
		inv.backpack_slots[fl_idx]["meta"]["charge"] = 60.0
		var ures: Dictionary = inv.unload_weapon(fl_idx)
		ck(bool(ures.get("ok", false)), "огнемёт разряжен (%s)" % str(ures.get("msg", "")))
		ck(is_equal_approx(float(inv.backpack_slots[fl_idx]["meta"].get("charge", -1.0)), 0.0),
			"заряд огнемёта обнулён")
		var bat60: bool = false
		for i in range(inv.backpack_slots.size()):
			var sb: Dictionary = inv.backpack_slots[i]
			if sb.get("item") != null and (sb["item"] as ItemData).item_type == ItemData.ItemType.BATTERY \
					and is_equal_approx(float(sb.get("meta", {}).get("charge", -1.0)), 60.0):
				bat60 = true
		ck(bat60, "в рюкзаке появился аккумулятор с зарядом 60%%")
		ck(not bool(inv.unload_weapon(fl_idx).get("ok", true)), "повторно разрядить пустое оружие нельзя")

		var pist_rec := _recipe("craft_laser_pistol")
		var pist: ItemData = (pist_rec["make_item"] as Callable).call()
		inv.add_item(pist, 1, {"charge": 40.0, "max_charge": 100.0})
		var p_idx: int = -1
		for i in range(inv.backpack_slots.size()):
			var sp: Dictionary = inv.backpack_slots[i]
			if sp.get("item") != null and (sp["item"] as ItemData).item_type == ItemData.ItemType.LASER_PISTOL:
				p_idx = i
				break
		ck(p_idx != -1, "лазерный пистолет в рюкзаке (слот %d)" % p_idx)

		# ══════════ C2. Скорострельность лазера и крит от Ловкости ══════════
		inv.set_hotbar_link(0, p_idx)
		inv.select_slot(0)
		inv.backpack_slots[p_idx]["meta"]["charge"] = 100.0
		player._laser_cd = 0.0
		var bolts_before: int = _count_bolts(wm)
		player._try_fire_laser()
		ck(is_equal_approx(player._laser_cd, player.laser_cooldown) and player.laser_cooldown >= 0.75,
			"выстрел ставит кулдаун %.2f с (скорострельность снижена)" % player._laser_cd)
		var bolts_after: int = _count_bolts(wm)
		ck(bolts_after > bolts_before, "лазер выпустил болт (%d)" % (bolts_after - bolts_before))
		player._try_fire_laser()
		ck(_count_bolts(wm) == bolts_after, "второй выстрел подряд не проходит — кулдаун держит")

		# Ловкость 1: критов нет. Ловкость 11 (25%): криты есть и бьют вдвое.
		ck(is_equal_approx(player.stats.get_crit_chance(), 0.0), "при Ловкости 1 шанс крита 0%")
		var no_crit: bool = true
		for ch in wm.get_children():
			if ch is LaserBolt and ch.is_crit:
				no_crit = false
		ck(no_crit, "без Ловкости критов не бывает")

		player.stats.load_save_data({"agility": 11})
		ck(player.stats.get_crit_chance() > _crit_per_agi() * 9.0,
			"Ловкость 11 даёт %.0f%% шанса крита (crit_chance_per_agi из GameDB)" % (player.stats.get_crit_chance() * 100.0))
		var crits: int = 0
		var double_ok: bool = true
		for i in range(80):
			player._laser_cd = 0.0
			inv.backpack_slots[p_idx]["meta"]["charge"] = 100.0
			# Прочность сбрасываем: износ пистолета понижает урон (проверяется отдельным набором)
			inv.backpack_slots[p_idx]["meta"]["durability"] = float(inv.backpack_slots[p_idx]["meta"].get("max_durability", 100.0))
			player._try_fire_laser()
		for ch in wm.get_children():
			if ch is LaserBolt and ch.is_crit:
				crits += 1
				if not is_equal_approx(ch.damage, 10.0):
					double_ok = false
		ck(crits > 0, "криты срабатывают на 80 выстрелах (%d)" % crits)
		ck(double_ok, "критический болт бьёт вдвое (10 вместо 5)")
		player.stats.load_save_data({"agility": 1})

		ck(bool(inv.unload_weapon(p_idx).get("ok", false)), "пистолет разряжен")
		ck(is_equal_approx(float(inv.backpack_slots[p_idx]["meta"].get("charge", -1.0)), 0.0),
			"заряд пистолета обнулён")

		# ══════════ D. Верстак: крафт динамита и обслуживание оружия ══════════
		phase = "to_base"
		main._enter_level_session(0)
		return

	if phase == "to_base" and main.current_level == 0 and main.base_world != null:
		phase = "base_done"
		var inv = main.player.inventory
		var chest = main.base_world.chest
		var wb = main.workbench_window
		if main.base_world.workbench == null:
			main.base_world.spawn_built_entry({"bp_id": "bp_workbench", "x": -3.4, "z": -5.2, "rot_steps": 0})
		main.base_world.workbench.interact(main.player)   # окно привязывает инвентарь и сундук
		ck(wb._inv == inv and wb._chest == chest, "окно верстака привязано к инвентарю и сундуку")

		chest._add_to_chest(OC.make_ore_item(CD.MaterialType.ORE_VYAZNIK), 30, {})
		chest._add_to_chest(OC.make_ore_item(CD.MaterialType.ORE_LUMIT), 30, {})
		chest._add_to_chest(OC.make_ore_item(CD.MaterialType.ORE_KORIT), 30, {})

		ck(CraftRecipes.get_categories().size() == 5, "у верстака 5 категорий")
		ck(wb._tabs != null and wb._tabs.get_tab_count() == 6,
			"в окне верстака 6 вкладок (Процессы/Крафт/Еда и вода/Заправка O2/Ремонт/Улучшения), got %d" % (wb._tabs.get_tab_count() if wb._tabs != null else -1))
		ck(wb._tabs.get_tab_title(0) == "Процессы" and wb._tabs.get_tab_title(5) == "Улучшения",
			"первая вкладка — Процессы, последняя — Улучшения")

		var dyn_rec := _recipe("craft_dynamite")
		var dyn_before: int = CraftRecipes.count_item_available("dynamite", inv, chest)
		wb._craft_recipe(dyn_rec)
		ck(CraftRecipes.count_item_available("dynamite", inv, chest) == dyn_before + 2, "скрафчено 2 динамита")

		var fl_rec := _recipe("craft_flamethrower")
		chest._add_to_chest(_loot("mite_venom", "Ядовитая железа"), 2, {})
		var fl_before: int = CraftRecipes.count_item_available("flamethrower", inv, chest)
		wb._craft_recipe(fl_rec)
		ck(CraftRecipes.count_item_available("flamethrower", inv, chest) == fl_before + 1, "скрафчен огнемёт")

		# обслуживание: после крафта разряжаем огнемёт и заправляем его Вязником.
		# WorkbenchWindowUI._on_service_weapon() больше нет: заправка живёт в
		# PlayerController._reload_flamethrower() -> таймед-экшн "reload_flamer"
		# (+flame_refuel_amount за 1 Вязник ИЗ ИНВЕНТАРЯ, не из сундука).
		var idx: int = -1
		for i in range(inv.backpack_slots.size()):
			var s: Dictionary = inv.backpack_slots[i]
			if s.get("item") != null and (s["item"] as ItemData).id == "flamethrower":
				idx = i
				break
		ck(idx != -1, "огнемёт в рюкзаке найден (слот %d)" % idx)
		inv.backpack_slots[idx]["meta"]["charge"] = 12.0
		inv.add_item(OC.make_ore_item(CD.MaterialType.ORE_VYAZNIK), 1, {})
		var vyaz_before: int = inv.count_item_id("ore_vyaznik")
		inv.set_hotbar_link(4, idx)
		inv.select_slot(4)
		main.player._reload_flamethrower()
		ck(main.player._action_timer > 0.0, "заправка запустила таймед-экшн (%.1f с)" % main.player._action_timer)
		_finish_timed_action(main.player)
		var refuel: float = main.player.flame_refuel_amount
		ck(is_equal_approx(float(inv.backpack_slots[idx]["meta"].get("charge", 0.0)), minf(100.0, 12.0 + refuel)),
			"заправка огнемёта Вязником: 12%% -> %.0f%% (+%.0f за 1 Вязник)"
				% [float(inv.backpack_slots[idx]["meta"].get("charge", 0.0)), refuel])
		ck(inv.count_item_id("ore_vyaznik") == vyaz_before - 1, "на заправку ушёл 1 Вязник")

		# фильтр категорий
		wb._on_filter_pressed("Оружие")
		ck(wb._filter == "Оружие", "фильтр категорий переключается")
		wb._on_filter_pressed("Все")

		DirAccess.remove_absolute("user://saves/%s.json" % TEST_SLOT)
		print("RESULT checks=%d fails=%d" % [checks, fails])
		get_tree().quit(1 if fails else 0)
		return

	if Time.get_ticks_msec() - started_ms > 90000:
		ck(false, "таймаут, фаза=%s lvl=%d" % [phase, main.current_level])
		print("RESULT checks=%d fails=%d" % [checks, fails])
		get_tree().quit(1 if fails else 0)
		return

	return
