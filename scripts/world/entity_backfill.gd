extends RefCounted

# Candidates come from confirmed cuts. Only isolated grid pockets can be filled.
var _cuts: Dictionary = {}


func record_cells(cells: Array[Vector2i]) -> void:
	for cell in cells:
		_cuts.erase(cell)
		_cuts[cell] = true
	if _cuts.size() > 4096:
		var keys := _cuts.keys()
		for i in _cuts.size() - 4096:
			_cuts.erase(keys[i])


func choose(world, origin: Vector3, occupied: Array[Vector3]) -> Vector2i:
	for raw_cell in _cuts:
		var cell: Vector2i = raw_cell
		var distance := Vector2(cell).distance_squared_to(Vector2(origin.x, origin.z))
		if distance < 64.0 or distance > 196.0 or cell.length_squared() < 144:
			continue
		if not safe_pocket(world, cell, occupied):
			continue
		return cell
	return Vector2i(2147483647, 2147483647)


func safe_pocket(world, cell: Vector2i, occupied: Array[Vector3]) -> bool:
	if not _cuts.has(cell) or world._get_cached_density(cell.x, cell.y) >= ChunkData.ISO_LEVEL:
		return false
	for x in range(-1, 2):
		for z in range(-1, 2):
			var neighbor := cell + Vector2i(x, z)
			var coord := Vector2i(floori(float(neighbor.x) / ChunkData.CHUNK_SIZE),
				floori(float(neighbor.y) / ChunkData.CHUNK_SIZE))
			if not world.active_chunks.has(coord):
				return false
			if world._get_cached_liquid(neighbor.x, neighbor.y).y > 0:
				return false
	var exits := 0
	for x in range(-1, 2):
		for z in range(-1, 2):
			if (x != 0 or z != 0) and world._get_cached_density(cell.x + x, cell.y + z) < ChunkData.ISO_LEVEL:
				exits += 1
				if exits > 1:
					return false
	for pos in occupied:
		if Vector2(pos.x, pos.z).distance_squared_to(Vector2(cell)) < 9.0:
			return false
	return true


func consume(cell: Vector2i) -> void:
	_cuts.erase(cell)


func routes_preserved(world, start: Vector3, actors: Array[Vector3], blocked: Vector2i) -> bool:
	var origin := Vector2i(roundi(start.x), roundi(start.z))
	var before := _distances(world, origin, Vector2i(2147483647, 2147483647))
	var after := _distances(world, origin, blocked)
	for actor in actors:
		var cell := Vector2i(roundi(actor.x), roundi(actor.z))
		if not before.has(cell) or not after.has(cell):
			return false
		var previous := float(before[cell])
		var next := float(after[cell])
		if next > previous * 1.5 or next - previous > 15.0:
			return false
	return true


func _distances(world, origin: Vector2i, blocked: Vector2i) -> Dictionary:
	var distances: Dictionary = {}
	var queue: Array[Vector2i] = []
	if origin == blocked or not world.is_cell_walkable_cached(origin.x, origin.y):
		return distances
	queue.append(origin)
	distances[origin] = 0
	var index := 0
	while index < queue.size() and index < 4096:
		var cell := queue[index]
		index += 1
		for direction: Vector2i in [Vector2i.RIGHT, Vector2i.LEFT, Vector2i.UP, Vector2i.DOWN]:
			var neighbor := cell + direction
			if neighbor == blocked or distances.has(neighbor):
				continue
			var liquid: Vector2i = world._get_cached_liquid(neighbor.x, neighbor.y)
			if liquid.y >= 30 or not world.is_cell_walkable_cached(neighbor.x, neighbor.y):
				continue
			distances[neighbor] = int(distances[cell]) + 1
			queue.append(neighbor)
	return distances
