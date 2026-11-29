class_name PlayerStatsComponent extends Node
# Опыт (XP), прокачка характеристик за XP и расчёт прогрессирующего перегруза.

signal stats_changed()
signal xp_gained(amount: int, reason: String)

const BASE_WEIGHT_LIMIT: float = 20.0
const WEIGHT_PER_STR: float = 3.0
const BASE_STAMINA: float = 100.0
const STAMINA_PER_END: float = 15.0
const CRIT_CHANCE_PER_AGI: float = 0.025   # +2.5% к шансу крита за уровень Ловкости
const CRIT_CHANCE_MAX: float = 0.50        # потолок шанса крита
const CRIT_DAMAGE_MULT: float = 2.0        # критический удар: x2 урон

var xp: int = 0
var total_xp_earned: int = 0

var strength: int = 1      # Переносимый вес и смягчение штрафов перегруза
var agility: int = 1       # Скорость, экономия ресурсов при беге и шанс крита
var endurance: int = 1     # Макс. стамина, реген стамины, базовый расход еды/воды/O2
var engineering: int = 1   # Скорость бура и экономия батареи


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


func get_upgrade_cost(stat_id: String) -> int:
	var lvl: int = get_stat_level(stat_id)
	return roundi(50.0 * pow(1.45, float(maxi(0, lvl - 1))))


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
	return BASE_WEIGHT_LIMIT + float(strength - 1) * WEIGHT_PER_STR


func get_max_stamina() -> float:
	return BASE_STAMINA + float(endurance - 1) * STAMINA_PER_END


func get_stamina_regen_mult() -> float:
	return 1.0 + float(endurance - 1) * 0.08


func get_base_survival_drain_mult() -> float:
	return maxf(0.55, 1.0 - float(endurance - 1) * 0.04)


func get_agility_speed_mult() -> float:
	return 1.0 + float(agility - 1) * 0.035


# Шанс крита: Ловкость 1 — 0%, каждый уровень выше даёт +2.5% (потолок 50%).
func get_crit_chance() -> float:
	return clampf(float(agility - 1) * CRIT_CHANCE_PER_AGI, 0.0, CRIT_CHANCE_MAX)


func get_crit_damage_mult() -> float:
	return CRIT_DAMAGE_MULT


# Бросок крита для атаки игрока (использует лазерный пистолет).
func roll_crit() -> bool:
	var chance: float = get_crit_chance()
	return chance > 0.0 and randf() < chance


func get_sprint_cost_mult() -> float:
	# Снижает доп. расход стамины, еды, воды и O2 во время бега
	return maxf(0.50, 1.0 - float(agility - 1) * 0.05)


func get_dig_speed_mult() -> float:
	return 1.0 + float(engineering - 1) * 0.06


func get_battery_drain_mult() -> float:
	return maxf(0.55, 1.0 - float(engineering - 1) * 0.04)


func get_max_throw_distance(base_max_dist: float, item_weight_kg: float) -> float:
	# Сила: +10% к дальности броска за каждый уровень выше 1
	var str_mult: float = 1.0 + float(strength - 1) * 0.10
	# Масса: лёгкие (<= 0.3 кг) летят на 100%, тяжёлые плавно падают до 28%
	var w_excess: float = maxf(0.0, item_weight_kg - 0.3)
	var weight_mult: float = clampf(1.0 / (1.0 + w_excess * 0.38), 0.28, 1.0)
	return maxf(1.0, base_max_dist * str_mult * weight_mult)


# ── Прогрессирующий перегруз ─────────────────────────────────

func get_encumbrance_info(current_weight: float) -> Dictionary:
	var limit: float = maxf(get_max_comfortable_weight(), 1.0)
	var ratio: float = current_weight / limit
	# Сила смягчает штрафы перегруза (-8% к штрафу за каждый уровень выше 1, до -56%)
	var penalty_mitigation: float = maxf(0.44, 1.0 - float(strength - 1) * 0.08)

	var tier: int = 0
	var tier_name: String = "Норма"
	var raw_speed_pen: float = 0.0
	var raw_sta_pen: float = 0.0
	var raw_surv_pen: float = 0.0
	var can_sprint: bool = true
	var col: Color = UITheme.COL_GOOD

	if ratio < 0.85:
		tier = 0
		tier_name = "Норма"
		col = UITheme.COL_GOOD
	elif ratio < 1.0:
		tier = 1
		tier_name = "Нагрузка"
		raw_speed_pen = 0.06
		raw_sta_pen = 0.15
		col = Color(0.76, 0.88, 0.42)
	elif ratio < 1.25:
		tier = 2
		tier_name = "Перегруз I"
		raw_speed_pen = 0.22
		raw_sta_pen = 0.45
		raw_surv_pen = 0.25
		col = UITheme.COL_WARN
	elif ratio < 1.50:
		tier = 3
		tier_name = "Тяжёлый перегруз II"
		raw_speed_pen = 0.42
		raw_sta_pen = 0.80
		raw_surv_pen = 0.55
		can_sprint = false
		col = Color(0.98, 0.48, 0.18)
	else:
		tier = 4
		tier_name = "Критичный перегруз III"
		raw_speed_pen = 0.65
		raw_sta_pen = 1.20
		raw_surv_pen = 1.00
		can_sprint = false
		col = UITheme.COL_DANGER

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
		"Смягчение от Силы (%d): -%.0f%% к штрафам" % [strength, (1.0 - penalty_mitigation) * 100.0],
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
	if d.is_empty():
		return
	xp = maxi(0, int(d.get("xp", 0)))
	total_xp_earned = maxi(0, int(d.get("total_xp_earned", xp)))
	strength = maxi(1, int(d.get("strength", 1)))
	agility = maxi(1, int(d.get("agility", 1)))
	endurance = maxi(1, int(d.get("endurance", 1)))
	engineering = maxi(1, int(d.get("engineering", 1)))
	stats_changed.emit()