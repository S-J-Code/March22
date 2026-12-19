extends Node
var failures: int = 0

func check(value: bool, message: String) -> void:
	if not value:
		failures += 1
		push_error(message)

func _ready() -> void:
	var errors: PackedStringArray = GameDB.validate_all()
	check(errors.is_empty(), "GameDB validation: %s" % str(errors))
	var survival := SuitSurvivalComponent.new()
	add_child(survival)
	var stats := PlayerStatsComponent.new()
	add_child(stats)
	survival.bind_stats(stats)
	var bar := TopBuffBarUI.new()
	add_child(bar)
	bar.bind_sources(survival, null, stats)
	check(survival.try_apply_effect("well_fed"), "well fed applies")
	check(survival.try_apply_effect("adrenaline"), "adrenaline applies")
	bar.refresh()
	check(bar.get_buff_count() == 2, "two badges")
	var badge: Node = bar._badges["adrenaline"]
	survival._tick_buffs(1.0)
	bar.refresh()
	check(bar._badges["adrenaline"] == badge, "timer retains badge")
	survival.remove_buff("well_fed")
	bar.refresh()
	check(bar._badges["adrenaline"] == badge, "removing another effect retains badge")
	(badge as Control).grab_focus()
	await get_tree().process_frame
	check(bar._details.visible, "focused effect shows description")
	var many: Array[Dictionary] = []
	for i: int in range(12):
		many.append({"id": "probe%d" % i, "text": "A long effect name %d" % i, "tip": "Details %d" % i, "col": Color.GREEN})
	bar._sync_row(bar._buff_row, many, true)
	var more: Button = bar._overflow_buttons[bar._buff_row]
	check(more.visible and more.text.begins_with("+"), "overflow button appears")
	check(more.tooltip_text.contains("Details 11"), "overflow includes hidden descriptions")
	bar.refresh()
	survival.food = 17.0
	bar.refresh()
	check(bar.get_debuff_count() == 0, "no hunger penalty at 17")
	survival.food = 14.0
	bar.refresh()
	check(bar.get_debuff_count() == 1, "hunger penalty below threshold")
	survival.safe_zone = false
	survival.oxygen = 0.0
	bar.refresh()
	check(bar._oxygen_panel.visible and bar._oxygen_label.text.contains("УДУШЬЕ"), "suffocation alert")
	var manager := SaveManager.new()
	manager.capture_player_survival(survival)
	manager.player_profile["player_survival"]["active_buffs"]["unknown"] = 12.0
	manager.restore_player_survival(survival)
	check(not survival.has_buff("unknown"), "unknown effect ignored")
	var inventory := InventoryComponent.new()
	add_child(inventory)
	var world_id: String = "effects-check"
	check(ClientChestInventoryRecovery.save_inventory_snapshot(manager, inventory, world_id, survival), "paired checkpoint saved")
	var checkpoint: Dictionary = ClientChestInventoryRecovery.load_checkpoint(world_id)
	check((checkpoint.get("player_survival", {}).get("active_buffs", {}) as Dictionary).has("adrenaline"), "checkpoint includes effect")
	check(ClientChestInventoryRecovery.commit_inventory(manager, inventory, "operation", world_id, 0, survival), "inventory transaction saved")
	check(ClientChestInventoryRecovery.load_checkpoint(world_id).get("player_survival", {}).get("active_buffs", {}).has("adrenaline"), "transaction retains effect")
	manager.free()
	print("player_effects_check failures=", failures)
	get_tree().quit(1 if failures else 0)
