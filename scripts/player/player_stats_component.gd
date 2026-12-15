class_name PlayerStatsComponent extends Node
# Опыт (XP), прокачка характеристик за XP и расчёт прогрессирующего перегруза.
# Все коэффициенты и ступени перегруза читаются из GameDB (res://data/player_rpg.json).

signal stats_changed()
signal xp_gained(amount: int, reason: String)

const BASE_WEIGHT_LIMIT: float = 20.0
const WEIGHT_PER_STR: float = 3.0
const BASE_STAMINA: float = 100.0
const STAMINA_PER_END: float = 15.0
const CRIT_CHANCE_PER_AGI: float = 0.025
const CRIT_CHANCE_MAX: float = 0.50
const CRIT_DAMAGE_MULT: float = 2.0

var xp: int = 0
var total_xp_earned: int = 0

var strength: int = 1
var agility: int = 1
var endurance: int = 1
var engineering: int = 1

# Временные бонусы не входят в сохранённые уровни и стоимость улучшений.
var _stat_bonuses: Dictionary = {}


static func _db() -> Variant:
	var loop := Engine.get_main_loop()
	if loop is SceneTree and (loop as SceneTree).root != null:
		return (loop as SceneTree).root.get_node_or_null("GameDB")
	return null


func _rpg() -> Dictionary:
	# Геттеры зовутся на каждом тике физики (вес, скорость, расход батареи,
	# крит). Идём через статический кэш — без поиска GameDB в дереве.
	return get_rpg_cfg()


func _throw_cfg() -> Dictionary:
	var db: Variant = _db()
	return db.get_rpg_section("throw_ballistics") if db != null else {}


func add_xp(amount: int, reason: String = "") -> void:
	if amount <= 0:
		return
	xp += amount
	total_xp_earned += amount
	xp_gained.emit(amount, reason)
	stats_changed.emit()


func get_stat_level(stat_id: String) -> int:
	match stat_id:
		"strength": return strength
		"agility": return agility
		"endurance": return endurance
		"engineering": return engineering
		_: return 1


func get_effective_stat_level(stat_id: String) -> int:
	return maxi(1, get_stat_level(stat_id) + int(_stat_bonuses.get(stat_id, 0)))


func set_stat_bonuses(bonuses: Dictionary) -> void:
	if _stat_bonuses == bonuses:
		return
	_stat_bonuses = bonuses.duplicate()
	stats_changed.emit()


func get_upgrade_cost(stat_id: String) -> int:
	var cfg: Dictionary = _rpg()
	var base_cost: float = float(cfg.get("upgrade_base_cost", 50.0))
	var growth: float = float(cfg.get("upgrade_cost_growth", 1.45))
	var lvl: int = get_stat_level(stat_id)
	return roundi(base_cost * pow(growth, float(maxi(0, lvl - 1))))


func can_upgrade(stat_id: String) -> bool:
	return xp >= get_upgrade_cost(stat_id)


func upgrade_stat(stat_id: String) -> bool:
	var cost: int = get_upgrade_cost(stat_id)
	if xp < cost:
		return false
	match stat_id:
		"strength": strength += 1
		"agility": agility += 1
		"endurance": endurance += 1
		"engineering": engineering += 1
		_: return false
	xp -= cost
	stats_changed.emit()
	return true


# ── Производные бонусы от характеристик ──────────────────────

func get_max_comfortable_weight() -> float:
	var cfg: Dictionary = _rpg()
	var base_w: float = float(cfg.get("base_weight_limit", BASE_WEIGHT_LIMIT))
	var per_str: float = float(cfg.get("weight_per_str", WEIGHT_PER_STR))
	return base_w + float(get_effective_stat_level("strength") - 1) * per_str


# Баланс rpg_stats из GameDB для UI-подписей (статические подписи карточек не имеют экземпляра)
static var _rpg_cfg_cache: Dictionary = {}
# Поколение кэша: GameDB.reload_all() (хот-релоад data/player_rpg.json) сбрасывает
# его через invalidate_rpg_cache(), иначе правки баланса не видны до рестарта.
static var _rpg_cfg_gen: int = 0
static var _rpg_cfg_gen_cached: int = -1


static func invalidate_rpg_cache() -> void:
	_rpg_cfg_gen += 1
	_rpg_cfg_cache = {}

