extends Node3D
const NETWORK_SUIT_PROGRESS = preload("res://scripts/networking/network_suit_progress.gd")
const GraphicsSettings = preload("res://scripts/ui/graphics_settings.gd")

const MineTrace = preload("res://scripts/world/mine_s0_trace.gd")

const RESOURCE_PAYMENT = preload("res://scripts/base/resource_payment.gd")
# Координатор сессий: держит UI, SaveManager и ровно одну активную локацию.
# База и шахта — раздельные сцены; при переходе старая выгружается целиком.

const BASE_SCENE: PackedScene = preload("res://scenes/base.tscn")
const MINE_SCENE: PackedScene = preload("res://scenes/mine_level.tscn")
const CLIENT_CHEST_RECOVERY = preload("res://scripts/save/client_chest_inventory_recovery.gd")

var players: Dictionary = {}
var network_player_spawner: Node = null
var _network_pose_timer: float = 0.0
const DOPPEL_BEACON_INTERVAL: float = 0.5
const DOPPEL_BEACON_TIMEOUT_MS: int = 3000
var _doppel_beacon_timer: float = 0.0
var _remote_doppel_beacon: Vector3 = Vector3.INF
var _remote_doppel_beacon_level: int = 0
var _remote_doppel_beacon_ms: int = 0
var _network_world_props = preload("res://scripts/networking/network_world_props.gd").new()
var _network_pickup_transactions = preload("res://scripts/networking/network_pickup_transactions.gd").new()
var _network_corpse_transactions = preload("res://scripts/networking/network_corpse_transactions.gd").new()
var _network_lifecycle = preload("res://scripts/networking/network_lifecycle.gd").new()
var _network_base_chest = preload("res://scripts/networking/network_base_chest.gd").new()
var _applying_client_chest_recovery: bool = false
var _network_brush_commits = preload("res://scripts/networking/network_brush_commits.gd").new()
var _network_session_events = preload("res://scripts/networking/network_session_events.gd").new()
var _network_elevator_events = preload("res://scripts/networking/network_elevator_events.gd").new()
var _network_noise_events = preload("res://scripts/networking/network_noise_events.gd").new()
var _network_enemy_events = preload("res://scripts/networking/network_enemy_events.gd").new()
var _network_combat_events = preload("res://scripts/networking/network_combat_events.gd").new()
var _network_sound_events = preload("res://scripts/networking/network_sound_events.gd").new()
var _network_player_death_events = preload("res://scripts/networking/network_player_death_events.gd").new()
var _applying_network_transition: bool = false
var _network_transition_token: int = 0
var _raid_ready_dialog: ConfirmationDialog = null
var _raid_pending_token: int = 0
var _applying_network_chest_snapshot: bool = false
var _base_chest_revision: int = 0
var _base_chest_processed_request_ids: Dictionary = {}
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
var ui_layer: CanvasLayer
var world_hover_ui: WorldHoverUI
var character_window: CharacterWindowUI
var hotbar: HotbarUI
var notification_feed: NotificationFeedUI
var top_buff_bar: TopBuffBarUI
var lift_beacon = preload("res://scripts/ui/lift_beacon_ui.gd").new()
var flashlight_hud = preload("res://scripts/ui/flashlight_hud.gd").new()
var icon_baker: ItemIconBaker
var progression: ProgressionManager

var _live_doppelgangers: Array[PlayerZombie] = []
var _previous_level: int = 0
var _session_active: bool = false
var _gameplay_active: bool = false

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
var _network_death_owner_ready: bool = false
var _pending_death_pos: Vector3 = Vector3.ZERO
var _death_respawn_with_tank: bool = true
var _pending_wake_fx: bool = false
var _pending_entity_wake: bool = false
const ENTITY_DIRECTOR = preload("res://scripts/world/entity_director.gd")
var _entity_director := ENTITY_DIRECTOR.new()
const ENTITY_BACKFILL = preload("res://scripts/world/entity_backfill.gd")
const ENTITY_NODES = preload("res://scripts/world/entity_nodes.gd")
const ENTITY_FINALE = preload("res://scripts/world/entity_finale.gd")
const ENTITY_NODE_STATION = preload("res://scripts/world/entity_node_station.gd")
var _entity_node_stations: Dictionary = {}
var _entity_node_check: float = 0.0
var _entity_cargo_clock: float = 0.0
var _entity_cargo_owners: Dictionary = {}
var _entity_trials: Dictionary = {}
var _entity_node_vote: Dictionary = {}
var _entity_node_vote_serial: int = 0
var _entity_node_vote_dialog: ConfirmationDialog
var _entity_node_vote_dialog_id: int = 0
var _entity_second_breath_next_ms: int = 0
var _entity_backfill := ENTITY_BACKFILL.new()
var _entity_fill: Dictionary = {}
var _entity_fill_cooldown: float = 0.0
var _entity_fill_check: float = 0.0
var _entity_possession: Dictionary = {}
var _entity_possession_cooldown: float = 0.0
var _entity_possession_light: float = 0.0
var _entity_flare: FlareEntity
var _entity_flare_elapsed: float = 0.0
var _entity_flare_warning_seconds: float = 0.0
var _entity_flare_rescue: float = 0.0
var _entity_flare_cooldown: float = 0.0
var _entity_gravel_voice: AudioStreamPlayer3D
var _entity_flare_voice: AudioStreamPlayer3D
var _entity_possession_voice: AudioStreamPlayer3D
var _entity_gravel_serial: int = 0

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
var _location_load_generation: int = 0

@onready var player: PlayerController = get_node_or_null("Player") as PlayerController


var talents := preload("res://scripts/player/talent_session.gd").new()


func _ready() -> void:
	add_to_group("entity_noise_listener")
	Net.entity_episode_received.connect(_play_entity_episode)
	Net.entity_fill_received.connect(_apply_remote_entity_fill)
	GraphicsSettings.apply_viewport(get_viewport())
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
	Net.guest_profile_received.connect(_on_guest_profile_received)
	Net.guest_suit_state_received.connect(_on_guest_suit_state_received)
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
	Net.flashlight_pose_received.connect(_apply_remote_flashlight)
	Net.flashlight_flash_requested.connect(_apply_guest_flashlight_flash)
	Net.flashlight_flash_played.connect(_play_remote_flashlight_flash)
	Net.flashlight_validate = _validate_guest_flashlight
	Net.chunk_snapshot_requested.connect(_on_network_chunk_snapshot_requested)
	Net.chunk_snapshot_received.connect(_on_network_chunk_snapshot_received)
	Net.chunk_checksum_requested.connect(_on_network_chunk_checksum_requested)
	Net.chunk_checksum_received.connect(_on_network_chunk_checksum_received)
	Net.conditional_chunk_requested.connect(_on_conditional_chunk_requested)
	Net.conditional_chunk_received.connect(_on_conditional_chunk_received)
	Net.brush_request_received.connect(_on_network_brush_request_received)
	Net.brush_commit_received.connect(_on_network_brush_commit_received)
	Net.brush_rejected.connect(_on_network_brush_rejected)
	Net.session_started.connect(_on_network_brush_session_started)
	Net.session_ended.connect(_on_network_brush_session_ended)
	Net.player_death_report_received.connect(_on_network_player_death_report_received)
	Net.player_death_confirmed.connect(_on_network_player_death_confirmed)
	Net.player_death_owner_committed.connect(_on_network_player_death_owner_committed)
	Net.entity_state_received.connect(_apply_entity_view)
	Net.entity_node_action_requested.connect(_on_entity_node_action)
	Net.entity_node_vote_requested.connect(_show_entity_node_vote)
	Net.entity_node_vote_answered.connect(_answer_entity_node_vote)
	Net.entity_node_vote_closed.connect(_on_entity_node_vote_closed)
	Net.entity_cargo_burned.connect(_on_entity_cargo_burned)
	Net.entity_state_requested.connect(_send_entity_state)
	Net.entity_final_action_requested.connect(_on_entity_final_action)
	Net.player_death_report_rejected.connect(_on_network_player_death_report_rejected)
	Net.enemy_spawn_received.connect(_on_network_enemy_spawn_received)
	Net.enemy_despawn_received.connect(_on_network_enemy_despawn_received)
	Net.enemy_snapshot_requested.connect(_on_network_enemy_snapshot_requested)
	Net.enemy_snapshot_received.connect(_on_network_enemy_snapshot_received)
	Net.enemy_states_received.connect(_on_network_enemy_states_received)
	Net.doppel_beacon_received.connect(_on_network_doppel_beacon_received)
	Net.enemy_damaged_received.connect(_on_network_enemy_damaged_received)
	Net.enemy_died_received.connect(_on_network_enemy_died_received)

	Net.enemy_combat_request_received.connect(_on_network_enemy_combat_request_received)
	Net.enemy_combat_result_received.connect(_on_network_enemy_combat_result_received)
	Net.noise_requested.connect(_on_network_noise_requested)
	Net.sound_event_requested.connect(_on_network_sound_event_requested)
	Net.sound_event_received.connect(_on_network_sound_event_received)
	Net.laser_shot_requested.connect(_on_network_laser_shot_requested)
	Net.laser_shot_received.connect(_on_network_laser_shot_received)
	Net.tool_loop_received.connect(_on_network_tool_loop_received)
	Net.player_hit_received.connect(_on_network_player_hit_received)
	Net.base_chest_snapshot_received.connect(_on_network_base_chest_snapshot_received)
	Net.base_chest_transaction_result_received.connect(_on_network_base_chest_transaction_result_received)
	Net.base_chest_operations_reconciled.connect(_on_network_base_chest_operations_reconciled)
	Net.prepare_client_chest_payment = _prepare_client_chest_payment
	Net.base_chest_change_requested.connect(_on_network_base_chest_change_requested)
	Net.base_chest_transaction_requested.connect(_on_network_base_chest_transaction_requested)
	Net.base_chest_operation_status_requested.connect(_on_network_base_chest_operation_status_requested)
	Net.base_station_snapshot_received.connect(_apply_base_station_snapshot)
	Net.base_station_action_requested.connect(_handle_base_station_action)
	Net.base_construction_requested.connect(_handle_base_construction)
	Net.base_construction_result_received.connect(_on_base_construction_result)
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
	player.survival.buffs_changed.connect(_on_personal_effects_changed)
	lift_beacon.name = "LiftBeaconUI"
	lift_beacon.process_mode = Node.PROCESS_MODE_PAUSABLE
	ui_layer.add_child(lift_beacon)
	flashlight_hud.name = "FlashlightHUD"
	flashlight_hud.process_mode = Node.PROCESS_MODE_PAUSABLE
	ui_layer.add_child(flashlight_hud)
	flashlight_hud.bind_beacon(lift_beacon)

	character_window = CharacterWindowUI.new()
	character_window.name = "CharacterWindowUI"
	ui_layer.add_child(character_window)
	character_window.bind_inventory(inv)
	character_window.oxygen_service_pose = player.get_oxygen_service_pose
	if player.survival:
		character_window.bind_survival(player.survival)
	if player.stats:
		character_window.bind_stats(player.stats)
		add_child(talents)
		talents.setup(self)

	loot_window = LootWindowUI.new()
	loot_window.name = "LootWindowUI"
	ui_layer.add_child(loot_window)
	loot_window.bind_player_inventory(inv)

	humanoid_loot_window = HumanoidLootWindowUI.new()
	humanoid_loot_window.name = "HumanoidLootWindowUI"
	ui_layer.add_child(humanoid_loot_window)
	humanoid_loot_window.bind_player_inventory(inv)
	humanoid_loot_window.recover_lost_module = _recover_lost_suit_module
	network_corpse_loot_window = NetworkCorpseLootWindowUI.new()
	network_corpse_loot_window.name = "NetworkCorpseLootWindowUI"
	ui_layer.add_child(network_corpse_loot_window)

	chest_window = BaseChestWindowUI.new()
	chest_window.name = "BaseChestWindowUI"
	ui_layer.add_child(chest_window)
	chest_window.bind_player_inventory(inv)
	inv.inventory_changed.connect(_schedule_chest_withdrawal_retry)

	sorter_window = OreSorterWindowUI.new()
	sorter_window.name = "OreSorterWindowUI"
	ui_layer.add_child(sorter_window)
	sorter_window.bind_player_inventory(inv)

	workbench_window = WorkbenchWindowUI.new()
	workbench_window.upgrade_purchased.connect(_on_workbench_upgrade_purchased)
	workbench_window.suit_progress_changed.connect(func(): _save_all_state())
	workbench_window.commit_host_craft_payment = _commit_host_craft_payment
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
	build_toggle_btn.text = GameDB.t("HUD_BUILD", "Стройка [B]")
	GameDB.locale_changed.connect(_refresh_build_label)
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
	elevator_panel.position = Vector2(320, 340)
	elevator_panel.step_requested.connect(_on_elevator_step_requested)
	elevator_panel.descend_requested.connect(_on_elevator_descend_requested)
	elevator_panel.return_base_requested.connect(_on_return_to_base_requested)
	elevator_panel.unlock_requested.connect(_on_elevator_unlock_requested)
	elevator_panel.finale_requested.connect(_open_entity_finale)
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
	pause_menu.discard_and_menu_requested.connect(_on_discard_and_menu_requested)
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

	network_corpse_loot_window.window_opened.connect(window_stack.register_opened.bind(network_corpse_loot_window))
	network_corpse_loot_window.window_closed.connect(window_stack.register_closed.bind(network_corpse_loot_window))
	character_window.window_opened.connect(func(): player.is_inventory_open = true)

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
	if not _gameplay_active or notification_feed == null or not is_instance_valid(notification_feed):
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
	_network_corpse_transactions.track_revision(self, corpse, corpse_key)

func _on_network_corpse_loot_changed(corpse_key: String) -> void:
	_network_corpse_transactions.loot_changed(self, corpse_key)

func _find_network_corpse(corpse_key: String) -> Node:
	return _network_corpse_transactions.find_corpse(self, corpse_key)

func _serialize_corpse_loot(corpse: Node) -> Array:
	return _network_corpse_transactions.serialize_loot(self, corpse)

func _on_network_corpse_snapshot_requested(peer_id: int, corpse_key: String, request_id: int) -> void:
	_network_corpse_transactions.handle_snapshot_request(self, peer_id, corpse_key, request_id)

func _on_network_corpse_transaction_requested(peer_id: int, corpse_key: String, operation: Dictionary, expected_revision: int, request_id: int) -> void:
	_network_corpse_transactions.handle_transaction_request(self, peer_id, corpse_key, operation, expected_revision, request_id)

func _on_network_corpse_item_offer_received(corpse_key: String, request_id: int, item_id: String, count: int, meta: Dictionary, revision: int) -> void:
	_network_corpse_transactions.handle_item_offer(self, corpse_key, request_id, item_id, count, meta, revision)

func _on_network_corpse_item_commit_received(peer_id: int, corpse_key: String, request_id: int, accepted_count: int) -> void:
	_network_corpse_transactions.handle_item_commit(self, peer_id, corpse_key, request_id, accepted_count)

func _on_network_corpse_snapshot_received(corpse_key: String, snapshot: Array, revision: int) -> void:
	_network_corpse_transactions.apply_snapshot(self, corpse_key, snapshot, revision)

func _on_network_corpse_transaction_result_received(corpse_key: String, request_id: int, accepted: bool, snapshot: Array, revision: int, reason: String) -> void:
	_network_corpse_transactions.apply_transaction_result(self, corpse_key, request_id, accepted, snapshot, revision, reason)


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
		if corpse.has_method("is_humanoid_corpse") and bool(corpse.call("is_humanoid_corpse")):
			if not character_window.visible:
				character_window.open_window()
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
		if not character_window.visible:
			character_window.open_window()
	else:
		if humanoid_loot_window and humanoid_loot_window.visible:
			humanoid_loot_window.close_window()
		if loot_window:
			loot_window.open_for_corpse(corpse)


func _set_gameplay_active(active: bool) -> void:
	active = active and _session_active
	_gameplay_active = active
	if player:
		# Отключаем и дочерние компоненты, включая выживание и обработку ввода.
		player.process_mode = Node.PROCESS_MODE_INHERIT if active else Node.PROCESS_MODE_DISABLED
		player.visible = active
	if hotbar != null:
		hotbar.set_gameplay_active(active)
		if active:
			_refresh_entity_hud()
	if top_buff_bar != null:
		top_buff_bar.visible = active
		top_buff_bar.process_mode = Node.PROCESS_MODE_INHERIT if active else Node.PROCESS_MODE_DISABLED
	if flashlight_hud != null:
		flashlight_hud.set_active(active)
	if not active and is_instance_valid(lift_beacon):
		lift_beacon.reset_receiver()
	if notification_feed != null:
		notification_feed.visible = active
		notification_feed.process_mode = Node.PROCESS_MODE_INHERIT if active else Node.PROCESS_MODE_DISABLED


const GUEST_PROFILE_INTERVAL: float = 3.0
var _guest_profile_timer: float = 0.0


func _on_personal_effects_changed(_effects: Dictionary) -> void:
	if _session_active and Net.is_client() and not _is_transitioning and not _is_player_dead:
		_checkpoint_client_inventory_at_safe_point()


func _submit_guest_profile() -> void:
	if not _session_active or not Net.is_client() or _death_report_pending or player == null or player.inventory == null \
			or player.stats == null or player.survival == null or (_is_player_dead and not _network_death_owner_ready):
		return
	var world_id: String = Net.client_chest_world_id
	if world_id.is_empty() or save_manager.data.get("world_id", "") != world_id:
		return
	for record: Dictionary in Net.get_unresolved_base_chest_transactions().values():
		if record.get("world_id", world_id) == world_id:
			return
	if not CLIENT_CHEST_RECOVERY.save_inventory_snapshot(save_manager, player.inventory, world_id, player.survival):
		return
	save_manager.capture_player_stats(player.stats)
	save_manager.capture_player_survival(player.survival)
	var profile: Dictionary = {}
	for field: String in SaveManager.PROFILE_FIELDS:
		profile[field] = save_manager.player_profile[field]
	profile["flashlight_equipped"] = save_manager.player_profile.get("flashlight_equipped", {})
	profile["flashlight_owned"] = save_manager.player_profile.get("flashlight_owned", [])
	Net.submit_guest_profile(profile, str(save_manager.player_profile.get("entity_death_id", "")))


func _on_guest_profile_received(world_id: String, uuid: String, profile: Dictionary) -> void:
	if not _session_active or Net.mode != Net.MODE_HOST or save_manager.data.get("world_id", "") != world_id:
		return
	var previous: Dictionary = save_manager.guest_profiles.get(uuid, {})
	var death_receipt := str(previous.get("entity_death_id", ""))
	if str(profile.get("entity_death_id", "")) != death_receipt:
		return
	var confirmed: Dictionary = previous.get("player_stats", {})
	var receipt := str(confirmed.get("last_craft", ""))
	if not receipt.is_empty() and str(profile.get("player_stats", {}).get("last_craft", "")) != receipt:
		return
	profile["player_stats"] = confirmed
	var suit_state := NETWORK_SUIT_PROGRESS.host_state(self, uuid)
	var survival: Dictionary = profile.get_or_add("player_survival", {})
	survival.merge(suit_state, true)
	for peer in Net.connected_peers:
		if Net.talent_uuid(int(peer)) == uuid:
			Net.send_guest_suit_state(int(peer), world_id, suit_state)
			break
	if previous == profile:
		return
	save_manager.guest_profiles[uuid] = profile
	if not save_manager.save_game():
		if previous.is_empty():
			save_manager.guest_profiles.erase(uuid)
		else:
			save_manager.guest_profiles[uuid] = previous


func _on_guest_suit_state_received(state: Dictionary) -> void:
	if not Net.is_client() or player == null or player.survival == null or save_manager == null:
		return
	var canonical := NETWORK_SUIT_PROGRESS.read(state)
	if int(canonical["suit_revision"]) < player.survival.suit_revision:
		return
	if _death_report_pending or (_is_player_dead and not _network_death_owner_ready):
		# The death confirmation commits the inventory and survival together.
		player.survival.apply_network_suit_state(canonical)
		return
	player.survival.apply_network_suit_state(canonical)
	if _session_active:
		CLIENT_CHEST_RECOVERY.save_inventory_snapshot(save_manager, player.inventory, Net.client_chest_world_id, player.survival)
	if is_instance_valid(workbench_window) and workbench_window.visible:
		workbench_window.refresh()


func _checkpoint_client_inventory_at_safe_point() -> void:
	if Net.mode != Net.MODE_CLIENT or _applying_client_chest_recovery or save_manager == null or player == null or player.inventory == null:
		return
	if _death_report_pending or (_is_player_dead and not _network_death_owner_ready):
		return
	var journal: Dictionary = Net.get_unresolved_base_chest_transactions()
	for record_value in journal.values():
		var record: Dictionary = record_value as Dictionary
		var operation: Dictionary = record.get("operation", {})
		if record.get("world_id", Net.client_chest_world_id) == Net.client_chest_world_id \
				and record.get("state", "") == "host_resolved_inventory_pending" \
				and operation.get("type", "") != "chest_withdraw":
			return
	var world_id: String = str(save_manager.data.get("world_id", ""))
	if not world_id.is_empty() and not CLIENT_CHEST_RECOVERY.save_inventory_snapshot(save_manager, player.inventory, world_id, player.survival):
		push_warning("Client chest recovery: guest inventory safe-point checkpoint save failed")


func _save_all_state() -> bool:
	if save_manager == null or save_manager.data.is_empty():
		return false
	if player and player.inventory:
		save_manager.capture_player_inventory(player.inventory)
		_checkpoint_client_inventory_at_safe_point()
	if player and player.stats:
		save_manager.capture_player_stats(player.stats)
	if player and player.survival:
		save_manager.capture_player_survival(player.survival)
	_submit_guest_profile()
	if progression:
		save_manager.capture_progression(progression)
	if base_world and is_instance_valid(base_world):
		save_manager.capture_base_stations(base_world)
		save_manager.capture_base_corpses(base_world)
		# Worlds previously hosted on ENet also recover their durable snapshot
		# when played solo. Keep it current, so it cannot undo a later solo save.
		var world_id := str(save_manager.data.get("world_id", ""))
		if not Net.is_client() and base_world.chest != null and (Net.mode == Net.MODE_HOST or BaseChestTransactionStore.has_valid_state(world_id)):
			var chest_state: Dictionary = base_world.chest.get_save_data()
			var station_states: Dictionary = {}
			for station in base_world.get_all_stations():
				if station != base_world.chest and station.has_method("get_save_data"):
					station_states[station.network_station_key] = station.call("get_save_data")
			chest_state["station_states"] = station_states
			chest_state["built_entries"] = base_world.built_entries.duplicate(true)
			if not BaseChestTransactionStore.save_state(world_id, _base_chest_revision, chest_state, Net._base_chest_host_operation_status):
				push_error("Failed to save authoritative base state")
	if current_location == Location.SURFACE and surface_world and is_instance_valid(surface_world):
		save_manager.capture_surface_corpses(surface_world)
	if current_level > 0 and world_manager and is_instance_valid(world_manager):
		save_manager.capture_level_flares(current_level, world_manager)
		save_manager.capture_level_entities(current_level, world_manager)
	return save_manager.save_game()


func _on_terrain_opened(pos: Vector3, cells: Array[Vector2i]) -> void:
	if current_level > 0 and not Net.is_client():
		_entity_director.cut(pos)
		_entity_backfill.record_cells(cells)


func _on_terrain_modified(pos: Vector3, radius: float, strength: float, mat_id: int, op_seed: int) -> void:
	if current_level <= 0 or Net.mode == Net.MODE_CLIENT:
		return
	save_manager.record_dig_event(current_level, pos, radius, strength, mat_id, op_seed)
	if strength < 0.0 and mat_id == -1 and current_level > 0:
		if not _entity_fill.is_empty() and Vector2(pos.x, pos.z).distance_to(Vector2(_entity_fill.cell)) <= radius + 2.0:
			var cell: Vector2i = _entity_fill.cell
			_finish_entity_tide()
			_entity_fill.clear()
			_entity_fill_cooldown = 20.0
			_emit_entity_episode("ent_backfill_stop", Vector3(cell.x, pos.y, cell.y))
	if world_manager != null and is_instance_valid(world_manager):
		save_manager.capture_level_chunk_versions(current_level, world_manager)


# ─── Escape: база знаний -> пауза -> снятие паузы ─────────────
func _on_escape_pressed() -> void:
	if _is_transitioning or player == null:
		return
	if save_menu != null and save_menu.visible:
		if pause_menu != null and pause_menu.graphics_open():
			pause_menu.close_graphics()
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
		if pause_menu.graphics_open():
			pause_menu.close_graphics()
			return
		_close_pause_menu()
	else:
		_open_pause_menu()


func _open_pause_menu() -> void:
	get_tree().paused = true
	pause_menu.open_pause(current_location != Location.BASE, current_level, current_location == Location.SURFACE, Net.mode == Net.MODE_OFFLINE)


func _close_pause_menu() -> void:
	pause_menu.close_pause()
	get_tree().paused = false


func _reset_to_main_menu(save_current_session: bool) -> void:
	if save_current_session and _session_active:
		_save_all_state()
	_location_load_generation += 1
	_is_transitioning = false
	_set_gameplay_active(false)
	if chest_window != null:
		chest_window.reset_client_requests()
	_session_active = false
	_death_report_pending = false
	_network_death_owner_ready = false
	_pending_entity_wake = false
	_pending_wake_fx = false
	# После выхода из экспедиции сетевые события больше не должны менять мир.
	if save_current_session and Net.mode != Net.MODE_OFFLINE:
		Net.leave_session()
	elif network_player_spawner != null:
		network_player_spawner.call("clear_remote_avatars")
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
	if notification_feed != null:
		notification_feed.clear_feed()
	if loading_screen != null:
		loading_screen.hide_loading()
	if death_screen != null:
		death_screen.hide_all()
	save_menu.refresh_slot_info()
	save_menu.show_main()
	save_menu.visible = true



