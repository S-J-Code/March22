extends Node

var checks: int = 0
var failures: int = 0


func check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		print("FAIL ", label)


func _ready() -> void:
	var stats := PlayerStatsComponent.new()
	add_child(stats)
	var survival := SuitSurvivalComponent.new()
	add_child(survival)
	survival.bind_stats(stats)
	for path: String in ["res://scripts/player/player_controller.gd", "res://scripts/ui/character_window_ui.gd", "res://scripts/ui/top_buff_bar_ui.gd"]:
		var script: GDScript = load(path) as GDScript
		check(script != null and script.can_instantiate(), "load " + path)
	var db: Node = get_node("/root/GameDB")
	check(db.call("validate_all").is_empty(), "GameDB validation")
	var item: Dictionary = db.call("get_item_def", "ration")
	var buff_id: String = str(item.get("buff_id", ""))
	var weight: float = stats.get_max_comfortable_weight()
	var stamina: float = stats.get_max_stamina()
	var cost: int = stats.get_upgrade_cost("strength")
	check(survival.apply_configured_stat_buff(buff_id), "ration buff applied")
	check(stats.get_effective_stat_level("strength") == 2, "strength increased")
	check(stats.get_effective_stat_level("agility") == 2, "agility increased")
	check(stats.strength == 1 and stats.agility == 1, "base stats unchanged")
	check(stats.get_max_comfortable_weight() > weight, "weight capacity increased")
	check(stats.get_max_stamina() > stamina and survival.max_stamina == stats.get_max_stamina(), "stamina capacity increased")
	check(stats.get_upgrade_cost("strength") == cost, "upgrade cost unchanged")
	check(stats.get_stamina_regen_mult() > 1.0 and stats.get_base_survival_drain_mult() == 1.0, "agility effects")
	survival._tick_buffs(60.0)
	check(survival.apply_configured_stat_buff(buff_id), "buff refreshed")
	check(is_equal_approx(survival.get_buff_time_remaining(buff_id), 180.0), "timer refreshed")
	check(stats.get_effective_stat_level("strength") == 2, "no stacking")
	var saves := SaveManager.new()
	add_child(saves)
	survival._tick_buffs(20.0)
	survival.stamina = survival.max_stamina
	saves.capture_player_survival(survival)
	survival.reset_suit()
	check(stats.get_effective_stat_level("strength") == 1, "reset clears bonus")
	saves.restore_player_survival(survival)
	check(stats.get_effective_stat_level("strength") == 2, "save restores bonus")
	check(is_equal_approx(survival.get_buff_time_remaining(buff_id), 160.0), "save restores timer")
	check(is_equal_approx(survival.stamina, survival.max_stamina), "save restores buffed stamina")
	survival._tick_buffs(161.0)
	check(not survival.has_buff(buff_id), "buff expired")
	check(stats.get_effective_stat_level("strength") == 1 and stats.get_effective_stat_level("agility") == 1, "stats restored")
	check(is_equal_approx(survival.max_stamina, stamina), "stamina capacity restored")
	var inv := InventoryComponent.new()
	add_child(inv)
	var ration: ItemData = db.call("make_item_data", "ration")
	inv.set_slot_direct("chest", 0, {"item": ration, "count": 1, "meta": {}})
	var controller := PlayerController.new()
	controller.inventory = inv
	controller.survival = survival
	survival.food = 0.0
	controller._complete_timed_action({"kind": "ration", "container": "chest", "index": 0, "item_id": "ration"})
	check(inv.get_slot("chest", 0).get("item") == null, "ration consumed")
	check(is_equal_approx(survival.food, float(item.get("food_restore", 0))), "food restored")
	check(stats.get_effective_stat_level("strength") == 2, "consumption applies buff")
	_check_starting_meals(stats, survival, inv, controller, saves)
	controller.free()
	print("Food buff checks=%d failures=%d" % [checks, failures])
	get_tree().quit(1 if failures else 0)


