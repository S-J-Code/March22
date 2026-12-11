extends Node3D
# Координатор сессий: держит UI, SaveManager и ровно одну активную локацию.
# База и шахта — раздельные сцены; при переходе старая выгружается целиком.

const BASE_SCENE: PackedScene = preload("res://scenes/base.tscn")
const MINE_SCENE: PackedScene = preload("res://scenes/mine_level.tscn")

var players: Dictionary = {}
var network_player_spawner: Node = null
var _network_pose_timer: float = 0.0
var _applying_network_transition: bool = false
var _network_transition_token: int = 0
var _raid_ready_dialog: ConfirmationDialog = null
var _raid_pending_token: int = 0
var _applying_network_chest_snapshot: bool = false
var _base_chest_revision: int = 0
var _network_brush_rate_ms: Dictionary = {}
var _network_brush_applied_ops: Dictionary = {}
var _network_brush_applied_order: Array[int] = []
var _network_pickaxe_ore_accum: Dictionary = {}
var _network_pickup_offers: Dictionary = {}
var _network_pickup_client_results: Dictionary = {}
var _network_corpse_revisions: Dictionary = {}
var _network_corpse_revision_tracking: Dictionary = {}
var _network_corpse_client_snapshots: Dictionary = {}
var _network_corpse_pending_offers: Dictionary = {}
var _network_corpse_slot_reservations: Dictionary = {}
var _network_corpse_client_grants: Dictionary = {}
var _network_corpse_client_grant_order: Array[int] = []
var _network_corpse_client_pending_items: Dictionary = {}
var _network_corpse_client_processed_results: Dictionary = {}
var _network_corpse_client_processed_order: Array[int] = []
const MAX_CORPSE_CLIENT_GRANT_CACHE: int = 256
var _network_pickup_client_result_order: Array[int] = []
const MAX_PICKUP_CLIENT_RESULT_CACHE: int = 256
var _network_pickup_prop_reservations: Dictionary = {}
var _network_combat_rate_ms: Dictionary = {}
var ui_layer: CanvasLayer
var world_hover_ui: WorldHoverUI
var character_window: CharacterWindowUI
var hotbar: HotbarUI
var notification_feed: NotificationFeedUI
var top_buff_bar: TopBuffBarUI
var icon_baker: ItemIconBaker
var progression: ProgressionManager

var _live_doppelgangers: Array[PlayerZombie] = []
var _previous_level: int = 0
var _session_active: bool = false

var loot_window: LootWindowUI
var humanoid_loot_window: HumanoidLootWindowUI
var network_corpse_loot_window: NetworkCorpseLootWindowUI
var inspect_window: ItemInspectWindowUI = null
var inspect_windows: Array[ItemInspectWindowUI] = []
const MAX_INSPECT_WINDOWS: int = 4
var chest_window: BaseChestWindowUI
var sorter_window: OreSorterWindowUI
var workbench_window: WorkbenchWindowUI
var o2_window: O2GeneratorWindowUI
var ration_window: RationFabricatorWindowUI
var build_panel: BuildPanelUI
var build_controller: BaseBuildController = null
var build_toggle_btn: Button
var tooltip_ui: ItemTooltipUI
var context_menu_ui: ItemContextMenuUI
var codex_window: CodexWindowUI
var pause_menu: PauseMenuUI
var pause_input: PauseInputRouter
var window_stack: WindowStackManager

var save_manager: SaveManager
var sound_manager: SoundManager
var atmosphere: AtmosphereController
var save_menu: SaveMenuUI
var elevator_panel: ElevatorPanelUI
var loading_screen: LoadingScreenUI

var death_screen: DeathScreenUI
var _is_player_dead: bool = false
var _death_report_pending: bool = false
var _pending_death_pos: Vector3 = Vector3.ZERO
var _pending_wake_fx: bool = false

# ── Активная локация ──
enum Location { BASE, SURFACE, MINE }

var current_scene_root: Node3D = null
var base_world: BaseWorld = null
var mine_level: MineLevel = null
var mine_return_pad: MineReturnPad = null
var world_manager: WorldManager = null
var surface_world: SurfaceWorld = null
var current_location: Location = Location.BASE
var _base_spawn_at_gate: bool = false

var current_level: int = 0  # 0 = база, 1..N = уровни шахты
var selected_mine_level: int = 1
var _is_transitioning: bool = false

@onready var player: PlayerController = get_node_or_null("Player") as PlayerController


func _ready() -> void:
	if player == null:
		return

	player.add_to_group("player")
	Net.local_player = player
	players[1] = player

	# Сетевые аватары изолированы от локального PlayerController.
	network_player_spawner = load("res://scripts/networking/player_spawner.gd").new()
	network_player_spawner.name = "NetworkPlayerSpawner"
	add_child(network_player_spawner)
	Net.handshake_succeeded.connect(_on_network_handshake_succeeded)
	Net.peer_left.connect(_on_network_peer_left)
	Net.session_ended.connect(_on_network_session_ended)
	Net.session_started.connect(_on_network_session_started)
	Net.connection_status_changed.connect(_on_network_status_changed)
	Net.peer_joined.connect(_on_network_peer_joined)
	Net.shared_expedition_started.connect(_on_shared_expedition_started)
	Net.shared_expedition_loaded.connect(_on_shared_expedition_loaded)
	Net.raid.connect("proposal_received", Callable(self, "_on_network_raid_proposal_received"))
	Net.raid.connect("begin_loading_received", Callable(self, "_on_network_raid_begin_loading"))
	Net.raid.connect("commit_received", Callable(self, "_on_network_raid_commit_received"))
	Net.raid.connect("transition_aborted", Callable(self, "_on_network_raid_transition_aborted"))
	_raid_ready_dialog = ConfirmationDialog.new()
	_raid_ready_dialog.title = "Переход команды"
	_raid_ready_dialog.ok_button_text = "Готов"
	_raid_ready_dialog.cancel_button_text = "Не готов"
	_raid_ready_dialog.confirmed.connect(_on_raid_ready_confirmed)
	_raid_ready_dialog.canceled.connect(_on_raid_ready_declined)
	add_child(_raid_ready_dialog)
	Net.player_pose_received.connect(_on_network_player_pose_received)
	Net.brush_request_received.connect(_on_network_brush_request_received)
	Net.brush_commit_received.connect(_on_network_brush_commit_received)
	Net.brush_rejected.connect(_on_network_brush_rejected)
	Net.session_started.connect(_on_network_brush_session_started)
	Net.session_ended.connect(_on_network_brush_session_ended)
	Net.player_death_report_received.connect(_on_network_player_death_report_received)
	Net.player_death_confirmed.connect(_on_network_player_death_confirmed)
	Net.player_death_owner_committed.connect(_on_network_player_death_owner_committed)
	Net.player_death_report_rejected.connect(_on_network_player_death_report_rejected)
	Net.enemy_spawn_received.connect(_on_network_enemy_spawn_received)
	Net.enemy_despawn_received.connect(_on_network_enemy_despawn_received)
	Net.enemy_snapshot_requested.connect(_on_network_enemy_snapshot_requested)
	Net.enemy_snapshot_received.connect(_on_network_enemy_snapshot_received)
	Net.enemy_states_received.connect(_on_network_enemy_states_received)
	Net.enemy_damaged_received.connect(_on_network_enemy_damaged_received)
	Net.enemy_died_received.connect(_on_network_enemy_died_received)
	Net.enemy_kill_xp_received.connect(_on_network_enemy_kill_xp_received)
	Net.enemy_combat_request_received.connect(_on_network_enemy_combat_request_received)
	Net.enemy_combat_result_received.connect(_on_network_enemy_combat_result_received)
	Net.noise_requested.connect(_on_network_noise_requested)
	Net.player_hit_received.connect(_on_network_player_hit_received)
	Net.base_chest_snapshot_received.connect(_on_network_base_chest_snapshot_received)
	Net.base_chest_transaction_result_received.connect(_on_network_base_chest_transaction_result_received)
	Net.base_chest_change_requested.connect(_on_network_base_chest_change_requested)
	Net.base_chest_transaction_requested.connect(_on_network_base_chest_transaction_requested)
	Net.elevator_action_requested.connect(_on_network_elevator_action_requested)
	Net.elevator_state_received.connect(_on_network_elevator_state_received)
	Net.prop_spawn_received.connect(_on_network_prop_spawn_received)
	Net.prop_state_received.connect(_on_network_prop_state_received)
	Net.prop_settled_received.connect(_on_network_prop_settled_received)
	Net.prop_remove_received.connect(_on_network_prop_remove_received)
Net.prop_snapshot_requested.connect(_on_network_prop_snapshot_requested)
Net.prop_snapshot_received.connect(_on_network_prop_snapshot_received)
	Net.dynamite_explosion_received.connect(_on_network_dynamite_explosion_received)
	Net.drop_requested.connect(_on_network_drop_requested)
	Net.flare_drop_requested.connect(_on_network_flare_drop_requested)
	Net.pickup_requested.connect(_on_network_pickup_requested)
	Net.pickup_result_received.connect(_on_network_pickup_result_received)
	Net.pickup_commit_received.connect(_on_network_pickup_commit_received)
	Net.corpse_snapshot_requested.connect(_on_network_corpse_snapshot_requested)
	Net.corpse_transaction_requested.connect(_on_network_corpse_transaction_requested)
	Net.corpse_snapshot_received.connect(_on_network_corpse_snapshot_received)
	Net.corpse_transaction_result_received.connect(_on_network_corpse_transaction_result_received)
	Net.corpse_item_offer_received.connect(_on_network_corpse_item_offer_received)
	Net.corpse_item_commit_received.connect(_on_network_corpse_item_commit_received)

	save_manager = SaveManager.new()
	save_manager.name = "SaveManager"
	add_child(save_manager)

	sound_manager = SoundManager.new()
	sound_manager.name = "SoundManager"
	add_child(sound_manager)

	atmosphere = AtmosphereController.new()
	atmosphere.name = "AtmosphereController"
	add_child(atmosphere)
	atmosphere.setup(get_node_or_null("WorldEnvironment") as WorldEnvironment, player)
	atmosphere.add_to_group("atmosphere_controller")

	progression = ProgressionManager.new()
	progression.name = "ProgressionManager"
	add_child(progression)

	var inv: InventoryComponent = null
	if not player.has_node("InventoryComponent"):
		inv = load("res://scripts/inventory/inventory_component.gd").new()
		inv.name = "InventoryComponent"
		player.add_child(inv)
		player.inventory = inv
		inv.owner = player
	else:
		inv = player.get_node("InventoryComponent") as InventoryComponent
		player.inventory = inv

	hotbar = load("res://scripts/ui/hotbar_ui.gd").new() as HotbarUI
	hotbar.name = "HotbarUI"
	add_child(hotbar)
	hotbar.bind_inventory(inv)
	inv.item_broken.connect(func(item_name: String):
		if player:
			player.status_message.emit("ОПАСНОСТЬ: %s сломан и уничтожен!" % item_name, 3.0)
	)
	player.status_message.connect(_on_player_status_message)
	player.action_progress.connect(hotbar.show_cast_progress)

	if player.survival:
		player.survival.bind_inventory(inv)
		hotbar.bind_survival(player.survival)
		player.survival.bind_progression(progression)
	if player.stats:
		hotbar.bind_stats(player.stats)
	player.progression = progression

	ui_layer = CanvasLayer.new()
	ui_layer.layer = 10
	ui_layer.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(ui_layer)

	world_hover_ui = WorldHoverUI.new()
	ui_layer.add_child(world_hover_ui)
	world_hover_ui.item_dropped_to_world.connect(player.drop_from_drag_data)

	notification_feed = NotificationFeedUI.new()
	notification_feed.name = "NotificationFeedUI"
	ui_layer.add_child(notification_feed)
	hotbar.status_feed = notification_feed

	top_buff_bar = TopBuffBarUI.new()
	top_buff_bar.name = "TopBuffBarUI"
	ui_layer.add_child(top_buff_bar)
	top_buff_bar.bind_sources(player.survival, inv, player.stats)

	character_window = CharacterWindowUI.new()
	character_window.name = "CharacterWindowUI"
	ui_layer.add_child(character_window)
	character_window.bind_inventory(inv)
	if player.survival:
		character_window.bind_survival(player.survival)
	if player.stats:
		character_window.bind_stats(player.stats)

	loot_window = LootWindowUI.new()
	loot_window.name = "LootWindowUI"
	ui_layer.add_child(loot_window)
	loot_window.bind_player_inventory(inv)

	humanoid_loot_window = HumanoidLootWindowUI.new()
	humanoid_loot_window.name = "HumanoidLootWindowUI"
	ui_layer.add_child(humanoid_loot_window)
	humanoid_loot_window.bind_player_inventory(inv)
	network_corpse_loot_window = NetworkCorpseLootWindowUI.new()
	network_corpse_loot_window.name = "NetworkCorpseLootWindowUI"
	ui_layer.add_child(network_corpse_loot_window)

	chest_window = BaseChestWindowUI.new()
	chest_window.name = "BaseChestWindowUI"
	ui_layer.add_child(chest_window)
	chest_window.bind_player_inventory(inv)

	sorter_window = OreSorterWindowUI.new()
	sorter_window.name = "OreSorterWindowUI"
	ui_layer.add_child(sorter_window)
	sorter_window.bind_player_inventory(inv)

	workbench_window = WorkbenchWindowUI.new()
	workbench_window.name = "WorkbenchWindowUI"
	ui_layer.add_child(workbench_window)

	o2_window = O2GeneratorWindowUI.new()
	o2_window.name = "O2GeneratorWindowUI"
	ui_layer.add_child(o2_window)
	o2_window.bind_context(player, inv, null)

	ration_window = RationFabricatorWindowUI.new()
	ration_window.name = "RationFabricatorWindowUI"
	ui_layer.add_child(ration_window)
	ration_window.bind_context(inv, null)

	build_panel = BuildPanelUI.new()
	ui_layer.add_child(build_panel)

	build_toggle_btn = Button.new()
	build_toggle_btn.name = "BuildToggleButton"
	build_toggle_btn.text = "Стройка [B]"
	build_toggle_btn.focus_mode = Control.FOCUS_NONE
	build_toggle_btn.visible = false
	build_toggle_btn.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	build_toggle_btn.offset_left = 18.0
	build_toggle_btn.offset_top = -201.0
	build_toggle_btn.offset_right = 140.0
	build_toggle_btn.offset_bottom = -165.0
	build_toggle_btn.pressed.connect(toggle_build_mode)
	ui_layer.add_child(build_toggle_btn)

	elevator_panel = ElevatorPanelUI.new()
	elevator_panel.name = "ElevatorPanelUI"
	elevator_panel.position = Vector2(24, 150)
	elevator_panel.step_requested.connect(_on_elevator_step_requested)
	elevator_panel.descend_requested.connect(_on_elevator_descend_requested)
	elevator_panel.return_base_requested.connect(_on_return_to_base_requested)
	elevator_panel.unlock_requested.connect(_on_elevator_unlock_requested)
	ui_layer.add_child(elevator_panel)

	tooltip_ui = ItemTooltipUI.new()
	ui_layer.add_child(tooltip_ui)

	context_menu_ui = ItemContextMenuUI.new()
	ui_layer.add_child(context_menu_ui)

	loading_screen = LoadingScreenUI.new()
	loading_screen.name = "LoadingScreenUI"
	ui_layer.add_child(loading_screen)

	death_screen = DeathScreenUI.new()
	death_screen.name = "DeathScreenUI"
	death_screen.respawn_requested.connect(_on_death_respawn_requested)
	death_screen.main_menu_requested.connect(_on_death_main_menu_requested)
	ui_layer.add_child(death_screen)
	if player.survival:
		player.survival.suffocation_changed.connect(death_screen.update_suffocation)

	save_menu = SaveMenuUI.new()
	save_menu.name = "SaveMenuUI"
	save_menu.save_manager = save_manager
	save_menu.start_new_game_requested.connect(_on_start_new_game)
	save_menu.load_game_requested.connect(_on_load_game)
	save_menu.settings_requested.connect(_on_main_menu_settings_requested)
	save_menu.multiplayer_requested.connect(_on_main_menu_multiplayer_requested)
	save_menu.network_host_requested.connect(_on_network_host_requested)
	save_menu.network_join_requested.connect(_on_network_join_requested)
	save_menu.network_start_requested.connect(_on_network_start_requested)
	save_menu.network_load_requested.connect(_on_network_load_requested)
	ui_layer.add_child(save_menu)

	codex_window = CodexWindowUI.new()
	codex_window.name = "CodexWindowUI"
	ui_layer.add_child(codex_window)

	pause_menu = PauseMenuUI.new()
	pause_menu.name = "PauseMenuUI"
	pause_menu.resume_requested.connect(_close_pause_menu)
	pause_menu.codex_requested.connect(func():
		if codex_window:
			codex_window.open_codex()
	)
	pause_menu.save_and_menu_requested.connect(_on_save_and_menu_requested)
	ui_layer.add_child(pause_menu)

	pause_input = PauseInputRouter.new()
	pause_input.name = "PauseInputRouter"
	pause_input.escape_pressed.connect(_on_escape_pressed)
	ui_layer.add_child(pause_input)

	window_stack = WindowStackManager.new()
	var windows: Array = [
		character_window, loot_window, humanoid_loot_window,
		chest_window, sorter_window, workbench_window, o2_window, ration_window
	]
	for win in windows:
		win.window_opened.connect(window_stack.register_opened.bind(win))
		win.window_closed.connect(window_stack.register_closed.bind(win))
		win.slot_hovered.connect(tooltip_ui.show_for_slot)
		win.slot_unhovered.connect(tooltip_ui.hide_tooltip)
		win.slot_context_requested.connect(context_menu_ui.open_for_slot)

	context_menu_ui.action_selected.connect(_on_context_menu_action)

	player.inventory_toggled.connect(func(is_open: bool):
		if is_open:
			character_window.open_window()
		else:
			character_window.close_window()
	)
	character_window.window_closed.connect(func(): player.is_inventory_open = false)
	player.corpse_loot_requested.connect(_on_corpse_loot_requested)
	player.world_hover_changed.connect(_on_world_hover_changed)
	player.player_died_in_mine.connect(_on_player_died_in_mine)

	icon_baker = ItemIconBaker.new()
	icon_baker.name = "ItemIconBaker"
	icon_baker.icons_baked.connect(_on_icons_baked)
	add_child(icon_baker)

	_set_gameplay_active(false)
	save_menu.refresh_slot_info()
	save_menu.visible = true
	save_menu.show_main()


func _on_player_status_message(text: String, duration: float = 2.0) -> void:
	if notification_feed == null or not is_instance_valid(notification_feed):
		return
	notification_feed.push_message(text, maxf(duration, 1.2), _status_message_color(text))


func _status_message_color(text: String) -> Color:
	var low: String = text.to_lower()
	for word in ["разгермет", "пробо", "опасн", "закрыт", "тревог", "недостаточ", "разряжен", "нет места", "полн"]:
		if low.contains(word):
			return Color(1.0, 0.36, 0.30)
	for word in ["пробит", "открыт", "опыт", "xp", "уровень", "заправлен", "создано"]:
		if low.contains(word):
			return Color(1.0, 0.84, 0.30)
	return Color(0.90, 0.93, 0.98)


func _on_icons_baked() -> void:
	for w in [hotbar, character_window, loot_window, humanoid_loot_window, chest_window, sorter_window, workbench_window, o2_window, ration_window]:
		if w == null or not is_instance_valid(w):
			continue
		if w.has_method("_refresh_all"):
			w.call("_refresh_all")
		elif w.has_method("_refresh"):
			w.call("_refresh")
	for w in inspect_windows:
		if is_instance_valid(w) and w.has_method("_refresh_all"):
			w.call("_refresh_all")


func _track_network_corpse_revision(corpse: Node, corpse_key: String) -> void:
	if corpse == null or not is_instance_valid(corpse) or corpse_key.is_empty() or not corpse.has_signal("loot_changed"):
		return
	if bool(_network_corpse_revision_tracking.get(corpse_key, false)):
		return
	var changed_callable: Callable = _on_network_corpse_loot_changed.bind(corpse_key)
	if not corpse.loot_changed.is_connected(changed_callable):
		corpse.loot_changed.connect(changed_callable)
	_network_corpse_revision_tracking[corpse_key] = true

func _on_network_corpse_loot_changed(corpse_key: String) -> void:
	if Net.mode != Net.MODE_HOST or corpse_key.is_empty():
		return
	_network_corpse_revisions[corpse_key] = int(_network_corpse_revisions.get(corpse_key, 0)) + 1
	var corpse: Node = _find_network_corpse(corpse_key)
	if corpse != null and is_instance_valid(corpse):
		Net.broadcast_corpse_snapshot(corpse_key, _serialize_corpse_loot(corpse), int(_network_corpse_revisions[corpse_key]))

func _find_network_corpse(corpse_key: String) -> Node:
	if corpse_key.is_empty():
		return null
	for node in get_tree().get_nodes_in_group("lootable_corpses"):
		if node != null and is_instance_valid(node) and str(node.get("spawn_key")) == corpse_key:
			return node
	return null

func _serialize_corpse_loot(corpse: Node) -> Array:
	var snapshot: Array = []
	if corpse == null or not is_instance_valid(corpse) or not corpse.has_method("get_loot_slot_count") or not corpse.has_method("get_loot_slot"):
		return snapshot
	var count: int = mini(int(corpse.call("get_loot_slot_count")), 128)
	for i in range(count):
		var slot: Dictionary = corpse.call("get_loot_slot", i)
		var item: ItemData = slot.get("item") as ItemData
		snapshot.append({"item_id": item.id if item != null else "",
			"count": int(slot.get("count", 0)), "meta": (slot.get("meta", {}) as Dictionary).duplicate(true)})
	return snapshot

