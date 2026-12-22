extends Node


func _ready() -> void:
	call_deferred("_check_flare_upgrades")


func _check_flare_upgrades() -> void:
	var progression := ProgressionManager.new()
	var failures := 0
	for tier in range(ProgressionManager.MAX_FLARE_UPGRADES):
		progression.flare_upgrade = tier
		if progression.get_upgrade_recipe("flare").is_empty():
			failures += 1
		if ProgressionManager.flare_multiplier("burn_time", tier + 1) <= ProgressionManager.flare_multiplier("burn_time", tier):
			failures += 1
	var flare := FlareEntity.new()
	flare.upgrade_tier = 5
	add_child(flare)
	if not is_equal_approx(flare._light.omni_range, FlareVisual.LIGHT_RANGE * 1.5):
		failures += 1
	if not is_equal_approx(flare._base_energy, 3.5 * 1.75):
		failures += 1
	progression.flare_upgrade = 5
	if not progression.get_upgrade_recipe("flare").is_empty():
		failures += 1
	var saved := progression.get_save_data()
	progression.load_save_data({})
	progression.load_save_data(saved)
	if progression.flare_upgrade != 5:
		failures += 1
	progression.free()
	print("Flare upgrade failures: %d" % failures)
	get_tree().quit(1 if failures > 0 else 0)
