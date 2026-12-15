extends SceneTree
const Budget = preload("res://scripts/networking/net_guest_motion_budget.gd")
const Buffer = preload("res://scripts/networking/net_motion_buffer.gd")


func _initialize() -> void:
	var ok: bool = _check_stream(50, Vector3.ZERO) and _check_stream(83, Vector3.RIGHT) and _check_budget()
	print("T-37 motion simulation: ", "PASS" if ok else "FAIL")
	quit(0 if ok else 1)


func _check_stream(period: int, extrapolation_velocity: Vector3) -> bool:
	var buffer := Buffer.new()
	var previous_x: float = -1.0
	var arrivals: Dictionary = {}
	var dropped: int = 0
	for index in range(100):
		if index % 20 == 10:
			dropped += 1
			continue
		var stamp: int = index * period
		# One way: 50 ms, jitter spanning 30 ms peak-to-peak.
		arrivals[stamp + 50 + (index * 19) % 31 - 15] = stamp
	for now in range(100 * period + 400):
		if arrivals.has(now):
			var stamp: int = arrivals[now]
			if not buffer.push(stamp, now, Vector3.RIGHT * (stamp / 1000.0), 0.0, extrapolation_velocity):
				return false
		if now % 16 != 0:
			continue
		var pose: Dictionary = buffer.sample(now)
		if pose.is_empty():
			continue
		var x: float = pose["position"].x
		if x < previous_x - 0.0001 or x - previous_x > 0.05 and previous_x >= 0:
			return false
		previous_x = x
	var last_x: float = ((99 * period) / 1000.0) + extrapolation_velocity.x * Buffer.MAX_EXTRAPOLATION_SEC
	if dropped != 5 or absf(previous_x - last_x) > 0.001:
		return false
	if buffer.push(98 * period, 100 * period + 400, Vector3.ZERO, 0.0, Vector3.ZERO):
		return false
	buffer.clear()
	return buffer.is_empty()


func _check_budget() -> bool:
	var budget := Budget.new(Vector3.ZERO, 0)
	for index in range(1, 31):
		# Sprint and falling after jitter or one missed update.
		if index % 10 == 0:
			continue
		if not budget.accept(Vector3(index * 0.5, index * -2.0, 0.0), index * 50):
			return false
	if budget.accept(Vector3(500.0, 0.0, 0.0), 1500):
		return false
	budget = Budget.new(Vector3.ZERO, 0)
	for index in range(1, 201):
		# 20 m/s in tiny increments must exhaust the burst allowance.
		if not budget.accept(Vector3(index * 0.2, 0.0, 0.0), index * 10):
			return true
	return false
