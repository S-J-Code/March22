extends SceneTree

func _initialize() -> void:
	call_deferred("_boot")

func _boot() -> void:
	await process_frame
	var folder: String = ""
	var role: String = ""
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--run-dir="):
			folder = arg.trim_prefix("--run-dir=")
		if arg.begins_with("--role="):
			role = arg.trim_prefix("--role=")
	var start: int = Time.get_ticks_usec()
	var scene: PackedScene = load("res://scenes/main.tscn")
	var loaded: int = Time.get_ticks_usec()
	var main: Node = scene.instantiate()
	var instantiated: int = Time.get_ticks_usec()
	root.add_child(main)
	current_scene = main
	var added: int = Time.get_ticks_usec()
	var file := FileAccess.open(folder.path_join(role + ".boot.json"), FileAccess.WRITE)
	file.store_string(JSON.stringify({"load_start_us": start, "loaded_us": loaded,
		"instantiated_us": instantiated, "added_us": added,
		"epoch_us": int(Time.get_unix_time_from_system() * 1000000.0),
		"ticks_us": Time.get_ticks_usec(), "main_thread": OS.get_main_thread_id()}))
	file.close()
	var driver: Script = load("res://tests/mine_lan_method/cold_driver.gd")
	var probe: Node = driver.new()
	probe.set("main", main)
	probe.set("net", root.get_node("Net"))
	root.add_child(probe)
