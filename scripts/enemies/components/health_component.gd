class_name HealthComponent extends EnemyComponent
# Здоровье, сопротивления и смерть. Больше ничего не знает о враге.

enum DamageType { GENERIC, LASER, MELEE, DRILL, EXPLOSION, FIRE, WATER, LAVA, ACID }

signal damaged(amount: float, dir: Vector3, hit_pos: Vector3, type: int, crit: bool)
signal health_changed(current: float, maximum: float)
signal died()

@export var max_health: float = 30.0
@export var invulnerable: bool = false

# Множители урона по типу: {HealthComponent.DamageType.WATER: 2.0, ...FIRE: 0.0}
var resistances: Dictionary = {}

var health: float = 0.0
var is_dead: bool = false


func _ready() -> void:
	health = max_health


func take_damage(amount: float, dir: Vector3 = Vector3.ZERO, hit_pos: Vector3 = Vector3.ZERO,
		type: int = DamageType.GENERIC, crit: bool = false) -> float:
	if is_dead or invulnerable or amount <= 0.0:
		return 0.0
	var real: float = amount * float(resistances.get(type, 1.0))
	if real <= 0.0:
		return 0.0
	health = maxf(health - real, 0.0)
	if health <= 0.0:
		is_dead = true   # раньше сигналов: слушатели видят is_dead == true
	damaged.emit(real, dir, hit_pos, type, crit)
	health_changed.emit(health, max_health)
	if is_dead:
		died.emit()
	return real


func apply_network_state(current_health: float, maximum_health: float) -> void:
	if not is_finite(current_health) or not is_finite(maximum_health) or maximum_health <= 0.0:
		return
	max_health = clampf(maximum_health, 0.01, 1000000.0)
	health = clampf(current_health, 0.0, max_health)
	health_changed.emit(health, max_health)


func heal(amount: float) -> void:
	if is_dead or amount <= 0.0:
		return
	health = minf(health + amount, max_health)
	health_changed.emit(health, max_health)


func kill() -> void:
	if is_dead:
		return
	health = 0.0
	is_dead = true
	health_changed.emit(health, max_health)
	died.emit()


func get_ratio() -> float:
	return health / maxf(max_health, 0.001)
