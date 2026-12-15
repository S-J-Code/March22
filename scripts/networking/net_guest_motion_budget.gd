extends RefCounted
## Receive-time movement budget. Bursts absorb jitter without granting a new tolerance per packet.

# Sprint, water current and slope movement can combine. Falling is capped at 40 m/s.
const HORIZONTAL_SPEED: float = 15.0
const VERTICAL_SPEED: float = 45.0
const BURST_SECONDS: float = 0.30

var _position: Vector3
var _received: int
var _horizontal_credit: float = HORIZONTAL_SPEED * BURST_SECONDS
var _vertical_credit: float = VERTICAL_SPEED * BURST_SECONDS


func _init(position: Vector3, received: int) -> void:
	_position = position
	_received = received


func accept(position: Vector3, received: int) -> bool:
	var elapsed: float = maxf(received - _received, 0) / 1000.0
	var horizontal_credit: float = minf(_horizontal_credit + elapsed * HORIZONTAL_SPEED, HORIZONTAL_SPEED * BURST_SECONDS)
	var vertical_credit: float = minf(_vertical_credit + elapsed * VERTICAL_SPEED, VERTICAL_SPEED * BURST_SECONDS)
	var offset: Vector3 = position - _position
	var horizontal: float = Vector2(offset.x, offset.z).length()
	var vertical: float = absf(offset.y)
	if horizontal > horizontal_credit or vertical > vertical_credit:
		return false
	_position = position
	_received = received
	_horizontal_credit = horizontal_credit - horizontal
	_vertical_credit = vertical_credit - vertical
	return true
