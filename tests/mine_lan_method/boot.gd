extends SceneTree

func _initialize() -> void:
	call_deferred("_boot")

func _boot() -> void:
	await process_frame
	var net: Node = root.get_node_or_null("Net")
	var scene: PackedScene = load("res://scenes/main.tscn")
	var driver: Script = load("res://tests/mine_lan_method/driver.gd")
	if net == null or scene == null or driver == null:
		push_error("LAN method: bootstrap failed")
		quit(2)
		return
	var main: Node = scene.instantiate()
	root.add_child(main)
	current_scene = main
	var probe: Node = driver.new()
	probe.set("main", main)
	probe.set("net", net)
	root.add_child(probe)
