extends Node

# godot --headless --path . res://tests/trapped_miner_check.tscn
# Для ENet запустить ту же сцену в двух процессах с `-- host PORT` и `-- guest PORT`.

const SEED: int = 424242
const LEVEL: int = 2
const CORPSE_TRANSACTIONS := preload("res://scripts/networking/network_corpse_transactions.gd")

var _world: WorldManager
var _failed: bool = false
var _miner: PlayerZombie
var _network_slots: Array = []
var _network_revision: int = -1
var _network_take_id: int = -1
var _network_done: bool = false
var _network_pose: Vector3
var _corpse_transactions := CORPSE_TRANSACTIONS.new()
var _network_corpse_revisions: Dictionary = {}
var _network_corpse_revision_tracking: Dictionary = {}
var _network_corpse_pending_offers: Dictionary = {}
var _network_corpse_slot_reservations: Dictionary = {}
var network_player_spawner := {"avatars_by_peer": {}}
var loot_window: Node = null


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	_world = _make_world()
	var args: PackedStringArray = OS.get_cmdline_user_args()
	if args.is_empty():
		await _check_solo()
	else:
		await _check_network(args[0], int(args[1]))
	get_tree().quit(1 if _failed else 0)


func _make_world() -> WorldManager:
	var world := WorldManager.new()
	add_child(world)
	world.set_process(false)
	world.set_physics_process(false)
	world.set_level_and_seed(LEVEL, SEED)
	return world


func _check(condition: bool, label: String) -> void:
	if condition:
		print("PASS ", label)
	else:
		_failed = true
		printerr("FAIL ", label)


func _find_room() -> Vector2i:
	var count: int = 0
	var chosen := Vector2i.ZERO
	var cfg: Dictionary = GameDB.get_world_global()["trapped_miner_event"]
	for z in range(-9, 10):
		for x in range(-9, 10):
			var coord := Vector2i(x, z)
			var data: ChunkData = _world._generate_chunk_data(coord)
			if data.trapped_miner_center == ChunkData.NO_TRAPPED_MINER:
				continue
			count += 1
			var seed_value: int = _world._spawn_seed(coord) ^ 0x5E5D34A7
			var slots := WorldManager.TRAPPED_MINER_EVENT.roll_loot(GameDB, cfg, _world.biome.tier_ore, seed_value)
			if chosen == Vector2i.ZERO and slots[PlayerZombie.SLOT_ORE]["item"] != null and slots[PlayerZombie.SLOT_O2]["item"] != null:
				chosen = coord
	print("Rooms near the lift: %d of 361, fixture %s" % [count, chosen])
	_check(count > 0 and count < 20 and chosen != Vector2i.ZERO, "rare rooms with varied equipment")
	return chosen


func _key(coord: Vector2i) -> String:
	return PlayerZombie.MINE_EVENT_PREFIX + "%d_%d" % [coord.x, coord.y]


