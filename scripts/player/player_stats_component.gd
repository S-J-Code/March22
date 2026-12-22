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

const Rules := preload("res://scripts/data/talent_rules.gd")
const IDS := ["strength", "agility", "engineering"]
var legacy_pool := 0
var legacy_levels: Dictionary = {}
var free_milli := 0
var earned_milli := 0
var xp: int:
	get: return floori(free_milli / 1000.0)
var total_xp_earned: int:
	get: return floori(earned_milli / 1000.0)
var invested := [0, 0, 0]
var revision := 0
var area := "base"
var density := 0.0
var density_area := ""
var reward_remainder := 0
var crafts := 0
var last_craft := ""
var cooldown_until := 0
var boost_until := 0
var wearing_frame := false
var penalized := false
var lost_free := 0
var lost_invested := 0
var raid_xp := 0
signal allocation_requested(plan: Array, expected: int)
signal craft_requested(product: String)
signal ability_requested()
var strength: int = 1
var agility: int = 1
var engineering: int = 1

# Временные бонусы не входят в сохранённые уровни и стоимость улучшений.
var _stat_bonuses: Dictionary = {}
var _carry_bonus_kg: float = 0.0
var _throw_range_bonus: float = 0.0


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


func held() -> int:
	return legacy_pool + free_milli + invested[0] + invested[1] + invested[2]


func perk() -> String:
	for i in range(3):
		if get_stat_level(IDS[i]) >= int(GameDB.talents.progression.perk_rank):
			return IDS[i]
	return ""


func _changed() -> void:
	revision += 1
	_refresh_ranks()


func _refresh_ranks() -> void:
	strength = Rules.rank_for(GameDB.talents, invested[0])
	agility = Rules.rank_for(GameDB.talents, invested[1])
	engineering = Rules.rank_for(GameDB.talents, invested[2])
	stats_changed.emit()


func set_area(zone: String) -> void:
	area = zone
	if zone == "base":
		free_milli += legacy_pool
		legacy_pool = 0
		legacy_levels.clear()
		raid_xp = 0
		crafts = 0
		boost_until = 0
		density = 0
		penalized = false
	if density_area != zone:
		density = 0
		density_area = zone
	stats_changed.emit()


func award(source: String, amount: float, kill_multiplier: float = 1.0) -> void:
	if penalized:
		return
	var cfg := GameDB.talents
	var current := held()
	var amount_milli := Rules.reward_milli(cfg, area, current, source, amount, kill_multiplier)
	if amount_milli <= 0 or roundi(cfg[area].cap_xp * Rules.UNIT) - current < Rules.UNIT:
		return
	var pending := amount_milli + reward_remainder
	var gain := Rules.whole_reward(cfg, area, current, pending)
	# Carry the rounding error so repeated small rewards can still award XP.
	reward_remainder = pending - gain
	if reward_remainder >= (Rules.UNIT >> 1):
		reward_remainder = 0
	if gain > 0:
		free_milli += gain
		earned_milli += gain
		raid_xp += gain
		xp_gained.emit(gain, source)
		_changed()
	else:
		revision += 1


func dig(rock: float, ore: Dictionary) -> void:
	if penalized or area == "base":
		return
	density += maxf(rock, 0)
	var step := float(GameDB.talents.rewards.rock_density)
	var batches := floori(density / step)
	density -= batches * step
	award("rock", batches)
	var materials := ore.keys()
	materials.sort()
	for mat in materials:
		if float(ore[mat]) <= 0:
			continue
		var d: Dictionary = GameDB.get_ore_by_material(int(mat))
		var low := roundi(float(d.get("xp_min", 0)) * 1000)
		var high := roundi(float(d.get("xp_max", 0)) * 1000)
		award("ore", randi_range(mini(low, high), maxi(low, high)) / 1000.0)


func valid_plan(plan: Array) -> bool:
	if area != "base" or penalized or plan.size() != 3:
		return false
	var cfg := GameDB.talents
	var cost := 0
	for i in range(3):
		if typeof(plan[i]) != TYPE_INT or plan[i] < invested[i] or plan[i] > roundi(cfg.ranks.rank_10 * 1000):
			return false
		cost += plan[i] - invested[i]
	if cost <= 0 or cost > free_milli or held() - free_milli + cost > roundi(cfg.progression.budget_xp * 1000):
		return false
	return plan.min() >= Rules.support_milli(cfg, plan.max())


func allocate(plan: Array, expected: int) -> bool:
	if revision != expected or not valid_plan(plan):
		return false
	for i in range(3):
		free_milli -= plan[i] - invested[i]
	invested = plan.duplicate()
	_changed()
	return true


