class_name ProgressionManager extends Node
# Управляет открытием уровней бур-лифта (1..5) и постоянными апгрейдами снаряжения/базы.
# Рецепты и бонусы за тир читаются из GameDB (recipes.json и player_rpg.json).

signal progression_changed()

const MAX_LEVEL: int = 5
const MAX_UPGRADE_TIER: int = 4
const MAX_FLARE_UPGRADES: int = 5

var max_unlocked_level: int = 1
var drill_tier: int = 1
var suit_tier: int = 1 # Legacy alias for armor_tier.
var suit_migrated: bool = false
var armor_tier: int = 1
var flashlight_tier: int = 1
var boots_tier: int = 1
var sorter_tier: int = 1
var lift_beacon_tier: int = 1
var flare_upgrade: int = 0

const ELEVATOR_UNLOCK_RECIPES: Dictionary = {
	2: [
		{"item_id": "ore_korit", "name": "Корит", "count": 12},
		{"item_id": "ore_lumit", "name": "Люмит", "count": 6},
		{"item_id": "ore_valf", "name": "Вальф", "count": 2},
	],
	3: [
		{"item_id": "ore_valf", "name": "Вальф", "count": 14},
		{"item_id": "ore_vyaznik", "name": "Вязник", "count": 8},
		{"item_id": "ore_piroklast", "name": "Пирокласт", "count": 2},
	],
	4: [
		{"item_id": "ore_piroklast", "name": "Пирокласт", "count": 16},
		{"item_id": "ore_aurit", "name": "Аурит", "count": 6},
		{"item_id": "ore_kriolit", "name": "Криолит", "count": 2},
	],
	5: [
		{"item_id": "ore_kriolit", "name": "Криолит", "count": 18},
		{"item_id": "ore_aurit", "name": "Аурит", "count": 10},
		{"item_id": "ore_nekrit", "name": "Некрит", "count": 3},
	],
}


static func _db() -> Variant:
	var loop := Engine.get_main_loop()
	if loop is SceneTree and (loop as SceneTree).root != null:
		return (loop as SceneTree).root.get_node_or_null("GameDB")
	return null


func _tier_cfg() -> Dictionary:
	var db: Variant = _db()
	return db.get_rpg_section("xp_and_tiers") if db != null else {}


func _max_tier() -> int:
	return maxi(1, int(_tier_cfg().get("max_upgrade_tier", MAX_UPGRADE_TIER)))


func is_level_unlocked(lvl: int) -> bool:
	return clampi(lvl, 1, MAX_LEVEL) <= max_unlocked_level


func get_next_unlock_level() -> int:
	return max_unlocked_level + 1 if max_unlocked_level < MAX_LEVEL else -1


func get_elevator_unlock_recipe(target_lvl: int) -> Array:
	var db: Variant = _db()
	if db != null:
		var elev: Dictionary = db.recipes_db.get("elevator_unlocks", {})
		var raw: Variant = elev.get(str(target_lvl), [])
		if raw is Array and not (raw as Array).is_empty():
			var out: Array = []
			for ing in (raw as Array):
				if ing is Dictionary:
					var iid: String = str(ing.get("item_id", ""))
					out.append({
						"item_id": iid,
						"name": db.get_item_display_name(iid),
						"count": int(ing.get("count", 1)),
					})
			return out
	return ELEVATOR_UNLOCK_RECIPES.get(target_lvl, [])


func can_unlock_next_level(inv: InventoryComponent, chest: BaseStationsImpl.BaseChest) -> bool:
	var nxt: int = get_next_unlock_level()
	if nxt == -1:
		return false
	for ing in get_elevator_unlock_recipe(nxt):
		if CraftRecipes.count_item_available(ing["item_id"], inv, chest) < int(ing["count"]):
			return false
	return true


func unlock_next_level(inv: InventoryComponent, chest: BaseStationsImpl.BaseChest) -> bool:
	if not can_unlock_next_level(inv, chest):
		return false
	var nxt: int = get_next_unlock_level()
	for ing in get_elevator_unlock_recipe(nxt):
		CraftRecipes.consume_item(ing["item_id"], int(ing["count"]), inv, chest)
	max_unlocked_level = nxt
	progression_changed.emit()
	return true


func get_upgrade_tier(upgrade_id: String) -> int:
	match upgrade_id:
		"drill": return drill_tier
		"suit", "armor": return armor_tier
		"flashlight": return flashlight_tier
		"boots": return boots_tier
		"sorter": return sorter_tier
		"lift_beacon": return lift_beacon_tier
		"flare": return flare_upgrade
		_: return 1