func _on_network_corpse_snapshot_requested(peer_id: int, corpse_key: String, request_id: int) -> void:
	if Net.mode != Net.MODE_HOST or request_id <= 0:
		return
	var corpse: Node = _find_network_corpse(corpse_key)
	if corpse == null or not is_instance_valid(corpse):
		Net.send_corpse_snapshot(peer_id, corpse_key, [], -1)
		return
	# A snapshot is private corpse inventory data; require the requesting peer
	# to be physically near the corpse, just like a mutating transaction.
	var avatar: Node3D = player if peer_id == 1 else null
	if peer_id != 1 and network_player_spawner != null:
		var avatars: Dictionary = network_player_spawner.get("avatars_by_peer")
		avatar = avatars.get(peer_id) as Node3D
	if avatar == null or not is_instance_valid(avatar) or _get_network_actor_position(peer_id).distance_to(corpse.global_position) > 3.2:
		Net.send_corpse_snapshot(peer_id, corpse_key, [], -1)
		return
	_track_network_corpse_revision(corpse, corpse_key)
	var revision: int = int(_network_corpse_revisions.get(corpse_key, 0))
	Net.send_corpse_snapshot(peer_id, corpse_key, _serialize_corpse_loot(corpse), revision)

func _on_network_corpse_transaction_requested(peer_id: int, corpse_key: String, operation: Dictionary, expected_revision: int, request_id: int) -> void:
	if Net.mode != Net.MODE_HOST:
		return
	var corpse: Node = _find_network_corpse(corpse_key)
	var revision: int = int(_network_corpse_revisions.get(corpse_key, 0))
	if corpse == null or not is_instance_valid(corpse) or not corpse.has_method("get_loot_slot_count") or not corpse.has_method("get_loot_slot") or not corpse.has_method("set_loot_slot"):
		Net.send_corpse_transaction_result(peer_id, corpse_key, request_id, false, [], -1, "Corpse not found.")
		return
	if expected_revision != revision:
		Net.send_corpse_transaction_result(peer_id, corpse_key, request_id, false, _serialize_corpse_loot(corpse), revision, "Stale corpse revision.")
		return
	var avatar: Node3D = player if peer_id == 1 else null
	if peer_id != 1 and network_player_spawner != null:
		var avatars: Dictionary = network_player_spawner.get("avatars_by_peer")
		avatar = avatars.get(peer_id) as Node3D
	if avatar == null or not is_instance_valid(avatar) or _get_network_actor_position(peer_id).distance_to(corpse.global_position) > 3.2:
		Net.send_corpse_transaction_result(peer_id, corpse_key, request_id, false, _serialize_corpse_loot(corpse), revision, "Too far from corpse.")
		return
	if str(operation.get("type", "")) != "take_slot":
		Net.send_corpse_transaction_result(peer_id, corpse_key, request_id, false, _serialize_corpse_loot(corpse), revision, "Unsupported corpse operation.")
		return
	var slot_idx: int = int(operation.get("slot", -1))
	var requested_count: int = int(operation.get("count", 0))
	if slot_idx < 0 or slot_idx >= int(corpse.call("get_loot_slot_count")) or requested_count <= 0 or requested_count > 9999:
		Net.send_corpse_transaction_result(peer_id, corpse_key, request_id, false, _serialize_corpse_loot(corpse), revision, "Invalid slot/count.")
		return
	var slot: Dictionary = corpse.call("get_loot_slot", slot_idx).duplicate(true)
	var item: ItemData = slot.get("item") as ItemData
	var available: int = int(slot.get("count", 0))
	if item == null or available <= 0 or requested_count > available:
		Net.send_corpse_transaction_result(peer_id, corpse_key, request_id, false, _serialize_corpse_loot(corpse), revision, "Slot empty or count unavailable.")
		return
	# A PlayerZombie backpack contains separate loot slots. Do not transfer the
	# backpack itself until those slots are empty: its local loot UI packs them
	# into backpack metadata before removing the equipment slot.
	if corpse is PlayerZombie and slot_idx == PlayerZombie.SLOT_BACKPACK_EQUIP:
		for inner_idx in range(PlayerZombie.SLOT_BP_START, int(corpse.call("get_loot_slot_count"))):
			if corpse.call("get_loot_slot", inner_idx).get("item") != null:
				Net.send_corpse_transaction_result(peer_id, corpse_key, request_id, false, _serialize_corpse_loot(corpse), revision, "Сначала заберите содержимое рюкзака.")
				return
	var reservation_key: String = "%s:%d" % [corpse_key, slot_idx]
	if _network_corpse_slot_reservations.has(reservation_key):
		Net.send_corpse_transaction_result(peer_id, corpse_key, request_id, false, _serialize_corpse_loot(corpse), revision, "Slot is being transferred.")
		return
	var offer_key: String = "%d:%d" % [peer_id, request_id]
	_network_corpse_pending_offers[offer_key] = {
		"peer_id": peer_id, "request_id": request_id, "corpse_key": corpse_key,
		"slot": slot_idx, "item_id": item.id, "count": requested_count,
		"meta": (slot.get("meta", {}) as Dictionary).duplicate(true),
		"revision": revision
	}
	_network_corpse_slot_reservations[reservation_key] = offer_key
	# Prevent host-side loot UI from mutating a slot while a client owns its offer.
	if loot_window != null and loot_window.visible and loot_window.current_corpse == corpse:
		loot_window.close_window()
	if humanoid_loot_window != null and humanoid_loot_window.visible and humanoid_loot_window.current_corpse == corpse:
		humanoid_loot_window.close_window()
	Net.send_corpse_item_offer(peer_id, corpse_key, request_id, item.id, requested_count,
		(slot.get("meta", {}) as Dictionary), revision)

func _on_network_corpse_item_offer_received(corpse_key: String, request_id: int, item_id: String, count: int, meta: Dictionary, _revision: int) -> void:
	if not NetUtil.is_client() or request_id <= 0 or corpse_key.is_empty() or item_id.is_empty() or count <= 0:
		return
	if _network_corpse_client_grants.has(request_id):
		Net.commit_corpse_item(corpse_key, request_id, int(_network_corpse_client_grants[request_id]))
		return
	var accepted_count: int = 0
	var db: Node = get_tree().root.get_node_or_null("GameDB")
	var item: ItemData = db.call("make_item_data", item_id) as ItemData if db != null and db.has_method("make_item_data") else null
	if player != null and player.inventory != null and item != null:
		accepted_count = player.inventory.get_add_capacity(item, clampi(count, 1, 9999), meta)
	# Keep the grant payload locally, but do not mutate inventory until the
	# host confirms that it has consumed the corpse slot.
	_network_corpse_client_pending_items[request_id] = {
		"item": item, "count": accepted_count, "meta": meta.duplicate(true),
		"corpse_key": corpse_key
	}
	_network_corpse_client_grants[request_id] = accepted_count
	_network_corpse_client_grant_order.append(request_id)
	while _network_corpse_client_grant_order.size() > MAX_CORPSE_CLIENT_GRANT_CACHE:
		var expired_id: int = _network_corpse_client_grant_order.pop_front()
		_network_corpse_client_grants.erase(expired_id)
		_network_corpse_client_pending_items.erase(expired_id)
	Net.commit_corpse_item(corpse_key, request_id, accepted_count)

func _on_network_corpse_item_commit_received(peer_id: int, corpse_key: String, request_id: int, accepted_count: int) -> void:
	if Net.mode != Net.MODE_HOST or peer_id <= 0 or request_id <= 0:
		return
	var offer_key: String = "%d:%d" % [peer_id, request_id]
	if not _network_corpse_pending_offers.has(offer_key):
		# A repeated commit must replay the original result, never consume the
		# corpse slot a second time. Unknown commits receive no mutation.
		Net.replay_corpse_transaction_result(peer_id, request_id)
		return
	var offer: Dictionary = _network_corpse_pending_offers[offer_key]
	var offered_corpse_key: String = str(offer.get("corpse_key", ""))
	var offered_count: int = int(offer.get("count", 0))
	# Ignore malformed commits without releasing the valid offer/reservation.
	if corpse_key != offered_corpse_key or accepted_count < 0 or accepted_count > offered_count:
		return
	var corpse: Node = _find_network_corpse(offered_corpse_key)
	if corpse == null or not is_instance_valid(corp):
		return
	var revision: int = int(_network_corpse_revisions.get(offered_corpse_key, 0))
	var slot_idx: int = int(offer.get("slot", -1))
	if slot_idx < 0 or slot_idx >= int(corp.call("get_loot_slot_count")):
		Net.send_corpse_transaction_result(peer_id, offered_corpse_key, request_id, false, _serialize_corpse_loot(corpse), revision, "Corpse changed during transfer.")
		return
	var slot: Dictionary = corpse.call("get_loot_slot", slot_idx).duplicate(true)
	var item: ItemData = slot.get("item") as ItemData
	if item == null or item.id != str(offer.get("item_id", "")) or int(slot.get("count", 0)) < offered_count or (slot.get("meta", {}) as Dictionary) != (offer.get("meta", {}) as Dictionary):
		Net.send_corpse_transaction_result(peer_id, offered_corpse_key, request_id, false, _serialize_corpse_loot(corpse), revision, "Corpse slot changed during transfer.")
		return
	# All commit identity and slot checks passed; release the reservation once.
	var reservation_key: String = "%s:%d" % [offered_corpse_key, slot_idx]
	_network_corpse_pending_offers.erase(offer_key)
	_network_corpse_slot_reservations.erase(reservation_key)
	if accepted_count > 0:
		var remaining: int = int(slot.get("count", 0)) - accepted_count
		if remaining <= 0:
			corpse.call("set_loot_slot", slot_idx, {"item": null, "count": 0, "meta": {}})
		else:
			slot["count"] = remaining
			corpse.call("set_loot_slot", slot_idx, slot)
		revision = int(_network_corpse_revisions.get(offered_corpse_key, revision + 1))
	var reason: String = "ok" if accepted_count > 0 else "Инвентарь заполнен — предмет остался у трупа."
	Net.send_corpse_transaction_result(peer_id, offered_corpse_key, request_id, accepted_count > 0,
		_serialize_corpse_loot(corpse), revision, reason)


func _on_network_corpse_snapshot_received(corpse_key: String, snapshot: Array, revision: int) -> void:
	if Net.mode != Net.MODE_CLIENT or corpse_key.is_empty() or revision < 0:
		return
	var safe_snapshot: Array = []
	for raw_slot in snapshot:
		if typeof(raw_slot) != TYPE_DICTIONARY:
			return
		var slot: Dictionary = raw_slot
		var item_id: String = str(slot.get("item_id", ""))
		var count: int = int(slot.get("count", 0))
		var meta: Variant = slot.get("meta", {})
		if item_id.length() > 128 or count < 0 or count > 9999 or typeof(meta) != TYPE_DICTIONARY or (meta as Dictionary).size() > 32:
			return
		safe_snapshot.append({"item_id": item_id, "count": count, "meta": (meta as Dictionary).duplicate(true)})
	_network_corpse_client_snapshots[corpse_key] = {"revision": revision, "slots": safe_snapshot}
	if network_corpse_loot_window != null:
		network_corpse_loot_window.apply_snapshot(corpse_key, safe_snapshot, revision)
	if player != null:
		player.status_message.emit("Получен снимок лута трупа от хоста.", 2.5)

func _on_network_corpse_transaction_result_received(corpse_key: String, request_id: int, accepted: bool, snapshot: Array, revision: int, reason: String) -> void:
	if Net.mode != Net.MODE_CLIENT or corpse_key.is_empty():
		return
	# A reliable result may be replayed after a retry; grant the inventory once.
	if not _network_corpse_client_processed_results.has(request_id):
		var pending: Dictionary = _network_corpse_client_pending_items.get(request_id, {}) as Dictionary
		if accepted and str(pending.get("corpse_key", "")) == corpse_key:
			var item: ItemData = pending.get("item") as ItemData
			var grant_count: int = int(pending.get("count", 0))
			var meta: Dictionary = pending.get("meta", {}) as Dictionary
			if item != null and grant_count > 0 and player != null and player.inventory != null:
				var remainder: int = player.inventory.add_item(item, grant_count, meta)
				if remainder > 0:
					player.status_message.emit("Не удалось разместить подтверждённый лут целиком.", 3.0)
		_network_corpse_client_processed_results[request_id] = true
		_network_corpse_client_processed_order.append(request_id)
		_network_corpse_client_pending_items.erase(request_id)
		while _network_corpse_client_processed_order.size() > MAX_CORPSE_CLIENT_GRANT_CACHE:
			_network_corpse_client_processed_results.erase(_network_corpse_client_processed_order.pop_front())
	if revision >= 0:
		_on_network_corpse_snapshot_received(corpse_key, snapshot, revision)
	if network_corpse_loot_window != null:
		network_corpse_loot_window.apply_transaction_result(corpse_key, snapshot, revision, reason)
	if player != null and not reason.is_empty():
		player.status_message.emit("Лут: " + reason, 2.5)

func _on_corpse_loot_requested(corpse: Node) -> void:
	# Corpse inventory is still local until T-54 network container transactions
	# are implemented. Never open a mutable local loot UI on a multiplayer client.
	if NetUtil.is_client():
		if corpse == null or not is_instance_valid(corpse):
			return
		var corpse_key: String = str(corpse.get("spawn_key"))
		if corpse_key.is_empty():
			if player != null:
				player.status_message.emit("У трупа нет сетевого идентификатора.", 2.0)
			return
		if loot_window and loot_window.visible:
			loot_window.close_window()
		if humanoid_loot_window and humanoid_loot_window.visible:
			humanoid_loot_window.close_window()
		if network_corpse_loot_window != null:
			network_corpse_loot_window.open_for_corpse_key(corpse_key)
		var request_id: int = Net.request_corpse_snapshot(corpse_key)
		if request_id <= 0 and player != null:
			player.status_message.emit("Не удалось запросить лут трупа у хоста.", 2.0)
		return
	if corpse == null or not is_instance_valid(corpse):
		return
	var requested_corpse_key: String = str(corpse.get("spawn_key"))
	for pending_offer in _network_corpse_pending_offers.values():
		if str(pending_offer.get("corpse_key", "")) == requested_corpse_key:
			if player != null:
				player.status_message.emit("Труп сейчас обыскивает другой игрок.", 2.0)
			return
	_track_network_corpse_revision(corpse, requested_corpse_key)
	if corpse.has_method("is_humanoid_corpse") and bool(corpse.call("is_humanoid_corpse")):
		if loot_window and loot_window.visible:
			loot_window.close_window()
		if humanoid_loot_window:
			humanoid_loot_window.open_for_corpse(corpse)
	else:
		if humanoid_loot_window and humanoid_loot_window.visible:
			humanoid_loot_window.close_window()
		if loot_window:
			loot_window.open_for_corpse(corpse)


func _set_gameplay_active(active: bool) -> void:
	if player:
		player.set_physics_process(active)
		player.set_process_unhandled_input(active)


func _save_all_state() -> void:
	if save_manager == null or save_manager.data.is_empty():
		return
	if player and player.inventory:
		save_manager.capture_player_inventory(player.inventory)
	if player and player.stats:
		save_manager.capture_player_stats(player.stats)
	if player and player.survival:
		save_manager.capture_player_survival(player.survival)
	if progression:
		save_manager.capture_progression(progression)
	if base_world and is_instance_valid(base_world):
		save_manager.capture_base_stations(base_world)
		save_manager.capture_base_corpses(base_world)
	if current_location == Location.SURFACE and surface_world and is_instance_valid(surface_world):
		save_manager.capture_surface_corpses(surface_world)
	if current_level > 0 and world_manager and is_instance_valid(world_manager):
		save_manager.capture_level_flares(current_level, world_manager)
		save_manager.capture_level_entities(current_level, world_manager)
	save_manager.save_game()


func _on_terrain_modified(pos: Vector3, radius: float, strength: float, mat_id: int, op_seed: int) -> void:
	if current_level <= 0 or Net.mode == Net.MODE_CLIENT:
		return
	save_manager.record_dig_event(current_level, pos, radius, strength, mat_id, op_seed)


# ─── Escape: база знаний -> пауза -> снятие паузы ─────────────
func _on_escape_pressed() -> void:
	if _is_transitioning or player == null:
		return
	if save_menu != null and save_menu.visible:
		return
	if _is_player_dead or (death_screen != null and death_screen.is_death_shown()):
		return
	if loading_screen != null and loading_screen.visible:
		return
	if build_controller != null and is_instance_valid(build_controller) and build_controller.is_active:
		build_controller.set_build_mode(false)
		return
	if codex_window != null and codex_window.visible:
		codex_window.close_codex()
		return
	if window_stack != null and window_stack.pop_top_window():
		if tooltip_ui != null:
			tooltip_ui.hide_tooltip()
		return
	if pause_menu != null and pause_menu.visible:
		_close_pause_menu()
	else:
		_open_pause_menu()


func _open_pause_menu() -> void:
	get_tree().paused = true
	pause_menu.open_pause(current_location != Location.BASE, current_level, current_location == Location.SURFACE)


func _close_pause_menu() -> void:
	pause_menu.close_pause()
	get_tree().paused = false


func _reset_to_main_menu(save_current_session: bool) -> void:
	if save_current_session and _session_active:
		_save_all_state()
	_session_active = false
	get_tree().paused = false
	pause_menu.close_pause()
	if codex_window != null:
		codex_window.close_codex()
	if character_window != null and character_window.visible:
		character_window.close_window()
	_unload_current_location()
	if save_manager != null:
		save_manager.data.clear()
	current_level = 0
	current_location = Location.BASE
	_base_spawn_at_gate = false
	_previous_level = 0
	_live_doppelgangers.clear()
	_set_gameplay_active(false)
	save_menu.refresh_slot_info()
	save_menu.show_main()
	save_menu.visible = true



func _on_main_menu_settings_requested() -> void:
	# Окно настроек подключается отдельным шагом; сигнал не должен менять игровой поток.
	return


func _on_main_menu_multiplayer_requested() -> void:
	return

func _on_network_status_changed(status: String) -> void:
	if status.begins_with("handshake_rejected:"):
		var reason: String = status.get_slice(":", 1)
		var messages: Dictionary = {
			"raid_in_progress": "РЕЙД УЖЕ ИДЁТ · подключение запрещено",
			"session_full": "СЕССИЯ ЗАПОЛНЕНА · достигнут лимит игроков",
			"protocol_mismatch": "НЕСОВМЕСТИМАЯ ВЕРСИЯ СЕТЕВОГО ПРОТОКОЛА",
			"game_version_mismatch": "НЕСОВМЕСТИМАЯ ВЕРСИЯ ИГРЫ",
			"generator_version_mismatch": "НЕСОВМЕСТИМАЯ ВЕРСИЯ ГЕНЕРАТОРА МИРА",
			"data_mismatch": "ИГРОВЫЕ ДАННЫЕ НЕ СОВПАДАЮТ",
			"duplicate_player": "ЭТОТ ПРОФИЛЬ УЖЕ ПОДКЛЮЧЁН",
			"invalid_uuid": "ОШИБКА ИДЕНТИФИКАТОРА ИГРОКА",
			"invalid_name": "НЕКОРРЕКТНОЕ ИМЯ ИГРОКА",
			"invalid_handshake": "НЕКОРРЕКТНЫЕ ДАННЫЕ HANDSHAKE"
		}
		if save_menu != null:
			save_menu.show_network_status(str(messages.get(reason, "ПОДКЛЮЧЕНИЕ ОТКЛОНЕНО: %s" % reason)))
		return
	if status == "handshake_timeout":
		if save_menu != null:
			save_menu.show_network_status("ТАЙМАУТ HANDSHAKE · хост не ответил за 5 секунд")
		return
	if status == "server_disconnected" and Net.mode == Net.MODE_CLIENT:
		if save_menu != null:
			save_menu.show_network_status("Соединение с хостом потеряно")
		# Do not capture or save the remote session world into the local slot.
		_reset_to_main_menu(false)
	if save_menu == null:
		return
	match status:
		"connected":
			save_menu.show_network_status("Связь установлена · проверяем версию протокола...")
		"handshake_ok":
			save_menu.show_network_status("СОЕДИНЕНИЕ УСТАНОВЛЕНО · протокол совместим")
		"connection_failed":
			save_menu.show_network_status("ОШИБКА ПОДКЛЮЧЕНИЯ · проверьте IP и брандмауэр")
		"server_disconnected":
			save_menu.show_network_status("ХОСТ ОТКЛЮЧИЛСЯ")

func _on_network_peer_joined(peer_id: int) -> void:
	if save_menu != null and Net.mode == Net.MODE_HOST:
		save_menu.show_network_status("КЛИЕНТ %d ПОДКЛЮЧИЛСЯ · проверяем протокол..." % peer_id)

func _on_network_host_requested() -> void:
	var result: Error = Net.host_session()
	if result == OK:
		save_menu.show_network_status("ХОСТ ЗАПУЩЕН · порт %d · ожидаем подключение" % Net.DEFAULT_PORT)
	else:
		save_menu.show_network_status("Не удалось создать сервер (код %d)" % result)