func remaining(value: int, pct: float) -> int:
	@warning_ignore("integer_division")
	return value * (10000 - roundi(pct * 100)) / 10000


func penalize() -> void:
	if penalized:
		return
	penalized = true
	var cfg: Dictionary = GameDB.talents.progression
	lost_free = free_milli
	lost_invested = held() - free_milli
	free_milli = remaining(free_milli, cfg.free_loss_pct)
	lost_free -= free_milli
	legacy_pool = remaining(legacy_pool, cfg.death_loss_pct)
	for i in range(3):
		invested[i] = remaining(invested[i], cfg.death_loss_pct)
	lost_invested -= held() - free_milli
	density = 0
	reward_remainder = 0
	boost_until = 0
	_changed()


func death_summary() -> String:
	return GameDB.t("TAL_LOSS") % [String.num(lost_free / 1000.0, 3), String.num(lost_invested / 1000.0, 3)]


func get_stat_level(stat_id: String) -> int:
	match stat_id:
		"strength": return strength
		"agility": return agility
		"engineering": return engineering
		_: return 1


func get_effective_stat_level(stat_id: String) -> int:
	return maxi(1, int(legacy_levels.get(stat_id, get_stat_level(stat_id))) + int(_stat_bonuses.get(stat_id, 0)))


func set_temporary_bonuses(bonuses: Dictionary, carry_bonus_kg: float = 0.0, throw_range_bonus: float = 0.0) -> void:
	if _stat_bonuses == bonuses and _carry_bonus_kg == carry_bonus_kg and _throw_range_bonus == throw_range_bonus:
		return
	_stat_bonuses = bonuses.duplicate()
	_carry_bonus_kg = carry_bonus_kg
	_throw_range_bonus = throw_range_bonus
	stats_changed.emit()


func get_upgrade_cost(stat_id: String) -> int:
	var i := IDS.find(stat_id)
	if i < 0 or get_stat_level(stat_id) >= 10:
		return 0
	return ceili(GameDB.talents.ranks["rank_%d" % (get_stat_level(stat_id) + 1)] - invested[i] / 1000.0)


func frame_active() -> bool:
	return wearing_frame and perk() == "strength"


func get_max_comfortable_weight() -> float:
	var cfg: Dictionary = _rpg()
	var base_w: float = float(cfg.get("base_weight_limit", BASE_WEIGHT_LIMIT))
	var per_str: float = float(cfg.get("weight_per_str", WEIGHT_PER_STR))
	var frame_kg: float = float(GameDB.talents.exoframe.carry_kg) if frame_active() else 0.0
	var player := get_parent() as PlayerController
	var suit := player.survival if player else null
	var suit_carry := suit.suit_bonus("frame") + suit.suit_module("back_harness", "carry", 0.0) if suit else 0.0
	return suit_carry + base_w + float(get_effective_stat_level("strength") - 1) * per_str + frame_kg + _carry_bonus_kg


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
	return base_s + float(get_effective_stat_level("endurance" if not legacy_levels.is_empty() else "strength") - 1) * per_end


func get_stamina_regen_mult() -> float:
	var per_lvl: float = float(_rpg().get("end_stamina_regen_per_lvl", 0.08))
	return 1.0 + float(get_effective_stat_level("endurance" if not legacy_levels.is_empty() else "agility") - 1) * per_lvl