func _check_starting_meals(stats: PlayerStatsComponent, survival: SuitSurvivalComponent,
		inv: InventoryComponent, controller: PlayerController, saves: SaveManager) -> void:
	survival.reset_suit()
	inv.clear_all_slots()
	stats.strength = 8
	stats.agility = 8
	stats.engineering = 8
	survival.stamina = 0.0
	survival._update_stamina(1.0)
	var base_regen: float = survival.stamina
	var base_speed: float = survival.get_speed_multiplier(0.0)
	var base_limit: float = stats.get_max_comfortable_weight()
	var base_throw: float = stats.get_max_throw_distance(6.4, 0.2)
	var chest := BaseStationsImpl.BaseChest.new()
	add_child(chest)
	var workbench := WorkbenchWindowUI.new()
	add_child(workbench)
	workbench.open_workbench(inv, survival, chest)
	var meal_recipes: Array[Dictionary] = CraftRecipes.get_all_recipes().filter(
		func(recipe: Dictionary) -> bool: return recipe["category"] == WorkbenchWindowUI.FOOD_CATEGORY)
	check(meal_recipes.size() == 3, "three starter food recipes")

	for id: String in ["meal_mite", "meal_bat", "meal_crawler"]:
		var recipe: Dictionary = CraftRecipes.get_recipe("craft_" + id)
		check(not recipe.is_empty() and recipe["category"] == WorkbenchWindowUI.FOOD_CATEGORY, id + " in food tab")
		if recipe.is_empty():
			continue
		for ingredient: Dictionary in recipe["ingredients"]:
			chest._add_to_chest(GameDB.make_item_data(ingredient["item_id"]), int(ingredient["count"]), {})
		workbench._craft_recipe(recipe)
		check(CraftRecipes.count_item_available(id, inv, null) == 1, id + " crafted")
		for ingredient: Dictionary in recipe["ingredients"]:
			check(CraftRecipes.count_item_available(ingredient["item_id"], inv, chest) == 0, id + " paid")
		var meal: ItemData = inv.get_slot("belt", 0).get("item")
		check(meal != null and meal.id == id and meal.item_type == ItemData.ItemType.RATION, id + " consumable")
		if meal == null:
			continue
		check(meal.detailed_description.contains("%") and not meal.detailed_description.contains("{"), id + " description formatted")
		check(meal.usage_hint == GameDB.t("FOOD_USE_HINT"), id + " has localized eat hint")
		survival.food = 50.0
		survival.water = 50.0
		controller.use_slot_item("belt", 0)
		controller._tick_timed_action(2.0)
		check(inv.get_slot("belt", 0).get("item") == null, id + " consumed")
		var data: Dictionary = GameDB.get_item_def(id)
		check(is_equal_approx(survival.food, 50.0 + float(data["food_restore"])), id + " restores food")
		check(is_equal_approx(survival.water, 50.0 + float(data["water_restore"])), id + " restores water")
		check(survival.has_buff(id), id + " effect applied")

	survival.stamina = 0.0
	survival._update_stamina(1.0)
	check(is_equal_approx(survival.stamina, base_regen * 1.20), "roast improves regeneration")
	check(is_equal_approx(survival.get_speed_multiplier(0.0), base_speed * 1.08), "jerky improves movement speed")
	check(is_equal_approx(stats.get_max_comfortable_weight(), base_limit + 5.0), "broth raises the weight limit by 5 kg")
	check(is_equal_approx(stats.get_max_throw_distance(6.4, 0.2), base_throw * 1.10), "broth increases throw range by 10 percent")
	check(is_equal_approx(survival.get_buff_time_remaining("meal_crawler"), 180.0), "broth lasts three minutes")
	for stat_id: String in PlayerStatsComponent.IDS:
		check(stats.get_effective_stat_level(stat_id) == 8, stat_id + " rank stays at eight")
	check(stats.perk().is_empty(), "food does not unlock rank nine perk")

	survival._tick_buffs(30.0)
	inv.add_item(GameDB.make_item_data("meal_bat"), 1, {})
	controller.use_slot_item("belt", 0)
	controller._tick_timed_action(2.0)
	check(is_equal_approx(survival.get_buff_time_remaining("meal_bat"), 120.0), "jerky refreshes duration")
	check(is_equal_approx(survival.get_speed_multiplier(0.0), base_speed * 1.08), "jerky bonus does not stack")
	saves.capture_player_survival(survival)
	survival.reset_suit()
	saves.restore_player_survival(survival)
	check(survival.has_buff("meal_bat") and survival.has_buff("meal_mite") and survival.has_buff("meal_crawler"), "all food effects restored")
	check(is_equal_approx(stats.get_max_comfortable_weight(), base_limit + 5.0), "restored broth raises the weight limit")
	survival._tick_buffs(211.0)
	survival.food = 50.0
	survival.water = 50.0
	survival.stamina = 0.0
	survival._update_stamina(1.0)
	check(is_equal_approx(survival.stamina, base_regen), "stamina regen restored after expiry")
	check(is_equal_approx(survival.get_speed_multiplier(0.0), base_speed), "speed restored after expiry")
	check(is_equal_approx(stats.get_max_comfortable_weight(), base_limit), "weight limit restored after expiry")
	check(is_equal_approx(stats.get_max_throw_distance(6.4, 0.2), base_throw), "throw range restored after expiry")