func _on_network_start_requested() -> void:
	if Net.mode == Net.MODE_CLIENT:
		save_menu.show_network_status("СОЕДИНЕНИЕ УСТАНОВЛЕНО · сохранение выбирает HOST")
		return
	if Net.mode != Net.MODE_HOST:
		save_menu.show_network_status("СНАЧАЛА СОЗДАЙТЕ HOST ИЛИ ПОДКЛЮЧИТЕСЬ К СЕССИИ")
		return
	if not Net.handshake_complete:
		save_menu.show_network_status("HOST ЗАПУЩЕН · ДОЖДИТЕСЬ ПОДКЛЮЧЕНИЯ И ПРОВЕРКИ КЛИЕНТА")
		return
	save_menu.show_slots("network")

func _on_network_load_requested(slot: String) -> void:
	if Net.mode != Net.MODE_HOST or not Net.handshake_complete:
		save_menu.show_network_status("Для загрузки сетевого сохранения нужен HOST и подключённый клиент")
		return
	if save_manager == null or not save_manager.load_game(slot):
		save_menu.show_network_status("Не удалось загрузить сохранение %s" % slot)
		return
	# Send the loaded world state to guests. Their local player profile is not shared.
	Net.broadcast_expedition_loaded(save_manager.data.duplicate(true))
	_start_loaded_game(true)

func _on_shared_expedition_started(_slot: String, seed: int) -> void:
	# The host save slot name is private session metadata, not a local client slot.
	if save_manager != null:
		save_manager.write_enabled = false
	_on_start_new_game("network_guest", seed, false)

func _on_shared_expedition_loaded(shared_data: Dictionary) -> void:
	if save_manager == null or shared_data.is_empty():
		return
	save_manager.data = shared_data.duplicate(true)
	save_manager.current_slot = "network_guest"
	save_manager.write_enabled = false
	_start_loaded_game(false)

func _on_network_session_started(mode: int) -> void:
	if save_manager != null:
		save_manager.write_enabled = mode != Net.MODE_CLIENT
	if mode == Net.MODE_HOST:
		Net.set_authoritative_location_state(int(current_location), current_level)

func _on_network_join_requested(address: String) -> void:
	var result: Error = Net.join_session(address)
	if result == OK:
		save_menu.show_network_status("Подключаемся к %s:%d..." % [address, Net.DEFAULT_PORT])
	else:
		save_menu.show_network_status("Не удалось подключиться (код %d)" % result)


func _on_save_and_menu_requested() -> void:
	_reset_to_main_menu(true)


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		if _session_active:
			_save_all_state()


func _on_start_new_game(slot: String, shared_seed: int = 0, broadcast_start: bool = true) -> void:
	save_manager.create_new_game(slot, shared_seed)
	if broadcast_start and Net.mode == Net.MODE_HOST and Net.handshake_complete:
		Net.broadcast_expedition_start(slot, int(save_manager.data.get("master_seed", 0)))
	if player and player.inventory:
		player.inventory.reset_to_starter()
	if player and player.stats:
		player.stats.load_save_data({})
	if progression:
		progression.load_save_data({})
	_apply_progression()
	if player and player.survival:
		player.survival.reset_suit()
	selected_mine_level = 1
	current_level = 0
	current_location = Location.BASE
	_base_spawn_at_gate = false
	_previous_level = 0
	_live_doppelgangers.clear()
	_session_active = true
	save_menu.visible = false
	_is_player_dead = false
	if death_screen:
		death_screen.hide_all()
	if player:
		player.revive_player()
	_enter_location_session(Location.BASE, 0, false, true)


func _on_load_game(slot: String) -> void:
	if not save_manager.load_game(slot):
		return
	_start_loaded_game(true)


func _start_loaded_game(restore_player_profile: bool) -> void:
	if restore_player_profile:
		if player and player.inventory:
			save_manager.restore_player_inventory(player.inventory)
		if player and player.stats:
			save_manager.restore_player_stats(player.stats)
	else:
		# Guests start with their own character state; host profile data stays host-only.
		if player and player.inventory:
			player.inventory.reset_to_starter()
		if player and player.stats:
			player.stats.load_save_data({})
	if progression:
		save_manager.restore_progression(progression)
	_apply_progression()
	if restore_player_profile and player and player.survival:
		save_manager.restore_player_survival(player.survival)
	elif player and player.survival:
		player.survival.reset_suit()
	_live_doppelgangers.clear()
	_session_active = true
	save_menu.visible = false

	var saved_lvl: int = clampi(int(save_manager.data.get("current_level", 0)), 0, SaveManager.MAX_MINE_LEVEL)
	var max_unlocked: int = progression.max_unlocked_level if progression else 1
	selected_mine_level = clampi(int(save_manager.data.get("selected_level", 1)), 1, max_unlocked)
	var saved_loc_str: String = str(save_manager.data.get("current_location", "mine" if saved_lvl > 0 else "base"))
	var target_loc: Location = Location.BASE
	if saved_loc_str == "surface":
		target_loc = Location.SURFACE
		saved_lvl = 0
	elif saved_loc_str == "mine" or saved_lvl > 0:
		target_loc = Location.MINE
		saved_lvl = clampi(saved_lvl, 1, SaveManager.MAX_MINE_LEVEL)

	current_location = target_loc
	current_level = saved_lvl
	_is_player_dead = false
	if death_screen:
		death_screen.hide_all()
	if player:
		player.revive_player()
	_enter_location_session(target_loc, saved_lvl, false, true)


# ─── Переход между локациями ──────────────────────────────────
func _enter_level_session(target_level: int, save_before_leave: bool = true) -> void:
	var loc: Location = Location.MINE if target_level > 0 else Location.BASE
	_enter_location_session(loc, maxi(0, target_level), save_before_leave)


func _enter_location_session(target_loc: Location, target_mine_level: int = 0, save_before_leave: bool = true, initial_session_load: bool = false) -> void:
	if _is_transitioning:
		return
	if Net.mode == Net.MODE_CLIENT and not _applying_network_transition and not initial_session_load:
		return
	if Net.mode == Net.MODE_HOST and Net.handshake_complete and not _applying_network_transition and not initial_session_load:
		if _session_active:
			_save_all_state()
		var requested_level: int = maxi(1, target_mine_level) if target_loc == Location.MINE else 0
		var transition_seed: int = save_manager.get_level_seed(requested_level) if target_loc == Location.MINE else (save_manager.get_surface_seed() if target_loc == Location.SURFACE else 0)
		var location_snapshot: Dictionary = _build_network_location_snapshot(target_loc, requested_level, transition_seed)
		if Net.raid != null and Net.raid.call("propose_transition", int(target_loc), requested_level, int(current_location), current_level, transition_seed, location_snapshot):
			return
		return
	if save_before_leave and _session_active:
		_save_all_state()
	_is_transitioning = true
	_set_gameplay_active(false)
	elevator_panel.visible = false

	var clean_lvl: int = maxi(1, target_mine_level) if target_loc == Location.MINE else 0
	var session_title: String = "СЕССИЯ: БАЗА «УСТЬЕ»"
	if target_loc == Location.SURFACE:
		session_title = "СЕССИЯ: ПОКРОВ"
	elif target_loc == Location.MINE:
		session_title = "СЕССИЯ: ПОДЗЕМЕЛЬЕ (УР. %d)" % clean_lvl

	loading_screen.show_loading(session_title, "Сохранение состояния...", 15.0)
	await get_tree().process_frame

	_previous_level = current_level
	current_location = target_loc
	current_level = clean_lvl
	if Net.mode == Net.MODE_HOST:
		Net.set_authoritative_location_state(int(current_location), current_level)
	save_manager.data["current_level"] = current_level
	save_manager.data["current_location"] = "surface" if target_loc == Location.SURFACE else ("mine" if target_loc == Location.MINE else "base")
	if progression:
		save_manager.data["max_unlocked_level"] = progression.max_unlocked_level
	if player:
		player.report_death_without_world = (target_loc == Location.SURFACE)

	loading_screen.set_progress("Выгрузка предыдущей локации...", 35.0)
	if _applying_network_transition and Net.raid != null:
		Net.raid.call("report_load_progress", _network_transition_token)
	_unload_current_location()
	await get_tree().process_frame

	match target_loc:
		Location.BASE:
			loading_screen.set_progress("Загрузка базы...", 55.0)
			if _applying_network_transition and Net.raid != null:
				Net.raid.call("report_load_progress", _network_transition_token)
			await get_tree().process_frame
			_load_base_world()
		Location.SURFACE:
			loading_screen.set_progress("Развёртывание Покрова...", 55.0)
			if _applying_network_transition and Net.raid != null:
				Net.raid.call("report_load_progress", _network_transition_token)
			await get_tree().process_frame
			_load_surface_world()
		Location.MINE:
			loading_screen.set_progress("Генерация чанков и восстановление мира...", 55.0)
			if _applying_network_transition and Net.raid != null:
				Net.raid.call("report_load_progress", _network_transition_token)
			await get_tree().process_frame
			_load_mine_level(current_level)

	_save_all_state()
	loading_screen.set_progress("Готово", 95.0)
	if _applying_network_transition and Net.raid != null:
		Net.raid.call("report_load_progress", _network_transition_token)
	await get_tree().process_frame

	_sync_elevator_ui()
	if _applying_network_transition and Net.raid != null and Net.raid.call("in_barrier"):
		loading_screen.set_progress("Локация загружена. Ожидание команды...", 98.0)
		return
	loading_screen.hide_loading()
	_set_gameplay_active(true)
	_is_transitioning = false



# T-25: snapshot общей локации формируется только хостом и применяется клиентом до загрузки сцены.
func _build_network_location_snapshot(target_loc: Location, target_level: int, seed: int) -> Dictionary:
	if Net.mode != Net.MODE_HOST or save_manager == null:
		return {}
	var snapshot: Dictionary = {
		"location": int(target_loc),
		"level": target_level,
		"seed": seed,
		"version": 1,
	}
	if target_loc == Location.MINE:
		var level_key: String = str(clampi(target_level, 1, SaveManager.MAX_MINE_LEVEL))
		var all_deltas: Dictionary = save_manager.data.get("world_deltas", {})
		var all_flares: Dictionary = save_manager.data.get("level_flares", {})
		var all_entities: Dictionary = save_manager.data.get("level_entities", {})
		snapshot["world_deltas"] = (all_deltas.get(level_key, []) as Array).duplicate(true)
		snapshot["level_flares"] = (all_flares.get(level_key, []) as Array).duplicate(true)
		snapshot["level_entities"] = (all_entities.get(level_key, {}) as Dictionary).duplicate(true)
	elif target_loc == Location.SURFACE:
		snapshot["surface_explored"] = (save_manager.data.get("surface_explored", {}) as Dictionary).duplicate(true)
		snapshot["surface_beacons"] = (save_manager.data.get("surface_beacons", []) as Array).duplicate(true)
		snapshot["surface_corpses"] = (save_manager.data.get("surface_corpses", []) as Array).duplicate(true)
		snapshot["entity_resonance"] = int(save_manager.data.get("entity_resonance", 0))
	return snapshot


func _apply_network_location_snapshot(snapshot: Dictionary, target_loc: int, target_level: int, seed: int) -> bool:
	if save_manager == null or snapshot.is_empty():
		return false
	if int(snapshot.get("version", 0)) != 1 or int(snapshot.get("location", -1)) != target_loc or int(snapshot.get("level", -1)) != target_level:
		return false
	if int(snapshot.get("seed", 0)) != seed:
		return false
	if target_loc == Location.MINE:
		var level_key: String = str(clampi(target_level, 1, SaveManager.MAX_MINE_LEVEL))
		var seeds: Dictionary = save_manager.data.get("level_seeds", {})
		seeds[level_key] = seed
		save_manager.data["level_seeds"] = seeds
		var deltas: Dictionary = save_manager.data.get("world_deltas", {})
		deltas[level_key] = (snapshot.get("world_deltas", []) as Array).duplicate(true)
		save_manager.data["world_deltas"] = deltas
		var flares: Dictionary = save_manager.data.get("level_flares", {})
		flares[level_key] = (snapshot.get("level_flares", []) as Array).duplicate(true)
		save_manager.data["level_flares"] = flares
		var entities: Dictionary = save_manager.data.get("level_entities", {})
		entities[level_key] = (snapshot.get("level_entities", {}) as Dictionary).duplicate(true)
		save_manager.data["level_entities"] = entities
	elif target_loc == Location.SURFACE:
		save_manager.data["surface_explored"] = (snapshot.get("surface_explored", {}) as Dictionary).duplicate(true)
		save_manager.data["surface_beacons"] = (snapshot.get("surface_beacons", []) as Array).duplicate(true)
		save_manager.data["surface_corpses"] = (snapshot.get("surface_corpses", []) as Array).duplicate(true)
		save_manager.data["entity_resonance"] = int(snapshot.get("entity_resonance", 0))
	else:
		return true # Состояние базы синхронизируется отдельным этапом T-21.
	return true

func is_location_ready() -> bool:
	if current_scene_root == null or not is_instance_valid(current_scene_root):
		return false
	if network_player_spawner == null or not is_instance_valid(network_player_spawner):
		return false
	match current_location:
		Location.BASE:
			return base_world != null and is_instance_valid(base_world)
		Location.MINE:
			return mine_level != null and is_instance_valid(mine_level) and world_manager != null and is_instance_valid(world_manager)
		Location.SURFACE:
			return surface_world != null and is_instance_valid(surface_world) and surface_world.chunk_manager != null and is_instance_valid(surface_world.chunk_manager)
	return false

func _on_network_raid_proposal_received(token: int, location: int, mine_level_num: int, _ready_state: Dictionary) -> void:
	if Net.mode != Net.MODE_CLIENT or _raid_ready_dialog == null:
		return
	_raid_pending_token = token
	_network_transition_token = token
	var label: String = "база"
	if location == Location.SURFACE:
		label = "Покров"
	elif location == Location.MINE:
		label = "шахта, уровень %d" % mine_level_num
	_raid_ready_dialog.dialog_text = "Хост предлагает переход: %s. Готовы начать загрузку?" % label
	_raid_ready_dialog.popup_centered()

func _on_raid_ready_confirmed() -> void:
	if Net.raid != null:
		Net.raid.call("set_local_ready", _raid_pending_token, true)

func _on_raid_ready_declined() -> void:
	if Net.raid != null:
		Net.raid.call("set_local_ready", _raid_pending_token, false)

func _on_network_raid_begin_loading(token: int, location: int, mine_level_num: int, seed: int, snapshot_version: int, location_snapshot: Dictionary) -> void:
	if _is_transitioning:
		Net.raid.call("report_load_failed", token, "main_already_transitioning")
		return
	_network_transition_token = token
	if Net.mode == Net.MODE_CLIENT and snapshot_version > 0:
		if not _apply_network_location_snapshot(location_snapshot, location, mine_level_num, seed):
			Net.raid.call("report_load_failed", token, "invalid_location_snapshot")
			return
	_applying_network_transition = true
	await _enter_location_session(location as Location, mine_level_num, true)
	_applying_network_transition = false
	if token != _network_transition_token:
		return
	if not is_location_ready():
		Net.raid.call("report_load_failed", token, "location_not_ready")
		return
	Net.raid.call("report_load_done", token, _get_local_transition_spawn_data())

func _on_network_raid_commit_received(token: int, spawn_points: Dictionary, _server_time: float) -> void:
	if token != _network_transition_token:
		return
	var local_peer_id: int = 1 if Net.mode == Net.MODE_HOST else multiplayer.get_unique_id()
	for raw_peer_id in spawn_points.keys():
		var peer_id: int = int(raw_peer_id)
		if peer_id == local_peer_id:
			continue
		var spawn_data: Dictionary = spawn_points.get(raw_peer_id, {})
		var spawn_position: Variant = spawn_data.get("position", null)
		if spawn_position is Vector3 and network_player_spawner != null:
			var spawn_yaw: float = float(spawn_data.get("yaw", 0.0))
			if current_location == Location.BASE:
				network_player_spawner.call("revive_remote_player", peer_id, spawn_position, spawn_yaw)
			else:
				network_player_spawner.call("spawn_remote_avatar", peer_id, spawn_position, spawn_yaw)
	_network_transition_token = 0
	_raid_pending_token = 0
	_is_transitioning = false
	if Net.mode == Net.MODE_CLIENT and current_location == Location.MINE:
		# Events received while this peer was still loading are covered by this snapshot.
		Net.request_enemy_snapshot()
	if loading_screen != null:
		loading_screen.hide_loading()
	if current_location == Location.BASE:
		Net.clear_confirmed_player_deaths()
		_death_report_pending = false
		if _is_player_dead or (player != null and player.is_dead):
			_is_player_dead = false
			if death_screen:
				death_screen.hide_all()
			if player:
				player.revive_player()
				if player.survival:
					player.survival.safe_zone = true
					player.survival.reset_suit()
	_set_gameplay_active(not _is_player_dead and not _death_report_pending)
	_sync_elevator_ui()

func _get_local_transition_spawn_data() -> Dictionary:
	if player == null or not is_instance_valid(player):
		return {}
	return {"position": player.global_position, "yaw": player.rotation.y}

func _on_network_raid_transition_aborted(token: int, reason: String, restore_location: int, restore_level: int) -> void:
	if token != _network_transition_token:
		return
	if not _is_transitioning and current_location == restore_location and current_level == restore_level:
		if _raid_ready_dialog != null:
			_raid_ready_dialog.hide()
		_raid_pending_token = 0
		return
	if loading_screen != null:
		loading_screen.show_loading("Переход отменён", reason, 30.0)
	_is_transitioning = false
	_applying_network_transition = true
	await _enter_location_session(restore_location as Location, restore_level, false)
	_applying_network_transition = false
	_is_transitioning = false
	if loading_screen != null:
		loading_screen.hide_loading()
	_set_gameplay_active(not _is_player_dead and not _death_report_pending)


func _unload_current_location() -> void:
	_live_doppelgangers.clear()
	if loot_window != null and loot_window.visible:
		loot_window.close_window()
	if humanoid_loot_window != null and humanoid_loot_window.visible:
		humanoid_loot_window.close_window()
	for win in [chest_window, sorter_window, workbench_window, o2_window, ration_window]:
		if win != null and win.visible:
			win.close_window()
	if tooltip_ui != null:
		tooltip_ui.hide_tooltip()
	if world_hover_ui != null:
		world_hover_ui.hide_world_hint()
	if player != null:
		player.world_manager = null
	if build_controller != null and is_instance_valid(build_controller) and build_controller.is_active:
		build_controller.set_build_mode(false)
	build_controller = null
	if build_panel != null:
		build_panel.visible = false
	if build_toggle_btn != null:
		build_toggle_btn.visible = false

	if current_scene_root != null and is_instance_valid(current_scene_root):
		current_scene_root.queue_free()
	current_scene_root = null
	base_world = null
	surface_world = null
	mine_level = null
	mine_return_pad = null
	world_manager = null
	if sound_manager:
		sound_manager.bind_context(null, player)
		sound_manager.set_loop_active("ambient", false)
		sound_manager.set_loop_active("drill", false)
		sound_manager.set_loop_active("flamer", false)
		sound_manager.set_loop_active("hiss", false)
		sound_manager.set_loop_active("breath", false)
	elevator_panel.visible = false


func _load_base_world() -> void:
	var instance: Node = BASE_SCENE.instantiate()
	base_world = instance as BaseWorld
	if base_world == null:
		push_error("base.tscn: корневой узел должен быть BaseWorld")
		instance.queue_free()
		return

	base_world.name = "BaseWorld"
	current_scene_root = base_world
	add_child(base_world)
	base_world.player_atmosphere_changed.connect(_on_base_atmosphere_changed)
	if base_world.has_signal("surface_exit_requested"):
		base_world.surface_exit_requested.connect(_on_surface_exit_requested)

	build_controller = BaseBuildController.new()
	build_controller.name = "BaseBuildController"
	base_world.add_child(build_controller)
	build_controller.setup(base_world, player)
	build_controller.build_mode_changed.connect(_on_build_mode_changed)
	build_controller.build_feedback.connect(_on_build_feedback)
	build_controller.placement_completed.connect(func(_entry: Dictionary): build_panel.refresh())
	build_panel.bind_controller(build_controller)

	base_world.station_spawned.connect(_on_base_station_spawned)
	for st in base_world.get_all_stations():
		_on_base_station_spawned(st)

	save_manager.restore_base_stations(base_world)
	if base_world.chest != null and not base_world.chest.loot_changed.is_connected(_on_base_chest_changed):
		base_world.chest.loot_changed.connect(_on_base_chest_changed)
	_spawn_base_corpses()
	base_world.apply_resonance(save_manager.get_resonance())
	if _pending_wake_fx:
		_pending_wake_fx = false
		base_world.play_energy_drain()
		if base_world.resurrection_pod != null:
			base_world.resurrection_pod.play_wake_anim()
	_apply_progression()
	if base_world.elevator_pad != null:
		selected_mine_level = clampi(base_world.elevator_pad.selected_level, 1, SaveManager.MAX_MINE_LEVEL)

	if sound_manager:
		sound_manager.bind_context(null, player)
		sound_manager.set_loop_active("ambient", false)
		sound_manager.set_loop_active("hiss", false)
		sound_manager.set_loop_active("breath", false)

	if player:
		player.world_manager = null
		player.velocity = Vector3.ZERO
		if _base_spawn_at_gate and base_world.has_method("get_perimeter_spawn_position"):
			_base_spawn_at_gate = false
			player.global_position = base_world.get_perimeter_spawn_position()
			if player.survival:
				player.survival.set_environment(SuitSurvivalComponent.EnvKind.BASE_YARD, 0.5)
			player.status_message.emit("Вы вернулись в кратер «Устье»", 2.0)
		else:
			_base_spawn_at_gate = false
			player.global_position = base_world.get_spawn_position()
			if player.survival:
				player.survival.set_environment(SuitSurvivalComponent.EnvKind.BASE_HUB, 0.0)
			player.status_message.emit("Вы на базе", 1.8)
	if atmosphere:
		atmosphere.apply_level(0)


