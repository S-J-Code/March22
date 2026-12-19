class_name PlayerProceduralMotion extends RefCounted
## Цели для ног в системе таза: вперёд -Z, вправо +X, единицы в метрах.

signal foot_planted(side: int)

const AIR_GRACE: float = 0.06
const STAND_DROP: float = 0.012
const SNEAK_DROP: float = 0.06
const MAX_REACH: float = 0.995
const DIP_MAX: float = 0.26

var weight: float = 0.0
var hips_offset: Vector3
var ankle: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
var roll: Array[float] = [0.0, 0.0]
var lean: float
var head_yaw: float
var arm_lift: float
var arm_spread: float
var in_air: bool
var dip: float

var rest_ankle: Array[Vector3] = []
var rest_toe: Array[Vector3] = []
var half_stride: float = 0.0
var _phase: float
var _time: float
var _stride: float
var _sneak: float
var _moving: float
var _air_time: float
var _air_weight: float
var _rise_speed: float
var _fall_speed: float
var _lead: int
var _impact: float
var _dip_velocity: float
var _landing_weight: float
var _landing_anchor: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
var _direction: Vector3 = Vector3.FORWARD


func reset(procedural: bool) -> void:
	weight = 1.0 if procedural else 0.0
	hips_offset = Vector3.ZERO
	lean = 0.0
	head_yaw = 0.0
	arm_lift = 0.0
	arm_spread = 0.0
	in_air = false
	dip = 0.0
	_phase = 0.0
	_time = 0.0
	_stride = 0.0
	_sneak = 0.0
	_moving = 0.0
	_air_time = 0.0
	_air_weight = 0.0
	_rise_speed = 0.0
	_fall_speed = 0.0
	_lead = 0
	_impact = 0.0
	_dip_velocity = 0.0
	_landing_weight = 0.0
	_direction = Vector3.FORWARD
	for side in 2:
		ankle[side] = rest_ankle[side]
		roll[side] = 0.0
		_landing_anchor[side] = rest_ankle[side]


