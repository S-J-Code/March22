class_name MeleeAttackComponent extends AttackComponent
# Ближний бой: бьёт по целостности скафандра, иногда делает пробоину.

@export var hit_tolerance: float = 0.6   # допуск: игрок успел чуть отойти во время замаха
@export var integrity_damage: float = 7.0
@export var breach_chance: float = 0.25
@export var knockback_force: float = 0.0   # отталкивание игрока (0 — нет)
@export var hit_text: String = "Враг атакует скафандр!"
@export var breach_text: String = "Враг прокусил скафандр: ПРОБОИНА!"


func _deliver(target: PlayerController) -> bool:
	var d: Vector3 = target.global_position - host.global_position
	d.y = 0.0
	if d.length() > attack_range + hit_tolerance:
		return false

	var surv: SuitSurvivalComponent = target.survival
	if surv == null:
		return false
	var before: int = surv.breaches
	surv.take_suit_hit(integrity_damage, surv.roll_breach(breach_chance))
	if surv.breaches > before:
		target.status_message.emit(breach_text, 2.0)
	else:
		target.status_message.emit(hit_text, 1.5)

	if knockback_force > 0.0 and target.has_method("apply_knockback"):
		target.apply_knockback(d.normalized() * knockback_force)
	return true