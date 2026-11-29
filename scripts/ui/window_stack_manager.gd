class_name WindowStackManager extends RefCounted
# Управляет открытыми окнами (LIFO): не даёт плодить дубли одного окна
# и закрывает окна по Escape строго в обратном порядке открытия.

var _open_order: Array[Control] = []  # [0] = самое старое, [last] = самое свежее


func register_opened(win: Control) -> void:
	if win == null or not is_instance_valid(win):
		return
	# Убираем старую запись того же окна и кладём в конец (теперь оно самое верхнее)
	_open_order.erase(win)
	_open_order.append(win)
	win.visible = true
	win.move_to_front()
	_restack_all()


func register_closed(win: Control) -> void:
	if win == null:
		return
	_open_order.erase(win)
	if is_instance_valid(win):
		win.visible = false
	_restack_all()


func has_open_windows() -> bool:
	_prune_invalid()
	return not _open_order.is_empty()


func open_count() -> int:
	_prune_invalid()
	return _open_order.size()


# Закрывает самое свежее окно. true — окно было закрыто, false — открытых нет.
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
