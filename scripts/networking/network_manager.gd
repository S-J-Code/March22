# res://scripts/networking/network_manager.gd
extends Node

const MineTrace = preload("res://scripts/world/mine_s0_trace.gd")
## Центральная точка управления сетевой сессией.
## На этом этапе сеть поднимает транспорт и хранит режим; игровой мир остаётся прежним.

signal session_started(mode: int)
signal session_ended
signal peer_joined(peer_id: int)
signal peer_left(peer_id: int)
signal connection_status_changed(status: String)
signal connection_failed

const MODE_OFFLINE: int = NetUtil.MODE_OFFLINE
const MODE_HOST: int = NetUtil.MODE_HOST
const MODE_CLIENT: int = NetUtil.MODE_CLIENT

const DEFAULT_PORT: int = 2456
const MAX_CLIENTS: int = 3
const DEFAULT_MAX_CLIENTS: int = MAX_CLIENTS
const HANDSHAKE_TIMEOUT_MS: int = 30000
const PEER_TIMEOUT_MIN_MS: int = 15000
const PEER_TIMEOUT_MAX_MS: int = 20000
const RECONNECT_PROBE_MIN_MS: int = 2000
const RECONNECT_PROBE_MAX_MS: int = 4000
const DUPLICATE_PEER_WAIT_MS: int = 8000
const IDENTITY_CONFIG_PATH: String = "user://network_identity.cfg"
const LOCAL_TEST_IDENTITY_ENV: String = "MARCH22_NETWORK_INSTANCE_ID"

var mode: int = MODE_OFFLINE
var local_player: Node3D = null
var patch_help: Node
var raid: Node = null
var multiplayer_peer: MultiplayerPeer = null
var session_status: String = "offline"
var connected_peers: Dictionary = {}
var handshake_peers: Dictionary = {}
# T-26: shared location and confirmed death state are held by the listen-server.
var authoritative_location: int = -1
var authoritative_level: int = -1
var pending_death_peers: Dictionary = {}
var confirmed_death_peers: Dictionary = {}

const PROTOCOL_VERSION: int = 57
signal guest_suit_state_received(state: Dictionary)

func send_guest_suit_state(peer_id: int, world_id: String, state: Dictionary) -> void:
	if mode == MODE_HOST and connected_peers.has(peer_id):
		_rpc_guest_suit_state.rpc_id(peer_id, world_id, state)

@rpc("authority", "call_remote", "reliable")
func _rpc_guest_suit_state(world_id: String, state: Dictionary) -> void:
	if mode == MODE_CLIENT and world_id == client_chest_world_id:
		guest_suit_state_received.emit(state)
const LiquidPacket = preload("res://scripts/networking/liquid_packet.gd")
const GuestMotionBudget = preload("res://scripts/networking/net_guest_motion_budget.gd")
var _guest_motion_by_peer: Dictionary = {}
var GAME_VERSION: String = str(ProjectSettings.get_setting("application/config/version", "0.0.1"))
var handshake_complete: bool = false
var remote_protocol_version: int = -1
var local_uuid: String = ""
var local_name: String = "Player"
var _handshake_started_ms: int = 0
var _handshake_deadline_by_peer: Dictionary = {}
var _peer_uuid_by_id: Dictionary = {}
var _waiting_for_disconnect: Dictionary = {}
var _peer_name_by_id: Dictionary = {}
var _guest_profile_received_at: Dictionary = {}
const MAX_GUEST_PROFILE_BYTES: int = 64 * 1024
var _data_hash_cache: String = ""

signal handshake_succeeded(peer_id: int)
signal handshake_rejected(peer_id: int, reason: String)
signal shared_expedition_started(slot: String, seed: int)
signal shared_expedition_loaded(save_data: Dictionary, guest_profile: Dictionary)
signal guest_profile_received(world_id: String, uuid: String, profile: Dictionary)
signal base_chest_snapshot_received(snapshot: Dictionary)
signal base_chest_change_requested(peer_id: int, snapshot: Dictionary, expected_revision: int, request_id: int)
signal base_chest_transaction_rejected(request_id: int, current_revision: int)
signal base_chest_revision_received(revision: int)
signal base_station_snapshot_received(world_id: String, buildings: Array, stations: Dictionary, progression_state: Dictionary)
signal base_construction_requested(peer_id: int, world_id: String, blueprint_id: String, pos: Vector3, rotation_steps: int, revision: int)
signal base_construction_result_received(accepted: bool)
signal base_station_action_requested(peer_id: int, world_id: String, station_key: String, action: String)
# T-23: item-level chest transaction protocol. Legacy snapshot requests remain temporarily
# available until the inventory UI is migrated in the following commits.
signal base_chest_transaction_requested(peer_id: int, operation: Dictionary, request_id: int)
signal base_chest_transaction_result_received(request_id: int, accepted: bool, snapshot: Dictionary, revision: int, reason: String)
signal base_chest_operation_status_requested(peer_id: int, owner_id: String, world_id: String, operation_ids: Array)
signal base_chest_operations_reconciled(owner_id: String, resolved_operations: Dictionary, unresolved_ids: Array, revision: int)
var _resolved_chest_request_operations: Dictionary = {}
const BASE_CHEST_OPERATION_STATUS_BATCH_SIZE: int = 128
const BASE_CHEST_HOST_STATUS_PATH: String = "user://base_chest_host_operation_status.cfg"
var _base_chest_host_operation_status: Dictionary = {}
var _base_chest_transaction_request_id: int = 0
const BASE_CHEST_CLIENT_JOURNAL_PATH: String = "user://base_chest_transaction_journal.cfg"
var base_chest_transaction_owner_id: String = ""
var client_chest_world_id: String = ""
var prepare_client_chest_payment: Callable
var _next_chest_status_check_ms: int = 0
var _base_chest_client_journal: Dictionary = {}
var _base_chest_journal_request_map: Dictionary = {}
# Monotonic request sequence per peer prevents replaying an already processed
# reliable transaction packet after reconnect/resend.
var _last_chest_transaction_request_by_peer: Dictionary = {}
var base_chest_revision: int = 0
var _base_chest_request_id: int = 0

# T-41: host-authoritative terrain brush operations.
var _brush_request_id: int = 0
var _next_brush_op_id: int = 0
var last_received_brush_op_id: int = 0
var _next_conditional_chunk_id: int = 0
var _last_brush_request_by_peer: Dictionary = {}
var _brush_result_cache: Dictionary = {}
var _brush_result_order: Array[String] = []
const MAX_BRUSH_RESULT_CACHE: int = 256

# T-50: host-issued enemy IDs are unique for the lifetime of a network session.
var _next_enemy_net_id: int = 0
var _enemy_combat_request_id: int = 0
var _last_enemy_combat_request_by_peer: Dictionary = {}
var _enemy_combat_result_cache: Dictionary = {}
var _enemy_combat_result_order: Array[String] = []
const MAX_ENEMY_COMBAT_RESULT_CACHE: int = 256
signal enemy_spawn_received(net_id: int, enemy_id: String, spawn_key: String, position: Vector3, yaw: float)
signal enemy_despawn_received(net_id: int, reason: String)
signal enemy_snapshot_requested(peer_id: int)
signal enemy_snapshot_received(enemies: Array)
signal enemy_states_received(sequence: int, states: Array)
signal doppel_beacon_received(level: int, target_position: Vector3)
signal enemy_died_received(net_id: int, enemy_id: String, spawn_key: String, position: Vector3, yaw: float, dismembered: bool)
signal talent_command(peer: int, action: String, revision: int, plan: Array)
signal talent_update(snapshot: Dictionary, action: String, payload: Array)
signal talent_kill(peer: int, enemy: String, amount: int, reward_multiplier: float)
signal enemy_combat_request_received(peer_id: int, request_id: int, attack_type: String, payload: Dictionary)
signal enemy_combat_result_received(request_id: int, accepted: bool, reason: String)
signal enemy_damaged_received(net_id: int, amount: float, direction: Vector3, hit_position: Vector3, damage_type: int, crit: bool, current_health: float, max_health: float)
signal noise_requested(peer_id: int, position: Vector3, noise_id: String, multiplier: float)
signal sound_event_requested(peer_id: int, position: Vector3, sound_id: String, sneaking: bool)
signal sound_event_received(position: Vector3, sound_id: String, sneaking: bool)
signal laser_shot_requested(peer_id: int, origin: Vector3, direction: Vector3)
signal laser_shot_received(origin: Vector3, direction: Vector3)
signal tool_loop_received(peer_id: int, loop_id: String, active: bool)
signal player_hit_received(integrity_damage: float, breach_chance: float, knockback: Vector3, hit_text: String, breach_text: String)
var _last_noise_request_by_peer: Dictionary = {}
var _last_sound_request_by_peer: Dictionary = {}
var _last_laser_shot_by_peer: Dictionary = {}
var _last_tool_loop_request_by_peer: Dictionary = {}
signal player_pose_received(peer_id: int, stamp: int, world_position: Vector3, yaw: float, flashlight_on: bool, moving: bool, equipped_tool: int, sneaking: bool, pistol_battery_present: bool, has_ore_canister: bool, ore_fill_ratio: float, has_slag_canister: bool, slag_fill_ratio: float, has_backpack: bool, suit_powered: bool, patch_progress: float, suit_leaking: bool, helping: bool)
signal player_death_report_received(peer_id: int, death_position: Vector3, location: int, level: int, inventory_snapshot: Dictionary, death_id: String)
signal player_death_confirmed(peer_id: int, death_position: Vector3, location: int, level: int)
signal player_death_owner_committed(peer_id: int, first_mine_death: bool, death_id: String)
signal entity_state_received(world_id: String, view: Dictionary)
signal entity_episode_received(sound_id: String, position: Vector3)
signal entity_fill_received(position: Vector3, seed_value: int, versions: Dictionary)
signal entity_node_action_requested(peer_id: int, node_key: String, action: String)
signal entity_node_vote_requested(vote_id: int, node_key: String, action: String)
signal entity_node_vote_answered(peer_id: int, vote_id: int, accepted: bool)
signal entity_node_vote_closed(vote_id: int, accepted: bool)
signal entity_cargo_burned(node_key: String)
signal entity_state_requested(peer_id: int)
signal entity_final_action_requested(peer_id: int, action: String, expected: int)
signal player_death_report_rejected(peer_id: int, reason: String)

signal elevator_action_requested(peer_id: int, action: String, value: int)
signal elevator_state_received(selected_level: int, max_unlocked_level: int)

signal brush_request_received(peer_id: int, request_id: int, operation: Dictionary)
signal brush_commit_received(commit: Dictionary)
signal liquid_cells_received(cells: Array)
# T-43: chunk snapshot request/response transport.
signal chunk_snapshot_requested(peer_id: int, coord: Vector2i)
signal chunk_snapshot_received(snapshot: Dictionary)
signal chunk_checksum_requested(peer_id: int, coord: Vector2i)
signal chunk_checksum_received(coord: Vector2i, chunk_version: int, checksum: String)
signal conditional_chunk_requested(peer_id: int, coord: Vector2i, request_id: int, level: int, seed_value: int, chunk_version: int, checksum: String)
signal conditional_chunk_received(coord: Vector2i, request_id: int, brush_watermark: int, snapshot: Dictionary)
var _liquid_state_sequence: int = 0
var _last_liquid_state_sequence: int = 0
signal brush_rejected(request_id: int, reason: String, operation: Dictionary)

# T-54: host-authoritative floor props and pickup transactions.
signal prop_spawn_received(prop: Dictionary)
signal prop_state_received(prop: Dictionary)
signal prop_settled_received(net_id: int, position: Vector3, rotation: Vector3, velocity: Vector3)
signal prop_remove_received(net_id: int)
signal prop_snapshot_requested(peer_id: int)
signal prop_snapshot_received(props: Array)
signal dynamite_explosion_received(position: Vector3, radius: float, rock_color: Color, fx_tier: String)
signal pickup_requested(peer_id: int, net_id: int, requested_count: int, request_id: int)
signal drop_requested(peer_id: int, item_id: String, count: int, meta: Dictionary, position: Vector3, velocity: Vector3)
signal drop_result_received(request_id: int, accepted: bool)
signal flare_drop_requested(peer_id: int, position: Vector3, velocity: Vector3, burn_left: float, lit: bool)
signal pickup_result_received(request_id: int, accepted: bool, prop: Dictionary)
signal pickup_commit_received(peer_id: int, request_id: int, accepted_count: int)
signal corpse_snapshot_requested(peer_id: int, corpse_key: String, request_id: int)
signal corpse_transaction_requested(peer_id: int, corpse_key: String, operation: Dictionary, expected_revision: int, request_id: int)
signal corpse_snapshot_received(corpse_key: String, snapshot: Array, revision: int)
signal corpse_transaction_result_received(corpse_key: String, request_id: int, accepted: bool, snapshot: Array, revision: int, reason: String)
signal corpse_item_offer_received(corpse_key: String, request_id: int, item_id: String, count: int, meta: Dictionary, revision: int)
signal corpse_item_commit_received(peer_id: int, corpse_key: String, request_id: int, accepted_count: int)
var _corpse_request_id: int = 0
var _last_corpse_transaction_request_by_peer: Dictionary = {}
var _corpse_transaction_result_cache: Dictionary = {}
var _corpse_transaction_result_order: Array[String] = []
const MAX_CORPSE_TRANSACTION_RESULT_CACHE: int = 256
var _next_prop_net_id: int = 0
var _pickup_request_id: int = 0
var _drop_request_id: int = 0
var _flare_drop_request_id: int = 0
var _last_flare_drop_request_by_peer: Dictionary = {}
var _last_drop_request_by_peer: Dictionary = {}
var _drop_result_cache: Dictionary = {}
var _drop_result_order: Array[String] = []
const MAX_DROP_RESULT_CACHE: int = 256
var _last_pickup_request_by_peer: Dictionary = {}
var _pickup_result_cache: Dictionary = {}
var _pickup_result_order: Array[String] = []
const MAX_PICKUP_RESULT_CACHE: int = 256




func _process(_delta: float) -> void:
	var now_ms: int = Time.get_ticks_msec()
	if mode == MODE_CLIENT and handshake_complete and now_ms >= _next_chest_status_check_ms:
		_next_chest_status_check_ms = now_ms + 5000
		request_pending_base_chest_status(true)
	if mode == MODE_CLIENT and not handshake_complete and _handshake_started_ms > 0 \
			and now_ms - _handshake_started_ms >= HANDSHAKE_TIMEOUT_MS:
		if session_status == "connecting":
			_on_connection_failed()
		else:
			_set_status("handshake_timeout")
			handshake_rejected.emit(1, "handshake_timeout")
			leave_session()
	elif mode == MODE_HOST:
		for raw_peer_id in _handshake_deadline_by_peer.keys():
			var peer_id: int = int(raw_peer_id)
			if not handshake_peers.has(peer_id) and now_ms >= int(_handshake_deadline_by_peer[peer_id]):
				_handshake_deadline_by_peer.erase(peer_id)
				if multiplayer.multiplayer_peer != null:
					multiplayer.multiplayer_peer.disconnect_peer(peer_id)


func _get_local_network_instance_id() -> String:
	# Prefer an explicit Godot user argument; environment variable remains a fallback.
	var user_args: PackedStringArray = OS.get_cmdline_user_args()
	for i in range(user_args.size()):
		if user_args[i] == "--network-instance" and i + 1 < user_args.size():
			return user_args[i + 1].strip_edges()
		if user_args[i].begins_with("--network-instance="):
			return user_args[i].trim_prefix("--network-instance=").strip_edges()
	return OS.get_environment(LOCAL_TEST_IDENTITY_ENV).strip_edges()


func _get_identity_config_path() -> String:
	# Opt-in second local game instance gets an independent profile identity.
	# Normal multiplayer keeps the stable default UUID and duplicate-player protection.
	var test_instance_id: String = _get_local_network_instance_id()
	if test_instance_id.is_empty():
		return IDENTITY_CONFIG_PATH
	var safe_instance_id: String = ""
	for character in test_instance_id:
		var code: int = character.unicode_at(0)
		if (code >= 48 and code <= 57) or (code >= 65 and code <= 90) \
			or (code >= 97 and code <= 122) or code == 95 or code == 45:
			safe_instance_id += character
	if safe_instance_id.is_empty():
		safe_instance_id = "local_test"
	return "user://network_identity_%s.cfg" % safe_instance_id


