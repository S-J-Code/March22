extends Node
# Единая база данных игры: загружает 7 JSON-файлов баланса + localization.json,
# регистрирует переводы RU/EN в TranslationServer, фабрикует ItemData и валидирует ссылки.

signal locale_changed(new_locale: String)

const SETTINGS_PATH: String = "user://settings.cfg"

const FILES: Dictionary = {
	"player_rpg": "res://data/player_rpg.json",
	"items": "res://data/items.json",
	"ores": "res://data/ores.json",
	"weapons": "res://data/weapons_tools.json",
	"enemies": "res://data/enemies.json",
	"levels": "res://data/levels.json",
	"recipes": "res://data/recipes.json",
	"loc": "res://data/localization.json",
}

var player_rpg: Dictionary = {}
var items_db: Dictionary = {}
var ores_db: Dictionary = {}
var weapons_db: Dictionary = {}
var enemies_db: Dictionary = {}
var levels_db: Dictionary = {}
var recipes_db: Dictionary = {}
var loc_db: Dictionary = {}

var current_locale: String = "ru"
var _ore_by_mat_id: Dictionary = {}
var _dyn_translations: Array[Translation] = []


func _ready() -> void:
	_load_saved_locale()
	reload_all()


func reload_all() -> void:
	player_rpg = _load_json(FILES["player_rpg"])
	items_db = _load_json(FILES["items"])
	ores_db = _load_json(FILES["ores"])
	weapons_db = _load_json(FILES["weapons"])
	enemies_db = _load_json(FILES["enemies"])
	levels_db = _load_json(FILES["levels"])
	recipes_db = _load_json(FILES["recipes"])
	loc_db = _load_json(FILES["loc"])

	_ore_by_mat_id.clear()
	var ores: Dictionary = ores_db.get("ores", {})
	for oid in ores.keys():
		var od: Dictionary = ores[oid]
		od["id"] = str(oid)
		_ore_by_mat_id[int(od.get("material_id", 0))] = od

	_register_translations()
	TranslationServer.set_locale(current_locale)


func _load_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		push_warning("GameDB: файл не найден: %s" % path)
		return {}
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var text: String = f.get_as_text()
	f.close()
	var parsed: Variant = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		push_error("GameDB: ошибка JSON в %s" % path)
		return {}
	return parsed as Dictionary


# ── Локализация (RU / EN) ─────────────────────────────────────

func _load_saved_locale() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) == OK:
		var saved: String = str(cfg.get_value("general", "locale", "ru"))
		if saved in ["ru", "en"]:
			current_locale = saved


func set_locale(loc: String) -> void:
	var clean: String = "en" if loc == "en" else "ru"
	if current_locale == clean:
		return
	current_locale = clean
	TranslationServer.set_locale(current_locale)
	var cfg := ConfigFile.new()
	cfg.load(SETTINGS_PATH)
	cfg.set_value("general", "locale", current_locale)
	cfg.save(SETTINGS_PATH)
	locale_changed.emit(current_locale)


func toggle_locale() -> String:
	set_locale("en" if current_locale == "ru" else "ru")
	return current_locale


func _register_translations() -> void:
	for old_tr in _dyn_translations:
		TranslationServer.remove_translation(old_tr)
	_dyn_translations.clear()

	var tr_ru := Translation.new()
	tr_ru.locale = "ru"
	var tr_en := Translation.new()
	tr_en.locale = "en"

	for key in loc_db.keys():
		var entry: Variant = loc_db[key]
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		var k: String = str(key)
		var ru_txt: String = str((entry as Dictionary).get("ru", ""))
		var en_txt: String = str((entry as Dictionary).get("en", ""))
		if not ru_txt.is_empty():
			tr_ru.add_message(k, ru_txt)
		# Если английский перевод ещё не заполнен — безопасно отдаём русский fallback
		tr_en.add_message(k, en_txt if not en_txt.is_empty() else ru_txt)

	TranslationServer.add_translation(tr_ru)
	TranslationServer.add_translation(tr_en)
	_dyn_translations.append(tr_ru)
	_dyn_translations.append(tr_en)


# Универсальный перевод: ищет ключ в localization.json на текущем языке,
# при отсутствии — на русском, затем fallback из JSON.
func t(key: String, fallback: String = "") -> String:
	if loc_db.has(key) and loc_db[key] is Dictionary:
		var d: Dictionary = loc_db[key]
		var loc_txt: String = str(d.get(current_locale, ""))
		if not loc_txt.is_empty():
			return loc_txt
		var ru_txt: String = str(d.get("ru", ""))
		if not ru_txt.is_empty():
			return ru_txt
	if not fallback.is_empty():
		return fallback
	return tr(key)


# ── Быстрые геттеры ───────────────────────────────────────────

func get_item_def(item_id: String) -> Dictionary:
	var all_items: Dictionary = items_db.get("items", {})
	if all_items.has(item_id):
		return all_items[item_id] as Dictionary
	var all_ores: Dictionary = ores_db.get("ores", {})
	if all_ores.has(item_id):
		return all_ores[item_id] as Dictionary
	return {}