static func get_rpg_cfg() -> Dictionary:
	# Кэш на процесс: get_node_or_null("GameDB") + копирование Dictionary
	# вызывались из каждого геттера (сила/вес/крит/стамина), а окно персонажа
	# дёргает их десятки раз на обновление.
	if not _rpg_cfg_cache.is_empty() and _rpg_cfg_gen_cached == _rpg_cfg_gen:
		return _rpg_cfg_cache
	var loop := Engine.get_main_loop()
	if loop is SceneTree and (loop as SceneTree).root != null:
		var db: Variant = (loop as SceneTree).root.get_node_or_null("GameDB")
		if db != null:
			var cfg: Dictionary = db.player_rpg.get("rpg_stats", {}) as Dictionary
			if not cfg.is_empty():
				_rpg_cfg_cache = cfg
				_rpg_cfg_gen_cached = _rpg_cfg_gen
				return cfg
	return {}


static func db_rpg_val(key: String, fallback: float) -> float:
	return float(get_rpg_cfg().get(key, fallback))


func get_max_stamina() -> float:
	var cfg: Dictionary = _rpg()
	var base_s: float = float(cfg.get("base_stamina", BASE_STAMINA))
	var per_end: float = float(cfg.get("stamina_per_end", STAMINA_PER_END))
	return base_s + float(get_effective_stat_level("endurance") - 1) * per_end


func get_stamina_regen_mult() -> float:
	var per_lvl: float = float(_rpg().get("end_stamina_regen_per_lvl", 0.08))
	return 1.0 + float(get_effective_stat_level("endurance") - 1) * per_lvl


func get_base_survival_drain_mult() -> float:
	var cfg: Dictionary = _rpg()
	var red: float = float(cfg.get("end_survival_drain_reduction_per_lvl", 0.04))
	var min_m: float = float(cfg.get("end_survival_drain_min", 0.55))
	return maxf(min_m, 1.0 - float(get_effective_stat_level("endurance") - 1) * red)


func get_agility_speed_mult() -> float:
	var per_lvl: float = float(_rpg().get("agi_speed_bonus_per_lvl", 0.035))
	return 1.0 + float(get_effective_stat_level("agility") - 1) * per_lvl


func get_crit_chance() -> float:
	var cfg: Dictionary = _rpg()
	var per_agi: float = float(cfg.get("crit_chance_per_agi", CRIT_CHANCE_PER_AGI))
	var max_c: float = float(cfg.get("crit_chance_max", CRIT_CHANCE_MAX))
	return clampf(float(get_effective_stat_level("agility") - 1) * per_agi, 0.0, max_c)


func get_crit_damage_mult() -> float:
	return float(_rpg().get("crit_damage_mult", CRIT_DAMAGE_MULT))


func roll_crit() -> bool:
	var chance: float = get_crit_chance()
	return chance > 0.0 and randf() < chance


func get_sprint_cost_mult() -> float:
	var cfg: Dictionary = _rpg()
	var red: float = float(cfg.get("agi_sprint_cost_reduction_per_lvl", 0.05))
	var min_m: float = float(cfg.get("agi_sprint_cost_min", 0.50))
	return maxf(min_m, 1.0 - float(get_effective_stat_level("agility") - 1) * red)


func get_dig_speed_mult() -> float:
	var per_lvl: float = float(_rpg().get("eng_dig_speed_per_lvl", 0.06))
	return 1.0 + float(get_effective_stat_level("engineering") - 1) * per_lvl


func get_battery_drain_mult() -> float:
	var cfg: Dictionary = _rpg()
	var red: float = float(cfg.get("eng_battery_reduction_per_lvl", 0.04))
	var min_m: float = float(cfg.get("eng_battery_drain_min", 0.55))
	return maxf(min_m, 1.0 - float(get_effective_stat_level("engineering") - 1) * red)


func get_max_throw_distance(base_max_dist: float, item_weight_kg: float) -> float:
	var cfg: Dictionary = _rpg()
	var tcfg: Dictionary = _throw_cfg()
	var str_bonus: float = float(cfg.get("str_throw_bonus_per_lvl", 0.10))
	var light_thr: float = float(tcfg.get("light_weight_threshold_kg", 0.3))
	var falloff: float = float(tcfg.get("weight_falloff_factor", 0.38))
	var min_mult: float = float(tcfg.get("min_weight_dist_mult", 0.28))

	var str_mult: float = 1.0 + float(get_effective_stat_level("strength") - 1) * str_bonus
	var w_excess: float = maxf(0.0, item_weight_kg - light_thr)
	var weight_mult: float = clampf(1.0 / (1.0 + w_excess * falloff), min_mult, 1.0)
	return maxf(1.0, base_max_dist * str_mult * weight_mult)


# ── Прогрессирующий перегруз ─────────────────────────────────

