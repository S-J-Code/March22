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
	assert(is_equal_approx(float(data.lenses.lens_spot.energy), 1.1))
	assert(is_equal_approx(float(data.lenses.lens_wide.energy), 0.9))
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
	ok = _power_check(lamp, suit, data) and ok
	ok = _flash_check(lamp, suit, data) and ok
	ok = _cell_check(lamp, suit, db, data) and ok
	suit.battery = 0.0
	lamp.tick(1.0, true, suit, null, 1.0)
	ok = ok and not main.visible and not spill.visible
	for node: Node in [lamp, suit, main, spill]:
		node.free()
	ok = await _workbench_check(db) and ok
	print("flashlight_check: ", ok)
	quit(0 if ok else 1)


func _power_check(lamp: Node, suit: Node, data: Dictionary) -> bool:
	var main: SpotLight3D = lamp.main
	var spill: SpotLight3D = lamp.spill
	var original := main.light_color
	var spill_color := spill.light_color
	var ok := true
	lamp.select_lens("lens_spot")
	for id: String in data.emitters:
		var spec: Dictionary = data.emitters[id]
		lamp.select_emitter(id)
		var before: float = suit.battery
		lamp.tick(2.0, true, suit, null, 0.75)
		ok = ok and is_equal_approx(suit.battery, before - data.battery_drain_per_sec * spec.drain * 1.5)
		ok = ok and is_equal_approx(main.light_energy, data.main_energy * data.lenses.lens_spot.energy * spec.energy)
		ok = ok and is_equal_approx(spill.light_energy, data.spill_energy * spec.energy)
		ok = ok and is_equal_approx(lamp.fear_mult, spec.get("fear_mult", 1.0))
	lamp.select_lens("")
	lamp.select_emitter("unknown")
	ok = ok and lamp.emitter_id.is_empty()
	var low: Dictionary = data.low_battery
	suit.max_battery = 250.0
	suit.battery = low.threshold_ratio * suit.max_battery
	lamp.tick(0.0, true, suit, null, 1.0)
	ok = ok and main.light_color == original and is_equal_approx(main.spot_range, data.spot_range)
	suit.battery = low.flicker_ratio * suit.max_battery
	lamp.tick(0.0, true, suit, null, 1.0)
	ok = ok and main.light_color == Color(low.color) and spill.light_color == main.light_color
	ok = ok and is_equal_approx(main.spot_range, data.spot_range * low.beam_mult)
	ok = ok and is_equal_approx(main.spot_angle, data.spot_angle_deg * low.beam_mult)
	ok = ok and is_equal_approx(main.light_energy, data.main_energy)
	suit.battery -= 1.0
	lamp.tick(0.0, true, suit, null, 1.0)
	ok = ok and is_equal_approx(main.light_energy, data.main_energy * low.flicker_energy_mult)
	lamp.tick(low.flicker_duration_sec, true, suit, null, 1.0)
	ok = ok and is_equal_approx(main.light_energy, data.main_energy)
	suit.battery = suit.max_battery
	lamp.select_emitter("emitter_pyro")
	var pyro: Dictionary = data.emitters.emitter_pyro
	lamp.tick(pyro.overheat_sec - 1.0, true, suit, null, 1.0)
	ok = ok and not lamp.overheated and main.light_color == original and spill.light_color == spill_color
	lamp.tick(1.0, true, suit, null, 1.0)
	ok = ok and lamp.overheated and is_equal_approx(main.light_energy, data.main_energy * pyro.energy * pyro.flicker_energy_mult)
	lamp.tick(pyro.cooldown_sec - 1.0, false, suit, null, 1.0)
	lamp.tick(1.0, true, suit, null, 1.0)
	ok = ok and lamp.overheated
	lamp.tick(pyro.cooldown_sec, false, suit, null, 1.0)
	ok = ok and not lamp.overheated
	lamp.select_emitter("")
	if not ok:
		printerr("Emitter, charge or heat regression")
	return ok