func _load_or_create_network_identity() -> void:
	var identity_path: String = _get_identity_config_path()
	var config := ConfigFile.new()
	if config.load(identity_path) == OK:
		local_uuid = str(config.get_value("network", "uuid", ""))
		local_name = str(config.get_value("network", "name", "Player"))
	if not _is_valid_uuid(local_uuid):
		var bytes: PackedByteArray = Crypto.new().generate_random_bytes(16)
		var hex: String = bytes.hex_encode()
		local_uuid = "%s-%s-%s-%s-%s" % [hex.substr(0, 8), hex.substr(8, 4), hex.substr(12, 4), hex.substr(16, 4), hex.substr(20, 12)]
	local_name = local_name.strip_edges().substr(0, 24)
	if local_name.is_empty():
		local_name = "Player"
	config.set_value("network", "uuid", local_uuid)
	config.set_value("network", "name", local_name)
	var save_error: Error = config.save(identity_path)
	if save_error != OK:
		push_warning("Net: не удалось сохранить UUID игрока (%d)" % save_error)


func _is_valid_uuid(value: String) -> bool:
	if value.length() != 36:
		return false
	for separator_index in [8, 13, 18, 23]:
		if value.substr(separator_index, 1) != "-":
			return false
	for i in range(value.length()):
		if i in [8, 13, 18, 23]:
			continue
		var code: int = value.unicode_at(i)
		if not ((code >= 48 and code <= 57) or (code >= 97 and code <= 102) or (code >= 65 and code <= 70)):
			return false
	return true


func _collect_data_json_files(directory_path: String, result: Array[String]) -> void:
	var directory := DirAccess.open(directory_path)
	if directory == null:
		return
	var files: PackedStringArray = directory.get_files()
	files.sort()
	for file_name in files:
		if file_name.ends_with(".json"):
			result.append(directory_path.path_join(file_name))
	var directories: PackedStringArray = directory.get_directories()
	directories.sort()
	for child_name in directories:
		_collect_data_json_files(directory_path.path_join(child_name), result)


func _get_data_hash() -> String:
	if not _data_hash_cache.is_empty():
		return _data_hash_cache
	var files: Array[String] = []
	_collect_data_json_files("res://data", files)
	files.sort()
	var context := HashingContext.new()
	if context.start(HashingContext.HASH_SHA256) != OK:
		return ""
	for file_path in files:
		var file := FileAccess.open(file_path, FileAccess.READ)
		if file == null:
			return ""
		context.update(file_path.trim_prefix("res://data/").to_utf8_buffer())
		context.update(file.get_buffer(file.get_length()))
	_data_hash_cache = context.finish().hex_encode()
	return _data_hash_cache


func _ready() -> void:
	MineTrace.configure(self)
	_load_or_create_network_identity()
	_load_base_chest_client_journal()
	_load_base_chest_host_operation_status()
	raid = load("res://scripts/networking/net_raid.gd").new()
	raid.name = "Raid"
	add_child(raid)
	patch_help = load("res://scripts/networking/network_patch_help.gd").new()
	patch_help.name = "PatchHelp"
	add_child(patch_help)
	var api: MultiplayerAPI = get_tree().get_multiplayer()
	api.peer_connected.connect(_on_peer_connected)
	api.peer_disconnected.connect(_on_peer_disconnected)
	api.connected_to_server.connect(_on_connected_to_server)
	api.connection_failed.connect(_on_connection_failed)
	api.server_disconnected.connect(_on_server_disconnected)


func is_offline() -> bool:
	return mode == MODE_OFFLINE


func is_client() -> bool:
	return mode == MODE_CLIENT


func is_authority() -> bool:
	return mode != MODE_CLIENT


# T-33: only peers that completed protocol handshake may receive gameplay RPCs.
func _is_ready_sender(peer_id: int) -> bool:
	return peer_id > 1 and connected_peers.has(peer_id) and handshake_peers.has(peer_id)


func _send_to_ready_peers(rpc_method: Callable, arguments: Array) -> void:
	if mode != MODE_HOST or not rpc_method.is_valid():
		return
	for raw_peer_id in handshake_peers.keys():
		var peer_id: int = int(raw_peer_id)
		if _is_ready_sender(peer_id):
			rpc_method.bindv(arguments).rpc_id(peer_id)


func host_session(port: int = DEFAULT_PORT, max_clients: int = DEFAULT_MAX_CLIENTS) -> Error:
	leave_session()
	var peer := ENetMultiplayerPeer.new()
	var result: Error = peer.create_server(port, max_clients)
	if result != OK:
		_set_status("host_error_%d" % result)
		return result

	multiplayer_peer = peer
	get_tree().get_multiplayer().multiplayer_peer = peer
	mode = MODE_HOST
	connected_peers.clear()
	_set_status("hosting")
	session_started.emit(mode)
	return OK


func join_session(address: String, port: int = DEFAULT_PORT) -> Error:
	if address.strip_edges().is_empty():
		return ERR_INVALID_PARAMETER

	leave_session()
	var peer := ENetMultiplayerPeer.new()
	var result: Error = peer.create_client(address.strip_edges(), port)
	if result != OK:
		_set_status("client_error_%d" % result)
		return result

	multiplayer_peer = peer
	get_tree().get_multiplayer().multiplayer_peer = peer
	mode = MODE_CLIENT
	connected_peers.clear()
	_handshake_started_ms = Time.get_ticks_msec()
	_set_status("connecting")
	session_started.emit(mode)
	return OK


func leave_session() -> void:
	if patch_help != null:
		patch_help.reset()
	_guest_motion_by_peer.clear()
	if raid != null:
		raid.motion_epoch = 0
	client_chest_world_id = ""
	_base_chest_journal_request_map.clear()
	_resolved_chest_request_operations.clear()
	var api: MultiplayerAPI = get_tree().get_multiplayer()
	if api.multiplayer_peer != null:
		api.multiplayer_peer.close()
	var offline_peer := OfflineMultiplayerPeer.new()
	api.multiplayer_peer = offline_peer
	multiplayer_peer = offline_peer
	mode = MODE_OFFLINE
	connected_peers.clear()
	handshake_peers.clear()
	_handshake_started_ms = 0
	_handshake_deadline_by_peer.clear()
	_peer_uuid_by_id.clear()
	_waiting_for_disconnect.clear()
	_peer_name_by_id.clear()
	_guest_profile_received_at.clear()
	_last_chest_transaction_request_by_peer.clear()
	_last_corpse_transaction_request_by_peer.clear()
	_corpse_transaction_result_cache.clear()
	_corpse_transaction_result_order.clear()
	_last_drop_request_by_peer.clear()
	_drop_result_cache.clear()
	_drop_result_order.clear()
	_last_flare_drop_request_by_peer.clear()
	_last_pickup_request_by_peer.clear()
	_pickup_result_cache.clear()
	_pickup_result_order.clear()
	_pickup_request_id = 0
	_drop_request_id = 0
	_flare_drop_request_id = 0
	_brush_request_id = 0
	_next_brush_op_id = 0
	last_received_brush_op_id = 0
	_liquid_state_sequence = 0
	_last_liquid_state_sequence = 0
	_last_brush_request_by_peer.clear()
	_brush_result_cache.clear()
	_brush_result_order.clear()
	_next_enemy_net_id = 0
	_enemy_combat_request_id = 0
	_last_enemy_combat_request_by_peer.clear()
	_enemy_combat_result_cache.clear()
	_enemy_combat_result_order.clear()
	_last_noise_request_by_peer.clear()
	_last_sound_request_by_peer.clear()
	_last_laser_shot_by_peer.clear()
	_last_tool_loop_request_by_peer.clear()
	pending_death_peers.clear()
	confirmed_death_peers.clear()
	authoritative_location = -1
	authoritative_level = -1
	handshake_complete = false
	_set_status("offline")
	session_ended.emit()


func _on_peer_connected(peer_id: int) -> void:
	if mode == MODE_HOST:
		_configure_peer_timeout(peer_id)
	connected_peers[peer_id] = true
	_handshake_deadline_by_peer[peer_id] = Time.get_ticks_msec() + HANDSHAKE_TIMEOUT_MS
	peer_joined.emit(peer_id)


func _on_peer_disconnected(peer_id: int) -> void:
	_guest_motion_by_peer.erase(peer_id)
	if raid != null and raid.has_method("peer_disconnected"):
		raid.call("peer_disconnected", peer_id)
	connected_peers.erase(peer_id)
	handshake_peers.erase(peer_id)
	_handshake_deadline_by_peer.erase(peer_id)
	_peer_uuid_by_id.erase(peer_id)
	_waiting_for_disconnect.erase(peer_id)
	_peer_name_by_id.erase(peer_id)
	_guest_profile_received_at.erase(peer_id)
	_last_chest_transaction_request_by_peer.erase(peer_id)
	_last_corpse_transaction_request_by_peer.erase(peer_id)
	var corpse_cache_prefix: String = "%d:" % peer_id
	for corpse_cache_key in _corpse_transaction_result_cache.keys():
		if str(corpse_cache_key).begins_with(corpse_cache_prefix):
			_corpse_transaction_result_cache.erase(corpse_cache_key)
			_corpse_transaction_result_order.erase(corpse_cache_key)
	_last_drop_request_by_peer.erase(peer_id)
	var drop_cache_prefix: String = "%d:" % peer_id
	for drop_cache_key in _drop_result_cache.keys():
		if str(drop_cache_key).begins_with(drop_cache_prefix):
			_drop_result_cache.erase(drop_cache_key)
			_drop_result_order.erase(drop_cache_key)
	_last_flare_drop_request_by_peer.erase(peer_id)
	_last_pickup_request_by_peer.erase(peer_id)
	var pickup_cache_prefix: String = "%d:" % peer_id
	for pickup_cache_key in _pickup_result_cache.keys():
		if str(pickup_cache_key).begins_with(pickup_cache_prefix):
			_pickup_result_cache.erase(pickup_cache_key)
			_pickup_result_order.erase(pickup_cache_key)
	_last_brush_request_by_peer.erase(peer_id)
	_enemy_last_combat_request_erase_peer(peer_id)
	_last_noise_request_by_peer.erase(peer_id)
	_last_sound_request_by_peer.erase(peer_id)
	_last_laser_shot_by_peer.erase(peer_id)
	_last_tool_loop_request_by_peer.erase(peer_id)
	_brush_cache_erase_peer(peer_id)
	pending_death_peers.erase(peer_id)
	confirmed_death_peers.erase(peer_id)
	peer_left.emit(peer_id)



func _on_connection_failed() -> void:
	_set_status("connection_failed")
	connection_failed.emit()
	leave_session()


func _on_server_disconnected() -> void:
	_set_status("server_disconnected")
	leave_session()


func _set_status(value: String) -> void:
	session_status = value
	connection_status_changed.emit(value)


func _configure_peer_timeout(peer_id: int) -> void:
	if multiplayer_peer is ENetMultiplayerPeer:
		var connection := (multiplayer_peer as ENetMultiplayerPeer).get_peer(peer_id)
		if connection != null:
			connection.set_timeout(16, PEER_TIMEOUT_MIN_MS, PEER_TIMEOUT_MAX_MS)


func _on_connected_to_server() -> void:
	_configure_peer_timeout(1)
	_set_status("connected")
	handshake_complete = false
	_handshake_started_ms = Time.get_ticks_msec()
	_rpc_handshake_request.rpc_id(1, _build_handshake_info())


func _build_handshake_info() -> Dictionary:
	return {
		"protocol": PROTOCOL_VERSION,
		"game_version": GAME_VERSION,
		"generator_version": WorldManager.GENERATOR_VERSION,
		"data_hash": _get_data_hash(),
		"uuid": local_uuid,
		"name": local_name
	}


func _validate_handshake(sender_id: int, info: Dictionary) -> String:
	if info.size() > 8:
		return "invalid_handshake"
	if int(info.get("protocol", -1)) != PROTOCOL_VERSION:
		return "protocol_mismatch"
	if str(info.get("game_version", "")) != GAME_VERSION:
		return "game_version_mismatch"
	if int(info.get("generator_version", -1)) != WorldManager.GENERATOR_VERSION:
		return "generator_version_mismatch"
	var local_data_hash: String = _get_data_hash()
	if local_data_hash.is_empty() or str(info.get("data_hash", "")) != local_data_hash:
		return "data_mismatch"
	var player_uuid: String = str(info.get("uuid", ""))
	if not _is_valid_uuid(player_uuid):
		return "invalid_uuid"
	var player_name: String = str(info.get("name", "")).strip_edges()
	if player_name.is_empty() or player_name.length() > 24:
		return "invalid_name"
	if player_uuid == local_uuid:
		return "duplicate_player"
	for raw_peer_id in _peer_uuid_by_id.keys():
		if str(_peer_uuid_by_id[raw_peer_id]) == player_uuid:
			return "duplicate_player"
	if not handshake_peers.has(sender_id) and handshake_peers.size() >= MAX_CLIENTS:
		return "session_full"
	if raid == null or not raid.can_join_now():
		return "raid_in_progress"
	if authoritative_location != 0 or authoritative_level != 0:
		return "raid_in_progress"
	return ""


func _probe_previous_connection(uuid: String) -> int:
	var enet := multiplayer_peer as ENetMultiplayerPeer
	if enet == null:
		return 0
	for previous_id: int in _peer_uuid_by_id:
		if _peer_uuid_by_id[previous_id] == uuid:
			var previous_peer: ENetPacketPeer = enet.get_peer(previous_id)
			if previous_peer != null:
				# Keep the previous peer authoritative until the transport confirms its loss.
				previous_peer.set_timeout(16, RECONNECT_PROBE_MIN_MS, RECONNECT_PROBE_MAX_MS)
				previous_peer.ping()
				return previous_id
	return 0


@rpc("any_peer", "call_remote", "reliable")
func _rpc_handshake_request(info: Dictionary) -> void:
	if mode != MODE_HOST:
		return
	var sender_id: int = multiplayer.get_remote_sender_id()
	if sender_id <= 1 or not connected_peers.has(sender_id):
		return
	if handshake_peers.has(sender_id) or _waiting_for_disconnect.has(sender_id):
		return
	var rejection: String = _validate_handshake(sender_id, info)
	if rejection == "duplicate_player" and info.get("uuid") != local_uuid:
		var ticket := RefCounted.new()
		_waiting_for_disconnect[sender_id] = ticket
		var previous_id: int = _probe_previous_connection(str(info.get("uuid")))
		var deadline: int = Time.get_ticks_msec() + DUPLICATE_PEER_WAIT_MS
		while rejection == "duplicate_player" and Time.get_ticks_msec() < deadline:
			await get_tree().create_timer(0.1).timeout
			if _waiting_for_disconnect.get(sender_id) != ticket or mode != MODE_HOST:
				if mode == MODE_HOST and _is_ready_sender(previous_id):
					_configure_peer_timeout(previous_id)
				return
			rejection = _validate_handshake(sender_id, info)
		_waiting_for_disconnect.erase(sender_id)
		if _is_ready_sender(previous_id):
			_configure_peer_timeout(previous_id)
	if not rejection.is_empty():
		_rpc_handshake_response.rpc_id(sender_id, false, PROTOCOL_VERSION, rejection, 0)
		handshake_rejected.emit(sender_id, rejection)
		return
	_peer_uuid_by_id[sender_id] = str(info.get("uuid", ""))
	_peer_name_by_id[sender_id] = str(info.get("name", "")).strip_edges()
	_handshake_deadline_by_peer.erase(sender_id)
	handshake_peers[sender_id] = true
	handshake_complete = true
	_rpc_handshake_response.rpc_id(sender_id, true, PROTOCOL_VERSION, "ok", raid.motion_epoch)
	handshake_succeeded.emit(sender_id)


@rpc("authority", "call_remote", "reliable")
func _rpc_handshake_response(accepted: bool, server_version: int, reason: String, motion_epoch: int) -> void:
	if mode != MODE_CLIENT:
		return
	remote_protocol_version = server_version
	_handshake_started_ms = 0
	handshake_complete = accepted and server_version == PROTOCOL_VERSION
	if handshake_complete:
		raid.motion_epoch = motion_epoch
		_set_status("handshake_ok")
		handshake_succeeded.emit(1)
	else:
		_set_status("handshake_rejected:%s" % reason)
		handshake_rejected.emit(1, reason)
		leave_session()


