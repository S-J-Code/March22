class_name DamageNumber extends Label3D
# Летящие цифры урона в 3D-мире: billboard, обводка, no_depth_test (читается поверх модели).
# Спавнится из EnemyBase._on_damaged(). Безопасен для headless-тестов.

enum Kind { NORMAL, CRIT, BURN, EXPLOSION }

var _vel: Vector3 = Vector3.ZERO
var _age: float = 0.0
var _duration: float = 1.35
var _base_color: Color = Color.WHITE


static func spawn(parent: Node, world_pos: Vector3, amount: float, kind: Kind = Kind.NORMAL) -> DamageNumber:
	if parent == null or amount <= 0.05:
		return null
	var dn := DamageNumber.new()
	dn.setup(world_pos, amount, kind)
	parent.add_child(dn)
	return dn


func setup(world_pos: Vector3, amount: float, kind: Kind = Kind.NORMAL) -> void:
	top_level = true
	position = world_pos + Vector3(randf_range(-0.22, 0.22), 0.78, randf_range(-0.22, 0.22))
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
			_base_color = Color(1.0, 0.88, 0.22)
			font_size = 44
			_duration = 1.70
		Kind.BURN:
			text = "%d" % dmg_int
			_base_color = Color(1.0, 0.45, 0.14)
			font_size = 30
			_duration = 1.15
		Kind.EXPLOSION:
			text = "%d" % dmg_int
			_base_color = Color(1.0, 0.26, 0.22)
			font_size = 46
			_duration = 1.70
		_:
			text = "%d" % dmg_int
			_base_color = Color(0.96, 0.97, 1.0)
			font_size = 36
			_duration = 1.35

	modulate = _base_color
	_vel = Vector3(randf_range(-0.45, 0.45), randf_range(1.4, 1.85), randf_range(-0.45, 0.45))
	scale = Vector3.ONE * 0.45


func _process(delta: float) -> void:
	_age += delta
	if _age >= _duration:
		queue_free()
		return

	position += _vel * delta
	_vel.y = lerpf(_vel.y, 0.15, clampf(delta * 3.2, 0.0, 1.0))
	_vel.x = lerpf(_vel.x, 0.0, clampf(delta * 3.0, 0.0, 1.0))
	_vel.z = lerpf(_vel.z, 0.0, clampf(delta * 3.0, 0.0, 1.0))

	var t: float = _age / _duration
	# Быстрый «выстрел» размера в начале
	var pop: float = lerpf(0.45, 1.0, clampf(t / 0.12, 0.0, 1.0))
	scale = Vector3.ONE * pop

	# Держим 100% видимости 65% времени, затем плавно гасим
	var alpha: float = 1.0
	if t > 0.65:
		alpha = clampf(1.0 - (t - 0.65) / 0.35, 0.0, 1.0)
	modulate = Color(_base_color.r, _base_color.g, _base_color.b, alpha)
	outline_modulate.a = 0.95 * alpha