func _on_base_atmosphere_changed(is_outside: bool) -> void:
	if player == null or player.survival == null:
		return
	if is_outside:
		player.survival.set_environment(SuitSurvivalComponent.EnvKind.BASE_YARD, 0.5)
	else:
		player.survival.set_environment(SuitSurvivalComponent.EnvKind.BASE_HUB, 0.0)
	if player.has_signal("status_message"):
		player.status_message.emit(
			"Двор кратера: расход O2 возобновлён" if is_outside else "Атмосфера ХАБа: O2 не тратится",
			2.2
		)


func _load_mine_level(level_num: int) -> void:
	var lvl_seed: int = save_manager.get_level_seed(level_num)

	var instance: Node = MINE_SCENE.instantiate()
	mine_level = instance as MineLevel
	if mine_level == null:
		push_error("mine_level.tscn: корневой узел должен быть MineLevel")
		instance.queue_free()
		return

	mine_level.name = "MineLevel"
	mine_level.configure_level(level_num, lvl_seed)
	current_scene_root = mine_level
	add_child(mine_level)

	world_manager = mine_level.world_manager
	world_manager.terrain_modified.connect(_on_terrain_modified)
	world_manager.enemy_killed.connect(_on_enemy_killed)
	mine_return_pad = mine_level.return_pad
	mine_level.return_to_base_requested.connect(_on_return_to_base_requested)

	if _previous_level == 0:
		_heal_tunnels(level_num)
	save_manager.apply_saved_deltas_to_world(level_num, world_manager)
	save_manager.restore_level_flares(level_num, world_manager)
	save_manager.restore_level_entities(level_num, world_manager)
	_spawn_doppelgangers(level_num)

	if sound_manager:
		sound_manager.bind_context(world_manager, player)
		sound_manager.set_loop_active("ambient", true, 1.0)

	if player:
		player.world_manager = world_manager
		player.velocity = Vector3.ZERO
		if player.survival:
			player.survival.set_environment(SuitSurvivalComponent.EnvKind.MINE, 1.0)
		player.global_position = mine_level.get_spawn_position()
		world_manager.update_chunks_around([player.global_position], true)
		var cam: Camera3D = player.get_node_or_null("CameraPivot/Camera3D") as Camera3D
		GoreFX.warmup(world_manager, cam)
		ExplosionFX.warmup(world_manager, cam)
		player.status_message.emit("Уровень %d (сид %d)" % [level_num, lvl_seed], 2.2)
	if atmosphere:
		atmosphere.apply_level(level_num)

	if Net.mode == Net.MODE_CLIENT:
		Net.request_prop_snapshot()


func _load_surface_world() -> void:
	surface_world = SurfaceWorld.new()
	surface_world.name = "SurfaceWorld"
	surface_world.configure(save_manager.get_surface_seed(), save_manager.get_resonance())
	surface_world.save_manager = save_manager
	current_scene_root = surface_world
	add_child(surface_world)
	surface_world.return_to_base_requested.connect(_on_surface_return_requested)

	_spawn_surface_corpses()

	if sound_manager:
		sound_manager.bind_context(null, player)
		sound_manager.set_loop_active("ambient", false)

	if player:
		player.world_manager = null
		player.velocity = Vector3.ZERO
		player.global_position = surface_world.get_spawn_position()
		surface_world.player = player
		if surface_world.chunk_manager != null:
			surface_world.chunk_manager.prewarm_around(player.global_position)
		if surface_world.anomaly_spawner != null:
			surface_world.anomaly_spawner.update_around(player.global_position)
		if surface_world.weather_manager != null:
			surface_world.weather_manager.on_resonance_changed(save_manager.get_resonance())
		if player.survival:
			if surface_world.weather_manager != null:
				var wm: WeatherManager = surface_world.weather_manager
				player.survival.set_environment(SuitSurvivalComponent.EnvKind.SURFACE,
					0.6 * wm.get_o2_mult(), wm.get_breach_rate())
			else:
				player.survival.set_environment(SuitSurvivalComponent.EnvKind.SURFACE, 0.6)
		player.status_message.emit("Покров: открытая поверхность", 2.2)
	if current_location == Location.SURFACE and surface_world != null and is_instance_valid(surface_world)\
			and surface_world.weather_manager != null:
		surface_world.weather_manager.on_resonance_changed(save_manager.get_resonance())
	if atmosphere:
		if atmosphere.has_method("apply_surface"):
			atmosphere.apply_surface(save_manager.get_resonance())
		else:
			atmosphere.apply_level(0)


func _on_surface_exit_requested(_p: Node3D) -> void:
	if _is_transitioning:
		return
	_enter_location_session(Location.SURFACE, 0, true)


func _on_surface_return_requested(_p: Node3D) -> void:
	if _is_transitioning:
		return
	_base_spawn_at_gate = true
	_enter_location_session(Location.BASE, 0, true)


func _spawn_surface_corpses() -> void:
	if surface_world == null or not is_instance_valid(surface_world) or save_manager == null:
		return
	for c_raw in save_manager.get_surface_corpses():
		if typeof(c_raw) != TYPE_DICTIONARY:
			continue
		var cd: Dictionary = c_raw
		var corpse := PlayerZombie.new()
		corpse.spawn_key = str(cd.get("spawn_key", SaveManager.make_corpse_uid()))
		corpse.corpse_display_name = "Твой труп"
		surface_world.add_child(corpse)
		var cpos := Vector3(float(cd.get("x", 0.0)), float(cd.get("y", 0.0)), float(cd.get("z", 0.0)))
		var raw_slots: Variant = cd.get("slots", [])
		var slot_count: int = PlayerZombie.SLOT_BP_START
		if raw_slots is Array:
			slot_count = maxi(slot_count, (raw_slots as Array).size())
		var slots: Array[Dictionary] = SaveManager.deserialize_slot_array(raw_slots, slot_count)
		corpse.restore_as_corpse(cpos, float(cd.get("ry", 0.0)), slots)


# ─── Бур-лифт ─────────────────────────────────────────────────
func _on_pad_level_changed(lvl: int, _depth_m: float) -> void:
	selected_mine_level = lvl
	_sync_elevator_ui()


func _on_elevator_step_requested(delta_lvl: int) -> void:
	if Net.mode == Net.MODE_CLIENT:
		Net.request_elevator_action("step", delta_lvl)
		return
	if current_level == 0 and base_world != null and is_instance_valid(base_world) and base_world.elevator_pad != null:
		base_world.elevator_pad.step_level(delta_lvl)
		selected_mine_level = base_world.elevator_pad.selected_level
	else:
		selected_mine_level = clampi(selected_mine_level + delta_lvl, 1, SaveManager.MAX_MINE_LEVEL)
	_sync_elevator_ui()


func _on_elevator_descend_requested(target_level: int) -> void:
	if Net.mode == Net.MODE_CLIENT:
		Net.request_elevator_action("descend", target_level)
		return
	if _is_transitioning:
		return
	if sound_manager:
		sound_manager.play_2d("elevator_hum", -12.0, 0.04, 200)
	selected_mine_level = clampi(target_level, 1, SaveManager.MAX_MINE_LEVEL)
	if progression != null and selected_mine_level > progression.max_unlocked_level:
		if player:
			player.status_message.emit("Уровень -%d закрыт: пробейте бур-лифт." % selected_mine_level, 2.5)
		return
	_enter_level_session(selected_mine_level)


func _on_return_to_base_requested() -> void:
	if Net.mode == Net.MODE_CLIENT:
		Net.request_elevator_action("return", 0)
		return
	if _is_transitioning:
		return
	if sound_manager:
		sound_manager.play_2d("elevator_hum", -12.0, 0.04, 200)
	_enter_level_session(0)


func _sync_elevator_ui() -> void:
	if elevator_panel == null or _is_transitioning or player == null:
		return
	if current_location == Location.SURFACE:
		elevator_panel.visible = false
		return

	var near_pad: bool = false
	if current_level == 0:
		if base_world != null and is_instance_valid(base_world) and base_world.elevator_pad != null:
			var pad := base_world.elevator_pad
			selected_mine_level = clampi(pad.selected_level, 1, SaveManager.MAX_MINE_LEVEL)
			var dist_xz: float = Vector2(
				player.global_position.x - pad.global_position.x,
				player.global_position.z - pad.global_position.z
			).length()
			near_pad = pad.player_on_pad or (dist_xz <= 2.0)
	else:
		if mine_return_pad != null and is_instance_valid(mine_return_pad):
			var dist_xz: float = Vector2(
				player.global_position.x - mine_return_pad.global_position.x,
				player.global_position.z - mine_return_pad.global_position.z
			).length()
			near_pad = dist_xz <= 2.0

	elevator_panel.visible = near_pad
	if near_pad:
		var shown_lvl: int = selected_mine_level if current_level == 0 else current_level
		var max_unlocked: int = progression.max_unlocked_level if progression else 1
		elevator_panel.update_state(shown_lvl, current_level > 0, max_unlocked)
		if current_level == 0 and progression != null and player != null and player.inventory != null:
			var nxt: int = progression.get_next_unlock_level()
			if nxt > 0:
				var chest: BaseStationsImpl.BaseChest = base_world.chest if (base_world != null and is_instance_valid(base_world)) else null
				var recipe: Array = progression.get_elevator_unlock_recipe(nxt)
				var avail: Dictionary = {}
				for ing in recipe:
					avail[str(ing["item_id"])] = CraftRecipes.count_item_available(str(ing["item_id"]), player.inventory, chest)
				elevator_panel.update_unlock_info(recipe, avail)
			else:
				elevator_panel.update_unlock_info([], {})


func _process(_delta: float) -> void:
	# Pickup offers stay reserved until commit or peer/session teardown. Expiring
	# them while a client has already granted inventory can duplicate the stack.
	if _is_transitioning:
		return
	if player and Net.mode != Net.MODE_OFFLINE and Net.handshake_complete:
		_network_pose_timer += _delta
		if _network_pose_timer >= 0.05:
			_network_pose_timer = 0.0
			Net.send_player_pose(player.global_position, player.get_visual_yaw(), player.is_flashlight_on, player.velocity.length() > 0.15, int(player.call("_resolve_equipped_tool")))

	if player and world_manager and current_level > 0:
		var world_focus_positions: Array[Vector3] = [player.global_position]
		if Net.mode != Net.MODE_OFFLINE and network_player_spawner != null:
			var remote_avatars: Dictionary = network_player_spawner.get("avatars_by_peer")
			for avatar_raw in remote_avatars.values():
				var remote_avatar: Node3D = avatar_raw as Node3D
				if remote_avatar != null and is_instance_valid(remote_avatar) \
						and not bool(remote_avatar.get("is_network_dead")):
					var remote_focus: Variant = remote_avatar.get("target_position")
					if remote_focus is Vector3:
						world_focus_positions.append(remote_focus)
					else:
						world_focus_positions.append(remote_avatar.global_position)
		world_manager.update_chunks_around(world_focus_positions)
	if player and current_location == Location.SURFACE and surface_world \
			and is_instance_valid(surface_world) and surface_world.chunk_manager != null:
		surface_world.chunk_manager.update_around(player.global_position)

	_sync_elevator_ui()
	_update_beacon()
	if build_toggle_btn != null:
		build_toggle_btn.visible = current_location == Location.BASE and base_world != null \
			and build_controller != null and is_instance_valid(build_controller) and not build_controller.is_active

	if loot_window and loot_window.visible:
		var corpse: Node = loot_window.current_corpse
		if corpse == null or not is_instance_valid(corpse):
			loot_window.close_window()
			tooltip_ui.hide_tooltip()
		else:
			var dist: float = player.global_position.distance_to((corpse as Node3D).global_position)
			if dist > player.interact_distance + 0.5:
				loot_window.close_window()
				tooltip_ui.hide_tooltip()

	if humanoid_loot_window and humanoid_loot_window.visible:
		var hcorpse: Node = humanoid_loot_window.current_corpse
		if hcorpse == null or not is_instance_valid(hcorpse):
			humanoid_loot_window.close_window()
			tooltip_ui.hide_tooltip()
		else:
			var hdist: float = player.global_position.distance_to((hcorpse as Node3D).global_position)
			if hdist > player.interact_distance + 0.5:
				humanoid_loot_window.close_window()
				tooltip_ui.hide_tooltip()


func _input(event: InputEvent) -> void:
	if _is_player_dead:
		return
	if event is InputEventKey and event.pressed and not event.echo \
		and (event as InputEventKey).physical_keycode == KEY_L:
		if (save_menu == null or not save_menu.visible) and notification_feed != null:
			notification_feed.toggle_expanded()
			get_viewport().set_input_as_handled()
		return
	if event is InputEventKey and event.pressed and not event.echo \
		and (event as InputEventKey).physical_keycode == KEY_B:
		if save_menu == null or not save_menu.visible:
			toggle_build_mode()
			get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("item_drop"):
		if player is PlayerController:
			player.drop_selected_item()


# ─── Режим строительства ─────────────────────────────────────
func toggle_build_mode() -> void:
	if current_location != Location.BASE or build_controller == null or not is_instance_valid(build_controller):
		return
	if player == null or player.inventory == null:
		return
	build_controller.toggle_build_mode()


func _on_build_mode_changed(active: bool) -> void:
	if build_panel != null:
		build_panel.visible = active
		if active:
			build_panel.refresh()
	if build_toggle_btn != null:
		build_toggle_btn.visible = (not active) and current_location == Location.BASE and base_world != null
	if tooltip_ui != null and active:
		tooltip_ui.hide_tooltip()


func _on_build_feedback(text: String, is_error: bool) -> void:
	if player != null:
		player.status_message.emit(text, 2.2 if is_error else 1.8)


func _on_base_station_spawned(st: BaseStation) -> void:
	if st == null or not is_instance_valid(st):
		return
	match st.station_id:
		"base_chest":
			var chest_st := st as BaseStationsImpl.BaseChest
			chest_st.open_ui_requested.connect(func(ch):
				chest_window.open_for_chest(ch)
				character_window.open_window()
			)
		"ore_sorter":
			var sorter_st := st as BaseStationsImpl.OreSorterStation
			sorter_st.open_ui_requested.connect(func(sr):
				sorter_window.open_for_sorter(sr)
				character_window.open_window()
			)
		"workbench":
			var bench_st := st as BaseStationsImpl.WorkbenchStation
			bench_st.open_ui_requested.connect(func(_wb):
				workbench_window.open_workbench(player.inventory, player.survival, _base_chest_ref(), progression, bench_st)
				character_window.open_window()
			)
		"o2_gen":
			var o2_st := st as BaseStationsImpl.OxygenGeneratorStation
			o2_st.open_ui_requested.connect(func(og):
				o2_window.bind_context(player, player.inventory, _base_chest_ref())
				o2_window.open_for_station(og)
				character_window.open_window()
			)
		"ration_fab":
			var fab_st := st as BaseStationsImpl.RationFabricatorStation
			fab_st.open_ui_requested.connect(func(fb):
				ration_window.bind_context(player.inventory, _base_chest_ref())
				ration_window.open_for_station(fb)
				character_window.open_window()
			)
		"drill_elevator":
			var pad := st as BaseStationsImpl.DrillElevatorPad
			pad.level_selected_changed.connect(_on_pad_level_changed)
			pad.descend_requested.connect(_on_elevator_descend_requested)
			pad.return_to_base_requested.connect(_on_return_to_base_requested)


func _base_chest_ref() -> BaseStationsImpl.BaseChest:
	if base_world != null and is_instance_valid(base_world):
		return base_world.chest
	return null


func _on_enemy_killed(enemy_id: String, xp_reward: int) -> void:
	if player == null or player.stats == null:
		return
	player.stats.add_xp(xp_reward if xp_reward > 0 else 25, "kill:" + enemy_id)


# ── Цена смерти: потеря снаряжения, двойники, Резонанс Сущности ──

func _on_player_died_in_mine(death_pos: Vector3) -> void:
	if _is_transitioning or _is_player_dead or _death_report_pending or player == null:
		return
	_pending_death_pos = death_pos
	if Net.mode != Net.MODE_OFFLINE:
		# The owner sends serializable source inventory data, never a prebuilt loot result.
		_death_report_pending = true
		var inventory_snapshot: Dictionary = _make_network_death_inventory_snapshot()
		if inventory_snapshot.is_empty() or not Net.report_player_death(death_pos, int(current_location), current_level, inventory_snapshot):
			_death_report_pending = false
		return

	_is_player_dead = true
	for win in [character_window, loot_window, humanoid_loot_window, chest_window, sorter_window, workbench_window, o2_window, ration_window]:
		if win != null and win.visible:
			win.close_window()
	if tooltip_ui:
		tooltip_ui.hide_tooltip()
	if world_hover_ui:
		world_hover_ui.hide_world_hint()

	if death_screen:
		death_screen.show_death(current_level)


func _make_network_death_inventory_snapshot() -> Dictionary:
	if save_manager == null or player == null or player.inventory == null:
		return {}
	save_manager.capture_player_inventory(player.inventory)
	var snapshot: Variant = save_manager.data.get("player_inventory", {})
	if not (snapshot is Dictionary):
		return {}
	return (snapshot as Dictionary).duplicate(true)


func _on_network_player_death_report_received(peer_id: int, death_pos: Vector3, location: int, level: int, inventory_snapshot: Dictionary) -> void:
	if Net.mode != Net.MODE_HOST:
		return
	if current_location != location or current_level != level or save_manager == null:
		Net.reject_player_death_report(peer_id, "host_location_changed")
		return

	var source_inventory: InventoryComponent = null
	var owns_source_inventory: bool = false
	if peer_id == 1:
		source_inventory = player.inventory if player != null else null
	else:
		source_inventory = _deserialize_network_death_inventory(inventory_snapshot)
		owns_source_inventory = source_inventory != null
	if source_inventory == null:
		Net.reject_player_death_report(peer_id, "invalid_inventory_snapshot")
		return

	var consequences_applied: bool = _apply_network_death_world_consequences(death_pos, location, level, source_inventory)
	if owns_source_inventory and is_instance_valid(source_inventory):
		source_inventory.free()
	if not consequences_applied:
		Net.reject_player_death_report(peer_id, "death_consequences_failed")
		return

	# The host confirms only after the world-side loot/corpse/doppelganger result is stored.
	Net.resolve_player_death(peer_id, death_pos, location, level)


func _deserialize_network_death_inventory(snapshot: Dictionary) -> InventoryComponent:
	if snapshot.is_empty() or snapshot.size() != 11 or JSON.stringify(snapshot).length() > 65536:
		return null
	var db: Node = get_node_or_null("/root/GameDB")
	if db == null:
		return null

	var chest_raw: Variant = snapshot.get("chest", null)
	var belt_raw: Variant = snapshot.get("belt", null)
	var backpack_raw: Variant = snapshot.get("backpack", null)
	var hotbar_raw: Variant = snapshot.get("hotbar_links", null)
	if not (chest_raw is Array) or (chest_raw as Array).size() != InventoryComponent.CHEST_SIZE:
		return null
	if not (belt_raw is Array) or (belt_raw as Array).size() != InventoryComponent.BELT_SIZE:
		return null
	if not (backpack_raw is Array) or (backpack_raw as Array).size() > 64:
		return null
	if not (hotbar_raw is Array) or (hotbar_raw as Array).size() != InventoryComponent.HOTBAR_SIZE:
		return null

	var single_slot_keys: Array[String] = [
		"backpack_equip", "hand_right", "hand_left",
		"ore_canister", "slag_canister", "o2_tank", "battery"
	]
	for key in single_slot_keys:
		if not snapshot.has(key) or not _is_valid_network_death_slot(snapshot[key], db):
			return null
	for raw_slot in chest_raw:
		if not _is_valid_network_death_slot(raw_slot, db):
			return null
	for raw_slot in belt_raw:
		if not _is_valid_network_death_slot(raw_slot, db):
			return null
	for raw_slot in backpack_raw:
		if not _is_valid_network_death_slot(raw_slot, db):
			return null
	for raw_link in hotbar_raw:
		if not (raw_link is Dictionary):
			return null
		var link: Dictionary = raw_link
		var container_id: String = str(link.get("container", ""))
		var slot_index: int = int(link.get("index", -1))
		if container_id not in ["", "hand_right", "hand_left", "chest", "belt", "backpack"]:
			return null
		if container_id.is_empty():
			if slot_index != -1:
				return null
			continue
		if slot_index < 0:
			return null
		if (container_id == "hand_right" or container_id == "hand_left") and slot_index != 0:
			return null
		if container_id == "chest" and slot_index >= InventoryComponent.CHEST_SIZE:
			return null
		if container_id == "belt" and slot_index >= InventoryComponent.BELT_SIZE:
			return null
		if container_id == "backpack" and slot_index >= (backpack_raw as Array).size():
			return null

	var temp_inventory := InventoryComponent.new()
	temp_inventory.backpack_equip_slot = SaveManager.deserialize_slot(snapshot.get("backpack_equip", {}))
	var backpack_capacity: int = temp_inventory.get_backpack_capacity()
	if (backpack_raw as Array).size() != backpack_capacity:
		temp_inventory.free()
		return null
	temp_inventory.backpack_slots = SaveManager.deserialize_slot_array(backpack_raw, backpack_capacity)
	temp_inventory.chest_slots = SaveManager.deserialize_slot_array(chest_raw, InventoryComponent.CHEST_SIZE)
	temp_inventory.belt_slots = SaveManager.deserialize_slot_array(belt_raw, InventoryComponent.BELT_SIZE)
	temp_inventory.hand_right_slot = SaveManager.deserialize_slot(snapshot.get("hand_right", {}))
	temp_inventory.hand_left_slot = SaveManager.deserialize_slot(snapshot.get("hand_left", {}))
	temp_inventory.ore_canister_slot = SaveManager.deserialize_slot(snapshot.get("ore_canister", {}))
	temp_inventory.slag_canister_slot = SaveManager.deserialize_slot(snapshot.get("slag_canister", {}))
	temp_inventory.o2_tank_slot = SaveManager.deserialize_slot(snapshot.get("o2_tank", {}))
	temp_inventory.battery_slot = SaveManager.deserialize_slot(snapshot.get("battery", {}))
	return temp_inventory


