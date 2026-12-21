extends Node
## Хост следит за дистанцией, владелец костюма подтверждает закрытие одной пробоины.

enum Phase { START, CANCEL, FINISH }
const RESPONSE_TIMEOUT_MS: int = 8000
var _jobs: Dictionary = {}
var _sequence: int = 0
var _pending: int = 0
var _epoch: int = 0
var _deadline: int = 0
var _reserved: ItemData
var _source: Dictionary = {}
var _hotbar: int = -1
var _hint: Label3D


func reset() -> void:
	_show_hint(null)
	_jobs.clear()
	if _pending != 0:
		_resolve(_pending, false)


func reach() -> float:
	return float(GameDB.get_rpg_section("survival").get("patch_help_range_m", 2.0))


func duration() -> float:
	return maxf(0.15, float(GameDB.get_rpg_section("survival").get("patch_duration_sec", 4.0)))


func _actor(id: int) -> Node3D:
	if Net.confirmed_death_peers.has(id):
		return null
	if id == Net.get_local_peer_id():
		var player := Net.local_player as PlayerController
		if is_instance_valid(player) and not player.is_dead and player.survival != null and not player.survival.is_dead:
			return player
	elif Net.is_client() or Net._is_ready_sender(id):
		for avatar in get_tree().get_nodes_in_group("network_teammates"):
			if avatar.peer_id == id and avatar.has_network_pose and not avatar.is_network_dead and not avatar.is_queued_for_deletion():
				return avatar
	return null


func _position(actor: Node3D) -> Vector3:
	return actor.global_position if actor == Net.local_player else actor.get("target_position")


func valid_pair(helper: int, target: int, epoch: int) -> bool:
	if not Net.handshake_complete or Net.raid.in_barrier() or epoch != Net.raid.motion_epoch or helper == target:
		return false
	var a := _actor(helper)
	var b := _actor(target)
	if a == null or b == null or _position(a).distance_squared_to(_position(b)) > reach() ** 2:
		return false
	return (b as PlayerController).survival.breaches > 0 if b == Net.local_player else bool(b.get("has_open_breach"))


func _nearest_target(player: PlayerController) -> Node3D:
	var nearest: Node3D = null
	var best: float = INF
	for avatar in get_tree().get_nodes_in_group("network_teammates"):
		var d: float = player.global_position.distance_squared_to(avatar.target_position)
		if d < best and valid_pair(Net.get_local_peer_id(), avatar.peer_id, Net.raid.motion_epoch):
			best = d
			nearest = avatar
	return nearest


func _show_hint(target: Node3D) -> void:
	var next: Label3D = target.get_node("Visuals/PatchHelpHint") if target != null else null
	if is_instance_valid(_hint) and _hint != next:
		_hint.hide()
	_hint = next
	if _hint != null:
		_hint.text = GameDB.t("PATCH_HELP_HINT")
		_hint.show()


func _can_help(player: PlayerController) -> bool:
	if _pending != 0 or Net.is_offline() or not Net.handshake_complete or not is_instance_valid(player):
		return false
	if player.is_dead or player.is_inventory_open or player.build_mode_active or player._action_timer > 0.0:
		return false
	var selected := player._selected_item()
	return selected != null and selected.id == "patch_kit"


func start(player: PlayerController) -> void:
	if not _can_help(player):
		return
	_show_hint(null)
	_epoch = Net.raid.motion_epoch
	var nearest := _nearest_target(player)
	if nearest == null:
		player.status_message.emit(GameDB.t("PATCH_HELP_NONE") % String.num(reach(), 1), 1.5)
		return
	_sequence += 1
	_pending = _sequence
	_hotbar = player.inventory.selected_index
	_source = player.inventory.get_selected_target().duplicate()
	_deadline = Time.get_ticks_msec() + ceili(duration() * 1000.0) + RESPONSE_TIMEOUT_MS
	player._start_timed_action("patch_help", duration(), GameDB.t("PATCH_HELP_ACTION"),
			PlayerModelRig.ActionAnim.PATCH_TEAMMATE, _source.container, _source.index, "patch_kit", true)
	player._action_data.target = nearest
	_send(Phase.START, nearest.get("peer_id"))


func still_valid(player: PlayerController) -> bool:
	var target: Variant = player._action_data.get("target")
	return _pending != 0 and is_instance_valid(target) and player.inventory.selected_index == _hotbar and player.inventory.get_selected_target() == _source \
			and player._timed_action_item() != null and valid_pair(Net.get_local_peer_id(), target.get("peer_id"), _epoch)


func cancel() -> void:
	if _pending != 0 and _reserved == null:
		_send(Phase.CANCEL)
		_pending = 0


func finish(player: PlayerController) -> void:
	# Резерв только после полной анимации. При отказе вернуть в исходный слот.
	_reserved = player._timed_action_item()
	if _reserved == null or not player.inventory.consume_from_slot(_source.container, _source.index, 1):
		_reserved = null
		cancel()
		return
	_send(Phase.FINISH)


