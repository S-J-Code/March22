class_name DamageNumber extends Label3D
# Летящие цифры урона в 3D-мире: billboard, обводка, no_depth_test (читается поверх модели).
# Спавнится одной строкой из EnemyBase._on_damaged(). Безопасен для headless-тестов.

enum Kind { NORMAL, CRIT, BURN, EXPLOSION }

var _vel: Vector3 = Vector3.ZERO
var _age: float = 0.0
var _duration: float = 0.75


static func spawn(parent: Node, world_pos: Vector3, amount: float, kind: Kind = Kind.NORMAL) -> DamageNumber:
	if parent == null or amount <= 0.05:
		return null
	var dn := DamageNumber.new()
	dn.setup(world_pos, amount, kind)
	parent.add_child(dn)
	return dn


func setup(world_pos: Vector3, amount: float, kind: Kind = Kind.NORMAL) -> void:
	top_level = true
	position = world_pos + Vector3(randf_range(-0.22, 0.22), 0.75, randf_range(-0.22, 0.22))
	billboard = BaseMaterial3D.BILLBOARD_ENABLED
	no_depth_test = true
	render_priority = 20
	pixel_size = 0.0125
	outline_size = 6
	outline_modulate = Color(0.04, 0.04, 0.06, 0.95)

	var dmg_int: int = maxi(1, roundi(amount))
	match kind:
		Kind.CRIT:
			text = "%d!" % dmg_int
			modulate = Color(1.0, 0.88, 0.22)
			font_size = 42
			_duration = 0.95
		Kind.BURN:
			text = "%d" % dmg_int
			modulate = Color(1.0, 0.45, 0.14)
			font_size = 28
			_duration = 0.65
		Kind.EXPLOSION:
			text = "%d" % dmg_int
			modulate = Color(1.0, 0.26, 0.22)
			font_size = 44
			_duration = 0.95
		_:
			text = "%d" % dmg_int
			modulate = Color(0.96, 0.97, 1.0)
			font_size = 34
			_duration = 0.75

	_vel = Vector3(randf_range(-0.65, 0.65), randf_range(2.1, 2.7), randf_range(-0.65, 0.65))
	scale = Vector3.ONE * 0.45


func get_lifetime() -> float:
	return _duration


func _process(delta: float) -> void:
	_age += delta
	if _age >= _duration:
		queue_free()
		return

	var t: float = _age / _duration
	position += _vel * delta
	_vel.y = lerpf(_vel.y, 0.2, clampf(4.5 * delta, 0.0, 1.0))

	# Пружинистый «поп» в начале и плавное исчезновение во второй половине
	var pop: float = lerpf(0.45, 1.18, clampf(t / 0.16, 0.0, 1.0)) if t < 0.16 else lerpf(1.18, 0.95, (t - 0.16) / 0.84)
	scale = Vector3.ONE * pop

	var alpha: float = 1.0 if t < 0.55 else clampf(1.0 - (t - 0.55) / 0.45, 0.0, 1.0)
	modulate.a = alpha
	outline_modulate.a = alpha * 0.95
