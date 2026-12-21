extends SceneTree

const Rules := preload("res://scripts/data/talent_rules.gd")

func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var key := InputEventKey.new()
	key.physical_keycode = KEY_T
	assert(key.is_action("talent_ability"))
	key.physical_keycode = KEY_F
	assert(not key.is_action("talent_ability"))
	var cfg: Dictionary = root.get_node("GameDB").talents
	assert(Rules.validate(cfg).is_empty())
	assert(Rules.reward(cfg, "base", 0, "kill", 25) == 0)
	assert(Rules.reward(cfg, "depth_1", 0, "kill", 25) == 1000)
	assert(Rules.reward_milli(cfg, "depth_1", 0, "rock", 1) == 100)
	assert(Rules.reward_milli(cfg, "depth_1", 0, "ore", 0.1) == 5)
	assert(Rules.reward_milli(cfg, "depth_1", 0, "kill", 60) == 1000)
	assert(Rules.reward_milli(cfg, "depth_1", 0, "kill", 60, 1.25) == 1250)
	assert(Rules.reward_milli(cfg, "depth_1", 0, "kill", 60, 1.5) == 1500)
	assert(Rules.reward(cfg, "depth_1", 270000, "kill", 25) == 0)
	assert(Rules.reward(cfg, "depth_1", 319999, "kill", 60) == 0)
	assert(Rules.reward(cfg, "depth_1", 320000, "kill", 25) == 0)
	assert(Rules.reward(cfg, "depth_1", 400000, "rock", 1) == 0)
	assert(Rules.rank_for(cfg, 999999) == 8 and Rules.rank_for(cfg, 1000000) == 9)
	assert(Rules.support_milli(cfg, 1000000) == 320000)
	var bad := cfg.duplicate(true)
	bad.progression.budget_xp = 2400
	assert(not Rules.validate(bad).is_empty())
	for area in Rules.AREAS:
		var cap := roundi(cfg[area].cap_xp * 1000)
		var stats: Node = load("res://scripts/player/player_stats_component.gd").new()
		stats.set_area(area)
		for j in range(10000):
			stats.award("kill", 60)
		assert(stats.held() == cap)
		stats.free()
	print("PASS talent balance")
	quit()