func get_base_survival_drain_mult() -> float:
	var cfg: Dictionary = _rpg()
	var red: float = float(cfg.get("end_survival_drain_reduction_per_lvl", 0.04))
	var min_m: float = float(cfg.get("end_survival_drain_min", 0.55))
	return maxf(min_m, 1.0 - float(get_effective_stat_level("endurance" if not legacy_levels.is_empty() else "engineering") - 1) * red)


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
	var str_bonus: float = float(cfg.get("str_throw_bonus_per_lvl", 0.065))
	var light_thr: float = float(tcfg.get("light_weight_threshold_kg", 0.3))
	var falloff: float = float(tcfg.get("weight_falloff_factor", 0.38))
	var min_mult: float = float(tcfg.get("min_weight_dist_mult", 0.28))

	var str_mult: float = 1.0 + float(get_effective_stat_level("strength") - 1) * str_bonus
	var w_excess: float = maxf(0.0, item_weight_kg - light_thr)
	var weight_mult: float = clampf(1.0 / (1.0 + w_excess * falloff), min_mult, 1.0)
	return maxf(1.0, base_max_dist * str_mult * weight_mult) * (1.0 + _throw_range_bonus)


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
	if frame_active():
		if boost_until > Time.get_ticks_msec():
			speed_mult += (1.0 - speed_mult) * float(GameDB.talents.exoframe.boost_relief_pct) / 100.0
	var sta_mult: float = 1.0 + raw_sta_pen * penalty_mitigation
	var surv_mult: float = 1.0 + raw_surv_pen * penalty_mitigation

	var descriptions: Array[String] = [
		"Вес не мешает передвижению.",
		"Груз начинает замедлять движение и увеличивать расход выносливости.",
		"Тяжёлый груз снижает скорость и ускоряет расход ресурсов.",
		"Движение сильно замедлено. Бег недоступен.",
		"Критическая нагрузка. Бег недоступен, расход ресурсов сильно повышен.",
	]
	var tip_lines: PackedStringArray = [
		"Нагрузка — %s" % tier_name,
		"Вес: %.1f / %.1f кг (%.0f%%)" % [current_weight, limit, ratio * 100.0],
		descriptions[clampi(tier, 0, 4)],
		"",
		"Текущие штрафы",
		"Скорость движения: −%.0f%%" % ((1.0 - speed_mult) * 100.0),
		"Расход выносливости: +%.0f%%" % ((sta_mult - 1.0) * 100.0),
		"Расход еды, воды и O₂: +%.0f%%" % ((surv_mult - 1.0) * 100.0),
		"Бег: %s" % ("доступен" if can_sprint else "недоступен"),
		"",
		"Сила (%d) смягчает штрафы на %.0f%%." % [get_effective_stat_level("strength"), (1.0 - penalty_mitigation) * 100.0],
		"Чтобы снизить нагрузку, разгрузите инвентарь.",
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
	return {"schema_version": 2, "legacy_pool": legacy_pool, "legacy_levels": legacy_levels.duplicate(), "free_milli": free_milli, "earned_milli": earned_milli,
		"invested": invested.duplicate(), "revision": revision, "crafts": crafts, "last_craft": last_craft,
		"lost_free": lost_free, "lost_invested": lost_invested,
		"density": density, "area": density_area, "reward_remainder": reward_remainder,
		"penalized": penalized, "raid_xp": raid_xp,
		"ready_at": Time.get_unix_time_from_system() + maxf(0, cooldown_until - Time.get_ticks_msec()) / 1000.0}


func load_save_data(d: Dictionary, in_raid := false) -> void:
	legacy_pool = maxi(0, int(d.get("legacy_pool", 0)))
	legacy_levels = d.get("legacy_levels", {}).duplicate()
	invested = [0, 0, 0]
	if int(d.get("schema_version", 1)) == 2:
		var values: Array = d.get("invested", [])
		if values.size() != 3:
			push_error("Invalid talent profile")
			return
		for i in range(3):
			invested[i] = maxi(0, int(values[i]))
		free_milli = maxi(0, int(d.get("free_milli", 0)))
		earned_milli = maxi(held(), int(d.get("earned_milli", 0)))
	else:
		var legacy := maxi(0, int(d.get("xp", 0)))
		var refund := 0
		for id in ["strength", "agility", "engineering", "endurance"]:
			for k in range(clampi(int(d.get(id, 1)) - 1, 0, 40)):
				refund += roundi(20 * pow(1.5, k))
		var total := int(d.get("total_xp_earned", -1))
		free_milli = (total if total >= legacy else legacy + refund) * 1000
		earned_milli = free_milli
		if in_raid and free_milli > legacy * 1000:
			legacy_pool = free_milli - legacy * 1000
			free_milli -= legacy_pool
			for id in ["strength", "agility", "engineering", "endurance"]:
				legacy_levels[id] = maxi(1, int(d.get(id, 1)))
	revision = int(d.get("revision", 0))
	crafts = int(d.get("crafts", 0))
	last_craft = str(d.get("last_craft", ""))
	density = float(d.get("density", 0))
	density_area = str(d.get("area", ""))
	reward_remainder = clampi(int(d.get("reward_remainder", 0)), -500, 499)
	lost_free = int(d.get("lost_free", 0))
	lost_invested = int(d.get("lost_invested", 0))
	penalized = bool(d.get("penalized", false))
	if penalized or not frame_active():
		boost_until = 0
	raid_xp = int(d.get("raid_xp", 0))
	cooldown_until = Time.get_ticks_msec() + maxi(0, roundi((float(d.get("ready_at", 0)) - Time.get_unix_time_from_system()) * 1000))
	_refresh_ranks()
