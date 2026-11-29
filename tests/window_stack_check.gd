extends SceneTree
# Единый стек окон: LIFO-закрытие по Escape, запрет дублей, интеграция с main.tscn.
# Запуск: godot --headless --path <proj> --script res://tests/window_stack_check.gd

var checks: int = 0
var fails: int = 0

const SLOT: String = "__window_stack_test"


class FakeWindow extends Control:
	var closed_calls: int = 0
	func close_window() -> void:
		visible = false
		closed_calls += 1


func ck(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  OK   ", label)
	else:
		fails += 1
		print("  FAIL ", label)


func _initialize() -> void:
	_run()


func _make_item() -> ItemData:
	var it := ItemData.new()
	it.id = "mite_chitin"
	it.display_name = "Хитин клеща"
	it.item_type = ItemData.ItemType.MONSTER_LOOT
	it.max_stack = 5
	it.weight = 0.14
	it.icon_color = Color(0.55, 0.42, 0.28)
	it.short_label = "CHT"
	it.short_description = "Панцирная пластина клеща."
	return it


func _run() -> void:
	await process_frame
	_test_stack_unit()
	await _test_main_integration()
	print("RESULT checks=%d fails=%d" % [checks, fails])
	quit()


# ── 1. Юнит: порядок, дубли, pop ──
func _test_stack_unit() -> void:
	var mgr := WindowStackManager.new()
	var a := FakeWindow.new()
	var b := FakeWindow.new()
	root.add_child(a)
	root.add_child(b)

	ck(not mgr.has_open_windows(), "пустой стек: открытых окон нет")
	ck(not mgr.pop_top_window(), "pop_top_window на пустом стеке возвращает false")

	mgr.register_opened(a)
	mgr.register_opened(b)
	ck(mgr.open_count() == 2, "два окна зарегистрированы (получено %d)" % mgr.open_count())
	mgr.register_opened(a)
	ck(mgr.open_count() == 2, "повторная регистрация того же окна не плодит дубли (%d)" % mgr.open_count())
	ck(a.visible and b.visible, "оба окна видимы после регистрации")

	ck(mgr.pop_top_window(), "pop_top_window закрывает верхнее окно")
	ck(a.closed_calls == 1 and not a.visible, "закрылось именно свежее окно A (close_window вызван)")
	ck(b.closed_calls == 0 and b.visible, "окно B осталось нетронутым")
	ck(mgr.pop_top_window(), "второй pop закрывает следующее окно")
	ck(b.closed_calls == 1, "окно B закрыто вторым pop")
	ck(not mgr.pop_top_window(), "третий pop: окон больше нет (false)")

	# Ручное закрытие (крестик) снимает окно со стека
	mgr.register_opened(a)
	mgr.register_closed(a)
	ck(mgr.open_count() == 0, "register_closed убирает окно со стека")

	# clear_all закрывает всё
	mgr.register_opened(a)
	mgr.register_opened(b)
	mgr.clear_all()
	ck(mgr.open_count() == 0 and not a.visible and not b.visible, "clear_all закрывает все окна")


# ── 2. Интеграция: два окна + Escape в обратном порядке ──
func _test_main_integration() -> void:
	var scene: PackedScene = load("res://scenes/main.tscn")
	if scene == null:
		ck(false, "main.tscn загружается")
		return
	var main: Node = scene.instantiate()
	root.add_child(main)
	for i in range(10):
		await process_frame

	main._on_start_new_game(SLOT)
	var guard: int = 0
	while main._is_transitioning and guard < 600:
		guard += 1
		await process_frame
	ck(not main._is_transitioning, "сессия стартовала (переход завершён)")
	ck(main.window_stack != null, "main.gd создал WindowStackManager")

	var character: Control = main.character_window
	var pause: Control = main.pause_menu

	# Окна осмотра создаются по требованию — на старте их нет
	ck(main.inspect_windows.size() == 0, "на старте окон осмотра нет")

	character.open_window()
	main._open_inspect({"item": _make_item(), "count": 2, "meta": {}})
	ck(main.inspect_windows.size() == 1, "осмотр открыл своё окно (%d)" % main.inspect_windows.size())
	var first: ItemInspectWindowUI = main.inspect_windows[0]
	ck(first.visible, "окно осмотра видимо")
	ck(main.window_stack.open_count() == 2, "два окна в стеке (%d)" % main.window_stack.open_count())

	# Другой предмет — своё окно, первое НЕ закрывается
	var second_item := _make_item()
	second_item.id = "mite_legs"
	second_item.display_name = "Лапа клеща"
	main._open_inspect({"item": second_item, "count": 1, "meta": {}})
	ck(main.inspect_windows.size() == 2, "осмотр нового предмета добавил окно, а не заменил (%d)" % main.inspect_windows.size())
	ck(first.visible, "первое окно осмотра осталось открытым")
	ck(main.window_stack.open_count() == 3, "три окна в стеке (%d)" % main.window_stack.open_count())

	# Тот же предмет — окно переиспользуется, дублей нет
	main._open_inspect({"item": second_item, "count": 4, "meta": {}})
	ck(main.inspect_windows.size() == 2, "повторный осмотр того же предмета не плодит окна (%d)" % main.inspect_windows.size())

	# Escape №1 — закрывается самое свежее окно (осмотр второго предмета)
	main._on_escape_pressed()
	ck(main.inspect_windows.size() == 1, "Escape закрыл свежее окно осмотра (осталось %d)" % main.inspect_windows.size())
	ck(first.visible, "первое окно осмотра не тронуто")
	ck(character.visible, "окно персонажа осталось открытым")
	ck(not pause.visible, "меню паузы не открылось")

	# Escape №2 — закрывается окно осмотра первого предмета
	main._on_escape_pressed()
	ck(main.inspect_windows.size() == 0, "Escape закрыл второе окно осмотра")
	ck(character.visible, "окно персонажа всё ещё открыто")
	ck(not pause.visible, "меню паузы всё ещё не открыто")

	# Escape №3 — закрывается окно персонажа
	main._on_escape_pressed()
	ck(not character.visible, "Escape закрыл окно персонажа")

	# Escape №4 — окон нет, открывается меню паузы/базы
	main._on_escape_pressed()
	ck(pause.visible, "Escape (окон нет) открыл меню паузы/базы")
	ck(paused, "дерево на паузе при открытом меню")

	# Escape №5 — закрывает меню
	main._on_escape_pressed()
	ck(not pause.visible and not paused, "Escape снял меню и паузу")

	main._unload_current_location()
	await process_frame
	main.free()
	if FileAccess.file_exists("user://saves/%s.json" % SLOT):
		DirAccess.remove_absolute("user://saves/%s.json" % SLOT)
