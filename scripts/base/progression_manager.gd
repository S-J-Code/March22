
class_name ProgressionManager extends Node
# Управляет открытием уровней бур-лифта (1..5) и постоянными апгрейдами снаряжения/базы.

signal progression_changed()

const MAX_LEVEL: int = 5
const MAX_UPGRADE_TIER: int = 4

var max_unlocked_level: int = 1
var drill_tier: int = 1     # +20% скорость бура и -10% расход батареи за тир
var suit_tier: int = 1      # +25 макс. целостности, -12% шанс пробоины, термозащита от лавы
var sorter_tier: int = 1    # +50% скорость переработки руды за тир

# Рецепты пробития бур-лифта на следующий уровень (ключ = целевой уровень 2..5)
const ELEVATOR_UNLOCK_RECIPES: Dictionary = {
	2: [
		{"item_id": "ore_korit", "name": "Корит", "count": 12},
		{"item_id": "ore_lumit", "name": "Люмит", "count": 6},
		{"item_id": "ore_valf", "name": "Вальф (дальнее кольцо -1)", "count": 2},
	],
	3: [
		{"item_id": "ore_valf", "name": "Вальф", "count": 14},
		{"item_id": "ore_vyaznik", "name": "Вязник", "count": 8},
		{"item_id": "ore_piroklast", "name": "Пирокласт (дальнее кольцо -2)", "count": 2},
	],
	4: [
		{"item_id": "ore_piroklast", "name": "Пирокласт", "count": 16},
		{"item_id": "ore_aurit", "name": "Аурит", "count": 6},
		{"item_id": "ore_kriolit", "name": "Криолит (дальнее кольцо -3)", "count": 2},
	],
	5: [
		{"item_id": "ore_kriolit", "name": "Криолит", "count": 18},
		{"item_id": "ore_aurit", "name": "Аурит", "count": 10},
		{"item_id": "ore_nekrit", "name": "Некрит (дальнее кольцо -4)", "count": 3},
	],
}


func is_level_unlocked(lvl: int) -> bool:
	return clampi(lvl, 1, MAX_LEVEL) <= max_unlocked_level


func get_next_unlock_level() -> int:
	return max_unlocked_level + 1 if max_unlocked_level < MAX_LEVEL else -1


func get_elevator_unlock_recipe(target_lvl: int) -> Array:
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


# ── Постоянные апгрейды (Бур / Костюм / Сортировщик) ─────────

func get_upgrade_tier(upgrade_id: String) -> int:
	match upgrade_id:
		"drill": return drill_tier
		"suit": return suit_tier
		"sorter": return sorter_tier
		_: return 1


func get_upgrade_recipe(upgrade_id: String) -> Array[Dictionary]:
	var cur: int = get_upgrade_tier(upgrade_id)
	if cur >= MAX_UPGRADE_TIER:
		return []
	match upgrade_id:
		"drill":
			match cur:
				1: return [{"item_id": "ore_korit", "name": "Корит", "count": 10}, {"item_id": "ore_lumit", "name": "Люмит", "count": 6}]
				2: return [{"item_id": "ore_valf", "name": "Вальф", "count": 12}, {"item_id": "ore_aurit", "name": "Аурит", "count": 4}]
				_: return [{"item_id": "ore_piroklast", "name": "Пирокласт", "count": 14}, {"item_id": "ore_aurit", "name": "Аурит", "count": 8}]
		"suit":
			match cur:
				1: return [{"item_id": "ore_korit", "name": "Корит", "count": 8}, {"item_id": "mite_chitin", "name": "Хитин клеща", "count": 4}, {"item_id": "ore_vyaznik", "name": "Вязник", "count": 6}]
				2: return [{"item_id": "ore_valf", "name": "Вальф", "count": 10}, {"item_id": "bat_wing", "name": "Перепонка крыла", "count": 4}, {"item_id": "ore_aurit", "name": "Аурит", "count": 3}]
				_: return [{"item_id": "ore_piroklast", "name": "Пирокласт", "count": 12}, {"item_id": "ore_kriolit", "name": "Криолит", "count": 6}]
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
	if not can_buy_upgrade(upgrade_id, inv, chest):
		return false
	for ing in get_upgrade_recipe(upgrade_id):
		CraftRecipes.consume_item(ing["item_id"], int(ing["count"]), inv, chest)
	match upgrade_id:
		"drill": drill_tier += 1
		"suit": suit_tier += 1
		"sorter": sorter_tier += 1
		_: return false
	progression_changed.emit()
	return true


# ── Бонусы от тиров ──────────────────────────────────────────

func get_drill_speed_mult() -> float:
	return 1.0 + float(drill_tier - 1) * 0.22


func get_drill_battery_mult() -> float:
	return maxf(0.60, 1.0 - float(drill_tier - 1) * 0.10)


func get_suit_max_integrity() -> float:
	return 100.0 + float(suit_tier - 1) * 25.0


func get_breach_chance_mult() -> float:
	return maxf(0.55, 1.0 - float(suit_tier - 1) * 0.12)


func get_lava_damage_mult() -> float:
	return maxf(0.45, 1.0 - float(suit_tier - 1) * 0.18)


func get_sorter_speed() -> float:
	return 12.0 * (1.0 + float(sorter_tier - 1) * 0.50)


# ── Сериализация ─────────────────────────────────────────────

func get_save_data() -> Dictionary:
	return {
		"max_unlocked_level": max_unlocked_level,
		"drill_tier": drill_tier,
		"suit_tier": suit_tier,
		"sorter_tier": sorter_tier,
	}


func load_save_data(d: Dictionary) -> void:
	max_unlocked_level = clampi(int(d.get("max_unlocked_level", 1)), 1, MAX_LEVEL)
	drill_tier = clampi(int(d.get("drill_tier", 1)), 1, MAX_UPGRADE_TIER)
	suit_tier = clampi(int(d.get("suit_tier", 1)), 1, MAX_UPGRADE_TIER)
	sorter_tier = clampi(int(d.get("sorter_tier", 1)), 1, MAX_UPGRADE_TIER)
	progression_changed.emit()