func _check_solo() -> void:
	var coord: Vector2i = _find_room()
	if _failed:
		return
	_world._load_chunk(coord)
	var data: ChunkData = _world.chunk_data_map[coord]
	var center: Vector2i = data.trapped_miner_center
	var fresh: ChunkData = _make_world()._generate_chunk_data(coord)
	_check(fresh.trapped_miner_center == center and fresh.density == data.density, "same seed and chunk yield the same room")
	var sealed: bool = true
	var dry: bool = true
	for z in range(-3, 4):
		for x in range(-3, 4):
			if absi(x) == 3 and absi(z) == 3:
				continue
			var solid: bool = data.get_density(center.x + x, center.y + z) >= ChunkData.ISO_LEVEL
			var expected_solid: bool = absi(x) == 3 or absi(z) == 3 or (absi(x) == 2 and absi(z) == 2)
			sealed = sealed and solid == expected_solid
			dry = dry and data.get_liquid_level(center.x + x, center.y + z) == 0
	_check(sealed and dry, "room starts sealed and dry")

	var miner := _world._active_spawn_keys.get(_key(coord)) as PlayerZombie
	_check(miner != null, "chunk loads one miner")
	if miner == null:
		return
	var save := SaveManager.new()
	add_child(save)
	_world.terrain_modified.connect(func(pos: Vector3, radius: float, strength: float, mat: int, op_seed: int) -> void:
		save.record_dig_event(LEVEL, pos, radius, strength, mat, op_seed))
	_check_digging(data, miner.position)
	miner.take_damage(1000.0)
	var ore: Dictionary = miner.get_loot_slot(PlayerZombie.SLOT_ORE)["meta"]
	var oxygen: Dictionary = miner.get_loot_slot(PlayerZombie.SLOT_O2)["meta"]
	_check(miner.is_dead() and _world.is_spawn_killed(miner.spawn_key), "miner death is recorded")
	_check(_is_partial_tier_ore(ore), "partially filled canister contains the current tier ore")
	_check(oxygen["charge"] > 0 and oxygen["charge"] < oxygen["max_charge"], "oxygen tank is partially filled")
	miner.set_loot_slot(PlayerZombie.SLOT_ORE, {"item": null, "count": 0, "meta": {}})
	miner.set_loot_slot(PlayerZombie.SLOT_O2, {"item": null, "count": 0, "meta": {}})

	_world._unload_chunk(coord)
	await get_tree().process_frame
	_world._load_chunk(coord)
	_check(is_instance_valid(miner) and miner.is_dead() and not _world._active_spawn_keys.has(miner.spawn_key),
		"reloading the chunk preserves the corpse without another miner")
	save.capture_level_entities(LEVEL, _world)
	save.data = JSON.parse_string(JSON.stringify(save.data))
	var restored_world: WorldManager = _make_world()
	save.apply_saved_deltas_to_world(LEVEL, restored_world)
	save.restore_level_entities(LEVEL, restored_world)
	var restored_data: ChunkData = restored_world._get_or_create_data(coord)
	_check(restored_data.density == data.density, "terrain delta reopens the room after a reload")
	var restored: PlayerZombie
	for corpse: Node in restored_world.get_children():
		if corpse is PlayerZombie and corpse.spawn_key == miner.spawn_key:
			restored = corpse
	_check(restored != null and restored.is_dead() and restored_world.is_spawn_killed(miner.spawn_key),
		"save round-trip preserves death")
	if restored != null:
		_check(restored.get_loot_slot(PlayerZombie.SLOT_ORE)["item"] == null
			and restored.get_loot_slot(PlayerZombie.SLOT_BELT_START)["item"] != null,
			"save round-trip preserves emptied equipment and remaining belt supplies")

	var crawler: EnemyBase = _world.spawn_enemy_at(miner.position, "test_crawler", "pale_crawler")
	crawler.take_damage(1000.0)
	var resonator: ItemData
	for slot: Dictionary in crawler.loot_slots:
		var item: ItemData = slot.get("item")
		if item != null and item.id == "crawler_resonator":
			resonator = item
	_check(resonator != null, "crawler corpse supplies the resonator")
	if resonator == null:
		return
	var icon_model: Node3D = ItemIconBaker.build_item_model(resonator.id)
	_check(icon_model.get_child_count() > 0, "resonator has a 3D icon model")
	icon_model.free()
	var recipe: Dictionary = CraftRecipes.get_recipe("craft_echolocator")
	var inventory := InventoryComponent.new()
	add_child(inventory)
	var workbench := WorkbenchWindowUI.new()
	add_child(workbench)
	workbench.open_workbench(inventory, null, null)
	inventory.add_item(GameDB.make_item_data("ore_lumit"), 2)
	inventory.add_item(GameDB.make_item_data("bat_echo_gland"), 1)
	workbench._craft_recipe(recipe)
	_check(inventory.count_item_id("injector_echolocator") == 0, "workbench requires the crawler trophy")
	inventory.add_item(resonator, 1)
	workbench._craft_recipe(recipe)
	_check(inventory.count_item_id("injector_echolocator") == 1 and inventory.count_item_id(resonator.id) == 0,
		"workbench consumes the trophy and crafts the injector")


func _is_partial_tier_ore(meta: Dictionary) -> bool:
	var ores: Dictionary = meta.get("ores", {})
	var total: int = int(meta.get("total", 0))
	return total > 0 and total < float(meta.get("capacity", 0)) and ores == {_world.biome.tier_ore: total}


func _check_digging(data: ChunkData, room_pos: Vector3) -> void:
	for dir: Vector2i in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
		var wall: Vector2i = data.trapped_miner_center + dir * 3
		var outside: Vector2i = wall + dir
		if data.get_material(wall.x, wall.y) != ChunkData.MaterialType.ROCK \
				or data.get_density(outside.x, outside.y) >= ChunkData.ISO_LEVEL:
			continue
		var direction := Vector3(dir.x, 0.0, dir.y)
		var entrance: Vector3 = room_pos + direction * 3.0
		var approach: Vector3 = room_pos + direction * 4.0
		_check(not _world.has_grid_los(approach, room_pos), "the rock blocks sight from the cave")
		_world.apply_brush(entrance, 1.35, -1000.0, -1, true, true, true, -1.0, [], 1.0, 7, false)
		_check(_world.has_grid_los(approach, room_pos), "digging opens the passage to the miner")
		return
	_check(false, "room has a diggable entrance")


func _get_network_actor_position(_peer_id: int) -> Vector3:
	return _network_pose


