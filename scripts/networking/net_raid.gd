extends Node
## T-24: host-owned ready-check and location loading barrier.

enum Step { IDLE, PROPOSED, LOADING, COMMITTING, ABORTING }

signal proposal_received(token: int, location: int, level: int, ready_state: Dictionary)
signal ready_state_changed(token: int, ready_state: Dictionary)
signal begin_loading_received(token: int, location: int, level: int, seed: int, snapshot_version: int, location_snapshot: Dictionary)
signal commit_received(token: int, spawn_points: Dictionary, server_time: float)
signal transition_aborted(token: int, reason: String, restore_location: int, restore_level: int)
signal transition_failed(token: int, reason: String)

const STEP_IDLE: int = Step.IDLE
const PROPOSED_TIMEOUT_SEC: float = 60.0
const LOADING_TIMEOUT_SEC: float = 90.0

var step: int = Step.IDLE
var token: int = 0
# Only a committed transition changes the movement epoch, including return-to-base revival.
var motion_epoch: int = 0
var proposal: Dictionary = {}
var transition_snapshot: Dictionary = {}
var ready_by_peer: Dictionary = {}
var load_by_peer: Dictionary = {}
var spawn_by_peer: Dictionary = {}
var expected_peers: Array[int] = []
var phase_elapsed: float = 0.0
var restore_location: int = 0
var restore_level: int = 0


func _process(delta: float) -> void:
	if step == Step.IDLE:
		return
	phase_elapsed += delta
	if Net.mode != Net.MODE_HOST:
		return
	var timeout_sec: float = PROPOSED_TIMEOUT_SEC if step == Step.PROPOSED else LOADING_TIMEOUT_SEC
	if phase_elapsed >= timeout_sec:
		_abort("phase_timeout")


func can_join_now() -> bool:
	return step == Step.IDLE


func in_barrier() -> bool:
	return step == Step.LOADING or step == Step.COMMITTING


func propose_transition(location: int, level: int, old_location: int, old_level: int, seed: int = 0, location_snapshot: Dictionary = {}, initiator_id: int = 1) -> bool:
	if Net.mode != Net.MODE_HOST or not Net.handshake_complete or step != Step.IDLE:
		return false
	if location < 0 or location > 2 or (location == 2 and (level < 1 or level > 5)):
		return false
	if initiator_id != 1 and not Net.handshake_peers.has(initiator_id):
		return false

	token += 1
	step = Step.PROPOSED
	phase_elapsed = 0.0
	restore_location = old_location
	restore_level = old_level
	proposal = {"location": location, "level": level, "seed": seed}
	transition_snapshot = location_snapshot.duplicate(true)
	expected_peers = [1]
	ready_by_peer.clear()
	load_by_peer.clear()
	spawn_by_peer.clear()

	for raw_id in Net.handshake_peers.keys():
		var peer_id: int = int(raw_id)
		if peer_id > 1:
			expected_peers.append(peer_id)

	for peer_id in expected_peers:
		ready_by_peer[peer_id] = peer_id == initiator_id

	_broadcast_ready_state()
	if initiator_id != 1:
		proposal_received.emit(token, location, level, ready_by_peer.duplicate(true))
	_check_ready()
	return true


func set_local_ready(proposal_token: int, is_ready: bool) -> void:
	if proposal_token != token or step != Step.PROPOSED:
		return
	if Net.mode == Net.MODE_HOST:
		_set_peer_ready(1, is_ready)
	else:
		_rpc_set_ready.rpc_id(1, proposal_token, is_ready)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_set_ready(proposal_token: int, is_ready: bool) -> void:
	if Net.mode != Net.MODE_HOST or step != Step.PROPOSED or proposal_token != token:
		return
	var sender_id: int = multiplayer.get_remote_sender_id()
	if not expected_peers.has(sender_id):
		return
	_set_peer_ready(sender_id, is_ready)


func _set_peer_ready(peer_id: int, is_ready: bool) -> void:
	if not ready_by_peer.has(peer_id):
		return
	ready_by_peer[peer_id] = is_ready
	_broadcast_ready_state()
	if not is_ready:
		_abort("peer_%d_not_ready" % peer_id)
		return
	_check_ready()


func _broadcast_ready_state() -> void:
	ready_state_changed.emit(token, ready_by_peer.duplicate(true))
	if Net.mode == Net.MODE_HOST:
		Net._send_to_ready_peers(_rpc_ready_state, [token, proposal, ready_by_peer])


@rpc("authority", "call_remote", "reliable")
func _rpc_ready_state(proposal_token: int, target: Dictionary, state: Dictionary) -> void:
	if Net.mode != Net.MODE_CLIENT or proposal_token < token:
		return
	var is_new_proposal: bool = proposal_token > token
	token = proposal_token
	step = Step.PROPOSED
	phase_elapsed = 0.0
	proposal = target.duplicate(true)
	ready_by_peer = state.duplicate(true)
	ready_state_changed.emit(token, ready_by_peer)
	if is_new_proposal:
		proposal_received.emit(token, int(proposal.get("location", 0)), int(proposal.get("level", 0)), ready_by_peer)


func _check_ready() -> void:
	if Net.mode != Net.MODE_HOST or step != Step.PROPOSED:
		return
	for peer_id in expected_peers:
		if not bool(ready_by_peer.get(peer_id, false)):
			return

	step = Step.LOADING
	phase_elapsed = 0.0
	load_by_peer.clear()
	for peer_id in expected_peers:
		load_by_peer[peer_id] = peer_id == 1

	var location: int = int(proposal.get("location", 0))
	var level: int = int(proposal.get("level", 0))
	var seed: int = int(proposal.get("seed", 0))
	Net._send_to_ready_peers(_rpc_begin_loading, [token, location, level, seed, 1, transition_snapshot])
	begin_loading_received.emit(token, location, level, seed, 1, transition_snapshot)


