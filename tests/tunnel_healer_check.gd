extends SceneTree


func _initialize() -> void:
	var digs: Array = []
	for i in range(200):
		digs.append({"x": 20.0 + i, "z": 0.0, "r": 1.35, "s": -220.0, "mat": -1})
	digs.append({"x": 2.0, "z": 0.0, "s": -220.0})
	digs.append({"x": 40.0, "z": 0.0, "s": 50.0})
	var result: Dictionary = TunnelHealer.heal_level_deltas(digs, 5, 12345)
	var healed: int = int(result["healed_count"])
	var deltas: Array = result["deltas"]
	var ok: bool = healed > 0 and deltas.size() == digs.size() + healed
	for i in range(digs.size()):
		ok = ok and float(deltas[i]["s"]) == float(digs[i]["s"])
	for i in range(digs.size(), deltas.size()):
		ok = ok and bool(deltas[i].get("heal_rock", false)) and int(deltas[i]["mat"]) == ChunkData.MaterialType.ROCK
	print("Tunnel healer check: ", "PASS" if ok else "FAIL")
	quit(0 if ok else 1)