func broadcast_expedition_start(slot: String, seed: int) -> void:
	if mode != MODE_HOST or not handshake_complete:
		return
	_send_to_ready_peers(_rpc_shared_expedition_start, [slot, seed])


func broadcast_expedition_loaded(save_data: Dictionary, guest_profiles: Dictionary = {}) -> void:
	for peer_id: int in handshake_peers:
		send_expedition_loaded_to_peer(peer_id, save_data, guest_profiles)


func send_expedition_loaded_to_peer(peer_id: int, save_data: Dictionary, guest_profiles: Dictionary = {}) -> void:
	if mode != MODE_HOST or not _is_ready_sender(peer_id) or save_data.is_empty():
		return
	var profile: Dictionary = guest_profiles.get(_peer_uuid_by_id[peer_id], {})
	_rpc_shared_expedition_loaded.rpc_id(peer_id, save_data, profile)


func submit_guest_profile(profile: Dictionary, death_receipt: String = "") -> void:
	if mode == MODE_CLIENT and handshake_complete and not client_chest_world_id.is_empty():
		_rpc_guest_profile_checkpoint.rpc_id(1, client_chest_world_id, profile, death_receipt)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_guest_profile_checkpoint(world_id: String, profile: Dictionary, death_receipt: String) -> void:
	var peer_id := multiplayer.get_remote_sender_id()
	if mode != MODE_HOST or not _is_ready_sender(peer_id) or not SaveManager.is_valid_world_id(world_id) or death_receipt.length() > 128:
		return
	var now := Time.get_ticks_msec()
	if now - int(_guest_profile_received_at.get(peer_id, -1000)) < 500:
		return
	_guest_profile_received_at[peer_id] = now
	if profile.size() > SaveManager.PROFILE_FIELDS.size() + 2 or var_to_bytes(profile).size() > MAX_GUEST_PROFILE_BYTES:
		return
	for field: String in SaveManager.PROFILE_FIELDS:
		if not (profile.get(field) is Dictionary):
			return
	if not profile.get("flashlight_equipped", {}) is Dictionary or not profile.get("flashlight_owned", []) is Array:
		return
	var uuid: String = _peer_uuid_by_id[peer_id]
	profile["uuid"] = uuid
	profile["name"] = _peer_name_by_id[peer_id]
	if not death_receipt.is_empty():
		profile["entity_death_id"] = death_receipt
	guest_profile_received.emit(world_id, uuid, profile)


@rpc("authority", "call_remote", "reliable")
func _rpc_shared_expedition_start(slot: String, seed: int) -> void:
	if mode != MODE_CLIENT:
		return
	shared_expedition_started.emit(slot, seed)


@rpc("authority", "call_remote", "reliable")
func _rpc_shared_expedition_loaded(save_data: Dictionary, guest_profile: Dictionary) -> void:
	if mode != MODE_CLIENT or save_data.is_empty():
		return
	shared_expedition_loaded.emit(save_data, guest_profile)


func reset_guest_motion(spawn_points: Dictionary) -> void:
	_guest_motion_by_peer.clear()
	for peer_id: int in spawn_points:
		if peer_id == 1:
			continue
		var spawn_data: Dictionary = spawn_points[peer_id]
		var position: Variant = spawn_data.get("position")
		if position is Vector3 and position.is_finite():
			_guest_motion_by_peer[peer_id] = GuestMotionBudget.new(position, Time.get_ticks_msec())


func _accept_guest_motion(peer_id: int, position: Vector3, stamp: int) -> bool:
	var budget: GuestMotionBudget = _guest_motion_by_peer.get(peer_id)
	if budget == null:
		budget = GuestMotionBudget.new(position, stamp)
		_guest_motion_by_peer[peer_id] = budget
	return budget.accept(position, stamp)


func send_player_pose(world_position: Vector3, yaw: float, flashlight_on: bool, moving: bool, equipped_tool: int, sneaking: bool = false, pistol_battery_present: bool = false, has_ore_canister: bool = false, ore_fill_ratio: float = 0.0, has_slag_canister: bool = false, slag_fill_ratio: float = 0.0, has_backpack: bool = false, suit_powered: bool = false, patch_progress: float = -1.0, suit_leaking: bool = false, helping: bool = false, optics: Array = []) -> void:
	if mode == MODE_OFFLINE or not handshake_complete:
		return
	if mode == MODE_HOST:
		_send_to_ready_peers(_rpc_replicate_player_pose, [1, raid.motion_epoch, Time.get_ticks_msec(), world_position, yaw, flashlight_on, moving, equipped_tool, sneaking, pistol_battery_present, has_ore_canister, ore_fill_ratio, has_slag_canister, slag_fill_ratio, has_backpack, suit_powered, patch_progress, suit_leaking, helping, optics])
	elif mode == MODE_CLIENT:
		_rpc_submit_player_pose.rpc_id(1, raid.motion_epoch, world_position, yaw, flashlight_on, moving, equipped_tool, sneaking, pistol_battery_present, has_ore_canister, ore_fill_ratio, has_slag_canister, slag_fill_ratio, has_backpack, suit_powered, patch_progress, suit_leaking, helping, optics)

@rpc("any_peer", "call_remote", "unreliable_ordered", 4)
func _rpc_submit_player_pose(epoch: int, world_position: Vector3, yaw: float, flashlight_on: bool, moving: bool, equipped_tool: int, sneaking: bool, pistol_battery_present: bool, has_ore_canister: bool, ore_fill_ratio: float, has_slag_canister: bool, slag_fill_ratio: float, has_backpack: bool, suit_powered: bool = false, patch_progress: float = -1.0, suit_leaking: bool = false, helping: bool = false, optics: Array = []) -> void:
	if mode != MODE_HOST:
		return
	var sender_id: int = multiplayer.get_remote_sender_id()
	if not _is_ready_sender(sender_id) or epoch != raid.motion_epoch or raid.in_barrier() \
			or not world_position.is_finite() or not is_finite(yaw):
		return
	var stamp: int = Time.get_ticks_msec()
	if not is_finite(patch_progress) or patch_progress < -1.0 or patch_progress > 1.0:
		return
	if confirmed_death_peers.has(sender_id) or not _accept_guest_motion(sender_id, world_position, stamp):
		return
	optics = flashlight_validate.call(sender_id, optics) if flashlight_validate.is_valid() else []
	# Host also needs to apply the client pose locally; rpc() only sends to remote peers.
	player_pose_received.emit(sender_id, stamp, world_position, yaw, flashlight_on, moving, equipped_tool, sneaking, pistol_battery_present, has_ore_canister, ore_fill_ratio, has_slag_canister, slag_fill_ratio, has_backpack, suit_powered, patch_progress, suit_leaking, helping)
	flashlight_pose_received.emit(sender_id, optics)
	_send_to_ready_peers(_rpc_replicate_player_pose, [sender_id, epoch, stamp, world_position, yaw, flashlight_on, moving, equipped_tool, sneaking, pistol_battery_present, has_ore_canister, ore_fill_ratio, has_slag_canister, slag_fill_ratio, has_backpack, suit_powered, patch_progress, suit_leaking, helping, optics])

@rpc("authority", "call_remote", "unreliable_ordered", 4)
func _rpc_replicate_player_pose(peer_id: int, epoch: int, stamp: int, world_position: Vector3, yaw: float, flashlight_on: bool, moving: bool, equipped_tool: int, sneaking: bool, pistol_battery_present: bool, has_ore_canister: bool, ore_fill_ratio: float, has_slag_canister: bool, slag_fill_ratio: float, has_backpack: bool, suit_powered: bool = false, patch_progress: float = -1.0, suit_leaking: bool = false, helping: bool = false, optics: Array = []) -> void:
	if mode != MODE_CLIENT or epoch != raid.motion_epoch or raid.in_barrier() \
			or not is_finite(patch_progress) or patch_progress < -1.0 or patch_progress > 1.0:
		return
	player_pose_received.emit(peer_id, stamp, world_position, yaw, flashlight_on, moving, equipped_tool, sneaking, pistol_battery_present, has_ore_canister, ore_fill_ratio, has_slag_canister, slag_fill_ratio, has_backpack, suit_powered, patch_progress, suit_leaking, helping)
	flashlight_pose_received.emit(peer_id, optics)



func broadcast_base_chest_snapshot(snapshot: Dictionary, revision: int) -> void:
	if mode != MODE_HOST or not handshake_complete:
		return
	base_chest_revision = revision
	_send_to_ready_peers(_rpc_base_chest_snapshot, [snapshot, revision])

func broadcast_base_stations(world_id: String, buildings: Array, stations: Dictionary, progression_state: Dictionary) -> void:
	if mode == MODE_HOST:
		_send_to_ready_peers(_rpc_base_stations, [world_id, buildings, stations, progression_state])


func send_base_chest_snapshot_to_peer(peer_id: int, snapshot: Dictionary, revision: int) -> void:
	if mode == MODE_HOST and _is_ready_sender(peer_id):
		_rpc_base_chest_snapshot.rpc_id(peer_id, snapshot, revision)


@rpc("authority", "call_remote", "reliable", 0)
func _rpc_base_stations(world_id: String, buildings: Array, stations: Dictionary, progression_state: Dictionary) -> void:
	if mode == MODE_CLIENT and world_id == client_chest_world_id:
		base_station_snapshot_received.emit(world_id, buildings, stations, progression_state)


func request_base_construction(blueprint_id: String, pos: Vector3, rotation_steps: int) -> void:
	if mode == MODE_CLIENT and handshake_complete and not client_chest_world_id.is_empty():
		_rpc_base_construction.rpc_id(1, client_chest_world_id, blueprint_id, pos, rotation_steps, base_chest_revision)


@rpc("any_peer", "call_remote", "reliable", 0)
func _rpc_base_construction(world_id: String, blueprint_id: String, pos: Vector3, rotation_steps: int, revision: int) -> void:
	var peer_id: int = multiplayer.get_remote_sender_id()
	if mode == MODE_HOST and _is_ready_sender(peer_id) and blueprint_id.length() <= 80 and pos.is_finite():
		base_construction_requested.emit(peer_id, world_id, blueprint_id, pos, rotation_steps, revision)


func send_base_construction_result(peer_id: int, world_id: String, accepted: bool) -> void:
	if mode == MODE_HOST and _is_ready_sender(peer_id):
		_rpc_base_construction_result.rpc_id(peer_id, world_id, accepted)


@rpc("authority", "call_remote", "reliable", 0)
func _rpc_base_construction_result(world_id: String, accepted: bool) -> void:
	if mode == MODE_CLIENT and world_id == client_chest_world_id:
		base_construction_result_received.emit(accepted)


func request_base_station_action(station_key: String, action: String) -> void:
	if mode == MODE_CLIENT and handshake_complete and not client_chest_world_id.is_empty():
		_rpc_base_station_action.rpc_id(1, client_chest_world_id, station_key, action)


@rpc("any_peer", "call_remote", "reliable", 0)
func _rpc_base_station_action(world_id: String, station_key: String, action: String) -> void:
	var peer_id: int = multiplayer.get_remote_sender_id()
	if mode == MODE_HOST and _is_ready_sender(peer_id) and station_key.length() <= 80 \
			and action in ["sorter_start", "sorter_stop", "collect_dew"]:
		base_station_action_requested.emit(peer_id, world_id, station_key, action)


func request_base_chest_change(snapshot: Dictionary, expected_revision: int) -> void:
	if mode != MODE_CLIENT or not handshake_complete:
		return
	_base_chest_request_id += 1
	_rpc_request_base_chest_change.rpc_id(1, snapshot, expected_revision, _base_chest_request_id)

@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_base_chest_change(snapshot: Dictionary, expected_revision: int, request_id: int) -> void:
	if mode != MODE_HOST:
		return
	var sender_id: int = multiplayer.get_remote_sender_id()
	if sender_id <= 1 or not connected_peers.has(sender_id):
		return
	base_chest_change_requested.emit(sender_id, snapshot, expected_revision, request_id)

@rpc("authority", "call_remote", "reliable")
func _rpc_base_chest_snapshot(snapshot: Dictionary, revision: int) -> void:
	if mode == MODE_CLIENT:
		base_chest_revision = revision
		base_chest_snapshot_received.emit(snapshot)
		base_chest_revision_received.emit(revision)

# Client submits an operation, never a client-authored chest snapshot.
func _load_base_chest_client_journal() -> void:
	var config := ConfigFile.new()
	var load_error: Error = config.load(BASE_CHEST_CLIENT_JOURNAL_PATH)
	if load_error != OK:
		# The backup is preserved until the new primary journal is fully promoted.
		# Fall back to it if the primary is missing or damaged after a crash.
		var backup_path: String = BASE_CHEST_CLIENT_JOURNAL_PATH + ".bak"
		if FileAccess.file_exists(backup_path):
			load_error = config.load(backup_path)
			if load_error == OK:
				push_warning("Net: recovered client chest journal from backup")
	if load_error == OK:
		base_chest_transaction_owner_id = str(config.get_value("identity", "owner_id", ""))
		var stored: Variant = config.get_value("journal", "pending", {})
		if stored is Dictionary:
			_base_chest_client_journal = stored.duplicate(true)
	if not _is_valid_uuid(base_chest_transaction_owner_id):
		var bytes: PackedByteArray = Crypto.new().generate_random_bytes(16)
		var hex: String = bytes.hex_encode()
		base_chest_transaction_owner_id = "%s-%s-%s-%s-%s" % [hex.substr(0, 8), hex.substr(8, 4), hex.substr(12, 4), hex.substr(16, 4), hex.substr(20, 12)]
	_save_base_chest_client_journal()

func _save_base_chest_client_journal() -> bool:
	var config := ConfigFile.new()
	config.set_value("identity", "owner_id", base_chest_transaction_owner_id)
	config.set_value("journal", "pending", _base_chest_client_journal.duplicate(true))

	# Write a complete new journal first. Keep the previous durable copy until
	# the temporary file has been promoted successfully.
	var temp_path: String = BASE_CHEST_CLIENT_JOURNAL_PATH + ".tmp"
	var backup_path: String = BASE_CHEST_CLIENT_JOURNAL_PATH + ".bak"
	var error: Error = config.save(temp_path)
	if error != OK:
		push_error("Net: chest journal temporary save failed (%d)" % error)
		return false

	var target_absolute: String = ProjectSettings.globalize_path(BASE_CHEST_CLIENT_JOURNAL_PATH)
	var temp_absolute: String = ProjectSettings.globalize_path(temp_path)
	var backup_absolute: String = ProjectSettings.globalize_path(backup_path)
	var target_exists: bool = FileAccess.file_exists(BASE_CHEST_CLIENT_JOURNAL_PATH)
	if target_exists:
		if FileAccess.file_exists(backup_path):
			DirAccess.remove_absolute(backup_absolute)
		error = DirAccess.rename_absolute(target_absolute, backup_absolute)
		if error != OK:
			DirAccess.remove_absolute(temp_absolute)
			push_error("Net: chest journal backup rename failed (%d)" % error)
			return false

	error = DirAccess.rename_absolute(temp_absolute, target_absolute)
	if error != OK:
		if target_exists and FileAccess.file_exists(backup_path):
			DirAccess.rename_absolute(backup_absolute, target_absolute)
		DirAccess.remove_absolute(temp_absolute)
		push_error("Net: chest journal replacement failed (%d)" % error)
		return false
	return true

func get_unresolved_base_chest_transactions() -> Dictionary:
	return _base_chest_client_journal.duplicate(true)

func acknowledge_base_chest_inventory_reconciled(operation_ids: Array) -> bool:
	var previous_journal: Dictionary = _base_chest_client_journal.duplicate(true)
	var changed: bool = false
	for raw_id in operation_ids:
		var operation_id: String = str(raw_id)
		var record: Dictionary = _base_chest_client_journal.get(operation_id, {}) as Dictionary
		if str(record.get("state", "")) != "host_resolved_inventory_pending":
			continue
		_base_chest_client_journal.erase(operation_id)
		changed = true
	if not changed:
		return true
	if _save_base_chest_client_journal():
		return true
	_base_chest_client_journal = previous_journal
	return false

