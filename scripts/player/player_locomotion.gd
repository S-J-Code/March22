class_name PlayerLocomotion extends RefCounted
# Расчёт горизонтальной скорости с инерцией веса, сопротивлением жидкостей
# и скольжением вдоль стен. Скрытный шаг (Ctrl) гасит остаточную инерцию:
# присед — это точный шаг без «проскальзывания».

const BASE_ACCEL: float = 16.0
const BASE_FRICTION: float = 18.0

const SNEAK_FRICTION_MULT: float = 1.35


static func _db() -> Variant:
	var loop := Engine.get_main_loop()
	if loop is SceneTree and (loop as SceneTree).root != null:
		return (loop as SceneTree).root.get_node_or_null("GameDB")
	return null


# Рывок/отскок вырезан из механики; метод оставлен для внешних вызовов (HUD, тесты).
func is_dodging() -> bool:
	return false


func compute_horizontal_velocity(
	current_vel: Vector3,
	wish_dir: Vector3,
	target_speed: float,
	encumbrance_tier: int,
	liquid_type: int,
	delta: float,
	is_sneaking: bool = false,
	wall_normal: Vector3 = Vector3.ZERO,
	frame_active: bool = false
) -> Vector3:
	var db: Variant = _db()
	var mov: Dictionary = db.get_rpg_section("movement") if db != null else {}

	var idx: int = clampi(encumbrance_tier, 0, 4)
	var weight_inertia: float = [1.0, 0.90, 0.72, 0.55, 0.40][idx]
	if db != null:
		var tiers: Array = db.get_encumbrance_tiers()
		if idx < tiers.size() and tiers[idx] is Dictionary:
			weight_inertia = float((tiers[idx] as Dictionary).get("inertia", weight_inertia))

	if frame_active:
		weight_inertia += (1.0 - weight_inertia) * float(db.talents.exoframe.inertia_relief_pct) / 100.0
	var liquid_mult: float = 1.0
	if liquid_type == ChunkData.LiquidType.WATER:
		liquid_mult = float(mov.get("water_speed_mult", 0.74))
	elif liquid_type == ChunkData.LiquidType.LAVA:
		liquid_mult = float(mov.get("lava_speed_mult", 0.52))

	var base_accel: float = float(mov.get("base_accel", BASE_ACCEL))
	var base_fric: float = float(mov.get("base_friction", BASE_FRICTION))

	var horiz := Vector3(current_vel.x, 0.0, current_vel.z)
	var move_dir: Vector3 = wish_dir
	if move_dir.length_squared() > 0.01 and wall_normal.length_squared() > 0.01:
		var wn := Vector3(wall_normal.x, 0.0, wall_normal.z).normalized()
		if move_dir.dot(wn) < 0.0:
			var slid: Vector3 = move_dir.slide(wn)
			if slid.length_squared() > 0.001:
				move_dir = slid.normalized()

	var desired: Vector3 = move_dir * (target_speed * liquid_mult)

	if move_dir.length_squared() > 0.01:
		var accel: float = base_accel * weight_inertia * liquid_mult
		horiz = horiz.move_toward(desired, (accel + target_speed * 1.5) * delta)
	else:
		var fric: float = base_fric * weight_inertia
		if is_sneaking:
			fric *= SNEAK_FRICTION_MULT
		horiz = horiz.move_toward(Vector3.ZERO, (fric + target_speed * 1.5) * delta)

	return horiz