func get_encumbrance_info(current_weight: float) -> Dictionary:
	var limit: float = maxf(get_max_comfortable_weight(), 1.0)
	var ratio: float = current_weight / limit
	var cfg: Dictionary = _rpg()
	var mit_per: float = float(cfg.get("str_penalty_mitigation_per_lvl", 0.08))
	var mit_min: float = float(cfg.get("str_penalty_mitigation_min", 0.44))
	var penalty_mitigation: float = maxf(mit_min, 1.0 - float(get_effective_stat_level("strength") - 1) * mit_per)

	var tier: int = 0
	var tier_name: String = "Норма"
	var raw_speed_pen: float = 0.0
	var raw_sta_pen: float = 0.0
	var raw_surv_pen: float = 0.0
	var can_sprint: bool = true
	var col: Color = UITheme.COL_GOOD

	var db: Variant = _db()
	var tiers: Array = db.get_encumbrance_tiers() if db != null else []
	if not tiers.is_empty():
		var chosen: Dictionary = tiers[tiers.size() - 1]
		for entry in tiers:
			if entry is Dictionary and ratio < float(entry.get("max_ratio", 99.0)):
				chosen = entry
				break
		tier = int(chosen.get("tier", 0))
		tier_name = str(chosen.get("name", "Норма"))
		raw_speed_pen = float(chosen.get("raw_speed_penalty", 0.0))
		raw_sta_pen = float(chosen.get("raw_stamina_penalty", 0.0))
		raw_surv_pen = float(chosen.get("raw_survival_penalty", 0.0))
		can_sprint = bool(chosen.get("can_sprint", true))
		col = Color(str(chosen.get("color", "#52d17a")))
	else:
		if ratio < 0.85:
			tier = 0; tier_name = "Норма"; col = UITheme.COL_GOOD
		elif ratio < 1.0:
			tier = 1; tier_name = "Нагрузка"; raw_speed_pen = 0.06; raw_sta_pen = 0.15; col = Color(0.76, 0.88, 0.42)
		elif ratio < 1.25:
			tier = 2; tier_name = "Перегруз I"; raw_speed_pen = 0.22; raw_sta_pen = 0.45; raw_surv_pen = 0.25; col = UITheme.COL_WARN
		elif ratio < 1.50:
			tier = 3; tier_name = "Тяжёлый перегруз II"; raw_speed_pen = 0.42; raw_sta_pen = 0.80; raw_surv_pen = 0.55; can_sprint = false; col = Color(0.98, 0.48, 0.18)
		else:
			tier = 4; tier_name = "Критичный перегруз III"; raw_speed_pen = 0.65; raw_sta_pen = 1.20; raw_surv_pen = 1.00; can_sprint = false; col = UITheme.COL_DANGER

	var speed_mult: float = clampf(1.0 - raw_speed_pen * penalty_mitigation, 0.28, 1.0)
	var sta_mult: float = 1.0 + raw_sta_pen * penalty_mitigation
	var surv_mult: float = 1.0 + raw_surv_pen * penalty_mitigation

	var tip_lines: PackedStringArray = [
		"Вес: %.1f / %.1f кг (%.0f%%)" % [current_weight, limit, ratio * 100.0],
		"Состояние: %s" % tier_name,
		"Скорость: %.0f%%" % (speed_mult * 100.0),
		"Расход стамины: %.0f%%" % (sta_mult * 100.0),
		"Расход еды/воды/O2: %.0f%%" % (surv_mult * 100.0),
		"Бег: %s" % ("доступен" if can_sprint else "ЗАБЛОКИРОВАН"),
		"Смягчение от Силы (%d): -%.0f%% к штрафам" % [get_effective_stat_level("strength"), (1.0 - penalty_mitigation) * 100.0],
	]

	return {
		"tier": tier,
		"name": tier_name,
		"ratio": ratio,
		"limit": limit,
		"speed_mult": speed_mult,
		"stamina_drain_mult": sta_mult,
		"survival_drain_mult": surv_mult,
		"can_sprint": can_sprint,
		"color": col,
		"tooltip": "\n".join(tip_lines),
	}


# ── Сериализация для SaveManager ─────────────────────────────

func get_save_data() -> Dictionary:
	return {
		"xp": xp,
		"total_xp_earned": total_xp_earned,
		"strength": strength,
		"agility": agility,
		"endurance": endurance,
		"engineering": engineering,
	}


func load_save_data(d: Dictionary) -> void:
	xp = maxi(0, int(d.get("xp", 0)))
	total_xp_earned = maxi(0, int(d.get("total_xp_earned", xp)))
	strength = maxi(1, int(d.get("strength", 1)))
	agility = maxi(1, int(d.get("agility", 1)))
	endurance = maxi(1, int(d.get("endurance", 1)))
	engineering = maxi(1, int(d.get("engineering", 1)))
	stats_changed.emit()