func get_upgrade_recipe(upgrade_id: String) -> Array[Dictionary]:
	var cur: int = get_upgrade_tier(upgrade_id)
	if cur >= (MAX_FLARE_UPGRADES if upgrade_id == "flare" else _max_tier()):
		return []

	var db: Variant = _db()
	if db != null:
		var upg: Dictionary = db.recipes_db.get("base_upgrades", {})
		var by_id: Dictionary = upg.get(upgrade_id, {})
		var raw: Variant = by_id.get(str(cur + 1 if upgrade_id == "flare" else cur), [])
		if raw is Array and not (raw as Array).is_empty():
			var out: Array[Dictionary] = []
			for ing in (raw as Array):
				if ing is Dictionary:
					var iid: String = str(ing.get("item_id", ""))
					out.append({
						"item_id": iid,
						"name": db.get_item_display_name(iid),
						"count": int(ing.get("count", 1)),
					})
			return out

	match upgrade_id:
		"drill":
			match cur:
				1: return [{"item_id": "ore_korit", "name": "Корит", "count": 10}, {"item_id": "ore_lumit", "name": "Люмит", "count": 6}]
				2: return [{"item_id": "ore_valf", "name": "Вальф", "count": 12}, {"item_id": "ore_aurit", "name": "Аурит", "count": 4}]
				_: return [{"item_id": "ore_piroklast", "name": "Пирокласт", "count": 14}, {"item_id": "ore_aurit", "name": "Аурит", "count": 8}]
		"suit", "armor":
			match cur:
				1: return [{"item_id": "ore_korit", "name": "Корит", "count": 8}, {"item_id": "mite_chitin", "name": "Хитин клеща", "count": 4}, {"item_id": "ore_vyaznik", "name": "Вязник", "count": 6}]
				2: return [{"item_id": "ore_valf", "name": "Вальф", "count": 10}, {"item_id": "bat_wing", "name": "Перепонка крыла", "count": 4}, {"item_id": "ore_aurit", "name": "Аурит", "count": 3}]
				_: return [{"item_id": "ore_piroklast", "name": "Пирокласт", "count": 12}, {"item_id": "ore_kriolit", "name": "Криолит", "count": 6}]
		"flashlight":
			match cur:
				1: return [{"item_id": "ore_korit", "name": "Корит", "count": 6}, {"item_id": "ore_lumit", "name": "Люмит", "count": 8}]
				2: return [{"item_id": "ore_valf", "name": "Вальф", "count": 8}, {"item_id": "ore_lumit", "name": "Люмит", "count": 12}]
				_: return [{"item_id": "ore_piroklast", "name": "Пирокласт", "count": 10}, {"item_id": "ore_aurit", "name": "Аурит", "count": 6}]
		"boots":
			match cur:
				1: return [{"item_id": "ore_korit", "name": "Корит", "count": 6}, {"item_id": "ore_vyaznik", "name": "Вязник", "count": 8}]
				2: return [{"item_id": "ore_valf", "name": "Вальф", "count": 8}, {"item_id": "ore_kriolit", "name": "Криолит", "count": 4}]
				_: return [{"item_id": "ore_piroklast", "name": "Пирокласт", "count": 10}, {"item_id": "ore_kriolit", "name": "Криолит", "count": 8}]
		"sorter":
			match cur:
				1: return [{"item_id": "ore_korit", "name": "Корит", "count": 8}, {"item_id": "ore_lumit", "name": "Люмит", "count": 4}]
				2: return [{"item_id": "ore_valf", "name": "Вальф", "count": 10}, {"item_id": "ore_lumit", "name": "Люмит", "count": 8}]
				_: return [{"item_id": "ore_piroklast", "name": "Пирокласт", "count": 12}, {"item_id": "ore_aurit", "name": "Аурит", "count": 5}]
	return []


func can_buy_upgrade(upgrade_id: String, inv: InventoryComponent, chest: BaseStationsImpl.BaseChest) -> bool:
	var rec := get_upgrade_recipe(upgrade_id)
	if rec.is_empty():
		return false
	for ing in rec:
		if CraftRecipes.count_item_available(ing["item_id"], inv, chest) < int(ing["count"]):
			return false
	return true


func buy_upgrade(upgrade_id: String, inv: InventoryComponent, chest: BaseStationsImpl.BaseChest) -> bool:
	if not ["drill", "flashlight", "sorter", "flare"].has(upgrade_id):
		return false
	if not can_buy_upgrade(upgrade_id, inv, chest):
		return false
	for ing in get_upgrade_recipe(upgrade_id):
		CraftRecipes.consume_item(ing["item_id"], int(ing["count"]), inv, chest)
	match upgrade_id:
		"drill": drill_tier += 1
		"suit", "armor":
			armor_tier += 1
			suit_tier = armor_tier
		"flashlight": flashlight_tier += 1
		"boots": boots_tier += 1
		"sorter": sorter_tier += 1
		"flare": flare_upgrade += 1
		_: return false
	progression_changed.emit()
	return true