func _flash_check(lamp: Node, suit: Node, data: Dictionary) -> bool:
	var spec: Dictionary = data.flash
	suit.battery = suit.max_battery
	var before: float = suit.battery
	var ok: bool = lamp.try_flash(suit, true, "filter_red") == 0.0
	ok = ok and lamp.try_flash(suit, true, "filter_uv") == 0.0
	ok = ok and lamp.try_flash(suit, false, "") == 0.0
	var duration: float = lamp.try_flash(suit, true, "")
	ok = ok and is_equal_approx(duration, spec.blind_sec)
	ok = ok and is_equal_approx(suit.battery, before - suit.max_battery * spec.cost_ratio)
	ok = ok and lamp.try_flash(suit, true, "") == 0.0
	lamp.tick(spec.cooldown_sec, false, suit, null, 1.0)
	suit.battery = suit.max_battery * spec.cost_ratio - 0.01
	ok = ok and lamp.try_flash(suit, true, "") == 0.0
	return ok


func _cell_check(lamp: Node, suit: Node, db: Node, data: Dictionary) -> bool:
	var inv: Node = load("res://scripts/inventory/inventory_component.gd").new()
	suit.bind_inventory(inv)
	inv.battery_slot = {"item": db.make_item_data("battery"), "count": 1,
		"meta": {"charge": 40.0, "max_charge": 200.0}}
	lamp.select_emitter("emitter_eco")
	var loss: float = inv.get_equipped_battery_loss_multiplier()
	lamp.tick(1.0, true, suit, null, 1.0)
	var expected: float = 40.0 - data.battery_drain_per_sec * data.emitters.emitter_eco.drain * loss
	var ok := is_equal_approx(inv.battery_slot.meta.charge, expected)
	ok = ok and is_equal_approx(lamp.main.spot_range, data.spot_range * data.low_battery.beam_mult)
	inv.battery_slot.meta.charge = 0.001
	lamp.tick(1.0, true, suit, null, 1.0)
	ok = ok and not lamp.main.visible and inv.battery_slot.meta.charge == 0.0
	suit.bind_inventory(null)
	inv.free()
	lamp.select_emitter("")
	return ok


