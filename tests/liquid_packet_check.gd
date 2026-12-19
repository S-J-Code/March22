extends SceneTree

const LiquidPacket = preload("res://scripts/networking/liquid_packet.gd")


func _initialize() -> void:
	var cells: Array = []
	var expected: Dictionary[Vector2i, Dictionary] = {}
	for i in range(LiquidPacket.MAX_CELLS):
		var x: int = (i % 30) - 16
		@warning_ignore("integer_division")
		var z: int = i / 30 - 1
		var cell: Dictionary = {"x": x, "z": z, "density": i % 256, "material": i % 10, "type": i % 3, "level": (i * 2) % 256}
		if i % 4 == 0:
			cell["flow"] = Vector2i(-i, i + 300)
		cells.append(cell)
		expected[Vector2i(x, z)] = cell
	var encoded: PackedByteArray = LiquidPacket.encode(cells)
	var decoded: Array = LiquidPacket.decode(encoded)
	var success: bool = decoded.size() == cells.size()
	for cell: Dictionary in decoded:
		success = success and expected.erase(Vector2i(cell["x"], cell["z"])) and cell in cells
	success = success and expected.is_empty()
	var truncated: PackedByteArray = encoded.duplicate()
	truncated.resize(truncated.size() - 1)
	success = success and LiquidPacket.decode(truncated).is_empty()
	var bad_index: PackedByteArray = encoded.duplicate()
	bad_index.encode_u16(LiquidPacket.HEADER_BYTES, 256)
	success = success and LiquidPacket.decode(bad_index).is_empty()
	var bad_count: PackedByteArray = encoded.duplicate()
	bad_count.encode_u16(8, LiquidPacket.MAX_CELLS + 1)
	success = success and LiquidPacket.decode(bad_count).is_empty()
	print("PASS: liquid packet round trip and invalid packets" if success else "FAIL: liquid packet")
	quit(0 if success else 1)
