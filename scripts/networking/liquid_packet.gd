extends RefCounted

const MAX_CELLS: int = 450
const HEADER_BYTES: int = 10
const CELL_BYTES: int = 6
const FLOW_BYTES: int = 8
const FLOW_FLAG: int = 128


static func encode(cells: Array) -> PackedByteArray:
	var chunks: Dictionary[Vector2i, Array] = {}
	for cell: Dictionary in cells:
		var gx: int = cell["x"]
		var gz: int = cell["z"]
		var coord := Vector2i(floori(float(gx) / ChunkData.CHUNK_SIZE), floori(float(gz) / ChunkData.CHUNK_SIZE))
		if not chunks.has(coord):
			chunks[coord] = []
		chunks[coord].append(cell)
	var bytes := PackedByteArray()
	bytes.resize(chunks.size() * HEADER_BYTES + cells.size() * (CELL_BYTES + FLOW_BYTES))
	var offset: int = 0
	for coord: Vector2i in chunks:
		var batch: Array = chunks[coord]
		bytes.encode_s32(offset, coord.x)
		bytes.encode_s32(offset + 4, coord.y)
		bytes.encode_u16(offset + 8, batch.size())
		offset += HEADER_BYTES
		for cell: Dictionary in batch:
			var lx: int = int(cell["x"]) - coord.x * ChunkData.CHUNK_SIZE
			var lz: int = int(cell["z"]) - coord.y * ChunkData.CHUNK_SIZE
			var flow: Variant = cell.get("flow")
			bytes.encode_u16(offset, lz * ChunkData.CHUNK_SIZE + lx)
			bytes[offset + 2] = cell["density"]
			bytes[offset + 3] = cell["material"]
			bytes[offset + 4] = int(cell["type"]) | (FLOW_FLAG if flow is Vector2i else 0)
			bytes[offset + 5] = cell["level"]
			offset += CELL_BYTES
			if flow is Vector2i:
				bytes.encode_s32(offset, flow.x)
				bytes.encode_s32(offset + 4, flow.y)
				offset += FLOW_BYTES
	bytes.resize(offset)
	return bytes


static func decode(bytes: PackedByteArray) -> Array:
	var cells: Array = []
	if bytes.size() > MAX_CELLS * (HEADER_BYTES + CELL_BYTES + FLOW_BYTES):
		return cells
	var offset: int = 0
	while offset < bytes.size():
		if bytes.size() - offset < HEADER_BYTES:
			return []
		var gx: int = bytes.decode_s32(offset) * ChunkData.CHUNK_SIZE
		var gz: int = bytes.decode_s32(offset + 4) * ChunkData.CHUNK_SIZE
		var count: int = bytes.decode_u16(offset + 8)
		offset += HEADER_BYTES
		if count == 0 or count > MAX_CELLS - cells.size() or count * CELL_BYTES > bytes.size() - offset:
			return []
		for i in range(count):
			if bytes.size() - offset < CELL_BYTES:
				return []
			var index: int = bytes.decode_u16(offset)
			var flags: int = bytes[offset + 4]
			var liquid_type: int = flags & (FLOW_FLAG - 1)
			if index >= ChunkData.CHUNK_SIZE * ChunkData.CHUNK_SIZE or liquid_type > ChunkData.LiquidType.LAVA:
				return []
			@warning_ignore("integer_division")
			var z: int = gz + index / ChunkData.CHUNK_SIZE
			var x: int = gx + index % ChunkData.CHUNK_SIZE
			if absi(x) > 1000000 or absi(z) > 1000000:
				return []
			var cell: Dictionary = {
				"x": x, "z": z, "density": bytes[offset + 2], "material": bytes[offset + 3],
				"type": liquid_type, "level": bytes[offset + 5],
			}
			offset += CELL_BYTES
			if flags & FLOW_FLAG:
				if bytes.size() - offset < FLOW_BYTES:
					return []
				cell["flow"] = Vector2i(bytes.decode_s32(offset), bytes.decode_s32(offset + 4))
				offset += FLOW_BYTES
			cells.append(cell)
	return cells