func _is_valid_network_death_slot(raw_slot: Variant, db: Node, depth: int = 0) -> bool:
	if not (raw_slot is Dictionary) or depth > 3:
		return false
	var slot: Dictionary = raw_slot
	if slot.is_empty():
		return true
	if slot.size() != 3 or not (slot.get("item", null) is Dictionary):
		return false
	var item_payload: Dictionary = slot["item"]
	if item_payload.size() > 16 or typeof(slot.get("count", null)) != TYPE_INT:
		return false
	var item_id: String = str(item_payload.get("id", ""))
	if item_id.is_empty() or item_id.length() > 96:
		return false
	var item: ItemData = db.call("make_item_data", item_id) as ItemData
	if item == null:
		return false
	var count: int = int(slot.get("count", 0))
	if count < 1 or count > item.max_stack:
		return false
	var meta_raw: Variant = slot.get("meta", {})
	if not (meta_raw is Dictionary) or (meta_raw as Dictionary).size() > 24:
		return false
	var meta: Dictionary = meta_raw
	if meta.has("slots"):
		if not (meta["slots"] is Array) or (meta["slots"] as Array).size() > 64:
			return false
		for inner_slot in meta["slots"]:
			if not _is_valid_network_death_slot(inner_slot, db, depth + 1):
				return false
	if meta.has("ores"):
		if not (meta["ores"] is Dictionary) or (meta["ores"] as Dictionary).size() > 64:
			return false
	return true


func _apply_network_death_world_consequences(death_pos: Vector3, location: int, level: int, inv: InventoryComponent) -> bool:
	if inv == null or save_manager == null:
		return false

	if location == Location.SURFACE:
		if surface_world == null or not is_instance_valid(surface_world):
			return false
		var surface_slots: Array[Dictionary] = _build_zombie_loot(inv, 0.75, false)
		save_manager.add_surface_corpse(death_pos, surface_slots)
		var surface_list: Array = save_manager.get_surface_corpses()
		var corpse_key: String = SaveManager.make_corpse_uid()
		if not surface_list.is_empty() and surface_list.back() is Dictionary:
			corpse_key = str((surface_list.back() as Dictionary).get("spawn_key", corpse_key))
		var surface_corpse := PlayerZombie.new()
		surface_corpse.spawn_key = corpse_key
		surface_corpse.corpse_display_name = "Твой труп"
		surface_world.add_child(surface_corpse)
		surface_corpse.restore_as_corpse(death_pos, 0.0, surface_slots)
		save_manager.add_resonance(1)
		return true

	if location == Location.BASE and level == 0:
		if base_world == null or not is_instance_valid(base_world):
			return false
		var base_slots: Array[Dictionary] = _build_zombie_loot(inv, 1.0, false)
		save_manager.add_base_corpse(death_pos, base_slots)
		var base_list: Array = save_manager.get_base_corpses()
		var corpse_key: String = SaveManager.make_corpse_uid()
		if not base_list.is_empty() and base_list.back() is Dictionary:
			corpse_key = str((base_list.back() as Dictionary).get("spawn_key", corpse_key))
		var base_corpse := PlayerZombie.new()
		base_corpse.spawn_key = corpse_key
		base_corpse.corpse_display_name = "Твой труп"
		base_world.add_child(base_corpse)
		base_corpse.restore_as_corpse(death_pos, 0.0, base_slots)
		return true

	if location == Location.MINE and level > 0 and level == current_level:
		if world_manager == null or not is_instance_valid(world_manager):
			return false
		# Match the single-player order: drop items in hands, then build the loot
		# carried by the new doppelganger using host-side random rolls.
		_spawn_hand_drops(inv, death_pos)
		var keep_ratio: float = randf_range(0.50, 0.75)
		var zombie_slots: Array[Dictionary] = _build_zombie_loot(inv, keep_ratio, false)
		var spawn_pos: Vector3 = death_pos
		var xz := Vector2(spawn_pos.x, spawn_pos.z)
		if xz.length() < 4.0:
			var dir2: Vector2 = xz.normalized() if xz.length() > 0.05 else Vector2(1.0, 0.0)
			spawn_pos = Vector3(dir2.x * 4.5, spawn_pos.y, dir2.y * 4.5)
		if world_manager.has_method("get_floor_height_at"):
			spawn_pos.y = float(world_manager.call("get_floor_height_at", spawn_pos))
		save_manager.add_doppelganger(level, spawn_pos, zombie_slots)
		save_manager.add_resonance(1)
		save_manager.capture_level_entities(level, world_manager)
		return true

	return false


func _on_network_prop_snapshot_requested(peer_id: int) -> void:
	if Net.mode != Net.MODE_HOST or world_manager == null or not is_instance_valid(world_manager):
		Net.send_prop_snapshot(peer_id, [])
		return
	var props: Array = []
	for node in get_tree().get_nodes_in_group("world_pickups"):
		if node is WorldPickup and is_instance_valid(node):
			var pickup: WorldPickup = node as WorldPickup
			if pickup.net_id <= 0 or pickup.item_data == null:
				continue
			props.append({"net_id": pickup.net_id, "item_id": pickup.item_data.id, "count": pickup.count, "meta": pickup.meta_data.duplicate(true), "position": pickup.global_position, "rotation": pickup.global_rotation})
	for node in get_tree().get_nodes_in_group("flares"):
		if node is FlareEntity and is_instance_valid(node):
			var flare: FlareEntity = node as FlareEntity
			if flare.net_id <= 0:
				continue
			props.append({"net_id": flare.net_id, "kind": "flare", "position": flare.global_position, "rotation": flare.global_rotation, "velocity": flare.linear_velocity, "burn_left": flare._time_left, "lit": flare.is_burning})
	for node in get_tree().get_nodes_in_group("dynamite_entities"):
		if node is DynamiteEntity and is_instance_valid(node):
			var dynamite: DynamiteEntity = node as DynamiteEntity
			if dynamite.net_id <= 0 or dynamite._exploded:
				continue
			props.append({"net_id": dynamite.net_id, "kind": "dynamite", "position": dynamite.global_position, "rotation": dynamite.global_rotation, "velocity": dynamite.linear_velocity, "fuse_time": maxf(dynamite._fuse_left, 0.1), "owner_peer_id": dynamite.owner_peer_id})
	Net.send_prop_snapshot(peer_id, props)


func _on_network_prop_snapshot_received(props: Array) -> void:
	if not NetUtil.is_client() or world_manager == null or not is_instance_valid(world_manager):
		return
	for node in get_tree().get_nodes_in_group("world_pickups") + get_tree().get_nodes_in_group("flares") + get_tree().get_nodes_in_group("dynamite_entities"):
		if is_instance_valid(node) and int(node.get("net_id")) > 0:
			node.queue_free()
	for prop in props:
		if prop is Dictionary:
			_on_network_prop_spawn_received(prop as Dictionary)


func _on_network_prop_spawn_received(prop: Dictionary) -> void:
	if not NetUtil.is_client() or world_manager == null or not is_instance_valid(world_manager):
		return
	var kind: String = str(prop.get("kind", "pickup"))
	if kind == "dynamite":
		var dyn := DynamiteEntity.new()
		dyn.net_id = int(prop.get("net_id", 0))
		dyn.fuse_time = clampf(float(prop.get("fuse_time", 2.2)), 0.1, 10.0)
		dyn.owner_peer_id = clampi(int(prop.get("owner_peer_id", 1)), 1, 65535)
		world_manager.add_child(dyn)
		dyn.global_position = prop.get("position", Vector3.ZERO) as Vector3
		dyn.global_rotation = prop.get("rotation", Vector3.ZERO) as Vector3
		dyn.freeze = true
		return
	if kind == "flare":
		var flare := FlareEntity.new()
		flare.net_id = int(prop.get("net_id", 0))
		flare.start_lit = bool(prop.get("lit", true))
		flare.start_burn_left = float(prop.get("burn_left", -1.0))
		world_manager.add_child(flare)
		flare.global_position = prop.get("position", Vector3.ZERO) as Vector3
		flare.global_rotation = prop.get("rotation", Vector3.ZERO) as Vector3
		flare.freeze = true
		return
	var item_id: String = str(prop.get("item_id", ""))
	var db: Node = get_tree().root.get_node_or_null("GameDB")
	if item_id.is_empty() or db == null or not db.has_method("make_item_data"):
		return
	var item: ItemData = db.call("make_item_data", item_id) as ItemData
	if item == null:
		return
	var pickup := WorldPickup.new()
	pickup.net_id = int(prop.get("net_id", 0))
	pickup.item_data = item
	pickup.count = clampi(int(prop.get("count", 1)), 1, 9999)
	pickup.meta_data = prop.get("meta", {}) as Dictionary
	world_manager.add_child(pickup)
	pickup.global_position = prop.get("position", Vector3.ZERO) as Vector3
	pickup.global_rotation = prop.get("rotation", Vector3.ZERO) as Vector3
	pickup.freeze = true


func _on_network_prop_state_received(prop: Dictionary) -> void:
	if not NetUtil.is_client():
		return
	var net_id: int = int(prop.get("net_id", 0))
	for node in get_tree().get_nodes_in_group("world_pickups") + get_tree().get_nodes_in_group("dynamite_entities") + get_tree().get_nodes_in_group("flares"):
		if int(node.get("net_id")) == net_id and node is Node3D:
			var pickup := node as Node3D
			pickup.global_position = prop.get("position", pickup.global_position) as Vector3
			pickup.global_rotation = prop.get("rotation", pickup.global_rotation) as Vector3
			if pickup is WorldPickup and prop.has("count"):
				(pickup as WorldPickup).count = clampi(int(prop.get("count", 1)), 1, 9999)
			if pickup is RigidBody3D:
				var body := pickup as RigidBody3D
				body.linear_velocity = prop.get("velocity", Vector3.ZERO) as Vector3
				# Host owns prop physics. Client replicas stay frozen and are
				# positioned from authoritative snapshots, never locally simulated.
				body.freeze = true
			if pickup is FlareEntity:
				var flare := pickup as FlareEntity
				flare._time_left = maxf(0.0, float(prop.get("burn_left", flare._time_left)))
				var host_lit: bool = bool(prop.get("lit", flare.is_burning))
				if not host_lit and flare.is_burning:
					flare._become_spent_marker(false)
					if world_manager != null and is_instance_valid(world_manager):
						world_manager.register_network_spent_flare(flare)
				else:
					flare.is_burning = true
					FlareVisual.apply_state(flare._flare_rig, true, false, flare._time_left, flare.fade_duration)
					flare._update_flicker()
			return


func _on_network_prop_settled_received(net_id: int, pos: Vector3, rot: Vector3, vel: Vector3) -> void:
	_on_network_prop_state_received({"net_id": net_id, "position": pos, "rotation": rot, "velocity": vel})


func _on_network_dynamite_explosion_received(pos: Vector3, radius: float, rock_color: Color, fx_tier: String) -> void:
	if not NetUtil.is_client() or world_manager == null or not is_instance_valid(world_manager):
		return
	# Clients render only the replicated blast FX; gameplay damage and terrain remain host-authoritative.
	ExplosionFX.spawn(get_parent(), pos, radius, rock_color, Color(1.0, 0.55, 0.15), world_manager, {}, fx_tier)

func _on_network_prop_remove_received(net_id: int) -> void:
	for group_name in ["world_pickups", "dynamite_entities", "flares"]:
		for node in get_tree().get_nodes_in_group(group_name):
			if int(node.get("net_id")) == net_id:
				node.queue_free()


func _get_network_actor_position(peer_id: int) -> Vector3:
	if peer_id == 1 and player != null and is_instance_valid(player):
		return player.global_position
	if network_player_spawner != null:
		var avatars: Dictionary = network_player_spawner.get("avatars_by_peer")
		var avatar: Node3D = avatars.get(peer_id) as Node3D
		if avatar != null and is_instance_valid(avatar):
			var target: Variant = avatar.get("target_position")
			if target is Vector3 and (target as Vector3).is_finite():
				return target as Vector3
			return avatar.global_position
	return Vector3.INF

func _on_network_drop_requested(peer_id: int, item_id: String, count: int, meta: Dictionary, pos: Vector3, velocity: Vector3, request_id: int) -> void:
	if Net.mode != Net.MODE_HOST or world_manager == null or not is_instance_valid(world_manager):
		Net.complete_drop_request(peer_id, request_id, false)
		return
	if item_id.is_empty() or count <= 0 or count > 9999 or meta.size() > 32 \
			or not pos.is_finite() or not velocity.is_finite() or velocity.length() > 20.0:
		Net.complete_drop_request(peer_id, request_id, false)
		return
	var avatar: Node3D = null
	if peer_id == 1:
		avatar = player
	elif network_player_spawner != null:
		var avatars: Dictionary = network_player_spawner.get("avatars_by_peer")
		avatar = avatars.get(peer_id) as Node3D
	if avatar == null or not is_instance_valid(avatar) or _get_network_actor_position(peer_id).distance_to(pos) > 3.2:
		Net.complete_drop_request(peer_id, request_id, false)
		return
	var db: Node = get_tree().root.get_node_or_null("GameDB")
	if db == null or not db.has_method("make_item_data"):
		Net.complete_drop_request(peer_id, request_id, false)
		return
	var item: ItemData = db.call("make_item_data", item_id) as ItemData
	if item == null or not item.can_drop:
		Net.complete_drop_request(peer_id, request_id, false)
		return
	world_manager.spawn_pickup(item, count, pos, velocity, meta)
	Net.complete_drop_request(peer_id, request_id, true)


func _on_network_flare_drop_requested(peer_id: int, pos: Vector3, velocity: Vector3, burn_left: float, lit: bool) -> void:
	if Net.mode != Net.MODE_HOST or world_manager == null or not is_instance_valid(world_manager):
		return
	if not pos.is_finite() or not velocity.is_finite() or velocity.length() > 20.0 or burn_left < -1.0 or burn_left > 300.0:
		return
	var avatar: Node3D = null
	if peer_id == 1:
		avatar = player
	elif network_player_spawner != null:
		var avatars: Dictionary = network_player_spawner.get("avatars_by_peer")
		avatar = avatars.get(peer_id) as Node3D
	if avatar == null or not is_instance_valid(avatar) or _get_network_actor_position(peer_id).distance_to(pos) > 3.2:
		return
	world_manager.spawn_flare(pos, velocity, burn_left, lit)


func _find_world_pickup_by_net_id(net_id: int) -> WorldPickup:
	if net_id <= 0:
		return null
	for node in get_tree().get_nodes_in_group("world_pickups"):
		if node is WorldPickup and int(node.get("net_id")) == net_id:
			return node as WorldPickup
	return null


func _on_network_pickup_requested(peer_id: int, net_id: int, request_id: int) -> void:
	if Net.mode != Net.MODE_HOST or world_manager == null or not is_instance_valid(world_manager):
		Net.complete_pickup_request(peer_id, request_id, false)
		return
	var avatar: Node3D = player if peer_id == 1 else null
	if peer_id != 1 and network_player_spawner != null:
		var avatars: Dictionary = network_player_spawner.get("avatars_by_peer")
		avatar = avatars.get(peer_id) as Node3D
	var pickup: WorldPickup = null
	for node in get_tree().get_nodes_in_group("world_pickups"):
		if int(node.get("net_id")) == net_id and node is WorldPickup:
			pickup = node as WorldPickup
			break
	if avatar == null or not is_instance_valid(avatar) or pickup == null or not is_instance_valid(pickup):
		Net.complete_pickup_request(peer_id, request_id, false)
		return
	if _get_network_actor_position(peer_id).distance_to(pickup.global_position) > 3.2:
		Net.complete_pickup_request(peer_id, request_id, false)
		return
	# One live offer per prop prevents two clients from receiving the same stack.
	if _network_pickup_prop_reservations.has(net_id):
		Net.complete_pickup_request(peer_id, request_id, false)
		return
	# Offer the current stack first. The client reports the accepted amount via
	# pickup_commit; the host remains authoritative and only consumes that amount.
	var payload: Dictionary = {"net_id": net_id, "item_id": pickup.item_data.id,
		"count": pickup.count, "meta": pickup.meta_data.duplicate(true)}
	var offer_key: String = "%d:%d" % [peer_id, request_id]
	_network_pickup_offers[offer_key] = {"net_id": net_id, "offered_count": pickup.count,
		"created_ms": Time.get_ticks_msec(), "peer_id": peer_id}
	_network_pickup_prop_reservations[net_id] = offer_key
	pickup.network_reserved = true
	Net.complete_pickup_request(peer_id, request_id, true, payload)


func _on_network_pickup_commit_received(peer_id: int, request_id: int, accepted_count: int) -> void:
	if Net.mode != Net.MODE_HOST or world_manager == null or not is_instance_valid(world_manager):
		return
	# The pending offer is keyed by peer/request and resolved against the live prop.
	# Replayed ACKs are harmless because an already-consumed amount is capped at zero.
	var key: String = "%d:%d" % [peer_id, request_id]
	if not _network_pickup_offers.has(key):
		return
	var offer: Dictionary = _network_pickup_offers[key]
	_network_pickup_offers.erase(key)
	var net_id: int = int(offer.get("net_id", 0))
	if str(_network_pickup_prop_reservations.get(net_id, "")) == key:
		_network_pickup_prop_reservations.erase(net_id)
	var pickup: WorldPickup = _find_world_pickup_by_net_id(net_id)
	if pickup != null:
		pickup.network_reserved = false
	if pickup == null or not is_instance_valid(pickup):
		return
	var accepted: int = clampi(accepted_count, 0, int(offer.get("offered_count", 0)))
	if accepted <= 0:
		return
	pickup.count -= accepted
	if pickup.count <= 0:
		pickup.queue_free()
		Net.broadcast_prop_remove(net_id)
	else:
		Net.broadcast_prop_state({"net_id": net_id, "position": pickup.global_position,
			"rotation": pickup.global_rotation, "velocity": pickup.linear_velocity,
			"count": pickup.count})


func _on_network_pickup_result_received(request_id: int, accepted: bool, prop: Dictionary) -> void:
	# Reliable RPC retries or a cached host response must never grant the same
	# offered stack twice on this client.
	if _network_pickup_client_results.has(request_id):
		return
	_network_pickup_client_results[request_id] = true
	_network_pickup_client_result_order.append(request_id)
	while _network_pickup_client_result_order.size() > MAX_PICKUP_CLIENT_RESULT_CACHE:
		_network_pickup_client_results.erase(_network_pickup_client_result_order.pop_front())
	if NetUtil.is_client():
		for node in get_tree().get_nodes_in_group("world_pickups"):
			if node is WorldPickup and int(node.get("pickup_request_id")) == request_id:
				(node as WorldPickup).pickup_request_pending = false
				(node as WorldPickup).pickup_request_id = 0
	if not NetUtil.is_client() or player == null or player.inventory == null:
		return
	if not accepted:
		player.status_message.emit("Не удалось подобрать предмет", 1.5)
		return
	var db: Node = get_tree().root.get_node_or_null("GameDB")
	if db == null or not db.has_method("make_item_data"):
		return
	var item: ItemData = db.call("make_item_data", str(prop.get("item_id", ""))) as ItemData
	if item == null:
		return
	var count: int = clampi(int(prop.get("count", 1)), 1, 9999)
	var leftover: int = player.inventory.add_item(item, count, prop.get("meta", {}) as Dictionary)
	var accepted_count: int = clampi(count - leftover, 0, count)
	Net.commit_pickup(request_id, accepted_count)
	if accepted_count == 0:
		player.status_message.emit("Нет места в рюкзаке!", 1.5)
	elif accepted_count < count:
		player.status_message.emit("Не хватает места: предмет получен частично.", 2.0)
	else:
		player.status_message.emit("Предмет подобран", 1.2)


func _on_network_enemy_spawn_received(net_id: int, enemy_id: String, spawn_key: String,
		position: Vector3, yaw: float) -> void:
	if not NetUtil.is_client() or current_location != Location.MINE or world_manager == null or not is_instance_valid(world_manager):
		return
	world_manager.spawn_network_enemy(net_id, enemy_id, spawn_key, position, yaw)


func _on_network_enemy_despawn_received(net_id: int, reason: String) -> void:
	if not NetUtil.is_client() or current_location != Location.MINE or world_manager == null or not is_instance_valid(world_manager):
		return
	world_manager.remove_network_enemy(net_id, reason)


func _on_network_enemy_snapshot_requested(peer_id: int) -> void:
	if not NetUtil.is_authority() or NetUtil.is_offline():
		return
	var enemies: Array = []
	if current_location == Location.MINE and world_manager != null and is_instance_valid(world_manager):
		enemies = world_manager.get_network_enemy_snapshot()
	Net.send_enemy_snapshot(peer_id, enemies)


