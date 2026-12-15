extends RefCounted

const WALL_OFFSET: int = 3
const CANDIDATE_MIN: int = 5
const CANDIDATE_WIDTH: int = 7


static func carve_room(data: ChunkData, seed_value: int, cfg: Dictionary) -> void:
	if cfg.is_empty():
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	if rng.randf() >= float(cfg.get("candidate_chance", 0.0)):
		return
	var origin: Vector2i = data.chunk_coord * ChunkData.CHUNK_SIZE
	var min_distance: float = float(cfg["min_distance"])
	var candidate_count: int = CANDIDATE_WIDTH * CANDIDATE_WIDTH
	var first: int = rng.randi_range(0, candidate_count - 1)
	for offset in range(candidate_count):
		var index: int = (first + offset) % candidate_count
		var center := Vector2i(
			CANDIDATE_MIN + index % CANDIDATE_WIDTH,
			CANDIDATE_MIN + floori(float(index) / CANDIDATE_WIDTH)
		)
		if Vector2(origin + center).length_squared() < min_distance * min_distance:
			continue
		if _has_dry_approach(data, center) and _has_solid_shell(data, center):
			_carve_interior(data, center)
			data.trapped_miner_center = center
			return


static func _carve_interior(data: ChunkData, center: Vector2i) -> void:
	var edge: int = WALL_OFFSET - 1
	for z in range(-edge, edge + 1):
		for x in range(-edge, edge + 1):
			# Целые углы оставляют породу между полостью и возможной диагональной каверной.
			if absi(x) + absi(z) < edge * 2:
				data.set_density(center.x + x, center.y + z, 0)
				data.set_material(center.x + x, center.y + z, ChunkData.MaterialType.EMPTY)


static func _has_dry_approach(data: ChunkData, center: Vector2i) -> bool:
	# Два ряда сухого прохода за стеной из обычной породы.
	for dir: Vector2i in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
		var wall: Vector2i = center + dir * WALL_OFFSET
		if data.get_material(wall.x, wall.y) != ChunkData.MaterialType.ROCK:
			continue
		var side := Vector2i(-dir.y, dir.x)
		if _is_dry_air(data, wall + dir) and _is_dry_air(data, wall + dir + side) \
				and _is_dry_air(data, wall + dir * 2) and _is_dry_air(data, wall + dir * 2 + side):
			return true
	return false


static func _is_dry_air(data: ChunkData, node: Vector2i) -> bool:
	return data.get_density(node.x, node.y) < ChunkData.ISO_LEVEL \
		and data.get_liquid_level(node.x, node.y) == 0


static func _has_solid_shell(data: ChunkData, center: Vector2i) -> bool:
	for z in range(center.y - WALL_OFFSET, center.y + WALL_OFFSET + 1):
		for x in range(center.x - WALL_OFFSET, center.x + WALL_OFFSET + 1):
			var dx: int = absi(x - center.x)
			var dz: int = absi(z - center.y)
			if dx == WALL_OFFSET and dz == WALL_OFFSET:
				continue
			if data.get_density(x, z) < ChunkData.ISO_LEVEL or data.get_liquid_level(x, z) > 0:
				return false
			if dx < WALL_OFFSET and dz < WALL_OFFSET and data.get_material(x, z) == ChunkData.MaterialType.BEDROCK:
				return false
	return true


static func roll_loot(db: Variant, cfg: Dictionary, tier_ore: int,
		seed_value: int) -> Array[Dictionary]:
	var slots: Array[Dictionary] = PlayerZombie.make_empty_loot_slots()
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	if rng.randf() < float(cfg["ore_canister_chance"]):
		var canister: ItemData = db.make_item_data("ore_canister")
		if canister != null and ChunkData.is_ore(tier_ore):
			var amount: int = roundi(canister.max_capacity * rng.randf_range(
				float(cfg["ore_fill_min"]), float(cfg["ore_fill_max"])))
			slots[PlayerZombie.SLOT_ORE] = {"item": canister, "count": 1, "meta": {
				"capacity": canister.max_capacity,
				"ores": {tier_ore: amount},
				"total": amount,
			}}
	if rng.randf() < float(cfg["oxygen_tank_chance"]):
		var tank: ItemData = db.make_item_data("o2_tank")
		if tank != null:
			var charge: int = roundi(tank.max_capacity * rng.randf_range(
				float(cfg["oxygen_fill_min"]), float(cfg["oxygen_fill_max"])))
			slots[PlayerZombie.SLOT_O2] = {"item": tank, "count": 1, "meta": {
				"max_charge": tank.max_capacity, "charge": charge,
			}}
	var supplies: Array = cfg["supplies"]
	if not supplies.is_empty():
		var entry: Dictionary = supplies[rng.randi_range(0, supplies.size() - 1)]
		var item: ItemData = db.make_item_data(str(entry["item_id"]))
		if item != null:
			var count: int = rng.randi_range(int(entry["min"]), int(entry["max"]))
			slots[PlayerZombie.SLOT_BELT_START] = {"item": item, "count": count, "meta": {}}
	return slots