func make_item_data(item_id: String) -> ItemData:
	var uk: String = item_id.to_upper()
	var all_items: Dictionary = items_db.get("items", {})
	if all_items.has(item_id):
		var d: Dictionary = all_items[item_id]
		var it := ItemData.new()
		it.id = item_id
		it.display_name = t("ITEM_%s_NAME" % uk, str(d.get("display_name", item_id)))
		it.item_type = _parse_item_type(str(d.get("item_type", "GENERIC")))
		it.short_label = str(d.get("short_label", "ITM"))
		it.icon_color = Color(str(d.get("icon_color", "#ffffff")))
		it.max_stack = int(d.get("max_stack", 16))
		it.weight = float(d.get("weight", 0.5))
		it.can_drop = bool(d.get("can_drop", true))
		it.max_capacity = float(d.get("max_capacity", 100.0))
		it.max_charge = float(d.get("max_charge", 100.0))
		it.short_description = t("ITEM_%s_SHORT" % uk, str(d.get("short_description", "")))
		it.detailed_description = t("ITEM_%s_DETAIL" % uk, str(d.get("detailed_description", "")))
		it.usage_hint = t("ITEM_%s_HINT" % uk, str(d.get("usage_hint", "")))
		return it

	var all_ores: Dictionary = ores_db.get("ores", {})
	if all_ores.has(item_id):
		var od: Dictionary = all_ores[item_id]
		var ore_it := ItemData.new()
		ore_it.id = item_id
		ore_it.display_name = t("ORE_%s_NAME" % uk, str(od.get("display_name", item_id)))
		ore_it.item_type = ItemData.ItemType.ORE_CHUNK
		ore_it.short_label = str(od.get("short_label", "ORE"))
		ore_it.icon_color = Color(str(od.get("color", "#ffffff")))
		ore_it.max_stack = 32
		ore_it.weight = float(od.get("weight", 0.3))
		ore_it.short_description = t("ORE_%s_DESC" % uk, str(od.get("description", "")))
		return ore_it
	return null


func get_item_display_name(item_id: String) -> String:
	var uk: String = item_id.to_upper()
	var d: Dictionary = get_item_def(item_id)
	var fallback: String = str(d.get("display_name", item_id))
	if (ores_db.get("ores", {}) as Dictionary).has(item_id):
		return t("ORE_%s_NAME" % uk, fallback)
	return t("ITEM_%s_NAME" % uk, fallback)


func get_enemy_display_name(enemy_id: String) -> String:
	var d: Dictionary = get_enemy_def(enemy_id)
	return t("ENEMY_%s_NAME" % enemy_id.to_upper(), str(d.get("display_name", enemy_id)))


func get_biome_display_name(lvl: int) -> String:
	var d: Dictionary = get_level_def(lvl)
	return t("BIOME_%d_NAME" % clampi(lvl, 1, 5), str(d.get("biome_name", "Level -%d" % lvl)))


func get_ore_by_material(mat_id: int) -> Dictionary:
	return _ore_by_mat_id.get(mat_id, {})


func get_enemy_def(enemy_id: String) -> Dictionary:
	var all: Dictionary = enemies_db.get("enemies", {})
	return all.get(enemy_id, {})


func get_level_def(lvl: int) -> Dictionary:
	var all: Dictionary = levels_db.get("levels", {})
	return all.get(str(clampi(lvl, 1, 5)), {})


func get_world_global() -> Dictionary:
	return levels_db.get("global", {})


func get_weapon(weapon_id: String) -> Dictionary:
	return weapons_db.get(weapon_id, {})


func get_rpg_section(section: String) -> Dictionary:
	return player_rpg.get(section, {})


func get_encumbrance_tiers() -> Array:
	return player_rpg.get("encumbrance_tiers", [])


func _parse_item_type(type_name: String) -> int:
	if ItemData.ItemType.has(type_name):
		return int(ItemData.ItemType[type_name])
	return ItemData.ItemType.GENERIC


# ── Валидация целостности ссылок ──────────────────────────────

func validate_all() -> PackedStringArray:
	var errors := PackedStringArray()
	var valid_items: Dictionary = {}
	for k in (items_db.get("items", {}) as Dictionary).keys():
		valid_items[str(k)] = true
	for k in (ores_db.get("ores", {}) as Dictionary).keys():
		valid_items[str(k)] = true

	var valid_enemies: Dictionary = {}
	for k in (enemies_db.get("enemies", {}) as Dictionary).keys():
		valid_enemies[str(k)] = true

	for rec in recipes_db.get("workbench", []):
		var rid: String = str(rec.get("id", "?"))
		var out_id: String = str(rec.get("out_item_id", ""))
		if not valid_items.has(out_id):
			errors.append("Рецепт '%s': неизвестный out_item_id '%s'" % [rid, out_id])
		for ing in rec.get("ingredients", []):
			var iid: String = str(ing.get("item_id", ""))
			if not valid_items.has(iid):
				errors.append("Рецепт '%s': неизвестный ингредиент '%s'" % [rid, iid])

	var elev: Dictionary = recipes_db.get("elevator_unlocks", {})
	for lvl_k in elev.keys():
		for ing in elev[lvl_k]:
			var iid: String = str(ing.get("item_id", ""))
			if not valid_items.has(iid):
				errors.append("Бур-лифт ур.%s: неизвестный ресурс '%s'" % [lvl_k, iid])

	var enemies: Dictionary = enemies_db.get("enemies", {})
	for eid in enemies.keys():
		for drop in enemies[eid].get("loot_table", []):
			var iid: String = str(drop.get("item_id", ""))
			if not valid_items.has(iid):
				errors.append("Враг '%s': неизвестный лут '%s'" % [eid, iid])

	var lvls: Dictionary = levels_db.get("levels", {})
	for lk in lvls.keys():
		var ld: Dictionary = lvls[lk]
		for entry in ld.get("spawn_table", []):
			var eid: String = str(entry.get("enemy_id", ""))
			if not valid_enemies.has(eid):
				errors.append("Уровень %s: неизвестный враг '%s'" % [lk, eid])
		for ore_field in ["tier_ore", "next_tier_ore"]:
			var oid: String = str(ld.get(ore_field, ""))
			if not oid.is_empty() and not valid_items.has(oid):
				errors.append("Уровень %s: неизвестная руда %s='%s'" % [lk, ore_field, oid])

	return errors