func _on_network_enemy_snapshot_received(enemies: Array) -> void:
	if not NetUtil.is_client() or current_location != Location.MINE or world_manager == null or not is_instance_valid(world_manager):
		return
	world_manager.apply_network_enemy_snapshot(enemies)


func _on_network_enemy_states_received(sequence: int, states: Array) -> void:
	if not NetUtil.is_client() or current_location != Location.MINE or world_manager == null or not is_instance_valid(world_manager):
		return
	world_manager.apply_network_enemy_states(sequence, states)


func _on_network_enemy_died_received(net_id: int, enemy_id: String, spawn_key: String,
		death_position: Vector3, yaw: float, dismembered: bool) -> void:
	if not NetUtil.is_client() or current_location != Location.MINE or world_manager == null or not is_instance_valid(world_manager):
		return
	world_manager.apply_network_enemy_death(net_id, enemy_id, spawn_key, death_position, yaw, dismembered)



func _on_network_enemy_damaged_received(net_id: int, amount: float, direction: Vector3,
		hit_position: Vector3, damage_type: int, crit: bool,
		current_health: float, max_health: float) -> void:
	if not NetUtil.is_client() or current_location != Location.MINE or world_manager == null \
			or not is_instance_valid(world_manager):
		return
	world_manager.apply_network_enemy_hit(net_id, amount, direction, hit_position,
		damage_type, crit, current_health, max_health)


func _on_network_noise_requested(peer_id: int, noise_position: Vector3,
		noise_id: String, multiplier: float) -> void:
	if Net.mode != Net.MODE_HOST or current_location != Location.MINE or world_manager == null \
			or not is_instance_valid(world_manager) or NetUtil.in_barrier():
		return
	if NoiseBus.base_radius(noise_id) <= 0.0 or not noise_position.is_finite():
		return
	if network_player_spawner == null:
		return
	var avatars: Dictionary = network_player_spawner.get("avatars_by_peer")
	var avatar: Node3D = avatars.get(peer_id) as Node3D
	if avatar == null or not is_instance_valid(avatar) \
			or not bool(avatar.call("is_network_target_valid")):
		return
	var actor_position: Vector3 = avatar.get("target_position")
	if not _network_combat_vector_is_valid(actor_position):
		return
	var offset: Vector3 = noise_position - actor_position
	if Vector2(offset.x, offset.z).length() > 18.0 or absf(offset.y) > 8.0:
		return
	NoiseBus.emit_authoritative_noise(noise_position, noise_id, multiplier, peer_id)


func _on_network_player_hit_received(integrity_damage: float, breach_chance: float,
		knockback: Vector3, hit_text: String, breach_text: String) -> void:
	if not NetUtil.is_client() or player == null or player.survival == null or player.survival.is_dead:
		return
	var previous_breaches: int = player.survival.breaches
	player.survival.take_suit_hit(integrity_damage, player.survival.roll_breach(breach_chance))
	if player.survival.breaches > previous_breaches:
		player.status_message.emit(breach_text, 2.0)
	else:
		player.status_message.emit(hit_text, 1.5)
	if knockback.length_squared() > 0.0001:
		player.apply_knockback(knockback)


func _on_network_enemy_kill_xp_received(enemy_id: String, xp_reward: int) -> void:
	if not NetUtil.is_client() or player == null or player.stats == null:
		return
	player.stats.add_xp(xp_reward if xp_reward > 0 else 25, "kill:" + enemy_id)


func _on_network_enemy_combat_result_received(request_id: int, accepted: bool, reason: String) -> void:
	if player != null:
		player.handle_network_combat_result(request_id, accepted, reason)


func _on_network_enemy_combat_request_received(peer_id: int, request_id: int,
		attack_type: String, payload: Dictionary) -> void:
	if Net.mode != Net.MODE_HOST or current_location != Location.MINE or world_manager == null \
			or not is_instance_valid(world_manager) or NetUtil.in_barrier():
		Net.complete_enemy_combat_request(peer_id, request_id, false, "world_unavailable")
		return
	if network_player_spawner == null:
		Net.complete_enemy_combat_request(peer_id, request_id, false, "unknown_peer")
		return
	var avatars: Dictionary = network_player_spawner.get("avatars_by_peer")
	var avatar: Node3D = avatars.get(peer_id) as Node3D
	if avatar == null or not is_instance_valid(avatar) or bool(avatar.get("is_network_dead")) \
			or not bool(avatar.get("has_network_pose")) or Net.confirmed_death_peers.has(peer_id):
		Net.complete_enemy_combat_request(peer_id, request_id, false, "actor_unavailable")
		return

	var actor_position: Vector3 = avatar.get("target_position")
	var actor_yaw: float = float(avatar.get("target_yaw"))
	var equipped_tool: int = int(avatar.get("target_equipped_tool"))
	if not _network_combat_vector_is_valid(actor_position) or not is_finite(actor_yaw):
		Net.complete_enemy_combat_request(peer_id, request_id, false, "invalid_actor")
		return
	var expected_tool: int = -1
	match attack_type:
		"laser": expected_tool = PlayerModelRig.EquippedTool.PISTOL
		"melee": expected_tool = PlayerModelRig.EquippedTool.PICKAXE
		"flame": expected_tool = PlayerModelRig.EquippedTool.FLAMETHROWER
		"dynamite": expected_tool = PlayerModelRig.EquippedTool.ITEM
		_: expected_tool = -1
	if expected_tool < 0 or equipped_tool != expected_tool:
		Net.complete_enemy_combat_request(peer_id, request_id, false, "tool_mismatch")
		return

	var minimum_interval_ms: int = 700
	match attack_type:
		"melee": minimum_interval_ms = 500
		"flame": minimum_interval_ms = 90
		"dynamite": minimum_interval_ms = 1200
	var rate_key: String = "%d:%s" % [peer_id, attack_type]
	var now_ms: int = Time.get_ticks_msec()
	var previous_ms: int = int(_network_combat_rate_ms.get(rate_key, -1000000))
	if now_ms - previous_ms < minimum_interval_ms:
		Net.complete_enemy_combat_request(peer_id, request_id, false, "cooldown")
		return
	_network_combat_rate_ms[rate_key] = now_ms

	var actor_forward := Vector3(-sin(actor_yaw), 0.0, -cos(actor_yaw)).normalized()
	var accepted: bool = true
	match attack_type:
		"laser":
			var direction_raw: Variant = payload.get("direction", null)
			var origin_raw: Variant = payload.get("origin", null)
			var requested_net_id: int = int(payload.get("target_net_id", 0))
			if not (direction_raw is Vector3) or not _network_combat_vector_is_valid(direction_raw) \
					or not (origin_raw is Vector3) or not _network_combat_vector_is_valid(origin_raw) \
					or requested_net_id < 0 or (origin_raw as Vector3).distance_to(actor_position) > 2.5:
				accepted = false
			else:
				var laser_direction: Vector3 = (direction_raw as Vector3).normalized()
				var laser_flat_direction := Vector3(laser_direction.x, 0.0, laser_direction.z).normalized()
				if laser_flat_direction.length_squared() < 0.001 or actor_forward.dot(laser_flat_direction) < cos(deg_to_rad(85.0)):
					accepted = false
				else:
					var laser_origin: Vector3 = origin_raw
					var laser_query := PhysicsRayQueryParameters3D.create(laser_origin, laser_origin + laser_direction * 45.0, 1 | 2 | 16)
					var laser_hit: Dictionary = get_world_3d().direct_space_state.intersect_ray(laser_query)
					if not laser_hit.is_empty():
						var laser_enemy := laser_hit.get("collider") as EnemyBase
						if laser_enemy != null and laser_enemy.net_id > 0 and not laser_enemy.is_dead() \
								and (requested_net_id == 0 or laser_enemy.net_id == requested_net_id):
							laser_enemy.last_attacker_peer_id = peer_id
							var laser_db: Node = get_node_or_null("/root/GameDB")
							var laser_damage: float = 5.0
							if laser_db != null:
								laser_damage = float(laser_db.get_weapon("laser_pistol").get("damage", laser_damage))
							laser_enemy.take_laser_hit(laser_damage, laser_direction, laser_hit.get("position", laser_enemy.global_position), false)
		"melee":
			var melee_range: float = 1.85
			var melee_angle: float = 50.0
			var melee_damage: float = 8.0
			var melee_knockback: float = 4.2
			var melee_db: Node = get_node_or_null("/root/GameDB")
			if melee_db != null:
				var melee_cfg: Dictionary = melee_db.get_weapon("pickaxe_hatchet")
				melee_range = float(melee_cfg.get("range", melee_range))
				melee_angle = float(melee_cfg.get("arc_half_angle_deg", melee_angle))
				melee_damage = float(melee_cfg.get("damage", melee_damage))
				melee_knockback = float(melee_cfg.get("knockback", melee_knockback))
			var melee_cos_limit: float = cos(deg_to_rad(melee_angle))
			for node in get_tree().get_nodes_in_group("enemies"):
				var melee_enemy := node as EnemyBase
				if melee_enemy == null or melee_enemy.net_id <= 0 or melee_enemy.is_dead():
					continue
				var melee_to_enemy: Vector3 = melee_enemy.global_position - actor_position
				melee_to_enemy.y = 0.0
				var melee_distance: float = melee_to_enemy.length()
				if melee_distance < 0.05 or melee_distance > melee_range or actor_forward.dot(melee_to_enemy / melee_distance) < melee_cos_limit:
					continue
				if not _network_combat_has_los(actor_position + Vector3.UP * 0.7,
						melee_enemy.global_position + Vector3.UP * melee_enemy.center_offset):
					continue
				melee_enemy.last_attacker_peer_id = peer_id
				melee_enemy.take_damage(melee_damage, melee_to_enemy.normalized(), melee_enemy.global_position, HealthComponent.DamageType.MELEE)
				melee_enemy.apply_knockback(melee_to_enemy.normalized() * melee_knockback)
		"flame":
			var flame_range: float = 5.5
			var flame_angle: float = 15.0
			var flame_dps: float = 3.0
			var burn_duration: float = 3.5
			var burn_dps: float = 4.0
			var flame_db: Node = get_node_or_null("/root/GameDB")
			if flame_db != null:
				var flame_cfg: Dictionary = flame_db.get_weapon("flamethrower")
				flame_range = float(flame_cfg.get("range", flame_range))
				flame_angle = float(flame_cfg.get("half_angle_deg", flame_angle))
				flame_dps = float(flame_cfg.get("dps", flame_dps))
				burn_duration = float(flame_cfg.get("burn_duration", burn_duration))
				burn_dps = float(flame_cfg.get("burn_dps", burn_dps))
			var flame_cos_limit: float = cos(deg_to_rad(flame_angle))
			for node in get_tree().get_nodes_in_group("enemies"):
				var flame_enemy := node as EnemyBase
				if flame_enemy == null or flame_enemy.net_id <= 0 or flame_enemy.is_dead():
					continue
				var flame_to_enemy: Vector3 = flame_enemy.global_position - actor_position
				flame_to_enemy.y = 0.0
				var flame_distance: float = flame_to_enemy.length()
				if flame_distance < 0.05 or flame_distance > flame_range or actor_forward.dot(flame_to_enemy / flame_distance) < flame_cos_limit:
					continue
				if not _network_combat_has_los(actor_position + Vector3.UP * 0.65,
						flame_enemy.global_position + Vector3.UP * flame_enemy.center_offset):
					continue
				flame_enemy.last_attacker_peer_id = peer_id
				flame_enemy.take_damage(flame_dps * 0.10, Vector3.ZERO, flame_enemy.global_position, HealthComponent.DamageType.FIRE)
				flame_enemy.apply_burn(burn_duration, burn_dps)
		"dynamite":
			var aim_raw: Variant = payload.get("aim_position", null)
			if not (aim_raw is Vector3) or not _network_combat_vector_is_valid(aim_raw):
				accepted = false
			else:
				var aim_position: Vector3 = aim_raw
				var dynamite_spawn_pos: Vector3 = actor_position + actor_forward * 0.65 + Vector3.UP * 0.45
				var dynamite_to_target: Vector3 = aim_position - dynamite_spawn_pos
				dynamite_to_target.y = 0.0
				var dynamite_direction: Vector3 = dynamite_to_target.normalized() if dynamite_to_target.length_squared() > 0.0001 else actor_forward
				if dynamite_direction.length_squared() < 0.001 or actor_forward.dot(dynamite_direction) < cos(deg_to_rad(85.0)):
					accepted = false
				else:
					var dynamite_distance: float = clampf(dynamite_to_target.length(), 0.8, 6.4)
					var dynamite_db: Node = get_node_or_null("/root/GameDB")
					var heavy_k: float = 0.22
					if dynamite_db != null:
						heavy_k = float(dynamite_db.get_rpg_section("throw_ballistics").get("heavy_arc_factor", 0.22))
					var gravity: float = float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8))
					var ratio: float = clampf(dynamite_distance / 6.4, 0.0, 1.0)
					var vertical_speed: float = lerpf(1.4, 4.0, ratio) * clampf(1.0 / (1.0 + 0.5 * heavy_k), 0.55, 1.0)
					var drop_height: float = maxf(dynamite_spawn_pos.y - 0.15, 0.0)
					var flight_time: float = (vertical_speed + sqrt(vertical_speed * vertical_speed + 2.0 * gravity * drop_height)) / maxf(gravity, 0.1)
					var horizontal_speed: float = (dynamite_distance / maxf(flight_time, 0.1)) * (1.0 + flight_time * 0.35)
					world_manager.spawn_dynamite(dynamite_spawn_pos, dynamite_direction * horizontal_speed + Vector3.UP * vertical_speed, peer_id)
	if not accepted:
		Net.complete_enemy_combat_request(peer_id, request_id, false, "invalid_payload")
		return
	Net.complete_enemy_combat_request(peer_id, request_id, true, "ok")


func _network_combat_vector_is_valid(value: Variant) -> bool:
	if not (value is Vector3):
		return false
	var v: Vector3 = value
	return is_finite(v.x) and is_finite(v.y) and is_finite(v.z) \
		and absf(v.x) <= 100000.0 and absf(v.y) <= 100000.0 and absf(v.z) <= 100000.0


func _network_combat_has_los(from_pos: Vector3, to_pos: Vector3) -> bool:
	var query := PhysicsRayQueryParameters3D.create(from_pos, to_pos, 1 | 2)
	return get_world_3d().direct_space_state.intersect_ray(query).is_empty()


func _on_network_player_death_confirmed(peer_id: int, death_pos: Vector3, location: int, level: int) -> void:
	# A stale confirmation for a different location must not affect any avatar.
	if current_location != location or current_level != level:
		return
	var local_peer_id: int = 1 if Net.mode == Net.MODE_HOST else multiplayer.get_unique_id()
	if peer_id != local_peer_id:
		if network_player_spawner != null:
			network_player_spawner.call("mark_remote_player_dead", peer_id, death_pos)
		return
	_death_report_pending = false
	if _is_player_dead:
		return
	_is_player_dead = true
	_pending_death_pos = death_pos
	_set_gameplay_active(false)
	if death_screen:
		death_screen.show_death(current_level, true)


func _on_network_player_death_owner_committed(peer_id: int) -> void:
	var local_peer_id: int = 1 if Net.mode == Net.MODE_HOST else multiplayer.get_unique_id()
	if peer_id != local_peer_id or player == null or player.inventory == null:
		return
	player.inventory.clear_all_slots()
	_grant_respawn_kit(player.inventory)
	if player.survival:
		if current_location == Location.SURFACE:
			player.survival.set_environment(SuitSurvivalComponent.EnvKind.BASE_HUB, 0.0)
		else:
			player.survival.safe_zone = true
		player.survival.reset_suit()


func _on_network_player_death_report_rejected(peer_id: int, reason: String) -> void:
	var local_peer_id: int = 1 if Net.mode == Net.MODE_HOST else multiplayer.get_unique_id()
	if peer_id != local_peer_id:
		return
	_death_report_pending = false
	push_warning("Хост отклонил сообщение о смерти: %s" % reason)


func _finalize_mine_death(death_pos: Vector3) -> void:
	if player == null or player.inventory == null:
		return
	var lvl: int = current_level
	var inv: InventoryComponent = player.inventory

	if current_location == Location.SURFACE:
		var surf_slots: Array[Dictionary] = _build_zombie_loot(inv, 0.75, false)
		var corpse_key: String = SaveManager.make_corpse_uid()
		save_manager.add_surface_corpse(death_pos, surf_slots)
		var surf_list: Array = save_manager.get_surface_corpses()
		if not surf_list.is_empty() and surf_list.back() is Dictionary:
			corpse_key = str((surf_list.back() as Dictionary).get("spawn_key", corpse_key))
		if surface_world and is_instance_valid(surface_world):
			var surf_corpse := PlayerZombie.new()
			surf_corpse.spawn_key = corpse_key
			surf_corpse.corpse_display_name = "Твой труп"
			surface_world.add_child(surf_corpse)
			surf_corpse.restore_as_corpse(death_pos, 0.0, surf_slots)
		save_manager.add_resonance(1)
		inv.clear_all_slots()
		_grant_respawn_kit(inv)
		player.revive_player()
		if player.survival:
			player.survival.set_environment(SuitSurvivalComponent.EnvKind.BASE_HUB, 0.0)
			player.survival.reset_suit()
		return

	if lvl == 0:
		var base_slots: Array[Dictionary] = _build_zombie_loot(inv, 1.0, false)
		var base_key: String = SaveManager.make_corpse_uid()
		save_manager.add_base_corpse(death_pos, base_slots)
		var base_list: Array = save_manager.get_base_corpses()
		if not base_list.is_empty() and base_list.back() is Dictionary:
			base_key = str((base_list.back() as Dictionary).get("spawn_key", base_key))
		if base_world and is_instance_valid(base_world):
			var base_corpse := PlayerZombie.new()
			base_corpse.spawn_key = base_key
			base_corpse.corpse_display_name = "Твой труп"
			base_world.add_child(base_corpse)
			base_corpse.restore_as_corpse(death_pos, 0.0, base_slots)
		inv.clear_all_slots()
		_grant_respawn_kit(inv)
		player.revive_player()
		if player.survival:
			player.survival.safe_zone = true
			player.survival.reset_suit()
		return

	# Смерть в шахте (lvl > 0):
	# 1. Предметы из рук падают на землю рядом с точкой смерти.
	_spawn_hand_drops(inv, death_pos)

	# 2. Собираем лут для нового двойника. Старых двойников не удаляем и не архивируем — их может быть много.
	var keep_ratio: float = randf_range(0.50, 0.75)
	var zombie_slots: Array[Dictionary] = _build_zombie_loot(inv, keep_ratio, false)

	# 3. Очищаем инвентарь, выдаём аварийный минимум и воскрешаем костюм.
	inv.clear_all_slots()
	_grant_respawn_kit(inv)
	player.revive_player()
	if player.survival:
		player.survival.safe_zone = true
		player.survival.reset_suit()

	# Если умер прямо на лифте (< 4 м от центра), смещаем спавн на 4.5 м от центра.
	var spawn_pos: Vector3 = death_pos
	var xz := Vector2(spawn_pos.x, spawn_pos.z)
	if xz.length() < 4.0:
		var dir2: Vector2 = xz.normalized() if xz.length() > 0.05 else Vector2(1.0, 0.0)
		spawn_pos = Vector3(dir2.x * 4.5, spawn_pos.y, dir2.y * 4.5)
	if world_manager and is_instance_valid(world_manager) and world_manager.has_method("get_floor_height_at"):
		spawn_pos.y = float(world_manager.call("get_floor_height_at", spawn_pos))

	# 4. Добавляем нового двойника к списку живых двойников на уровне и сохраняем сущности уровня.
	save_manager.add_doppelganger(lvl, spawn_pos, zombie_slots)
	save_manager.add_resonance(1)
	if world_manager and is_instance_valid(world_manager):
		save_manager.capture_level_entities(lvl, world_manager)


func _grant_respawn_kit(inv: InventoryComponent) -> void:
	if inv == null:
		return
	var db: Node = get_node_or_null("/root/GameDB")
	if db == null:
		return

	var pickaxe: ItemData = db.call("make_item_data", "pickaxe_hatchet") as ItemData
	if pickaxe != null:
		inv.set_slot_direct("hand_right", 0, {
			"item": pickaxe,
			"count": 1,
			"meta": {"upgrade_lvl": 0},
		})
		inv.set_hotbar_link_ref(0, "hand_right", 0)
		inv.selected_index = 0

	var tank: ItemData = db.call("make_item_data", "o2_tank") as ItemData
	if tank != null:
		inv.set_slot_direct("o2_tank", 0, {
			"item": tank,
			"count": 1,
			"meta": {"charge": tank.max_charge, "max_charge": tank.max_charge},
		})

	inv.inventory_changed.emit()


func _on_death_respawn_requested() -> void:
	if Net.mode != Net.MODE_OFFLINE or not _is_player_dead:
		return
	_is_player_dead = false
	if death_screen:
		death_screen.hide_all()
	_finalize_mine_death(_pending_death_pos)
	_pending_wake_fx = true
	_enter_level_session(0)


func _on_death_main_menu_requested() -> void:
	if Net.mode != Net.MODE_OFFLINE or not _is_player_dead:
		return
	_is_player_dead = false
	if death_screen:
		death_screen.hide_all()
	_finalize_mine_death(_pending_death_pos)
	save_manager.data["current_level"] = 0
	_reset_to_main_menu(true)


