extends Node

const PORT := 24898
const SLOT := "__guest_profile_check"
const GUEST_UUID := "12345678-1234-4123-8123-123456789abc"


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	var game := preload("res://scenes/main.tscn").instantiate()
	add_child(game)
	var args := OS.get_cmdline_user_args()
	var restore := "--restore" in args
	if "--host" in args:
		if Net.host_session(PORT) != OK:
			_finish(false, "host session")
			return
		if restore:
			if not game.save_manager.load_game(SLOT):
				_finish(false, "load host slot")
				return
			game._start_loaded_game(true)
			await get_tree().create_timer(12.0).timeout
			_finish(true, "restarted host")
			return
		game._on_start_new_game(SLOT)
		for i in range(180):
			var profile: Dictionary = game.save_manager.guest_profiles.get(GUEST_UUID, {})
			if int(profile.get("player_inventory", {}).get("belt", [{}])[0].get("count", 0)) == 13:
				var loaded := SaveManager.new()
				var ok := loaded.load_game(SLOT) and loaded.guest_profiles.has(GUEST_UUID) \
						and not loaded.data.has("guest_profiles") and not loaded.player_profile.has("guest_profiles")
				loaded.free()
				_finish(ok, "guest profile persisted in host slot")
				return
			await get_tree().create_timer(0.1).timeout
		_finish(false, "profile checkpoint timeout")
		return

	Net.local_uuid = GUEST_UUID
	if Net.join_session("127.0.0.1", PORT) != OK:
		_finish(false, "join session")
		return
	for i in range(180):
		if game._session_active and game.base_world != null and not game._is_transitioning:
			break
		await get_tree().create_timer(0.05).timeout
	if game.base_world == null:
		_finish(false, "load guest world")
		return
	var inventory: InventoryComponent = game.player.inventory
	if restore:
		var slot: Dictionary = inventory.get_slot("belt", 0)
		var item := slot.get("item") as ItemData
		_finish(item != null and item.id == "flare" and slot.get("count") == 13, "guest inventory restored from host")
		return
	inventory.set_slot_direct("belt", 0, {"item": GameDB.make_item_data("flare"), "count": 13, "meta": {}})
	game._submit_guest_profile()
	await get_tree().create_timer(4.0).timeout
	_finish(true, "submitted guest profile")


func _finish(ok: bool, message: String) -> void:
	print("T71 ", "PASS " if ok else "FAIL ", message)
	get_tree().quit(0 if ok else 1)
