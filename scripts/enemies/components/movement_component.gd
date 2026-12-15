class_name MovementComponent extends EnemyComponent
# Общий интерфейс «ходьбы»: прямое движение, A*-путь, нокбэк, поворот.
# Конкретная физика (земля / воздух) — в наследниках через _move().

@export var turn_speed: float = 12.0
@export var repath_interval: float = 0.4
@export var waypoint_reach: float = 0.45
@export var knockback_decay: float = 10.0

var can_cross_liquids: bool = false   # летуны проходят над лавой/водой
var knockback: Vector3 = Vector3.ZERO

var _path: PackedVector3Array = PackedVector3Array()
var _path_idx: int = 0
var _repath_cd: float = 0.0
var _goal_cell: Vector2i = Vector2i.ZERO
var _goal_valid: bool = false


# ─── Переопределяется в наследниках ───────────────────────────
func _move(_desired: Vector3, _delta: float) -> void:
	push_error("MovementComponent._move() не переопределён")


func _at_rest() -> bool:
	return false


# ─── Публичный API ────────────────────────────────────────────
func stop(delta: float) -> void:
	if _at_rest():
		return
	_move(Vector3.ZERO, delta)


# Движение в заданном направлении без поворота модели (стрейф/отход,
# пока взгляд остаётся на цели).
func move_in_dir(dir: Vector3, speed: float, delta: float) -> void:
	dir.y = 0.0
	if dir.length_squared() < 0.0004:
		stop(delta)
		return
	_move(dir.normalized() * speed, delta)


func steer_to(target: Vector3, speed: float, delta: float) -> void:
	var dir: Vector3 = target - host.global_position
	dir.y = 0.0
	if dir.length_squared() < 0.0004:
		stop(delta)
		return
	dir = dir.normalized()
	_move(dir * speed, delta)
	face(dir, delta)


func steer_away_from(threat: Vector3, speed: float, delta: float) -> void:
	var away: Vector3 = host.global_position - threat
	away.y = 0.0
	if away.length_squared() < 0.0001:
		away = Vector3.FORWARD
	steer_to(host.global_position + away.normalized() * 3.0, speed, delta)


# Идёт к цели по A*; путь пересчитывается по таймеру и только если цель сменила клетку.
func navigate_to(target: Vector3, speed: float, delta: float) -> void:
	_repath_cd -= delta
	if _repath_cd <= 0.0:
		_repath_cd = repath_interval
		var cell := Vector2i(roundi(target.x), roundi(target.z))
		if not _goal_valid or cell != _goal_cell or not _next_waypoint_walkable():
			_goal_cell = cell
			_goal_valid = true
			set_path_to(target)
	follow_path(speed, delta)


func _next_waypoint_walkable() -> bool:
	if not has_path() or host.world_manager == null:
		return false
	var next := _path[_path_idx]
	return host.world_manager.is_cell_walkable_cached(roundi(next.x), roundi(next.z), can_cross_liquids)


func set_path_to(target: Vector3) -> void:
	if host.world_manager == null:
		_path = PackedVector3Array()
	else:
		_path = host.world_manager.find_path(host.global_position, target, can_cross_liquids)
	_path_idx = 1 if _path.size() > 1 else 0


func clear_path() -> void:
	_path = PackedVector3Array()
	_path_idx = 0
	_goal_valid = false
	_repath_cd = randf() * 0.1   # разброс, чтобы враги не пересчитывали путь в один кадр


func has_path() -> bool:
	return _path_idx < _path.size()


func is_path_finished() -> bool:
	return _path.size() > 0 and _path_idx >= _path.size()


func follow_path(speed: float, delta: float) -> void:
	var gp: Vector3 = host.global_position
	while _path_idx < _path.size():
		var wp: Vector3 = _path[_path_idx]
		if Vector2(wp.x - gp.x, wp.z - gp.z).length() < waypoint_reach:
			_path_idx += 1
		else:
			break
	if _path_idx >= _path.size():
		stop(delta)
		return
	steer_to(_path[_path_idx], speed, delta)


func face(dir: Vector3, delta: float) -> void:
	dir.y = 0.0
	if dir.length_squared() < 0.0001 or host.visual == null:
		return
	var a: float = atan2(-dir.x, -dir.z)   # модель смотрит в -Z (как у игрока)
	host.visual.rotation.y = lerp_angle(host.visual.rotation.y, a, minf(turn_speed * delta, 1.0))


# Плавный поворот на заданный угол Y (для оглядывания в IDLE). Возвращает true, когда повернулся.
func face_angle(target_yaw: float, delta: float, speed_override: float = -1.0) -> bool:
	if host.visual == null:
		return true
	var spd: float = turn_speed if speed_override < 0.0 else speed_override
	host.visual.rotation.y = lerp_angle(host.visual.rotation.y, target_yaw, minf(spd * delta, 1.0))
	return absf(angle_difference(host.visual.rotation.y, target_yaw)) < 0.06


func add_knockback(impulse: Vector3) -> void:
	knockback += Vector3(impulse.x, 0.0, impulse.z)


# Случайная проходимая точка «подальше от угрозы».
func pick_point_away_from(threat: Vector3, min_dist: float = 7.0, max_dist: float = 11.0, tries: int = 10) -> Vector3:
	var origin: Vector3 = host.global_position
	var away: Vector3 = origin - threat
	away.y = 0.0
	away = away.normalized() if away.length() > 0.05 else Vector3.FORWARD
	var best: Vector3 = origin
	var best_d: float = -1.0
	for i in range(tries):
		var dir: Vector3 = away.rotated(Vector3.UP, randf_range(-1.2, 1.2))
		var cand: Vector3 = origin + dir * randf_range(min_dist, max_dist)
		if host.world_manager and host.world_manager.is_cell_walkable(roundi(cand.x), roundi(cand.z), can_cross_liquids):
			var d: float = cand.distance_to(threat)
			if d > best_d:
				best_d = d
				best = cand
	return best


# Случайная проходимая точка вокруг центра (для спокойного брожения в IDLE).
# Использует кэшированную проверку, чтобы прогулки не порождали новые чанки.
func pick_point_around(center: Vector3, min_dist: float = 1.4, max_dist: float = 4.5, tries: int = 8) -> Vector3:
	if host.world_manager == null:
		return center
	for _i in range(tries):
		var ang: float = randf() * TAU
		var dist: float = randf_range(min_dist, max_dist)
		var cand := Vector3(center.x + cos(ang) * dist, host.global_position.y, center.z + sin(ang) * dist)
		if host.world_manager.is_cell_walkable_cached(roundi(cand.x), roundi(cand.z), can_cross_liquids):
			return cand
	return host.global_position


func _decay_knockback(delta: float) -> void:
	knockback = knockback.move_toward(Vector3.ZERO, knockback_decay * delta)