@rpc("authority", "call_remote", "reliable")
func _rpc_begin_loading(load_token: int, location: int, level: int, seed: int, snapshot_version: int, location_snapshot: Dictionary) -> void:
	if Net.mode != Net.MODE_CLIENT or load_token != token or step != Step.PROPOSED:
		return
	step = Step.LOADING
	phase_elapsed = 0.0
	begin_loading_received.emit(load_token, location, level, seed, snapshot_version, location_snapshot)


func report_load_progress(load_token: int) -> void:
	if load_token != token or step != Step.LOADING:
		return
	if Net.mode == Net.MODE_HOST:
		phase_elapsed = 0.0
	elif Net.mode == Net.MODE_CLIENT:
		_rpc_load_progress.rpc_id(1, load_token)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_load_progress(load_token: int) -> void:
	if Net.mode != Net.MODE_HOST or step != Step.LOADING or load_token != token:
		return
	var sender_id: int = multiplayer.get_remote_sender_id()
	if not expected_peers.has(sender_id) or not Net._is_ready_sender(sender_id):
		return
	phase_elapsed = 0.0


func report_load_done(load_token: int, spawn_data: Dictionary = {}) -> void:
	if load_token != token or step != Step.LOADING:
		return
	if Net.mode == Net.MODE_HOST:
		_set_load_done(1, true, "", spawn_data)
	else:
		_rpc_load_result.rpc_id(1, load_token, true, "", spawn_data)


func report_load_failed(load_token: int, reason: String) -> void:
	if load_token != token or step != Step.LOADING:
		return
	if Net.mode == Net.MODE_HOST:
		_abort(reason)
	else:
		_rpc_load_result.rpc_id(1, load_token, false, reason, {})


@rpc("any_peer", "call_remote", "reliable")
func _rpc_load_result(load_token: int, succeeded: bool, reason: String, spawn_data: Dictionary) -> void:
	if Net.mode != Net.MODE_HOST or step != Step.LOADING or load_token != token:
		return
	var sender_id: int = multiplayer.get_remote_sender_id()
	if not expected_peers.has(sender_id):
		return
	_set_load_done(sender_id, succeeded, reason, spawn_data)


func _set_load_done(peer_id: int, succeeded: bool, reason: String, spawn_data: Dictionary) -> void:
	if not succeeded:
		_abort("peer_%d_load_failed:%s" % [peer_id, reason])
		return
	load_by_peer[peer_id] = true
	spawn_by_peer[peer_id] = spawn_data.duplicate(true)
	_try_commit()


func _try_commit() -> void:
	if Net.mode != Net.MODE_HOST or step != Step.LOADING:
		return
	for peer_id in expected_peers:
		if not bool(load_by_peer.get(peer_id, false)):
			return

	step = Step.COMMITTING
	phase_elapsed = 0.0
	var spawn_points: Dictionary = spawn_by_peer.duplicate(true)
	var server_time: float = Time.get_ticks_msec() / 1000.0
	Net._send_to_ready_peers(_rpc_commit_transition, [token, spawn_points, server_time])
	motion_epoch = token
	Net.reset_guest_motion(spawn_points)
	commit_received.emit(token, spawn_points, server_time)
	_clear_transition()


@rpc("authority", "call_remote", "reliable")
func _rpc_commit_transition(commit_token: int, spawn_points: Dictionary, server_time: float) -> void:
	if Net.mode != Net.MODE_CLIENT or commit_token != token or step != Step.LOADING:
		return
	motion_epoch = commit_token
	commit_received.emit(commit_token, spawn_points, server_time)
	_clear_transition()


func cancel_proposal(proposal_token: int) -> void:
	if Net.mode == Net.MODE_HOST and proposal_token == token and step == Step.PROPOSED:
		_abort("proposal_cancelled")


func _abort(reason: String) -> void:
	if step == Step.IDLE:
		return
	step = Step.ABORTING
	var old_token: int = token
	var old_location: int = restore_location
	var old_level: int = restore_level
	Net._send_to_ready_peers(_rpc_abort_transition, [old_token, reason, old_location, old_level])
	transition_aborted.emit(old_token, reason, old_location, old_level)
	transition_failed.emit(old_token, reason)
	_clear_transition()


@rpc("authority", "call_remote", "reliable")
func _rpc_abort_transition(abort_token: int, reason: String, old_location: int, old_level: int) -> void:
	if Net.mode != Net.MODE_CLIENT or abort_token != token:
		return
	step = Step.ABORTING
	transition_aborted.emit(abort_token, reason, old_location, old_level)
	_clear_transition()


func peer_disconnected(peer_id: int) -> void:
	if Net.mode != Net.MODE_HOST or step == Step.IDLE:
		return
	expected_peers.erase(peer_id)
	ready_by_peer.erase(peer_id)
	load_by_peer.erase(peer_id)
	if step == Step.PROPOSED:
		_broadcast_ready_state()
		_check_ready()
	elif step == Step.LOADING:
		_try_commit()


func _clear_transition() -> void:
	step = Step.IDLE
	proposal.clear()
	transition_snapshot.clear()
	ready_by_peer.clear()
	load_by_peer.clear()
	spawn_by_peer.clear()
	expected_peers.clear()
	phase_elapsed = 0.0
