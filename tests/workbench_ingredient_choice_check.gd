extends Node


func _ready() -> void:
	var recipe: Dictionary = CraftRecipes.get_recipe("craft_patch")
	var win := WorkbenchWindowUI.new()
	var flow := win._make_recipe_ingredients(recipe, {})
	var failures: int = 0
	var group := flow.get_child(0) as HBoxContainer
	if group == null or group.get_child_count() != 5:
		failures += 1
	else:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = true
		win._on_ingredient_select(event, "craft_patch", 0, "bat_wing")
		var resolved: Dictionary = CraftRecipes.resolve_ingredients(recipe, win._recipe_choices["craft_patch"])
		if resolved["ingredients"][0]["item_id"] != "bat_wing":
			failures += 1
		win._on_ingredient_select(event, "craft_patch", 0, "mite_chitin")
		resolved = CraftRecipes.resolve_ingredients(recipe, win._recipe_choices["craft_patch"])
		if resolved["ingredients"][0]["item_id"] != "mite_chitin":
			failures += 1
	flow.free()
	win.free()
	print("Workbench ingredient choice failures: %d" % failures)
	get_tree().quit(1 if failures > 0 else 0)