func _check_network(role: String, port: int) -> void:
	var coord: Vector2i = _find_room()
	if _failed:
		return
	Net.connection_status_changed.connect(func(status: String) -> void: print(role, " ", status))
	var key: String = _key(coord)
	if role == "host":
		Net.local_uuid = "12345678-1234-4123-8123-123456789ab1"
		var started: bool = Net.host_session(port) == OK
		_check(started, "ENet host started")
		if not started:
			return
		Net.set_authoritative_location_state(0, 0)
		Net.corpse_snapshot_requested.connect(func(peer: int, corpse_key: String, id: int) -> void:
			_corpse_transactions.handle_snapshot_request(self, peer, corpse_key, id))
		Net.corpse_transaction_requested.connect(func(peer: int, corpse_key: String, op: Dictionary, rev: int, id: int) -> void:
			_corpse_transactions.handle_transaction_request(self, peer, corpse_key, op, rev, id))
		Net.corpse_item_commit_received.connect(func(peer: int, corpse_key: String, id: int, count: int) -> void:
			_corpse_transactions.handle_item_commit(self, peer, corpse_key, id, count))
		for attempt in range(200):
			if not Net.handshake_peers.is_empty():
				break
			await get_tree().create_timer(0.05).timeout
		if Net.handshake_peers.is_empty():
			_check(false, "guest handshake")
			return
		_world._load_chunk(coord)
		_miner = _world._active_spawn_keys.get(key) as PlayerZombie
		_check(_miner != null and _miner.net_id > 0, "host spawns the miner with a network ID")
		if _miner == null:
			return
		_network_pose = _miner.position
		network_player_spawner.avatars_by_peer[Net.handshake_peers.keys()[0]] = _miner
		_miner.take_damage(1000.0)
		_world._unload_chunk(coord)
		for attempt in range(200):
			if _miner.get_loot_slot(PlayerZombie.SLOT_ORE)["item"] == null:
				break
			await get_tree().create_timer(0.05).timeout
		_check(_miner.get_loot_slot(PlayerZombie.SLOT_ORE)["item"] == null, "guest takes the canister exactly once from the host corpse")
		await get_tree().create_timer(0.35).timeout
		return

	Net.local_uuid = "12345678-1234-4123-8123-123456789ab2"
	Net.enemy_spawn_received.connect(_world.spawn_network_enemy)
	Net.enemy_died_received.connect(_world.apply_network_enemy_death)
	Net.corpse_snapshot_received.connect(func(corpse_key: String, slots: Array, rev: int) -> void:
		if corpse_key == key:
			_network_slots = slots
			_network_revision = rev)
	Net.corpse_item_offer_received.connect(func(corpse_key: String, id: int, item_id: String, count: int, meta: Dictionary, _rev: int) -> void:
		if corpse_key == key and id == _network_take_id:
			_check(item_id == "ore_canister" and count == 1 and _is_partial_tier_ore(meta), "guest offer preserves canister metadata")
			Net.commit_corpse_item(corpse_key, id, count))
	Net.corpse_transaction_result_received.connect(func(corpse_key: String, id: int, accepted: bool, slots: Array, _rev: int, _reason: String) -> void:
		if corpse_key == key and id == _network_take_id:
			_check(accepted and slots.size() > PlayerZombie.SLOT_ORE and slots[PlayerZombie.SLOT_ORE]["item_id"] == "",
				"guest sees the committed empty corpse slot")
			_network_done = true)
	if Net.join_session("127.0.0.1", port) != OK:
		_check(false, "ENet guest joined")
		return
	_world._load_chunk(coord)
	_check(not _world._active_spawn_keys.has(key), "guest generates the room without spawning a local miner")
	for attempt in range(200):
		for corpse: Node in get_tree().get_nodes_in_group("lootable_corpses"):
			if corpse is PlayerZombie and corpse.spawn_key == key:
				_miner = corpse
				break
		if _miner != null:
			break
		await get_tree().create_timer(0.05).timeout
	_check(_miner != null and _miner.is_network_puppet and _miner.is_dead(), "guest receives miner spawn and death")
	if _miner == null:
		return
	Net.request_corpse_snapshot(key)
	for attempt in range(100):
		if _network_revision >= 0:
			break
		await get_tree().create_timer(0.05).timeout
	_check(_network_revision >= 0 and _network_slots.size() == PlayerZombie.SLOT_BP_START
		and _is_partial_tier_ore(_network_slots[PlayerZombie.SLOT_ORE]["meta"]), "guest receives the host corpse slots")
	if _failed:
		return
	_network_take_id = Net.request_corpse_transaction(key,
		{"type": "take_slot", "slot": PlayerZombie.SLOT_ORE, "count": 1}, _network_revision)
	for attempt in range(100):
		if _network_done:
			break
		await get_tree().create_timer(0.05).timeout
	_check(_network_done, "corpse transaction completed")
