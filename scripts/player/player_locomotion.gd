
class_name PlayerLocomotion extends RefCounted
# Расчёт горизонтальной скорости с инерцией веса, сопротивлением жидкостей,
# скольжением вдоль стен и тактическим отскоком (Dodge Step).

const BASE_ACCEL: float = 16.0
const BASE_FRICTION: float = 18.0

const DODGE_SPEED: float = 11.2
const DODGE_DURATION: float = 0.20
const DODGE_COOLDOWN: float = 0.95
const DODGE_STAMINA_COST: float = 22.0

var dodge_timer: float = 0.0
var dodge_cd: float = 0.0
var dodge_dir: Vector3 = Vector3.ZERO


func is_dodging() -> bool:
	return dodge_timer > 0.0


func try_start_dodge(
	wish_dir: Vector3,
	aim_dir: Vector3,
	survival: SuitSurvivalComponent,
	can_sprint: bool
) -> bool:
	if dodge_timer > 0.0 or dodge_cd > 0.0 or not can_sprint:
		return false
	if survival == null:
		return false
	if ("is_exhausted" in survival and survival.is_exhausted) or ("stamina" in survival and survival.stamina < DODGE_STAMINA_COST):
		return false

	var dir: Vector3 = wish_dir if wish_dir.length_squared() > 0.01 else -aim_dir
	dir.y = 0.0
	if dir.length_squared() < 0.01:
		dir = Vector3.BACK
	dodge_dir = dir.normalized()
	dodge_timer = DODGE_DURATION
	dodge_cd = DODGE_COOLDOWN

	if "stamina" in survival:
		survival.stamina = maxf(0.0, survival.stamina - DODGE_STAMINA_COST)
		if survival.stamina <= 0.1 and "is_exhausted" in survival:
			survival.is_exhausted = true
		survival.stats_changed.emit()
	return true


func compute_horizontal_velocity(
	current_vel: Vector3,
	wish_dir: Vector3,
	target_speed: float,
	encumbrance_tier: int,
	liquid_type: int,
	delta: float
) -> Vector3:
	if dodge_cd > 0.0:
		dodge_cd = maxf(0.0, dodge_cd - delta)

	# 1. Фаза тактического отскока
	if dodge_timer > 0.0:
		dodge_timer = maxf(0.0, dodge_timer - delta)
		var t: float = clampf(dodge_timer / DODGE_DURATION, 0.0, 1.0)
		var speed: float = lerpf(target_speed * 0.85, DODGE_SPEED, t)
		return dodge_dir * speed

	# 2. Множители инерции от веса и жидкости под ногами
	var weight_inertia: float = [1.0, 0.90, 0.72, 0.55, 0.40][clampi(encumbrance_tier, 0, 4)]
	var liquid_mult: float = 1.0
	if liquid_type == ChunkData.LiquidType.WATER:
		liquid_mult = 0.74
	elif liquid_type == ChunkData.LiquidType.LAVA:
		liquid_mult = 0.52

	var horiz := Vector3(current_vel.x, 0.0, current_vel.z)
	var desired: Vector3 = wish_dir * (target_speed * liquid_mult)

	if wish_dir.length_squared() > 0.01:
		var accel: float = BASE_ACCEL * weight_inertia * liquid_mult
		horiz = horiz.move_toward(desired, accel * target_speed * delta * 0.35 + accel * delta)
	else:
		var fric: float = BASE_FRICTION * weight_inertia
		horiz = horiz.move_toward(Vector3.ZERO, fric * target_speed * delta * 0.30 + fric * delta)

	return horiz