func _spawn_hand_drops(inv: InventoryComponent, death_pos: Vector3) -> void:
	if inv == null or world_manager == null or not is_instance_valid(world_manager):
		return
	for cid in ["hand_right", "hand_left"]:
		var sd: Dictionary = inv.get_slot(cid, 0)
		var item: ItemData = sd.get("item") as ItemData
		if item == null:
			continue
		var ang: float = randf() * TAU
		var r: float = randf_range(0.7, 1.4)
		var dir := Vector3(cos(ang), 0.0, sin(ang))
		var pos: Vector3 = death_pos + dir * r + Vector3(0.0, 0.5, 0.0)
		var vel: Vector3 = dir * 1.4 + Vector3(0.0, 1.5, 0.0)
		world_manager.spawn_pickup(
			item,
			int(sd.get("count", 1)),
			pos,
			vel,
			(sd.get("meta", {}) as Dictionary).duplicate(true)
		)
		inv.set_slot_direct(cid, 0, inv._empty_slot())
	inv.inventory_changed.emit()


func _degrade_slot_durability(
	sd: Dictionary,
	min_loss: float = 4.0,
	max_loss: float = 10.0,
	min_ratio: float = 0.25
) -> Dictionary:
	if sd.get("item") == null:
		return sd
	var copy_sd: Dictionary = sd.duplicate(true)
	var meta: Dictionary = (copy_sd.get("meta", {}) as Dictionary).duplicate(true)
	var max_dur: float = maxf(1.0, float(meta.get("max_durability", 100.0)))
	var cur_dur: float = float(meta.get("durability", max_dur))
	var loss: float = randf_range(min_loss, max_loss)
	meta["max_durability"] = max_dur
	meta["durability"] = clampf(cur_dur - loss, max_dur * min_ratio, max_dur)
	copy_sd["meta"] = meta
	return copy_sd


func _build_zombie_loot(inv: InventoryComponent, keep_ratio: float, _include_hands: bool = false) -> Array[Dictionary]:
	if inv == null:
		return PlayerZombie.make_empty_loot_slots(0)
	var bp_cap: int = inv.get_backpack_capacity()
	var slots: Array[Dictionary] = PlayerZombie.make_empty_loot_slots(bp_cap)

	slots[PlayerZombie.SLOT_ORE] = _degrade_slot_durability(_copy_loot_slot(inv.ore_canister_slot), 5.0, 12.0, 0.25)
	slots[PlayerZombie.SLOT_SLAG] = _degrade_slot_durability(_copy_loot_slot(inv.slag_canister_slot), 5.0, 12.0, 0.25)
	slots[PlayerZombie.SLOT_O2] = {"item": null, "count": 0, "meta": {}}
	slots[PlayerZombie.SLOT_BATTERY] = _copy_loot_slot(inv.battery_slot)
	slots[PlayerZombie.SLOT_HAND_RIGHT] = {"item": null, "count": 0, "meta": {}}
	slots[PlayerZombie.SLOT_HAND_LEFT] = {"item": null, "count": 0, "meta": {}}

	var bp_sd: Dictionary = _copy_loot_slot(inv.backpack_equip_slot)
	if bp_sd.get("item") != null:
		var bp_meta: Dictionary = (bp_sd.get("meta", {}) as Dictionary).duplicate(true)
		bp_meta["slots"] = []
		bp_sd["meta"] = bp_meta
		bp_sd = _degrade_slot_durability(bp_sd, 4.0, 10.0, 0.25)
	slots[PlayerZombie.SLOT_BACKPACK_EQUIP] = bp_sd

	var bag_indices: Array[int] = []
	for i in range(mini(InventoryComponent.CHEST_SIZE, inv.chest_slots.size())):
		var idx: int = PlayerZombie.SLOT_CHEST_START + i
		slots[idx] = _copy_loot_slot(inv.chest_slots[i])
		if slots[idx].get("item") != null:
			bag_indices.append(idx)

	for i in range(mini(InventoryComponent.BELT_SIZE, inv.belt_slots.size())):
		var idx: int = PlayerZombie.SLOT_BELT_START + i
		slots[idx] = _copy_loot_slot(inv.belt_slots[i])
		if slots[idx].get("item") != null:
			bag_indices.append(idx)

	for i in range(mini(bp_cap, inv.backpack_slots.size())):
		var idx: int = PlayerZombie.SLOT_BP_START + i
		if idx < slots.size():
			slots[idx] = _copy_loot_slot(inv.backpack_slots[i])
			if slots[idx].get("item") != null:
				bag_indices.append(idx)

	if keep_ratio >= 0.999:
		return slots

	var drop_chance: float = clampf(1.0 - keep_ratio, 0.10, 0.30)
	for idx in bag_indices:
		if randf() < drop_chance:
			slots[idx] = {"item": null, "count": 0, "meta": {}}

	return slots


func _spawn_base_corpses() -> void:
	if base_world == null or not is_instance_valid(base_world) or save_manager == null:
		return
	for c_raw in save_manager.get_base_corpses():
		if typeof(c_raw) != TYPE_DICTIONARY:
			continue
		var cd: Dictionary = c_raw
		var corpse := PlayerZombie.new()
		corpse.spawn_key = str(cd.get("spawn_key", SaveManager.make_corpse_uid()))
		corpse.corpse_display_name = "Твой труп"
		base_world.add_child(corpse)
		var cpos := Vector3(float(cd.get("x", 0.0)), float(cd.get("y", 0.0)), float(cd.get("z", 0.0)))
		var raw_slots: Variant = cd.get("slots", [])
		var slot_count: int = PlayerZombie.SLOT_BP_START
		if raw_slots is Array:
			slot_count = maxi(slot_count, (raw_slots as Array).size())
		var slots: Array[Dictionary] = SaveManager.deserialize_slot_array(raw_slots, slot_count)
		corpse.restore_as_corpse(cpos, float(cd.get("ry", 0.0)), slots)


func _copy_loot_slot(sd: Dictionary) -> Dictionary:
	var item: ItemData = sd.get("item") as ItemData
	if item == null:
		return {"item": null, "count": 0, "meta": {}}
	return {
		"item": item,
		"count": int(sd.get("count", 1)),
		"meta": (sd.get("meta", {}) as Dictionary).duplicate(true),
	}


# ── Зашивание тоннелей и живые двойники ───────────────────────

func _heal_tunnels(level_num: int) -> void:
	var all: Dictionary = save_manager.data.get("world_deltas", {})
	var deltas: Array = all.get(str(level_num), [])
	if deltas.is_empty():
		return
	var resonance: int = save_manager.get_resonance()
	var seed_val: int = level_num * 7919 + int(save_manager.data.get("master_seed", 0)) + resonance * 104729
	var res: Dictionary = TunnelHealer.heal_level_deltas(deltas, resonance, seed_val)
	var healed: int = int(res["healed_count"])
	if healed <= 0:
		return
	all[str(level_num)] = res["deltas"]
	save_manager.data["world_deltas"] = all
	if player:
		player.status_message.emit("Сущность затянула часть старых тоннелей (%d ходов)." % healed, 3.5)


func _spawn_doppelgangers(level_num: int) -> void:
	_live_doppelgangers.clear()
	if world_manager == null or save_manager == null:
		return
	# Doppelgangers are persistent expedition entities: only the authority restores
	# them. Clients receive their visual/network puppet through enemy spawn/snapshot.
	if NetUtil.is_client():
		return
	var list: Array = save_manager.get_doppelgangers_for_level(level_num)
	if list.is_empty():
		return

	var spawned_any: bool = false
	for rec_raw in list:
		if typeof(rec_raw) != TYPE_DICTIONARY:
			continue
		var rec: Dictionary = rec_raw
		var key: String = str(rec.get("spawn_key", SaveManager.make_corpse_uid()))
		if world_manager.has_method("is_spawn_killed") and bool(world_manager.call("is_spawn_killed", key)):
			continue
		var pos := Vector3(float(rec.get("x", 0.0)), float(rec.get("y", 0.0)), float(rec.get("z", 0.0)))
		var z: PlayerZombie = world_manager.spawn_enemy_at(pos, key, "player_zombie") as PlayerZombie
		if z == null:
			continue
		var raw_slots: Variant = rec.get("slots", [])
		var slot_count: int = PlayerZombie.SLOT_BP_START
		if raw_slots is Array:
			slot_count = maxi(slot_count, (raw_slots as Array).size())
		var slots: Array[Dictionary] = SaveManager.deserialize_slot_array(raw_slots, slot_count)
		z.set_carried_loot(slots)
		# Register the restored zombie in the authoritative enemy registry so
		# clients joining/re-entering this level receive it in the enemy snapshot.
		world_manager.call("_publish_enemy_spawn", z)
		if z.has_signal("doppelganger_killed"):
			z.doppelganger_killed.connect(func(_lvl_n: int):
				_on_doppelganger_killed(z, key)
			)
		_live_doppelgangers.append(z)
		spawned_any = true

	if spawned_any and player:
		player.status_message.emit("Маячок костюма ловит сигнал двойников на уровне.", 3.0)


func _on_doppelganger_killed(zombie_node: PlayerZombie, spawn_key: String) -> void:
	if zombie_node != null:
		_live_doppelgangers.erase(zombie_node)
	if save_manager:
		save_manager.remove_doppelganger_by_key(spawn_key)
		save_manager.add_resonance(-1)
		if current_level > 0 and world_manager and is_instance_valid(world_manager):
			save_manager.capture_level_entities(current_level, world_manager)
		save_manager.save_game()
	if player:
		player.status_message.emit("Двойник уничтожен. Резонанс Сущности ослаб.", 3.0)


func _update_beacon() -> void:
	if hotbar == null:
		return
	var nearest: PlayerZombie = null
	var best_dist: float = INF
	var alive: Array[PlayerZombie] = []
	for z in _live_doppelgangers:
		if z == null or not is_instance_valid(z):
			continue
		if z.has_method("is_dead") and bool(z.call("is_dead")):
			continue
		alive.append(z)
		if player != null:
			var d: float = player.global_position.distance_to(z.global_position)
			if d < best_dist:
				best_dist = d
				nearest = z
	_live_doppelgangers = alive
	hotbar.update_beacon(nearest, player)


func _apply_progression() -> void:
	if progression == null:
		return
	if player and player.survival:
		player.survival.bind_progression(progression)
	if base_world != null and is_instance_valid(base_world) and base_world.ore_sorter != null:
		base_world.ore_sorter.sort_speed = progression.get_sorter_speed()


func _on_elevator_unlock_requested() -> void:
	if Net.mode == Net.MODE_CLIENT:
		Net.request_elevator_action("unlock", 0)
		return
	if progression == null or player == null or player.inventory == null:
		return
	var chest: BaseStationsImpl.BaseChest = base_world.chest if (base_world != null and is_instance_valid(base_world)) else null
	if not progression.unlock_next_level(player.inventory, chest):
		player.status_message.emit("Недостаточно ресурсов для пробития бур-лифта.", 2.5)
		return
	save_manager.data["max_unlocked_level"] = progression.max_unlocked_level
	save_manager.save_game()
	selected_mine_level = progression.max_unlocked_level
	player.status_message.emit("Бур-лифт пробит! Открыт уровень -%d." % progression.max_unlocked_level, 3.0)
	_sync_elevator_ui()
	if Net.mode == Net.MODE_HOST:
		Net.broadcast_elevator_state(selected_mine_level, progression.max_unlocked_level)


func _on_world_hover_changed(target: Node, in_range: bool) -> void:
	if target == null or not is_instance_valid(target):
		world_hover_ui.hide_world_hint()
		return
	if target.is_in_group("lootable_corpses"):
		var title: String = str(target.get("corpse_display_name"))
		# Client replicas intentionally keep loot slots empty; contents are host-owned.
		var has_loot: bool = true if NetUtil.is_client() else target.has_any_loot()
		if not has_loot:
			world_hover_ui.show_world_hint(title + " (пусто)", "", "")
		elif in_range:
			world_hover_ui.show_world_hint(title, "ЛКМ — обыскать", "🎒")
		else:
			world_hover_ui.show_world_hint(title, "Подойдите ближе", "")
	elif target.is_in_group("world_pickups"):
		var title: String = target.get_hover_title()
		if in_range:
			world_hover_ui.show_world_hint(title, "ЛКМ — подобрать", "✋")
		else:
			world_hover_ui.show_world_hint(title, "Подойдите ближе", "")
	elif target.is_in_group("base_stations"):
		var title: String = target.get_hover_title() if target.has_method("get_hover_title") else str(target.get("display_name"))
		if in_range:
			world_hover_ui.show_world_hint(title, "ЛКМ — использовать", "⚙")
		else:
			world_hover_ui.show_world_hint(title, "Подойдите ближе", "")


# ── Окна осмотра: своё окно на каждый предмет, открытые не закрываются ──

func _open_inspect(slot_data: Dictionary) -> void:
	var item: ItemData = slot_data.get("item") as ItemData
	if item == null or ui_layer == null:
		return
	for w in inspect_windows:
		if is_instance_valid(w) and w.get_inspected_item_id() == item.id:
			w.inspect_slot(slot_data)
			inspect_window = w
			return
	while inspect_windows.size() >= MAX_INSPECT_WINDOWS:
		var oldest: ItemInspectWindowUI = inspect_windows.pop_front()
		if is_instance_valid(oldest):
			oldest.close_window()
			oldest.queue_free()
	_create_inspect_window().inspect_slot(slot_data)


func _create_inspect_window() -> ItemInspectWindowUI:
	var slot: int = 0
	while slot < MAX_INSPECT_WINDOWS:
		var wid: String = _inspect_window_id(slot)
		var busy: bool = false
		for w in inspect_windows:
			if is_instance_valid(w) and w.window_id == wid:
				busy = true
				break
		if not busy:
			break
		slot += 1
	var win := ItemInspectWindowUI.new()
	win.name = "ItemInspectWindowUI"
	win.window_id = _inspect_window_id(slot)
	win.cascade_index = slot
	ui_layer.add_child(win)
	if window_stack != null:
		win.window_opened.connect(window_stack.register_opened.bind(win))
		win.window_closed.connect(window_stack.register_closed.bind(win))
	win.window_closed.connect(func(): inspect_windows.erase(win))
	inspect_windows.append(win)
	inspect_window = win
	return win


func _inspect_window_id(slot: int) -> String:
	return "item_inspect" if slot == 0 else "item_inspect_%d" % (slot + 1)


func _take_slot_from_loot_owner(owner: Node, slot_idx: int) -> void:
	if player == null or player.inventory == null:
		return
	var sd: Dictionary = owner.get_loot_slot(slot_idx)
	var item: ItemData = sd.get("item") as ItemData
	if item == null:
		return
	var cnt: int = int(sd.get("count", 1))
	var rem: int = player.inventory.add_item(item, cnt, (sd.get("meta", {}) as Dictionary).duplicate(true))
	if rem <= 0:
		owner.set_loot_slot(slot_idx, player.inventory._empty_slot())
	elif rem < cnt:
		sd["count"] = rem
		owner.set_loot_slot(slot_idx, sd)


func _on_context_menu_action(action_id: int, ctx: Dictionary) -> void:
	if tooltip_ui:
		tooltip_ui.hide_tooltip()
	if player == null or player.inventory == null:
		return
	var container_id: String = str(ctx.get("container_id", ""))
	var slot_idx: int = int(ctx.get("slot_index", -1))
	var slot_data: Dictionary = ctx.get("slot_data", {})

	match action_id:
		ItemContextMenuUI.ActionId.INSPECT:
			_open_inspect(slot_data)
		ItemContextMenuUI.ActionId.TAKE_LOOT:
			var loot_owner: Node = ctx.get("loot_owner") as Node
			if humanoid_loot_window != null and humanoid_loot_window.visible \
					and loot_owner != null and loot_owner == humanoid_loot_window.current_corpse:
				humanoid_loot_window.take_single_slot(slot_idx)
			elif loot_owner != null and is_instance_valid(loot_owner) and loot_owner.has_method("get_loot_slot"):
				_take_slot_from_loot_owner(loot_owner, slot_idx)
			elif loot_window:
				loot_window.take_single_slot(slot_idx)
		ItemContextMenuUI.ActionId.EAT_DRINK, ItemContextMenuUI.ActionId.USE:
			if player.has_method("use_slot_item"):
				player.use_slot_item(container_id, slot_idx)
		ItemContextMenuUI.ActionId.EQUIP:
			var tc: String = container_id
			var ti: int = slot_idx
			if tc == "hotbar":
				var t: Dictionary = player.inventory.get_hotbar_target(slot_idx)
				tc = str(t["container"]); ti = int(t["index"])
			if not tc.is_empty():
				player.inventory.quick_swap_equipment_from(tc, ti)
		ItemContextMenuUI.ActionId.UNEQUIP:
			if player.inventory.has_method("unequip_to_backpack"):
				player.inventory.unequip_to_backpack(container_id)
		ItemContextMenuUI.ActionId.DROP:
			if player.has_method("drop_specific_slot"):
				player.drop_specific_slot(container_id, slot_idx)
		ItemContextMenuUI.ActionId.CLEAR_HOTBAR:
			player.inventory.clear_hotbar_link(slot_idx)
		ItemContextMenuUI.ActionId.UNLOAD:
			var uc: String = container_id
			var ui: int = slot_idx
			if uc == "hotbar":
				var tu: Dictionary = player.inventory.get_hotbar_target(slot_idx)
				uc = str(tu["container"]); ui = int(tu["index"])
			if not uc.is_empty():
				var res: Dictionary = player.inventory.unload_weapon_ref(uc, ui)
				player.status_message.emit(str(res.get("msg", "")), 1.6)


func _reset_network_brush_session_state() -> void:
	_network_brush_rate_ms.clear()
	_network_brush_applied_ops.clear()
	_network_brush_applied_order.clear()
	_network_pickaxe_ore_accum.clear()
	if player != null:
		player.reset_network_brush_session()


func _on_network_brush_session_started(_mode: int) -> void:
	_reset_network_brush_session_state()


func _on_network_brush_session_ended() -> void:
	_reset_network_brush_session_state()