func withdraw_station_slot(station: BaseStation, index: int, inventory: InventoryComponent) -> int:
	if station == null or inventory == null or not station.has_method("get_loot_slot"):
		return -1
	var slot: Dictionary = station.call("get_loot_slot", index)
	var item: ItemData = slot.get("item") as ItemData
	if item == null:
		return -1
	var meta: Dictionary = slot.get("meta", {})
	var count: int = inventory.get_add_capacity(item, int(slot.get("count", 0)), meta)
	if count > 0:
		return request_base_chest_transaction({"type": "chest_withdraw", "station_key": station.network_station_key,
			"revision": base_chest_revision, "slot": index, "count": count, "item_id": item.id, "meta": meta})
	return -1


var _station_batch_active: bool = false

func withdraw_station_range(station: BaseStation, first: int, end: int, inventory: InventoryComponent) -> void:
	if _station_batch_active or station == null:
		return
	_station_batch_active = true
	var world_id: String = client_chest_world_id
	for index in range(first, end):
		if not is_instance_valid(station) or not is_instance_valid(inventory) or not is_client() or world_id != client_chest_world_id:
			break
		var request_id: int = withdraw_station_slot(station, index, inventory)
		if request_id <= 0:
			continue
		var operation_id: String = str(_base_chest_journal_request_map.get(request_id, ""))
		for attempt in range(100):
			if not _base_chest_client_journal.has(operation_id) or not is_client() or world_id != client_chest_world_id:
				break
			await get_tree().create_timer(0.1).timeout
		if _base_chest_client_journal.has(operation_id):
			break
	_station_batch_active = false


func request_base_chest_transaction(operation: Dictionary) -> int:
	if mode != MODE_CLIENT or not handshake_complete:
		return -1
	if client_chest_world_id.is_empty():
		return -1
	var payload: Dictionary = operation.duplicate(true)
	var operation_id: String = str(payload.get("operation_id", ""))
	if not _is_valid_uuid(operation_id):
		var bytes: PackedByteArray = Crypto.new().generate_random_bytes(16)
		var hex: String = bytes.hex_encode()
		operation_id = "%s-%s-%s-%s-%s" % [hex.substr(0, 8), hex.substr(8, 4), hex.substr(12, 4), hex.substr(16, 4), hex.substr(20, 12)]
	payload["operation_id"] = operation_id
	payload["owner_id"] = base_chest_transaction_owner_id
	payload["world_id"] = client_chest_world_id
	var is_deposit: bool = payload.get("type", "") in ["chest_deposit", "station_refill"]
	if is_deposit:
		payload["escrow"] = true
		payload.erase("source_count_before")
	_base_chest_transaction_request_id += 1
	var request_id: int = _base_chest_transaction_request_id
	_base_chest_client_journal[operation_id] = {"operation": payload, "world_id": client_chest_world_id, "request_id": request_id, "state": "sent", "created_unix": int(Time.get_unix_time_from_system())}
	_base_chest_journal_request_map[request_id] = operation_id
	if not _save_base_chest_client_journal():
		_base_chest_client_journal.erase(operation_id)
		_base_chest_journal_request_map.erase(request_id)
		return -1
	if (is_deposit or payload.get("type", "") == "workbench_craft") and (not prepare_client_chest_payment.is_valid() or not bool(prepare_client_chest_payment.call(payload))):
		_base_chest_client_journal.erase(operation_id)
		_base_chest_journal_request_map.erase(request_id)
		_save_base_chest_client_journal()
		return -1
	_rpc_request_base_chest_transaction.rpc_id(1, payload, request_id)
	return request_id

@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_base_chest_transaction(operation: Dictionary, request_id: int) -> void:
	if mode != MODE_HOST or not handshake_complete:
		return
	var sender_id: int = multiplayer.get_remote_sender_id()
	if sender_id <= 1 or not connected_peers.has(sender_id):
		return
	# Bound untrusted payload size/shape before handing it to gameplay code.
	if request_id <= 0 or operation.size() > 13:
		return
	var last_id: int = int(_last_chest_transaction_request_by_peer.get(sender_id, 0))
	if request_id <= last_id:
		# Duplicate/out-of-order requests must never execute a second time.
		return
	_last_chest_transaction_request_by_peer[sender_id] = request_id
	base_chest_transaction_requested.emit(sender_id, operation, request_id)

# Host returns authoritative state with every decision so clients can reconcile safely.
func send_base_chest_transaction_result(peer_id: int, request_id: int, accepted: bool, snapshot: Dictionary, revision: int, reason: String = "") -> void:
	if mode != MODE_HOST:
		return
	_rpc_base_chest_transaction_result.rpc_id(peer_id, request_id, accepted, snapshot, revision, reason)

@rpc("authority", "call_remote", "reliable")
func _rpc_base_chest_transaction_result(request_id: int, accepted: bool, snapshot: Dictionary, revision: int, reason: String) -> void:
	if mode != MODE_CLIENT:
		return
	base_chest_revision = revision
	if _base_chest_journal_request_map.has(request_id):
		var operation_id: String = str(_base_chest_journal_request_map[request_id])
		_resolved_chest_request_operations[request_id] = operation_id
		_base_chest_journal_request_map.erase(request_id)
		var previous_record: Dictionary = _base_chest_client_journal.get(operation_id, {}) as Dictionary
		if not previous_record.is_empty():
			# Keep the durable operation until the client inventory has applied the
			# result. A crash here must leave enough identity for host reconciliation.
			previous_record["state"] = "host_resolved_inventory_pending"
			previous_record["host_status"] = {
				"resolved": true,
				"accepted": accepted,
				"revision": revision,
				"reason": reason,
			}
			previous_record["result_received_unix"] = int(Time.get_unix_time_from_system())
			_base_chest_client_journal[operation_id] = previous_record
			if not _save_base_chest_client_journal():
				push_error("Net: failed to persist chest transaction result; keeping journal in memory")
	base_chest_transaction_result_received.emit(request_id, accepted, snapshot, revision, reason)
	_resolved_chest_request_operations.erase(request_id)
	if not accepted:
		base_chest_snapshot_received.emit(snapshot)
		base_chest_revision_received.emit(revision)

func get_resolved_chest_operation_id(request_id: int) -> String:
	return str(_resolved_chest_request_operations.get(request_id, ""))


func reject_base_chest_transaction(request_id: int) -> void:
	if mode != MODE_HOST:
		return
	_rpc_base_chest_transaction_rejected.rpc_id(multiplayer.get_remote_sender_id(), request_id, base_chest_revision)

@rpc("authority", "call_remote", "reliable")
func _rpc_base_chest_transaction_rejected(request_id: int, current_revision: int) -> void:
	if mode == MODE_CLIENT:
		base_chest_transaction_rejected.emit(request_id, current_revision)


func _load_base_chest_host_operation_status() -> void:
	var config := ConfigFile.new()
	if config.load(BASE_CHEST_HOST_STATUS_PATH) == OK:
		var stored: Variant = config.get_value("operations", "status", {})
		if stored is Dictionary:
			_base_chest_host_operation_status = stored.duplicate(true)

func _save_base_chest_host_operation_status() -> bool:
	var config := ConfigFile.new()
	config.set_value("operations", "status", _base_chest_host_operation_status.duplicate(true))
	var err: Error = config.save(BASE_CHEST_HOST_STATUS_PATH)
	if err != OK:
		push_error("Net: host chest operation status save failed (%d)" % err)
		return false
	return true

func prepare_base_chest_operation_status(owner_id: String, operation_id: String) -> bool:
	if mode != MODE_HOST or not _is_valid_uuid(owner_id) or not _is_valid_uuid(operation_id):
		return false
	var owner_ops: Dictionary = _base_chest_host_operation_status.get(owner_id, {})
	if owner_ops.has(operation_id):
		return false
	# Refuse new operations rather than pruning old IDs and losing deduplication.
	if owner_ops.size() >= 10000:
		push_error("Net: host chest operation journal reached per-owner safety limit")
		return false
	owner_ops[operation_id] = {"resolved": false, "state": "processing", "created_unix": int(Time.get_unix_time_from_system())}
	_base_chest_host_operation_status[owner_id] = owner_ops
	if not _save_base_chest_host_operation_status():
		owner_ops.erase(operation_id)
		if owner_ops.is_empty():
			_base_chest_host_operation_status.erase(owner_id)
		else:
			_base_chest_host_operation_status[owner_id] = owner_ops
		return false
	return true

func record_base_chest_operation_status(owner_id: String, operation_id: String, accepted: bool, reason: String, revision: int, guest_suit: Dictionary = {}) -> bool:
	if mode != MODE_HOST or not _is_valid_uuid(owner_id) or not _is_valid_uuid(operation_id):
		return false
	var owner_ops: Dictionary = _base_chest_host_operation_status.get(owner_id, {})
	if not owner_ops.has(operation_id):
		return false
	var previous: Dictionary = owner_ops[operation_id]
	if bool(previous.get("resolved", false)):
		return bool(previous.get("accepted", false)) == accepted and str(previous.get("reason", "")) == reason
	owner_ops[operation_id] = {"accepted": accepted, "reason": reason.substr(0, 64), "revision": revision, "resolved": true, "state": "committed" if accepted else "rejected", "created_unix": int(previous.get("created_unix", Time.get_unix_time_from_system()))}
	if not guest_suit.is_empty():
		owner_ops[operation_id]["guest_suit"] = guest_suit
	_base_chest_host_operation_status[owner_id] = owner_ops
	if not _save_base_chest_host_operation_status():
		owner_ops[operation_id] = previous
		_base_chest_host_operation_status[owner_id] = owner_ops
		return false
	return true

func request_pending_base_chest_status(only_unconfirmed: bool = false) -> void:
	if client_chest_world_id.is_empty():
		return
	var operation_ids: Array = []
	for operation_id in _base_chest_client_journal:
		var record: Dictionary = _base_chest_client_journal[operation_id]
		var world_id: String = str(record.get("world_id", ""))
		if only_unconfirmed and record.get("state", "") == "host_resolved_inventory_pending":
			continue
		if world_id.is_empty() or world_id == client_chest_world_id:
			operation_ids.append(operation_id)
	for start in range(0, operation_ids.size(), BASE_CHEST_OPERATION_STATUS_BATCH_SIZE):
		request_base_chest_operation_status(operation_ids.slice(start, start + BASE_CHEST_OPERATION_STATUS_BATCH_SIZE))


func request_base_chest_operation_status(operation_ids: Array) -> void:
	if mode != MODE_CLIENT or not handshake_complete or operation_ids.size() > BASE_CHEST_OPERATION_STATUS_BATCH_SIZE:
		return
	_rpc_request_base_chest_operation_status.rpc_id(1, base_chest_transaction_owner_id, client_chest_world_id, operation_ids)

@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_base_chest_operation_status(owner_id: String, world_id: String, operation_ids: Array) -> void:
	if mode != MODE_HOST or not handshake_complete or not _is_valid_uuid(owner_id) or operation_ids.size() > 128:
		return
	var sender_id: int = multiplayer.get_remote_sender_id()
	if not _is_ready_sender(sender_id):
		return
	for value in operation_ids:
		if not _is_valid_uuid(str(value)):
			return
	base_chest_operation_status_requested.emit(sender_id, owner_id, world_id, operation_ids)

func send_base_chest_operation_status(peer_id: int, owner_id: String, statuses: Dictionary, snapshot: Dictionary, revision: int) -> void:
	if mode != MODE_HOST or not _is_ready_sender(peer_id):
		return
	_rpc_base_chest_operation_status.rpc_id(peer_id, owner_id, statuses, snapshot, revision)

@rpc("authority", "call_remote", "reliable")
func _rpc_base_chest_operation_status(owner_id: String, statuses: Dictionary, snapshot: Dictionary, revision: int) -> void:
	if mode != MODE_CLIENT or owner_id != base_chest_transaction_owner_id:
		return
	base_chest_revision = revision
	base_chest_snapshot_received.emit(snapshot)
	base_chest_revision_received.emit(revision)
	var previous_journal: Dictionary = _base_chest_client_journal.duplicate(true)
	var unresolved_ids: Array = []
	var resolved_operations: Dictionary = {}
	# Remove only authoritative terminal records. Unknown/processing operations
	# remain durable locally and are marked for manual inventory reconciliation;
	# never resend them automatically because their original mutation may have committed.
	for operation_id in statuses:
		var operation_key: String = str(operation_id)
		if not _base_chest_client_journal.has(operation_key):
			continue
		var status: Dictionary = statuses[operation_id]
		var journal_record: Dictionary = _base_chest_client_journal[operation_key] as Dictionary
		var record_world: String = str(journal_record.get("world_id", ""))
		if not record_world.is_empty() and record_world != client_chest_world_id:
			continue
		if bool(status.get("resolved", false)):
			# Keep the local intent until gameplay explicitly confirms that the
			# inventory side has been reconciled and saved. A terminal host result
			# alone is not proof that the client applied its item delta.
			journal_record["state"] = "host_resolved_inventory_pending"
			journal_record["host_status"] = status.duplicate(true)
			journal_record["last_reconciled_unix"] = int(Time.get_unix_time_from_system())
			_base_chest_client_journal[str(operation_id)] = journal_record
			resolved_operations[str(operation_id)] = {
				"operation": (journal_record.get("operation", {}) as Dictionary).duplicate(true),
				"world_id": record_world,
				"status": status.duplicate(true)
			}
		else:
			journal_record["state"] = "reconciliation_required"
			journal_record["host_state"] = str(status.get("state", "unknown"))
			journal_record["last_reconciled_unix"] = int(Time.get_unix_time_from_system())
			_base_chest_client_journal[str(operation_id)] = journal_record
			unresolved_ids.append(str(operation_id))
	if not _save_base_chest_client_journal():
		# Do not tell gameplay that recovery is durable when the journal write failed.
		_base_chest_client_journal = previous_journal
		push_error("Net: chest operation reconciliation could not be persisted; keeping previous journal")
		return
	base_chest_operations_reconciled.emit(owner_id, resolved_operations, unresolved_ids, revision)

func request_elevator_action(action: String, value: int = 0) -> void:
	if mode != MODE_CLIENT or not handshake_complete:
		return
	_rpc_request_elevator_action.rpc_id(1, action, value)

func broadcast_elevator_state(selected_level: int, max_unlocked_level: int) -> void:
	if mode != MODE_HOST or not handshake_complete:
		return
	_send_to_ready_peers(_rpc_elevator_state, [selected_level, max_unlocked_level])

@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_elevator_action(action: String, value: int) -> void:
	if mode != MODE_HOST or action not in ["step", "unlock", "descend", "return"]:
		return
	var sender_id: int = multiplayer.get_remote_sender_id()
	if sender_id <= 1 or not connected_peers.has(sender_id):
		return
	elevator_action_requested.emit(sender_id, action, value)

@rpc("authority", "call_remote", "reliable")
func _rpc_elevator_state(selected_level: int, max_unlocked_level: int) -> void:
	if mode == MODE_CLIENT:
		elevator_state_received.emit(clampi(selected_level, 1, 5), clampi(max_unlocked_level, 1, 5))


# T-50: enemy identity and lifecycle are owned by the host.
func allocate_enemy_net_id() -> int:
	if mode != MODE_HOST:
		return 0
	_next_enemy_net_id += 1
	return _next_enemy_net_id


func broadcast_enemy_spawn(net_id: int, enemy_id: String, spawn_key: String,
		position: Vector3, yaw: float) -> void:
	if mode != MODE_HOST or not handshake_complete or net_id <= 0:
		return
	_send_to_ready_peers(_rpc_enemy_spawn, [net_id, enemy_id, spawn_key, position, yaw])


func broadcast_enemy_despawn(net_id: int, reason: String) -> void:
	if mode != MODE_HOST or not handshake_complete or net_id <= 0:
		return
	_send_to_ready_peers(_rpc_enemy_despawn, [net_id, reason.substr(0, 64)])


func request_enemy_snapshot() -> void:
	if mode != MODE_CLIENT or not handshake_complete:
		return
	_rpc_request_enemy_snapshot.rpc_id(1)


func send_enemy_snapshot(peer_id: int, enemies: Array) -> void:
	if mode != MODE_HOST or not _is_ready_sender(peer_id) or enemies.size() > 512:
		return
	_rpc_enemy_snapshot.rpc_id(peer_id, enemies)


