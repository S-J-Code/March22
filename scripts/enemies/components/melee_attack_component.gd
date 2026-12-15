class_name MeleeAttackComponent extends AttackComponent
# Ближний бой: бьёт по целостности скафандра, иногда делает пробоину.

@export var hit_tolerance: float = 0.6   # допуск: игрок успел чуть отойти во время замаха
@export var integrity_damage: float = 7.0
@export var breach_chance: float = 0.25
@export var knockback_force: float = 0.0   # отталкивание игрока (0 — нет)
@export var hit_text: String = "Враг атакует скафандр!"
@export var breach_text: String = "Враг прокусил скафандр: ПРОБОИНА!"


func _deliver(target: Node3D) -> bool:
	if target == null or not is_instance_valid(target):
		return false
	var d: Vector3 = target.global_position - host.global_position
	d.y = 0.0
	if d.length() > attack_range + hit_tolerance or not host.has_los_to(target.global_position + Vector3.UP * host.perception.target_eye_height):
		return false

	var local_player: PlayerController = target as PlayerController
	if local_player != null:
		var surv: SuitSurvivalComponent = local_player.survival
		if surv == null:
			return false
		var before: int = surv.breaches
		surv.take_suit_hit(integrity_damage, surv.roll_breach(breach_chance))
		if surv.breaches > before:
			local_player.status_message.emit(breach_text, 2.0)
		else:
			local_player.status_message.emit(hit_text, 1.5)
		if knockback_force > 0.0:
			local_player.apply_knockback(d.normalized() * knockback_force)
		return true

	if target.has_method("is_network_target_valid") and bool(target.call("is_network_target_valid")):
		var target_peer_id: int = int(target.get("peer_id")) if "peer_id" in target else 0
		if target_peer_id > 1 and NetUtil.is_authority() and not NetUtil.is_offline():
			var impulse: Vector3 = d.normalized() * knockback_force
			Net.send_player_hit(target_peer_id, integrity_damage, breach_chance,
				impulse, hit_text, breach_text)
			return true
	return false