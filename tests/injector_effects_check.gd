extends Node
# godot --headless --path . res://tests/injector_effects_check.tscn

var failures: int = 0

func _ready() -> void:
	call_deferred("run_checks")

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error(message)

func run_checks() -> void:
	var db: Variant = get_node("/root/GameDB")
	var cfg: Dictionary = db.get_rpg_section("buffs")
	check(float(cfg["adrenaline_duration"]) == 60.0, "Adrenaline duration")
	check(float(cfg["coagulant_duration"]) == 15.0, "Coagulant duration")
	var inv := InventoryComponent.new()
	var surv := SuitSurvivalComponent.new()
	var player := PlayerController.new()
	player.inventory = inv
	player.survival = surv
	surv.bind_inventory(inv)
	surv.set_environment(SuitSurvivalComponent.EnvKind.MINE, 1.0)
	inv.o2_tank_slot = {"item": db.make_item_data("o2_tank"), "count": 1, "meta": {"charge": 10.0, "max_charge": 100.0}}
	surv.oxygen = 10.0
	var injector: ItemData = db.make_item_data("injector_coagulant")
	inv.set_slot_direct("belt", 0, {"item": injector, "count": 1, "meta": {}})
	player.use_slot_item("belt", 0)
	check(player._action_timer <= 0.0 and inv.get_slot("belt", 0).item != null, "Oxygen prevents use")

	surv.breaches = 2
	var drain: float = surv._compute_o2_drain(1.0)
	inv.set_slot_direct("belt", 1, {"item": db.make_item_data("injector_adrenaline"), "count": 1, "meta": {}})
	player.use_slot_item("belt", 1)
	player._tick_timed_action(1.0)
	check(is_equal_approx(surv.get_buff_time_remaining("adrenaline"), 60.0), "Adrenaline injection duration")
	check(is_equal_approx(surv._compute_o2_drain(1.0), drain), "Adrenaline has no oxygen penalty")
	check(surv.get_speed_multiplier(0.0) > 1.0 and surv.get_dig_multiplier() > 1.0, "Adrenaline bonuses")
	inv.o2_tank_slot.meta["charge"] = 0.0
	surv._process(2.0)
	check(is_equal_approx(surv.suffocation_timer, 2.0), "Countdown starts")
	player.use_slot_item("belt", 0)
	player._tick_timed_action(1.0)
	check(surv.has_buff("coagulant") and inv.get_slot("belt", 0).item == null, "Coagulant consumed during suffocation")
	check(is_equal_approx(surv._compute_o2_drain(1.0), drain), "Coagulant does not reduce leaks")
	surv._process(4.0)
	inv.set_slot_direct("belt", 0, {"item": injector, "count": 1, "meta": {}})
	player.use_slot_item("belt", 0)
	player._tick_timed_action(1.0)
	check(is_equal_approx(surv.get_buff_time_remaining("coagulant"), 26.0), "Repeated injection adds 15 seconds")
	var saves := SaveManager.new()
	saves.capture_player_survival(surv)
	var restored := SuitSurvivalComponent.new()
	restored.bind_inventory(inv)
	saves.restore_player_survival(restored)
	check(is_equal_approx(restored.suffocation_timer, 2.0) and is_equal_approx(restored.get_buff_time_remaining("coagulant"), 26.0), "Save restores pause and countdown")
	restored.free()
	saves.free()
	surv._process(26.5)
	check(is_equal_approx(surv.suffocation_timer, 2.5) and not surv.has_buff("coagulant"), "Countdown resumes after pause")

	inv.set_slot_direct("belt", 0, {"item": injector, "count": 1, "meta": {}})
	player.use_slot_item("belt", 0)
	inv.o2_tank_slot.meta["charge"] = 5.0
	player._tick_timed_action(1.0)
	check(inv.get_slot("belt", 0).item != null and not surv.has_buff("coagulant"), "Refill during injection prevents consumption")
	player.free()
	surv.free()
	inv.free()
	print("injector_effects_check failures=", failures)
	get_tree().quit(failures)
