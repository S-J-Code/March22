class_name AttackComponent extends EnemyComponent
# Общая схема атаки: замах (windup) -> удар -> перезарядка.
# Наследники реализуют только _deliver(): что именно происходит в момент удара.

signal windup_started(duration: float)
signal strike_performed(hit: bool)
signal cancelled()
signal finished()

@export var attack_range: float = 1.5
@export var cooldown: float = 2.0
@export var windup_time: float = 0.35

var is_winding_up: bool = false

var _cooldown_left: float = 0.0
var _windup_left: float = 0.0
var _target: PlayerController


func can_attack() -> bool:
	return not is_winding_up and _cooldown_left <= 0.0


func start(target: PlayerController) -> void:
	if not can_attack():
		return
	_target = target
	is_winding_up = true
	_windup_left = windup_time
	windup_started.emit(windup_time)


func cancel() -> void:
	if not is_winding_up:
		return
	is_winding_up = false
	cancelled.emit()


func _physics_process(delta: float) -> void:
	_cooldown_left = maxf(_cooldown_left - delta, 0.0)
	if not is_winding_up:
		return
	_windup_left -= delta
	if _windup_left <= 0.0:
		_strike()


func _strike() -> void:
	is_winding_up = false
	_cooldown_left = cooldown
	var hit: bool = false
	if is_instance_valid(_target):
		hit = _deliver(_target)
	strike_performed.emit(hit)
	finished.emit()


# Вернуть true, если удар достиг цели.
func _deliver(_target_node: PlayerController) -> bool:
	return false
