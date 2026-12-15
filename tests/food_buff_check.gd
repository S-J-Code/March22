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
	check(stats.get_effective_stat_level("endurance") == 2, "endurance increased")
	check(stats.strength == 1 and stats.endurance == 1, "base stats unchanged")
	check(stats.get_max_comfortable_weight() > weight, "weight capacity increased")
	check(stats.get_max_stamina() > stamina and survival.max_stamina == stats.get_max_stamina(), "stamina capacity increased")
	check(stats.get_upgrade_cost("strength") == cost, "upgrade cost unchanged")
	check(stats.get_stamina_regen_mult() > 1.0 and stats.get_base_survival_drain_mult() < 1.0, "endurance effects")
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
	check(stats.get_effective_stat_level("strength") == 1 and stats.get_effective_stat_level("endurance") == 1, "stats restored")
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
	controller.free()
	print("Food buff checks=%d failures=%d" % [checks, failures])
	get_tree().quit(1 if failures else 0)
