class_name WindowStackManager extends RefCounted
# Управляет открытыми окнами (LIFO): не даёт плодить дубли одного окна
# и закрывает окна по Escape строго в обратном порядке открытия.

var _open_order: Array[Control] = []  # [0] = самое старое, [last] = самое свежее
var _placement_serial: int = 0
var _pending_placement: Dictionary = {}


func register_opened(win: Control) -> void:
	if win == null or not is_instance_valid(win):
		return
	# Убираем старую запись того же окна и кладём в конец (теперь оно самое верхнее)
	var already_registered: bool = _open_order.has(win)
	_open_order.erase(win)
	_open_order.append(win)
	win.visible = true
	win.move_to_front()
	_restack_all()
	if not already_registered and win is DraggableWindow:
		_placement_serial += 1
		_pending_placement[win.get_instance_id()] = _placement_serial
		_place_after_layout(weakref(win), _placement_serial)


# Raise the window that actually owns the hovered control (including buttons,
# slots and nested containers). This is not reopening: no placement or open signal.
func raise_from_control(control: Control) -> void:
	_prune_invalid()
	var node: Node = control
	while is_instance_valid(node):
		if node is Control and _open_order.has(node):
			var win := node as Control
			if win.is_visible_in_tree() and _open_order.back() != win:
				_open_order.erase(win)
				_open_order.append(win)
				win.move_to_front()
			return
		node = node.get_parent()


func register_closed(win: Control) -> void:
	if win == null:
		return
	_open_order.erase(win)
	if is_instance_valid(win):
		_pending_placement.erase(win.get_instance_id())
		win.visible = false
	_restack_all()


func has_open_windows() -> bool:
	_prune_invalid()
	return not _open_order.is_empty()


func open_count() -> int:
	_prune_invalid()
	return _open_order.size()


# Закрывает окно переднего плана (последнее открытое или активированное).
func pop_top_window() -> bool:
	_prune_invalid()
	while not _open_order.is_empty():
		var top: Control = _open_order.pop_back()
		if is_instance_valid(top) and top.visible:
			if top.has_method("close_window"):
				top.call("close_window")
			else:
				top.visible = false
			_restack_all()
			return true
	return false


func clear_all() -> void:
	_prune_invalid()
	for win in _open_order:
		if is_instance_valid(win):
			if win.has_method("close_window"):
				win.call("close_window")
			else:
				win.visible = false
	_open_order.clear()
	_pending_placement.clear()

func _place_after_layout(ref: WeakRef, serial: int) -> void:
	var win: Control = ref.get_ref() as Control
	if not is_instance_valid(win) or not win.is_inside_tree():
		return
	var tree: SceneTree = win.get_tree()
	await tree.process_frame
	await tree.process_frame
	win = ref.get_ref() as Control
	if not is_instance_valid(win):
		return
	var id: int = win.get_instance_id()
	if _pending_placement.get(id, -1) != serial:
		return
	_pending_placement.erase(id)
	if not win.visible or not win.is_inside_tree() or not _open_order.has(win):
		return
	var occupied: Array[Rect2] = []
	for other in _open_order:
		if other == win:
			break
		if is_instance_valid(other) and other.visible:
			occupied.append(other.get_global_rect())
	var bounds: Vector2 = win.get_viewport_rect().size
	var extent: Vector2 = win.size
	var preferred: Vector2 = win.global_position
	var point: Vector2 = _find_free_position(preferred, extent, bounds, occupied)
	(win as DraggableWindow).place_at(point)

func _find_free_position(preferred: Vector2, extent: Vector2, bounds: Vector2, occupied: Array[Rect2]) -> Vector2:
	var limit: Vector2 = (bounds - extent).max(Vector2.ZERO)
	var origin: Vector2 = preferred.clamp(Vector2.ZERO, limit)
	if _position_is_free(origin, extent, occupied):
		return origin
	# Проверяем границы занятых окон и экрана. При нехватке места оставляем исходную позицию.
	var xs: Array[float] = [origin.x, 0.0, limit.x]
	var ys: Array[float] = [origin.y, 0.0, limit.y]
	for rect in occupied:
		xs.append(clampf(rect.end.x + 8.0, 0.0, limit.x))
		xs.append(clampf(rect.position.x - extent.x - 8.0, 0.0, limit.x))
		ys.append(clampf(rect.end.y + 8.0, 0.0, limit.y))
		ys.append(clampf(rect.position.y - extent.y - 8.0, 0.0, limit.y))
	var best: Vector2 = origin
	var distance: float = INF
	for x in xs:
		for y in ys:
			var candidate := Vector2(x, y)
			var score: float = candidate.distance_squared_to(origin)
			if score < distance and _position_is_free(candidate, extent, occupied):
				best = candidate
				distance = score
	return best

func _position_is_free(point: Vector2, extent: Vector2, occupied: Array[Rect2]) -> bool:
	var candidate := Rect2(point, extent)
	for rect in occupied:
		if candidate.intersects(rect):
			return false
	return true


func _restack_all() -> void:
	_prune_invalid()
	for win in _open_order:
		if is_instance_valid(win) and win.visible:
			win.move_to_front()


func _prune_invalid() -> void:
	var alive: Array[Control] = []
	for win in _open_order:
		if is_instance_valid(win) and win.visible:
			alive.append(win)
	_open_order = alive
