class_name GroundMovementComponent extends MovementComponent
# Ходьба по полу: гравитация + move_and_slide.

@export var gravity: float = 9.8
@export var max_fall_speed: float = 20.0


func _move(desired: Vector3, delta: float) -> void:
	var v: Vector3 = host.velocity
	v.x = desired.x + knockback.x
	v.z = desired.z + knockback.z
	if host.is_on_floor():
		v.y = 0.0
	else:
		v.y = maxf(v.y - gravity * delta, -max_fall_speed)
	host.velocity = v
	host.move_and_slide()
	_decay_knockback(delta)


# Стоящий на полу враг не гоняет физику каждый кадр (важно для Android).
func _at_rest() -> bool:
	var v: Vector3 = host.velocity
	return host.is_on_floor() and knockback.is_zero_approx() \
		and absf(v.x) < 0.01 and absf(v.z) < 0.01
