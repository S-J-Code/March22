extends Node
const PORT := 24932
const UUID := "12345678-1234-4123-8123-123456789abc"
func _ready() -> void:
	run.call_deferred()
func run() -> void:
	var game = preload("res://scenes/main.tscn").instantiate()
	add_child(game)
	Net.handshake_rejected.connect(func(peer: int, reason: String): print("Handshake ", peer, " ", reason))
	var args := OS.get_cmdline_user_args()
	if "--host" in args:
		if Net.host_session(PORT) != OK:
			get_tree().quit(1)
			return
		if "--restore" in args:
			if not game.save_manager.load_game("__effects_disconnect"):
				get_tree().quit(1)
				return
			game._start_loaded_game(true)
		else:
			game._on_start_new_game("__effects_disconnect")
		await get_tree().create_timer(45.0).timeout
		get_tree().quit()
		return
	Net.local_uuid = UUID
	if Net.join_session("127.0.0.1", PORT) != OK:
		get_tree().quit(1)
		return
	for i in range(240):
		if game._session_active and game.base_world != null and not game._is_transitioning:
			break
		await get_tree().create_timer(0.05).timeout
	if not game._session_active:
		print("DISCONNECT FAIL initial load")
		get_tree().quit(1)
		return
	var inv: InventoryComponent = game.player.inventory
	if "--restore" in args:
		var slot: Dictionary = inv.get_slot("belt", 0)
		var item := slot.get("item") as ItemData
		var ok: bool = item != null and item.id == "ration" and int(slot.get("count", 0)) == 1 and game.player.survival.has_buff("well_fed")
		print("DISCONNECT ", "PASS" if ok else "FAIL", " restored pair")
		get_tree().quit(0 if ok else 1)
		return
	inv.set_slot_direct("belt", 0, {"item": GameDB.make_item_data("ration"), "count": 2, "meta": {}})
	game._submit_guest_profile()
	await get_tree().create_timer(4.0).timeout
	game.player._complete_timed_action({"kind":"ration","container":"belt","index":0,"item_id":"ration"})
	var snapshot: Dictionary = ClientChestInventoryRecovery.load_checkpoint(Net.client_chest_world_id)
	var count: int = int(snapshot.get("player_inventory", {}).get("belt", [{}])[0].get("count", 0))
	var ok: bool = count == 1 and snapshot.get("player_survival", {}).get("active_buffs", {}).has("well_fed")
	print("DISCONNECT ", "READY" if ok else "FAIL", " consumed pair")
	if not ok:
		get_tree().quit(1)
		return
	await get_tree().create_timer(30.0).timeout
	get_tree().quit()

