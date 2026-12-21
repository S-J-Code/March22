extends Node

const PORT := 24913
var game: Node
var player: PlayerController
var remote: Node3D
var saw_help := false
var saw_cancel := false


func _ready() -> void:
	_run.call_deferred()


func _process(_delta: float) -> void:
	if not is_instance_valid(remote) or remote.model_rig == null:
		return
	if remote.model_rig._action_anim == PlayerModelRig.ActionAnim.PATCH_TEAMMATE:
		saw_help = true
	elif saw_help and player.survival.breaches > 0:
		saw_cancel = true


func _press_e() -> void:
	var event := InputEventKey.new()
	event.physical_keycode = KEY_E
	event.pressed = true
	player._unhandled_input(event)


func _fail(reason: String) -> void:
	push_error("PATCH HELP FAIL " + reason)
	get_tree().quit(1)


func _run() -> void:
	game = preload("res://scenes/main.tscn").instantiate()
	add_child(game)
	player = game.player
	var host := "--host" in OS.get_cmdline_user_args()
	if host:
		if Net.host_session(PORT) != OK:
			_fail("host")
			return
		game._on_start_new_game("network_patch_help")
		print("PATCH HOST READY")
	elif Net.join_session("127.0.0.1", PORT) != OK:
		_fail("join")
		return
	for i in range(600):
		if Net.handshake_complete and game.base_world != null and not game._is_transitioning:
			remote = get_tree().get_first_node_in_group("network_teammates")
			if remote != null:
				break
		await get_tree().process_frame
	if remote == null:
		_fail("no remote")
		return
	var inv := player.inventory
	inv.set_slot_direct("belt", 0, {"item": GameDB.make_item_data("patch_kit"), "count": 2, "meta": {}})
	inv.set_hotbar_link_ref(0, "belt", 0)
	inv.select_slot(0)
	player.is_inventory_open = false
	var origin := Vector3(0, 0.8, -4.65)
	player.global_position = origin if host else origin + Vector3.RIGHT
	player.survival.breaches = 1 if host else 0
	await get_tree().create_timer(1.0).timeout
	var hint: Label3D = remote.get_node("Visuals/PatchHelpHint")
	if host:
		if hint.visible:
			_fail("hint for intact guest")
			return
		for i in range(900):
			if player.survival.breaches == 0:
				break
			await get_tree().process_frame
		if not saw_help or not saw_cancel or player.survival.patch_seconds_left.size() != 1:
			_fail("remote animation, cancellation or target patch")
			return
		await get_tree().create_timer(0.8).timeout
		if not hint.visible:
			_fail("host missing hint")
			return
		_press_e()
		if not player.is_patching_teammate():
			_fail("host start")
			return
		await get_tree().create_timer(1.4).timeout
		if player.is_patching_teammate() or inv.get_slot("belt", 0).count != 2:
			_fail("target left range")
			return
		await get_tree().create_timer(0.5).timeout
		_press_e()
		await get_tree().create_timer(Net.patch_help.duration() + 0.6).timeout
		if inv.get_slot("belt", 0).count != 1 or Net.patch_help._pending != 0:
			_fail("host cost")
			return
		print("PATCH HOST PASS")
		await get_tree().create_timer(0.5).timeout
	else:
		if not hint.visible or hint.text != GameDB.t("PATCH_HELP_HINT"):
			_fail("client missing hint")
			return
		_press_e()
		if hint.visible or not player.is_patching_teammate():
			_fail("client start")
			return
		inv.select_slot(1)
		await get_tree().create_timer(0.2).timeout
		if hint.visible or player.is_patching_teammate() or inv.get_slot("belt", 0).count != 2:
			_fail("slot change")
			return
		inv.select_slot(0)
		_press_e()
		await get_tree().create_timer(0.9).timeout
		player.global_position = origin + Vector3.RIGHT * 2.5
		await get_tree().create_timer(0.5).timeout
		if hint.visible or player.is_patching_teammate() or player.get_network_patch_progress() >= 0 or inv.get_slot("belt", 0).count != 2 or not remote.has_open_breach:
			_fail("distance cancellation")
			return
		_press_e()
		if player.is_patching_teammate():
			_fail("started outside range")
			return
		player.global_position = origin + Vector3.RIGHT
		await get_tree().create_timer(0.5).timeout
		_press_e()
		await get_tree().create_timer(Net.patch_help.duration() + 0.4).timeout
		if hint.visible or inv.get_slot("belt", 0).count != 1 or remote.has_open_breach or Net.patch_help._pending != 0:
			_fail("client payment or host patch")
			return
		_press_e()
		if player.is_patching_teammate():
			_fail("intact target")
			return
		player.survival.breaches = 1
		for frame in range(180):
			if saw_help:
				break
			await get_tree().process_frame
		player.global_position = origin + Vector3.RIGHT * 2.5
		await get_tree().create_timer(0.7).timeout
		if not saw_cancel or player.survival.breaches != 1:
			_fail("target cancellation")
			return
		player.global_position = origin + Vector3.RIGHT
		await get_tree().create_timer(Net.patch_help.duration() + 1.6).timeout
		if not saw_help or player.survival.breaches != 0 or player.survival.patch_seconds_left.size() != 1:
			_fail("client suit")
			return
		print("PATCH CLIENT PASS")
	get_tree().quit()
