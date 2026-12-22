extends Node

var failures := 0

func _check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error(message)


func _ready() -> void:
	var size := Vector2i(1280, 720)
	if "--1080" in OS.get_cmdline_user_args():
		size = Vector2i(1920, 1080)
	var capture := DisplayServer.get_name() != "headless"
	var view := SubViewport.new()
	view.size = size
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(view)
	var game: Node = preload("res://scenes/main.tscn").instantiate()
	view.add_child(game)
	game._on_start_new_game("__suit_bench_ui_probe")
	await get_tree().create_timer(3.0).timeout
	var suit: SuitSurvivalComponent = game.player.survival
	var inv: InventoryComponent = game.player.inventory
	var bench: WorkbenchWindowUI = game.workbench_window
	# Cover a mix of rank progress, installed modules and uncrafted alternatives.
	suit.suit_ranks["armor"] = 1
	suit.suit_ranks["seal"] = 2
	suit.suit_owned["helmet_wide"] = true
	suit.suit_equipped["helmet"] = "helmet_wide"
	inv.flashlight_owned["lens_spot"] = true
	inv.flashlight_owned["lens_wide"] = true
	inv.change_flashlight_module("lens", "lens_spot", 1)
	game.base_world.suit_bench.open_ui_requested.emit(game.base_world.suit_bench)
	await get_tree().create_timer(0.5).timeout
	var module_index: int = bench._module_list.get_parent().get_parent().get_index()
	var lamp_index: int = bench._lamp_list.get_parent().get_parent().get_index()
	var upgrade_index: int = bench._upgrade_list.get_parent().get_parent().get_index()
	var repair_index: int = bench._repair_list.get_parent().get_parent().get_index()
	var visible_tabs := 0
	for i in range(bench._tabs.get_tab_count()):
		if not bench._tabs.is_tab_hidden(i):
			visible_tabs += 1
	_check(visible_tabs == 4, "service station has four separate tabs")
	_check(not game.character_window.visible, "service station is not covered by automatically opened inventory")
	_check(bench._repair_list.get_child_count() == 2, "service tab only has repair and sealing")
	_check(bench._lamp_module_details("lens", "").contains("100%"), "stock optics brightness")
	_check(bench._lamp_module_details("lens", "lens_spot").contains("110%"), "spot optics brightness")
	_check(bench._lamp_module_details("lens", "lens_wide").contains("90%"), "wide optics brightness")
	_check(bench._lamp_module_details("emitter", "emitter_eco").contains("60%"), "eco drain displayed")
	_check(bench._lamp_module_details("emitter", "emitter_pyro").contains("45"), "pyro overheat displayed")
	for i in [repair_index, upgrade_index, module_index, lamp_index]:
		bench._tabs.current_tab = i
		await get_tree().process_frame
		await get_tree().process_frame
		var tab := bench._tabs.get_current_tab_control()
		var list: VBoxContainer = [bench._repair_list, bench._upgrade_list, bench._module_list, bench._lamp_list][[repair_index, upgrade_index, module_index, lamp_index].find(i)]
		var scroll: ScrollContainer = list.get_parent()
		_check(list.size.x <= scroll.size.x + 1.0, "tab content fits scroll width: " + tab.name)
		_check(bench.size.x <= size.x + 1.0, "station fits viewport")
		if capture and i in [upgrade_index, module_index, lamp_index]:
			await RenderingServer.frame_post_draw
			var path := "user://suit_bench_%d_%s.png" % [size.x, str(tab.name)]
			_check(view.get_texture().get_image().save_png(path) == OK, "screenshot saved")
			print("SUIT_CAPTURE ", ProjectSettings.globalize_path(path))
	# Opening the normal workbench must hide the two service-station-only tabs.
	bench.open_workbench(inv, suit, game.base_world.chest, game.progression, game.base_world.workbench)
	_check(bench._tabs.is_tab_hidden(module_index) and bench._tabs.is_tab_hidden(lamp_index), "normal workbench hides suit-only tabs")
	# A missing container uses a plain status label instead of ingredient chips.
	var removed_tanks: Array[Dictionary] = []
	var tank: Dictionary = inv.find_container_upgrade_target("o2_tank")
	while not tank.is_empty():
		var container: String = tank["container"]
		var index: int = tank["index"]
		removed_tanks.append({"container": container, "index": index, "slot": inv.get_slot(container, index)})
		inv.set_slot_direct(container, index, inv._empty_slot())
		tank = inv.find_container_upgrade_target("o2_tank")
	bench.refresh()
	bench._tabs.current_tab = upgrade_index
	for i in range(5):
		await get_tree().process_frame
	var missing_labels: Array[Label] = []
	for node in bench._upgrade_list.find_children("*", "Label", true, false):
		var label := node as Label
		if label.text == GameDB.t("WB_CONTAINER_NO_TARGET"):
			missing_labels.append(label)
	_check(not missing_labels.is_empty(), "missing-container status is displayed")
	for label in missing_labels:
		var line_width: float = label.get_theme_font("font").get_string_size(label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, label.get_theme_font_size("font_size")).x
		print("UPGRADE_STATUS width=", label.size.x, " line_width=", line_width, " lines=", label.get_line_count())
		_check(label.size.x >= line_width and label.get_line_count() == 1, "missing-container status fits one line")
	for entry in removed_tanks:
		inv.set_slot_direct(entry["container"], entry["index"], entry["slot"])
	bench.refresh()
	var ordinary_body_cards := 0
	var drill_cards := 0
	for card in bench._upgrade_list.get_children():
		if card.get_meta("progression_upgrade", "") == "flashlight":
			ordinary_body_cards += 1
		if card.get_meta("progression_upgrade", "") == "drill":
			drill_cards += 1
	_check(ordinary_body_cards == 0 and drill_cards == 1, "normal bench contains drill, no flashlight housing")
	var tier: int = game.progression.get_upgrade_tier("flashlight")
	var recipe: Array = game.progression.get_upgrade_recipe("flashlight")
	var before: Dictionary = {}
	for ing: Dictionary in recipe:
		var id: String = ing["item_id"]
		inv.add_item(GameDB.make_item_data(id), int(ing["count"]) + 2, {})
		before[id] = inv.count_item_id(id)
	_check(game.progression.can_buy_upgrade("flashlight", inv, game.base_world.chest), "funded housing upgrade is available")
	bench._on_buy_upgrade("flashlight")
	_check(game.progression.get_upgrade_tier("flashlight") == tier, "normal bench cannot buy housing even via stale callback")
	bench.open_workbench(inv, suit, game.base_world.chest, game.progression, game.base_world.suit_bench)
	bench._tabs.current_tab = lamp_index
	for i in range(5):
		await get_tree().process_frame
	var cards: Array[Node] = []
	for card in bench._lamp_list.get_children():
		if card.get_meta("progression_upgrade", "") == "flashlight":
			cards.append(card)
	_check(cards.size() == 1, "service flashlight tab has exactly one housing upgrade card")
	if cards.size() == 1:
		var button: Button = cards[0].find_children("*", "Button", true, false)[0] as Button
		_check(not button.disabled, "housing upgrade button enabled when funded")
		view.notify_mouse_entered()
		var point := button.get_global_rect().get_center()
		var motion := InputEventMouseMotion.new()
		motion.position = point
		motion.global_position = point
		view.push_input(motion, true)
		for pressed in [true, false]:
			var event := InputEventMouseButton.new()
			event.position = point
			event.global_position = point
			event.button_index = MOUSE_BUTTON_LEFT
			event.pressed = pressed
			view.push_input(event, true)
		await get_tree().process_frame
		_check(game.progression.get_upgrade_tier("flashlight") == tier + 1, "click on service station buys new housing tier")
		for ing in recipe:
			var id: String = ing["item_id"]
			_check(inv.count_item_id(id) == int(before[id]) - int(ing["count"]), "exact housing cost paid: " + id)
		_check(inv.flashlight_id("lens") == "lens_spot", "installed lens preserved by housing purchase")
	print("SUIT_UI ", "PASS" if failures == 0 else "FAIL", " failures=", failures)
	get_tree().quit(0 if failures == 0 else 1)
