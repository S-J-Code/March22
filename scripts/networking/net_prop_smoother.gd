extends Node
## Smoothly interpolates a client-side world-prop replica between host snapshots.
## The host remains authoritative: this node only changes the replica's visual transform.

var _from_pos: Vector3
var _to_pos: Vector3
var _from_rot: Quaternion
var _to_rot: Quaternion
var _duration: float = 0.1
var _elapsed: float = 0.0
var _last_push_ms: int = 0


func push(pos: Vector3, rot: Vector3) -> void:
	var body := get_parent() as Node3D
	if body == null:
		return

	var now: int = Time.get_ticks_msec()
	if _last_push_ms > 0:
		_duration = clampf(float(now - _last_push_ms) / 1000.0, 0.03, 0.12)
	_last_push_ms = now

	_from_pos = body.global_position
	_from_rot = body.global_basis.get_rotation_quaternion()
	_to_pos = pos
	_to_rot = Quaternion.from_euler(rot)
	_elapsed = 0.0
	set_process(true)


func _process(delta: float) -> void:
	var body := get_parent() as Node3D
	if body == null or not is_instance_valid(body):
		set_process(false)
		return

	_elapsed += delta
	var t: float = clampf(_elapsed / maxf(_duration, 0.001), 0.0, 1.0)
	body.global_position = _from_pos.lerp(_to_pos, t)
	body.global_basis = Basis(_from_rot.slerp(_to_rot, t))

	if t >= 1.0:
		set_process(false)
