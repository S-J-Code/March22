class_name FlyingMovementComponent extends MovementComponent
# Полёт: без гравитации, держит высоту hover_height, лёгкое покачивание.
# Путь строится по той же 2D-сетке, но лава/вода не препятствие.

@export var hover_height: float = 0.7   # согласована с laser_combat_height игрока (0.5)
@export var bob_amplitude: float = 0.08
@export var bob_speed: float = 3.0
@export var vertical_gain: float = 6.0
@export var max_vertical_speed: float = 4.0

var _t: float = 0.0
var _phase: float = 0.0


func _init() -> void:
	can_cross_liquids = true


func setup(h: EnemyBase) -> void:
	super(h)
	host.motion_mode = CharacterBody3D.MOTION_MODE_FLOATING
	_phase = randf() * TAU


func _move(desired: Vector3, delta: float) -> void:
	_t += delta
	var target_y: float = hover_height + sin(_t * bob_speed + _phase) * bob_amplitude
	var vy: float = clampf((target_y - host.global_position.y) * vertical_gain,
			-max_vertical_speed, max_vertical_speed)
	host.velocity = Vector3(desired.x + knockback.x, vy, desired.z + knockback.z)
	host.move_and_slide()
	_decay_knockback(delta)
