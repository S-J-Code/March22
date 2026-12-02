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
	# ── 1. Парсинг плагина ──
	var PL = load("res://addons/game_db_editor/plugin.gd")
	ck(PL != null, "addons/game_db_editor/plugin.gd компилируется")

	# EditorPlugin нельзя инстанцировать вне редактора, поэтому чистую логику
	# (разрешение пути по ключу вкладки) вызываем статически, а защиту записи
	# проверяем по исходнику — как это делают проверки шейдеров в других сьютах.
	if PL != null:
		ck(str(PL._path_for_key("items")) == "res://data/items.json", "items -> res://data/items.json")
		ck(str(PL._path_for_key("weapons")) == "res://data/weapons_tools.json", "weapons -> res://data/weapons_tools.json")
		ck(str(PL._path_for_key("loc")) == "res://data/localization.json", "loc -> res://data/localization.json")
		ck(str(PL._path_for_key("nope")) == "", "неизвестный ключ -> пустой путь")
		ck(PL._tab_index_for_key("items") == 1, "индекс вкладки items == 1")
		ck(PL._tab_index_for_key("loc") == 7, "индекс вкладки loc == 7")
		ck(str(PL._path_for_key("noise")) == "res://data/noise.json", "noise -> res://data/noise.json")
		ck(str(PL._path_for_key("dread")) == "res://data/dread.json", "dread -> res://data/dread.json")
		ck(PL._tab_index_for_key("noise") == 8 and PL._tab_index_for_key("dread") == 9,
			"новые вкладки «Шум и слух» (8) и «Режиссёр страха» (9)")

	var src: String = FileAccess.get_file_as_string("res://addons/game_db_editor/plugin.gd")
	ck(src.contains("var _dirty_files: Dictionary = {}"), "есть трекинг _dirty_files")
	ck(src.contains("var _file_mtimes: Dictionary = {}"), "есть трекинг _file_mtimes")
	# Загрузка: записать mtime и снять флаг «грязный»
	ck(src.contains("_file_mtimes[path] = FileAccess.get_modified_time(path)\n		_dirty_files.erase(path)"),
		"загрузка записывает mtime и сбрасывает dirty")
	# Сохранение: пропуск неизменённых и защита от внешних правок
	ck(src.contains("if not _dirty_files.get(path, false):\n			skipped += 1\n			continue"),
		"_save_all_data пишет только грязные файлы (остальные skipped)")
	ck(src.contains("if disk_mtime != int(_file_mtimes.get(path, 0)):"),
		"перед записью сверяется mtime на диске (защита от перезаписи чужих правок)")
	ck(src.contains("push_warning(\"Game DB Editor: %s изменён извне"),
		"при внешней правке выводится предупреждение, а не молчаливая перезапись")
	# Авто-синхронизация
	ck(src.contains("func _sync_external_changes()"), "есть _sync_external_changes()")
	ck(src.contains("_tabs.tab_changed.connect(func(_idx: int): _sync_external_changes())"),
		"синхронизация вызывается при переключении вкладки")
	ck(src.contains("if what == NOTIFICATION_APPLICATION_FOCUS_IN:\n		_sync_external_changes()"),
		"синхронизация вызывается на NOTIFICATION_APPLICATION_FOCUS_IN")
	ck(src.contains("if _dirty_files.get(path, false):\n			continue"),
		"синхронизация не трогает файлы с несохранёнными правками")
	# Пометка «грязный» стоит во всех точках правки
	ck(src.contains("_mark_dirty_key(tab_key)") and src.contains("_mark_dirty_key(owner_key)") and src.contains("_mark_dirty_key(\"loc\")"),
		"правки полей, добавление/удаление записей и синхронизация локализации помечают файл")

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
			"backpack_basic": [10.0, 0.8],
			"backpack_tactical": [20.0, 1.5],
			"backpack_heavy": [30.0, 2.0],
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
		ck(is_equal_approx(float(dg.get("dig_radius", -1.0)), 1.35), "дезинтегратор: dig_radius = 1.35")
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
	quit()