func broadcast_enemy_states(sequence: int, states: Array) -> void:
	if mode != MODE_HOST or raid.in_barrier():
		return
	var stamp: int = Time.get_ticks_msec()
	# Keep independent batches small so one lost datagram only affects a few enemies.
	const BATCH_SIZE: int = 3
	for start in range(0, states.size(), BATCH_SIZE):
		_send_to_ready_peers(_rpc_enemy_states,
			[raid.motion_epoch, stamp, sequence, states.slice(start, start + BATCH_SIZE)])


@rpc("authority", "call_remote", "unreliable", 1)
func _rpc_enemy_states(epoch: int, stamp: int, sequence: int, states: Array) -> void:
	if mode != MODE_CLIENT or epoch != raid.motion_epoch or raid.in_barrier() or states.size() > 3:
		return
	for record: Dictionary in states:
		record["stamp"] = stamp
	enemy_states_received.emit(sequence, states)


func send_doppel_beacon(peer_id: int, level: int, target_position: Vector3) -> void:
	if mode != MODE_HOST or not _is_ready_sender(peer_id) or raid.in_barrier() or level < 1:
		return
	var has_target: bool = target_position.is_finite()
	_rpc_doppel_beacon.rpc_id(peer_id, raid.motion_epoch, level, has_target,
		target_position if has_target else Vector3.ZERO)


@rpc("authority", "call_remote", "unreliable", 1)
func _rpc_doppel_beacon(epoch: int, level: int, has_target: bool, target_position: Vector3) -> void:
	if mode != MODE_CLIENT or epoch != raid.motion_epoch or raid.in_barrier() \
			or level < 1 or (has_target and not target_position.is_finite()):
		return
	doppel_beacon_received.emit(level, target_position if has_target else Vector3.INF)



# T-53: client noises are relayed to the host; only the host distributes them to AI.
func request_noise(position: Vector3, noise_id: String, multiplier: float = 1.0) -> void:
	if mode != MODE_CLIENT or not handshake_complete or noise_id.is_empty() or noise_id.length() > 48:
		return
	if not position.is_finite() or not is_finite(multiplier) or multiplier < 0.0 or multiplier > 2.0:
		return
	_rpc_request_noise.rpc_id(1, position, noise_id, multiplier)


@rpc("any_peer", "call_remote", "unreliable", 3)
func _rpc_request_noise(position: Vector3, noise_id: String, multiplier: float) -> void:
	if mode != MODE_HOST or not handshake_complete or noise_id.is_empty() or noise_id.length() > 48:
		return
	var sender_id: int = multiplayer.get_remote_sender_id()
	if sender_id <= 1 or not _is_ready_sender(sender_id):
		return
	if not position.is_finite() or not is_finite(multiplier) or multiplier < 0.0 or multiplier > 2.0:
		return
	var now_ms: int = Time.get_ticks_msec()
	var peer_times: Dictionary = _last_noise_request_by_peer.get(sender_id, {}) as Dictionary
	if now_ms - int(peer_times.get(noise_id, -1000000)) < 25:
		return
	peer_times[noise_id] = now_ms
	_last_noise_request_by_peer[sender_id] = peer_times
	noise_requested.emit(sender_id, position, noise_id, multiplier)



# T-55: one-shot positional sound events. The local peer plays its own sound;
# the host relays it to every other ready peer.
const NETWORK_SOUND_IDS: Array[String] = ["laser_shot", "drop_rock", "drop_dirt", "drop_slime", "drop_water", "drop_lava", "step_rock", "step_dirt", "step_slime", "step_water", "step_lava", "pickaxe_swing", "pickaxe_hit_flesh", "pickaxe_hit_rock", "pickaxe_clang", "flare_land"]


func request_sound_event(position: Vector3, sound_id: String, sneaking: bool = false) -> void:
	if mode != MODE_CLIENT or not handshake_complete or not NETWORK_SOUND_IDS.has(sound_id):
		return
	if not position.is_finite():
		return
	_rpc_request_sound_event.rpc_id(1, position, sound_id, sneaking)


@rpc("any_peer", "call_remote", "unreliable", 3)
func _rpc_request_sound_event(position: Vector3, sound_id: String, sneaking: bool) -> void:
	if mode != MODE_HOST or not handshake_complete or not NETWORK_SOUND_IDS.has(sound_id):
		return
	var sender_id: int = multiplayer.get_remote_sender_id()
	if not _is_ready_sender(sender_id) or not position.is_finite():
		return
	var now_ms: int = Time.get_ticks_msec()
	var peer_times: Dictionary = _last_sound_request_by_peer.get(sender_id, {}) as Dictionary
	if now_ms - int(peer_times.get(sound_id, -1000000)) < 80:
		return
	peer_times[sound_id] = now_ms
	_last_sound_request_by_peer[sender_id] = peer_times
	sound_event_requested.emit(sender_id, position, sound_id, sneaking)


func broadcast_sound_event(position: Vector3, sound_id: String, exclude_peer_id: int = 0, sneaking: bool = false) -> void:
	if mode != MODE_HOST or not handshake_complete or not NETWORK_SOUND_IDS.has(sound_id) \
			or not position.is_finite():
		return
	for raw_peer_id in handshake_peers.keys():
		var peer_id: int = int(raw_peer_id)
		if peer_id != exclude_peer_id and _is_ready_sender(peer_id):
			_rpc_sound_event.rpc_id(peer_id, position, sound_id, sneaking)


@rpc("authority", "call_remote", "unreliable", 3)
func _rpc_sound_event(position: Vector3, sound_id: String, sneaking: bool) -> void:
	if mode != MODE_CLIENT or not handshake_complete or not NETWORK_SOUND_IDS.has(sound_id):
		return
	if not position.is_finite():
		return
	sound_event_received.emit(position, sound_id, sneaking)


# T-55: cosmetic laser projectile replication. Damage remains in the combat pipeline.
func request_laser_shot(origin: Vector3, direction: Vector3) -> void:
	if mode != MODE_CLIENT or not handshake_complete or not origin.is_finite() or not direction.is_finite():
		return
	if direction.length_squared() < 0.9 or direction.length_squared() > 1.1:
		return
	_rpc_request_laser_shot.rpc_id(1, origin, direction.normalized())


func broadcast_laser_shot(origin: Vector3, direction: Vector3) -> void:
	_broadcast_laser_shot_to_peers(origin, direction, 0)


func relay_laser_shot(origin: Vector3, direction: Vector3, exclude_peer_id: int = 0) -> void:
	if mode != MODE_HOST or not handshake_complete or not origin.is_finite() or not direction.is_finite():
		return
	if direction.length_squared() < 0.9 or direction.length_squared() > 1.1:
		return
	var normalized_direction: Vector3 = direction.normalized()
	laser_shot_received.emit(origin, normalized_direction)
	_broadcast_laser_shot_to_peers(origin, normalized_direction, exclude_peer_id)


func _broadcast_laser_shot_to_peers(origin: Vector3, direction: Vector3, exclude_peer_id: int) -> void:
	if mode != MODE_HOST or not handshake_complete:
		return
	for raw_peer_id in handshake_peers.keys():
		var peer_id: int = int(raw_peer_id)
		if peer_id != exclude_peer_id and _is_ready_sender(peer_id):
			_rpc_laser_shot.rpc_id(peer_id, origin, direction)


@rpc("any_peer", "call_remote", "unreliable", 3)
func _rpc_request_laser_shot(origin: Vector3, direction: Vector3) -> void:
	if mode != MODE_HOST or not handshake_complete or not origin.is_finite() or not direction.is_finite():
		return
	var sender_id: int = multiplayer.get_remote_sender_id()
	if not _is_ready_sender(sender_id):
		return
	if direction.length_squared() < 0.9 or direction.length_squared() > 1.1:
		return
	var now_ms: int = Time.get_ticks_msec()
	if now_ms - int(_last_laser_shot_by_peer.get(sender_id, -1000000)) < 100:
		return
	_last_laser_shot_by_peer[sender_id] = now_ms
	laser_shot_requested.emit(sender_id, origin, direction.normalized())


@rpc("authority", "call_remote", "unreliable", 3)
func _rpc_laser_shot(origin: Vector3, direction: Vector3) -> void:
	if mode != MODE_CLIENT or not handshake_complete or not origin.is_finite() or not direction.is_finite():
		return
	if direction.length_squared() < 0.9 or direction.length_squared() > 1.1:
		return
	laser_shot_received.emit(origin, direction.normalized())


# T-55: remote positional loops for drill and flamethrower.
const NETWORK_TOOL_LOOP_IDS: Array[String] = ["drill", "flamer"]


func set_tool_loop(loop_id: String, active: bool) -> void:
	if not NETWORK_TOOL_LOOP_IDS.has(loop_id) or not handshake_complete:
		return
	if mode == MODE_CLIENT:
		_rpc_request_tool_loop.rpc_id(1, loop_id, active)
	elif mode == MODE_HOST:
		tool_loop_received.emit(1, loop_id, active)
		_broadcast_tool_loop(1, loop_id, active)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_tool_loop(loop_id: String, active: bool) -> void:
	if mode != MODE_HOST or not handshake_complete or not NETWORK_TOOL_LOOP_IDS.has(loop_id):
		return
	var sender_id: int = multiplayer.get_remote_sender_id()
	if not _is_ready_sender(sender_id):
		return
	var now_ms: int = Time.get_ticks_msec()
	# A stop transition must never be throttled; otherwise a short tool use can
	# leave the remote loop playing after the owner has stopped it.
	if active and now_ms - int(_last_tool_loop_request_by_peer.get(sender_id, -1000000)) < 100:
		return
	_last_tool_loop_request_by_peer[sender_id] = now_ms
	tool_loop_received.emit(sender_id, loop_id, active)
	_broadcast_tool_loop(sender_id, loop_id, active, sender_id)


func _broadcast_tool_loop(peer_id: int, loop_id: String, active: bool,
		exclude_peer_id: int = 0) -> void:
	if mode != MODE_HOST or not handshake_complete or not NETWORK_TOOL_LOOP_IDS.has(loop_id):
		return
	for raw_peer_id in handshake_peers.keys():
		var target_peer_id: int = int(raw_peer_id)
		if target_peer_id != exclude_peer_id and _is_ready_sender(target_peer_id):
			_rpc_tool_loop.rpc_id(target_peer_id, peer_id, loop_id, active)


@rpc("authority", "call_remote", "reliable")
func _rpc_tool_loop(peer_id: int, loop_id: String, active: bool) -> void:
	if mode != MODE_CLIENT or not handshake_complete or peer_id <= 0 \
			or not NETWORK_TOOL_LOOP_IDS.has(loop_id):
		return
	tool_loop_received.emit(peer_id, loop_id, active)


func broadcast_enemy_damaged(net_id: int, amount: float, direction: Vector3,
		hit_position: Vector3, damage_type: int, crit: bool,
		current_health: float, max_health: float) -> void:
	if mode != MODE_HOST or not handshake_complete or net_id <= 0 or amount <= 0.0:
		return
	_send_to_ready_peers(_rpc_enemy_damaged, [net_id, amount, direction, hit_position, damage_type, crit,
		current_health, max_health])


@rpc("authority", "call_remote", "reliable")
func _rpc_enemy_damaged(net_id: int, amount: float, direction: Vector3,
		hit_position: Vector3, damage_type: int, crit: bool,
		current_health: float, max_health: float) -> void:
	if mode != MODE_CLIENT or not handshake_complete or net_id <= 0:
		return
	if not is_finite(amount) or amount <= 0.0 or amount > 100000.0:
		return
	if not direction.is_finite() or not hit_position.is_finite():
		return
	if damage_type < 0 or damage_type > 8:
		return
	if not is_finite(current_health) or not is_finite(max_health) or max_health <= 0.0:
		return
	enemy_damaged_received.emit(net_id, amount, direction, hit_position, damage_type,
		crit, clampf(current_health, 0.0, max_health), max_health)


func send_player_hit(peer_id: int, integrity_damage: float, breach_chance: float,
		knockback: Vector3, hit_text: String, breach_text: String) -> void:
	if mode != MODE_HOST or not handshake_complete or peer_id <= 1 \
			or not connected_peers.has(peer_id) or not handshake_peers.has(peer_id):
		return
	if not is_finite(integrity_damage) or integrity_damage <= 0.0 or integrity_damage > 1000.0:
		return
	if not is_finite(breach_chance) or breach_chance < 0.0 or breach_chance > 1.0 or not knockback.is_finite():
		return
	_rpc_player_hit.rpc_id(peer_id, integrity_damage, breach_chance, knockback,
		hit_text.substr(0, 128), breach_text.substr(0, 128))


@rpc("authority", "call_remote", "reliable")
func _rpc_player_hit(integrity_damage: float, breach_chance: float, knockback: Vector3,
		hit_text: String, breach_text: String) -> void:
	if mode != MODE_CLIENT or not handshake_complete:
		return
	if not is_finite(integrity_damage) or integrity_damage <= 0.0 or integrity_damage > 1000.0:
		return
	if not is_finite(breach_chance) or breach_chance < 0.0 or breach_chance > 1.0 or not knockback.is_finite():
		return
	player_hit_received.emit(integrity_damage, breach_chance, knockback,
		hit_text.substr(0, 128), breach_text.substr(0, 128))


# T-52: client submits only intent; host computes hit and damage.
func request_enemy_combat(attack_type: String, payload: Dictionary) -> int:
	if mode != MODE_CLIENT or not handshake_complete:
		return -1
	if attack_type not in ["laser", "melee", "flame", "dynamite"] or payload.size() > 8:
		return -1
	_enemy_combat_request_id += 1
	_rpc_request_enemy_combat.rpc_id(1, attack_type, payload, _enemy_combat_request_id)
	return _enemy_combat_request_id


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_enemy_combat(attack_type: String, payload: Dictionary, request_id: int) -> void:
	if mode != MODE_HOST or not handshake_complete:
		return
	var sender_id: int = multiplayer.get_remote_sender_id()
	if sender_id <= 1 or not connected_peers.has(sender_id) or not handshake_peers.has(sender_id):
		return
	if request_id <= 0:
		return
	var cache_key: String = "%d:%d" % [sender_id, request_id]
	if _enemy_combat_result_cache.has(cache_key):
		_replay_enemy_combat_result(sender_id, _enemy_combat_result_cache[cache_key] as Dictionary)
		return
	if request_id <= int(_last_enemy_combat_request_by_peer.get(sender_id, 0)):
		complete_enemy_combat_request(sender_id, request_id, false, "stale_request")
		return
	_last_enemy_combat_request_by_peer[sender_id] = request_id
	if attack_type not in ["laser", "melee", "flame", "dynamite"] or payload.size() > 8:
		complete_enemy_combat_request(sender_id, request_id, false, "invalid_payload")
		return
	enemy_combat_request_received.emit(sender_id, request_id, attack_type, payload.duplicate(true))


func complete_enemy_combat_request(peer_id: int, request_id: int, accepted: bool, reason: String = "ok") -> void:
	if mode != MODE_HOST or peer_id <= 0 or request_id <= 0:
		return
	var result: Dictionary = {"request_id": request_id, "accepted": accepted, "reason": reason.substr(0, 64)}
	var cache_key: String = "%d:%d" % [peer_id, request_id]
	if not _enemy_combat_result_cache.has(cache_key):
		_enemy_combat_result_order.append(cache_key)
	_enemy_combat_result_cache[cache_key] = result
	while _enemy_combat_result_order.size() > MAX_ENEMY_COMBAT_RESULT_CACHE:
		var old_key: String = _enemy_combat_result_order.pop_front()
		_enemy_combat_result_cache.erase(old_key)
	if peer_id > 1 and connected_peers.has(peer_id):
		_rpc_enemy_combat_result.rpc_id(peer_id, request_id, accepted, reason.substr(0, 64))


func _replay_enemy_combat_result(peer_id: int, result: Dictionary) -> void:
	if peer_id <= 1 or not connected_peers.has(peer_id):
		return
	_rpc_enemy_combat_result.rpc_id(peer_id, int(result.get("request_id", 0)),
		bool(result.get("accepted", false)), str(result.get("reason", "rejected")))


