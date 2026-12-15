class_name LeapAttackComponent extends MeleeAttackComponent
# Атака рывком-прыжком (слепыш-ползун): во время замаха обрывает голос через
# EnemyVoiceComponent, затем бросает хост вперёд на дистанции до leap_range со
# скоростью leap_speed и в момент приземления наносит обычный удар (урон по
# целостности скафандра, шанс пробоины, отталкивание) через MeleeAttackComponent.
#
# Позицию двигает только _tick_leap() (global_position += ...): пока идёт полёт,
# stop_move() == true и хост своё движение не включает — нокбэк и пол не
# конфликтуют с прыжком.

signal leap_started(from_pos: Vector3, to_pos: Vector3)
signal leap_landed(hit: bool)

@export var leap_speed: float = 10.5
@export var leap_range: float = 2.0
@export var leap_hit_radius: float = 0.9       # насколько близко нужно приземлиться к цели

var is_leaping: bool = false

var _leap_left: float = 0.0
var _leap_dist_left: float = 0.0
var _leap_dir: Vector3 = Vector3.ZERO
var _delivered: bool = false


func start(target: Node3D) -> void:
	if not can_attack():
		return
	_cut_voice()
	super.start(target)


# true — хост не двигает нас сам: рывок управляет позицией.
func stop_move() -> bool:
	return is_leaping


func _physics_process(delta: float) -> void:
	super._physics_process(delta)
	_tick_leap(delta)


func _tick_leap(delta: float) -> void:
	if not is_leaping:
		return
	if _delivered:
		_end_leap()
		return
	if host == null or not is_instance_valid(host):
		_end_leap()
		return

	var step: float = minf(leap_speed * delta, _leap_dist_left)
	_leap_dist_left -= step
	_leap_left -= delta
	var next := host.global_position + _leap_dir * step
	if host.world_manager != null and not host.world_manager.is_cell_walkable_cached(roundi(next.x), roundi(next.z)):
		_end_leap()
		leap_landed.emit(false)
		strike_performed.emit(false)
		finished.emit()
		return
	host.global_position = next

	if _leap_dist_left <= 0.01 or _leap_left <= 0.0 or _target_in_radius():
		_deliver_leap()
		_end_leap()


# Удар в момент приземления: обычный ближний бой + сигналы для VFX.
func _deliver_leap() -> void:
	if _delivered:
		return
	_delivered = true
	var hit: bool = false
	if is_instance_valid(_target):
		hit = _deliver(_target)
	leap_landed.emit(hit)
	strike_performed.emit(hit)
	finished.emit()


func _target_in_radius() -> bool:
	if not is_instance_valid(_target):
		return false
	var d: Vector3 = _target.global_position - host.global_position
	d.y = 0.0
	return d.length() <= leap_hit_radius


func _start_leap() -> void:
	is_leaping = true
	_delivered = false
	_leap_dist_left = maxf(leap_range, 0.2)
	_leap_left = _leap_dist_left / maxf(leap_speed, 0.1)
	var dir: Vector3 = Vector3.ZERO
	if is_instance_valid(_target):
		dir = _target.global_position - host.global_position
		dir.y = 0.0
	if dir.length_squared() < 0.0004:
		dir = -host.global_transform.basis.z
		dir.y = 0.0
	if dir.length_squared() < 0.0004:
		dir = Vector3.FORWARD
	_leap_dir = dir.normalized()
	leap_started.emit(host.global_position, host.global_position + _leap_dir * _leap_dist_left)


func _end_leap() -> void:
	is_leaping = false
	_leap_left = 0.0
	_leap_dist_left = 0.0


# Замах завершён: вместо мгновенного удара — прыжок, удар придёт при приземлении.
func _strike() -> void:
	is_winding_up = false
	_cooldown_left = cooldown
	_start_leap()
	if _target_in_radius():
		_deliver_leap()
		_end_leap()


func cancel() -> void:
	if is_leaping:
		_end_leap()
		finished.emit()
		return
	super.cancel()


# Тишина за silence_before_attack секунд до прыжка: глушим голос и Ambient.
func _cut_voice() -> void:
	if host == null or not is_instance_valid(host):
		return
	if host.voice != null and is_instance_valid(host.voice):
		host.voice.cut_voice()
	var sm := SoundManager.instance
	if sm != null:
		sm.duck_ambient(0.4)