# T-41: only the host validates and applies shared terrain operations.
func _on_network_brush_request_received(peer_id: int, request_id: int, operation: Dictionary) -> void:
	if Net.mode != Net.MODE_HOST or world_manager == null or current_level <= 0 \
			or current_location != Location.MINE or _is_transitioning or NetUtil.in_barrier():
		Net.reject_brush_request(peer_id, request_id, "world_unavailable", operation)
		return
	if player == null or operation.is_empty() or operation.size() > 16:
		Net.reject_brush_request(peer_id, request_id, "invalid_payload", operation)
		return

	var actor_position: Vector3 = Vector3.ZERO
	var equipped_tool: int = PlayerModelRig.EquippedTool.NONE
	var actor_yaw: float = 0.0
	var actor_dead: bool = false
	if peer_id == 1:
		actor_position = player.global_position
		actor_yaw = player.get_visual_yaw()
		equipped_tool = int(player.call("_resolve_equipped_tool"))
		actor_dead = player.is_dead
	else:
		if network_player_spawner == null:
			Net.reject_brush_request(peer_id, request_id, "unknown_peer", operation)
			return
		var avatars: Dictionary = network_player_spawner.get("avatars_by_peer")
		var avatar: Node3D = avatars.get(peer_id) as Node3D
		if avatar == null or not is_instance_valid(avatar):
			Net.reject_brush_request(peer_id, request_id, "unknown_peer", operation)
			return
		actor_position = avatar.get("target_position")
		actor_yaw = float(avatar.get("target_yaw"))
		equipped_tool = int(avatar.get("target_equipped_tool"))
		actor_dead = bool(avatar.get("is_network_dead"))
	if not is_finite(actor_position.x) or not is_finite(actor_position.y) \
			or not is_finite(actor_position.z) or not is_finite(actor_yaw):
		Net.reject_brush_request(peer_id, request_id, "invalid_area", operation)
		return
	if actor_dead:
		Net.reject_brush_request(peer_id, request_id, "dead", operation)
		return

	if typeof(operation.get("pos")) != TYPE_VECTOR3:
		Net.reject_brush_request(peer_id, request_id, "invalid_area", operation)
		return
	var pos: Vector3 = operation["pos"]
	var radius: float = float(operation.get("radius", 0.0))
	var strength: float = float(operation.get("strength", 0.0))
	if not is_finite(pos.x) or not is_finite(pos.y) or not is_finite(pos.z) \
			or absf(pos.x) > 100000.0 or absf(pos.z) > 100000.0 \
			or not is_finite(radius) or not is_finite(strength):
		Net.reject_brush_request(peer_id, request_id, "invalid_area", operation)
		return

	var kind: String = str(operation.get("kind", ""))
	var now_ms: int = Time.get_ticks_msec()
	var rate_key: String = "%d:%s" % [peer_id, kind]
	var minimum_interval_ms: int = 1200 if kind == "explosion" else (80 if kind in ["drill", "slag"] else 350)
	var previous_ms: int = int(_network_brush_rate_ms.get(rate_key, -1000000))
	if now_ms - previous_ms < minimum_interval_ms:
		Net.reject_brush_request(peer_id, request_id, "rate_limited", operation)
		return
	_network_brush_rate_ms[rate_key] = now_ms

	var actor_distance: float = Vector2(actor_position.x - pos.x, actor_position.z - pos.z).length()
	var expected_radius: float = 0.0
	var max_distance: float = 0.0
	var material_whitelist: Array = []
	var mode_material: int = -1
	var can_rock: bool = true
	var can_ore: bool = true
	var ore_strength_mult: float = 1.0
	var duration: float = float(operation.get("duration", 0.0))
	var slot_index: int = int(operation.get("slot_index", -1))
	var battery_cost: float = 0.0
	var durability_cost: float = 0.0
	var slag_cost: float = 0.0
	var upgrade_lvl: int = -1
	var push_dir: Vector3 = Vector3.FORWARD

	match kind:
		"explosion":
			if equipped_tool != PlayerModelRig.EquippedTool.ITEM:
				Net.reject_brush_request(peer_id, request_id, "tool_mismatch", operation)
				return
			var dynamite_cfg: Dictionary = GameDB.get_weapon("dynamite")
			expected_radius = float(dynamite_cfg.get("blast_radius", 3.2))
			var expected_strength: float = -float(dynamite_cfg.get("blast_strength", 340.0))
			max_distance = 10.0
			if radius != expected_radius or not is_equal_approx(strength, expected_strength) \
					or actor_distance > max_distance:
				Net.reject_brush_request(peer_id, request_id, "invalid_explosion", operation)
				return
		"drill":
			if equipped_tool != PlayerModelRig.EquippedTool.DRILL:
				Net.reject_brush_request(peer_id, request_id, "tool_mismatch", operation)
				return
			expected_radius = player.dig_radius
			max_distance = player.dig_range + expected_radius + 0.85
			if duration < 0.03 or duration > 0.15 or strength >= 0.0 \
					or absf(strength) > player.dig_strength * duration * 6.0:
				Net.reject_brush_request(peer_id, request_id, "invalid_area", operation)
				return
			if typeof(operation.get("can_rock")) != TYPE_BOOL or typeof(operation.get("can_ore")) != TYPE_BOOL:
				Net.reject_brush_request(peer_id, request_id, "invalid_payload", operation)
				return
			can_rock = bool(operation.get("can_rock"))
			can_ore = bool(operation.get("can_ore"))
			if not can_rock and not can_ore:
				Net.reject_brush_request(peer_id, request_id, "invalid_cost", operation)
				return
			battery_cost = float(operation.get("battery_cost", -1.0))
			durability_cost = float(operation.get("durability_cost", -1.0))
			if not is_finite(battery_cost) or battery_cost < 0.0 \
					or battery_cost > player._dig_battery_per_sec * duration * 10.0 \
					or not is_equal_approx(durability_cost, 0.275 * duration):
				Net.reject_brush_request(peer_id, request_id, "invalid_cost", operation)
				return
			if slot_index < 0 or slot_index >= InventoryComponent.HOTBAR_SIZE:
				Net.reject_brush_request(peer_id, request_id, "invalid_payload", operation)
				return
		"pickaxe":
			if equipped_tool != PlayerModelRig.EquippedTool.PICKAXE:
				Net.reject_brush_request(peer_id, request_id, "tool_mismatch", operation)
				return
			expected_radius = player._pickaxe_dig_radius
			max_distance = player._pickaxe_dig_range + 0.85
			var actor_forward_2d := Vector2(-sin(actor_yaw), -cos(actor_yaw))
			var target_direction_2d := Vector2(pos.x - actor_position.x, pos.z - actor_position.z).normalized()
			if actor_forward_2d.dot(target_direction_2d) < cos(deg_to_rad(player._pickaxe_arc_deg)):
				Net.reject_brush_request(peer_id, request_id, "out_of_range", operation)
				return
			push_dir = Vector3(sin(actor_yaw), 0.0, cos(actor_yaw))
			if strength >= 0.0 or absf(strength) > player._pickaxe_dig_strength * 2.0:
				Net.reject_brush_request(peer_id, request_id, "invalid_area", operation)
				return
			upgrade_lvl = int(operation.get("upgrade_lvl", -1))
			if upgrade_lvl < 0 or upgrade_lvl > 4:
				Net.reject_brush_request(peer_id, request_id, "invalid_payload", operation)
				return
			material_whitelist = InventoryComponent.get_pickaxe_allowed_materials(upgrade_lvl)
			ore_strength_mult = player._pickaxe_ore_dig_mult
			durability_cost = float(operation.get("durability_cost", -1.0))
			if not is_equal_approx(durability_cost, 1.8) or slot_index < 0 \
					or slot_index >= InventoryComponent.HOTBAR_SIZE:
				Net.reject_brush_request(peer_id, request_id, "invalid_cost", operation)
				return
		"slag":
			expected_radius = player.slag_radius
			max_distance = player.dig_range + expected_radius + 2.0
			if duration < 0.03 or duration > 0.15 or strength <= 0.0 \
					or strength > player.slag_strength * duration * 1.10:
				Net.reject_brush_request(peer_id, request_id, "invalid_area", operation)
				return
			slag_cost = float(operation.get("slag_cost", -1.0))
			if not is_finite(slag_cost) or not is_equal_approx(slag_cost, duration * player.slag_dump_speed):
				Net.reject_brush_request(peer_id, request_id, "invalid_cost", operation)
				return
			if actor_distance < player.slag_min_distance or actor_distance > max_distance:
				Net.reject_brush_request(peer_id, request_id, "out_of_range", operation)
				return
			mode_material = ChunkData.MaterialType.SLAG
		_:
			Net.reject_brush_request(peer_id, request_id, "invalid_payload", operation)
			return

	if not is_equal_approx(radius, expected_radius) or actor_distance > max_distance:
		Net.reject_brush_request(peer_id, request_id, "out_of_range", operation)
		return
	var center_chunk := Vector2i(
		floori(pos.x / float(ChunkData.CHUNK_SIZE)),
		floori(pos.z / float(ChunkData.CHUNK_SIZE))
	)
	if not world_manager.active_chunks.has(center_chunk):
		Net.reject_brush_request(peer_id, request_id, "invalid_area", operation)
		return

	var op_id: int = Net.next_brush_op_id()
	if op_id <= 0:
		Net.reject_brush_request(peer_id, request_id, "world_unavailable", operation)
		return
	var op_seed: int = world_manager.make_brush_op_seed(op_id)
	var result: Dictionary = world_manager.apply_brush(
		pos, expected_radius, strength, mode_material, can_rock, can_ore,
		true, -1.0, material_whitelist, ore_strength_mult, op_seed
	)

	var ore_drops: Array = []
	if kind == "pickaxe":
		var peer_accum: Dictionary = (_network_pickaxe_ore_accum.get(peer_id, {}) as Dictionary).duplicate(true)
		var collected: Dictionary = result.get("ore_collected", {}) as Dictionary
		for raw_mat in collected.keys():
			var mat_id: int = int(raw_mat)
			var drop_threshold: float = maxf(player._pickaxe_ore_drop_threshold, 1.0)
			var accumulated: float = float(peer_accum.get(mat_id, 0.0)) + float(collected[raw_mat])
			var drop_count: int = floori(accumulated / drop_threshold)
			if drop_count > 0:
				var emitted_count: int = mini(drop_count, 8)
				ore_drops.append({"mat_id": mat_id, "count": emitted_count})
				accumulated -= float(emitted_count) * drop_threshold
			peer_accum[mat_id] = accumulated
		_network_pickaxe_ore_accum[peer_id] = peer_accum

	var commit: Dictionary = {
		"op_id": op_id,
		"kind": kind,
		"pos": pos,
		"radius": expected_radius,
		"strength": strength,
		"mode_material": mode_material,
		"can_rock": can_rock,
		"can_ore": can_ore,
		"material_whitelist": material_whitelist,
		"ore_strength_mult": ore_strength_mult,
		"op_seed": op_seed,
		"chunk_versions": result.get("chunk_versions", {}),
		"rock_removed": float(result.get("rock_removed", 0.0)),
		"ore_collected": result.get("ore_collected", {}),
		"blocked_rock": bool(result.get("blocked_rock", false)),
		"blocked_ore": bool(result.get("blocked_ore", false)),
		"hit_hard_rock": bool(result.get("hit_hard_rock", false)),
		"hit_material": int(result.get("hit_material", ChunkData.MaterialType.EMPTY)),
		"ore_drops": ore_drops,
		"push_dir": push_dir,
		"slot_index": slot_index,
		"battery_cost": battery_cost,
		"durability_cost": durability_cost,
		"stamina_cost": player._pickaxe_stamina_cost if kind == "pickaxe" else 0.0,
		"slag_cost": slag_cost,
		"upgrade_lvl": upgrade_lvl
	}
	Net.complete_brush_request(peer_id, request_id, commit)


func _on_network_brush_commit_received(commit: Dictionary) -> void:
	if commit.is_empty() or world_manager == null or current_level <= 0 or current_location != Location.MINE:
		return
	var op_id: int = int(commit.get("op_id", 0))
	if op_id <= 0 or _network_brush_applied_ops.has(op_id):
		return
	_network_brush_applied_ops[op_id] = true
	_network_brush_applied_order.append(op_id)
	while _network_brush_applied_order.size() > 512:
		var old_op: int = _network_brush_applied_order.pop_front()
		_network_brush_applied_ops.erase(old_op)

	if Net.mode == Net.MODE_CLIENT:
		if typeof(commit.get("pos")) != TYPE_VECTOR3:
			return
		var pos: Vector3 = commit["pos"]
		var material_whitelist: Array = commit.get("material_whitelist", []) as Array
		var local_result: Dictionary = world_manager.apply_brush(
			pos, float(commit.get("radius", 0.0)), float(commit.get("strength", 0.0)),
			int(commit.get("mode_material", -1)), bool(commit.get("can_rock", true)),
			bool(commit.get("can_ore", true)), false, -1.0, material_whitelist,
			float(commit.get("ore_strength_mult", 1.0)), int(commit.get("op_seed", -1))
		)
		var local_versions: Dictionary = local_result.get("chunk_versions", {}) as Dictionary
		var host_versions: Dictionary = commit.get("chunk_versions", {}) as Dictionary
		if not _brush_chunk_versions_match(local_versions, host_versions):
			push_warning("T-41: brush chunk_version mismatch for op_id=%d; chunk snapshot resync is T-43" % op_id)

	# The host creates and replicates ore pickups. Clients only apply the terrain
	# commit; spawning these locally would create non-authoritative duplicate props.
	if Net.mode != Net.MODE_CLIENT:
		var ore_drops: Array = commit.get("ore_drops", []) as Array
		var drop_pos: Vector3 = commit.get("pos", Vector3.ZERO) as Vector3
		var push_dir: Vector3 = commit.get("push_dir", Vector3.FORWARD) as Vector3
		for raw_drop in ore_drops:
			if typeof(raw_drop) != TYPE_DICTIONARY:
				continue
			var drop: Dictionary = raw_drop
			var mat_id: int = int(drop.get("mat_id", -1))
			var count: int = clampi(int(drop.get("count", 0)), 0, 8)
			if not ChunkData.is_ore(mat_id):
				continue
			for _i in range(count):
				world_manager.spawn_ore_chip_pickup(drop_pos, mat_id, push_dir)

	var requester_peer: int = int(commit.get("requester_peer_id", -1))
	if requester_peer == Net.get_local_peer_id() and player != null:
		player.apply_network_brush_commit(commit)


func _brush_chunk_versions_match(local_versions: Dictionary, host_versions: Dictionary) -> bool:
	if local_versions.size() != host_versions.size():
		return false
	for key in host_versions.keys():
		if int(local_versions.get(key, -1)) != int(host_versions[key]):
			return false
	return true


func _on_network_brush_rejected(request_id: int, reason: String, _operation: Dictionary) -> void:
	if player != null:
		player.handle_network_brush_rejected(request_id, reason)


func _on_network_handshake_succeeded(peer_id: int) -> void:
	if network_player_spawner == null or player == null:
		return
	# Пока создаём аватар в стартовой зоне рядом с локальным игроком.
	# Точную позицию и движение подключим отдельным этапом репликации.
	var spawn_pos: Vector3 = player.global_position + Vector3(2.0, 0.0, 0.0)
	network_player_spawner.call("spawn_remote_avatar", peer_id, spawn_pos, 0.0)



func _on_network_elevator_action_requested(_peer_id: int, action: String, value: int) -> void:
	if Net.mode != Net.MODE_HOST:
		return
	match action:
		"step":
			_on_elevator_step_requested(clampi(value, -1, 1))
		"unlock":
			_on_elevator_unlock_requested()
		"descend":
			_on_elevator_descend_requested(clampi(value, 1, SaveManager.MAX_MINE_LEVEL))
		"return":
			_on_return_to_base_requested()
	Net.broadcast_elevator_state(selected_mine_level, progression.max_unlocked_level if progression != null else 1)

func _on_network_elevator_state_received(selected_level: int, max_unlocked_level: int) -> void:
	selected_mine_level = clampi(selected_level, 1, SaveManager.MAX_MINE_LEVEL)
	if progression != null:
		progression.max_unlocked_level = clampi(max_unlocked_level, 1, SaveManager.MAX_MINE_LEVEL)
	if base_world != null and is_instance_valid(base_world) and base_world.elevator_pad != null:
		base_world.elevator_pad.selected_level = selected_mine_level
	_sync_elevator_ui()

func _on_network_base_chest_transaction_result_received(_request_id: int, accepted: bool, snapshot: Dictionary, _revision: int, _reason: String) -> void:
	if accepted:
		_on_network_base_chest_snapshot_received(snapshot)


func _on_network_base_chest_snapshot_received(snapshot: Dictionary) -> void:
	if base_world == null or base_world.chest == null:
		return
	_applying_network_chest_snapshot = true
	base_world.chest.load_save_data(snapshot)
	_applying_network_chest_snapshot = false

func _on_network_base_chest_transaction_requested(peer_id: int, operation: Dictionary, request_id: int) -> void:
	if Net.mode != Net.MODE_HOST or base_world == null or base_world.chest == null:
		return
	var accepted := false
	var reason := "invalid_operation"
	# Suppress per-slot chest signals while applying one atomic host transaction.
	_applying_network_chest_snapshot = true
	# Client requests a single item from a chest slot. Host removes it from canonical state.
	if str(operation.get("type", "")) in ["chest_withdraw_one", "chest_withdraw"]:
		var expected_revision := int(operation.get("revision", -1))
		var slot_idx := int(operation.get("slot", -1))
		if expected_revision != _base_chest_revision:
			reason = "stale_revision"
		elif slot_idx < 0 or slot_idx >= 24:
			reason = "slot_out_of_range"
		else:
			var withdraw_sd: Dictionary = base_world.chest.get_loot_slot(slot_idx)
			if withdraw_sd.get("item") == null or int(withdraw_sd.get("count", 0)) <= 0:
				reason = "empty_source"
			else:
				var requested_count := 1 if str(operation.get("type", "")) == "chest_withdraw_one" else int(operation.get("count", 0))
				var available_count := int(withdraw_sd.get("count", 0))
				if requested_count <= 0 or requested_count > available_count:
					reason = "invalid_count"
				else:
					var withdraw_count := available_count - requested_count
					withdraw_sd["count"] = withdraw_count
					base_world.chest.set_loot_slot(slot_idx, {"item": null, "count": 0, "meta": {}} if withdraw_count <= 0 else withdraw_sd)
					accepted = true
	# Initial supported operation: move/swap/merge between two authoritative
	# slots in the shared chest. Client submits indices, never item contents.
	elif str(operation.get("type", "")) == "chest_slot_move":
		var expected_revision := int(operation.get("revision", -1))
		var from_idx := int(operation.get("from", -1))
		var to_idx := int(operation.get("to", -1))
		if expected_revision != _base_chest_revision:
			reason = "stale_revision"
		elif from_idx < 0 or from_idx >= 24 or to_idx < 0 or to_idx >= 24 or from_idx == to_idx:
			reason = "slot_out_of_range"
		else:
			var src: Dictionary = base_world.chest.get_loot_slot(from_idx)
			var dst: Dictionary = base_world.chest.get_loot_slot(to_idx)
			var src_item: ItemData = src.get("item") as ItemData
			var dst_item: ItemData = dst.get("item") as ItemData
			if src_item == null or int(src.get("count", 0)) <= 0:
				reason = "empty_source"
			elif dst_item != null and src_item.id == dst_item.id and src_item.max_stack > 1 and src.get("meta", {}).is_empty() and dst.get("meta", {}).is_empty():
				var space := src_item.max_stack - int(dst.get("count", 0))
				if space > 0:
					var moved := mini(int(src.get("count", 0)), space)
					var next_src := src.duplicate(true)
					var next_dst := dst.duplicate(true)
					next_src["count"] = int(src.get("count", 0)) - moved
					next_dst["count"] = int(dst.get("count", 0)) + moved
					base_world.chest.set_loot_slot(from_idx, {"item": null, "count": 0, "meta": {}} if int(next_src["count"]) <= 0 else next_src)
					base_world.chest.set_loot_slot(to_idx, next_dst)
					accepted = true
			else:
				if dst_item == null or dst_item.max_stack <= 1 or base_world.chest.can_accept_loot_slot(from_idx, dst_item):
					base_world.chest.set_loot_slot(from_idx, dst)
					base_world.chest.set_loot_slot(to_idx, src)
					accepted = true
				else:
					reason = "destination_rejected_item"
	_applying_network_chest_snapshot = false
	if accepted:
		_base_chest_revision += 1
	var snapshot: Dictionary = base_world.chest.get_save_data()
	if accepted:
		Net.broadcast_base_chest_snapshot(snapshot, _base_chest_revision)
	Net.send_base_chest_transaction_result(peer_id, request_id, accepted, snapshot, _base_chest_revision, "ok" if accepted else reason)


func _on_network_base_chest_change_requested(_peer_id: int, _snapshot: Dictionary, _expected_revision: int, request_id: int) -> void:
	if Net.mode != Net.MODE_HOST or base_world == null or base_world.chest == null:
		return
	# Security boundary: clients must never submit a complete chest snapshot as
	# authority. This legacy endpoint is deliberately reject-only; the new
	# operation endpoint will validate individual moves and update host state.
	Net.reject_base_chest_transaction(request_id)
	Net.broadcast_base_chest_snapshot(base_world.chest.get_save_data(), _base_chest_revision)

func _on_base_chest_changed() -> void:
	if _applying_network_chest_snapshot or not Net.handshake_complete or base_world == null or base_world.chest == null:
		return
	var snapshot: Dictionary = base_world.chest.get_save_data()
	if Net.mode == Net.MODE_HOST:
		_base_chest_revision += 1
		Net.broadcast_base_chest_snapshot(snapshot, _base_chest_revision)
	elif Net.mode == Net.MODE_CLIENT:
		Net.request_base_chest_change(snapshot, _base_chest_revision)

func _on_network_player_pose_received(peer_id: int, world_position: Vector3, yaw: float, flashlight_on: bool, moving: bool, equipped_tool: int) -> void:
	if network_player_spawner != null and peer_id != multiplayer.get_unique_id():
		network_player_spawner.call("update_remote_pose", peer_id, world_position, yaw, flashlight_on, moving, equipped_tool)

func _on_network_peer_left(peer_id: int) -> void:
	_network_pickaxe_ore_accum.erase(peer_id)
	# Release pickup offers only when their requesting peer disconnects.
	var pickup_offer_prefix: String = "%d:" % peer_id
	for pickup_offer_key in _network_pickup_offers.keys():
		if not str(pickup_offer_key).begins_with(pickup_offer_prefix):
			continue
		var pickup_offer: Dictionary = _network_pickup_offers[pickup_offer_key]
		var pickup_net_id: int = int(pickup_offer.get("net_id", 0))
		if str(_network_pickup_prop_reservations.get(pickup_net_id, "")) == str(pickup_offer_key):
			_network_pickup_prop_reservations.erase(pickup_net_id)
		var reserved_pickup: WorldPickup = _find_world_pickup_by_net_id(pickup_net_id)
		if reserved_pickup != null:
			reserved_pickup.network_reserved = false
		_network_pickup_offers.erase(pickup_offer_key)
	var offer_prefix: String = "%d:" % peer_id
	for offer_key in _network_corpse_pending_offers.keys():
		if str(offer_key).begins_with(offer_prefix):
			var offer: Dictionary = _network_corpse_pending_offers[offer_key]
			var reservation_key: String = "%s:%d" % [str(offer.get("corpse_key", "")), int(offer.get("slot", -1))]
			_network_corpse_slot_reservations.erase(reservation_key)
			_network_corpse_pending_offers.erase(offer_key)
	var rate_prefix: String = "%d:" % peer_id
	for raw_key in _network_combat_rate_ms.keys():
		if str(raw_key).begins_with(rate_prefix):
			_network_combat_rate_ms.erase(raw_key)
	for rate_key in _network_brush_rate_ms.keys():
		if str(rate_key).begins_with("%d:" % peer_id):
			_network_brush_rate_ms.erase(rate_key)
	if network_player_spawner != null:
		network_player_spawner.call("despawn_remote_avatar", peer_id)


func _on_network_session_ended() -> void:
	if save_manager != null:
		save_manager.write_enabled = true
	_network_combat_rate_ms.clear()
	_network_pickup_offers.clear()
	_network_pickup_prop_reservations.clear()
	_network_pickup_client_results.clear()
	_network_pickup_client_result_order.clear()
	_network_corpse_pending_offers.clear()
	_network_corpse_slot_reservations.clear()
	_network_corpse_client_grants.clear()
	_network_corpse_client_grant_order.clear()
	_network_corpse_client_pending_items.clear()
	_network_corpse_client_processed_results.clear()
	_network_corpse_client_processed_order.clear()
	_network_corpse_client_snapshots.clear()
	if network_corpse_loot_window != null:
		network_corpse_loot_window.close_window()
	if network_player_spawner != null:
		network_player_spawner.call("clear_remote_avatars")