# ── Бонусы от тиров (из player_rpg.json -> xp_and_tiers) ──────

static func flare_multiplier(stat: String, tier: int) -> float:
	var db: Variant = _db()
	var cfg: Dictionary = db.get_weapon("flare") if db != null else {}
	var step: float = float(cfg.get(stat + "_per_upgrade", 0.0))
	return 1.0 + clampi(tier, 0, MAX_FLARE_UPGRADES) * step

func get_drill_speed_mult() -> float:
	var per_t: float = float(_tier_cfg().get("drill_speed_per_tier", 0.22))
	return 1.0 + float(drill_tier - 1) * per_t


func get_drill_battery_mult() -> float:
	var cfg: Dictionary = _tier_cfg()
	var red: float = float(cfg.get("drill_battery_reduction_per_tier", 0.10))
	var min_m: float = float(cfg.get("drill_battery_min_mult", 0.60))
	return maxf(min_m, 1.0 - float(drill_tier - 1) * red)


func get_suit_max_integrity() -> float:
	var per_t: float = float(_tier_cfg().get("suit_integrity_per_tier", 25.0))
	return 100.0 + float(armor_tier - 1) * per_t


func get_breach_chance_mult() -> float:
	var cfg: Dictionary = _tier_cfg()
	var red: float = float(cfg.get("suit_breach_reduction_per_tier", 0.05))
	var min_m: float = float(cfg.get("suit_breach_min_mult", 0.55))
	return maxf(min_m, 1.0 - float(armor_tier - 1) * red)


func get_lava_damage_mult() -> float:
	var cfg: Dictionary = _tier_cfg()
	var red: float = float(cfg.get("boots_lava_reduction_per_tier", 0.18))
	var min_m: float = float(cfg.get("boots_lava_min_mult", 0.45))
	return maxf(min_m, 1.0 - float(boots_tier - 1) * red)


func get_flashlight_range_mult() -> float:
	var per_t: float = float(_tier_cfg().get("flashlight_range_per_tier", 0.12))
	return 1.0 + float(flashlight_tier - 1) * per_t


func get_flashlight_width_mult() -> float:
	var per_t: float = float(_tier_cfg().get("flashlight_width_per_tier", 0.06))
	return 1.0 + float(flashlight_tier - 1) * per_t


func get_flashlight_energy_mult() -> float:
	var per_t: float = float(_tier_cfg().get("flashlight_energy_per_tier", 0.15))
	return 1.0 + float(flashlight_tier - 1) * per_t


func get_sorter_speed() -> float:
	var cfg: Dictionary = _tier_cfg()
	var base_s: float = float(cfg.get("sorter_base_speed", 12.0))
	var per_t: float = float(cfg.get("sorter_speed_per_tier", 0.50))
	return base_s * (1.0 + float(sorter_tier - 1) * per_t)


func get_save_data() -> Dictionary:
	return {
		"suit_migrated": suit_migrated,
		"max_unlocked_level": max_unlocked_level,
		"drill_tier": drill_tier,
		"suit_tier": armor_tier,
		"armor_tier": armor_tier,
		"flashlight_tier": flashlight_tier,
		"boots_tier": boots_tier,
		"sorter_tier": sorter_tier,
		"lift_beacon_tier": lift_beacon_tier,
		"flare_upgrade": flare_upgrade,
	}


func load_save_data(d: Dictionary) -> void:
	suit_migrated = bool(d.get("suit_migrated", false))
	var mt: int = _max_tier()
	max_unlocked_level = clampi(int(d.get("max_unlocked_level", 1)), 1, MAX_LEVEL)
	drill_tier = clampi(int(d.get("drill_tier", 1)), 1, mt)
	armor_tier = clampi(int(d.get("armor_tier", d.get("suit_tier", 1))), 1, mt)
	suit_tier = armor_tier
	flashlight_tier = clampi(int(d.get("flashlight_tier", 1)), 1, mt)
	boots_tier = clampi(int(d.get("boots_tier", 1)), 1, mt)
	sorter_tier = clampi(int(d.get("sorter_tier", 1)), 1, mt)
	lift_beacon_tier = clampi(int(d.get("lift_beacon_tier", 1)), 1, 3)
	flare_upgrade = clampi(int(d.get("flare_upgrade", 0)), 0, MAX_FLARE_UPGRADES)
	progression_changed.emit()
