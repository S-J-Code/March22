class_name FlyingMovementComponent extends MovementComponent
# Полёт: без гравитации, держит высоту hover_height, лёгкое покачивание.
# Путь строится по той же 2D-сетке, но лава/вода не препятствие.

@export var hover_height: float = 0.7   # согласована с laser_combat_height игрока (0.5)
@export var bob_amplitude: float = 0.08
@export var bob_speed: float = 3.0
@export var vertical_gain: float = 6.0
@export var max_vertical_speed: float = 4.0
var height_offset: float = 0.0   # смещение высоты от состояния (пикирование нетопыря)

var _t: float = 0.0
var _phase: float = 0.0


func _init() -> void:
	can_cross_liquids = true


func setup(h: EnemyBase) -> void:
	super(h)
	host.motion_mode = CharacterBody3D.MOTION_MODE_FLOATING
	_phase = randf() * TAU


func _move(desired: Vector3, delta: float) -> void:
	# Вдали от всех живых игроков можно пропустить удержание высоты.
	if host != null and host.perception != null and not host.perception.nearby_player and host.state == EnemyBase.State.IDLE \
			and desired.length_squared() < 0.0001 and knockback.is_zero_approx():
		host.velocity = Vector3.ZERO
		return
	_t += delta
	# Высота полёта считается от рельефа пола под мобом, а не от плоского y = 0.
	var base_y: float = 0.0
	if host != null and host.get("world_manager") != null:
		var wm: Variant = host.get("world_manager")
		if wm != null and wm.has_method("get_floor_height_at"):
			base_y = float(wm.call("get_floor_height_at", host.global_position))
	var target_y: float = base_y + maxf(hover_height + height_offset, 0.35) + sin(_t * bob_speed + _phase) * bob_amplitude
	var vy: float = clampf((target_y - host.global_position.y) * vertical_gain,
			-max_vertical_speed, max_vertical_speed)
	host.velocity = Vector3(desired.x + knockback.x, vy, desired.z + knockback.z)
	host.move_and_slide()
	_decay_knockback(delta)
