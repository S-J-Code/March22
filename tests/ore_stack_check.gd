extends SceneTree


func _initialize() -> void:
	call_deferred("_check_stacks")


func _check_stacks() -> void:
	var db: Node = root.get_node("GameDB")
	var failures: int = 0
	for mat_id: int in OreCatalog.ORE_DEFS:
		var catalog_item: ItemData = OreCatalog.make_ore_item(mat_id)
		var db_item: ItemData = db.make_item_data(catalog_item.id) as ItemData
		if catalog_item.max_stack != 50 or db_item == null or db_item.max_stack != 50:
			push_error("Invalid ore stack: %s" % catalog_item.id)
			failures += 1
	print("Ore stack check: %d failures" % failures)
	quit(1 if failures > 0 else 0)
