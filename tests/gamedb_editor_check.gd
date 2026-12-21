extends SceneTree
# Проверка: плагин «База игры» парсится, трекинг «грязных» файлов разрешает пути верно,
# API-данные items.json / weapons_tools.json валидны, правки дезинтегратора на месте.

var checks: int = 0
var fails: int = 0


func ck(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  OK   ", label)
	else:
		fails += 1
		print("  FAIL ", label)


func _initialize() -> void:
	var plugin := load("res://addons/game_db_editor/plugin.gd") as GDScript
	ck(plugin != null and plugin.can_instantiate(), "Плагин компилируется")
	if plugin == null or not plugin.can_instantiate():
		quit(1)
		return
	ck(plugin._path_for_key("nope") == "", "Неизвестная вкладка")
	var snapshot: Dictionary = {}
	var registered: Dictionary = {}
	for tab: Dictionary in plugin.TAB_DEFS:
		var path: String = tab["path"]
		ck(not registered.has(path), "Одна вкладка для " + path)
		registered[path] = true
		var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
		ck(data is Dictionary, "Загружен " + path)
		if data is Dictionary:
			snapshot[tab["key"]] = data
			if tab["mode"] != "loc":
				var expanded: int = 1 if tab.has("root_key") or tab["mode"] == "recipes" else 0
				ck(plugin._section_keys(tab, data).size() + expanded == data.size(),
					"Отображаются все разделы " + path)
	for file: String in DirAccess.get_files_at("res://data"):
		if file.ends_with(".json"):
			ck(registered.has("res://data/" + file), "Есть вкладка для " + file)
	if snapshot.size() == registered.size():
		var errors: PackedStringArray = plugin._validate_snapshot(snapshot)
		ck(errors.is_empty(), "Ссылки текущей базы: " + ", ".join(errors))
		snapshot.surface.terrain.grid_res = -1
		snapshot.items.starter_belt[0].id = "missing_item_for_test"
		snapshot.levels.levels["1"].wall_profile = "missing_profile_for_test"
		errors = plugin._validate_snapshot(snapshot)
		var report: String = "\n".join(errors)
		ck(report.contains("grid_res"), "Проверка несохранённых данных поверхности")
		ck(report.contains("missing_item_for_test"), "Проверка стартового предмета")
		ck(report.contains("missing_profile_for_test"), "Проверка профиля стен")
	ck(plugin._unused_id("new_", {"new_3": true, "new_1": true}) == "new_4", "Добавление не затирает ID")
	ck(not plugin._check_json_types([{"count": 1.0}], [{"count": "1"}], "ingredients").is_empty(),
		"Проверка вложенного типа JSON")
	ck(not plugin._allows_entry_changes("enemies", "dict_items"), "Состав врагов задаёт EnemyRegistry")

	# ── 2. JSON валиден ──
	var items_txt: String = FileAccess.get_file_as_string("res://data/items.json")
	var items: Variant = JSON.parse_string(items_txt)
	ck(items is Dictionary, "data/items.json — валидный JSON")
	var wpn_txt: String = FileAccess.get_file_as_string("res://data/weapons_tools.json")
	var wpn: Variant = JSON.parse_string(wpn_txt)
	ck(wpn is Dictionary, "data/weapons_tools.json — валидный JSON")

	# ── 3. Рюкзаки и стартовый набор восстановлены ──
	if items is Dictionary:
		var idict: Dictionary = (items as Dictionary).get("items", {})
		var bp: Dictionary = {
			"backpack_basic": [5.0, 0.8],
			"backpack_tactical": [10.0, 1.5],
			"backpack_heavy": [15.0, 2.0],
		}
		for k in bp:
			var ok: bool = idict.has(k) \
				and str((idict[k] as Dictionary).get("item_type", "")) == "BACKPACK" \
				and is_equal_approx(float((idict[k] as Dictionary).get("max_capacity", -1.0)), float(bp[k][0])) \
				and is_equal_approx(float((idict[k] as Dictionary).get("weight", -1.0)), float(bp[k][1]))
			ck(ok, "%s: BACKPACK, capacity %.0f, weight %.1f" % [k, float(bp[k][0]), float(bp[k][1])])

		var eq: Dictionary = (items as Dictionary).get("starter_equipment", {})
		for k in ["ore_canister", "slag_canister", "o2_tank", "battery", "backpack_equip", "hand_right", "hand_left"]:
			ck(eq.has(k), "starter_equipment.%s присутствует" % k)
		if eq.has("backpack_equip"):
			ck(str((eq["backpack_equip"] as Dictionary).get("id", "")) == "backpack_basic",
				"backpack_equip -> backpack_basic")
		if eq.has("hand_right"):
			ck(str((eq["hand_right"] as Dictionary).get("id", "")) == "tool_drill" \
				and int((eq["hand_right"] as Dictionary).get("hotbar", -1)) == 0,
				"hand_right -> tool_drill, hotbar 0")
		if eq.has("hand_left"):
			var hl: Dictionary = eq["hand_left"]
			ck(str(hl.get("id", "")) == "laser_pistol" and int(hl.get("hotbar", -1)) == 1 \
				and bool((hl.get("meta", {}) as Dictionary).get("has_battery", false)),
				"hand_left -> laser_pistol, hotbar 1, has_battery true")
		if eq.has("slag_canister"):
			ck(is_equal_approx(float(((eq["slag_canister"] as Dictionary).get("meta", {}) as Dictionary).get("slag", -1.0)), 0.0),
				"slag_canister.meta.slag == 0.0")

		var belt: Array = (items as Dictionary).get("starter_belt", [])
		var belt_ok: bool = belt.size() == 3 \
			and str((belt[0] as Dictionary).get("id", "")) == "flare" and int((belt[0] as Dictionary).get("count", 0)) == 6 and int((belt[0] as Dictionary).get("hotbar", -1)) == 2 \
			and str((belt[1] as Dictionary).get("id", "")) == "patch_kit" and int((belt[1] as Dictionary).get("count", 0)) == 5 and int((belt[1] as Dictionary).get("hotbar", -1)) == 3
		ck(belt_ok, "starter_belt: flare x6 (hotbar 2) + patch_kit x5 (hotbar 3)")
		ck(belt.size() == 3 and str((belt[2] as Dictionary).get("id", "")) == "pickaxe_hatchet" \
			and int((belt[2] as Dictionary).get("slot", -1)) == 2,
			"starter_belt: кирка-топорик лежит в слоте 2 пояса")

		var bpk: Array = (items as Dictionary).get("starter_backpack", [])
		ck(bpk.size() == 1 and str((bpk[0] as Dictionary).get("id", "")) == "battery" \
			and int((bpk[0] as Dictionary).get("hotbar", -1)) == 4,
			"starter_backpack: battery x1 (hotbar 4)")
		ck((items as Dictionary).has("starter_chest") and ((items as Dictionary)["starter_chest"] as Array).is_empty(),
			"starter_chest: пустой массив")

		# Кирка-топорик из прошлой задачи не потерян (предмет + крафт) и лежит в стартовом поясе
		ck(idict.has("pickaxe_hatchet"), "предмет pickaxe_hatchet остался в «items»")
		ck(belt_ok and belt.size() == 3 and str((belt[2] as Dictionary).get("id", "")) == "pickaxe_hatchet",
			"стартовый пояс содержит кирку-топорик (slot 2)")

	# ── 4. Правки дезинтегратора в weapons_tools.json сохранены ──
	if wpn is Dictionary:
		var dg: Dictionary = (wpn as Dictionary).get("disintegrator", {})
		ck(is_equal_approx(float(dg.get("dig_strength", -1.0)), 75.0), "дезинтегратор: dig_strength = 75.0")
		ck(is_equal_approx(float(dg.get("slag_dump_speed", -1.0)), 50.0), "дезинтегратор: slag_dump_speed = 50.0")
		ck(float(dg.get("dig_radius", 0.0)) > 0.0, "дезинтегратор: dig_radius > 0")
		ck((wpn as Dictionary).has("pickaxe_hatchet"), "секция pickaxe_hatchet в weapons_tools.json не потеряна")

	# ── 5. Крафт кирки на месте (recipes.json) ──
	var rec_txt: String = FileAccess.get_file_as_string("res://data/recipes.json")
	var rec: Variant = JSON.parse_string(rec_txt)
	if rec is Dictionary:
		var found: bool = false
		for r in (rec as Dictionary).get("workbench", []):
			if str((r as Dictionary).get("id", "")) == "craft_pickaxe_hatchet":
				found = true
		ck(found, "рецепт craft_pickaxe_hatchet на месте")

	print("RESULT checks=%d fails=%d" % [checks, fails])
	quit(0 if fails == 0 else 1)
