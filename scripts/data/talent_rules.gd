@tool
extends RefCounted

const UNIT := 1000
const AREAS := ["outdoors", "depth_1", "depth_2", "depth_3", "depth_4", "depth_5"]

static func rank_for(cfg: Dictionary, invested: int) -> int:
	var result := 1
	while result < 10 and invested >= roundi(cfg.ranks["rank_%d" % (result + 1)] * UNIT):
		result += 1
	return result


static func support_milli(cfg: Dictionary, target: int) -> int:
	return maxi(0, ceili(float(target - roundi(cfg.progression.lead_xp * UNIT)) / cfg.progression.support_factor))


static func rate(cfg: Dictionary, area: String, held: int) -> float:
	if area not in AREAS or held < 0:
		return 0.0
	var zone: Dictionary = cfg[area]
	var ceiling := roundi(zone.cap_xp * UNIT)
	if held >= ceiling:
		return 0.0
	var start := roundi(zone.fade_xp * UNIT)
	var fade := float(maxi(held - start, 0)) / maxi(1, ceiling - start)
	return zone.rate_pct * 0.01 * lerpf(1.0, zone.tail_pct * 0.01, fade)


# One confirmed event. Rock units are complete density batches, ore is one
# rolled amount per material, kill is the reward from enemies.json.
static func reward_milli(cfg: Dictionary, area: String, held: int, source: String,
		amount: float, kill_multiplier: float = 1.0) -> int:
	if not is_finite(amount) or amount <= 0.0 or amount > 1000000.0:
		return 0
	var multiplier := rate(cfg, area, held)
	if multiplier <= 0.0:
		return 0
	var rules: Dictionary = cfg.rewards
	var base := 0.0
	match source:
		"rock": base = floorf(amount) * rules.rock_xp
		"ore": base = minf(rules.ore_max_xp, amount * rules.ore_pct / 100.0)
		"kill": base = minf(rules.kill_max_xp, amount * rules.kill_pct / 100.0) * kill_multiplier
		_: return 0
	return roundi(base * multiplier * UNIT)


static func whole_reward(cfg: Dictionary, area: String, held: int, pending: int) -> int:
	if area not in AREAS or pending <= 0:
		return 0
	var room := floori(float(roundi(cfg[area].cap_xp * UNIT) - held) / UNIT)
	return mini(roundi(float(pending) / UNIT), maxi(0, room)) * UNIT


static func reward(cfg: Dictionary, area: String, held: int, source: String, amount: float) -> int:
	return whole_reward(cfg, area, held, reward_milli(cfg, area, held, source, amount))


static func validate(cfg: Dictionary) -> String:
	var fields := {
		"progression": "budget_xp perk_rank lead_xp support_factor death_loss_pct free_loss_pct",
		"rewards": "rock_density rock_xp ore_pct kill_pct kill_max_xp ore_max_xp",
		"exoframe": "extra_slots frame_kg carry_kg inertia_relief_pct moving_drain_pct boost_sec boost_cooldown_sec boost_cost_pct boost_relief_pct",
		"echo": "prepare_sec listen_sec range_m near_m targets cooldown_sec cost_pct samples_hz",
		"workshop": "craft_sec crafts_per_raid flare_count patch_count cloth_each",
		"ranks": "rank_1 rank_2 rank_3 rank_4 rank_5 rank_6 rank_7 rank_8 rank_9 rank_10"
	}
	for area in AREAS:
		fields[area] = "cap_xp fade_xp rate_pct tail_pct"
	for section: String in fields:
		if not cfg.get(section) is Dictionary:
			return "Отсутствует раздел " + section
		for key: String in fields[section].split(" "):
			var v: Variant = cfg[section].get(key)
			var label := section + "." + key
			if typeof(v) not in [TYPE_INT, TYPE_FLOAT] or not is_finite(float(v)) or v < 0 or v > 100000:
				return "Некорректное число " + label
			if key.ends_with("_pct") and key not in ["rate_pct", "ore_pct", "kill_pct"] and v > 100:
				return "Процент выше 100 — " + label
			if key in ["perk_rank", "support_factor", "extra_slots", "targets", "samples_hz", "crafts_per_raid", "flare_count", "patch_count", "cloth_each", "rock_density"] and (v < 1 or v != floorf(v)):
				return "Нужно положительное целое — " + label
	for id in ["flare_material", "patch_material"]:
		if not cfg.workshop.get(id) is String or cfg.workshop[id].strip_edges().is_empty():
			return "Укажите материал " + id
	if cfg.echo.near_m > cfg.echo.range_m:
		return "Ближняя зона больше радиуса слуха"
	var p: Dictionary = cfg.progression
	if p.perk_rank < 2 or p.perk_rank > 10 or cfg.ranks.rank_1 != 0:
		return "Проверьте начальный ранг и ранг перка"
	var last := -1
	for i in range(1, 11):
		var threshold := roundi(cfg.ranks["rank_%d" % i] * UNIT)
		if threshold <= last:
			return "Пороги рангов должны возрастать"
		last = threshold
	var budget := roundi(p.budget_xp * UNIT)
	var perk := roundi(cfg.ranks["rank_%d" % int(p.perk_rank)] * UNIT)
	if last + 2 * support_milli(cfg, last) > budget:
		return "Бюджета не хватает для максимального ранга"
	if 2 * perk + support_milli(cfg, perk) <= budget:
		return "Бюджет позволяет открыть две специализации"
	var previous := 0
	for area in AREAS:
		var z: Dictionary = cfg[area]
		var cap := roundi(z.cap_xp * UNIT)
		if cap <= previous or z.fade_xp > z.cap_xp or z.rate_pct <= 0 or z.tail_pct <= 0:
			return "Проверьте потолок и коэффициенты " + area
		previous = cap
	if previous != budget:
		return "Потолок пятого уровня должен совпадать с бюджетом"
	return ""
