extends SceneTree

func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var db := root.get_node("GameDB")
	var errors: PackedStringArray = db.validate_all()
	if not errors.is_empty():
		printerr(errors)
		quit(1)
		return
	var data: Dictionary = db.get_weapon("flashlight")
	var lamp: Node = load("res://scripts/player/flashlight_component.gd").new()
	var suit: Node = load("res://scripts/player/suit_survival_component.gd").new()
	var main := SpotLight3D.new()
	var spill := SpotLight3D.new()
	lamp.configure({})
	lamp.tick(1.0, true, suit, null, 1.0)
	lamp.bind_lights(main, spill)
	lamp.configure(data)
	var initial: float = suit.battery
	lamp.tick(1.0, true, suit, null, 1.0)
	var ok := is_equal_approx(main.spot_range, data.spot_range) and is_equal_approx(main.spot_angle, data.spot_angle_deg)
	ok = ok and is_equal_approx(main.light_energy, data.main_energy) and is_equal_approx(spill.light_energy, data.spill_energy)
	ok = ok and is_equal_approx(suit.battery, initial - data.battery_drain_per_sec)
	for id: String in data.lenses:
		var lens: Dictionary = data.lenses[id]
		lamp.select_lens(id)
		var params: Vector3 = lamp.beam(1.0, 1.5, 2.0)
		ok = ok and params.is_equal_approx(Vector3(data.spot_angle_deg * lens.angle, data.spot_range * lens.range * 1.5, data.main_energy * lens.energy * 2.0))
		ok = ok and is_equal_approx(lamp.beam(0.0, 1.0, 1.0).x, data.angle_limits_deg[0])
		ok = ok and is_equal_approx(lamp.beam(100.0, 1.0, 1.0).x, data.angle_limits_deg[1])
		var before: float = suit.battery
		lamp.tick(1.0, true, suit, null, 1.0)
		ok = ok and is_equal_approx(suit.battery, before - data.battery_drain_per_sec)
		ok = ok and is_equal_approx(main.spot_range, data.spot_range * lens.range)
		ok = ok and is_equal_approx(main.light_energy, data.main_energy * lens.energy)
	lamp.select_lens("unknown")
	lamp.tick(0.0, true, suit, null, 1.0)
	ok = ok and lamp.lens_id.is_empty() and is_equal_approx(main.spot_range, data.spot_range)
	var remaining: float = suit.battery
	lamp.tick(1.0, false, suit, null, 1.0)
	ok = ok and not main.visible and not spill.visible and suit.battery == remaining
	suit.battery = data.low_battery_threshold / 2.0
	lamp.tick(0.0, true, suit, null, 1.0)
	ok = ok and main.visible and is_equal_approx(main.light_energy, data.main_energy / 2.0)
	suit.battery = 0.0
	lamp.tick(1.0, true, suit, null, 1.0)
	ok = ok and not main.visible and not spill.visible
	for node: Node in [lamp, suit, main, spill]:
		node.free()
	ok = await _workbench_check(db) and ok
	print("flashlight_check: ", ok)
	quit(0 if ok else 1)


func _workbench_check(db: Node) -> bool:
	var game: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(game)
	await process_frame
	var inv: Node = game.player.inventory
	var bench: Node = game.workbench_window
	var prog: Node = game.progression
	var saves: Node = game.save_manager
	var recipes: Script = load("res://scripts/base/craft_recipes.gd")
	var test_slot := "__flashlight_%s" % saves.make_world_id()
	saves.create_new_game(test_slot, 424242)
	inv.clear_all_slots()
	bench.open_workbench(inv, game.player.survival, null, prog)
	bench._on_filter_pressed("Фонарь")
	var ok: bool = recipes.get_recipe("craft_filter_amber").is_empty()
	for id: String in ["lens_spot", "lens_wide"]:
		var recipe: Dictionary = recipes.get_recipe("craft_" + id)
		if recipe.is_empty():
			return false
		for ingredient: Dictionary in recipe.ingredients:
			inv.add_item(db.make_item_data(ingredient.item_id), ingredient.count)
		bench._craft_recipe(recipe)
		ok = ok and inv.count_item_id(id) == 1
		for ingredient: Dictionary in recipe.ingredients:
			ok = ok and inv.count_item_id(ingredient.item_id) == 0
	var weight: float = inv.get_total_weight()
	bench._change_flashlight_module("lens", "lens_spot")
	ok = ok and inv.count_item_id("lens_spot") == 0 and game.player.flashlight.lens_id == "lens_spot"
	ok = ok and not inv.change_flashlight_module("lens", "lens_spot", 1)
	ok = ok and not inv.change_flashlight_module("filter", "lens_wide", 1)
	var filler: Variant = db.make_item_data("lens_spot")
	for cells: Array in [inv.belt_slots, inv.chest_slots]:
		for index in cells.size():
			if cells[index].get("item") == null:
				cells[index] = {"item": filler, "count": 1, "meta": {"test": true}}
	ok = ok and not inv.change_flashlight_module("lens", "", 1)
	bench._change_flashlight_module("lens", "lens_wide")
	for cells: Array in [inv.belt_slots, inv.chest_slots]:
		for index in cells.size():
			if cells[index].get("meta", {}).get("test", false):
				cells[index] = inv._empty_slot()
	ok = ok and inv.count_item_id("lens_spot") == 1 and is_equal_approx(weight, inv.get_total_weight())
	ok = ok and game.player.flashlight.lens_id == "lens_wide"
	for tier in [2, 3]:
		for ing: Dictionary in prog.get_upgrade_recipe("flashlight"):
			inv.add_item(db.make_item_data(ing.item_id), ing.count)
		var bought: bool = prog.buy_upgrade("flashlight", inv, null)
		ok = ok and bought and prog.flashlight_tier == tier
	saves.data.progression = prog.get_save_data()
	saves.capture_player_inventory(inv)
	var written: bool = saves.save_game()
	inv.reset_to_starter()
	prog.load_save_data({})
	var loaded: bool = saves.load_game(test_slot)
	if not written or not loaded:
		printerr("Flashlight save round trip failed")
		return false
	prog.load_save_data(saves.data.progression)
	saves.restore_player_inventory(inv)
	ok = ok and prog.flashlight_tier == 3 and game.player.flashlight.lens_id == "lens_wide"
	ok = ok and inv.count_item_id("lens_spot") == 1 and inv.count_item_id("lens_wide") == 0
	bench._change_flashlight_module("lens", "")
	ok = ok and inv.count_item_id("lens_wide") == 1 and game.player.flashlight.lens_id.is_empty()
	ok = ok and not inv.change_flashlight_module("lens", "", 3)
	var saved: Dictionary = saves.player_profile.player_inventory
	saved.flashlight_modules.lens.item.id = "unknown_module"
	saves.restore_player_inventory(inv)
	ok = ok and inv.flashlight_modules.is_empty()
	saved.erase("flashlight_modules")
	var legacy_written: bool = saves.save_game()
	inv.change_flashlight_module("lens", "lens_spot", 3)
	var legacy_loaded: bool = saves.load_game(test_slot)
	ok = ok and legacy_written and legacy_loaded
	saves.restore_player_inventory(inv)
	ok = ok and game.player.flashlight.lens_id.is_empty() and inv.count_item_id("lens_spot") == 1
	for suffix: String in ["", ".bak"]:
		var path: String = saves.get_slot_path(test_slot) + suffix
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
	bench.close_window()
	await process_frame
	await process_frame
	return ok