func _send(phase: int, target: int = 0) -> void:
	if Net.mode == Net.MODE_HOST:
		_handle(1, _pending, phase, target, _epoch)
	elif Net.is_client() and Net.handshake_complete:
		_request.rpc_id(1, _pending, phase, target, _epoch)


@rpc("any_peer", "call_remote", "reliable")
func _request(seq: int, phase: int, target: int, epoch: int) -> void:
	var sender := multiplayer.get_remote_sender_id()
	if Net.mode == Net.MODE_HOST and Net._is_ready_sender(sender):
		_handle(sender, seq, phase, target, epoch)


func _handle(helper: int, seq: int, phase: int, target: int, epoch: int) -> void:
	if seq <= 0:
		return
	var job: Dictionary = _jobs.get(helper, {})
	if phase == Phase.START:
		if not job.is_empty() or not valid_pair(helper, target, epoch):
			_reply(helper, seq, false)
			return
		var due: int = Time.get_ticks_msec() + ceili(duration() * 1000.0)
		_jobs[helper] = {"seq": seq, "target": target, "epoch": epoch, "due": due, "ready": false, "sent": false}
	elif not job.is_empty() and job.seq == seq and not job.sent:
		if phase == Phase.CANCEL:
			_jobs.erase(helper)
		elif phase == Phase.FINISH:
			job.ready = true


func _process(_delta: float) -> void:
	var player := Net.local_player as PlayerController
	if _can_help(player):
		_show_hint(_nearest_target(player))
	elif is_instance_valid(_hint):
		_show_hint(null)
	if _pending == 0 and _jobs.is_empty():
		return
	var now := Time.get_ticks_msec()
	if _pending != 0 and now > _deadline:
		_resolve(_pending, false)
	for helper: int in _jobs.keys():
		var job: Dictionary = _jobs[helper]
		if now > job.due + RESPONSE_TIMEOUT_MS or (not job.sent and not valid_pair(helper, job.target, job.epoch)):
			_jobs.erase(helper)
			_reply(helper, job.seq, false)
		elif not job.sent and job.ready and now >= job.due:
			job.sent = true
			if job.target == 1:
				_apply(helper, job.seq, job.epoch)
			else:
				_apply.rpc_id(job.target, helper, job.seq, job.epoch)


@rpc("authority", "call_remote", "reliable")
func _apply(helper: int, seq: int, epoch: int) -> void:
	var target := Net.get_local_peer_id()
	var player := Net.local_player as PlayerController
	var ok := valid_pair(helper, target, epoch) and player.survival.patch_breach()
	if ok:
		player.status_message.emit(GameDB.t("PATCH_HELP_RECEIVED"), 2.0)
		if SoundManager.instance != null:
			SoundManager.instance.play_2d("patch_apply", -5.0, 0.05, 120)
	if Net.is_client():
		_receipt.rpc_id(1, helper, seq, ok)
	else:
		_confirm(target, helper, seq, ok)


@rpc("any_peer", "call_remote", "reliable")
func _receipt(helper: int, seq: int, ok: bool) -> void:
	var sender := multiplayer.get_remote_sender_id()
	if Net.mode == Net.MODE_HOST and Net._is_ready_sender(sender):
		_confirm(sender, helper, seq, ok)


func _confirm(target: int, helper: int, seq: int, ok: bool) -> void:
	var job: Dictionary = _jobs.get(helper, {})
	if not job.is_empty() and job.sent and job.seq == seq and job.target == target:
		_jobs.erase(helper)
		_reply(helper, seq, ok)


func _reply(helper: int, seq: int, ok: bool) -> void:
	if helper == 1:
		_resolve(seq, ok)
	elif Net._is_ready_sender(helper):
		_resolve.rpc_id(helper, seq, ok)


@rpc("authority", "call_remote", "reliable")
func _resolve(seq: int, ok: bool) -> void:
	if seq != _pending or seq == 0:
		return
	_pending = 0
	var player := Net.local_player as PlayerController
	if is_instance_valid(player):
		if player.is_patching_teammate():
			player._cancel_timed_action()
		if not ok and _reserved != null:
			var inv := player.inventory
			var slot := inv.get_slot(_source.container, _source.index)
			if slot.get("item") == null:
				inv.set_slot_direct(_source.container, _source.index, {"item": _reserved, "count": 1, "meta": {}})
				inv.set_hotbar_link_ref(_hotbar, _source.container, _source.index)
				inv.inventory_changed.emit()
			else:
				inv.add_item(_reserved, 1)
		player.status_message.emit(GameDB.t("PATCH_HELP_DONE" if ok else "PATCH_HELP_CANCEL"), 1.8)
	_reserved = null
