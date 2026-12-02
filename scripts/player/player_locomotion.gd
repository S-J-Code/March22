class_name PlayerLocomotion extends RefCounted
# Расчёт горизонтальной скорости с инерцией веса, сопротивлением жидкостей,
# скольжением вдоль стен и тактическим отскоком (Dodge Step).

const BASE_ACCEL: float = 16.0
const BASE_FRICTION: float = 18.0

const DODGE_SPEED: float = 10.85
const DODGE_DURATION: float = 0.34
const DODGE_COOLDOWN: float = 0.95
const DODGE_STAMINA_COST: float = 22.0

var dodge_timer: float = 0.0
var dodge_cd: float = 0.0
var dodge_dir: Vector3 = Vector3.ZERO


static func _db() -> Variant:
	var loop := Engine.get_main_loop()
	if loop is SceneTree and (loop as SceneTree).root != null:
		return (loop as SceneTree).root.get_node_or_null("GameDB")
	return null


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

	var db: Variant = _db()
	var sd: Dictionary = db.get_rpg_section("sprint_and_dodge") if db != null else {}
	var cost: float = float(sd.get("dodge_stamina_cost", DODGE_STAMINA_COST))
	var dur: float = float(sd.get("dodge_duration", DODGE_DURATION))
	var cd: float = float(sd.get("dodge_cooldown", DODGE_COOLDOWN))

	if ("is_exhausted" in survival and survival.is_exhausted) or ("stamina" in survival and survival.stamina < cost):
		return false

	var dir: Vector3 = wish_dir if wish_dir.length_squared() > 0.01 else -aim_dir
	dir.y = 0.0
	if dir.length_squared() < 0.01:
		dir = Vector3.BACK
	dodge_dir = dir.normalized()
	dodge_timer = dur
	dodge_cd = cd

	if "stamina" in survival:
		survival.stamina = maxf(0.0, survival.stamina - cost)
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

	var db: Variant = _db()
	var mov: Dictionary = db.get_rpg_section("movement") if db != null else {}
	var sd: Dictionary = db.get_rpg_section("sprint_and_dodge") if db != null else {}

	# 1. Фаза тактического отскока
	if dodge_timer > 0.0:
		var dur: float = maxf(0.01, float(sd.get("dodge_duration", DODGE_DURATION)))
		var d_spd: float = float(sd.get("dodge_speed", DODGE_SPEED))
		dodge_timer = maxf(0.0, dodge_timer - delta)
		var t: float = clampf(dodge_timer / dur, 0.0, 1.0)
		var ease_t: float = clampf(t / 0.25, 0.0, 1.0)
		var speed: float = lerpf(target_speed * 0.9, d_spd, ease_t)
		return dodge_dir * speed

	# 2. Множители инерции от веса и жидкости под ногами
	var idx: int = clampi(encumbrance_tier, 0, 4)
	var weight_inertia: float = [1.0, 0.90, 0.72, 0.55, 0.40][idx]
	if db != null:
		var tiers: Array = db.get_encumbrance_tiers()
		if idx < tiers.size() and tiers[idx] is Dictionary:
			weight_inertia = float((tiers[idx] as Dictionary).get("inertia", weight_inertia))

	var liquid_mult: float = 1.0
	if liquid_type == ChunkData.LiquidType.WATER:
		liquid_mult = float(mov.get("water_speed_mult", 0.74))
	elif liquid_type == ChunkData.LiquidType.LAVA:
		liquid_mult = float(mov.get("lava_speed_mult", 0.52))

	var base_accel: float = float(mov.get("base_accel", BASE_ACCEL))
	var base_fric: float = float(mov.get("base_friction", BASE_FRICTION))

	var horiz := Vector3(current_vel.x, 0.0, current_vel.z)
	var desired: Vector3 = wish_dir * (target_speed * liquid_mult)

	if wish_dir.length_squared() > 0.01:
		var accel: float = base_accel * weight_inertia * liquid_mult
		horiz = horiz.move_toward(desired, accel * target_speed * delta * 0.35 + accel * delta)
	else:
		var fric: float = base_fric * weight_inertia
		horiz = horiz.move_toward(Vector3.ZERO, fric * target_speed * delta * 0.30 + fric * delta)

	return horiz