# use_clip описывает доступный базовый клип для текущей скорости.
func update(delta: float, velocity: Vector3, sneaking: bool, on_floor: bool, vel_y: float,
		use_clip: bool, moving: bool) -> void:
	delta = clampf(delta, 0.0, 0.1)
	_time += delta
	var speed: float = velocity.length()
	_sneak = move_toward(_sneak, float(sneaking and on_floor), delta * 8.0)
	_moving = move_toward(_moving, float(moving), delta * 5.0)
	_update_air(delta, on_floor, vel_y)
	_update_dip(delta)
	var procedural: bool = not use_clip or _sneak > 0.01 or in_air or _air_weight > 0.01 or dip > 0.006
	weight = move_toward(weight, float(procedural), delta / (0.10 if procedural else 0.15))

	var stance: float = lerpf(0.58, 0.64, _sneak)
	var step_time: float = lerpf(0.36, 0.46, _sneak)
	var phase_step: float = 0.0
	if moving and on_floor:
		_stride = minf(speed * stance * 2.0 * step_time, half_stride * 2.0)
		# Производная хода стопы на опоре: -stride / stance * freq = -speed.
		phase_step = speed * stance / maxf(_stride, 0.001) * delta
		_direction = velocity / speed
	var previous_phase: float = _phase
	_phase = fposmod(_phase + phase_step, 1.0)
	if weight <= 0.0:
		return

	var extension: float = clampf(-vel_y / maxf(_rise_speed * 0.8, 4.5), 0.0, 1.0)
	var tuck: float = 1.0 - extension
	if vel_y > 0.0:
		tuck = smoothstep(0.0, 1.0, 1.0 - vel_y / maxf(_rise_speed, vel_y))
	tuck *= smoothstep(0.0, 0.12, _air_time)
	var launch: float = maxf(0.0, 1.0 - _air_time / 0.14) if _rise_speed > 0.0 else 0.0
	var running_jump: float = clampf(speed / 1.2, 0.0, 1.0)
	var width: float = lerpf(1.0, 0.72, _sneak)
	var widen: float = 0.05 * _impact * clampf(dip / 0.12, 0.0, 1.0)
	for side in 2:
		var phase_offset: float = 0.5 * side
		var t: float = fposmod(_phase + phase_offset, 1.0)
		var planted: bool = phase_step > 0.0 and floorf(previous_phase + phase_offset + phase_step) > floorf(previous_phase + phase_offset)
		var ground := rest_ankle[side]
		ground.x = ground.x * width + (-widen if side == 0 else widen)
		var along: float
		var pitch: float
		if t < stance:
			var u: float = t / stance
			along = _stride * (0.5 - u)
			pitch = 0.20 * (1.0 - smoothstep(0.0, 0.30, u)) + 0.45 * smoothstep(0.70, 1.0, u)
		else:
			var swing: float = (t - stance) / (1.0 - stance)
			along = _stride * (smoothstep(0.0, 1.0, swing) - 0.5)
			ground.y += lerpf(0.08, 0.045, _sneak) * sin(PI * pow(swing, 0.85)) * _moving
			pitch = 0.45 * (1.0 - smoothstep(0.0, 0.35, swing)) + 0.20 * smoothstep(0.60, 1.0, swing)
		ground += _direction * along * _moving
		if _landing_weight > 0.0:
			_landing_anchor[side] -= velocity * delta
			ground = ground.lerp(_landing_anchor[side], _landing_weight)
			pitch *= 1.0 - _landing_weight

		var lead: bool = side == _lead
		var air := rest_ankle[side]
		air.y += (0.30 - (0.04 * running_jump if lead else 0.0)) * tuck
		var split: float = 0.14 if lead else -0.14
		air += _direction * (split * tuck * running_jump + 0.10 * extension * running_jump)
		roll[side] = lerpf(pitch * _moving, 0.70 * launch + 0.35 * tuck - 0.18 * extension, _air_weight)
		var toe: Vector3 = rest_toe[side] - rest_ankle[side]
		ankle[side] = ground.lerp(air, _air_weight) + toe - Basis(Vector3.RIGHT, -roll[side]) * toe
		if planted and weight >= 0.999 and _air_weight < 0.01 and _landing_weight == 0.0 and _moving > 0.5:
			foot_planted.emit(side)

	_landing_weight = move_toward(_landing_weight, 0.0, delta / 0.10)
	var bob: float = 0.005 * _sneak * _moving * (1.0 + cos(4.0 * PI * _phase))
	var sway: float = -0.022 * _sneak * _moving * cos(TAU * (_phase - stance * 0.5))
	var breath: float = 0.003 * (1.0 + sin(_time * 2.4)) * (1.0 - _moving)
	hips_offset = Vector3(sway, -STAND_DROP - SNEAK_DROP * _sneak - bob - breath - dip, 0.0)
	lean = lerpf(0.03 * _moving, 0.12, _sneak) + dip * 1.8 + (0.05 * tuck + 0.10 * extension) * _air_weight
	head_yaw = 0.30 * sin(_time * 0.8) * _sneak * (1.0 - _moving)
	arm_lift = move_toward(arm_lift, tuck * _air_weight, delta / 0.10)
	arm_spread = move_toward(arm_spread, (0.5 * tuck + 0.7 * extension) * _air_weight, delta / 0.10)


func _update_air(delta: float, on_floor: bool, vel_y: float) -> void:
	if on_floor:
		if in_air:
			_impact = clampf(_fall_speed / 9.0, 0.2, 1.0)
			_dip_velocity = 0.7 + 3.5 * _impact
			# При касании цели стоп переходят на плоскость опоры.
			_air_weight = 0.0
			_landing_weight = 1.0
			for side in 2:
				_landing_anchor[side] = ankle[side]
				_landing_anchor[side].y = rest_ankle[side].y
		in_air = false
		_air_time = 0.0
		_rise_speed = 0.0
		_fall_speed = 0.0
		return

	_air_time += delta
	_rise_speed = maxf(_rise_speed, vel_y)
	_fall_speed = maxf(_fall_speed, -vel_y)
	if not in_air and (_air_time > AIR_GRACE or vel_y > 1.0):
		in_air = true
		_lead = 0 if _phase < 0.25 or _phase >= 0.75 else 1
	_air_weight = move_toward(_air_weight, float(in_air), delta / 0.08)


func _update_dip(delta: float) -> void:
	while delta > 0.0:
		var step: float = minf(delta, 1.0 / 120.0)
		delta -= step
		_dip_velocity += (-64.0 * dip - 13.0 * _dip_velocity) * step
		dip = clampf(dip + _dip_velocity * step, 0.0, DIP_MAX)
		if dip == 0.0 or dip == DIP_MAX:
			_dip_velocity = 0.0