func _enemy_last_combat_request_erase_peer(peer_id: int) -> void:
	_last_enemy_combat_request_by_peer.erase(peer_id)
	var prefix: String = "%d:" % peer_id
	var keys_to_erase: Array[String] = []
	for raw_key in _enemy_combat_result_cache.keys():
		var key: String = str(raw_key)
		if key.begins_with(prefix):
			keys_to_erase.append(key)
	for key in keys_to_erase:
		_enemy_combat_result_cache.erase(key)
	var remaining_order: Array[String] = []
	for key in _enemy_combat_result_order:
		if not key.begins_with(prefix):
			remaining_order.append(key)
	_enemy_combat_result_order = remaining_order


@rpc("authority", "call_remote", "reliable")
func _rpc_enemy_combat_result(request_id: int, accepted: bool, reason: String) -> void:
	if mode != MODE_CLIENT or request_id <= 0:
		return
	enemy_combat_result_received.emit(request_id, accepted, reason.substr(0, 64))


func broadcast_enemy_died(net_id: int, enemy_id: String, spawn_key: String,
		position: Vector3, yaw: float, dismembered: bool) -> void:
	if mode != MODE_HOST or not handshake_complete or net_id <= 0:
		return
	_send_to_ready_peers(_rpc_enemy_died, [net_id, enemy_id, spawn_key, position, yaw, dismembered])


@rpc("authority", "call_remote", "reliable")
func _rpc_enemy_died(net_id: int, enemy_id: String, spawn_key: String,
		position: Vector3, yaw: float, dismembered: bool) -> void:
	if mode != MODE_CLIENT or not handshake_complete or net_id <= 0:
		return
	if enemy_id.is_empty() or enemy_id.length() > 64 or spawn_key.length() > 128:
		return
	if not is_finite(position.x) or not is_finite(position.y) or not is_finite(position.z) or not is_finite(yaw):
		return
	enemy_died_received.emit(net_id, enemy_id, spawn_key, position, yaw, dismembered)


func send_enemy_kill_xp(peer_id: int, enemy_id: String, xp_reward: int,
		reward_multiplier: float = 1.0) -> void:
	if mode != MODE_HOST or not handshake_complete or peer_id <= 1 or not connected_peers.has(peer_id):
		return
	talent_kill.emit(peer_id, enemy_id, xp_reward, reward_multiplier)


func talent_uuid(peer: int) -> String:
	return str(_peer_uuid_by_id.get(peer, ""))


func request_talent(action: String, revision: int, plan: Array) -> void:
	if is_client() and handshake_complete:
		_rpc_talent_command.rpc_id(1, raid.motion_epoch, action, revision, plan)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_talent_command(epoch: int, action: String, revision: int, plan: Array) -> void:
	var peer := multiplayer.get_remote_sender_id()
	if mode != MODE_HOST or not handshake_peers.has(peer) or epoch != raid.motion_epoch:
		return
	if plan.size() <= 3 and action in ["allocate", "strength", "agility", "flare", "patch_kit"]:
		talent_command.emit(peer, action, revision, plan)


func send_talents(peer: int, snapshot: Dictionary, action: String, payload: Array = []) -> void:
	if mode == MODE_HOST and handshake_peers.has(peer):
		_rpc_talent_update.rpc_id(peer, raid.motion_epoch, snapshot, action, payload)


@rpc("authority", "call_remote", "reliable")
func _rpc_talent_update(epoch: int, snapshot: Dictionary, action: String, payload: Array) -> void:
	if is_client() and handshake_complete and epoch == raid.motion_epoch:
		talent_update.emit(snapshot, action, payload)



@rpc("authority", "call_remote", "reliable")
func _rpc_enemy_spawn(net_id: int, enemy_id: String, spawn_key: String,
		position: Vector3, yaw: float) -> void:
	if mode != MODE_CLIENT or not handshake_complete:
		return
	if net_id <= 0 or enemy_id.is_empty() or enemy_id.length() > 64 or spawn_key.length() > 128:
		return
	if absf(position.x) > 100000.0 or absf(position.y) > 100000.0 or absf(position.z) > 100000.0:
		return
	if absf(yaw) > 100000.0:
		return
	enemy_spawn_received.emit(net_id, enemy_id, spawn_key, position, yaw)


@rpc("authority", "call_remote", "reliable")
func _rpc_enemy_despawn(net_id: int, reason: String) -> void:
	if mode != MODE_CLIENT or not handshake_complete or net_id <= 0:
		return
	enemy_despawn_received.emit(net_id, reason.substr(0, 64))


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_enemy_snapshot() -> void:
	if mode != MODE_HOST or not handshake_complete:
		return
	var sender_id: int = multiplayer.get_remote_sender_id()
	if sender_id <= 1 or not connected_peers.has(sender_id) or not handshake_peers.has(sender_id):
		return
	enemy_snapshot_requested.emit(sender_id)


@rpc("authority", "call_remote", "reliable")
func _rpc_enemy_snapshot(enemies: Array) -> void:
	if mode != MODE_CLIENT or not handshake_complete or enemies.size() > 512:
		return
	enemy_snapshot_received.emit(enemies.duplicate(true))


# T-41: terrain operations are requested by an owner and committed by the host.
func get_local_peer_id() -> int:
	if mode == MODE_HOST or mode == MODE_OFFLINE:
		return 1
	return multiplayer.get_unique_id()


func next_brush_op_id() -> int:
	if mode != MODE_HOST:
		return -1
	_next_brush_op_id += 1
	return _next_brush_op_id


func request_brush(operation: Dictionary, requester_peer_id: int = -1) -> int:
	if mode != MODE_HOST and mode != MODE_CLIENT:
		return -1
	if mode == MODE_CLIENT and not handshake_complete:
		return -1
	if operation.is_empty() or operation.size() > 16:
		return -1
	_brush_request_id += 1
	var request_id: int = _brush_request_id
	if MineTrace.enabled:
		MineTrace.mark(&"brush_request_send", {"request_id": request_id, "kind": operation.get("kind"), "peer": requester_peer_id})
	if mode == MODE_HOST:
		# Let the caller save request_id before Main can emit a local commit.
		var local_requester: int = requester_peer_id if requester_peer_id > 0 else 1
		call_deferred("_queue_brush_request", local_requester, request_id, operation.duplicate(true))
	else:
		if MineTrace.enabled:
			var serialize_started: int = MineTrace.start()
			var payload_bytes: int = var_to_bytes([operation, request_id]).size()
			MineTrace.span(&"brush_rpc_serialize", serialize_started, {
				"type": "request", "request_id": request_id, "variant_bytes": payload_bytes
			})
		_rpc_request_brush.rpc_id(1, operation, request_id)
	return request_id


@rpc("any_peer", "call_remote", "reliable", 2)
func _rpc_request_brush(operation: Dictionary, request_id: int) -> void:
	if mode != MODE_HOST or not handshake_complete:
		return
	var sender_id: int = multiplayer.get_remote_sender_id()
	if sender_id <= 1 or not connected_peers.has(sender_id) or not handshake_peers.has(sender_id):
		return
	_queue_brush_request(sender_id, request_id, operation)


func _queue_brush_request(peer_id: int, request_id: int, operation: Dictionary) -> void:
	if mode != MODE_HOST or request_id <= 0:
		return
	var cache_key: String = "%d:%d" % [peer_id, request_id]
	if _brush_result_cache.has(cache_key):
		_replay_brush_result(peer_id, _brush_result_cache[cache_key] as Dictionary)
		return
	if peer_id > 1 and (not connected_peers.has(peer_id) or not handshake_peers.has(peer_id)):
		return
	if operation.is_empty() or operation.size() > 16:
		reject_brush_request(peer_id, request_id, "invalid_payload", operation)
		return
	var last_id: int = int(_last_brush_request_by_peer.get(peer_id, 0))
	if request_id <= last_id:
		reject_brush_request(peer_id, request_id, "stale_request", operation)
		return
	_last_brush_request_by_peer[peer_id] = request_id
	brush_request_received.emit(peer_id, request_id, operation.duplicate(true))


func complete_brush_request(peer_id: int, request_id: int, commit: Dictionary) -> void:
	if mode != MODE_HOST or request_id <= 0 or commit.is_empty():
		return
	var final_commit: Dictionary = commit.duplicate(true)
	final_commit["requester_peer_id"] = peer_id
	final_commit["request_id"] = request_id
	_cache_brush_result(peer_id, request_id, {"accepted": true, "commit": final_commit})
	if MineTrace.enabled:
		MineTrace.mark(&"brush_commit_send", {"peer": peer_id, "request_id": request_id, "op_id": commit.get("op_id"), "op_seed": commit.get("op_seed")})
		var serialize_started: int = MineTrace.start()
		var payload_bytes: int = var_to_bytes([final_commit]).size()
		MineTrace.span(&"brush_rpc_serialize", serialize_started, {
			"type": "commit", "peer": peer_id, "request_id": request_id,
			"op_id": commit.get("op_id"), "variant_bytes": payload_bytes
		})
	_send_to_ready_peers(_rpc_brush_commit, [final_commit])
	brush_commit_received.emit(final_commit)


func reject_brush_request(peer_id: int, request_id: int, reason: String, operation: Dictionary = {}) -> void:
	if mode != MODE_HOST or request_id <= 0:
		return
	var safe_reason: String = reason.substr(0, 64)
	var safe_operation: Dictionary = operation.duplicate(true)
	var result: Dictionary = {"accepted": false, "reason": safe_reason,
		"operation": safe_operation, "request_id": request_id}
	if MineTrace.enabled:
		MineTrace.mark(&"brush_reject_send", {"peer": peer_id, "request_id": request_id, "reason": safe_reason})
	_cache_brush_result(peer_id, request_id, result)
	if peer_id == 1:
		brush_rejected.emit(request_id, safe_reason, safe_operation)
	elif connected_peers.has(peer_id):
		_rpc_brush_rejected.rpc_id(peer_id, request_id, safe_reason, safe_operation)


func _cache_brush_result(peer_id: int, request_id: int, result: Dictionary) -> void:
	var key: String = "%d:%d" % [peer_id, request_id]
	if not _brush_result_cache.has(key):
		_brush_result_order.append(key)
	_brush_result_cache[key] = result.duplicate(true)
	while _brush_result_order.size() > MAX_BRUSH_RESULT_CACHE:
		var old_key: String = _brush_result_order.pop_front()
		_brush_result_cache.erase(old_key)


func _replay_brush_result(peer_id: int, result: Dictionary) -> void:
	if peer_id <= 1:
		return
	if bool(result.get("accepted", false)):
		var previous_commit: Dictionary = result.get("commit", {}) as Dictionary
		if not previous_commit.is_empty() and connected_peers.has(peer_id):
			_rpc_brush_commit.rpc_id(peer_id, previous_commit)
	else:
		_rpc_brush_rejected.rpc_id(peer_id, int(result.get("request_id", 0)),
			str(result.get("reason", "rejected")), result.get("operation", {}) as Dictionary)


func _brush_cache_erase_peer(peer_id: int) -> void:
	var prefix: String = "%d:" % peer_id
	var remove_keys: Array[String] = []
	for raw_key in _brush_result_cache.keys():
		var key: String = str(raw_key)
		if key.begins_with(prefix):
			remove_keys.append(key)
	for key in remove_keys:
		_brush_result_cache.erase(key)
		_brush_result_order.erase(key)


@rpc("authority", "call_remote", "reliable", 2)
func _rpc_brush_commit(commit: Dictionary) -> void:
	if mode != MODE_CLIENT or commit.is_empty() or commit.size() > 32:
		return
	last_received_brush_op_id = maxi(last_received_brush_op_id, int(commit.get("op_id", 0)))
	brush_commit_received.emit(commit.duplicate(true))



# T-42: reliable ordered authoritative liquid cell stream.
func broadcast_liquid_cells(cells: Array) -> void:
	if mode != MODE_HOST or not handshake_complete or cells.is_empty() or cells.size() > LiquidPacket.MAX_CELLS:
		return
	_liquid_state_sequence += 1
	_send_to_ready_peers(_rpc_liquid_cells, [_liquid_state_sequence, LiquidPacket.encode(cells)])


@rpc("authority", "call_remote", "reliable", 3)
func _rpc_liquid_cells(sequence: int, payload: PackedByteArray) -> void:
	if mode != MODE_CLIENT or not handshake_complete or sequence <= _last_liquid_state_sequence:
		return
	var cells: Array = LiquidPacket.decode(payload)
	if cells.is_empty():
		return
	_last_liquid_state_sequence = sequence
	liquid_cells_received.emit(cells)




@rpc("authority", "call_remote", "reliable", 2)
func _rpc_brush_rejected(request_id: int, reason: String, operation: Dictionary) -> void:
	if mode != MODE_CLIENT:
		return
	brush_rejected.emit(request_id, reason, operation.duplicate(true))


# T-54: lifecycle RPCs for world props and single-owner pickup requests.
func allocate_prop_net_id() -> int:
	if mode != MODE_HOST:
		return 0
	_next_prop_net_id += 1
	return _next_prop_net_id


func request_prop_snapshot() -> void:
	if mode != MODE_CLIENT or not handshake_complete:
		return
	_rpc_request_prop_snapshot.rpc_id(1)

@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_prop_snapshot() -> void:
	if mode != MODE_HOST or not handshake_complete:
		return
	var sender_id: int = multiplayer.get_remote_sender_id()
	if not _is_ready_sender(sender_id):
		return
	prop_snapshot_requested.emit(sender_id)

func send_prop_snapshot(peer_id: int, props: Array) -> void:
	if mode != MODE_HOST or peer_id <= 0 or not connected_peers.has(peer_id) or props.size() > 2000:
		return
	_rpc_prop_snapshot.rpc_id(peer_id, props.duplicate(true))

@rpc("authority", "call_remote", "reliable")
func _rpc_prop_snapshot(props: Array) -> void:
	if mode != MODE_CLIENT or props.size() > 2000:
		return
	var safe_props: Array = []
	for raw_prop in props:
		if raw_prop is Dictionary and (raw_prop as Dictionary).size() <= 20 and int((raw_prop as Dictionary).get("net_id", 0)) > 0:
			safe_props.append((raw_prop as Dictionary).duplicate(true))
	prop_snapshot_received.emit(safe_props)

func broadcast_prop_spawn(prop: Dictionary) -> void:
	if mode != MODE_HOST or not handshake_complete or prop.is_empty() or prop.size() > 20:
		return
	_send_to_ready_peers(_rpc_prop_spawn, [prop.duplicate(true)])


func broadcast_prop_state(prop: Dictionary) -> void:
	if mode != MODE_HOST or not handshake_complete or prop.is_empty() or prop.size() > 20:
		return
	_send_to_ready_peers(_rpc_prop_state, [prop.duplicate(true)])


func broadcast_prop_settled(net_id: int, position: Vector3, rotation: Vector3, velocity: Vector3) -> void:
	if mode != MODE_HOST or not handshake_complete or net_id <= 0 or not position.is_finite() or not rotation.is_finite() or not velocity.is_finite():
		return
	_send_to_ready_peers(_rpc_prop_settled, [net_id, position, rotation, velocity])


func broadcast_dynamite_explosion(position: Vector3, radius: float, rock_color: Color, fx_tier: String) -> void:
	if mode != MODE_HOST or not handshake_complete or not position.is_finite() or radius <= 0.0:
		return
	_send_to_ready_peers(_rpc_dynamite_explosion, [position, radius, rock_color, fx_tier])

@rpc("authority", "call_remote", "reliable")
func _rpc_dynamite_explosion(position: Vector3, radius: float, rock_color: Color, fx_tier: String) -> void:
	if mode != MODE_CLIENT or not position.is_finite() or radius <= 0.0 or radius > 20.0:
		return
	dynamite_explosion_received.emit(position, radius, rock_color, fx_tier)

func broadcast_prop_remove(net_id: int) -> void:
	if mode != MODE_HOST or not handshake_complete or net_id <= 0:
		return
	_send_to_ready_peers(_rpc_prop_remove, [net_id])


func request_corpse_snapshot(corpse_key: String) -> int:
	if mode != MODE_CLIENT or not handshake_complete or corpse_key.is_empty() or corpse_key.length() > 160:
		return -1
	_corpse_request_id += 1
	_rpc_request_corpse_snapshot.rpc_id(1, corpse_key, _corpse_request_id)
	return _corpse_request_id