func _fear_check(player: Node, spec: Dictionary) -> bool:
	var mite: Node3D = load("res://scripts/enemies/cave_mite.gd").new()
	var world: Node = load("res://scripts/world/world_manager.gd").new()
	var chunk: RefCounted = load("res://scripts/world/chunk_data.gd").new(Vector2i.ZERO)
	world.chunk_data_map[Vector2i.ZERO] = chunk
	root.add_child(mite)
	mite.world_manager = world
	var previous_world: Node = player.world_manager
	player.world_manager = world
	var suit: Node = load("res://scripts/player/suit_survival_component.gd").new()
	player.flashlight.tick(0.0, true, suit, null, 1.0)
	mite.perception.target = player
	var light: SpotLight3D = player.flashlight.main
	var original := light.global_transform
	var was_visible := light.visible
	light.visible = true
	light.global_transform = Transform3D(Basis.IDENTITY, Vector3(5, 1, 10))
	mite.global_position = Vector3(5, 1, 5)
	var ok := is_equal_approx(mite.light_fear._light_fear_mult(), spec.fear_mult)
	ok = ok and player.get_light_exposure(Vector3(5, 1, 12)) == 0.0
	var previous_battery: Dictionary = player.inventory.battery_slot
	player.inventory.battery_slot = {"item": root.get_node("GameDB").make_item_data("battery"),
		"count": 1, "meta": {"charge": 100.0, "max_charge": 100.0}}
	var bat_node: Node3D = load("res://scripts/enemies/cave_bat.gd").new()
	root.add_child(bat_node)
	bat_node.global_position = mite.global_position
	var bat_state: int = bat_node.state
	player._try_flashlight_flash()
	ok = ok and mite._blind_left > 0.0 and bat_node.state == bat_state
	bat_node.free()

	chunk.set_density(5, 7, 255)
	ok = ok and not mite.light_fear.is_lit()
	mite._blind_left = 0.0
	player.flashlight.tick(8.0, false, suit, null, 1.0)
	player.flashlight.tick(0.0, true, suit, null, 1.0)
	player._try_flashlight_flash()
	ok = ok and mite._blind_left == 0.0
	player.inventory.battery_slot = previous_battery
	var flare := Node3D.new()
	root.add_child(flare)
	flare.global_position = mite.global_position
	world.active_flares.append(flare)
	ok = ok and is_equal_approx(mite.light_fear._light_fear_mult(), 1.0)
	light.global_transform = original
	light.visible = was_visible
	player.flashlight.tick(0.0, false, suit, null, 1.0)
	ok = ok and player.get_light_exposure(player.global_position) == 0.0
	player.world_manager = previous_world
	suit.free()
	flare.free()
	mite.free()
	world.free()
	if not ok:
		printerr("Light fear regression")
	return ok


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
	var suit_station: Node = load("res://scripts/base/base_stations_impl.gd").SuitBenchStation.new()
	suit_station.process_mode = Node.PROCESS_MODE_DISABLED
	game.add_child(suit_station)
	bench.open_workbench(inv, game.player.survival, null, prog, suit_station)
	bench._on_filter_pressed("Фонарь")
	var ok: bool = recipes.get_recipe("craft_filter_amber").is_empty()
	for id: String in ["lens_spot", "lens_wide"]:
		var recipe: Dictionary = recipes.get_recipe("craft_" + id)
		if recipe.is_empty():
			return false
		for ingredient: Dictionary in recipe.ingredients:
			inv.add_item(db.make_item_data(ingredient.item_id), ingredient.count)
		bench._craft_recipe(recipe)
		ok = ok and inv.flashlight_owned.has(id) and inv.count_item_id(id) == 0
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
	ok = ok and inv.change_flashlight_module("lens", "", 1)
	bench._change_flashlight_module("lens", "lens_wide")
	for cells: Array in [inv.belt_slots, inv.chest_slots]:
		for index in cells.size():
			if cells[index].get("meta", {}).get("test", false):
				cells[index] = inv._empty_slot()
	ok = ok and inv.flashlight_owned.has("lens_spot") and is_equal_approx(weight, inv.get_total_weight())
	ok = ok and game.player.flashlight.lens_id == "lens_wide"
	for id: String in ["emitter_eco", "emitter_pyro", "emitter_lumite"]:
		var emitter_recipe: Dictionary = recipes.get_recipe("craft_" + id)
		for ingredient: Dictionary in emitter_recipe.ingredients:
			inv.add_item(db.make_item_data(ingredient.item_id), ingredient.count)
		bench._craft_recipe(emitter_recipe)
		ok = ok and inv.flashlight_owned.has(id) and inv.count_item_id(id) == 0
		ok = ok and not inv.change_flashlight_module("emitter", id, prog.flashlight_tier)
		if id != "emitter_lumite":
			inv.consume_item_id(id, 1)
	for tier in [2, 3]:
		for ing: Dictionary in prog.get_upgrade_recipe("flashlight"):
			inv.add_item(db.make_item_data(ing.item_id), ing.count)
		var bought: bool = prog.buy_upgrade("flashlight", inv, null)
		ok = ok and bought and prog.flashlight_tier == tier
		if tier == 2:
			bench._change_flashlight_module("emitter", "emitter_lumite")
			ok = ok and game.player.flashlight.emitter_id == "emitter_lumite"
	ok = _fear_check(game.player, db.get_weapon("flashlight").emitters.emitter_lumite) and ok
	for id: String in ["filter_uv", "filter_red"]:
		var recipe: Dictionary = recipes.get_recipe("craft_" + id)
		for ing: Dictionary in recipe.ingredients:
			inv.add_item(db.make_item_data(ing.item_id), ing.count)
		bench._craft_recipe(recipe)
		ok = ok and inv.flashlight_owned.has(id) and inv.count_item_id(id) == 0
	ok = ok and inv.change_flashlight_module("filter", "filter_red", prog.flashlight_tier)
	ok = ok and game.player.flashlight.fear_mult == 0.0
	ok = ok and game.player.flashlight.try_flash(game.player.survival, true, "filter_red") == 0.0
	ok = ok and inv.change_flashlight_module("filter", "filter_uv", prog.flashlight_tier)
	ok = ok and game.player.flashlight.try_flash(game.player.survival, true, "filter_uv") == 0.0
	ok = ok and inv.change_flashlight_module("filter", "", prog.flashlight_tier)
	var mine: Node = load("res://scripts/world/world_manager.gd").new()
	game.player.world_manager = mine
	game.player.is_flashlight_on = true
	game.player._start_filter_change()
	game.player._tick_filter_change(1.0)
	ok = ok and not game.player.is_flashlight_on and game.player.flashlight.filter_id.is_empty()
	game.player._tick_filter_change(0.5)
	ok = ok and game.player.is_flashlight_on and game.player.flashlight.filter_id == "filter_uv"
	ok = ok and inv.flashlight_id("filter").is_empty()
	game.player._start_filter_change()
	game.player._tick_filter_change(1.5)
	ok = ok and game.player.flashlight.filter_id == "filter_red"
	game.player.world_manager = null
	mine.free()
	var avatar: Node = load("res://scenes/network_player_avatar.tscn").instantiate()
	game.add_child(avatar)
	avatar.apply_flashlight_optics(["lens_wide", "emitter_eco", "filter_red"])
	ok = ok and avatar.flashlight_filter_id() == "filter_red"
	ok = ok and avatar.get_flashlight_fear_mult() == 0.0
	var energy: float = avatar.flashlight.light_energy
	avatar.play_flashlight_flash()
	avatar.apply_flashlight_optics(["lens_wide", "emitter_eco", "filter_red"])
	ok = ok and avatar.flashlight.light_energy > energy
	avatar.free()


	saves.data.progression = prog.get_save_data()
	saves.capture_player_inventory(inv)
	inv.clear_all_slots()
	game._grant_respawn_kit(inv, false)
	ok = ok and inv.flashlight_id("lens") == "lens_wide"
	ok = ok and inv.flashlight_id("emitter") == "emitter_lumite"
	saves.restore_player_inventory(inv)
	var written: bool = saves.save_game()
	inv.reset_to_starter()
	prog.load_save_data({})
	var loaded: bool = saves.load_game(test_slot)
	if not written or not loaded:
		printerr("Flashlight save round trip failed")
		return false
	prog.load_save_data(saves.data.progression)
	saves.restore_player_inventory(inv)
	ok = ok and game.player.flashlight.emitter_id == "emitter_lumite"
	ok = ok and prog.flashlight_tier == 3 and game.player.flashlight.lens_id == "lens_wide"
	ok = ok and inv.flashlight_owned.has("lens_spot") and inv.count_item_id("lens_wide") == 0
	bench._change_flashlight_module("lens", "")
	ok = ok and inv.flashlight_owned.has("lens_wide") and game.player.flashlight.lens_id.is_empty()
	ok = ok and not inv.change_flashlight_module("lens", "", 3)
	var saved: Dictionary = saves.player_profile.player_inventory
	ok = ok and not saved.has("flashlight_modules")
	saves.player_profile.flashlight_equipped.lens = "unknown_module"
	saves.restore_player_inventory(inv)
	ok = ok and inv.flashlight_id("lens").is_empty() and inv.flashlight_id("emitter") == "emitter_lumite"
	saves.player_profile.erase("flashlight_equipped")
	var legacy: Script = load("res://scripts/save/save_manager.gd")
	saved["flashlight_modules"] = {"lens": legacy.serialize_slot({
		"item": db.make_item_data("lens_wide"), "count": 1, "meta": {}
	})}
	var legacy_written: bool = saves.save_game()
	inv.change_flashlight_module("lens", "lens_spot", 3)
	var legacy_loaded: bool = saves.load_game(test_slot)
	ok = ok and legacy_written and legacy_loaded
	saves.restore_player_inventory(inv)
	ok = ok and game.player.flashlight.lens_id == "lens_wide" and inv.flashlight_owned.has("lens_spot")
	for suffix: String in ["", ".bak"]:
		var path: String = saves.get_slot_path(test_slot) + suffix
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
	bench.close_window()
	await process_frame
	await process_frame
	return ok
