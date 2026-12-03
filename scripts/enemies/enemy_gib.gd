class_name EnemyGib extends RigidBody3D
# Оторванная конечность / ошмёток моба. Не мешает ходьбе и выборке лута
# (collision_layer = 0), отскакивает только от стен и пола (mask = 1|2),
# оставляет кляксу при первом касании и сам себя убирает.

const MAX_ACTIVE_GIBS: int = 24
const SETTLE_TIME: float = 3.5
const DESPAWN_TIME: float = 28.0
const SHRINK_TIME: float = 2.0

static var _active_gibs: Array[EnemyGib] = []

var gore_spec: Dictionary = {}
var _age: float = 0.0
var _bounced_once: bool = false
var _shrinking: bool = false
var _shrink_t: float = 0.0


static func register_gib(gib: EnemyGib) -> void:
	_prune_dead()
	while _active_gibs.size() >= MAX_ACTIVE_GIBS:
		var old: EnemyGib = _active_gibs.pop_front()
		if is_instance_valid(old):
			old.queue_free()
	if is_instance_valid(gib):
		_active_gibs.append(gib)


# Ручной проход вместо Array.filter(): filter() с типизированным аргументом
# лямбды падает на уже освобождённом объекте (<Freed Object>) и возвращает
# нетипизированный Array, который нельзя присвоить в Array[EnemyGib].
static func _prune_dead() -> void:
	var alive: Array[EnemyGib] = []
	for g in _active_gibs:
		if is_instance_valid(g):
			alive.append(g)
	_active_gibs = alive


func _ready() -> void:
	collision_layer = 0
	collision_mask = 3
	mass = 0.35
	linear_damp = 0.9
	angular_damp = 1.2
	# Отдельные части задают свою физику через меты (лоскуты ткани планируют,
	# тяжёлые части камнем вниз): читаем до первого кадра, когда копия уже в дереве.
	if has_meta("gib_gravity_scale"):
		gravity_scale = float(get_meta("gib_gravity_scale"))
	if has_meta("gib_linear_damp"):
		linear_damp = float(get_meta("gib_linear_damp"))
	contact_monitor = true
	max_contacts_reported = 2

	var shape := CollisionShape3D.new()
	var sph := SphereShape3D.new()
	sph.radius = 0.09
	shape.shape = sph
	add_child(shape)

	_disable_shadows(self)
	body_entered.connect(_on_body_entered)


func _disable_shadows(node: Node) -> void:
	if node is GeometryInstance3D:
		(node as GeometryInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for ch in node.get_children():
		_disable_shadows(ch)


func _on_body_entered(_body: Node) -> void:
	if _bounced_once:
		return
	_bounced_once = true
	var parent_node: Node = get_parent()
	if parent_node != null and not gore_spec.is_empty():
		GoreFX.spawn_splat_decal(parent_node, global_position, gore_spec, randf_range(0.32, 0.52))
	if SoundManager.instance != null:
		if has_meta("gib_metal_sound"):
			# Шлем диггера: звонкий стук о камень, тише кляксы.
			if SoundManager.instance.has_sound("pickaxe_clang"):
				SoundManager.instance.play_3d("pickaxe_clang", global_position, -14.0, 0.22, 200)
		else:
			SoundManager.instance.play_3d("pickaxe_hit_flesh", global_position, -12.0, 0.25, 180)


func _process(delta: float) -> void:
	_age += delta
	if not _shrinking and _age >= SETTLE_TIME and linear_velocity.length() < 0.15:
		freeze = true
	if not _shrinking and _age >= DESPAWN_TIME:
		_shrinking = true
	if _shrinking:
		_shrink_t += delta
		var k: float = clampf(_shrink_t / SHRINK_TIME, 0.0, 1.0)
		scale = Vector3.ONE * maxf(0.01, 1.0 - k)
		if k >= 1.0:
			queue_free()
