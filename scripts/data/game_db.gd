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
	"noise": "res://data/noise.json",
	"dread": "res://data/dread.json",
}

var player_rpg: Dictionary = {}
var items_db: Dictionary = {}
var ores_db: Dictionary = {}
var weapons_db: Dictionary = {}
var enemies_db: Dictionary = {}
var levels_db: Dictionary = {}
var recipes_db: Dictionary = {}
var loc_db: Dictionary = {}
var noise_db: Dictionary = {}
var dread_db: Dictionary = {}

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
	noise_db = _load_json(FILES["noise"])
	dread_db = _load_json(FILES["dread"])

	_ore_by_mat_id.clear()
	var ores: Dictionary = ores_db.get("ores", {})
	for oid in ores.keys():
		var od: Dictionary = ores[oid]
		od["id"] = str(oid)
		_ore_by_mat_id[int(od.get("material_id", 0))] = od

	_register_translations()
	TranslationServer.set_locale(current_locale)
	# Статический кэш rpg_stats в PlayerStatsComponent иначе держал бы старые
	# коэффициенты после хот-релоада data/player_rpg.json.
	PlayerStatsComponent.invalidate_rpg_cache()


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


func get_noise_config() -> Dictionary:
	return noise_db


func get_dread_config() -> Dictionary:
	return dread_db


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

	errors.append_array(_validate_noise_dread())
	return errors


# Тихие/громкие слои: noise.json и dread.json должны ссылаться на существующие
# врагов, поверхности и звуки SoundManager. Пустой файл — ошибка (не «молчим»).
func _validate_noise_dread() -> PackedStringArray:
	var errors := PackedStringArray()
	var surface_keys: Array[String] = ["stone", "dirt_dust", "slime", "water", "lava"]
	var enemy_ids: Dictionary = enemies_db.get("enemies", {})

	if noise_db.is_empty():
		errors.append("noise.json не загружен или пуст")
	else:
		var radii: Dictionary = noise_db.get("base_radii", {})
		if radii.is_empty():
			errors.append("noise.json: секция base_radii пуста")
		for k in radii.keys():
			if float(radii[k]) <= 0.0:
				errors.append("noise.json: base_radii.%s должен быть > 0" % str(k))
		var surf: Dictionary = noise_db.get("surface_multipliers", {})
		for key in surface_keys:
			if not surf.has(key):
				errors.append("noise.json: нет множителя поверхности '%s'" % key)
		var enc: Variant = noise_db.get("encumbrance_multipliers", [])
		if not (enc is Array) or (enc as Array).size() != 5:
			errors.append("noise.json: encumbrance_multipliers должен содержать 5 значений (тиры 0..4)")
		elif float((enc as Array)[0]) < 0.999 or float((enc as Array)[4]) < 1.0:
			errors.append("noise.json: перегруз должен усиливать шум (тир 0 = 1.0, тир 4 > 1.0)")
		if float(noise_db.get("occlusion_meters_per_cell", 0.0)) <= 0.0:
			errors.append("noise.json: occlusion_meters_per_cell должен быть > 0")
		if float(noise_db.get("continuous_interval", 0.0)) <= 0.0:
			errors.append("noise.json: continuous_interval должен быть > 0")

	for eid in enemy_ids.keys():
		var ed: Dictionary = enemy_ids[eid]
		var hearing: Variant = ed.get("hearing", {})
		if not (hearing is Dictionary) or (hearing as Dictionary).is_empty():
			errors.append("Враг '%s': нет секции hearing" % str(eid))
		else:
			var hd: Dictionary = hearing
			for field in ["sensitivity", "ignore_below", "sniff_time", "investigate_speed_mult", "alert_others_radius"]:
				if not hd.has(field):
					errors.append("Враг '%s': hearing.%s отсутствует" % [str(eid), field])
				elif float(hd[field]) < 0.0:
					errors.append("Враг '%s': hearing.%s не может быть отрицательным" % [str(eid), field])
			if float(hd.get("sensitivity", 1.0)) <= 0.0:
				errors.append("Враг '%s': hearing.sensitivity должен быть > 0" % str(eid))
		var audio: Variant = ed.get("audio", {})
		if not (audio is Dictionary) or (audio as Dictionary).is_empty():
			errors.append("Враг '%s': нет секции audio" % str(eid))
		else:
			var ad: Dictionary = audio
			for field in ["idle", "move", "alert", "attack_windup", "pain", "death", "silence_before_attack"]:
				if not ad.has(field):
					errors.append("Враг '%s': audio.%s отсутствует" % [str(eid), field])
			for field in ["idle", "move", "alert", "pain", "death"]:
				var sid: String = str(ad.get(field, ""))
				if sid.is_empty():
					errors.append("Враг '%s': audio.%s — пустой sound_id" % [str(eid), field])
				elif not SoundManager.has_sound_static(sid):
					errors.append("Враг '%s': audio.%s='%s' нет в SoundManager" % [str(eid), field, sid])
			var windup_id: String = str(ad.get("attack_windup", ""))
			if not windup_id.is_empty() and not SoundManager.has_sound_static(windup_id):
				errors.append("Враг '%s': audio.attack_windup='%s' нет в SoundManager" % [str(eid), windup_id])

	if dread_db.is_empty():
		errors.append("dread.json не загружен или пуст")
	else:
		var weights: Dictionary = dread_db.get("tension_weights", {})
		if weights.is_empty():
			errors.append("dread.json: tension_weights пусты")
		var rings: Variant = dread_db.get("ring_cooldown_scale", [])
		if not (rings is Array) or (rings as Array).size() != 3:
			errors.append("dread.json: ring_cooldown_scale должен содержать 3 значения (кольца 0..2)")
		var cd_min: float = float(dread_db.get("cooldown_sec_min", 0.0))
		var cd_max: float = float(dread_db.get("cooldown_sec_max", 0.0))
		if cd_min <= 0.0 or cd_max < cd_min:
			errors.append("dread.json: некорректный диапазон кулдауна (min %.1f, max %.1f)" % [cd_min, cd_max])
		var chance: float = float(dread_db.get("real_trigger_chance", -1.0))
		if chance < 0.0 or chance > 1.0:
			errors.append("dread.json: real_trigger_chance должен быть в [0..1]")
		if float(dread_db.get("first_deep_grace_sec", 0.0)) < 0.0:
			errors.append("dread.json: first_deep_grace_sec не может быть отрицательным")
		if float(dread_db.get("point_distance_max", 0.0)) <= float(dread_db.get("point_distance_min", 0.0)):
			errors.append("dread.json: point_distance_max должен быть больше point_distance_min")
		var events: Dictionary = dread_db.get("events", {})
		if events.is_empty():
			errors.append("dread.json: список events пуст")
		for ev_id in events.keys():
			var ev: Dictionary = events[ev_id]
			if float(ev.get("weight", 0.0)) <= 0.0:
				errors.append("dread.json: events.%s.weight должен быть > 0" % str(ev_id))
			var bus: String = str(ev.get("bus", "Dread"))
			if bus not in [SoundManager.BUS_DREAD, SoundManager.BUS_AMBIENT, SoundManager.BUS_CAVE, SoundManager.BUS_UI]:
				errors.append("dread.json: events.%s ссылается на неизвестную шину '%s'" % [str(ev_id), bus])
			if not SoundManager.has_sound_static(str(ev_id)):
				errors.append("dread.json: события '%s' нет в SoundManager" % str(ev_id))
	return errors