func request_corpse_transaction(corpse_key: String, operation: Dictionary, expected_revision: int) -> int:
	if mode != MODE_CLIENT or not handshake_complete or corpse_key.is_empty() or corpse_key.length() > 160 or operation.is_empty() or operation.size() > 12:
		return -1
	_corpse_request_id += 1
	_rpc_request_corpse_transaction.rpc_id(1, corpse_key, operation, expected_revision, _corpse_request_id)
	return _corpse_request_id

func send_corpse_snapshot(peer_id: int, corpse_key: String, snapshot: Array, revision: int) -> void:
	if mode != MODE_HOST or peer_id <= 0 or not connected_peers.has(peer_id) or corpse_key.is_empty() or snapshot.size() > 128:
		return
	_rpc_corpse_snapshot.rpc_id(peer_id, corpse_key, snapshot.duplicate(true), revision)


func broadcast_corpse_snapshot(corpse_key: String, snapshot: Array, revision: int) -> void:
	if mode != MODE_HOST or not handshake_complete or corpse_key.is_empty() or corpse_key.length() > 160 or revision < 0 or snapshot.size() > 128:
		return
	_send_to_ready_peers(_rpc_corpse_snapshot, [corpse_key, snapshot.duplicate(true), revision])

func send_corpse_transaction_result(peer_id: int, corpse_key: String, request_id: int, accepted: bool, snapshot: Array, revision: int, reason: String = "") -> void:
	if mode != MODE_HOST or peer_id <= 0 or request_id <= 0 or snapshot.size() > 128:
		return
	var cache_key: String = "%d:%d" % [peer_id, request_id]
	var result: Dictionary = {
		"corpse_key": corpse_key, "accepted": accepted,
		"snapshot": snapshot.duplicate(true), "revision": revision, "reason": reason
	}
	if not _corpse_transaction_result_cache.has(cache_key):
		_corpse_transaction_result_order.append(cache_key)
	_corpse_transaction_result_cache[cache_key] = result
	while _corpse_transaction_result_order.size() > MAX_CORPSE_TRANSACTION_RESULT_CACHE:
		_corpse_transaction_result_cache.erase(_corpse_transaction_result_order.pop_front())
	if connected_peers.has(peer_id):
		_rpc_corpse_transaction_result.rpc_id(peer_id, corpse_key, request_id, accepted, snapshot.duplicate(true), revision, reason)

func replay_corpse_transaction_result(peer_id: int, request_id: int) -> bool:
	if mode != MODE_HOST or peer_id <= 0 or request_id <= 0:
		return false
	var cache_key: String = "%d:%d" % [peer_id, request_id]
	if not _corpse_transaction_result_cache.has(cache_key):
		return false
	var cached: Dictionary = _corpse_transaction_result_cache[cache_key]
	if connected_peers.has(peer_id):
		_rpc_corpse_transaction_result.rpc_id(peer_id,
			str(cached.get("corpse_key", "")), request_id,
			bool(cached.get("accepted", false)), cached.get("snapshot", []) as Array,
			int(cached.get("revision", -1)), str(cached.get("reason", "")))
	return true


func send_corpse_item_offer(peer_id: int, corpse_key: String, request_id: int, item_id: String, count: int, meta: Dictionary, revision: int) -> void:
	if mode != MODE_HOST or peer_id <= 0 or not connected_peers.has(peer_id) or request_id <= 0 or item_id.is_empty() or count <= 0:
		return
	_rpc_corpse_item_offer.rpc_id(peer_id, corpse_key, request_id, item_id, count, meta.duplicate(true), revision)


func commit_corpse_item(corpse_key: String, request_id: int, accepted_count: int) -> void:
	if mode != MODE_CLIENT or not handshake_complete or corpse_key.is_empty() or request_id <= 0 or accepted_count < 0:
		return
	_rpc_corpse_item_commit.rpc_id(1, corpse_key, request_id, accepted_count)


func request_pickup(net_id: int, requested_count: int = 9999) -> int:
	if mode != MODE_CLIENT or not handshake_complete or net_id <= 0 or requested_count <= 0 or requested_count > 9999:
		return -1
	_pickup_request_id += 1
	_rpc_request_pickup.rpc_id(1, net_id, requested_count, _pickup_request_id)
	return _pickup_request_id

func commit_pickup(request_id: int, accepted_count: int) -> void:
	if mode != MODE_CLIENT or not handshake_complete or request_id <= 0 or accepted_count < 0:
		return
	_rpc_pickup_commit.rpc_id(1, request_id, accepted_count)


func request_drop(item_id: String, count: int, meta: Dictionary, position: Vector3, velocity: Vector3) -> int:
	if mode != MODE_CLIENT or not handshake_complete or item_id.is_empty() or item_id.length() > 128 \
			or count <= 0 or count > 9999 or meta.size() > 32 \
			or not position.is_finite() or not velocity.is_finite():
		return -1
	_drop_request_id += 1
	_rpc_request_drop.rpc_id(1, item_id, count, meta.duplicate(true), position, velocity, _drop_request_id)
	return _drop_request_id


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_drop(item_id: String, count: int, meta: Dictionary, position: Vector3, velocity: Vector3, request_id: int) -> void:
	if mode != MODE_HOST or not handshake_complete or item_id.is_empty() or item_id.length() > 128 \
			or count <= 0 or count > 9999 or meta.size() > 32 or request_id <= 0 \
			or not position.is_finite() or not velocity.is_finite():
		return
	var sender_id: int = multiplayer.get_remote_sender_id()
	if not _is_ready_sender(sender_id):
		return
	var result_key: String = "%d:%d" % [sender_id, request_id]
	if _drop_result_cache.has(result_key):
		var cached_accepted: bool = bool(_drop_result_cache[result_key])
		_rpc_drop_result.rpc_id(sender_id, request_id, cached_accepted)
		return
	if request_id <= int(_last_drop_request_by_peer.get(sender_id, 0)):
		_rpc_drop_result.rpc_id(sender_id, request_id, false)
		return
	_last_drop_request_by_peer[sender_id] = request_id
	drop_requested.emit(sender_id, item_id, count, meta.duplicate(true), position, velocity, request_id)


func complete_drop_request(peer_id: int, request_id: int, accepted: bool) -> void:
	if mode != MODE_HOST or peer_id <= 0 or request_id <= 0:
		return
	var result_key: String = "%d:%d" % [peer_id, request_id]
	if not _drop_result_cache.has(result_key):
		_drop_result_order.append(result_key)
	_drop_result_cache[result_key] = accepted
	while _drop_result_order.size() > MAX_DROP_RESULT_CACHE:
		_drop_result_cache.erase(_drop_result_order.pop_front())
	if peer_id == 1:
		drop_result_received.emit(request_id, accepted)
	elif connected_peers.has(peer_id):
		_rpc_drop_result.rpc_id(peer_id, request_id, accepted)

@rpc("authority", "call_remote", "reliable")
func _rpc_drop_result(request_id: int, accepted: bool) -> void:
	if mode != MODE_CLIENT or request_id <= 0:
		return
	drop_result_received.emit(request_id, accepted)

func request_flare_drop(position: Vector3, velocity: Vector3, burn_left: float, lit: bool = true) -> int:
	if mode != MODE_CLIENT or not handshake_complete or not position.is_finite() or not velocity.is_finite() \
			or velocity.length() > 20.0 or burn_left < -1.0 or burn_left > 300.0:
		return -1
	_flare_drop_request_id += 1
	_rpc_request_flare_drop.rpc_id(1, position, velocity, burn_left, lit, _flare_drop_request_id)
	return _flare_drop_request_id


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_flare_drop(position: Vector3, velocity: Vector3, burn_left: float, lit: bool, request_id: int) -> void:
	if mode != MODE_HOST or not handshake_complete or request_id <= 0 or not position.is_finite() \
			or not velocity.is_finite() or velocity.length() > 20.0 or burn_left < -1.0 or burn_left > 300.0:
		return
	var sender_id: int = multiplayer.get_remote_sender_id()
	if not _is_ready_sender(sender_id) or request_id <= int(_last_flare_drop_request_by_peer.get(sender_id, 0)):
		return
	_last_flare_drop_request_by_peer[sender_id] = request_id
	flare_drop_requested.emit(sender_id, position, velocity, burn_left, lit)


func complete_pickup_request(peer_id: int, request_id: int, accepted: bool, prop: Dictionary = {}) -> void:
	if mode != MODE_HOST or peer_id <= 0 or request_id <= 0:
		return
	var key: String = "%d:%d" % [peer_id, request_id]
	var result: Dictionary = {"accepted": accepted, "prop": prop.duplicate(true)}
	if not _pickup_result_cache.has(key):
		_pickup_result_order.append(key)
	_pickup_result_cache[key] = result
	while _pickup_result_order.size() > MAX_PICKUP_RESULT_CACHE:
		_pickup_result_cache.erase(_pickup_result_order.pop_front())
	if peer_id == 1:
		pickup_result_received.emit(request_id, accepted, prop.duplicate(true))
	elif connected_peers.has(peer_id):
		_rpc_pickup_result.rpc_id(peer_id, request_id, accepted, prop)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_pickup(net_id: int, requested_count: int, request_id: int) -> void:
	if mode != MODE_HOST or not handshake_complete or net_id <= 0 or requested_count <= 0 or requested_count > 9999 or request_id <= 0:
		return
	var sender_id: int = multiplayer.get_remote_sender_id()
	if not _is_ready_sender(sender_id):
		return
	var key: String = "%d:%d" % [sender_id, request_id]
	if _pickup_result_cache.has(key):
		var cached: Dictionary = _pickup_result_cache[key]
		_rpc_pickup_result.rpc_id(sender_id, request_id, bool(cached.get("accepted", false)), cached.get("prop", {}) as Dictionary)
		return
	if request_id <= int(_last_pickup_request_by_peer.get(sender_id, 0)):
		complete_pickup_request(sender_id, request_id, false)
		return
	_last_pickup_request_by_peer[sender_id] = request_id
	pickup_requested.emit(sender_id, net_id, requested_count, request_id)


@rpc("authority", "call_remote", "reliable")
func _rpc_prop_spawn(prop: Dictionary) -> void:
	if mode != MODE_CLIENT or prop.is_empty() or prop.size() > 20 or int(prop.get("net_id", 0)) <= 0:
		return
	prop_spawn_received.emit(prop.duplicate(true))


@rpc("authority", "call_remote", "unreliable_ordered", 1)
func _rpc_prop_state(prop: Dictionary) -> void:
	if mode != MODE_CLIENT or prop.is_empty() or prop.size() > 20 or int(prop.get("net_id", 0)) <= 0:
		return
	prop_state_received.emit(prop.duplicate(true))


@rpc("authority", "call_remote", "reliable")
func _rpc_prop_settled(net_id: int, position: Vector3, rotation: Vector3, velocity: Vector3) -> void:
	if mode != MODE_CLIENT or net_id <= 0 or not position.is_finite() or not rotation.is_finite() or not velocity.is_finite():
		return
	prop_settled_received.emit(net_id, position, rotation, velocity)


@rpc("authority", "call_remote", "reliable")
func _rpc_prop_remove(net_id: int) -> void:
	if mode == MODE_CLIENT and net_id > 0:
		prop_remove_received.emit(net_id)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_pickup_commit(request_id: int, accepted_count: int) -> void:
	if mode != MODE_HOST or request_id <= 0 or accepted_count < 0:
		return
	var sender_id: int = multiplayer.get_remote_sender_id()
	if not _is_ready_sender(sender_id):
		return
	pickup_commit_received.emit(sender_id, request_id, accepted_count)



@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_corpse_snapshot(corpse_key: String, request_id: int) -> void:
	if mode != MODE_HOST or not handshake_complete or request_id <= 0 or corpse_key.is_empty() or corpse_key.length() > 160:
		return
	var sender_id: int = multiplayer.get_remote_sender_id()
	if not _is_ready_sender(sender_id):
		return
	corpse_snapshot_requested.emit(sender_id, corpse_key, request_id)

@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_corpse_transaction(corpse_key: String, operation: Dictionary, expected_revision: int, request_id: int) -> void:
	if mode != MODE_HOST or not handshake_complete or request_id <= 0 or corpse_key.is_empty() or corpse_key.length() > 160 or operation.is_empty() or operation.size() > 12:
		return
	var sender_id: int = multiplayer.get_remote_sender_id()
	if not _is_ready_sender(sender_id):
		return
	var cache_key: String = "%d:%d" % [sender_id, request_id]
	if _corpse_transaction_result_cache.has(cache_key):
		var cached: Dictionary = _corpse_transaction_result_cache[cache_key]
		_rpc_corpse_transaction_result.rpc_id(sender_id, str(cached.get("corpse_key", corpse_key)), request_id,
			bool(cached.get("accepted", false)), cached.get("snapshot", []) as Array,
			int(cached.get("revision", -1)), str(cached.get("reason", "")))
		return
	var last_id: int = int(_last_corpse_transaction_request_by_peer.get(sender_id, 0))
	if request_id <= last_id:
		# Never leave a client transaction waiting forever when its sequence is stale.
		_rpc_corpse_transaction_result.rpc_id(sender_id, corpse_key, request_id, false, [], -1, "stale_request")
		return
	_last_corpse_transaction_request_by_peer[sender_id] = request_id
	corpse_transaction_requested.emit(sender_id, corpse_key, operation.duplicate(true), expected_revision, request_id)

@rpc("authority", "call_remote", "reliable")
func _rpc_corpse_item_offer(corpse_key: String, request_id: int, item_id: String, count: int, meta: Dictionary, revision: int) -> void:
	if mode != MODE_CLIENT or corpse_key.is_empty() or corpse_key.length() > 160 or request_id <= 0 or item_id.is_empty() or item_id.length() > 128 or count <= 0 or count > 9999 or meta.size() > 32:
		return
	corpse_item_offer_received.emit(corpse_key, request_id, item_id, count, meta.duplicate(true), revision)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_corpse_item_commit(corpse_key: String, request_id: int, accepted_count: int) -> void:
	if mode != MODE_HOST or not handshake_complete or corpse_key.is_empty() or corpse_key.length() > 160 or request_id <= 0 or accepted_count < 0 or accepted_count > 9999:
		return
	var sender_id: int = multiplayer.get_remote_sender_id()
	if not _is_ready_sender(sender_id):
		return
	corpse_item_commit_received.emit(sender_id, corpse_key, request_id, accepted_count)


@rpc("authority", "call_remote", "reliable")
func _rpc_corpse_snapshot(corpse_key: String, snapshot: Array, revision: int) -> void:
	if mode != MODE_CLIENT or corpse_key.is_empty() or corpse_key.length() > 160 or snapshot.size() > 128:
		return
	corpse_snapshot_received.emit(corpse_key, snapshot.duplicate(true), revision)

@rpc("authority", "call_remote", "reliable")
func _rpc_corpse_transaction_result(corpse_key: String, request_id: int, accepted: bool, snapshot: Array, revision: int, reason: String) -> void:
	if mode != MODE_CLIENT or corpse_key.is_empty() or corpse_key.length() > 160 or request_id <= 0 or snapshot.size() > 128:
		return
	corpse_transaction_result_received.emit(corpse_key, request_id, accepted, snapshot.duplicate(true), revision, reason)

@rpc("authority", "call_remote", "reliable")
func _rpc_pickup_result(request_id: int, accepted: bool, prop: Dictionary) -> void:
	if mode != MODE_CLIENT or request_id <= 0 or prop.size() > 20:
		return
	pickup_result_received.emit(request_id, accepted, prop.duplicate(true))


# T-26: clients report death; only the listen-server confirms it.
func set_authoritative_location_state(location: int, level: int) -> void:
	if mode != MODE_HOST:
		return
	if location < 0 or location > 2:
		return
	if location == 2 and (level < 1 or level > 5):
		return
	if location != 2 and level != 0:
		return
	authoritative_location = location
	authoritative_level = level


func report_player_death(death_position: Vector3, location: int, level: int, inventory_snapshot: Dictionary, death_id: String) -> bool:
	if mode == MODE_HOST:
		return _queue_player_death_report(1, death_position, location, level, inventory_snapshot, death_id)
	if mode == MODE_CLIENT and handshake_complete:
		_rpc_report_player_death.rpc_id(1, death_position, location, level, inventory_snapshot, death_id)
		return true
	return false