func _on_main_menu_settings_requested() -> void:
	pause_menu.open_standalone_graphics()


func _on_main_menu_multiplayer_requested() -> void:
	return

func _on_network_status_changed(status: String) -> void:
	_network_session_events.status_changed(self, status)

func _on_network_peer_joined(peer_id: int) -> void:
	_network_session_events.peer_joined(self, peer_id)

func _on_network_host_requested() -> void:
	_network_session_events.host_requested(self)

func _on_network_start_requested() -> void:
	_network_session_events.start_requested(self)

func _on_network_load_requested(slot: String) -> void:
	_network_session_events.load_requested(self, slot)

func _on_shared_expedition_started(_slot: String, seed: int) -> void:
	# The host save slot name is private session metadata, not a local client slot.
	if save_manager != null:
		save_manager.write_enabled = false
	_on_start_new_game("network_guest", seed, false)

func _on_shared_expedition_loaded(shared_data: Dictionary, guest_profile: Dictionary) -> void:
	if save_manager == null or shared_data.is_empty():
		return
	save_manager.data = shared_data.duplicate(true)
	save_manager.player_profile = guest_profile.duplicate(true)
	save_manager.guest_profiles = {}
	save_manager.current_slot = "network_guest"
	save_manager.write_enabled = false
	Net.client_chest_world_id = str(save_manager.data.get("world_id", ""))
	_start_loaded_game(false)
	Net.request_pending_base_chest_status()

func _on_network_session_started(mode: int) -> void:
	_network_session_events.session_started(self, mode)

func _on_network_join_requested(address: String) -> void:
	_network_session_events.join_requested(self, address)


func _on_save_and_menu_requested() -> void:
	_reset_to_main_menu(true)


func _on_discard_and_menu_requested() -> void:
	if not _session_active or _is_transitioning or current_location != Location.MINE or Net.mode != Net.MODE_OFFLINE:
		return
	# Block slot writes throughout synchronous teardown, including indirect callbacks.
	var previous_write_enabled: bool = save_manager.write_enabled
	save_manager.write_enabled = false
	_reset_to_main_menu(false)
	save_manager.write_enabled = previous_write_enabled


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		if _session_active:
			_save_all_state()


func _on_start_new_game(slot: String, shared_seed: int = 0, broadcast_start: bool = true) -> void:
	save_manager.create_new_game(slot, shared_seed)
	if broadcast_start and Net.mode == Net.MODE_HOST and Net.handshake_complete:
		Net.broadcast_expedition_loaded(save_manager.data, save_manager.guest_profiles)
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
	_death_report_pending = false
	_network_death_owner_ready = false
	_pending_entity_wake = false
	var in_raid: bool = int(save_manager.data.get("current_level", 0)) > 0 or save_manager.data.get("current_location", "") == "surface"
	if restore_player_profile:
		if player and player.inventory:
			save_manager.restore_player_inventory(player.inventory)
		if player and player.stats:
			player.stats.load_save_data(save_manager.player_profile.get("player_stats", {}), in_raid)
	else:
		# The local journal and its inventory snapshot must stay paired on reconnect.
		if Net.is_client():
			var checkpoint := CLIENT_CHEST_RECOVERY.load_checkpoint(Net.client_chest_world_id)
			var saved_inventory: Dictionary = checkpoint.get("player_inventory", {})
			var receipt := str(save_manager.player_profile.get("player_stats", {}).get("last_craft", ""))
			var death_receipt := str(save_manager.player_profile.get("entity_death_id", ""))
			if not receipt.is_empty() and not CLIENT_CHEST_RECOVERY.has_applied(checkpoint, receipt):
				# The host committed a craft before the client received its result.
				saved_inventory = {}
			if not death_receipt.is_empty() and not CLIENT_CHEST_RECOVERY.has_applied(checkpoint, death_receipt):
				saved_inventory = {}
			if not saved_inventory.is_empty():
				save_manager.player_profile["player_inventory"] = saved_inventory.duplicate(true)
				var optics: Variant = checkpoint.get("flashlight_profile", {})
				if optics is Dictionary:
					for field: String in ["flashlight_equipped", "flashlight_owned"]:
						if optics.has(field):
							save_manager.player_profile[field] = optics[field]
				var saved_survival: Dictionary = checkpoint.get("player_survival", {})
				if not saved_survival.is_empty():
					save_manager.player_profile["player_survival"] = saved_survival.duplicate(true)
		if player and player.inventory:
			save_manager.restore_player_inventory(player.inventory)
		if player and player.stats:
			player.stats.load_save_data(save_manager.player_profile.get("player_stats", {}), in_raid)
			if Net.is_client() and not player.stats.last_craft.is_empty():
				var journal := CLIENT_CHEST_RECOVERY.load_checkpoint(Net.client_chest_world_id)
				if not CLIENT_CHEST_RECOVERY.has_applied(journal, player.stats.last_craft):
					CLIENT_CHEST_RECOVERY.commit_inventory(save_manager, player.inventory, player.stats.last_craft, Net.client_chest_world_id)
	if progression:
		save_manager.restore_progression(progression)
	_apply_progression()
	if player and player.survival:
		if restore_player_profile or not (save_manager.player_profile.get("player_survival", {}) as Dictionary).is_empty():
			save_manager.restore_player_survival(player.survival)
			if progression != null and not progression.suit_migrated:
				# Keep the old integrity capacity and breach chance for existing saves.
				# Convert purchased tiers into the new branches once.
				var suit := player.survival
				suit.suit_ranks["armor"] = maxi(suit.suit_rank("armor"), mini(4, progression.armor_tier - 1))
				suit.suit_ranks["thermal"] = maxi(suit.suit_rank("thermal"), mini(4, progression.boots_tier - 1))
				progression.boots_tier = 1
				progression.suit_migrated = true
		else:
			player.survival.reset_suit()
	if Net.is_client() and player != null:
		var death_receipt := str(save_manager.player_profile.get("entity_death_id", ""))
		if not death_receipt.is_empty():
			var checkpoint := CLIENT_CHEST_RECOVERY.load_checkpoint(Net.client_chest_world_id)
			if not CLIENT_CHEST_RECOVERY.has_applied(checkpoint, death_receipt):
				CLIENT_CHEST_RECOVERY.commit_inventory(save_manager, player.inventory, death_receipt,
					Net.client_chest_world_id, 0, player.survival)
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
func _enter_level_session(target_level: int, save_before_leave: bool = true, initiator_id: int = 1) -> void:
	var loc: Location = Location.MINE if target_level > 0 else Location.BASE
	_enter_location_session(loc, maxi(0, target_level), save_before_leave, false, initiator_id)


func _enter_location_session(target_loc: Location, target_mine_level: int = 0, save_before_leave: bool = true, initial_session_load: bool = false, initiator_id: int = 1) -> void:
	if _is_transitioning:
		return
	if Net.mode == Net.MODE_CLIENT and not _applying_network_transition and not initial_session_load:
		return
	if Net.mode == Net.MODE_HOST and not _applying_network_transition and not Net.pending_death_peers.is_empty():
		return
	if Net.mode == Net.MODE_HOST and Net.handshake_complete and not _applying_network_transition and not initial_session_load:
		if _session_active:
			_save_all_state()
		var requested_level: int = maxi(1, target_mine_level) if target_loc == Location.MINE else 0
		var transition_seed: int = save_manager.get_level_seed(requested_level) if target_loc == Location.MINE else (save_manager.get_surface_seed() if target_loc == Location.SURFACE else 0)
		var location_snapshot: Dictionary = _build_network_location_snapshot(target_loc, requested_level, transition_seed)
		if Net.raid != null and Net.raid.call("propose_transition", int(target_loc), requested_level, int(current_location), current_level, transition_seed, location_snapshot, initiator_id):
			return
		return
	if save_before_leave and _session_active:
		_save_all_state()
	if not _entity_node_vote.is_empty():
		_close_entity_node_vote(false)
	_is_transitioning = true
	_location_load_generation += 1
	var load_generation: int = _location_load_generation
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
	if load_generation != _location_load_generation:
		return

	_previous_level = current_level
	current_location = target_loc
	current_level = clean_lvl
	talents.enter_area()
	if Net.mode == Net.MODE_HOST:
		Net.set_authoritative_location_state(int(current_location), current_level)
	save_manager.data["current_level"] = current_level
	save_manager.data["current_location"] = "surface" if target_loc == Location.SURFACE else ("mine" if target_loc == Location.MINE else "base")
	if progression:
		save_manager.data["max_unlocked_level"] = progression.max_unlocked_level
	if player:
		player.report_death_without_world = (target_loc != Location.MINE)

	loading_screen.set_progress("Выгрузка предыдущей локации...", 35.0)
	if _applying_network_transition and Net.raid != null:
		Net.raid.call("report_load_progress", _network_transition_token)
	_unload_current_location()
	await get_tree().process_frame
	if load_generation != _location_load_generation:
		return

	match target_loc:
		Location.BASE:
			loading_screen.set_progress("Загрузка базы...", 55.0)
			if _applying_network_transition and Net.raid != null:
				Net.raid.call("report_load_progress", _network_transition_token)
			await get_tree().process_frame
			if load_generation != _location_load_generation:
				return
			_load_base_world()
		Location.SURFACE:
			loading_screen.set_progress("Развёртывание Покрова...", 55.0)
			if _applying_network_transition and Net.raid != null:
				Net.raid.call("report_load_progress", _network_transition_token)
			await get_tree().process_frame
			if load_generation != _location_load_generation:
				return
			_load_surface_world()
		Location.MINE:
			loading_screen.set_progress("Генерация чанков и восстановление мира...", 55.0)
			if _applying_network_transition and Net.raid != null:
				Net.raid.call("report_load_progress", _network_transition_token)
			await get_tree().process_frame
			if load_generation != _location_load_generation:
				return
			await _load_mine_level(current_level, load_generation)
			if load_generation != _location_load_generation:
				return
			if not OS.get_cmdline_user_args().has("--mine-stage-show-off") and DisplayServer.get_name() != "headless":
				await _wait_for_mine_spawn_chunks(load_generation)
				if load_generation != _location_load_generation:
					return

	_save_all_state()
	loading_screen.set_progress("Готово", 95.0)
	if _applying_network_transition and Net.raid != null:
		Net.raid.call("report_load_progress", _network_transition_token)
	await get_tree().process_frame
	if load_generation != _location_load_generation:
		return

	_sync_elevator_ui()
	if _applying_network_transition and Net.raid != null and Net.raid.call("in_barrier"):
		loading_screen.set_progress("Локация загружена. Ожидание команды...", 98.0)
		return
	loading_screen.hide_loading()
	_commit_entity_location()
	_play_entity_wake()
	_set_gameplay_active(true)
	_is_transitioning = false



func _wait_for_mine_spawn_chunks(load_generation: int) -> void:
	if not is_instance_valid(world_manager) or not is_instance_valid(player):
		return
	var world: WorldManager = world_manager
	var focus: Vector2i = world._world_to_chunk(player.global_position)
	var radius: int = mini(1, world.active_radius)
	await get_tree().process_frame
	if load_generation != _location_load_generation or not is_instance_valid(world):
		return
	for z in range(focus.y - radius, focus.y + radius + 1):
		for x in range(focus.x - radius, focus.x + radius + 1):
			var coord := Vector2i(x, z)
			while not world.active_chunks.has(coord):
				await get_tree().process_frame
				if load_generation != _location_load_generation or not is_instance_valid(world):
					return


