class_name PerceptionComponent extends EnemyComponent
# Выбор цели (ближайший живой игрок), дистанция, прямая видимость (LOS по таймеру).

@export var aggro_range: float = 12.0
@export var lose_range: float = 35.0
@export var close_sense_range: float = 5.0   # ближе этого замечает и без LOS
@export var los_interval: float = 0.1
@export var target_eye_height: float = 0.5
@export var retarget_interval: float = 0.5

# Refreshed at retarget_interval, independently of any preferred combat target.
var nearby_player: bool = false
var target: Node3D
var distance: float = INF
var to_target: Vector3 = Vector3.ZERO   # горизонтальный вектор к цели
var has_los: bool = false

var _los_cd: float = 0.0
var _retarget_cd: float = 0.0
var _preferred_peer_id: int = 0
var _preferred_peer_time_left: float = 0.0


# false — цели нет (никого нет или игрок мёртв).
func update(delta: float) -> bool:
	_retarget_cd -= delta
	if _preferred_peer_time_left > 0.0:
		_preferred_peer_time_left = maxf(_preferred_peer_time_left - delta, 0.0)
		if _preferred_peer_time_left <= 0.0:
			_preferred_peer_id = 0
	if not _is_valid(target) or _retarget_cd <= 0.0:
		_retarget_cd = retarget_interval
		target = _find_target()
	if target == null:
		distance = INF
		has_los = false
		to_target = Vector3.ZERO
		return false

	var tp: Vector3 = target.global_position
	to_target = tp - host.global_position
	to_target.y = 0.0
	distance = to_target.length()

	if distance > lose_range:
		has_los = false   # далеко — луч не тратим
		return true
	_los_cd -= delta
	if _los_cd <= 0.0:
		_los_cd = los_interval
		has_los = host.has_los_to(tp + Vector3(0.0, target_eye_height, 0.0))
	return true


func should_aggro() -> bool:
	if target == null:
		return false
	# Скрытность и выключенный фонарь урезают и зрение, и чутьё сквозь стены.
	var aggro_m: float = target.get_stealth_aggro_mult() if target.has_method("get_stealth_aggro_mult") else 1.0
	var close_m: float = target.get_stealth_close_sense_mult() if target.has_method("get_stealth_close_sense_mult") else 1.0
	var eff_aggro: float = aggro_range * aggro_m
	var eff_close: float = close_sense_range * close_m
	return distance <= eff_aggro and (has_los or distance <= eff_close)


func is_lost() -> bool:
	return distance > lose_range


func prefer_target_peer(peer_id: int, duration: float = 6.0) -> void:
	if peer_id <= 0:
		return
	_preferred_peer_id = peer_id
	_preferred_peer_time_left = maxf(_preferred_peer_time_left, duration)
	_retarget_cd = 0.0


func _is_valid(p: Variant) -> bool:
	if not is_instance_valid(p) or not (p is Node3D):
		return false
	var pc := p as PlayerController
	if pc != null:
		return not (pc.survival != null and pc.survival.is_dead)
	var node: Node3D = p as Node3D
	return node.has_method("is_network_target_valid") and bool(node.call("is_network_target_valid"))


func _peer_id_for_target(p: Node3D) -> int:
	if p is PlayerController:
		return 1
	if "peer_id" in p:
		return int(p.get("peer_id"))
	return 0


func _find_target() -> Node3D:
	var best: Node3D = null
	var best_d: float = INF
	var preferred: Node3D = null
	for n in host.get_tree().get_nodes_in_group("player"):
		if not _is_valid(n):
			continue
		var candidate: Node3D = n as Node3D
		if _preferred_peer_id > 0 and _peer_id_for_target(candidate) == _preferred_peer_id:
			preferred = candidate
		var d: float = host.global_position.distance_squared_to(candidate.global_position)
		if d < best_d:
			best_d = d
			best = candidate
	nearby_player = best_d <= lose_range * lose_range
	if preferred != null:
		return preferred
	return best
