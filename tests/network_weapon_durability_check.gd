extends Node

# Run two scene instances with -- host PORT and -- guest PORT.
const ITEMS: Array[String] = ["laser_pistol", "pickaxe_hatchet", "flamethrower"]
const ATTACKS: Array[String] = ["laser", "melee", "flame"]
const WORN_EFFICIENCY: float = 0.75
const REPAIRED_EFFICIENCY: float = 0.9642857142857143
const ACTOR := Vector3(0.0, 10.8, 0.0)

var main: Node
var target: EnemyBase
var received: int = 0
var failed: bool = false


func _ready() -> void:
	get_tree().create_timer(15.0).timeout.connect(_finish.bind(false, "timeout"))
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2 or args[0] not in ["host", "guest"] or not args[1].is_valid_int():
		_finish(false, "expected -- host PORT or -- guest PORT")
		return
	var host: bool = args[0] == "host"
	var port: int = int(args[1])
	print("Starting ", args[0], " on port ", port)
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	main.set_process(false)
	var arena := WorldManager.new()
	main.add_child(arena)
	main.world_manager = arena
	arena.set_process(false)
	arena.set_physics_process(false)
	var player: PlayerController = main.player
	player.world_manager = arena
	player.set_physics_process(false)
	player.global_position = ACTOR + (Vector3.RIGHT * 10.0 if host else Vector3.ZERO)
	player.collision_layer = 0
	player._visuals.global_rotation = Vector3.ZERO
	target = arena.spawn_enemy_at(Vector3(0.0, 10.0, -1.4), "test_target", "cave_mite", 1, true)
	target.set_physics_process(false)
	target.is_network_puppet = not host
	if host:
		Net.enemy_combat_request_received.connect(_measure_damage)
	else:
		Net.enemy_combat_result_received.connect(_record_result)
	Net.local_uuid = "12345678-1234-4123-8123-123456789ab1" if host else "12345678-1234-4123-8123-123456789ab2"
	Net.connection_status_changed.connect(func(status: String) -> void: print(args[0], ": ", status))
	var result: int = Net.host_session(port) if host else Net.join_session("127.0.0.1", port)
	if result != OK:
		_finish(false, "ENet startup error %s" % result)
		return
	while not Net.handshake_complete:
		await get_tree().process_frame
	main.current_location = main.Location.MINE
	if host:
		Net.set_authoritative_location_state(main.Location.MINE, 1)
		return

	var inv: InventoryComponent = player.inventory
	var station := BaseStationsImpl.WorkbenchStation.new()
	add_child(station)
	for index in range(ITEMS.size()):
		var slot: Dictionary = {
			"item": GameDB.make_item_data(ITEMS[index]),
			"count": 1,
			"meta": {"durability": 30.0, "charge": 100.0, "max_charge": 100.0, "has_battery": true},
		}
		inv.set_slot_direct("hand_left", 0, slot)
		inv.set_hotbar_link_ref(0, "hand_left", 0)
		inv.select_slot(0)
		for repaired in [false, true]:
			if repaired:
				# Prepare a repaired item using the same station method as the host workbench.
				var materials: Array[Dictionary] = InventoryComponent.get_repair_cost(slot)
				for ingredient_index in range(materials.size()):
					var ingredient: Dictionary = materials[ingredient_index]
					inv.set_slot_direct("chest", ingredient_index, {
						"item": GameDB.make_item_data(ingredient["item_id"]),
						"count": ingredient["count"], "meta": {},
					})
				station.slots[station.REPAIR_SLOT_IDX] = slot
				station.repair_item_in_repair_slot(inv, null)
				if not is_equal_approx(InventoryComponent.get_durability_ratio(slot), 0.9):
					_finish(false, "workbench did not restore the weapon to 90%")
					return
			for attempt in range(4):
				Net.send_player_pose(ACTOR, 0.0, false, false, player._resolve_equipped_tool())
				await get_tree().create_timer(0.05).timeout
			var expected_count: int = received + 1
			match index:
				0:
					player._hovered_world_target = target
					player._laser_cd = 0.0
					player._try_fire_laser()
				1:
					player._melee_cd = 0.0
					player._try_swing_pickaxe()
				2:
					player._network_flame_request_timer = 0.0
					player._tick_flamethrower(0.10)
			for attempt in range(60):
				if received >= expected_count:
					break
				await get_tree().create_timer(0.02).timeout
			if failed or received != expected_count:
				_finish(false, "missing or rejected attack %s repaired=%s" % [ATTACKS[index], repaired])
				return
			await get_tree().create_timer(0.8).timeout
	_finish(true, "guest received all six combat acknowledgements")


func _record_result(_id: int, accepted: bool, reason: String) -> void:
	received += 1
	failed = failed or not accepted
	print("guest attack %d accepted=%s reason=%s" % [received, accepted, reason])


func _measure_damage(_peer: int, _id: int, attack: String, _payload: Dictionary) -> void:
	if received >= ITEMS.size() * 2:
		_finish(false, "unexpected extra attack")
		return
	var index: int = received / 2
	var efficiency: float = WORN_EFFICIENCY if received % 2 == 0 else REPAIRED_EFFICIENCY
	var weapon: Dictionary = GameDB.get_weapon(ITEMS[index])
	var damage_type: int = [HealthComponent.DamageType.LASER, HealthComponent.DamageType.MELEE,
		HealthComponent.DamageType.FIRE][index]
	var resistance: float = target.health.resistances.get(damage_type, 1.0)
	var expected: float = (float(weapon["dps"]) * 0.1 if index == 2 else float(weapon["damage"])) * efficiency * resistance
	var actual: float = target.health.max_health - target.health.health
	var ok: bool = attack == ATTACKS[index] and absf(expected - actual) < 0.0001
	print("host %s efficiency=%.6f health_loss=%.6f expected=%.6f" % [attack, efficiency, actual, expected])
	if index == 2:
		var before: float = target.health.health
		target._tick_burn(target.BURN_TICK_INTERVAL)
		var burn: float = before - target.health.health
		var expected_burn: float = float(weapon["burn_dps"]) * target.BURN_TICK_INTERVAL * efficiency * resistance
		print("host burn health_loss=%.6f expected=%.6f" % [burn, expected_burn])
		ok = ok and absf(burn - expected_burn) < 0.0001
		target._burn_left = 0.0
		target._burn_dps = 0.0
		target._burn_tick = 0.0
	target.health.heal(target.health.max_health)
	failed = failed or not ok
	received += 1
	if received == ITEMS.size() * 2:
		get_tree().create_timer(1.2).timeout.connect(_finish.bind(not failed, "host measured all six attacks"))


func _finish(ok: bool, message: String) -> void:
	print("RESULT pass=%s %s" % [ok, message])
	get_tree().quit(0 if ok else 1)
