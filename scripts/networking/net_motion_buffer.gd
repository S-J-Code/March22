extends RefCounted
## Interpolates on the sender timeline. Arrival times only estimate clock offset.

const DELAY_MSEC: float = 220.0
const MAX_EXTRAPOLATION_SEC: float = 0.12
const MAX_SAMPLES: int = 16

var _samples: Array[Dictionary] = []
var _offset_msec: float = INF
var _render_msec: float = -INF


func is_empty() -> bool:
	return _samples.is_empty()


func clear() -> void:
	_samples.clear()
	_offset_msec = INF
	_render_msec = -INF


func push(stamp: int, received: int, position: Vector3, yaw: float, velocity: Vector3) -> bool:
	if not _samples.is_empty() and stamp <= int(_samples.back()["stamp"]):
		return false
	_offset_msec = minf(_offset_msec, float(received - stamp))
	_samples.append({"stamp": stamp, "position": position, "yaw": yaw, "velocity": velocity})
	if _samples.size() > MAX_SAMPLES:
		_samples.pop_front()
	return true


func sample(now: int) -> Dictionary:
	if _samples.is_empty():
		return {}
	_render_msec = maxf(_render_msec, now - _offset_msec - DELAY_MSEC)
	while _samples.size() > 1 and float(_samples[1]["stamp"]) <= _render_msec:
		_samples.pop_front()
	var first: Dictionary = _samples[0]
	var position: Vector3 = first["position"]
	var yaw: float = first["yaw"]
	var velocity: Vector3 = first["velocity"]
	var elapsed: float = maxf(_render_msec - float(first["stamp"]), 0.0)
	if _samples.size() > 1:
		var second: Dictionary = _samples[1]
		var weight: float = elapsed / float(second["stamp"] - first["stamp"])
		position = position.lerp(second["position"], weight)
		yaw = lerp_angle(yaw, second["yaw"], weight)
		velocity = velocity.lerp(second["velocity"], weight)
	else:
		position += velocity * minf(elapsed / 1000.0, MAX_EXTRAPOLATION_SEC)
	return {"position": position, "yaw": yaw, "velocity": velocity}