@rpc("any_peer", "call_remote", "reliable")
func _rpc_report_player_death(death_position: Vector3, location: int, level: int, inventory_snapshot: Dictionary, death_id: String) -> void:
	if mode != MODE_HOST or not handshake_complete:
		return
	var sender_id: int = multiplayer.get_remote_sender_id()
	if sender_id <= 1 or not connected_peers.has(sender_id) or not handshake_peers.has(sender_id):
		return
	if not _queue_player_death_report(sender_id, death_position, location, level, inventory_snapshot, death_id):
		# Do not cancel a report that is already being processed for this peer.
		if not pending_death_peers.has(sender_id) and not confirmed_death_peers.has(sender_id):
			_rpc_player_death_report_rejected.rpc_id(sender_id, "invalid_death_report")


func _is_valid_death_report(peer_id: int, death_position: Vector3, location: int, level: int) -> bool:
	if peer_id <= 0 or pending_death_peers.has(peer_id) or confirmed_death_peers.has(peer_id):
		return false
	if peer_id > 1 and (not connected_peers.has(peer_id) or not handshake_peers.has(peer_id)):
		return false
	if authoritative_location < 0:
		return false
	if location != authoritative_location or level != authoritative_level:
		return false
	if location < 0 or location > 2 or not death_position.is_finite():
		return false
	if absf(death_position.x) > 100000.0 or absf(death_position.y) > 100000.0 or absf(death_position.z) > 100000.0:
		return false
	if location == 2:
		if level < 1 or level > 5:
			return false
	elif level != 0:
		return false
	return true


func _queue_player_death_report(peer_id: int, death_position: Vector3, location: int, level: int, inventory_snapshot: Dictionary, death_id: String) -> bool:
	if mode != MODE_HOST or not _is_valid_death_report(peer_id, death_position, location, level) \
			or death_id.is_empty() or death_id.length() > 128:
		return false
	pending_death_peers[peer_id] = true
	player_death_report_received.emit(peer_id, death_position, location, level, inventory_snapshot.duplicate(true), death_id)
	return true


# Called by Main only after the host has built and stored the death consequences.
func resolve_player_death(peer_id: int, death_position: Vector3, location: int, level: int, first_mine_death: bool, death_id: String) -> bool:
	if mode != MODE_HOST or not pending_death_peers.has(peer_id):
		return false
	pending_death_peers.erase(peer_id)
	confirmed_death_peers[peer_id] = true
	player_death_confirmed.emit(peer_id, death_position, location, level)
	if handshake_complete:
		_send_to_ready_peers(_rpc_player_death_confirmed, [peer_id, death_position, location, level])
	if peer_id == 1:
		player_death_owner_committed.emit(peer_id, first_mine_death, death_id)
	elif connected_peers.has(peer_id):
		_rpc_player_death_owner_committed.rpc_id(peer_id, peer_id, first_mine_death, death_id)
	return true


func reject_player_death_report(peer_id: int, reason: String) -> void:
	if mode != MODE_HOST or not pending_death_peers.has(peer_id):
		return
	pending_death_peers.erase(peer_id)
	if peer_id == 1:
		player_death_report_rejected.emit(peer_id, reason)
	elif connected_peers.has(peer_id):
		_rpc_player_death_report_rejected.rpc_id(peer_id, reason)


func clear_confirmed_player_deaths() -> void:
	pending_death_peers.clear()
	confirmed_death_peers.clear()


@rpc("authority", "call_remote", "reliable")
func _rpc_player_death_confirmed(peer_id: int, death_position: Vector3, location: int, level: int) -> void:
	if mode == MODE_CLIENT:
		player_death_confirmed.emit(peer_id, death_position, location, level)


@rpc("authority", "call_remote", "reliable")
func _rpc_player_death_owner_committed(peer_id: int, first_mine_death: bool, death_id: String) -> void:
	if mode == MODE_CLIENT and peer_id == multiplayer.get_unique_id():
		player_death_owner_committed.emit(peer_id, first_mine_death, death_id)


func broadcast_entity_state(world_id: String, view: Dictionary) -> void:
	if mode == MODE_HOST and handshake_complete:
		_send_to_ready_peers(_rpc_entity_state, [world_id, view])


func request_entity_state() -> void:
	if mode == MODE_CLIENT and handshake_complete:
		_rpc_request_entity_state.rpc_id(1)


func request_entity_final_action(action: String, expected: int) -> void:
	if mode == MODE_CLIENT and handshake_complete and action in ["begin", "retreat"]:
		_rpc_request_entity_final_action.rpc_id(1, action, expected)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_entity_final_action(action: String, expected: int) -> void:
	var sender := multiplayer.get_remote_sender_id()
	if mode == MODE_HOST and handshake_peers.has(sender) and action in ["begin", "retreat"]:
		entity_final_action_requested.emit(sender, action, expected)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_entity_state() -> void:
	var sender := multiplayer.get_remote_sender_id()
	if mode == MODE_HOST and connected_peers.has(sender):
		entity_state_requested.emit(sender)


func send_entity_state(peer_id: int, world_id: String, view: Dictionary) -> void:
	if mode == MODE_HOST and connected_peers.has(peer_id):
		_rpc_entity_state.rpc_id(peer_id, world_id, view)


func request_entity_node_action(node_key: String, action: String) -> void:
	if mode == MODE_CLIENT and handshake_complete:
		_rpc_request_entity_node_action.rpc_id(1, node_key, action)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_entity_node_action(node_key: String, action: String) -> void:
	var sender := multiplayer.get_remote_sender_id()
	if _is_ready_sender(sender) and node_key.length() <= 64 \
			and action in ["destroy", "extract", "burn", "trial"]:
		entity_node_action_requested.emit(sender, node_key, action)


func send_entity_node_vote(peer_id: int, vote_id: int, node_key: String, action: String) -> void:
	if _is_ready_sender(peer_id):
		_rpc_entity_node_vote.rpc_id(peer_id, vote_id, node_key, action)


@rpc("authority", "call_remote", "reliable")
func _rpc_entity_node_vote(vote_id: int, node_key: String, action: String) -> void:
	if mode == MODE_CLIENT and handshake_complete:
		entity_node_vote_requested.emit(vote_id, node_key, action)


func answer_entity_node_vote(vote_id: int, accepted: bool) -> void:
	if mode == MODE_CLIENT and handshake_complete:
		_rpc_answer_entity_node_vote.rpc_id(1, vote_id, accepted)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_answer_entity_node_vote(vote_id: int, accepted: bool) -> void:
	var sender := multiplayer.get_remote_sender_id()
	if _is_ready_sender(sender):
		entity_node_vote_answered.emit(sender, vote_id, accepted)


func close_entity_node_vote(vote_id: int, accepted: bool) -> void:
	if mode == MODE_HOST:
		_send_to_ready_peers(_rpc_entity_node_vote_closed, [vote_id, accepted])


@rpc("authority", "call_remote", "reliable")
func _rpc_entity_node_vote_closed(vote_id: int, accepted: bool) -> void:
	if mode == MODE_CLIENT:
		entity_node_vote_closed.emit(vote_id, accepted)


func confirm_entity_cargo_burn(peer_id: int, node_key: String) -> void:
	if mode == MODE_HOST and connected_peers.has(peer_id):
		_rpc_entity_cargo_burned.rpc_id(peer_id, node_key)


@rpc("authority", "call_remote", "reliable")
func _rpc_entity_cargo_burned(node_key: String) -> void:
	if mode == MODE_CLIENT:
		entity_cargo_burned.emit(node_key)


func broadcast_entity_episode(sound_id: String, position: Vector3) -> void:
	if mode == MODE_HOST and handshake_complete and not raid.in_barrier():
		_send_to_ready_peers(_rpc_entity_episode, [raid.motion_epoch, sound_id, position])


@rpc("authority", "call_remote", "reliable")
func _rpc_entity_episode(epoch: int, sound_id: String, position: Vector3) -> void:
	if mode == MODE_CLIENT and handshake_complete and epoch == raid.motion_epoch and not raid.in_barrier() \
			and position.is_finite() and (GameDB.entity_db.get("sounds", {}).has(sound_id)
				or sound_id == "crawler_leap_click"):
		entity_episode_received.emit(sound_id, position)


func broadcast_entity_fill(position: Vector3, seed_value: int, versions: Dictionary) -> void:
	if mode == MODE_HOST and handshake_complete and not raid.in_barrier():
		_send_to_ready_peers(_rpc_entity_fill, [raid.motion_epoch, position, seed_value, versions])


@rpc("authority", "call_remote", "reliable", 2)
func _rpc_entity_fill(epoch: int, position: Vector3, seed_value: int, versions: Dictionary) -> void:
	if mode == MODE_CLIENT and handshake_complete and epoch == raid.motion_epoch \
			and not raid.in_barrier() and position.is_finite() and seed_value >= 0 \
			and versions.size() > 0 and versions.size() <= 4:
		entity_fill_received.emit(position, seed_value, versions)


@rpc("authority", "call_remote", "reliable")
func _rpc_entity_state(world_id: String, view: Dictionary) -> void:
	if mode == MODE_CLIENT and handshake_complete:
		entity_state_received.emit(world_id, view)


@rpc("authority", "call_remote", "reliable")
func _rpc_player_death_report_rejected(reason: String) -> void:
	if mode == MODE_CLIENT:
		player_death_report_rejected.emit(multiplayer.get_unique_id(), reason)


# T-43: clients request authoritative chunk state; host validates the ready peer.
func request_network_chunk_snapshot(coord: Vector2i) -> void:
	if mode != MODE_CLIENT or not handshake_complete:
		return
	if MineTrace.enabled:
		MineTrace.mark(&"snapshot_request", MineTrace.chunk_fields(coord, -1))
	_rpc_request_chunk_snapshot.rpc_id(1, coord)


func request_conditional_chunk(coord: Vector2i, level: int, seed_value: int, chunk_version: int, checksum: String) -> int:
	if mode != MODE_CLIENT or not handshake_complete:
		return 0
	_next_conditional_chunk_id += 1
	if MineTrace.enabled:
		MineTrace.mark(&"conditional_chunk_request", MineTrace.chunk_fields(coord, chunk_version).merged({
			"request_id": _next_conditional_chunk_id,
		}))
	_rpc_request_conditional_chunk.rpc_id(1, coord, _next_conditional_chunk_id, level, seed_value, chunk_version, checksum)
	return _next_conditional_chunk_id


# Keep replies ordered with brush commits on reliable channel 2.
@rpc("any_peer", "call_remote", "reliable", 2)
func _rpc_request_conditional_chunk(coord: Vector2i, request_id: int, level: int, seed_value: int, chunk_version: int, checksum: String) -> void:
	if mode != MODE_HOST or request_id <= 0 or chunk_version < 0 or checksum.length() != 64:
		return
	var peer_id: int = multiplayer.get_remote_sender_id()
	if not _is_ready_sender(peer_id) or abs(coord.x) > 1000000 or abs(coord.y) > 1000000:
		return
	conditional_chunk_requested.emit(peer_id, coord, request_id, level, seed_value, chunk_version, checksum)


func send_conditional_chunk_reply(peer_id: int, coord: Vector2i, request_id: int, snapshot: Dictionary) -> void:
	if mode != MODE_HOST or not _is_ready_sender(peer_id):
		return
	if MineTrace.enabled:
		MineTrace.mark(&"conditional_chunk_reply", MineTrace.chunk_fields(coord).merged({
			"request_id": request_id, "matched": snapshot.is_empty(),
		}))
		if not snapshot.is_empty():
			MineTrace.mark(&"snapshot_send", MineTrace.snapshot_fields(snapshot).merged({"peer": peer_id}))
	_rpc_conditional_chunk_reply.rpc_id(peer_id, coord, request_id, _next_brush_op_id, snapshot)


@rpc("authority", "call_remote", "reliable", 2)
func _rpc_conditional_chunk_reply(coord: Vector2i, request_id: int, brush_watermark: int, snapshot: Dictionary) -> void:
	if mode != MODE_CLIENT or not handshake_complete or request_id <= 0 or brush_watermark < 0 or snapshot.size() > 16:
		return
	if MineTrace.enabled and not snapshot.is_empty():
		MineTrace.mark(&"snapshot_receive", MineTrace.snapshot_fields(snapshot))
	conditional_chunk_received.emit(coord, request_id, brush_watermark, snapshot)


func send_network_chunk_snapshot(peer_id: int, snapshot: Dictionary) -> void:
	if mode != MODE_HOST or not _is_ready_sender(peer_id) or snapshot.is_empty():
		return
	if MineTrace.enabled:
		MineTrace.mark(&"snapshot_send", MineTrace.snapshot_fields(snapshot).merged({"peer": peer_id}))
	_rpc_chunk_snapshot.rpc_id(peer_id, snapshot)



# T-43: lightweight checksum audit transport.
func request_network_chunk_checksum(coord: Vector2i) -> void:
	if mode != MODE_CLIENT or not handshake_complete:
		return
	_rpc_request_chunk_checksum.rpc_id(1, coord)


func send_network_chunk_checksum(peer_id: int, coord: Vector2i, chunk_version: int, checksum: String) -> void:
	if mode != MODE_HOST or not _is_ready_sender(peer_id) or checksum.is_empty():
		return
	if MineTrace.enabled:
		MineTrace.mark(&"checksum_send", MineTrace.chunk_fields(coord, chunk_version).merged({"peer": peer_id, "checksum_bytes": checksum.length()}))
	_rpc_chunk_checksum.rpc_id(peer_id, coord, chunk_version, checksum)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_chunk_checksum(coord: Vector2i) -> void:
	if mode != MODE_HOST:
		return
	var sender_id: int = multiplayer.get_remote_sender_id()
	if not _is_ready_sender(sender_id):
		return
	chunk_checksum_requested.emit(sender_id, coord)


@rpc("authority", "call_remote", "reliable")
func _rpc_chunk_checksum(coord: Vector2i, chunk_version: int, checksum: String) -> void:
	if mode != MODE_CLIENT or not handshake_complete or checksum.length() != 64:
		return
	for byte_value: int in checksum.to_utf8_buffer():
		if not ((byte_value >= 48 and byte_value <= 57) or (byte_value >= 97 and byte_value <= 102)):
			return
	if abs(coord.x) > 1000000 or abs(coord.y) > 1000000 or chunk_version < 0:
		return
	if MineTrace.enabled:
		MineTrace.mark(&"checksum_receive", MineTrace.chunk_fields(coord, chunk_version).merged({"checksum_bytes": checksum.length()}))
	chunk_checksum_received.emit(coord, chunk_version, checksum)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_chunk_snapshot(coord: Vector2i) -> void:
	if mode != MODE_HOST:
		return
	var sender_id: int = multiplayer.get_remote_sender_id()
	if not _is_ready_sender(sender_id):
		return
	if MineTrace.enabled:
		MineTrace.mark(&"snapshot_request_receive", MineTrace.chunk_fields(coord).merged({"peer": sender_id}))
	chunk_snapshot_requested.emit(sender_id, coord)


@rpc("authority", "call_remote", "reliable")
func _rpc_chunk_snapshot(snapshot: Dictionary) -> void:
	if mode != MODE_CLIENT or not handshake_complete or snapshot.size() > 16:
		return
	if MineTrace.enabled:
		MineTrace.mark(&"snapshot_receive", MineTrace.snapshot_fields(snapshot))
	chunk_snapshot_received.emit(snapshot)

signal flashlight_pose_received(peer_id: int, optics: Array)
signal flashlight_flash_requested(peer_id: int)
signal flashlight_flash_played(peer_id: int)
var flashlight_validate: Callable


func request_flashlight_flash() -> void:
	if mode == MODE_CLIENT and handshake_complete:
		_rpc_request_flashlight_flash.rpc_id(1, raid.motion_epoch)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_flashlight_flash(epoch: int) -> void:
	var sender := multiplayer.get_remote_sender_id()
	if mode == MODE_HOST and epoch == raid.motion_epoch and not raid.in_barrier() and _is_ready_sender(sender) and not confirmed_death_peers.has(sender):
		flashlight_flash_requested.emit(sender)


func broadcast_flashlight_flash(peer: int) -> void:
	_send_to_ready_peers(_rpc_flashlight_flash, [raid.motion_epoch, peer])


@rpc("authority", "call_remote", "reliable")
func _rpc_flashlight_flash(epoch: int, peer: int) -> void:
	if mode == MODE_CLIENT and epoch == raid.motion_epoch and not raid.in_barrier():
		flashlight_flash_played.emit(peer)
