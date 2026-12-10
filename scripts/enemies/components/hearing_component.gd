class_name HearingComponent extends EnemyComponent
# Слух монстра: узел группы "noise_listeners", в который бьёт NoiseBus.
#
# Инварианты: никакого _process и никаких raycast'ов. NoiseBus сам считает
# расстояние, стены (grid_occlusion_cells) и множители — сюда приходит готовое
# событие on_noise_heard(pos, strength, noise_id). Хост (EnemyBase) читает
# has_noise()/consume_noise() из своей state-машины (INVESTIGATE).

var sensitivity: float = 1.0
var ignore_below: float = 0.05
var sniff_time: float = 1.5
var investigate_speed_mult: float = 0.85
var alert_others_radius: float = 6.0

var last_noise_pos: Vector3 = Vector3.ZERO
var last_noise_strength: float = 0.0
var last_noise_id: String = ""
var last_noise_source_peer_id: int = 0
var sniff_left: float = 0.0
var heard_total: int = 0

var _has_noise: bool = false
var _applied: bool = false


func _init() -> void:
	# В группу слушателей попадаем сразу — до _ready() и до первой генерации мира.
	add_to_group(NoiseBus.GROUP)


func _ready() -> void:
	# Node._init() вызывается до присвоения class_name-полей, поэтому группу дублируем
	# здесь: без неё NoiseBus физически не увидит слушателя.
	add_to_group(NoiseBus.GROUP)
	_apply()


func setup(h: EnemyBase) -> void:
	host = h
	_apply()


func apply_config() -> void:
	_applied = true
	var db: Variant = EnemyBase._db()
	if db == null or host == null or host.enemy_id.is_empty():
		return
	var d: Dictionary = db.get_enemy_def(host.enemy_id)
	var hd: Variant = d.get("hearing", {})
	if hd is Dictionary and not (hd as Dictionary).is_empty():
		var h: Dictionary = hd
		sensitivity = float(h.get("sensitivity", sensitivity))
		ignore_below = float(h.get("ignore_below", ignore_below))
		sniff_time = float(h.get("sniff_time", sniff_time))
		investigate_speed_mult = float(h.get("investigate_speed_mult", investigate_speed_mult))
		alert_others_radius = float(h.get("alert_others_radius", alert_others_radius))


func _apply() -> void:
	if _applied:
		return
	# apply_config() НЕ ставит _applied: setup() вызывается из _add_component() до
	# _ready(), когда GameDB ещё может быть не готов. Первое надёжное применение —
	# в _ready() компонента (и повторно его зовёт хост после подстройки).
	apply_config()


# Вызывается NoiseBus напрямую (синхронно, из потока публикации шума).
func on_noise_heard(pos: Vector3, strength: float, noise_id: String, source_peer_id: int = 0) -> void:
	if host == null or not is_instance_valid(host) or not is_inside_tree():
		return
	if host.is_dead():
		return
	var s: float = clampf(strength, 0.0, 2.0)
	if s < ignore_below:
		return
	var dist_new: float = Vector2(pos.x - host.global_position.x, pos.z - host.global_position.z).length()
	var dist_old: float = INF
	if _has_noise:
		dist_old = Vector2(last_noise_pos.x - host.global_position.x,
			last_noise_pos.z - host.global_position.z).length()
	# Новый шум перезаписывает старый только если громче или заметно ближе.
	if not _has_noise or s >= last_noise_strength or dist_new < dist_old - 0.5:
		last_noise_pos = pos
		last_noise_strength = s
		last_noise_id = noise_id
		last_noise_source_peer_id = source_peer_id
		_has_noise = true
		heard_total += 1
		if source_peer_id > 0 and host.perception != null:
			host.perception.prefer_target_peer(source_peer_id, 6.0)
	# Шум во время «принюхивания» продлевает поиск.
	if sniff_left > 0.0:
		sniff_left = maxf(sniff_left, sniff_time * clampf(s, 0.25, 1.0))


func has_noise() -> bool:
	return _has_noise


func consume_noise() -> Vector3:
	_has_noise = false
	return last_noise_pos


func clear() -> void:
	_has_noise = false
	last_noise_strength = 0.0
	last_noise_source_peer_id = 0
	sniff_left = 0.0


func tick_sniff(delta: float) -> void:
	if sniff_left > 0.0:
		sniff_left = maxf(sniff_left - delta, 0.0)


func start_sniff() -> void:
	sniff_left = maxf(sniff_time, 0.1)


func is_sniffing() -> bool:
	return sniff_left > 0.0


func investigate_speed(base_speed: float) -> float:
	return base_speed * maxf(0.1, investigate_speed_mult)
