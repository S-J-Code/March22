extends SceneTree

func _initialize() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	var manifest := JSON.new()
	if manifest.parse(FileAccess.get_file_as_string(args[0])) != OK:
		quit(2)
		return
	var pack := PCKPacker.new()
	if pack.pck_start(args[1]) != OK:
		quit(3)
		return
	for row: Dictionary in manifest.data:
		var err: Error = pack.add_file(str(row["res"]), str(row["path"]))
		if err != OK:
			printerr(row, " ", err)
			quit(4)
			return
	quit(0 if pack.flush() == OK else 5)