# T-25: snapshot общей локации формируется только хостом и применяется клиентом до загрузки сцены.
func _build_network_location_snapshot(target_loc: Location, target_level: int, seed: int) -> Dictionary:
	if Net.mode != Net.MODE_HOST or save_manager == null:
		return {}
	var snapshot: Dictionary = {
		"location": int(target_loc),
		"level": target_level,
		"seed": seed,
		"version": 1,
		"entity": _entity_view(),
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
	return snapshot


func _apply_network_location_snapshot(snapshot: Dictionary, target_loc: int, target_level: int, seed: int) -> bool:
	if save_manager == null or snapshot.is_empty():
		return false
	if int(snapshot.get("version", 0)) != 1 or int(snapshot.get("location", -1)) != target_loc or int(snapshot.get("level", -1)) != target_level:
		return false
	if int(snapshot.get("seed", 0)) != seed:
		return false
	var entity_view: Dictionary = snapshot.get("entity", {})
	if entity_view.is_empty():
		return false
	_apply_entity_view(str(save_manager.data.get("world_id", "")), entity_view)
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

func _on_network_raid_proposal_received(token: int, location: int, mine_level_num: int, ready_state: Dictionary) -> void:
	if Net.mode == Net.MODE_OFFLINE or _raid_ready_dialog == null or bool(ready_state.get(Net.get_local_peer_id(), false)):
		return
	_raid_pending_token = token
	_network_transition_token = token
	var label: String = "база"
	if location == Location.SURFACE:
		label = "Покров"
	elif location == Location.MINE:
		label = "шахта, уровень %d" % mine_level_num
	_raid_ready_dialog.dialog_text = "Предложен переход: %s. Готовы начать загрузку?" % label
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
	_commit_entity_location()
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
			_play_entity_wake()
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
	if _session_active:
		_entity_director.clear_wall_reply()
	else:
		_entity_director = ENTITY_DIRECTOR.new()
	_entity_backfill = ENTITY_BACKFILL.new()
	_entity_fill.clear()
	_entity_fill_check = 0.0
	_entity_possession.clear()
	_entity_flare = null
	_entity_flare_elapsed = 0.0
	_entity_flare_rescue = 0.0
	_entity_possession_light = 0.0
	_entity_gravel_voice = null
	_entity_flare_voice = null
	_entity_possession_voice = null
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
		current_scene_root.process_mode = Node.PROCESS_MODE_DISABLED
		current_scene_root.visible = false
		current_scene_root.queue_free()
	current_scene_root = null
	base_world = null
	surface_world = null
	mine_level = null
	mine_return_pad = null
	world_manager = null
	if sound_manager:
		sound_manager.stop_all_3d()
		sound_manager.bind_context(null, player)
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
	# T-60.5.13: recover the latest durable host chest snapshot and its operation
	# journal for this save-world identity before enabling normal chest signals.
	if base_world.chest != null and Net.mode != Net.MODE_CLIENT:
		var durable_chest_state: Dictionary = BaseChestTransactionStore.load_latest(str(save_manager.data.get("world_id", "")))
		if not durable_chest_state.is_empty():
			var durable_buildings: Array = durable_chest_state.get("chest_snapshot", {}).get("built_entries", [])
			for index in range(base_world.built_entries.size(), durable_buildings.size()):
				base_world.spawn_built_entry(durable_buildings[index])
			var saved_stations: Dictionary = durable_chest_state.get("chest_snapshot", {}).get("station_states", {})
			for station in base_world.get_all_stations():
				if saved_stations.has(station.network_station_key) and station.has_method("load_save_data"):
					station.call("load_save_data", saved_stations[station.network_station_key])
			_applying_network_chest_snapshot = true
			base_world.chest.load_save_data(durable_chest_state.get("chest_snapshot", {}))
			_applying_network_chest_snapshot = false
			_base_chest_revision = int(durable_chest_state.get("chest_revision", 0))
			var recovered_journal: Variant = durable_chest_state.get("operation_journal", {})
			if recovered_journal is Dictionary:
				var merged_journal: Dictionary = (recovered_journal as Dictionary).duplicate(true)
				# Preserve durable intents written to the legacy journal immediately
				# before a crash, unless the A/B generation already resolved them.
				for owner_key in Net._base_chest_host_operation_status.keys():
					var legacy_owner_ops: Dictionary = Net._base_chest_host_operation_status.get(owner_key, {})
					var merged_owner_ops: Dictionary = merged_journal.get(owner_key, {}).duplicate(true)
					for operation_key in legacy_owner_ops.keys():
						if not merged_owner_ops.has(operation_key):
							merged_owner_ops[operation_key] = (legacy_owner_ops[operation_key] as Dictionary).duplicate(true)
					merged_journal[owner_key] = merged_owner_ops
				# Any processing record not resolved by the durable generation is a
				# crash-interrupted operation. Never replay it against restored state.
				var recovered_processing: bool = false
				for owner_key in merged_journal.keys():
					var owner_ops: Dictionary = merged_journal.get(owner_key, {}).duplicate(true)
					for operation_key in owner_ops.keys():
						var operation_status: Dictionary = owner_ops.get(operation_key, {})
						if not bool(operation_status.get("resolved", false)):
							operation_status["accepted"] = false
							operation_status["reason"] = "crash_recovery_uncommitted"
							operation_status["revision"] = _base_chest_revision
							operation_status["resolved"] = true
							operation_status["state"] = "rejected"
							owner_ops[operation_key] = operation_status
							recovered_processing = true
							push_warning("Chest recovery: unresolved operation %s marked rejected; not replayed" % operation_key)
					merged_journal[owner_key] = owner_ops
				Net._base_chest_host_operation_status = merged_journal
				if recovered_processing and Net.mode == Net.MODE_HOST:
					if not BaseChestTransactionStore.save_state(str(save_manager.data.get("world_id", "")), _base_chest_revision, base_world.chest.get_save_data(), merged_journal):
						push_error("Chest recovery: failed to persist resolved processing records")
	# If this world has no A/B generation yet, seed it from the ordinary save and
	# recover any legacy processing intents instead of leaving them replayable.
	if base_world.chest != null and Net.mode == Net.MODE_HOST and not BaseChestTransactionStore.has_valid_state(str(save_manager.data.get("world_id", ""))):
		var seed_journal: Dictionary = Net._base_chest_host_operation_status.duplicate(true)
		for owner_key in seed_journal.keys():
			var owner_ops: Dictionary = seed_journal.get(owner_key, {}).duplicate(true)
			for operation_key in owner_ops.keys():
				var operation_status: Dictionary = owner_ops.get(operation_key, {})
				if not bool(operation_status.get("resolved", false)):
					operation_status["accepted"] = false
					operation_status["reason"] = "crash_recovery_uncommitted"
					operation_status["revision"] = _base_chest_revision
					operation_status["resolved"] = true
					operation_status["state"] = "rejected"
					owner_ops[operation_key] = operation_status
					push_warning("Chest recovery: unresolved operation %s marked rejected; not replayed" % operation_key)
			seed_journal[owner_key] = owner_ops
		Net._base_chest_host_operation_status = seed_journal
		if not BaseChestTransactionStore.save_state(str(save_manager.data.get("world_id", "")), _base_chest_revision, base_world.chest.get_save_data(), seed_journal):
			push_error("Chest recovery: failed to seed durable chest state")
	if base_world.chest != null and not base_world.chest.loot_changed.is_connected(_on_base_chest_changed):
		base_world.chest.loot_changed.connect(_on_base_chest_changed)
	_spawn_base_corpses()
	if base_world.resurrection_pod != null and base_world.resurrection_pod.entity_altar != null:
		base_world.resurrection_pod.entity_altar.connect("journal_requested", _open_entity_journal)
	_refresh_entity_seal_visuals()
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
		sound_manager.stop_all_3d()
		sound_manager.bind_context(null, player)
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


func _load_mine_level(level_num: int, load_generation: int) -> void:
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
	if world_manager != null:
		world_manager.flare_progression = progression
	var world: WorldManager = world_manager
	world.stage_enemy_spawns = not NetUtil.is_offline()
	world.enemy_visuals_loading = true
	world_manager.terrain_modified.connect(_on_terrain_modified)
	world_manager.terrain_opened.connect(_on_terrain_opened)
	world_manager.enemy_killed.connect(_on_enemy_killed)
	world_manager.ordinary_mine_enemy_killed.connect(_on_ordinary_mine_enemy_killed)
	mine_return_pad = mine_level.return_pad
	mine_level.return_to_base_requested.connect(_on_return_to_base_requested)

	if _previous_level == 0:
		_heal_tunnels(level_num)
	save_manager.apply_saved_deltas_to_world(level_num, world_manager)
	save_manager.restore_level_flares(level_num, world_manager)

	if sound_manager:
		sound_manager.stop_all_3d()
		sound_manager.bind_context(world_manager, player)

	if player:
		player.world_manager = world_manager
		player.velocity = Vector3.ZERO
		if player.survival:
			player.survival.set_environment(SuitSurvivalComponent.EnvKind.MINE, 1.0)
		player.global_position = mine_level.get_spawn_position()
	if atmosphere:
		atmosphere.apply_level(level_num)
	if player and DisplayServer.get_name() != "headless" and not OS.get_cmdline_user_args().has("--mine-enemy-warmup-off"):
		var camera: Camera3D = player.get_node_or_null("CameraPivot/Camera3D") as Camera3D
		await world.warmup_enemy_visuals(camera, _report_enemy_warmup_progress.bind(load_generation))
		if load_generation != _location_load_generation or not is_instance_valid(world):
			return

	await save_manager.restore_level_entities(level_num, world)
	if load_generation != _location_load_generation or not is_instance_valid(world):
		return
	if not Net.is_client():
		_recover_missing_entity_cargo(level_num)
	await _spawn_doppelgangers(level_num, load_generation)
	if load_generation != _location_load_generation or not is_instance_valid(world):
		return
	world.enemy_visuals_loading = false
	if player:
		var staged: bool = DisplayServer.get_name() != "headless" and not OS.get_cmdline_user_args().has("--mine-stage-show-off")
		world.update_chunks_around([player.global_position], true, 0 if staged else 1)
		var cam: Camera3D = player.get_node_or_null("CameraPivot/Camera3D") as Camera3D
		world.warmup_wall_dust(cam)
		GoreFX.warmup(world, cam)
		ExplosionFX.warmup(world, cam)
		LaserBolt.warmup(world, cam)
		player.status_message.emit("Уровень %d (сид %d)" % [level_num, lvl_seed], 2.2)

	if Net.mode == Net.MODE_CLIENT:
		Net.request_prop_snapshot()


func _report_enemy_warmup_progress(load_generation: int) -> void:
	if load_generation == _location_load_generation and _applying_network_transition and Net.raid != null:
		Net.raid.call("report_load_progress", _network_transition_token)


func _load_surface_world() -> void:
	surface_world = SurfaceWorld.new()
	surface_world.name = "SurfaceWorld"
	var entity := EntityState.migrate(save_manager.data)
	surface_world.configure(save_manager.get_surface_seed(), save_manager.get_resonance(),
		int(entity.surface_generation_resonance))
	surface_world.save_manager = save_manager
	# SurfaceWorld configures WeatherManager during _ready().
	surface_world.player = player
	current_scene_root = surface_world
	add_child(surface_world)
	surface_world.return_to_base_requested.connect(_on_surface_return_requested)
	if surface_world.weather_manager != null:
		surface_world.weather_manager.entity_breath_pulse.connect(_on_surface_entity_breath)

	_spawn_surface_corpses()

	if sound_manager:
		sound_manager.bind_context(null, player)

	if player:
		player.world_manager = null
		player.velocity = Vector3.ZERO
		player.global_position = surface_world.get_spawn_position()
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


func _on_elevator_descend_requested(target_level: int, initiator_id: int = 1) -> void:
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
	_enter_level_session(selected_mine_level, true, initiator_id)


func _on_return_to_base_requested(initiator_id: int = 1) -> void:
	if Net.mode == Net.MODE_CLIENT:
		Net.request_elevator_action("return", 0)
		return
	if _is_transitioning:
		return
	if sound_manager:
		sound_manager.play_2d("elevator_hum", -12.0, 0.04, 200)
	_enter_level_session(0, true, initiator_id)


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
		var tide: Dictionary = EntityState.migrate(save_manager.data).get("tide", {})
		elevator_panel.update_entity_forecast(str(tide.get("phase", "")) in ["warned", "armed"])
		elevator_panel.update_finale_available(current_level == 0 and max_unlocked >= int(GameDB.entity_db.finale.required_depth))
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


var _base_station_snapshot_delay: float = 0.0


func _broadcast_base_station_snapshot() -> void:
	if base_world == null or save_manager == null:
		return
	var world_id: String = str(save_manager.data.get("world_id", ""))
	if world_id.is_empty():
		return
	var stations: Dictionary = {}
	for station in base_world.get_all_stations():
		if station == base_world.chest or not station.has_method("get_save_data"):
			continue
		var state: Dictionary = station.call("get_save_data")
		state.erase("saved_at_unix")
		stations[station.network_station_key] = state
	var progression_state: Dictionary = progression.get_save_data() if progression != null else {}
	Net.broadcast_base_stations(world_id, base_world.built_entries, stations, progression_state)


func _apply_base_station_snapshot(_world_id: String, buildings: Array, stations: Dictionary, progression_state: Dictionary) -> void:
	if base_world == null or current_location != Location.BASE:
		return
	if buildings.size() < base_world.built_entries.size():
		return
	if progression != null and not progression_state.is_empty() and progression.get_save_data() != progression_state:
		progression.load_save_data(progression_state)
		_apply_progression()
	for index in range(base_world.built_entries.size(), buildings.size()):
		var entry: Dictionary = buildings[index]
		if base_world.spawn_built_entry(entry) == null:
			return
	for station in base_world.get_all_stations():
		if station == base_world.chest or not station.has_method("load_save_data"):
			continue
		var state: Variant = stations.get(station.network_station_key)
		if state is Dictionary:
			var previous: Dictionary = station.call("get_save_data")
			previous.erase("saved_at_unix")
			if previous != state:
				station.call("load_save_data", state)


func _handle_base_construction(peer_id: int, world_id: String, blueprint_id: String, pos: Vector3, rotation_steps: int, revision: int) -> void:
	if not is_instance_valid(build_controller) or base_world == null or current_location != Location.BASE \
			or save_manager.data.get("world_id", "") != world_id or revision != _base_chest_revision:
		Net.send_base_construction_result(peer_id, world_id, false)
		return
	var actor: Vector3 = _get_network_actor_position(peer_id)
	var accepted: bool = actor.is_finite() and actor.distance_squared_to(pos) <= 100.0 \
			and build_controller.try_remote_placement(blueprint_id, pos, rotation_steps, _commit_remote_construction)
	if accepted:
		_save_all_state()
		_broadcast_base_station_snapshot()
	Net.send_base_construction_result(peer_id, world_id, accepted)


func _on_base_construction_result(accepted: bool) -> void:
	if player != null:
		player.status_message.emit("Постройка готова." if accepted else "Хост отклонил строительство.", 4.0)


func _commit_host_craft_payment() -> bool:
	if base_world == null or base_world.chest == null or save_manager == null:
		return false
	var world_id: String = str(save_manager.data.get("world_id", ""))
	return BaseChestTransactionStore.save_state(world_id, _base_chest_revision + 1, base_world.chest.get_save_data(), Net._base_chest_host_operation_status)


func _commit_remote_construction(entry: Dictionary) -> bool:
	var world_id: String = str(save_manager.data.get("world_id", ""))
	var snapshot: Dictionary = base_world.chest.get_save_data()
	var buildings: Array = base_world.built_entries.duplicate(true)
	buildings.append(entry)
	snapshot["built_entries"] = buildings
	return BaseChestTransactionStore.save_state(world_id, _base_chest_revision + 1, snapshot, Net._base_chest_host_operation_status)


func _handle_base_station_action(peer_id: int, world_id: String, station_key: String, action: String) -> void:
	if base_world == null or current_location != Location.BASE or save_manager.data.get("world_id", "") != world_id:
		return
	var actor: Vector3 = _get_network_actor_position(peer_id)
	if not actor.is_finite():
		return
	for station in base_world.get_all_stations():
		if station.network_station_key != station_key or actor.distance_squared_to(station.global_position) > pow(station.interact_range + 1.0, 2):
			continue
		if station is BaseStationsImpl.OreSorterStation and action in ["sorter_start", "sorter_stop"]:
			if station.is_running != (action == "sorter_start"):
				station.toggle_running()
		elif station is BaseStationsImpl.WorkbenchStation and action == "collect_dew":
			station.start_dew_collection()
		_broadcast_base_station_snapshot()
		return


func _update_lift_beacon(delta: float) -> void:
	if not _session_active or not _gameplay_active or _is_transitioning or current_location != Location.MINE \
			or not is_instance_valid(player) or player.is_dead or not is_instance_valid(mine_return_pad):
		lift_beacon.reset_receiver()
		return
	var target: Vector3 = Vector3.INF
	var target_known: bool = true
	if Net.mode == Net.MODE_CLIENT:
		target_known = _remote_doppel_beacon_level == current_level \
			and Time.get_ticks_msec() - _remote_doppel_beacon_ms < DOPPEL_BEACON_TIMEOUT_MS
		if target_known:
			target = _remote_doppel_beacon
	else:
		target = _nearest_doppel_position(player.global_position)
	var tier: int = progression.get_upgrade_tier("lift_beacon")
	var multiplier: float = player.stats.get_battery_drain_mult() if player.stats else 1.0
	lift_beacon.update_receiver(delta, player, mine_return_pad, player.survival, player.get_camera(), tier, multiplier, target, target_known)


func _refresh_build_label(_locale: String) -> void:
	if build_toggle_btn != null:
		build_toggle_btn.text = GameDB.t("HUD_BUILD", "Стройка [B]")


func _process(_delta: float) -> void:
	if not _session_active:
		return
	if not get_tree().paused:
		_update_lift_beacon(_delta)
		flashlight_hud.update_hud(_delta, player, _gameplay_active and not _is_transitioning)
	if Net.is_client() and _session_active and not _is_transitioning:
		_guest_profile_timer -= _delta
		if _guest_profile_timer <= 0.0:
			_guest_profile_timer = GUEST_PROFILE_INTERVAL
			_submit_guest_profile()
	# Pickup offers stay reserved until commit or peer/session teardown. Expiring
	# them while a client has already granted inventory can duplicate the stack.
	if _is_transitioning:
		return
	if not get_tree().paused:
		_tick_entity_raid(_delta)
	if Net.mode == Net.MODE_HOST and Net.handshake_complete and base_world != null:
		_base_station_snapshot_delay -= _delta
		if _base_station_snapshot_delay <= 0.0:
			_base_station_snapshot_delay = 0.5
			_broadcast_base_station_snapshot()
	if player and Net.mode != Net.MODE_OFFLINE and Net.handshake_complete:
		_network_pose_timer += _delta
		if _network_pose_timer >= 0.05:
			_network_pose_timer = 0.0
			var inv = player.inventory
			var ore_fill: Vector2 = inv.get_ore_fill() if inv != null else Vector2.ZERO
			var slag_fill: Vector2 = inv.get_slag_fill() if inv != null else Vector2.ZERO
			Net.send_player_pose(player.global_position, player.get_visual_yaw(), player.is_flashlight_on and (player.survival == null or player.survival.battery > 0.0), player.velocity.length() > 0.15, int(player.call("_resolve_equipped_tool")), player.is_sneaking and not (player.survival != null and player.survival.is_sprinting), player.has_selected_pistol_battery(), inv != null and inv.ore_canister_slot.get("item") != null, ore_fill.x / maxf(ore_fill.y, 1.0), inv != null and inv.slag_canister_slot.get("item") != null, slag_fill.x / maxf(slag_fill.y, 1.0), inv != null and inv.backpack_equip_slot.get("item") != null, inv != null and inv.get_battery_fill().x > 0.0, player.get_network_patch_progress(), player.survival != null and player.survival.breaches > 0, player.is_patching_teammate(), [player.flashlight.lens_id, player.flashlight.emitter_id, player.flashlight.filter_id])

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
	_tick_doppel_beacon(_delta)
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
	if not _gameplay_active or _is_player_dead:
		return
	# Before GUI consumes the click, raise its actual window. Do not mark the
	# event handled: the slot/button/title bar still receives the original click.
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		var viewport := get_viewport()
		if window_stack != null and not viewport.gui_is_dragging():
			window_stack.raise_from_control(viewport.gui_get_hovered_control())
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


func _ensure_character_window_open() -> void:
	if character_window != null and not character_window.visible:
		character_window.open_window()

func _on_base_station_spawned(st: BaseStation) -> void:
	if st == null or not is_instance_valid(st):
		return
	match st.station_id:
		"base_chest":
			var chest_st := st as BaseStationsImpl.BaseChest
			chest_st.open_ui_requested.connect(func(ch):
				chest_window.open_for_chest(ch)
				_ensure_character_window_open()
			)
		"ore_sorter":
			var sorter_st := st as BaseStationsImpl.OreSorterStation
			sorter_st.open_ui_requested.connect(func(sr):
				sorter_window.open_for_sorter(sr)
				_ensure_character_window_open()
			)
		"workbench", "suit_bench":
			var bench_st := st as BaseStationsImpl.WorkbenchStation
			if bench_st is BaseStationsImpl.SuitBenchStation:
				(bench_st as BaseStationsImpl.SuitBenchStation).bind_player(player)
			bench_st.open_ui_requested.connect(func(_wb):
				workbench_window.open_workbench(player.inventory, player.survival, _base_chest_ref(), progression, bench_st)
				# The suit bench has its own status panel and needs no item drag/drop.
				# Do not automatically cover it with the separate inventory window.
				if not bench_st is BaseStationsImpl.SuitBenchStation:
					_ensure_character_window_open()
			)
		"o2_gen":
			var o2_st := st as BaseStationsImpl.OxygenGeneratorStation
			o2_st.open_ui_requested.connect(func(og):
				o2_window.bind_context(player, player.inventory, _base_chest_ref())
				o2_window.open_for_station(og)
				_ensure_character_window_open()
			)
		"ration_fab":
			var fab_st := st as BaseStationsImpl.RationFabricatorStation
			fab_st.open_ui_requested.connect(func(fb):
				ration_window.bind_context(player.inventory, _base_chest_ref())
				ration_window.open_for_station(fb)
				_ensure_character_window_open()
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


func _on_enemy_killed(enemy_id: String, xp_reward: int, reward_multiplier: float = 1.0) -> void:
	if player == null or player.stats == null:
		return
	talents.kill(1, enemy_id, xp_reward, reward_multiplier)


func _on_ordinary_mine_enemy_killed() -> void:
	if Net.is_client() or not _session_active or current_location != Location.MINE:
		return
	var state := EntityState.migrate(save_manager.data)
	if EntityState.record_mine_kill(state, current_level):
		_publish_entity_view()


# ── Цена смерти: потеря снаряжения, двойники, Резонанс Сущности ──

func _on_player_died_in_mine(death_pos: Vector3) -> void:
	if _is_transitioning or _is_player_dead or _death_report_pending or player == null:
		return
	_pending_death_pos = death_pos
	_death_respawn_with_tank = _should_grant_respawn_tank(player.inventory, current_location)
	if Net.mode != Net.MODE_OFFLINE:
		# The owner sends serializable source inventory data, never a prebuilt loot result.
		_death_report_pending = true
		var inventory_snapshot: Dictionary = _make_network_death_inventory_snapshot()
		var local_peer_id := multiplayer.get_unique_id()
		var event := _entity_death_event(local_peer_id, current_location, current_level)
		if inventory_snapshot.is_empty() or not Net.report_player_death(death_pos, int(current_location),
				current_level, inventory_snapshot, str(event.id)):
			_death_report_pending = false
		return

	_is_player_dead = true
	var event := _entity_death_event(1, current_location, current_level)
	if _apply_death_world_consequences(death_pos, current_location, current_level, player.inventory, event):
		event.lost_free = talents.death(1, false)
		_commit_entity_deaths([event])
		save_manager.player_profile["entity_death_id"] = str(event.id)
		player.inventory.clear_all_slots()
		_grant_respawn_kit(player.inventory, _death_respawn_with_tank)
		player.survival.reset_suit()
		_pending_entity_wake = bool(event.first_mine_death)
		# A reload after a committed solo death must return to the recovery room.
		save_manager.data["current_level"] = 0
		save_manager.data["current_location"] = "base"
		_commit_entity_location(Location.BASE, false)
		_save_all_state()
	_set_gameplay_active(false)
	for win in [character_window, loot_window, humanoid_loot_window, chest_window, sorter_window, workbench_window, o2_window, ration_window]:
		if win != null and win.visible:
			win.close_window()
	if tooltip_ui:
		tooltip_ui.hide_tooltip()
	if world_hover_ui:
		world_hover_ui.hide_world_hint()

	if death_screen:
		death_screen.show_death(current_level, false, player.stats.death_summary())


func _open_entity_finale() -> void:
	if current_location != Location.BASE or progression == null \
			or progression.max_unlocked_level < int(GameDB.entity_db.finale.required_depth):
		return
	var state := EntityState.migrate(save_manager.data)
	var active: Dictionary = state.get("final_attempt", {})
	var profile: Dictionary = active if not active.is_empty() else ENTITY_FINALE.preview(state)
	var lines := PackedStringArray()
	lines.append(GameDB.t("ENTITY_POWER") + " · %d / 100" % int(profile.power))
	lines.append(GameDB.t("ENTITY_SEALS") + " · " + _entity_final_names(profile.seals))
	lines.append(GameDB.t("ENTITY_FINAL_THREATS") + " · " + _entity_final_names(profile.threats))
	for aspect: String in profile.threats:
		lines.append("• " + GameDB.t("ENTITY_FINAL_THREAT_" + aspect.to_upper()))
	lines.append(GameDB.t("ENTITY_FINAL_REPEATS") + " · %d" % int(profile.repeat_budget))
	if bool(profile.reaper_heal):
		lines.append(GameDB.t("ENTITY_FINAL_HEAL"))
	lines.append(GameDB.t("ENTITY_FINAL_BASE"))
	lines.append(GameDB.t("ENTITY_FINAL_PREPARATION"))
	var dialog := ConfirmationDialog.new()
	dialog.title = GameDB.t("ENTITY_FINALE_PREVIEW")
	dialog.dialog_text = "\n".join(lines)
	dialog.get_ok_button().text = GameDB.t("ENTITY_FINAL_FREEZE" if active.is_empty() else "ENTITY_FINAL_RETREAT")
	dialog.get_cancel_button().text = GameDB.t("ENTITY_CLOSE")
	var action := "begin" if active.is_empty() else "retreat"
	var expected := int(state.revision) if active.is_empty() else int(active.id)
	ui_layer.add_child(dialog)
	dialog.confirmed.connect(func() -> void:
		if Net.is_client():
			Net.request_entity_final_action(action, expected)
		else:
			_on_entity_final_action(1, action, expected)
		dialog.queue_free())
	dialog.canceled.connect(dialog.queue_free)
	dialog.popup_centered(Vector2i(530, 340))


func _entity_final_names(aspects: Array) -> String:
	var names := PackedStringArray()
	for aspect: String in aspects:
		names.append(GameDB.t("ENTITY_NODE_" + aspect.to_upper()))
	return ", ".join(names) if not names.is_empty() else GameDB.t("ENTITY_FINAL_NONE")


func _on_entity_final_action(peer_id: int, action: String, expected: int) -> void:
	if Net.is_client() or _is_transitioning or current_location != Location.BASE \
			or base_world == null or base_world.elevator_pad == null or progression == null \
			or progression.max_unlocked_level < int(GameDB.entity_db.finale.required_depth):
		return
	var actor := _get_network_actor_position(peer_id)
	if not actor.is_finite() or actor.distance_to(base_world.elevator_pad.global_position) > 4.0:
		return
	var state := EntityState.migrate(save_manager.data)
	var changed := false
	if action == "begin" and expected == int(state.revision):
		if int(state.deepest_unlocked) < progression.max_unlocked_level:
			# A legacy save may need its depth minimum reconciled before preview.
			EntityState.unlock(state, progression.max_unlocked_level)
			save_manager.save_game()
			_publish_entity_view()
			return
		changed = ENTITY_FINALE.begin(state)
	elif action == "retreat" and expected == int((state.get("final_attempt", {}) as Dictionary).get("id", -1)):
		changed = ENTITY_FINALE.retreat(state)
	if changed:
		save_manager.save_game()
		_publish_entity_view()
	elif peer_id > 1:
		Net.send_entity_state(peer_id, str(save_manager.data.get("world_id", "")), _entity_view())


func _open_entity_journal() -> void:
	if current_location != Location.BASE or save_manager == null:
		return
	var state := EntityState.migrate(save_manager.data)
	var dialog := ConfirmationDialog.new()
	dialog.title = GameDB.t("ENTITY_ALTAR")
	var lines: PackedStringArray = [GameDB.t("ENTITY_POWER") + ": %d / 100" % int(state.power)]
	if str(state.get("tide", {}).get("phase", "")) in ["warned", "armed"]:
		lines.append(GameDB.t("ENTITY_TIDE_FORECAST"))
	var sealed_names := PackedStringArray()
	for aspect: String in ENTITY_NODES.ASPECTS:
		if ENTITY_NODES.seals(state).has(aspect):
			sealed_names.append(GameDB.t("ENTITY_NODE_" + aspect.to_upper()))
	if not sealed_names.is_empty():
		lines.append(GameDB.t("ENTITY_SEALS") + " · " + ", ".join(sealed_names))
	var journal: Array = state.journal
	for i in range(journal.size() - 1, -1, -1):
		var entry: Dictionary = journal[i]
		lines.append("%s · −%d · %+d → %d" % [GameDB.t("ENTITY_REASON_" + str(entry.reason).to_upper()),
			int(entry.depth), int(entry.change), int(entry.power)])
	dialog.dialog_text = "\n".join(lines)
	dialog.get_ok_button().text = GameDB.t("ENTITY_SACRIFICE")
	dialog.get_cancel_button().text = GameDB.t("ENTITY_CLOSE")
	var cargo := _find_entity_cargo()
	if not cargo.is_empty():
		dialog.add_button(GameDB.t("ENTITY_CARGO_BURN"), false, "burn")
		dialog.custom_action.connect(func(action: StringName) -> void:
			if action == &"burn":
				dialog.queue_free()
				_confirm_entity_cargo_burn(str((cargo.meta as Dictionary).node_key)))
	var cost := int(GameDB.entity_db.get("sacrifice_xp", 20)) * 1000
	var allowed := not Net.is_client() and player.stats.free_milli >= cost \
		and int(state.power) > int(state.minimum) and int(state.get("sacrifice_raid", -1)) != int(state.raid_number)
	dialog.get_ok_button().disabled = not allowed
	ui_layer.add_child(dialog)
	dialog.confirmed.connect(func() -> void:
		dialog.queue_free()
		var confirm := ConfirmationDialog.new()
		confirm.title = GameDB.t("ENTITY_ALTAR")
		confirm.dialog_text = GameDB.t("ENTITY_SACRIFICE_CONFIRM") % [cost / 1000, 5]
		ui_layer.add_child(confirm)
		confirm.confirmed.connect(func() -> void:
			_confirm_entity_sacrifice(cost)
			confirm.queue_free())
		confirm.canceled.connect(confirm.queue_free)
		confirm.popup_centered()
	)
	dialog.canceled.connect(dialog.queue_free)
	dialog.popup_centered(Vector2i(430, 300))


func _confirm_entity_sacrifice(cost: int) -> void:
	if Net.is_client() or current_location != Location.BASE or player == null:
		return
	var state := EntityState.migrate(save_manager.data)
	if player.stats.free_milli < cost or int(state.power) <= int(state.minimum) \
			or int(state.get("sacrifice_raid", -1)) == int(state.raid_number):
		return
	player.stats.free_milli -= cost
	player.stats._changed()
	state.sacrifice_raid = state.raid_number
	EntityState._apply(state, -int(GameDB.entity_db.sacrifice_power), "sacrifice", 0)
	_save_all_state()
	_publish_entity_view()


func _entity_actor(peer_id: int) -> String:
	if Net.is_client() and peer_id == multiplayer.get_unique_id():
		return Net.local_uuid
	if peer_id == 1:
		return str(save_manager.player_profile.get("uuid", Net.local_uuid))
	return Net.talent_uuid(peer_id)


func _entity_death_event(peer_id: int, location: int, depth: int) -> Dictionary:
	var state := EntityState.migrate(save_manager.data)
	var actor := _entity_actor(peer_id)
	var participant: Dictionary = state.participants.get(actor, {})
	var life := int(participant.get("life", 1))
	var kind := "mine" if location == Location.MINE else ("surface" if location == Location.SURFACE else "base")
	return {"actor": actor, "life": life, "kind": kind, "depth": depth, "lost_free": 0,
		"id": "%s:%s:%d" % [str(save_manager.data.get("world_id", "")), actor, life]}


func _commit_entity_deaths(events: Array[Dictionary]) -> void:
	var state := EntityState.migrate(save_manager.data)
	for event in events:
		if event.kind != "base":
			EntityState.enter_raid(state)
			break
	EntityState.death_batch(state, events)
	for event in events:
		event.erase("lost_free")


func _commit_entity_location(location: int = -1, persist: bool = true) -> void:
	if Net.mode == Net.MODE_CLIENT:
		_refresh_entity_hud()
		Net.request_entity_state()
		return
	var state := EntityState.migrate(save_manager.data)
	var revision := int(state.revision)
	var target := int(current_location) if location < 0 else location
	if target == Location.BASE:
		_entity_director = ENTITY_DIRECTOR.new()
		_entity_trials.clear()
		_entity_fill_cooldown = 0.0
		_entity_flare_cooldown = 0.0
		_entity_possession_cooldown = 0.0
		_entity_cargo_clock = 0.0
		var raid: Dictionary = state.raid
		if not raid.is_empty():
			var present := [_entity_actor(1)]
			for peer_id: int in Net.handshake_peers:
				present.append(_entity_actor(peer_id))
			for actor: String in raid.active_seconds.keys():
				if not present.has(actor):
					raid.active_seconds.erase(actor)
		EntityState.return_to_base(state)
	else:
		EntityState.enter_raid(state)
		if target == Location.MINE and not bool(state.raid.entered_mine):
			state.raid.entered_mine = true
			state.revision = int(state.revision) + 1
	if persist and revision != int(state.revision):
		save_manager.save_game()
	_publish_entity_view()


func _tick_entity_raid(delta: float) -> void:
	_tick_entity_node_vote(delta)
	_entity_node_check -= delta
	if _entity_node_check <= 0.0:
		_entity_node_check = 3.0
		_update_entity_nodes()
	if Net.mode == Net.MODE_CLIENT or current_location != Location.MINE or mine_return_pad == null:
		return
	var state: Dictionary = save_manager.data.get("entity", {})
	var raid: Dictionary = state.get("raid", {})
	if raid.is_empty():
		return
	var rest := float(raid.get("manifestation_rest", 0.0))
	if rest > 0.0:
		raid.manifestation_rest = maxf(0.0, rest - delta)
	var tide: Dictionary = state.get("tide", {})
	if str(tide.get("phase", "")) == "armed" and int(state.power) < int(GameDB.entity_db.tide.cancel_power):
		EntityState.tide_ready(state)
		save_manager.save_game()
		_publish_entity_view()
	if bool(state.get("first_reply_seen", false)):
		raid.first_reply_seen = true
	if not GameDB.entity_db.get("attention", {}).is_empty() and _entity_director.tick(self, raid, delta):
		state.revision = int(state.revision) + 1
		_publish_entity_view(true)
	if not player.is_dead and player.global_position.distance_to(mine_return_pad.global_position) \
			<= float(GameDB.get_world_global().get("lift_safe_radius", 5.8)) \
			and _entity_fill.is_empty() and _entity_possession.is_empty() and not is_instance_valid(_entity_flare):
		if EntityState.tide_warning(state):
			_emit_entity_episode("ent_tide_warning", mine_return_pad.global_position)
			save_manager.save_game()
			_publish_entity_view()
	_tick_entity_fill(delta, raid)
	_tick_entity_possession(delta, raid)
	_tick_entity_flare(delta, raid)
	_tick_entity_cargo(delta, raid)
	_tick_entity_trials(delta)
	var pad := mine_return_pad.global_position
	var radius := float(GameDB.get_world_global().get("lift_safe_radius", 5.8))
	var positions: Dictionary = {}
	if _gameplay_active and not player.is_dead and (pause_menu == null or not pause_menu.visible):
		positions[1] = player.global_position
	if Net.mode == Net.MODE_HOST and network_player_spawner != null:
		var avatars: Dictionary = network_player_spawner.get("avatars_by_peer")
		for peer_id: int in avatars:
			var avatar: Node3D = avatars[peer_id]
			if is_instance_valid(avatar) and not bool(avatar.get("is_network_dead")) and not Net.pending_death_peers.has(peer_id):
				positions[peer_id] = avatar.get("target_position")
	var active: bool = false
	for peer_id: int in positions:
		var position: Vector3 = positions[peer_id]
		if Vector2(position.x - pad.x, position.z - pad.z).length_squared() <= radius * radius:
			continue
		var actor := _entity_actor(peer_id)
		if actor.is_empty() or raid.dead.has(actor):
			continue
		raid.active_seconds[actor] = float(raid.active_seconds.get(actor, 0.0)) + delta
		active = true
	if active:
		raid.grace = maxf(0.0, float(raid.grace) - delta)


func _update_entity_nodes() -> void:
	if current_location != Location.MINE or current_level < 2 or current_level > 4 \
			or not is_instance_valid(world_manager) or not is_instance_valid(mine_return_pad):
		return
	var state := EntityState.migrate(save_manager.data)
	if not Net.is_client():
		var origin := mine_return_pad.global_position
		var start := Vector2i(roundi(origin.x), roundi(origin.z))
		var distances: Dictionary = {}
		var placed := false
		for aspect: String in ENTITY_NODES.ASPECTS:
			if not ENTITY_NODES.can_place(state, aspect, current_level):
				continue
			if distances.is_empty():
				distances = _entity_backfill._distances(world_manager, start, Vector2i(2147483647, 2147483647))
			var index: int = ENTITY_NODES.ASPECTS.find(aspect)
			for attempt in 12:
				var angle := TAU * float(index * 12 + attempt) / 48.0
				var cell := start + Vector2i(roundi(cos(angle) * 20.0), roundi(sin(angle) * 20.0))
				if not distances.has(cell) or int(distances[cell]) < 12:
					continue
				var point := Vector3(cell.x, origin.y, cell.y)
				var ground: Variant = world_manager.find_active_ground_spawn(point, 0.8)
				if not ground is Vector3 or Vector2((ground as Vector3).x, (ground as Vector3).z).distance_to(Vector2(cell)) > 0.1:
					continue
				var clear := true
				for record: Dictionary in ENTITY_NODES.records(state).values():
					if int(record.depth) == current_level and ENTITY_NODES.position_of(record).distance_to(ground) < 5.0:
						clear = false
				if clear and ENTITY_NODES.place(state, aspect, current_level, ground):
					placed = true
					break
		if placed:
			save_manager.save_game()
			_publish_entity_view()
	_sync_entity_node_stations(state)


func _sync_entity_node_stations(state: Dictionary) -> void:
	var wanted: Dictionary = {}
	for node_key: String in ENTITY_NODES.records(state):
		var record: Dictionary = ENTITY_NODES.records(state)[node_key]
		if int(record.depth) == current_level and str(record.status) == "available":
			wanted[node_key] = record
	for node_key: String in _entity_node_stations.keys():
		var old: Node = _entity_node_stations[node_key]
		if not wanted.has(node_key) or not is_instance_valid(old) or old.get_parent() != world_manager:
			if is_instance_valid(old):
				old.queue_free()
			_entity_node_stations.erase(node_key)
	for node_key: String in wanted:
		if _entity_node_stations.has(node_key):
			continue
		var record: Dictionary = wanted[node_key]
		var position := ENTITY_NODES.position_of(record)
		if not world_manager.has_active_floor_at(position):
			continue
		var station := ENTITY_NODE_STATION.new()
		station.node_key = node_key
		station.aspect = str(record.aspect)
		station.display_name = GameDB.t("ENTITY_NODE_" + str(record.aspect).to_upper())
		world_manager.add_child(station)
		station.global_position = position
		var facing := mine_return_pad.global_position
		facing.y = position.y
		if facing.distance_squared_to(position) > 0.01:
			station.look_at(facing)
		station.node_requested.connect(_open_entity_node)
		_entity_node_stations[node_key] = station
	for node_key: String in _entity_node_stations:
		_entity_node_stations[node_key].set_trial_active(_entity_trials.has(node_key))


func _open_entity_node(node_key: String) -> void:
	var state := EntityState.migrate(save_manager.data)
	var record: Dictionary = ENTITY_NODES.records(state).get(node_key, {})
	if record.is_empty() or str(record.status) != "available":
		return
	var dialog := ConfirmationDialog.new()
	dialog.title = GameDB.t("ENTITY_NODE_" + str(record.aspect).to_upper())
	var destroy_reward: int = ENTITY_NODES.reward_preview(state, record, "destroy")
	var burn_reward: int = ENTITY_NODES.reward_preview(state, record, "burn")
	dialog.dialog_text = GameDB.t("ENTITY_NODE_CHOICE") + "\n" + GameDB.t("ENTITY_NODE_PREVIEW") % [destroy_reward, burn_reward] \
		+ "\n\n" + GameDB.t("ENTITY_TRIAL_" + str(record.aspect).to_upper())
	dialog.get_ok_button().text = GameDB.t("ENTITY_NODE_EXTRACT")
	dialog.get_cancel_button().text = GameDB.t("ENTITY_CLOSE")
	dialog.add_button(GameDB.t("ENTITY_NODE_DESTROY"), false, "destroy")
	dialog.add_button(GameDB.t("ENTITY_NODE_TRIAL"), false, "trial")
	ui_layer.add_child(dialog)
	dialog.confirmed.connect(func() -> void:
		_submit_entity_node(node_key, "extract")
		dialog.queue_free())
	dialog.custom_action.connect(func(action: StringName) -> void:
		if action == &"destroy":
			dialog.queue_free()
			_confirm_entity_node_destroy(node_key)
		elif action == &"trial":
			dialog.queue_free()
			_submit_entity_node(node_key, "trial"))
	dialog.canceled.connect(dialog.queue_free)
	dialog.popup_centered(Vector2i(500, 260))


func _confirm_entity_node_destroy(node_key: String) -> void:
	var state := EntityState.migrate(save_manager.data)
	var record: Dictionary = ENTITY_NODES.records(state).get(node_key, {})
	var reward: int = ENTITY_NODES.reward_preview(state, record, "destroy")
	var dialog := ConfirmationDialog.new()
	dialog.title = GameDB.t("ENTITY_NODE_DESTROY")
	dialog.dialog_text = GameDB.t("ENTITY_NODE_DESTROY_EMPTY") if reward == 0 else GameDB.t("ENTITY_NODE_DESTROY_CONFIRM")
	ui_layer.add_child(dialog)
	dialog.confirmed.connect(func() -> void:
		_submit_entity_node(node_key, "destroy")
		dialog.queue_free())
	dialog.canceled.connect(dialog.queue_free)
	dialog.popup_centered()


func _submit_entity_node(node_key: String, action: String) -> void:
	if Net.is_client():
		Net.request_entity_node_action(node_key, action)
	else:
		_on_entity_node_action(1, node_key, action)


func _on_entity_node_action(peer_id: int, node_key: String, action: String, approved: bool = false) -> void:
	if action == "burn":
		_host_burn_entity_cargo(peer_id, node_key)
		return
	if Net.is_client() or current_location != Location.MINE or _is_transitioning:
		return
	var state := EntityState.migrate(save_manager.data)
	var record: Dictionary = ENTITY_NODES.records(state).get(node_key, {})
	if record.is_empty() or int(record.depth) != current_level:
		return
	if str(record.status) != "available" or action not in ["trial", "destroy", "extract"]:
		return
	var position := ENTITY_NODES.position_of(record)
	var actor_position := _get_network_actor_position(peer_id)
	if not actor_position.is_finite() or actor_position.distance_to(position) > 3.5:
		return
	if action == "trial":
		if not _entity_trials.has(node_key):
			_entity_trials[node_key] = {"depth": current_level, "elapsed": 0.0, "light": 0.0}
			_emit_entity_episode("ent_node_pulse_" + str(record.aspect), position)
			state.revision = int(state.revision) + 1
			_publish_entity_view()
		return
	if Net.mode == Net.MODE_HOST and not approved and not Net.handshake_peers.is_empty():
		_start_entity_node_vote(peer_id, node_key, action)
		return
	state["world_token"] = str(save_manager.data.get("world_id", "node"))
	var result: Dictionary = ENTITY_NODES.choose(state, node_key, action)
	if result.is_empty():
		return
	_entity_trials.erase(node_key)
	if action == "extract":
		var item := GameDB.make_item_data("entity_cargo")
		var drop_pos := position.move_toward(mine_return_pad.global_position, 1.3)
		drop_pos.y = world_manager.get_floor_height_at(drop_pos) + 0.5
		var meta := {"node_key": node_key, "aspect": result.aspect, "cargo_id": result.cargo_id,
			"generation": result.generation}
		world_manager.spawn_pickup(item, 1, drop_pos, Vector3.ZERO, meta)
		save_manager.capture_level_entities(current_level, world_manager)
	_emit_entity_episode("ent_node_extract" if action == "extract" else "ent_node_shatter", position)
	save_manager.save_game()
	_publish_entity_view()
	_sync_entity_node_stations(state)


func _start_entity_node_vote(peer_id: int, node_key: String, action: String) -> void:
	if not _entity_node_vote.is_empty():
		return
	var voters: Dictionary = {1: false}
	for raw_id: Variant in Net.handshake_peers.keys():
		var id := int(raw_id)
		if id > 1 and Net.connected_peers.has(id):
			voters[id] = false
	if not voters.has(peer_id):
		return
	voters[peer_id] = true
	_entity_node_vote_serial += 1
	var vote_id := _entity_node_vote_serial
	_entity_node_vote = {"id": vote_id, "requester": peer_id, "node_key": node_key,
		"action": action, "voters": voters, "remaining": float(GameDB.entity_db.nodes.vote_seconds)}
	for raw_id: Variant in voters.keys():
		var id := int(raw_id)
		if id == peer_id:
			continue
		if id == 1:
			_show_entity_node_vote(vote_id, node_key, action)
		else:
			Net.send_entity_node_vote(id, vote_id, node_key, action)
	if not (voters.values() as Array).has(false):
		_close_entity_node_vote(true)


func _show_entity_node_vote(vote_id: int, node_key: String, action: String) -> void:
	if is_instance_valid(_entity_node_vote_dialog):
		_entity_node_vote_dialog.queue_free()
	_entity_node_vote_dialog_id = vote_id
	var dialog := ConfirmationDialog.new()
	_entity_node_vote_dialog = dialog
	dialog.title = GameDB.t("ENTITY_VOTE_TITLE")
	dialog.dialog_text = GameDB.t("ENTITY_VOTE_TEXT") % [node_key, GameDB.t(
		"ENTITY_NODE_DESTROY" if action == "destroy" else "ENTITY_NODE_EXTRACT")]
	dialog.get_ok_button().text = GameDB.t("ENTITY_VOTE_ACCEPT")
	dialog.get_cancel_button().text = GameDB.t("ENTITY_VOTE_DECLINE")
	ui_layer.add_child(dialog)
	dialog.confirmed.connect(func() -> void: _submit_entity_node_vote(vote_id, true))
	dialog.canceled.connect(func() -> void: _submit_entity_node_vote(vote_id, false))
	dialog.popup_centered(Vector2i(460, 180))


func _submit_entity_node_vote(vote_id: int, accepted: bool) -> void:
	if vote_id != _entity_node_vote_dialog_id:
		return
	if is_instance_valid(_entity_node_vote_dialog):
		_entity_node_vote_dialog.queue_free()
	_entity_node_vote_dialog = null
	_entity_node_vote_dialog_id = 0
	if Net.is_client():
		Net.answer_entity_node_vote(vote_id, accepted)
	else:
		_answer_entity_node_vote(1, vote_id, accepted)


func _answer_entity_node_vote(peer_id: int, vote_id: int, accepted: bool) -> void:
	_tick_entity_node_vote(0.0)
	if Net.mode != Net.MODE_HOST or _entity_node_vote.is_empty() or int(_entity_node_vote.id) != vote_id:
		return
	var voters: Dictionary = _entity_node_vote.voters
	if not voters.has(peer_id) or bool(voters[peer_id]):
		return
	if not accepted:
		_close_entity_node_vote(false)
		return
	voters[peer_id] = true
	if not (voters.values() as Array).has(false):
		_close_entity_node_vote(true)


func _tick_entity_node_vote(delta: float) -> void:
	if _entity_node_vote.is_empty():
		return
	_entity_node_vote.remaining = float(_entity_node_vote.remaining) - delta
	var vote := _entity_node_vote
	var state := EntityState.migrate(save_manager.data)
	var record: Dictionary = ENTITY_NODES.records(state).get(str(vote.node_key), {})
	if float(vote.remaining) <= 0.0 or current_location != Location.MINE or record.is_empty() \
			or str(record.get("status", "")) != "available" or int(record.get("depth", -1)) != current_level:
		_close_entity_node_vote(false)
		return
	var voters: Dictionary = vote.voters
	for raw_id: Variant in voters.keys():
		var id := int(raw_id)
		if id > 1 and (not Net.connected_peers.has(id) or not Net.handshake_peers.has(id)):
			_close_entity_node_vote(false)
			return
	for raw_id: Variant in Net.handshake_peers.keys():
		if not voters.has(int(raw_id)):
			_close_entity_node_vote(false)
			return
	var position := _get_network_actor_position(int(vote.requester))
	if not position.is_finite() or position.distance_to(ENTITY_NODES.position_of(record)) > 3.5:
		_close_entity_node_vote(false)


func _close_entity_node_vote(accepted: bool) -> void:
	if _entity_node_vote.is_empty():
		return
	var vote := _entity_node_vote
	_entity_node_vote = {}
	Net.close_entity_node_vote(int(vote.id), accepted)
	_on_entity_node_vote_closed(int(vote.id), accepted)
	if accepted:
		_on_entity_node_action(int(vote.requester), str(vote.node_key), str(vote.action), true)


func _on_entity_node_vote_closed(vote_id: int, accepted: bool) -> void:
	if _entity_node_vote_dialog_id == vote_id:
		if is_instance_valid(_entity_node_vote_dialog):
			_entity_node_vote_dialog.queue_free()
		_entity_node_vote_dialog = null
		_entity_node_vote_dialog_id = 0
	if not accepted and is_instance_valid(player):
		player.status_message.emit(GameDB.t("ENTITY_VOTE_CANCELLED"), 2.5)


func _recover_missing_entity_cargo(depth: int) -> void:
	var state := EntityState.migrate(save_manager.data)
	var saved_text := ""
	for node_key: String in ENTITY_NODES.records(state):
		var record: Dictionary = ENTITY_NODES.records(state)[node_key]
		if int(record.depth) != depth or str(record.status) != "extracted":
			continue
		var holder := str(record.get("holder", ""))
		if not holder.is_empty() and _entity_holder_connected(holder):
			continue
		var cargo_id := str(record.get("cargo_id", ""))
		if cargo_id.is_empty() or not _find_entity_cargo(node_key).is_empty():
			continue
		if saved_text.is_empty():
			var saved := save_manager.data.duplicate()
			saved.erase("entity")
			saved_text = JSON.stringify([saved, save_manager.player_profile, save_manager.guest_profiles])
		if saved_text.contains(cargo_id):
			continue
		var found := false
		for raw in get_tree().get_nodes_in_group("world_pickups"):
			var pickup := raw as WorldPickup
			if pickup != null and str(pickup.meta_data.get("cargo_id", "")) == cargo_id:
				found = true
				break
		if found:
			continue
		var origin := ENTITY_NODES.position_of(record)
		var ground: Variant = world_manager.find_active_ground_spawn(origin, 0.3)
		if not ground is Vector3:
			continue
		# A disconnected holder with no saved copy can no longer access this generation.
		record.erase("holder")
		_entity_cargo_owners.erase(node_key)
		var meta: Dictionary = ENTITY_NODES.recover(state, node_key)
		if not meta.is_empty():
			world_manager.spawn_pickup(GameDB.make_item_data("entity_cargo"), 1,
				(ground as Vector3) + Vector3.UP * 0.5, Vector3.ZERO, meta)
			save_manager.capture_level_entities(depth, world_manager)
			save_manager.save_game()
			_publish_entity_view()


func _entity_holder_connected(actor: String) -> bool:
	if actor == _entity_actor(1):
		return true
	if Net.mode == Net.MODE_HOST:
		for raw_id: Variant in Net.handshake_peers.keys():
			var peer_id := int(raw_id)
			if Net.connected_peers.has(peer_id) and _entity_actor(peer_id) == actor:
				return true
	return false


func _tick_entity_trials(delta: float) -> void:
	if _entity_trials.is_empty():
		return
	var state := EntityState.migrate(save_manager.data)
	var changed := false
	for node_key: String in _entity_trials.keys():
		var trial: Dictionary = _entity_trials[node_key]
		var record: Dictionary = ENTITY_NODES.records(state).get(node_key, {})
		if record.is_empty() or int(trial.depth) != current_level or str(record.status) != "available":
			_entity_trials.erase(node_key)
			changed = true
			continue
		var position := ENTITY_NODES.position_of(record) + Vector3.UP * 0.7
		var station: Node3D = _entity_node_stations.get(node_key) as Node3D
		if is_instance_valid(station):
			position = station.to_global(Vector3(0.0, 0.7, 1.1))
		trial.elapsed = float(trial.elapsed) + delta
		var lit := _entity_light_at(position)
		if str(record.aspect) == "strata":
			lit = _entity_flare_near(position, 5.0)
		trial.light = float(trial.light) + delta if lit else 0.0
		if float(trial.light) >= float(GameDB.entity_db.nodes.trial_light_seconds):
			state.get_or_add("lessons", {})[str(record.aspect)] = true
			var sound := "ent_tag_pickup" if str(record.aspect) == "reaper" else "ent_possession_break"
			_emit_entity_episode(sound, position)
			_entity_trials.erase(node_key)
			changed = true
			save_manager.save_game()
		elif float(trial.elapsed) >= float(GameDB.entity_db.nodes.trial_seconds):
			_entity_trials.erase(node_key)
			changed = true
	if changed:
		state.revision = int(state.revision) + 1
		_publish_entity_view()
		_sync_entity_node_stations(state)


func _find_entity_cargo(node_key: String = "") -> Dictionary:
	for cargo: Dictionary in _list_entity_cargo():
		if node_key.is_empty() or str((cargo.meta as Dictionary).node_key) == node_key:
			return cargo
	return {}


func _list_entity_cargo() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if player == null or player.inventory == null:
		return result
	var state := EntityState.migrate(save_manager.data)
	var inv: InventoryComponent = player.inventory
	for container in ["backpack", "belt", "chest", "hand_right", "hand_left"]:
		var count := 1
		match container:
			"backpack": count = inv.backpack_slots.size()
			"belt": count = inv.belt_slots.size()
			"chest": count = inv.chest_slots.size()
		for index in count:
			var slot := inv.get_slot(container, index)
			var item: ItemData = slot.get("item") as ItemData
			var meta: Dictionary = slot.get("meta", {})
			if item != null and item.id == "entity_cargo" and ENTITY_NODES.valid_cargo(state, meta):
				result.append({"container": container, "index": index, "meta": meta})
	return result


func _confirm_entity_cargo_burn(node_key: String) -> void:
	var dialog := ConfirmationDialog.new()
	dialog.title = GameDB.t("ENTITY_CARGO_BURN")
	dialog.dialog_text = GameDB.t("ENTITY_CARGO_BURN_CONFIRM")
	ui_layer.add_child(dialog)
	dialog.confirmed.connect(func() -> void:
		if not _find_entity_cargo(node_key).is_empty():
			if Net.is_client():
				Net.request_entity_node_action(node_key, "burn")
			else:
				_host_burn_entity_cargo(1, node_key)
		dialog.queue_free())
	dialog.canceled.connect(dialog.queue_free)
	dialog.popup_centered()


func _host_burn_entity_cargo(peer_id: int, node_key: String) -> void:
	if Net.is_client() or current_location != Location.BASE or _is_transitioning \
			or base_world == null or base_world.resurrection_pod == null:
		return
	var altar: BaseStation = base_world.resurrection_pod.entity_altar
	if not is_instance_valid(altar) or _get_network_actor_position(peer_id).distance_to(altar.global_position) > 4.0:
		return
	var state := EntityState.migrate(save_manager.data)
	var record: Dictionary = ENTITY_NODES.records(state).get(node_key, {})
	if record.is_empty():
		return
	var meta := {"node_key": node_key, "aspect": record.aspect,
		"cargo_id": record.get("cargo_id", ""), "generation": record.generation}
	if not ENTITY_NODES.valid_cargo(state, meta):
		return
	if peer_id == 1:
		if _find_entity_cargo(node_key).is_empty():
			return
	elif str(record.get("holder", "")) != _entity_actor(peer_id):
		return
	if not ENTITY_NODES.burn(state, meta):
		return
	_entity_cargo_owners.erase(node_key)
	if peer_id == 1:
		_on_entity_cargo_burned(node_key)
	else:
		Net.confirm_entity_cargo_burn(peer_id, node_key)
	_emit_entity_episode("ent_altar_burn", altar.global_position)
	_emit_entity_episode("ent_seal_set_" + str(record.aspect), altar.global_position)
	save_manager.save_game()
	_publish_entity_view()


func _on_entity_cargo_burned(node_key: String) -> void:
	# The host may already have marked the record sealed when its update arrives.
	if player == null or player.inventory == null:
		return
	var inv: InventoryComponent = player.inventory
	for container in ["backpack", "belt", "chest", "hand_right", "hand_left"]:
		var count := 1
		match container:
			"backpack": count = inv.backpack_slots.size()
			"belt": count = inv.belt_slots.size()
			"chest": count = inv.chest_slots.size()
		for index in count:
			var slot := inv.get_slot(container, index)
			var item: ItemData = slot.get("item") as ItemData
			var meta: Dictionary = slot.get("meta", {})
			var record: Dictionary = ENTITY_NODES.records(EntityState.migrate(save_manager.data)).get(node_key, {})
			if item != null and item.id == "entity_cargo" and str(meta.get("node_key", "")) == node_key \
					and int(meta.get("generation", -1)) == int(record.get("generation", -2)):
				inv.consume_from_slot(container, index)
				_refresh_entity_seal_visuals()
				return


func _refresh_entity_seal_visuals() -> void:
	if is_instance_valid(base_world) and is_instance_valid(base_world.resurrection_pod):
		var altar: BaseStation = base_world.resurrection_pod.entity_altar
		if is_instance_valid(altar):
			altar.call("show_seals", ENTITY_NODES.seals(EntityState.migrate(save_manager.data)))


func _track_entity_cargo_owner(meta: Dictionary, peer_id: int) -> void:
	if meta.has("node_key"):
		var state := EntityState.migrate(save_manager.data)
		var record: Dictionary = ENTITY_NODES.records(state).get(str(meta.node_key), {})
		if not ENTITY_NODES.valid_cargo(state, meta):
			return
		if peer_id > 0:
			_entity_cargo_owners[str(meta.node_key)] = peer_id
			record["holder"] = _entity_actor(peer_id)
		else:
			_entity_cargo_owners.erase(str(meta.node_key))
			record.erase("holder")
		state.revision = int(state.revision) + 1


func _tick_entity_cargo(delta: float, raid: Dictionary) -> void:
	_entity_cargo_clock += delta
	if _entity_cargo_clock < float(GameDB.entity_db.nodes.pulse_seconds):
		return
	_entity_cargo_clock = 0.0
	var state := EntityState.migrate(save_manager.data)
	var sources: Dictionary = {}
	for local_cargo: Dictionary in _list_entity_cargo():
		sources[str((local_cargo.meta as Dictionary).node_key)] = player.global_position
	for raw in get_tree().get_nodes_in_group("world_pickups"):
		var pickup := raw as WorldPickup
		if pickup != null and pickup.item_data != null and pickup.item_data.id == "entity_cargo" \
				and ENTITY_NODES.valid_cargo(state, pickup.meta_data):
			sources[str(pickup.meta_data.node_key)] = pickup.global_position
	for node_key: String in _entity_cargo_owners.keys():
		var peer_id := int(_entity_cargo_owners[node_key])
		var position := _get_network_actor_position(peer_id)
		if position.is_finite() and ENTITY_NODES.records(state).has(node_key) \
				and str(ENTITY_NODES.records(state)[node_key].status) == "extracted":
			sources[node_key] = position
		else:
			_entity_cargo_owners.erase(node_key)
	# Resolve persistent holders again after a reconnect changes their peer ID.
	if Net.mode == Net.MODE_HOST:
		for peer_id: int in Net.handshake_peers:
			var actor := _entity_actor(peer_id)
			for node_key: String in ENTITY_NODES.records(state):
				var record: Dictionary = ENTITY_NODES.records(state)[node_key]
				if str(record.status) == "extracted" and str(record.get("holder", "")) == actor:
					var position := _get_network_actor_position(peer_id)
					if position.is_finite():
						sources[node_key] = position
						_entity_cargo_owners[node_key] = peer_id
	for node_key: String in sources:
		var position: Vector3 = sources[node_key]
		NoiseBus.emit_authoritative_noise(position, "entity_cargo", 1.0, 0)
		raid.attention_precise = minf(100.0, float(raid.get("attention_precise", raid.attention)) \
			+ float(GameDB.entity_db.nodes.pulse_attention))
		raid.attention = floori(float(raid.attention_precise))
		_emit_entity_episode("ent_cargo_step", position)
	if not sources.is_empty():
		state.revision = int(state.revision) + 1
		_publish_entity_view(true)
	for record: Dictionary in ENTITY_NODES.records(state).values():
		if int(record.depth) == current_level and str(record.status) == "available":
			var position := ENTITY_NODES.position_of(record)
			if _entity_can_show_reply(position, 24.0):
				_emit_entity_episode("ent_node_pulse_" + str(record.aspect), position)


func _entity_occupied() -> Array[Vector3]:
	var positions: Array[Vector3] = [player.global_position]
	if save_manager != null:
		var levels: Dictionary = save_manager.data.get("level_entities", {})
		var entities: Dictionary = levels.get(str(current_level), {})
		for category in ["corpses", "pickups"]:
			for record in entities.get(category, []):
				if record is Dictionary and record.has("x") and record.has("z"):
					positions.append(Vector3(float(record.x), float(record.get("y", 0)), float(record.z)))
		for record in save_manager.get_doppelgangers_for_level(current_level):
			positions.append(Vector3(float(record.get("x", 0)), float(record.get("y", 0)), float(record.get("z", 0))))
	for group in ["enemies", "lootable_corpses", "world_pickups", "flares", "entity_node_stations"]:
		for node in get_tree().get_nodes_in_group(group):
			if node is Node3D:
				positions.append(node.global_position)
	if network_player_spawner != null:
		for avatar in (network_player_spawner.get("avatars_by_peer") as Dictionary).values():
			if is_instance_valid(avatar):
				positions.append(avatar.target_position)
	return positions


func _entity_can_start_threat(raid: Dictionary) -> bool:
	return float(raid.get("grace", 0.0)) <= 0.0 and float(raid.get("manifestation_rest", 0.0)) <= 0.0


func _start_entity_shared_rest(raid: Dictionary) -> void:
	if not raid.is_empty():
		raid.manifestation_rest = float(GameDB.entity_db.threat_tempo.shared_rest_seconds)


func _entity_threat_rest(seconds: float) -> float:
	var rules: Dictionary = GameDB.entity_db.threat_tempo
	var state := EntityState.migrate(save_manager.data)
	return seconds * (float(rules.quiet_rest_multiplier)
		- float(state.power) * float(rules.power_weight) / EntityState.MAX_POWER
		- float(state.raid.get("attention", 0)) * float(rules.attention_weight) / 100.0)


func _tick_entity_flare(delta: float, raid: Dictionary) -> void:
	if ENTITY_NODES.seals(EntityState.migrate(save_manager.data)).has("darkness"):
		return
	if current_level < int(GameDB.entity_db.flare.min_depth) or not is_instance_valid(world_manager):
		return
	var cfg: Dictionary = GameDB.entity_db.flare
	_entity_flare_cooldown = maxf(0.0, _entity_flare_cooldown - delta)
	if is_instance_valid(_entity_flare):
		if not _entity_flare.is_burning:
			_entity_flare = null
			return
		_entity_flare_elapsed += delta
		var rescued := _entity_flare_near_other(_entity_flare) or _entity_flashlight_at(_entity_flare.global_position)
		_entity_flare_rescue = _entity_flare_rescue + delta if rescued else 0.0
		if _entity_flare_rescue >= float(cfg.rescue_seconds):
			_emit_entity_episode("ent_flare_saved", _entity_flare.global_position)
		elif _entity_flare_elapsed >= _entity_flare_warning_seconds:
			if _entity_flare_light_protected(_entity_flare):
				_emit_entity_episode("ent_flare_saved", _entity_flare.global_position)
			else:
				var position := _entity_flare.global_position
				_entity_flare.extinguish_by_entity()
				_emit_entity_episode("ent_flare_out", position)
		else:
			return
		_entity_flare = null
		_entity_flare_cooldown = _entity_threat_rest(float(cfg.rest_seconds))
		_start_entity_shared_rest(raid)
		return
	_entity_flare = null
	if _entity_flare_cooldown > 0.0 or not _entity_possession.is_empty() or not _entity_fill.is_empty():
		return
	if not _entity_can_start_threat(raid) or not _entity_director.has_recent_threat_noise(current_level):
		return
	_entity_flare_cooldown = 5.0
	var noise_position := _entity_director.threat_noise_position(current_level)
	for raw in world_manager.active_flares:
		var flare := raw as FlareEntity
		if not is_instance_valid(flare) or not flare.is_burning or not flare.freeze:
			continue
		if flare.global_position.distance_to(noise_position) > 20.0 or _entity_flare_light_protected(flare):
			continue
		_entity_flare = flare
		_entity_flare_elapsed = 0.0
		_entity_flare_rescue = 0.0
		var stage := int(EntityState.migrate(save_manager.data).stage)
		var durations: Array = cfg.warning_seconds
		_entity_flare_warning_seconds = float(durations[clampi(stage, 0, durations.size() - 1)])
		var warning: String = ["ent_flare_starve_short", "ent_flare_starve_mid", "ent_flare_starve_long"][int(_entity_flare_warning_seconds) - 3]
		_emit_entity_episode(warning, flare.global_position)
		return


func _entity_flare_near_other(target: FlareEntity) -> bool:
	for raw in world_manager.active_flares:
		var flare := raw as FlareEntity
		if is_instance_valid(flare) and flare != target and flare.is_burning:
			if flare.global_position.distance_to(target.global_position) <= float(GameDB.entity_db.flare.radius):
				if world_manager.has_grid_los(flare.global_position, target.global_position):
					return true
	return false


func _entity_flare_light_protected(target: FlareEntity) -> bool:
	var position := target.global_position
	var radius := float(GameDB.entity_db.flare.radius)
	var lift_radius := float(GameDB.get_world_global().get("lift_safe_radius", 5.8))
	if mine_return_pad.global_position.distance_squared_to(position) <= lift_radius * lift_radius:
		return true
	if _entity_flare_near_other(target):
		return false
	if not player.is_dead and player.survival != null and player.survival.battery <= 0.0 \
			and player.global_position.distance_squared_to(position) <= radius * radius:
		return true
	if Net.mode == Net.MODE_HOST and network_player_spawner != null:
		for avatar: Node3D in (network_player_spawner.get("avatars_by_peer") as Dictionary).values():
			if is_instance_valid(avatar) and bool(avatar.call("is_network_target_valid")) and not bool(avatar.get("target_flashlight_on")) \
					and Vector3(avatar.get("target_position")).distance_squared_to(position) <= radius * radius:
				return true
	return false


func _tick_entity_possession(delta: float, raid: Dictionary) -> void:
	if ENTITY_NODES.seals(EntityState.migrate(save_manager.data)).has("parasite"):
		return
	if current_level < int(GameDB.entity_db.possession.min_depth) or not is_instance_valid(world_manager):
		return
	var cfg: Dictionary = GameDB.entity_db.possession
	_entity_possession_cooldown = maxf(0.0, _entity_possession_cooldown - delta)
	if not _entity_possession.is_empty():
		var stored_target: Variant = _entity_possession.get("target")
		var target: EnemyBase = stored_target as EnemyBase if is_instance_valid(stored_target) else null
		if not is_instance_valid(target) or target.is_dead():
			if is_instance_valid(target):
				_emit_entity_episode("ent_possession_leave", target.global_position)
			_entity_possession.clear()
			_entity_possession_light = 0.0
			_start_entity_shared_rest(raid)
			return
		if _entity_possession.phase == "travel":
			_entity_possession.elapsed = float(_entity_possession.elapsed) + delta
			if _entity_light_at(target.global_position):
				_emit_entity_episode("ent_possession_break", target.global_position)
				_entity_possession.clear()
				_entity_possession_cooldown = _entity_threat_rest(45.0)
				_start_entity_shared_rest(raid)
				return
			if float(_entity_possession.elapsed) >= float(cfg.travel_seconds):
				target.set_entity_possessed(true)
				target.health.died.connect(_on_entity_host_died.bind(target), CONNECT_ONE_SHOT)
				_entity_possession.phase = "bound"
				_entity_possession.elapsed = 0.0
				_emit_entity_episode("ent_possession_bind", target.global_position)
		else:
			if _entity_light_at(target.global_position):
				_entity_possession_light += delta
			else:
				_entity_possession_light = 0.0
			_entity_possession.elapsed = float(_entity_possession.elapsed) + delta
			if _entity_possession_light >= float(cfg.light_seconds):
				_finish_entity_possession(target, true, raid)
			elif float(_entity_possession.elapsed) >= float(cfg.release_seconds):
				_finish_entity_possession(target, false, raid)
		return
	if not _entity_fill.is_empty() or is_instance_valid(_entity_flare) or _entity_possession_cooldown > 0.0 \
			or not _entity_can_start_threat(raid) or not _entity_director.has_recent_threat_noise(current_level):
		return
	_entity_possession_cooldown = 5.0
	var noise_position := _entity_director.threat_noise_position(current_level)
	for raw in get_tree().get_nodes_in_group("enemies"):
		var enemy := raw as EnemyBase
		if enemy == null or not enemy.enemy_id in ["cave_mite", "pale_crawler", "cave_bat"] \
				or enemy.is_dead() or enemy.entity_possessed or enemy.state != EnemyBase.State.IDLE:
			continue
		if enemy.enemy_id == "pale_crawler" and current_level < 3:
			continue
		if enemy.enemy_id == "cave_bat" and current_level < 4:
			continue
		var distance := enemy.global_position.distance_to(noise_position)
		if distance < float(cfg.noise_min_distance) or distance > float(cfg.noise_max_distance):
			continue
		_entity_possession = {"target": enemy, "phase": "travel", "elapsed": 0.0}
		_entity_possession_light = 0.0
		_emit_entity_episode("ent_possession_seek", enemy.global_position)
		break


func _on_entity_host_died(enemy: EnemyBase) -> void:
	if _entity_possession.get("target") != enemy or not enemy.entity_possessed:
		return
	var raid: Dictionary = EntityState.migrate(save_manager.data).raid
	var lit := _entity_light_at(enemy.global_position)
	var can_transfer := current_level >= 5 or (current_level >= 2 and int(EntityState.migrate(save_manager.data).stage) >= 4)
	if not lit and can_transfer and not bool(_entity_possession.get("transferred", false)):
		var next: EnemyBase = null
		var nearest := 12.0
		for raw in get_tree().get_nodes_in_group("enemies"):
			var candidate := raw as EnemyBase
			if candidate == null or candidate == enemy or candidate.is_dead() or candidate.entity_possessed \
					or candidate.state != EnemyBase.State.IDLE or not candidate.enemy_id in ["cave_mite", "pale_crawler", "cave_bat"]:
				continue
			var distance := candidate.global_position.distance_to(enemy.global_position)
			if distance < nearest and world_manager.has_grid_los(enemy.global_position, candidate.global_position):
				next = candidate
				nearest = distance
		if next != null:
			_entity_possession = {"target": next, "phase": "travel", "elapsed": 0.0, "transferred": true}
			_entity_possession_light = 0.0
			_emit_entity_episode("ent_possession_seek", next.global_position)
			return
	_finish_entity_possession(enemy, lit or can_transfer or bool(_entity_possession.get("transferred", false)), raid, true)


func _entity_light_at(position: Vector3) -> bool:
	return _entity_flare_near(position, float(GameDB.entity_db.flare.radius)) or _entity_flashlight_at(position)


func _entity_flashlight_at(position: Vector3) -> bool:
	if not player.is_dead and player.is_flashlight_on \
			and (player.survival == null or player.survival.battery > 0.0) \
			and _entity_in_beam(player.get_node_or_null("Visuals/Flashlight") as SpotLight3D, position):
		return true
	if Net.mode == Net.MODE_HOST and network_player_spawner != null:
		for avatar: Node3D in (network_player_spawner.get("avatars_by_peer") as Dictionary).values():
			if is_instance_valid(avatar) and bool(avatar.call("is_network_target_valid")) and bool(avatar.get("target_flashlight_on")) \
					and _entity_in_beam(avatar.get_node_or_null("Visuals/Flashlight") as SpotLight3D, position):
				return true
	return false


func _entity_in_beam(light: SpotLight3D, position: Vector3) -> bool:
	if light == null:
		return false
	var ray := position - light.global_position
	return ray.length_squared() <= light.spot_range * light.spot_range \
		and (-light.global_transform.basis.z).angle_to(ray) <= deg_to_rad(light.spot_angle) \
		and world_manager.has_grid_los(light.global_position, position)


func _finish_entity_possession(enemy: EnemyBase, broken: bool, raid: Dictionary, dead: bool = false) -> void:
	if not dead:
		var callback := _on_entity_host_died.bind(enemy)
		if enemy.health.died.is_connected(callback):
			enemy.health.died.disconnect(callback)
		enemy.set_entity_possessed(false)
	_emit_entity_episode("ent_possession_break" if broken else "ent_possession_leave", enemy.global_position)
	if broken and not raid.is_empty():
		var state := EntityState.migrate(save_manager.data)
		var cfg: Dictionary = GameDB.entity_db.possession
		var reward := mini(int(cfg.reward), maxi(0, int(cfg.raid_reward_cap) - int(raid.get("possession_reward", 0))))
		var before := int(state.power)
		EntityState._apply(state, -reward, "possession", current_level)
		raid.possession_reward = int(raid.get("possession_reward", 0)) + before - int(state.power)
		save_manager.save_game()
		_publish_entity_view()
	_entity_possession.clear()
	_entity_possession_light = 0.0
	_entity_possession_cooldown = _entity_threat_rest(45.0)
	_start_entity_shared_rest(raid)


func _entity_routes_safe(cell: Vector2i) -> bool:
	if mine_return_pad == null or player == null:
		return false
	var actors: Array[Vector3] = []
	if not player.is_dead:
		actors.append(player.global_position)
	if Net.mode == Net.MODE_HOST and network_player_spawner != null:
		for avatar in (network_player_spawner.get("avatars_by_peer") as Dictionary).values():
			if is_instance_valid(avatar) and bool(avatar.call("is_network_target_valid")):
				actors.append(avatar.target_position)
	if actors.is_empty():
		return false
	for station in get_tree().get_nodes_in_group("entity_node_stations"):
		if station is Node3D and is_instance_valid(station):
			actors.append(station.global_position)
	return _entity_backfill.routes_preserved(world_manager, mine_return_pad.global_position, actors, cell)


func _tick_entity_fill(delta: float, raid: Dictionary) -> void:
	if ENTITY_NODES.seals(EntityState.migrate(save_manager.data)).has("strata"):
		return
	if current_level < 3 or not is_instance_valid(world_manager):
		return
	if not _entity_possession.is_empty() or is_instance_valid(_entity_flare):
		return
	_entity_fill_cooldown = maxf(0.0, _entity_fill_cooldown - delta)
	if not _entity_fill.is_empty():
		var cell: Vector2i = _entity_fill.cell
		var elapsed := float(_entity_fill.elapsed) + delta
		_entity_fill.elapsed = elapsed
		_entity_fill_check -= delta
		if elapsed < 8.0 and _entity_fill_check > 0.0:
			return
		_entity_fill_check = 0.2
		var position := Vector3(cell.x, 0.0, cell.y)
		position.y = world_manager.get_floor_height_at(position)
		if not _entity_backfill.safe_pocket(world_manager, cell, _entity_occupied()) \
				or _entity_flare_near(position, 5.0):
			_emit_entity_episode("ent_backfill_stop", position)
			_finish_entity_tide()
			_entity_fill.clear()
			_entity_fill_cooldown = 20.0
			return
		if elapsed >= 2.0 and not bool(_entity_fill.get("gravel", false)):
			_entity_fill.gravel = true
			_emit_entity_episode("ent_gravel_flow", position)
		if elapsed >= 8.0:
			if not _entity_routes_safe(cell):
				_emit_entity_episode("ent_backfill_stop", position)
				_finish_entity_tide()
				_entity_fill.clear()
				_entity_fill_cooldown = 20.0
				return
			_commit_entity_fill(cell, position)
			_finish_entity_tide()
			_entity_fill.clear()
			_entity_fill_cooldown = _entity_threat_rest(30.0)
		return
	if _entity_fill_cooldown > 0.0 or not _entity_can_start_threat(raid):
		return
	var state := EntityState.migrate(save_manager.data)
	var tide_ready := EntityState.tide_ready(state)
	if not tide_ready and not _entity_director.has_recent_threat_noise(current_level):
		return
	_entity_fill_cooldown = 5.0
	var noise_position := _entity_director.threat_noise_position(current_level)
	var origin := noise_position if noise_position.is_finite() else mine_return_pad.global_position
	var cell := _entity_backfill.choose(world_manager, origin, _entity_occupied())
	if cell.x == 2147483647 or not _entity_routes_safe(cell):
		return
	var position := Vector3(cell.x, world_manager.get_floor_height_at(Vector3(cell.x, 0, cell.y)), cell.y)
	if _entity_flare_near(position, 5.0):
		return
	_entity_fill = {"cell": cell, "elapsed": 0.0}
	_entity_fill_check = 0.0
	if tide_ready:
		_entity_fill["tide"] = true
		_emit_entity_episode("ent_tide_wave", position)
	_emit_entity_episode("ent_backfill_warning", position)


func _commit_entity_fill(cell: Vector2i, position: Vector3) -> void:
	var seed_value := int(Time.get_ticks_msec() % 2147483647)
	var result := world_manager.apply_brush(position, 0.49, 255.0, ChunkData.MaterialType.ROCK,
		true, true, true, -1.0, [], 1.0, seed_value)
	var versions: Dictionary = result.get("chunk_versions", {})
	if versions.is_empty():
		return
	Net.broadcast_entity_fill(position, seed_value, versions)
	_entity_backfill.consume(cell)
	_emit_entity_episode("ent_backfill_close", position)
	save_manager.save_game()


func _try_entity_reply_fill(cut: Vector3) -> void:
	var center := Vector2i(roundi(cut.x), roundi(cut.z))
	var occupied := _entity_occupied()
	for offset: Vector2i in [Vector2i.ZERO, Vector2i.RIGHT, Vector2i.LEFT, Vector2i.UP, Vector2i.DOWN]:
		var cell := center + offset
		var point := Vector3(cell.x, cut.y, cell.y)
		if point.distance_squared_to(mine_return_pad.global_position) < 144.0 \
				or not _entity_backfill.safe_pocket(world_manager, cell, occupied) \
				or _entity_flare_near(point, float(GameDB.entity_db.first_reply.flare_radius)) \
				or not _entity_routes_safe(cell):
			continue
		point.y = world_manager.get_floor_height_at(point)
		_commit_entity_fill(cell, point)
		return


func _finish_entity_tide() -> void:
	var state := EntityState.migrate(save_manager.data)
	_start_entity_shared_rest(state.raid)
	# A tide occupies one normal, fully checked backfill attempt.
	if not bool(_entity_fill.get("tide", false)):
		return
	if str(state.get("tide", {}).get("phase", "")) == "armed":
		EntityState.tide_discharge(state)
		save_manager.save_game()
		_publish_entity_view()


func _apply_remote_entity_fill(position: Vector3, seed_value: int, versions: Dictionary) -> void:
	if current_level > 0 and not _is_transitioning and is_instance_valid(world_manager):
		world_manager.apply_network_entity_fill(position, seed_value, versions)


func _entity_view() -> Dictionary:
	var state := EntityState.migrate(save_manager.data)
	var raid: Dictionary = state.raid
	return {"revision": int(state.revision), "power": int(state.power), "stage": int(state.stage),
		"tide": (state.get("tide", {}) as Dictionary).duplicate(true),
		"active_trials": _entity_trials.duplicate(true),
		"reached_maximum": bool(state.get("reached_maximum", false)),
		"deepest_unlocked": int(state.get("deepest_unlocked", 1)),
		"nodes": (state.get("nodes", {}) as Dictionary).duplicate(true),
		"node_rewards": (state.get("node_rewards", {}) as Dictionary).duplicate(true),
		"minimum": int(state.minimum),
		"seals": (state.get("seals", {}) as Dictionary).duplicate(true),
		"final_attempt": (state.get("final_attempt", {}) as Dictionary).duplicate(true),
		"journal": (state.journal as Array).duplicate(true),
		"attention": int(raid.get("attention", 0)), "raid": int(raid.get("number", 0)),
		"entered_mine": bool(raid.get("entered_mine", false)),
		"surface_generation_resonance": int(state.surface_generation_resonance)}


func on_entity_noise(position: Vector3, noise_id: String, multiplier: float, peer_id: int) -> void:
	if not _session_active or _is_transitioning or Net.is_client() or world_manager == null \
			or current_location != Location.MINE or not position.is_finite() or not is_finite(multiplier) \
			or GameDB.entity_db.get("attention", {}).is_empty() \
			or (save_manager.data.get("entity", {}).get("raid", {}) as Dictionary).is_empty():
		return
	_entity_director.hear(position, noise_id, multiplier, peer_id, current_level)


func _entity_can_show_reply(position: Vector3, distance: float) -> bool:
	var safe_radius := float(GameDB.get_world_global().get("lift_safe_radius", 5.8))
	if Vector2(position.x - mine_return_pad.global_position.x, position.z - mine_return_pad.global_position.z).length() <= safe_radius + 2.0:
		return false
	for enemy in get_tree().get_nodes_in_group("enemies"):
		if enemy is EnemyBase and enemy.state in [EnemyBase.State.CHASE, EnemyBase.State.ATTACK] \
				and enemy.global_position.distance_squared_to(position) <= distance * distance:
			return false
	if not player.is_dead and player.global_position.distance_squared_to(position) <= distance * distance \
			and (player.survival == null or player.survival.oxygen > 0.0):
		return true
	if Net.mode == Net.MODE_HOST and network_player_spawner != null:
		var avatars: Dictionary = network_player_spawner.get("avatars_by_peer")
		for avatar in avatars.values():
			if is_instance_valid(avatar) and bool(avatar.call("is_network_target_valid")) \
					and Vector3(avatar.get("target_position")).distance_squared_to(position) <= distance * distance:
				return true
	return false


func _entity_flare_near(position: Vector3, distance: float) -> bool:
	for flare in world_manager.active_flares:
		if is_instance_valid(flare) and flare.is_burning \
				and flare.global_position.distance_squared_to(position) <= distance * distance:
			var target: Vector3 = position.move_toward(flare.global_position, 0.7)
			if world_manager.has_grid_los(flare.global_position, target):
				return true
	return false


func _emit_entity_episode(sound_id: String, position: Vector3) -> void:
	_play_entity_episode(sound_id, position)
	Net.broadcast_entity_episode(sound_id, position)


func _entity_record_reply() -> void:
	EntityState.migrate(save_manager.data)["first_reply_seen"] = true
	save_manager.save_game()


func _play_entity_episode(sound_id: String, position: Vector3) -> void:
	if sound_id in ["ent_altar_burn", "ent_seal_set_strata", "ent_seal_set_parasite",
			"ent_seal_set_reaper", "ent_seal_set_darkness"]:
		if current_location == Location.BASE and sound_manager != null:
			sound_manager.play_3d_ex(sound_id, position, {"bus": SoundManager.BUS_CAVE,
				"max_distance": 15.0, "volume_db": -8.0})
			_refresh_entity_seal_visuals()
		return
	if current_level <= 0 or _is_transitioning or not is_instance_valid(world_manager) or sound_manager == null:
		return
	if sound_id in ["ent_tide_warning", "ent_tide_wave"]:
		_play_entity_tide_dust(position, _location_load_generation)
	var flare_warning := sound_id.begins_with("ent_flare_starve_")
	if flare_warning or sound_id in ["ent_flare_saved", "ent_flare_out"]:
		var duration := 0.0
		if flare_warning:
			var warning_stream := sound_manager.get_stream(sound_id)
			if warning_stream != null:
				duration = warning_stream.get_length()
		var closest: FlareEntity
		var closest_distance := 1.0
		for flare: FlareEntity in world_manager.active_flares:
			if not is_instance_valid(flare):
				continue
			var distance := flare.global_position.distance_squared_to(position)
			if distance < closest_distance:
				closest = flare
				closest_distance = distance
		if closest != null:
			closest.set_entity_warning(duration)
		if not flare_warning:
			_stop_entity_voice(_entity_flare_voice, "ent_flare_starve_")
			_entity_flare_voice = null
	if sound_id in ["ent_possession_bind", "ent_possession_break", "ent_possession_leave"]:
		_stop_entity_voice(_entity_possession_voice, "ent_possession_seek")
		_entity_possession_voice = null
	if sound_id == "ent_possession_seek" and DisplayServer.get_name() != "headless":
		var mote := MeshInstance3D.new()
		var mesh := SphereMesh.new()
		mesh.radius = 0.10
		mesh.height = 0.16
		var material := StandardMaterial3D.new()
		material.albedo_color = Color("#a52c58")
		material.emission_enabled = true
		material.emission = Color("#ff857a")
		material.emission_energy_multiplier = 1.5
		mesh.material = material
		mote.mesh = mesh
		world_manager.add_child(mote)
		var noise_position := _entity_director.threat_noise_position(current_level)
		mote.global_position = noise_position if noise_position.is_finite() else position + Vector3.RIGHT * 3.0
		mote.global_position.y = world_manager.get_floor_height_at(mote.global_position) + 0.12
		var destination := Vector3(position.x, world_manager.get_floor_height_at(position) + 0.12, position.z)
		var motion := mote.create_tween()
		motion.tween_property(mote, "global_position", destination, float(GameDB.entity_db.possession.travel_seconds))
		motion.tween_callback(mote.queue_free)
	if sound_id == "ent_backfill_stop":
		_entity_gravel_serial += 1
		if is_instance_valid(world_manager):
			for visual in world_manager.get_children():
				if visual.has_meta("entity_gravel"):
					visual.queue_free()
	if sound_id in ["ent_backfill_stop", "ent_backfill_close"]:
		_stop_entity_voice(_entity_gravel_voice, "ent_gravel_flow")
		_entity_gravel_voice = null
	if DisplayServer.get_name() == "headless":
		return
	var volume := -9.0
	if player != null and not world_manager.has_grid_los(player.global_position, position.move_toward(player.global_position, 0.7)):
		volume -= 8.0
	var priority := SoundManager.PRIO_PHANTOM
	if flare_warning or sound_id in ["ent_backfill_warning", "ent_possession_seek", "ent_tide_warning"]:
		priority += 1
	var voice := sound_manager.play_3d_ex(sound_id, position, {
		"bus": SoundManager.BUS_CAVE, "max_distance": 24.0, "unit_size": 4.0,
		"priority": priority, "volume_db": volume})
	if flare_warning:
		_entity_flare_voice = voice
	if sound_id == "ent_possession_seek":
		_entity_possession_voice = voice
	var depth_index := clampi(current_level - 1, 0, 4)
	var echo_trigger: String = ["ent_wall_reply", "ent_possession_bind", "ent_backfill_warning",
		"ent_backfill_warning", "ent_backfill_warning"][depth_index]
	if sound_id == echo_trigger:
		var echo: String = ["ent_echo_wet", "ent_echo_spores", "ent_echo_hot", "ent_echo_crystal",
			"ent_echo_lock"][depth_index]
		sound_manager.play_3d_ex(echo, position, {"bus": SoundManager.BUS_CAVE,
			"max_distance": 18.0, "unit_size": 3.0, "priority": SoundManager.PRIO_IDLE,
			"volume_db": volume - 10.0})
	if sound_id == "ent_gravel_flow":
		_make_entity_gravel(position)
		_entity_gravel_voice = voice
		_entity_gravel_serial += 1
		var serial := _entity_gravel_serial
		var generation := _location_load_generation
		var duration := float(GameDB.entity_db.first_reply.gravel_seconds)
		for i in ceili(duration * 2.0):
			if generation != _location_load_generation or not is_instance_valid(world_manager) \
					or _entity_gravel_serial != serial:
				break
			world_manager.emit_rock_impact_dust(position, 3)
			await get_tree().create_timer(0.5, false).timeout


func _stop_entity_voice(voice: AudioStreamPlayer3D, sound_prefix: String) -> void:
	if not is_instance_valid(voice):
		return
	for id: String in GameDB.entity_db.get("sounds", {}):
		if id.begins_with(sound_prefix) and voice.stream == sound_manager.get_stream(id):
			voice.stop()
			return


func _play_entity_tide_dust(origin: Vector3, generation: int) -> void:
	for step in 8:
		if generation != _location_load_generation or not is_instance_valid(world_manager):
			return
		var point := origin + Vector3(float(step) * 1.5, 0.0, 0.0)
		if world_manager.has_active_floor_at(point) and world_manager.is_cell_walkable_cached(roundi(point.x), roundi(point.z)):
			point.y = world_manager.get_floor_height_at(point) + 0.2
			world_manager.emit_rock_impact_dust(point, 2)
		await get_tree().create_timer(0.35, false).timeout


func _make_entity_gravel(position: Vector3) -> void:
	if DisplayServer.get_name() == "headless" or world_manager == null:
		return
	# Small, non-colliding stones mark the cut. Terrain changes begin in E-3.
	var stones := MultiMeshInstance3D.new()
	var batch := MultiMesh.new()
	batch.transform_format = MultiMesh.TRANSFORM_3D
	var rock := SphereMesh.new()
	rock.radial_segments = 5
	rock.rings = 3
	rock.radius = 0.12
	rock.height = 0.24
	var material := StandardMaterial3D.new()
	material.albedo_color = Color("#746955")
	material.roughness = 1.0
	rock.material = material
	batch.mesh = rock
	batch.instance_count = 24
	var rng := RandomNumberGenerator.new()
	rng.seed = int(position.x * 100 + position.z * 31)
	for i in batch.instance_count:
		var offset := Vector3(rng.randf_range(-0.7, 0.7), 0.0, rng.randf_range(-0.7, 0.7))
		var basis := Basis(Vector3.UP, rng.randf_range(0.0, TAU)).scaled(Vector3(1.0, 0.55, 0.8) * rng.randf_range(0.5, 1.3))
		batch.set_instance_transform(i, Transform3D(basis, offset))
	stones.multimesh = batch
	stones.set_meta("entity_gravel", true)
	world_manager.add_child(stones)
	stones.global_position = Vector3(position.x, world_manager.get_floor_height_at(position) + 0.08, position.z)
	stones.scale = Vector3(1.0, 0.01, 1.0)
	var tween := stones.create_tween()
	tween.tween_property(stones, "scale:y", 1.0, float(GameDB.entity_db.first_reply.gravel_seconds))
	tween.tween_interval(8.0)
	tween.tween_callback(stones.queue_free)


func _publish_entity_view(attention_only: bool = false) -> void:
	if not attention_only:
		_refresh_entity_seal_visuals()
	_refresh_entity_hud()
	if Net.mode != Net.MODE_HOST:
		return
	var state := EntityState.migrate(save_manager.data)
	var view := _entity_view() if not attention_only else {
		"revision": int(state.revision), "raid": int(state.raid.get("number", 0)),
		"attention": int(state.raid.get("attention", 0)), "attention_only": true,
	}
	Net.broadcast_entity_state(str(save_manager.data.get("world_id", "")), view)


func _send_entity_state(peer_id: int) -> void:
	if Net.mode == Net.MODE_HOST and save_manager != null and not save_manager.data.is_empty():
		Net.send_entity_state(peer_id, str(save_manager.data.get("world_id", "")), _entity_view())


func _apply_entity_view(world_id: String, view: Dictionary) -> void:
	if not Net.is_client() or save_manager == null or save_manager.data.is_empty() \
			or world_id != str(save_manager.data.get("world_id", "")):
		return
	var state := EntityState.migrate(save_manager.data)
	if int(view.get("revision", -1)) < int(state.revision):
		return
	if bool(view.get("attention_only", false)):
		if not state.raid.is_empty() and int(state.raid.number) == int(view.get("raid", 0)):
			state.revision = int(view.revision)
			state.raid.attention = int(view.get("attention", 0))
			_refresh_entity_hud()
		return
	for key in ["revision", "power", "stage", "surface_generation_resonance", "minimum"]:
		state[key] = int(view.get(key, state[key]))
	if view.get("tide") is Dictionary:
		state.tide = (view.tide as Dictionary).duplicate(true)
	if view.get("active_trials") is Dictionary:
		_entity_trials = (view.active_trials as Dictionary).duplicate(true)
	state.reached_maximum = bool(view.get("reached_maximum", false))
	state.deepest_unlocked = int(view.get("deepest_unlocked", 1))
	for key in ["nodes", "seals", "final_attempt", "node_rewards"]:
		if view.get(key) is Dictionary:
			state[key] = (view[key] as Dictionary).duplicate(true)
	_refresh_entity_seal_visuals()
	if view.get("journal") is Array:
		state.journal = (view.journal as Array).duplicate(true)
	state.raid = {} if int(view.get("raid", 0)) == 0 else {
		"number": int(view.raid), "attention": int(view.get("attention", 0)),
		"entered_mine": bool(view.get("entered_mine", false)),
	}
	_refresh_entity_hud()


func _refresh_entity_hud() -> void:
	if hotbar == null or save_manager == null or save_manager.data.is_empty():
		return
	var state := EntityState.migrate(save_manager.data)
	var raid: Dictionary = state.raid
	var paused := current_location == Location.SURFACE and bool(raid.get("entered_mine", false))
	var attention := int(raid.get("attention", 0)) if current_location == Location.MINE or paused else -1
	hotbar.update_entity_gauges(int(state.power), int(state.stage), attention, paused)


func _play_entity_wake() -> void:
	if not _pending_entity_wake or current_location != Location.BASE or base_world == null:
		return
	_pending_entity_wake = false
	if Net.mode != Net.MODE_OFFLINE and base_world.resurrection_pod != null:
		base_world.resurrection_pod.play_wake_anim()
	if sound_manager != null:
		sound_manager.play_2d("ent_pod_wake", -9.0, 0.0)
		_play_entity_second_breath(true)


func _on_surface_entity_breath(_intensity: float) -> void:
	if current_location != Location.SURFACE or sound_manager == null:
		return
	sound_manager.play_2d("ent_surface_breath", -13.0, 0.0)
	_play_entity_second_breath(false)


func _play_entity_second_breath(delayed: bool) -> void:
	var state := EntityState.migrate(save_manager.data)
	if not bool(state.get("reached_maximum", false)) and int(state.deepest_unlocked) < 5:
		return
	if Time.get_ticks_msec() < _entity_second_breath_next_ms:
		return
	_entity_second_breath_next_ms = Time.get_ticks_msec() + 180000
	if not Net.is_client() and not bool(state.get("second_breath_seen", false)):
		state["second_breath_seen"] = true
		EntityState._apply(state, 0, "second_breath", current_level)
		save_manager.save_game()
		_publish_entity_view()
	var generation := _location_load_generation
	if delayed:
		await get_tree().create_timer(0.5, false).timeout
	if generation == _location_load_generation and sound_manager != null:
		sound_manager.play_2d("ent_second_breath", -16.0, 0.0)


func _make_network_death_inventory_snapshot() -> Dictionary:
	if save_manager == null or player == null or player.inventory == null:
		return {}
	save_manager.capture_player_inventory(player.inventory)
	var snapshot: Variant = save_manager.player_profile.get("player_inventory", {})
	if not (snapshot is Dictionary):
		return {}
	return (snapshot as Dictionary).duplicate(true)


func _on_network_player_death_report_received(peer_id: int, death_pos: Vector3, location: int,
		level: int, inventory_snapshot: Dictionary, death_id: String) -> void:
	_network_player_death_events.report_received(self, peer_id, death_pos, location, level, inventory_snapshot, death_id)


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


func _apply_death_world_consequences(death_pos: Vector3, location: int, level: int,
		inv: InventoryComponent, event: Dictionary, guest_uuid: String = "") -> bool:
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
		_drop_entity_cargo_on_death(inv, death_pos)
		_spawn_hand_drops(inv, death_pos)
		var keep_ratio: float = randf_range(0.50, 0.75)
		var zombie_slots: Array[Dictionary] = _build_zombie_loot(inv, keep_ratio, false)
		# The local owner's installed modules survive the random loot selection.
		if not Net.is_client() and player != null and inv == player.inventory and player.survival:
			var suit: SuitSurvivalComponent = player.survival
			for slot: String in suit.suit_equipped:
				var module_id: String = suit.suit_equipped[slot]
				var item := GameDB.make_item_data("suit_module_" + module_id)
				if item == null or not suit.suit_owned.has(module_id):
					continue
				var token := SaveManager.make_corpse_uid()
				suit.suit_lost[module_id] = {"token": token, "level": level}
				zombie_slots.append({"item": item, "count": 1, "meta": {"suit_loss_token": token}})
				suit.suit_owned.erase(module_id)
			suit.suit_equipped.clear()
		elif not guest_uuid.is_empty():
			var state := NETWORK_SUIT_PROGRESS.host_state(self, guest_uuid)
			var equipped: Dictionary = state["suit_equipped"]
			var owned: Dictionary = state["suit_owned"]
			var lost: Dictionary = state["suit_lost"]
			for slot: String in equipped:
				var id: String = equipped[slot]
				var item := GameDB.make_item_data("suit_module_" + id)
				if item == null or not owned.has(id):
					continue
				var token := SaveManager.make_corpse_uid()
				lost[id] = {"token": token, "level": level}
				owned.erase(id)
				zombie_slots.append({"item": item, "count": 1, "meta": {"suit_loss_token": token}})
			equipped.clear()
			state["suit_revision"] += 1
			NETWORK_SUIT_PROGRESS.store(self, guest_uuid, state)
		var spawn_pos: Vector3 = death_pos
		var xz := Vector2(spawn_pos.x, spawn_pos.z)
		if xz.length() < 4.0:
			var dir2: Vector2 = xz.normalized() if xz.length() > 0.05 else Vector2(1.0, 0.0)
			spawn_pos = Vector3(dir2.x * 4.5, spawn_pos.y, dir2.y * 4.5)
		if world_manager.has_method("get_floor_height_at"):
			spawn_pos.y = float(world_manager.call("get_floor_height_at", spawn_pos))
		save_manager.add_doppelganger(level, spawn_pos, zombie_slots, event)
		save_manager.capture_level_entities(level, world_manager)
		return true

	return false


func _drop_entity_cargo_on_death(inv: InventoryComponent, position: Vector3) -> void:
	for container in ["backpack", "belt", "chest", "hand_right", "hand_left"]:
		var count := 1
		match container:
			"backpack": count = inv.backpack_slots.size()
			"belt": count = inv.belt_slots.size()
			"chest": count = inv.chest_slots.size()
		for index in count:
			var slot := inv.get_slot(container, index)
			var item: ItemData = slot.get("item") as ItemData
			if item == null or item.id != "entity_cargo":
				continue
			var meta: Dictionary = (slot.get("meta", {}) as Dictionary).duplicate(true)
			var ground: Variant = world_manager.find_active_ground_spawn(position, 0.2)
			var drop := position + Vector3.UP * 0.5
			if ground is Vector3:
				drop = (ground as Vector3) + Vector3.UP * 0.5
			world_manager.spawn_pickup(item, 1, drop, Vector3.ZERO, meta)
			_track_entity_cargo_owner(meta, 0)
			inv.consume_from_slot(container, index)


func _on_network_prop_snapshot_requested(peer_id: int) -> void:
	_network_world_props.send_snapshot(self, peer_id)


func _on_network_prop_snapshot_received(props: Array) -> void:
	_network_world_props.apply_snapshot(self, props)


func _on_network_prop_spawn_received(prop: Dictionary) -> void:
	_network_world_props.spawn_prop(self, prop)


func _on_network_prop_state_received(prop: Dictionary) -> void:
	_network_world_props.apply_state(self, prop)


func _on_network_prop_settled_received(net_id: int, pos: Vector3, rot: Vector3, vel: Vector3) -> void:
	_network_world_props.apply_settled(self, net_id, pos, rot, vel)


func _on_network_dynamite_explosion_received(pos: Vector3, radius: float, rock_color: Color, fx_tier: String) -> void:
	_network_world_props.show_dynamite_explosion(self, pos, radius, rock_color, fx_tier)


func _on_network_prop_remove_received(net_id: int) -> void:
	_network_world_props.remove_prop(self, net_id)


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
	_network_pickup_transactions.handle_drop_requested(self, peer_id, item_id, count, meta, pos, velocity, request_id)


func _on_network_flare_drop_requested(peer_id: int, pos: Vector3, velocity: Vector3, burn_left: float, lit: bool) -> void:
	_network_pickup_transactions.handle_flare_drop_requested(self, peer_id, pos, velocity, burn_left, lit)


func _find_world_pickup_by_net_id(net_id: int) -> WorldPickup:
	if net_id <= 0:
		return null
	for node in get_tree().get_nodes_in_group("world_pickups"):
		if node is WorldPickup and int(node.get("net_id")) == net_id:
			return node as WorldPickup
	return null


func _on_network_pickup_requested(peer_id: int, net_id: int, requested_count: int, request_id: int) -> void:
	_network_pickup_transactions.handle_pickup_requested(self, peer_id, net_id, requested_count, request_id)


func _on_network_pickup_commit_received(peer_id: int, request_id: int, accepted_count: int) -> void:
	_network_pickup_transactions.handle_pickup_commit(self, peer_id, request_id, accepted_count)


func _on_network_pickup_result_received(request_id: int, accepted: bool, prop: Dictionary) -> void:
	_network_pickup_transactions.handle_pickup_result(self, request_id, accepted, prop)


func _on_network_enemy_spawn_received(net_id: int, enemy_id: String, spawn_key: String,
		position: Vector3, yaw: float) -> void:
	_network_enemy_events.spawn_received(self, net_id, enemy_id, spawn_key, position, yaw)


func _on_network_enemy_despawn_received(net_id: int, reason: String) -> void:
	_network_enemy_events.despawn_received(self, net_id, reason)


func _on_network_enemy_snapshot_requested(peer_id: int) -> void:
	_network_enemy_events.snapshot_requested(self, peer_id)


func _on_network_enemy_snapshot_received(enemies: Array) -> void:
	_network_enemy_events.snapshot_received(self, enemies)


func _on_network_enemy_states_received(sequence: int, states: Array) -> void:
	_network_enemy_events.states_received(self, sequence, states)


func _on_network_enemy_died_received(net_id: int, enemy_id: String, spawn_key: String,
		death_position: Vector3, yaw: float, dismembered: bool) -> void:
	_network_enemy_events.died_received(self, net_id, enemy_id, spawn_key,
		death_position, yaw, dismembered)



func _on_network_enemy_damaged_received(net_id: int, amount: float, direction: Vector3,
		hit_position: Vector3, damage_type: int, crit: bool,
		current_health: float, max_health: float) -> void:
	_network_enemy_events.damaged_received(self, net_id, amount, direction,
		hit_position, damage_type, crit, current_health, max_health)


func _on_network_sound_event_requested(peer_id: int, position: Vector3, sound_id: String, sneaking: bool) -> void:
	_network_sound_events.sound_requested(self, peer_id, position, sound_id, sneaking)


func _on_network_laser_shot_requested(peer_id: int, origin: Vector3, direction: Vector3) -> void:
	if Net.mode != Net.MODE_HOST or current_location != Location.MINE or world_manager == null:
		return
	if network_player_spawner == null:
		return
	var avatars: Dictionary = network_player_spawner.get("avatars_by_peer")
	var avatar: Node3D = avatars.get(peer_id) as Node3D
	if avatar == null or not is_instance_valid(avatar):
		return
	if bool(avatar.get("is_network_dead")) or not bool(avatar.get("has_network_pose")):
		return
	var actor_position: Vector3 = avatar.get("target_position")
	var actor_yaw: float = float(avatar.get("target_yaw"))
	var equipped_tool: int = int(avatar.get("target_equipped_tool"))
	if equipped_tool != PlayerModelRig.EquippedTool.PISTOL:
		return
	if not actor_position.is_finite() or not is_finite(actor_yaw) or origin.distance_to(actor_position) > 2.5:
		return
	var flat_direction := Vector3(direction.x, 0.0, direction.z).normalized()
	var actor_forward := Vector3(-sin(actor_yaw), 0.0, -cos(actor_yaw)).normalized()
	if flat_direction.length_squared() < 0.001:
		return
	if actor_forward.dot(flat_direction) < cos(deg_to_rad(85.0)):
		return
	Net.relay_laser_shot(origin, direction, peer_id)


func _on_network_laser_shot_received(origin: Vector3, direction: Vector3) -> void:
	if world_manager == null or not is_instance_valid(world_manager):
		return
	var bolt := LaserBolt.new()
	bolt.damage_enabled = false
	world_manager.add_child(bolt)
	bolt.launch(origin, origin, direction)


func _on_network_sound_event_received(position: Vector3, sound_id: String, sneaking: bool) -> void:
	_network_sound_events.sound_received(self, position, sound_id, sneaking)


func _on_network_tool_loop_received(peer_id: int, loop_id: String, active: bool) -> void:
	if network_player_spawner == null:
		return
	var avatars: Dictionary = network_player_spawner.get("avatars_by_peer")
	var avatar: Node3D = avatars.get(peer_id) as Node3D
	if avatar != null and is_instance_valid(avatar) and avatar.has_method("set_network_audio_loop"):
		avatar.call("set_network_audio_loop", loop_id, active)


func _on_network_noise_requested(peer_id: int, noise_position: Vector3,
		noise_id: String, multiplier: float) -> void:
	_network_noise_events.noise_requested(self, peer_id, noise_position, noise_id, multiplier)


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


func _on_network_enemy_combat_result_received(request_id: int, accepted: bool, reason: String) -> void:
	_network_enemy_events.combat_result_received(self, request_id, accepted, reason)


func _on_network_enemy_combat_request_received(peer_id: int, request_id: int,
		attack_type: String, payload: Dictionary) -> void:
	_network_combat_events.handle_combat_request(self, peer_id, request_id, attack_type, payload)


func _on_network_player_death_confirmed(peer_id: int, death_pos: Vector3, location: int, level: int) -> void:
	_network_player_death_events.death_confirmed(self, peer_id, death_pos, location, level)


func _on_network_player_death_owner_committed(peer_id: int, first_mine_death: bool, death_id: String) -> void:
	_pending_entity_wake = first_mine_death
	_network_player_death_events.death_owner_committed(self, peer_id, death_id)


func _on_network_player_death_report_rejected(peer_id: int, reason: String) -> void:
	_network_player_death_events.report_rejected(self, peer_id, reason)


func _should_grant_respawn_tank(inv: InventoryComponent, location: int) -> bool:
	if location != Location.MINE and location != Location.SURFACE:
		return true
	return inv != null and inv.o2_tank_slot.get("item") != null


func _grant_respawn_kit(inv: InventoryComponent, grant_tank: bool) -> void:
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

	var tank: ItemData = db.call("make_item_data", "o2_tank") as ItemData if grant_tank else null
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
	player.revive_player()
	_pending_wake_fx = true
	_enter_level_session(0)


func _on_death_main_menu_requested() -> void:
	if not _is_player_dead:
		return
	if Net.mode != Net.MODE_OFFLINE:
		if not _network_death_owner_ready:
			return
		_reset_to_main_menu(true)
		_is_player_dead = false
		_network_death_owner_ready = false
		return
	_is_player_dead = false
	if death_screen:
		death_screen.hide_all()
	player.revive_player()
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
		var ground: Variant = world_manager.find_active_ground_spawn(pos, 0.18)
		if not (ground is Vector3):
			ground = world_manager.find_active_ground_spawn(death_pos, 0.18)
		if ground is Vector3:
			pos = (ground as Vector3) + Vector3.UP * 0.6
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
	var item: ItemData = sd.get("item") as ItemData
	if item == null or not InventoryComponent.has_durability_type(item.item_type):
		return sd
	var copy_sd: Dictionary = sd.duplicate(true)
	var meta: Dictionary = (copy_sd.get("meta", {}) as Dictionary).duplicate(true)
	var max_dur: float = maxf(1.0, float(meta.get("max_durability", 100.0)))
	var cur_dur: float = clampf(float(meta.get("durability", max_dur)), 0.0, max_dur)
	var loss: float = randf_range(min_loss, max_loss)
	meta["max_durability"] = max_dur
	meta["durability"] = maxf(cur_dur - loss, minf(cur_dur, max_dur * min_ratio))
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


func _spawn_doppelgangers(level_num: int, load_generation: int) -> void:
	_live_doppelgangers.clear()
	_remote_doppel_beacon = Vector3.INF
	_remote_doppel_beacon_level = 0
	_remote_doppel_beacon_ms = 0
	_doppel_beacon_timer = 0.0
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
		if bool(rec.get("legacy_floor", false)):
			pos.y = world_manager.get_floor_height_at(pos)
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
		if world_manager.stage_enemy_spawns:
			_report_enemy_warmup_progress(load_generation)
			await get_tree().process_frame
			if load_generation != _location_load_generation or not is_instance_valid(world_manager):
				return

	if spawned_any and player:
		player.status_message.emit("Маячок костюма ловит сигнал двойников на уровне.", 3.0)


func _on_doppelganger_killed(zombie_node: PlayerZombie, spawn_key: String) -> void:
	if Net.mode == Net.MODE_CLIENT or save_manager == null:
		return
	if zombie_node != null:
		_live_doppelgangers.erase(zombie_node)
	var record := save_manager.remove_doppelganger_by_key(spawn_key)
	if record.is_empty():
		return
	var death: Dictionary = record.get("entity_death", {})
	var saved_gain := int(death.get("gain", 0))
	var refund := EntityState.refund(EntityState.migrate(save_manager.data), saved_gain, current_level)
	if current_level > 0 and is_instance_valid(world_manager):
		save_manager.capture_level_entities(current_level, world_manager)
	save_manager.save_game()
	_publish_entity_view()
	if player:
		var message := GameDB.t("ENTITY_DOPPEL_REFUND") % refund if refund > 0 else GameDB.t("ENTITY_DOPPEL_KILLED")
		player.status_message.emit(message, 3.0)


func _nearest_doppel_position(origin: Vector3) -> Vector3:
	var nearest: Vector3 = Vector3.INF
	var best_dist: float = INF
	var alive: Array[PlayerZombie] = []
	for z in _live_doppelgangers:
		if z == null or not is_instance_valid(z):
			continue
		if z.has_method("is_dead") and bool(z.call("is_dead")):
			continue
		alive.append(z)
		var d: float = origin.distance_squared_to(z.global_position)
		if d < best_dist:
			best_dist = d
			nearest = z.global_position
	_live_doppelgangers = alive
	return nearest


func _tick_doppel_beacon(delta: float) -> void:
	if Net.mode != Net.MODE_HOST or not Net.handshake_complete \
			or current_location != Location.MINE or network_player_spawner == null:
		return
	_doppel_beacon_timer -= delta
	if _doppel_beacon_timer > 0.0:
		return
	_doppel_beacon_timer = DOPPEL_BEACON_INTERVAL
	var avatars: Dictionary = network_player_spawner.get("avatars_by_peer")
	for peer_raw in avatars:
		var avatar: Node3D = avatars[peer_raw] as Node3D
		if avatar == null or not is_instance_valid(avatar) or not bool(avatar.get("has_network_pose")) \
				or bool(avatar.get("is_network_dead")):
			continue
		var origin: Vector3 = avatar.get("target_position")
		if origin.is_finite():
			Net.send_doppel_beacon(int(peer_raw), current_level, _nearest_doppel_position(origin))


func _on_network_doppel_beacon_received(level: int, target_position: Vector3) -> void:
	if current_location != Location.MINE or current_level != level or _is_transitioning:
		return
	_remote_doppel_beacon = target_position
	_remote_doppel_beacon_level = level
	_remote_doppel_beacon_ms = Time.get_ticks_msec()


func _on_workbench_upgrade_purchased(upgrade_id: String) -> void:
	if upgrade_id in ["flare", "container"] and Net.mode == Net.MODE_HOST:
		_save_all_state()
		_broadcast_base_station_snapshot()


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
	EntityState.unlock(EntityState.migrate(save_manager.data), progression.max_unlocked_level)
	save_manager.save_game()
	_publish_entity_view()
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


func _recover_lost_suit_module(owner: Node, slot_idx: int) -> void:
	if Net.is_client() or player == null or player.survival == null or not is_instance_valid(owner) or not owner.is_in_group("lootable_corpses"):
		return
	var slot: Dictionary = owner.get_loot_slot(slot_idx)
	var item := slot.get("item") as ItemData
	if item == null or not item.id.begins_with("suit_module_"):
		return
	var id := item.id.trim_prefix("suit_module_")
	var suit := player.survival
	var loss: Dictionary = suit.suit_lost.get(id, {})
	var token: String = slot.get("meta", {}).get("suit_loss_token", "")
	if token.is_empty() or loss.get("token", "") != token or suit.suit_owned.has(id):
		return
	suit.suit_lost.erase(id)
	suit.suit_owned[id] = true
	owner.set_loot_slot(slot_idx, player.inventory._empty_slot())
	if not _save_all_state():
		suit.suit_owned.erase(id)
		suit.suit_lost[id] = loss
		owner.set_loot_slot(slot_idx, slot)
		save_manager.capture_player_survival(suit)
		save_manager.capture_level_entities(current_level, world_manager)
		return
	player.status_message.emit(GameDB.t("WB_SUIT_MODULE_RECOVERED", "Модуль возвращён в стойку."), 3.0)


func _take_slot_from_loot_owner(owner: Node, slot_idx: int) -> void:
	if player == null or player.inventory == null:
		return
	var sd: Dictionary = owner.get_loot_slot(slot_idx)
	if sd.get("meta", {}).has("suit_loss_token"):
		_recover_lost_suit_module(owner, slot_idx)
		return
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
		ItemContextMenuUI.ActionId.SPLIT_STACK:
			_open_stack_split_dialog(container_id, slot_idx, slot_data, ctx.get("loot_owner") as Node)
		ItemContextMenuUI.ActionId.DEPOSIT_AMOUNT:
			var chest := ctx.get("deposit_chest") as BaseStationsImpl.BaseChest
			if is_instance_valid(chest):
				_open_stack_split_dialog(container_id, slot_idx, slot_data, null, chest)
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


func _open_stack_split_dialog(container_id: String, slot_idx: int, slot_data: Dictionary, loot_owner: Node = null, deposit_chest: BaseStationsImpl.BaseChest = null) -> void:
	var item: ItemData = slot_data.get("item") as ItemData
	var stack_count: int = int(slot_data.get("count", 0))
	if item == null or item.max_stack <= 1 or stack_count <= 1:
		return
	var is_deposit := deposit_chest != null
	var source_meta: Dictionary = (slot_data.get("meta", {}) as Dictionary).duplicate(true)
	var source_inventory: InventoryComponent = player.inventory
	var dialog := ConfirmationDialog.new()
	dialog.title = ("Положить в сундук: %s" if is_deposit else "Разделить стак: %s") % item.display_name
	# Не используем dialog_text: встроенная подпись ConfirmationDialog конфликтует
	# с добавленным SpinBox и раздувает окно по высоте.
	dialog.dialog_text = ""
	dialog.ok_button_text = "Положить" if is_deposit else "Разделить"
	dialog.cancel_button_text = "Отмена"
	var amount_input := SpinBox.new()
	amount_input.min_value = 1
	amount_input.max_value = stack_count if is_deposit else stack_count - 1
	amount_input.step = 1
	amount_input.value = maxi(1, floori(stack_count / 2.0))
	amount_input.custom_minimum_size = Vector2(100, 32)
	amount_input.custom_maximum_size = Vector2(120, 36)
	amount_input.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	amount_input.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	amount_input.add_theme_constant_override("suffix", 0)
	# Ограничиваем высоту самого SpinBox: ConfirmationDialog в Godot 4.7
	# растягивает прямого дочернего Control в доступную высоту содержимого.
	var amount_row := CenterContainer.new()
	amount_row.custom_minimum_size = Vector2(120, 36)
	amount_row.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	amount_row.add_child(amount_input)
	dialog.add_child(amount_row)
	ui_layer.add_child(dialog)
	dialog.confirmed.connect(func() -> void:
		if is_deposit:
			_confirm_deposit_amount(deposit_chest, source_inventory, container_id, slot_idx, item, stack_count, source_meta, int(amount_input.value))
			dialog.queue_free()
			return
		var result: Dictionary = {}
		if Net.mode == Net.MODE_CLIENT and loot_owner is BaseStationsImpl.BaseChest:
			# BaseChestWindowUI exposes chest slots through the generic "loot" slot widget.
			# Route this before the local loot path so the client never mutates its replica.
			var request_id: int = Net.request_base_chest_transaction({
				"type": "chest_split_stack", "revision": Net.base_chest_revision,
				"station_key": "" if loot_owner.is_primary_chest else loot_owner.network_station_key,
				"slot": slot_idx, "count": int(amount_input.value)
			})
			result = {"ok": request_id > 0, "reason": "request_sent" if request_id > 0 else "request_failed"}
		elif Net.is_client() and loot_owner is BaseStation:
			result = {"ok": false, "reason": "station_operation_rejected"}
		elif container_id == "loot" and loot_owner != null and is_instance_valid(loot_owner):
			result = _split_external_loot_stack(loot_owner, slot_idx, int(amount_input.value))
		elif container_id == "chest" and Net.mode == Net.MODE_CLIENT:
			var request_id: int = Net.request_base_chest_transaction({
				"type": "chest_split_stack", "revision": Net.base_chest_revision,
				"slot": slot_idx, "count": int(amount_input.value)
			})
			result = {"ok": request_id > 0, "reason": "request_sent" if request_id > 0 else "request_failed"}
		else:
			result = player.inventory.split_stack(container_id, slot_idx, int(amount_input.value))
		if bool(result.get("ok", false)):
			player.status_message.emit("Разделено: %d шт. Осталось: %d шт." % [
				int(result.get("moved", 0)), int(result.get("remaining", 0))], 2.0)
		else:
			var reason: String = str(result.get("reason", ""))
			var message: String = "Не удалось разделить стак"
			if reason == "no_space":
				message = "Нет свободного слота для разделения"
			elif reason == "request_sent":
				message = "Запрос разделения отправлен хосту"
			elif reason == "request_failed":
				message = "Не удалось отправить запрос хосту"
			player.status_message.emit(message, 2.0)
		dialog.queue_free()
	)
	dialog.canceled.connect(func() -> void: dialog.queue_free())
	dialog.popup_centered(Vector2i(320, 150))


func _confirm_deposit_amount(chest: BaseStationsImpl.BaseChest, source_inventory: InventoryComponent, container_id: String, slot_idx: int, item: ItemData, stack_count: int, source_meta: Dictionary, amount: int) -> void:
	if not is_instance_valid(chest) or InventorySlotUI.active_loot_owner != chest \
			or not is_instance_valid(player) or player.inventory != source_inventory:
		return
	var current: Dictionary = source_inventory.get_slot(container_id, slot_idx)
	if current.get("item") != item or int(current.get("count", 0)) != stack_count \
			or current.get("meta", {}) != source_meta:
		player.status_message.emit("Стак изменился. Выберите количество заново", 2.0)
		return
	if Net.is_client():
		var window := chest.get_meta("chest_window_ui") as BaseChestWindowUI if chest.has_meta("chest_window_ui") else null
		if is_instance_valid(window) and window.request_client_quick_deposit(container_id, slot_idx, amount):
			return
	elif source_inventory.move_slot_to_loot(chest, container_id, slot_idx, amount):
		player.status_message.emit("Положено в сундук: %d шт." % amount, 2.0)
		return
	player.status_message.emit("Не удалось положить выбранное количество", 2.0)



func _split_external_loot_stack(owner: Node, slot_idx: int, amount: int) -> Dictionary:
	if not owner.has_method("get_loot_slot") or not owner.has_method("set_loot_slot") or not owner.has_method("get_loot_slot_count"):
		return {"ok": false, "reason": "invalid_source"}
	var source: Dictionary = owner.call("get_loot_slot", slot_idx)
	var item: ItemData = source.get("item") as ItemData
	var count: int = int(source.get("count", 0))
	var meta: Dictionary = source.get("meta", {}) as Dictionary
	if item == null or item.max_stack <= 1 or count <= 1 or not meta.is_empty():
		return {"ok": false, "reason": "not_splittable"}
	if amount <= 0 or amount >= count:
		return {"ok": false, "reason": "invalid_amount"}
	var destination_idx := -1
	for i in range(int(owner.call("get_loot_slot_count"))):
		if i == slot_idx:
			continue
		var candidate: Dictionary = owner.call("get_loot_slot", i)
		if candidate.get("item") == null or int(candidate.get("count", 0)) <= 0:
			destination_idx = i
			break
	if destination_idx < 0:
		return {"ok": false, "reason": "no_space"}
	var remainder := count - amount
	var next_source := source.duplicate(true)
	next_source["count"] = remainder
	owner.call("set_loot_slot", slot_idx, next_source)
	owner.call("set_loot_slot", destination_idx, {"item": item, "count": amount, "meta": {}})
	return {"ok": true, "moved": amount, "remaining": remainder}


func _reset_network_brush_session_state() -> void:
	_network_brush_commits.reset_session_state(self)


func _on_network_brush_session_started(_mode: int) -> void:
	_reset_network_brush_session_state()


func _on_network_brush_session_ended() -> void:
	if not _entity_node_vote.is_empty():
		_close_entity_node_vote(false)
	if _entity_node_vote_dialog_id != 0:
		_on_entity_node_vote_closed(_entity_node_vote_dialog_id, false)
	_reset_network_brush_session_state()


# T-41: only the host validates and applies shared terrain operations.
func _on_network_brush_request_received(peer_id: int, request_id: int, operation: Dictionary) -> void:
	var s0_started: int = MineTrace.start()
	if Net.mode != Net.MODE_HOST or world_manager == null or current_level <= 0 \
			or current_location != Location.MINE or _is_transitioning or NetUtil.in_barrier():
		Net.reject_brush_request(peer_id, request_id, "world_unavailable", operation)
		if s0_started >= 0:
			MineTrace.span(&"host_brush_request", s0_started, {"peer": peer_id, "request_id": request_id, "kind": operation.get("kind")})
		return
	if player == null or operation.is_empty() or operation.size() > 16:
		Net.reject_brush_request(peer_id, request_id, "invalid_payload", operation)
		if s0_started >= 0:
			MineTrace.span(&"host_brush_request", s0_started, {"peer": peer_id, "request_id": request_id, "kind": operation.get("kind")})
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
			if s0_started >= 0:
				MineTrace.span(&"host_brush_request", s0_started, {"peer": peer_id, "request_id": request_id, "kind": operation.get("kind")})
			return
		var avatars: Dictionary = network_player_spawner.get("avatars_by_peer")
		var avatar: Node3D = avatars.get(peer_id) as Node3D
		if avatar == null or not is_instance_valid(avatar):
			Net.reject_brush_request(peer_id, request_id, "unknown_peer", operation)
			if s0_started >= 0:
				MineTrace.span(&"host_brush_request", s0_started, {"peer": peer_id, "request_id": request_id, "kind": operation.get("kind")})
			return
		actor_position = avatar.get("target_position")
		actor_yaw = float(avatar.get("target_yaw"))
		equipped_tool = int(avatar.get("target_equipped_tool"))
		actor_dead = bool(avatar.get("is_network_dead"))
	if not is_finite(actor_position.x) or not is_finite(actor_position.y) \
			or not is_finite(actor_position.z) or not is_finite(actor_yaw):
		Net.reject_brush_request(peer_id, request_id, "invalid_area", operation)
		if s0_started >= 0:
			MineTrace.span(&"host_brush_request", s0_started, {"peer": peer_id, "request_id": request_id, "kind": operation.get("kind")})
		return
	if actor_dead:
		Net.reject_brush_request(peer_id, request_id, "dead", operation)
		if s0_started >= 0:
			MineTrace.span(&"host_brush_request", s0_started, {"peer": peer_id, "request_id": request_id, "kind": operation.get("kind")})
		return

	if typeof(operation.get("pos")) != TYPE_VECTOR3:
		Net.reject_brush_request(peer_id, request_id, "invalid_area", operation)
		if s0_started >= 0:
			MineTrace.span(&"host_brush_request", s0_started, {"peer": peer_id, "request_id": request_id, "kind": operation.get("kind")})
		return
	var pos: Vector3 = operation["pos"]
	var radius: float = float(operation.get("radius", 0.0))
	var strength: float = float(operation.get("strength", 0.0))
	if not is_finite(pos.x) or not is_finite(pos.y) or not is_finite(pos.z) \
			or absf(pos.x) > 100000.0 or absf(pos.z) > 100000.0 \
			or not is_finite(radius) or not is_finite(strength):
		Net.reject_brush_request(peer_id, request_id, "invalid_area", operation)
		if s0_started >= 0:
			MineTrace.span(&"host_brush_request", s0_started, {"peer": peer_id, "request_id": request_id, "kind": operation.get("kind")})
		return

	var kind: String = str(operation.get("kind", ""))
	var now_ms: int = Time.get_ticks_msec()
	var rate_key: String = "%d:%s" % [peer_id, kind]
	var minimum_interval_ms: int = 1200 if kind == "explosion" else (80 if kind in ["drill", "slag"] else 350)
	var previous_ms: int = int(_network_brush_rate_ms.get(rate_key, -1000000))
	if now_ms - previous_ms < minimum_interval_ms:
		Net.reject_brush_request(peer_id, request_id, "rate_limited", operation)
		if s0_started >= 0:
			MineTrace.span(&"host_brush_request", s0_started, {"peer": peer_id, "request_id": request_id, "kind": operation.get("kind")})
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
				if s0_started >= 0:
					MineTrace.span(&"host_brush_request", s0_started, {"peer": peer_id, "request_id": request_id, "kind": operation.get("kind")})
				return
			var dynamite_cfg: Dictionary = GameDB.get_weapon("dynamite")
			expected_radius = float(dynamite_cfg.get("blast_radius", 3.2))
			var expected_strength: float = -float(dynamite_cfg.get("blast_strength", 340.0))
			max_distance = 10.0
			if radius != expected_radius or not is_equal_approx(strength, expected_strength) \
					or actor_distance > max_distance:
				Net.reject_brush_request(peer_id, request_id, "invalid_explosion", operation)
				if s0_started >= 0:
					MineTrace.span(&"host_brush_request", s0_started, {"peer": peer_id, "request_id": request_id, "kind": operation.get("kind")})
				return
		"drill":
			if equipped_tool != PlayerModelRig.EquippedTool.DRILL:
				Net.reject_brush_request(peer_id, request_id, "tool_mismatch", operation)
				if s0_started >= 0:
					MineTrace.span(&"host_brush_request", s0_started, {"peer": peer_id, "request_id": request_id, "kind": operation.get("kind")})
				return
			expected_radius = player.dig_radius
			max_distance = player.dig_range + expected_radius + 0.85
			if duration < 0.03 or duration > 0.15 or strength >= 0.0 \
					or absf(strength) > player.dig_strength * duration * 6.0:
				Net.reject_brush_request(peer_id, request_id, "invalid_area", operation)
				if s0_started >= 0:
					MineTrace.span(&"host_brush_request", s0_started, {"peer": peer_id, "request_id": request_id, "kind": operation.get("kind")})
				return
			if typeof(operation.get("can_rock")) != TYPE_BOOL or typeof(operation.get("can_ore")) != TYPE_BOOL:
				Net.reject_brush_request(peer_id, request_id, "invalid_payload", operation)
				if s0_started >= 0:
					MineTrace.span(&"host_brush_request", s0_started, {"peer": peer_id, "request_id": request_id, "kind": operation.get("kind")})
				return
			can_rock = bool(operation.get("can_rock"))
			can_ore = bool(operation.get("can_ore"))
			if not can_rock and not can_ore:
				Net.reject_brush_request(peer_id, request_id, "invalid_cost", operation)
				if s0_started >= 0:
					MineTrace.span(&"host_brush_request", s0_started, {"peer": peer_id, "request_id": request_id, "kind": operation.get("kind")})
				return
			battery_cost = float(operation.get("battery_cost", -1.0))
			durability_cost = float(operation.get("durability_cost", -1.0))
			if not is_finite(battery_cost) or battery_cost < 0.0 \
					or battery_cost > player._dig_battery_per_sec * duration * 10.0 \
					or not is_equal_approx(durability_cost, 0.275 * duration):
				Net.reject_brush_request(peer_id, request_id, "invalid_cost", operation)
				if s0_started >= 0:
					MineTrace.span(&"host_brush_request", s0_started, {"peer": peer_id, "request_id": request_id, "kind": operation.get("kind")})
				return
			if slot_index < 0 or slot_index >= InventoryComponent.HOTBAR_SIZE:
				Net.reject_brush_request(peer_id, request_id, "invalid_payload", operation)
				if s0_started >= 0:
					MineTrace.span(&"host_brush_request", s0_started, {"peer": peer_id, "request_id": request_id, "kind": operation.get("kind")})
				return
		"pickaxe":
			if equipped_tool != PlayerModelRig.EquippedTool.PICKAXE:
				Net.reject_brush_request(peer_id, request_id, "tool_mismatch", operation)
				if s0_started >= 0:
					MineTrace.span(&"host_brush_request", s0_started, {"peer": peer_id, "request_id": request_id, "kind": operation.get("kind")})
				return
			expected_radius = player._pickaxe_dig_radius
			max_distance = player._pickaxe_dig_range + 0.85
			var actor_forward_2d := Vector2(-sin(actor_yaw), -cos(actor_yaw))
			var target_direction_2d := Vector2(pos.x - actor_position.x, pos.z - actor_position.z).normalized()
			if actor_forward_2d.dot(target_direction_2d) < cos(deg_to_rad(player._pickaxe_arc_deg)):
				Net.reject_brush_request(peer_id, request_id, "out_of_range", operation)
				if s0_started >= 0:
					MineTrace.span(&"host_brush_request", s0_started, {"peer": peer_id, "request_id": request_id, "kind": operation.get("kind")})
				return
			push_dir = Vector3(sin(actor_yaw), 0.0, cos(actor_yaw))
			if strength >= 0.0 or absf(strength) > player._pickaxe_dig_strength * 2.0:
				Net.reject_brush_request(peer_id, request_id, "invalid_area", operation)
				if s0_started >= 0:
					MineTrace.span(&"host_brush_request", s0_started, {"peer": peer_id, "request_id": request_id, "kind": operation.get("kind")})
				return
			upgrade_lvl = int(operation.get("upgrade_lvl", -1))
			if upgrade_lvl < 0 or upgrade_lvl > 4:
				Net.reject_brush_request(peer_id, request_id, "invalid_payload", operation)
				if s0_started >= 0:
					MineTrace.span(&"host_brush_request", s0_started, {"peer": peer_id, "request_id": request_id, "kind": operation.get("kind")})
				return
			material_whitelist = InventoryComponent.get_pickaxe_allowed_materials(upgrade_lvl)
			ore_strength_mult = player._pickaxe_ore_dig_mult
			durability_cost = float(operation.get("durability_cost", -1.0))
			if not is_equal_approx(durability_cost, 1.8) or slot_index < 0 \
					or slot_index >= InventoryComponent.HOTBAR_SIZE:
				Net.reject_brush_request(peer_id, request_id, "invalid_cost", operation)
				if s0_started >= 0:
					MineTrace.span(&"host_brush_request", s0_started, {"peer": peer_id, "request_id": request_id, "kind": operation.get("kind")})
				return
		"slag":
			expected_radius = player.slag_radius
			max_distance = player.dig_range + expected_radius + 2.0
			if duration < 0.03 or duration > 0.15 or strength <= 0.0 \
					or strength > player.slag_strength * duration * 1.10:
				Net.reject_brush_request(peer_id, request_id, "invalid_area", operation)
				if s0_started >= 0:
					MineTrace.span(&"host_brush_request", s0_started, {"peer": peer_id, "request_id": request_id, "kind": operation.get("kind")})
				return
			slag_cost = float(operation.get("slag_cost", -1.0))
			if not is_finite(slag_cost) or not is_equal_approx(slag_cost, duration * player.slag_dump_speed):
				Net.reject_brush_request(peer_id, request_id, "invalid_cost", operation)
				if s0_started >= 0:
					MineTrace.span(&"host_brush_request", s0_started, {"peer": peer_id, "request_id": request_id, "kind": operation.get("kind")})
				return
			if actor_distance < player.slag_min_distance or actor_distance > max_distance:
				Net.reject_brush_request(peer_id, request_id, "out_of_range", operation)
				if s0_started >= 0:
					MineTrace.span(&"host_brush_request", s0_started, {"peer": peer_id, "request_id": request_id, "kind": operation.get("kind")})
				return
			mode_material = ChunkData.MaterialType.SLAG
		_:
			Net.reject_brush_request(peer_id, request_id, "invalid_payload", operation)
			if s0_started >= 0:
				MineTrace.span(&"host_brush_request", s0_started, {"peer": peer_id, "request_id": request_id, "kind": operation.get("kind")})
			return

	if not is_equal_approx(radius, expected_radius) or actor_distance > max_distance:
		Net.reject_brush_request(peer_id, request_id, "out_of_range", operation)
		if s0_started >= 0:
			MineTrace.span(&"host_brush_request", s0_started, {"peer": peer_id, "request_id": request_id, "kind": operation.get("kind")})
		return
	var center_chunk := Vector2i(
		floori(pos.x / float(ChunkData.CHUNK_SIZE)),
		floori(pos.z / float(ChunkData.CHUNK_SIZE))
	)
	if not world_manager.active_chunks.has(center_chunk):
		Net.reject_brush_request(peer_id, request_id, "invalid_area", operation)
		if s0_started >= 0:
			MineTrace.span(&"host_brush_request", s0_started, {"peer": peer_id, "request_id": request_id, "kind": operation.get("kind")})
		return

	var op_id: int = Net.next_brush_op_id()
	if op_id <= 0:
		Net.reject_brush_request(peer_id, request_id, "world_unavailable", operation)
		if s0_started >= 0:
			MineTrace.span(&"host_brush_request", s0_started, {"peer": peer_id, "request_id": request_id, "kind": operation.get("kind")})
		return
	var op_seed: int = world_manager.make_brush_op_seed(op_id)
	var result: Dictionary = world_manager.apply_brush(
		pos, expected_radius, strength, mode_material, can_rock, can_ore,
		true, -1.0, material_whitelist, ore_strength_mult, op_seed
	)

	if kind in ["pickaxe", "drill"]:
		talents.dig(peer_id, result)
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
	if s0_started >= 0:
		MineTrace.span(&"host_brush_request", s0_started, {"peer": peer_id, "request_id": request_id, "kind": operation.get("kind")})


func _on_network_brush_commit_received(commit: Dictionary) -> void:
	var s0_started: int = MineTrace.start()
	if current_location != Location.MINE:
		if s0_started >= 0:
			MineTrace.span(&"brush_commit_apply", s0_started, {"peer": commit.get("requester_peer_id"), "request_id": commit.get("request_id"), "op_id": commit.get("op_id"), "op_seed": commit.get("op_seed"), "versions": commit.get("chunk_versions"), "rock": commit.get("rock_removed"), "ore": commit.get("ore_collected")})
		return
	_network_brush_commits.apply_commit(self, commit)
	if s0_started >= 0:
		MineTrace.span(&"brush_commit_apply", s0_started, {"peer": commit.get("requester_peer_id"), "request_id": commit.get("request_id"), "op_id": commit.get("op_id"), "op_seed": commit.get("op_seed"), "versions": commit.get("chunk_versions"), "rock": commit.get("rock_removed"), "ore": commit.get("ore_collected")})


func _brush_chunk_versions_match(local_versions: Dictionary, host_versions: Dictionary) -> bool:
	return _network_brush_commits.chunk_versions_match(local_versions, host_versions)


func _on_network_brush_rejected(request_id: int, reason: String, _operation: Dictionary) -> void:
	if MineTrace.enabled:
		MineTrace.mark(&"brush_reject_receive", {"request_id": request_id, "reason": reason})
	_network_brush_commits.handle_rejected(self, request_id, reason)


func _on_network_handshake_succeeded(peer_id: int) -> void:
	_network_session_events.handshake_succeeded(self, peer_id)



func _on_network_elevator_action_requested(_peer_id: int, action: String, value: int) -> void:
	_network_elevator_events.action_requested(self, _peer_id, action, value)

func _on_network_elevator_state_received(selected_level: int, max_unlocked_level: int) -> void:
	_network_elevator_events.state_received(self, selected_level, max_unlocked_level)

func _on_network_base_chest_transaction_result_received(_request_id: int, accepted: bool, snapshot: Dictionary, _revision: int, _reason: String) -> void:
	_network_base_chest.transaction_result_received(self, _request_id, accepted, snapshot, _revision, _reason)
	var operation_id: String = Net.get_resolved_chest_operation_id(_request_id)
	var record: Dictionary = Net.get_unresolved_base_chest_transactions().get(operation_id, {})
	var operation: Dictionary = record.get("operation", {})
	if operation.get("type", "") in ["chest_withdraw", "chest_deposit", "workbench_craft", "station_filter", "station_ration", "station_refill"]:
		_on_network_base_chest_operations_reconciled(Net.base_chest_transaction_owner_id, {operation_id: record}, [], _revision)


var _chest_withdrawal_retry_scheduled: bool = false

func _schedule_chest_withdrawal_retry() -> void:
	if Net.mode != Net.MODE_CLIENT or _applying_client_chest_recovery or _chest_withdrawal_retry_scheduled:
		return
	_chest_withdrawal_retry_scheduled = true
	_retry_chest_withdrawals.call_deferred()


func _retry_chest_withdrawals() -> void:
	_chest_withdrawal_retry_scheduled = false
	if not _session_active or Net.mode != Net.MODE_CLIENT or not Net.handshake_complete or Net.client_chest_world_id.is_empty():
		return
	var pending: Dictionary = Net.get_unresolved_base_chest_transactions()
	var withdrawals: Dictionary = {}
	for operation_id in pending:
		var record: Dictionary = pending[operation_id]
		var operation: Dictionary = record.get("operation", {})
		if record.get("world_id", "") == Net.client_chest_world_id \
				and record.get("state", "") == "host_resolved_inventory_pending" \
				and (operation.get("type", "") == "chest_withdraw" or operation.get("type", "") == "workbench_craft" or bool(operation.get("escrow", false))):
			withdrawals[operation_id] = record
	if not withdrawals.is_empty():
		_on_network_base_chest_operations_reconciled(Net.base_chest_transaction_owner_id, withdrawals, [], Net.base_chest_revision, false)


func _place_chest_withdrawal(operation: Dictionary, item: ItemData, amount: int, meta: Dictionary) -> int:
	var inventory: InventoryComponent = player.inventory
	var container: String = str(operation.get("target_container", ""))
	var index: int = int(operation.get("target_index", -1))
	var single: bool = container in InventoryComponent.SINGLE_EQUIP_CONTAINERS
	var regular: bool = container in ["backpack", "belt", "chest"]
	if (single and index == 0 or regular and index >= 0 and index < inventory._get_array_for_container(container).size()) \
			and inventory.can_accept_in_container(container, item, meta):
		var target: Dictionary = inventory.get_slot(container, index)
		var target_item: ItemData = target.get("item") as ItemData
		var current_count: int = int(target.get("count", 0))
		var capacity: int = 0
		if target_item == null:
			capacity = 1 if single else item.max_stack
		elif regular and target_item.id == item.id and meta.is_empty() and (target.get("meta", {}) as Dictionary).is_empty():
			capacity = maxi(0, item.max_stack - current_count)
		var moved: int = mini(amount, capacity)
		if moved > 0:
			inventory.set_slot_direct(container, index, {"item": item, "count": current_count + moved, "meta": meta.duplicate(true)})
			amount -= moved
	return inventory.add_item(item, amount, meta)

func _prepare_client_chest_payment(operation: Dictionary) -> bool:
	if operation.get("type", "") != "workbench_craft":
		return _prepare_client_chest_deposit(operation)
	if player == null or player.inventory == null or save_manager == null:
		return false
	var inventory: InventoryComponent = player.inventory
	var personal: Dictionary = operation.get("personal", {})
	var plan: Variant = RESOURCE_PAYMENT.plan(personal, inventory, null)
	if not plan is Array:
		return false
	save_manager.capture_player_inventory(inventory)
	var previous: Dictionary = save_manager.player_profile["player_inventory"].duplicate(true)
	_applying_client_chest_recovery = true
	RESOURCE_PAYMENT.apply(plan, inventory, null)
	var saved: bool = CLIENT_CHEST_RECOVERY.commit_inventory(save_manager, inventory, str(operation["operation_id"]), Net.client_chest_world_id, 1, player.survival)
	if not saved:
		save_manager.player_profile["player_inventory"] = previous
		save_manager.restore_player_inventory(inventory)
	_applying_client_chest_recovery = false
	return saved


func _reconcile_workbench_craft(operation_id: String, operation: Dictionary, accepted: bool, checkpoint: Dictionary) -> bool:
	if CLIENT_CHEST_RECOVERY.has_applied(checkpoint, operation_id):
		return true
	var pending: Dictionary = checkpoint.get("withdrawal_remaining", {})
	if not pending.has(operation_id):
		return not accepted
	var inventory: InventoryComponent = player.inventory
	var items: Array[Dictionary] = []
	var is_repair: bool = operation.get("recipe_id", "") == CraftRecipes.SUIT_REPAIR_ID
	var repair_steps := 0
	if accepted and is_repair:
		repair_steps = CraftRecipes.suit_repair_steps_from_operation(operation)
		if player.survival == null or repair_steps <= 0:
			return false
	elif accepted and operation.get("recipe_id", "") != "suit_progress":
		var recipe: Dictionary = CraftRecipes.get_recipe(str(operation.get("recipe_id", "")))
		if recipe.is_empty():
			return false
		var make_item: Callable = recipe["make_item"]
		items.append({"item": make_item.call(), "count": int(recipe["out_count"]), "meta": recipe.get("out_meta", {})})
	elif not accepted:
		var personal: Dictionary = operation.get("personal", {})
		for item_id in personal:
			items.append({"item": GameDB.make_item_data(item_id), "count": int(personal[item_id]), "meta": {}})
	save_manager.capture_player_inventory(inventory)
	var previous: Dictionary = save_manager.player_profile["player_inventory"].duplicate(true)
	_applying_client_chest_recovery = true
	var previous_integrity: float = 0.0
	var previous_elapsed: float = 0.0
	var previous_breaches := 0
	var previous_patches: Array[float] = []
	if accepted and is_repair:
		previous_integrity = player.survival.integrity
		previous_elapsed = player.survival.zero_integrity_elapsed
		previous_breaches = player.survival.breaches
		previous_patches.assign(player.survival.patch_seconds_left)
		player.survival.repair_suit_at_station(repair_steps)
	var granted: bool = true
	for entry in items:
		var item: ItemData = entry["item"] as ItemData
		if item == null or inventory.get_add_capacity(item, entry["count"], entry["meta"]) < int(entry["count"]):
			granted = false
			break
		if inventory.add_item(item, entry["count"], entry["meta"]) != 0:
			granted = false
			break
	var saved: bool = granted and CLIENT_CHEST_RECOVERY.commit_inventory(save_manager, inventory, operation_id, Net.client_chest_world_id, 0, player.survival)
	if not saved:
		save_manager.player_profile["player_inventory"] = previous
		save_manager.restore_player_inventory(inventory)
		if accepted and is_repair:
			player.survival.integrity = previous_integrity
			player.survival.zero_integrity_elapsed = previous_elapsed
			player.survival.breaches = previous_breaches
			player.survival.patch_seconds_left.assign(previous_patches)
			save_manager.capture_player_survival(player.survival)
			player.survival.breaches_changed.emit(previous_breaches)
			player.survival.stats_changed.emit()
	_applying_client_chest_recovery = false
	if saved and is_repair:
		if workbench_window != null:
			workbench_window.show_repair_result.call_deferred(accepted)
		if accepted and is_instance_valid(base_world) and is_instance_valid(base_world.suit_bench):
			base_world.suit_bench.play_repair()
		var pct: int = roundi(player.survival.integrity / maxf(player.survival.max_integrity, 0.01) * 100.0)
		player.status_message.emit(GameDB.t("WB_SUIT_DONE") % pct if accepted else GameDB.t("WB_REPAIR_REJECTED"), 4.0)
	elif saved and operation.get("recipe_id", "") == "suit_progress":
		if is_instance_valid(workbench_window) and workbench_window.visible:
			workbench_window.refresh()
		player.status_message.emit("Стенд подтвердил операцию." if accepted else "Стенд отклонил операцию. Ресурсы возвращены.", 4.0)
	elif saved:
		player.status_message.emit("Предметы созданы." if accepted else "Крафт отменён. Ресурсы возвращены.", 4.0)
	return saved


func _prepare_client_chest_deposit(operation: Dictionary) -> bool:
	if player == null or player.inventory == null or save_manager == null:
		return false
	var inventory: InventoryComponent = player.inventory
	var container: String = str(operation.get("source_container", ""))
	var index: int = int(operation.get("source_index", -1))
	var amount: int = int(operation.get("count", 0))
	var slot: Dictionary = inventory.get_slot(container, index)
	var item: ItemData = slot.get("item") as ItemData
	var count: int = int(slot.get("count", 0))
	if item != null and count <= 0 and container in InventoryComponent.SINGLE_EQUIP_CONTAINERS:
		count = 1
	if item == null or amount <= 0 or amount > count or item.id != operation.get("item_id", "") \
			or slot.get("meta", {}) != operation.get("meta", {}):
		return false
	save_manager.capture_player_inventory(inventory)
	var previous: Dictionary = save_manager.player_profile["player_inventory"].duplicate(true)
	_applying_client_chest_recovery = true
	if amount == count:
		inventory.set_slot_direct(container, index, inventory._empty_slot())
		inventory._relink_or_clear_empty_ref(container, index, item.id)
	else:
		slot["count"] = count - amount
	var saved: bool = CLIENT_CHEST_RECOVERY.commit_inventory(save_manager, inventory, str(operation["operation_id"]), Net.client_chest_world_id, amount, player.survival)
	if not saved:
		save_manager.player_profile["player_inventory"] = previous
		save_manager.restore_player_inventory(inventory)
		player.status_message.emit("Не удалось сохранить перенос в сундук.", 5.0)
	inventory.inventory_changed.emit()
	inventory.canisters_changed.emit(inventory.get_ore_fill(), inventory.get_slag_fill())
	_applying_client_chest_recovery = false
	return saved


func _on_network_base_chest_operations_reconciled(owner_id: String, resolved_operations: Dictionary, unresolved_ids: Array, _revision: int, report_waiting: bool = true) -> void:
	if Net.mode != Net.MODE_CLIENT or owner_id != Net.base_chest_transaction_owner_id or player == null or player.inventory == null or save_manager == null or Net.client_chest_world_id.is_empty():
		return
	var safely_reconciled: Array = []
	var manual_count: int = 0
	var waiting_for_space: bool = false
	var checkpoint: Dictionary = CLIENT_CHEST_RECOVERY.load_checkpoint(str(save_manager.data.get("world_id", "")))
	for raw_operation_id in resolved_operations.keys():
		var operation_id: String = str(raw_operation_id)
		var recovery: Dictionary = resolved_operations[operation_id] as Dictionary
		var operation: Dictionary = recovery.get("operation", {}) as Dictionary
		var record_world: String = str(recovery.get("world_id", ""))
		if not record_world.is_empty() and record_world != Net.client_chest_world_id:
			continue
		var status: Dictionary = recovery.get("status", recovery.get("host_status", {})) as Dictionary
		if not bool(status.get("resolved", false)):
			continue
		var op_type: String = str(operation.get("type", ""))
		var accepted: bool = bool(status.get("accepted", false))
		if op_type == "workbench_craft":
			if _reconcile_workbench_craft(operation_id, operation, accepted, checkpoint):
				safely_reconciled.append(operation_id)
				checkpoint = CLIENT_CHEST_RECOVERY.load_checkpoint(Net.client_chest_world_id)
			else:
				waiting_for_space = true
			continue
		var escrow_deposit: bool = op_type in ["chest_deposit", "station_refill"] and bool(operation.get("escrow", false))
		var pending_counts: Dictionary = checkpoint.get("withdrawal_remaining", {})
		if not accepted and (not escrow_deposit or not pending_counts.has(operation_id)):
			# A durable host rejection means no client item delta was authorized.
			safely_reconciled.append(operation_id)
			continue
		if op_type in ["chest_slot_move", "chest_split_stack", "chest_withdraw_recovery", "station_filter", "station_ration"]:
			# These host-only chest mutations have no player-inventory delta.
			safely_reconciled.append(operation_id)
			continue
		if op_type not in ["chest_withdraw", "chest_deposit", "station_refill"]:
			manual_count += 1
			continue
		if CLIENT_CHEST_RECOVERY.has_applied(checkpoint, operation_id):
			safely_reconciled.append(operation_id)
			continue
		var item_id: String = str(operation.get("item_id", ""))
		var item_db: Node = get_tree().root.get_node_or_null("GameDB")
		var item: ItemData = item_db.call("make_item_data", item_id) as ItemData if item_db != null else null
		var amount: int = int(operation.get("count", 0))
		if item == null or amount <= 0:
			manual_count += 1
			continue
		save_manager.capture_player_inventory(player.inventory)
		var previous_inventory: Dictionary = (save_manager.player_profile.get("player_inventory", {}) as Dictionary).duplicate(true)
		var meta: Dictionary = operation.get("meta", {}) as Dictionary
		var mutation_ok: bool = false
		_applying_client_chest_recovery = true
		var remaining: int = 0
		if escrow_deposit and accepted and op_type != "station_refill":
			mutation_ok = pending_counts.has(operation_id)
		elif op_type == "chest_withdraw" or escrow_deposit:
			var pending_amount: int = int(pending_counts.get(operation_id, amount))
			if pending_amount <= 0 or pending_amount > amount:
				_applying_client_chest_recovery = false
				manual_count += 1
				continue
			if op_type == "station_refill" and accepted:
				meta = meta.duplicate(true)
				meta["charge"] = float(meta.get("charge", 0.0)) + float(operation.get("refill_amount", 0.0))
			var placement: Dictionary = operation
			if escrow_deposit:
				placement = {"target_container": operation.get("source_container", ""), "target_index": operation.get("source_index", -1)}
			remaining = _place_chest_withdrawal(placement, item, pending_amount, meta)
			if remaining == pending_amount:
				_applying_client_chest_recovery = false
				waiting_for_space = true
				continue
			mutation_ok = true
		else:
			# New deposit intents identify the exact source slot. Legacy intents
			# without this identity remain manual to avoid removing a different stack.
			var source_container: String = str(operation.get("source_container", ""))
			var source_index: int = int(operation.get("source_index", -1))
			var source_count_before: int = int(operation.get("source_count_before", -1))
			if not source_container.is_empty() and source_index >= 0 and source_count_before >= amount:
				var source_slot: Dictionary = player.inventory.get_slot(source_container, source_index)
				var source_item: ItemData = source_slot.get("item") as ItemData
				var source_count: int = int(source_slot.get("count", 0))
				if source_count <= 0 and source_item != null and source_container in ["battery", "o2_tank", "ore_canister", "slag_canister", "backpack_equip", "hand_right", "hand_left"]:
					source_count = 1
				var source_meta: Dictionary = source_slot.get("meta", {}) as Dictionary
				var expected_left: int = source_count_before - amount
				var source_matches: bool = source_item != null and source_item.id == item_id and source_meta == meta
				# Reconnect can restore a checkpoint already reflecting the deposit,
				# while its operation ID is still awaiting acknowledgement. Stamp the
				# exact post-state without subtracting the stack a second time.
				var already_deposited: bool = (expected_left == 0 and source_item == null and source_count == 0) \
					or (expected_left > 0 and source_matches and source_count == expected_left)
				if already_deposited:
					mutation_ok = true
				elif source_matches and source_count == source_count_before:
					if expected_left <= 0:
						player.inventory.set_slot_direct(source_container, source_index, player.inventory._empty_slot())
						player.inventory._relink_or_clear_empty_ref(source_container, source_index, item_id)
					else:
						source_slot["count"] = expected_left
						player.inventory.inventory_changed.emit()
					mutation_ok = true
		if not mutation_ok:
			save_manager.player_profile["player_inventory"] = previous_inventory
			save_manager.restore_player_inventory(player.inventory)
			_applying_client_chest_recovery = false
			manual_count += 1
			continue
		if CLIENT_CHEST_RECOVERY.commit_inventory(save_manager, player.inventory, operation_id, Net.client_chest_world_id, remaining, player.survival):
			if remaining == 0:
				safely_reconciled.append(operation_id)
			else:
				waiting_for_space = true
			checkpoint = CLIENT_CHEST_RECOVERY.load_checkpoint(Net.client_chest_world_id)
			if op_type == "chest_withdraw" or escrow_deposit:
				player.inventory.inventory_changed.emit()
				player.inventory.canisters_changed.emit(player.inventory.get_ore_fill(), player.inventory.get_slag_fill())
			_applying_client_chest_recovery = false
		else:
			save_manager.player_profile["player_inventory"] = previous_inventory
			save_manager.restore_player_inventory(player.inventory)
			_applying_client_chest_recovery = false
			manual_count += 1
	if not safely_reconciled.is_empty() and not Net.acknowledge_base_chest_inventory_reconciled(safely_reconciled):
		player.status_message.emit("Сундук: локальный журнал не удалось подтвердить; сохранено для повторной сверки.", 6.0)
	if waiting_for_space and report_waiting:
		player.status_message.emit("Освободите место в инвентаре для ожидающих предметов.", 6.0)
	if manual_count > 0:
		player.status_message.emit("Сундук: %d операция(и) требуют ручной сверки (тип операции, нехватка места или ошибка сохранения)." % manual_count, 6.0)
	if not unresolved_ids.is_empty():
		player.status_message.emit("Сундук: %d операция(и) не подтверждены хостом; автоматический повтор отключён." % unresolved_ids.size(), 6.0)

func _on_network_base_chest_snapshot_received(snapshot: Dictionary) -> void:
	_network_base_chest.snapshot_received(self, snapshot)

func _on_network_base_chest_transaction_requested(peer_id: int, operation: Dictionary, request_id: int) -> void:
	_network_base_chest.transaction_requested(self, peer_id, operation, request_id)

func _on_network_base_chest_operation_status_requested(peer_id: int, owner_id: String, requested_world_id: String, operation_ids: Array) -> void:
	# The per-world A/B envelope is authoritative after T-60.5.13 integration.
	# The legacy CFG journal is only a compatibility fallback for IDs absent
	# from the durable store; it must never override a committed A/B outcome.
	if save_manager == null or requested_world_id.is_empty() or requested_world_id != save_manager.data.get("world_id", ""):
		return
	if base_world == null or base_world.chest == null:
		return
	var durable_state: Dictionary = BaseChestTransactionStore.load_latest(requested_world_id)
	if durable_state.is_empty():
		return
	var journal: Dictionary = durable_state.get("operation_journal", {})
	var owner_operations: Dictionary = journal.get(owner_id, {})
	var response: Dictionary = {}
	var cancelled: Dictionary = {}
	for operation_id in operation_ids:
		var key: String = str(operation_id)
		var status: Dictionary = owner_operations.get(key, {})
		if bool(status.get("resolved", false)):
			response[key] = status
		elif owner_operations.has(key) or owner_operations.size() < 10000:
			# Requests and status queries share the ordered reliable channel.
			# A durable cancellation prevents a later request from committing.
			var cancellation: Dictionary = {"resolved": true, "accepted": false, "state": "rejected",
				"reason": "cancelled_uncommitted", "revision": _base_chest_revision,
				"created_unix": int(Time.get_unix_time_from_system())}
			owner_operations[key] = cancellation
			cancelled[key] = cancellation
	var snapshot: Dictionary = base_world.chest.get_save_data()
	if not cancelled.is_empty():
		journal[owner_id] = owner_operations
		if BaseChestTransactionStore.save_state(requested_world_id, _base_chest_revision, snapshot, journal):
			Net._base_chest_host_operation_status[owner_id] = owner_operations.duplicate(true)
			response.merge(cancelled)
	Net.send_base_chest_operation_status(peer_id, owner_id, response, snapshot, _base_chest_revision)

func _on_network_base_chest_change_requested(_peer_id: int, _snapshot: Dictionary, _expected_revision: int, request_id: int) -> void:
	_network_base_chest.legacy_change_requested(self, _peer_id, _snapshot, _expected_revision, request_id)

func _on_base_chest_changed() -> void:
	if _applying_network_chest_snapshot or not Net.handshake_complete or base_world == null or base_world.chest == null:
		return
	var snapshot: Dictionary = base_world.chest.get_save_data()
	if Net.mode == Net.MODE_HOST:
		_base_chest_revision += 1
		Net.broadcast_base_chest_snapshot(snapshot, _base_chest_revision)
	elif Net.mode == Net.MODE_CLIENT:
		Net.request_base_chest_change(snapshot, _base_chest_revision)

func _on_network_player_pose_received(peer_id: int, stamp: int, world_position: Vector3, yaw: float, flashlight_on: bool, moving: bool, equipped_tool: int, sneaking: bool, pistol_battery_present: bool, has_ore_canister: bool, ore_fill_ratio: float, has_slag_canister: bool, slag_fill_ratio: float, has_backpack: bool, suit_powered: bool, patch_progress: float, suit_leaking: bool, helping: bool) -> void:
	_network_session_events.player_pose_received(self, peer_id, stamp, world_position, yaw, flashlight_on, moving, equipped_tool, sneaking, pistol_battery_present, has_ore_canister, ore_fill_ratio, has_slag_canister, slag_fill_ratio, has_backpack, suit_powered, patch_progress, suit_leaking, helping)

func _on_network_peer_left(peer_id: int) -> void:
	# Chest request IDs are scoped to a connected peer. Drop that peer's
	# deduplication history when its session ends; a later peer may reuse the ID.
	_base_chest_processed_request_ids.erase(peer_id)
	_network_lifecycle.peer_left(self, peer_id)

func _on_network_session_ended() -> void:
	_network_lifecycle.session_ended(self)


# T-43: route authoritative chunk snapshot transport through the active mine world.
func _on_network_chunk_snapshot_requested(peer_id: int, coord: Vector2i) -> void:
	if Net.mode != Net.MODE_HOST or world_manager == null or not is_instance_valid(world_manager):
		return
	var snapshot: Dictionary = world_manager.build_network_chunk_snapshot(coord)
	if not snapshot.is_empty():
		Net.send_network_chunk_snapshot(peer_id, snapshot)


# T-43: answer lightweight audits and recover only on checksum mismatch.
func _on_network_chunk_checksum_requested(peer_id: int, coord: Vector2i) -> void:
	if Net.mode != Net.MODE_HOST or world_manager == null or not is_instance_valid(world_manager):
		return
	var audit: Dictionary = world_manager.build_network_chunk_checksum(coord)
	if not audit.is_empty():
		Net.send_network_chunk_checksum(peer_id, coord, int(audit.get("chunk_version", 0)), str(audit.get("checksum", "")))


func _on_network_chunk_checksum_received(coord: Vector2i, _host_chunk_version: int, host_checksum: String) -> void:
	if Net.mode != Net.MODE_CLIENT or world_manager == null or not is_instance_valid(world_manager):
		return
	var initial_check: bool = world_manager.mark_network_chunk_checksum_received(coord)
	if world_manager.initial_chunk_checksum_first and not world_manager.active_chunks.has(coord):
		return
	var local_audit: Dictionary = world_manager.build_network_chunk_checksum(coord)
	var matches_bytes: bool = not local_audit.is_empty() and str(local_audit.get("checksum", "")) == host_checksum
	var needs_snapshot: bool = not matches_bytes or (initial_check and int(local_audit.get("chunk_version", -1)) != _host_chunk_version)
	if MineTrace.enabled and initial_check:
		MineTrace.mark(&"initial_chunk_checksum", MineTrace.chunk_fields(coord, _host_chunk_version).merged({
			"matches_bytes": matches_bytes, "needs_snapshot": needs_snapshot,
		}))
	if needs_snapshot:
		if MineTrace.enabled:
			MineTrace.mark(&"checksum_mismatch", MineTrace.chunk_fields(coord, _host_chunk_version))
		Net.request_network_chunk_snapshot(coord)


func _on_network_chunk_snapshot_received(snapshot: Dictionary) -> void:
	if Net.mode != Net.MODE_CLIENT or world_manager == null or not is_instance_valid(world_manager):
		return
	if world_manager.conditional_chunk_sync:
		return
	if not world_manager.apply_network_chunk_snapshot(snapshot):
		var x: Variant = snapshot.get("coord_x")
		var z: Variant = snapshot.get("coord_z")
		if x is int and z is int and x >= -1000000 and x <= 1000000 and z >= -1000000 and z <= 1000000:
			world_manager.mark_network_chunk_snapshot_rejected(Vector2i(x, z))
		print_debug("T-43: rejected chunk snapshot; checksum audit may retry")


func _on_conditional_chunk_requested(peer_id: int, coord: Vector2i, request_id: int, level: int, seed_value: int, version: int, checksum: String) -> void:
	if Net.mode == Net.MODE_HOST and is_instance_valid(world_manager):
		world_manager.answer_conditional_chunk(peer_id, coord, request_id, level, seed_value, version, checksum)


func _on_conditional_chunk_received(coord: Vector2i, request_id: int, brush_watermark: int, snapshot: Dictionary) -> void:
	if Net.mode == Net.MODE_CLIENT and is_instance_valid(world_manager) and world_manager.conditional_chunk_sync:
		world_manager.accept_conditional_chunk_reply(coord, request_id, brush_watermark, snapshot)

func _validate_guest_flashlight(peer: int, optics: Array) -> Array:
	if optics.size() != 3 or save_manager == null:
		return []
	var profile: Dictionary = save_manager.guest_profiles.get(Net.talent_uuid(peer), {})
	var equipped: Dictionary = profile.get("flashlight_equipped", {})
	var owned: Array = profile.get("flashlight_owned", [])
	var config: Dictionary = GameDB.get_weapon("flashlight")
	var slots := ["lens", "emitter", "filter"]
	var catalogs := ["lenses", "emitters", "filters"]
	var result: Array = ["", "", ""]
	for index in slots.size():
		if not optics[index] is String:
			continue
		var id: String = optics[index]
		var slot: String = slots[index]
		if id.length() > 40 or not config.get(catalogs[index], {}).has(id):
			continue
		if progression == null or progression.flashlight_tier < int(config.module_slots[slot].tier):
			continue
		if id == equipped.get(slot, "") or (slot == "filter" and id in owned):
			result[index] = id
	return result


func _flashlight_avatar(peer: int) -> Node:
	if network_player_spawner == null:
		return null
	var avatars: Dictionary = network_player_spawner.get("avatars_by_peer")
	var avatar: Variant = avatars.get(peer)
	return avatar if is_instance_valid(avatar) else null


func _apply_remote_flashlight(peer: int, optics: Array) -> void:
	var avatar := _flashlight_avatar(peer)
	if avatar:
		avatar.apply_flashlight_optics(optics, progression)


func _play_remote_flashlight_flash(peer: int) -> void:
	var avatar := _flashlight_avatar(peer)
	if avatar:
		avatar.play_flashlight_flash()


func _apply_guest_flashlight_flash(peer: int) -> void:
	var avatar := _flashlight_avatar(peer)
	if not is_instance_valid(world_manager) or not avatar or not avatar.is_network_target_valid() or not avatar.target_flashlight_on:
		return
	var config: Dictionary = GameDB.get_weapon("flashlight").get("flash", {})
	var now := Time.get_ticks_msec()
	if now < int(avatar.next_flash_msec) or avatar.flashlight_filter_id() in config.get("blocked_filters", []):
		return
	avatar.next_flash_msec = now + int(float(config.get("cooldown_sec", 0.0)) * 1000.0)
	for enemy: Node in get_tree().get_nodes_in_group("enemies"):
		if enemy is CaveMite and enemy.world_manager == world_manager:
			if avatar.flashlight_exposure(enemy.global_position, world_manager) > 0.0:
				enemy.blind_by_flashlight(float(config.get("blind_sec", 0.0)))
	avatar.play_flashlight_flash()
	Net.broadcast_flashlight_flash(peer)
