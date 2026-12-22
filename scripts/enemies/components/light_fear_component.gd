class_name LightFearComponent extends EnemyComponent
# Боится фонаря/файеров. Пока враг в CHASE и стоит на свету, копит «экспозицию»;
# набрав exposure_needed — бросает кубик: испугался (scared) или привык (brave_time).

signal scared()

@export var fear_chance: float = 0.5
@export var exposure_needed: float = 0.25
@export var flee_time: float = 4.0
@export var brave_time: float = 8.0
@export var flare_radius: float = 5.0

var _brave_left: float = 0.0
var _exposure: float = 0.0


func make_brave(duration: float = -1.0) -> void:
	_brave_left = brave_time if duration < 0.0 else duration


func _physics_process(delta: float) -> void:
	_brave_left = maxf(_brave_left - delta, 0.0)
	if host == null or host.state != EnemyBase.State.CHASE or _brave_left > 0.0:
		_exposure = 0.0
		return
	var multiplier := _light_fear_mult()
	if multiplier > 0.0:
		_exposure += delta
		if _exposure >= exposure_needed:
			_exposure = 0.0
			if randf() < clampf(fear_chance * multiplier, 0.0, 1.0):
				scared.emit()
			else:
				make_brave()   # не испугался — какое-то время не боится
	else:
		_exposure = maxf(_exposure - delta, 0.0)


func is_lit() -> bool:
	return _light_fear_mult() > 0.0


func _light_fear_mult() -> float:
	var target: Node3D = host.perception.target
	if target == null or not is_instance_valid(target):
		return 0.0
	var center: Vector3 = host.global_position + Vector3(0.0, host.center_offset, 0.0)

	# Фонарь игрока (конус)
	var flash := target.get_node_or_null("Visuals/Flashlight") as SpotLight3D
	if target.has_method("get_light_exposure"):
		if float(target.call("get_light_exposure", center)) > 0.0:
			var multiplier := float(target.call("get_flashlight_fear_mult"))
			if multiplier > 0.0:
				return multiplier
	elif target.has_method("flashlight_exposure"):
		if float(target.call("flashlight_exposure", center, host.world_manager)) > 0.0:
			var multiplier := float(target.call("get_flashlight_fear_mult"))
			if multiplier > 0.0:
				return multiplier
	elif flash != null and flash.visible:
		var to_me: Vector3 = center - flash.global_position
		var d: float = to_me.length()
		if d > 0.1 and d <= flash.spot_range:
			var fwd: Vector3 = -flash.global_transform.basis.z
			if rad_to_deg(fwd.angle_to(to_me)) <= flash.spot_angle:
				if host.world_manager != null and host.world_manager.has_grid_los(flash.global_position, center):
					if target.has_method("get_flashlight_fear_mult"):
						return float(target.call("get_flashlight_fear_mult"))
					return 1.0

	# Файеры рядом
	if host.world_manager:
		for f in host.world_manager.active_flares:
			if is_instance_valid(f) and (f as Node3D).global_position.distance_to(host.global_position) < flare_radius:
				return 1.0
	return 0.0
