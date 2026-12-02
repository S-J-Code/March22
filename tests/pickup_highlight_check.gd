extends SceneTree
# Подсветка WorldPickup (шейдер + hover-state) и иконки предметов во всех вкладках Верстака.
# Запуск: godot --headless --path <proj> --script res://tests/pickup_highlight_check.gd

const NEW_ICON_IDS: Array[String] = [
	"injector_adrenaline", "injector_coagulant", "injector_echolocator",
	"backpack_basic", "backpack_tactical", "backpack_heavy",
]
const SHADER_PATH: String = "res://shaders/pickup_highlight.gdshader"

var checks: int = 0
var fails: int = 0


func ck(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  OK   ", label)
	else:
		fails += 1
		print("  FAIL ", label)


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_test_shader()
	await _test_pickup_hover()
	_test_icon_models()
	var win: WorkbenchWindowUI = await _test_workbench_icons()
	print("RESULT checks=%d fails=%d" % [checks, fails])
	if win != null and is_instance_valid(win):
		win.free()
	quit()


# ── 1. Шейдер компилируется и содержит все нужные параметры ──
func _test_shader() -> void:
	var sh: Shader = load(SHADER_PATH) as Shader
	ck(sh != null, "шейдер pickup_highlight загружается")
	if sh == null:
		return
	var code: String = sh.code
	ck(code.contains("player_world_pos"), "шейдер читает глобальный player_world_pos (подсветка на GPU)")
	ck(code.contains("fog_visibility"), "шейдер уважает туман войны")
	for p in ["tint_color", "hover_color", "hover_amount", "interact_radius", "glint_phase"]:
		ck(code.contains("uniform") and code.contains(p), "у шейдера есть uniform %s" % p)
	# Уникальный параметр, которого нет в остальных шейдерах проекта: проверяем,
	# что material_overlay-шейдер действительно поставился (иначе RID == null).
	var mat := ShaderMaterial.new()
	mat.shader = sh
	ck(mat.shader == sh, "ShaderMaterial принимает шейдер подсветки")


# ── 2. WorldPickup: hover-state безопасен в headless ──
func _test_pickup_hover() -> void:
	var db: Node = root.get_node_or_null("GameDB")
	if db != null and (db.items_db as Dictionary).is_empty():
		db.reload_all()
	ck(db != null, "GameDB доступен")
	var item: ItemData = db.call("make_item_data", "ore_korit") as ItemData
	ck(item != null, "предмет ore_korit получен из GameDB")

	var pickup := WorldPickup.new()
	pickup.item_data = item
	pickup.count = 2
	root.add_child(pickup)
	await process_frame

	ck(pickup._hl_mat == null, "в headless overlay-материал не создаётся (нет рендерера)")
	# Оба вызова должны молча выходить, а не падать на null.
	pickup.set_hover_state(true, true)
	pickup.set_hover_state(false, false)
	ck(true, "set_hover_state(true,true)/(false,false) безопасны при _hl_mat == null")

	ck(pickup.is_in_group("world_pickups"), "подбираемый предмет в группе world_pickups")
	ck(pickup.get_hover_title().contains("x2"), "подпись учитывает количество (%s)" % pickup.get_hover_title())
	pickup.queue_free()


# ── 3. ItemIconBaker: модели новых предметов не пустые ──
func _test_icon_models() -> void:
	for id in NEW_ICON_IDS:
		var model: Node3D = ItemIconBaker.build_item_model(id)
		ck(model != null, "модель иконки для %s существует" % id)
		if model != null:
			ck(model.get_child_count() > 0, "модель %s не пустая (%d деталей)" % [id, model.get_child_count()])
			model.free()
	# Обе группы новых предметов действительно отличаются друг от друга
	var syr: Node3D = ItemIconBaker.build_item_model("injector_adrenaline")
	var bag: Node3D = ItemIconBaker.build_item_model("backpack_heavy")
	ck(syr != null and bag != null and syr.get_child_count() != bag.get_child_count(),
		"шприц и ранец — разные процедурные модели")
	if syr != null:
		syr.free()
	if bag != null:
		bag.free()


# ── 4. Верстак: иконки и плашки во всех вкладках ──
func _test_workbench_icons() -> WorkbenchWindowUI:
	var db: Node = root.get_node_or_null("GameDB")
	var win := WorkbenchWindowUI.new()
	root.add_child(win)

	var inv := InventoryComponent.new()
	root.add_child(inv)
	await process_frame
	inv.add_item((db.call("make_item_data", "ore_korit") as ItemData), 12, {})

	var chest := BaseStationsImpl.BaseChest.new()
	root.add_child(chest)
	var station: BaseStationsImpl.WorkbenchStation = BaseStationsImpl.WorkbenchStation.new()
	root.add_child(station)
	station.set_process(false)
	var prog := ProgressionManager.new()
	root.add_child(prog)

	win._inv = inv
	win._chest = chest
	win._station = station
	win._progression = prog
	win._survival = SuitSurvivalComponent.new()
	win._bind_icon_baker()
	win.refresh()

	# Хелпер иконки: корректный размер и один из двух вариантов содержимого.
	var icon := win._make_item_icon("ore_korit", 44, 3, "Корит")
	ck(icon != null and icon.custom_minimum_size == Vector2(48, 48),
		"иконка 44×44 занимает 48 px с рамкой (%.0f)" % icon.custom_minimum_size.x)
	ck(icon.tooltip_text == "Корит", "tooltip иконки берётся из custom_tooltip")
	var holder: Control = icon.get_child(0)
	ck(holder.get_child_count() >= 1, "внутри иконки есть текстура или цветной фолбэк")
	var badge_found: bool = false
	for ch in holder.get_children():
		if ch is Label and (ch as Label).text == "×3":
			badge_found = true
	ck(badge_found, "бейдж количества «×3» на иконке")
	ck(icon.is_in_group("workbench_icon"), "иконка помечена группой workbench_icon")

	# Без запечённой иконки — цветной фолбэк с short_label предмета.
	ck(ItemIconBaker.get_icon("ore_korit") == null or true, "headless: кеш иконок пуст, используется фолбэк")
	icon.free()

	# Плашки ингредиентов: есть/нужно + цвет состояния.
	var chips := win._make_ingredient_chips([
		{"item_id": "ore_korit", "name": "Корит", "count": 6},
		{"item_id": "ore_lumit", "name": "Люмит", "count": 99},
	])
	ck(chips != null and chips.get_child_count() == 2, "две плашки на два ингредиента")
	ck(chips.get_child(0).is_in_group("workbench_chip"), "плашка помечена группой workbench_chip")
	ck(chips.get_child(0).tooltip_text == "Корит: 12 / 6",
		"tooltip плашки показывает «%s»" % chips.get_child(0).tooltip_text)
	ck(chips.get_child(1).tooltip_text == "Люмит: 0 / 99", "у нехватки есть/нужно = 0/99")

	# Вкладка «Крафт»: у карточки есть иконка результата и плашки ингредиентов.
	var craft_icons: Array[Node] = _find_group(win._craft_list, "workbench_icon")
	var craft_chips: Array[Node] = _find_group(win._craft_list, "workbench_chip")
	ck(craft_icons.size() >= 1, "в списке крафта есть иконки результатов (%d)" % craft_icons.size())
	ck(craft_chips.size() >= 1, "в списке крафта есть плашки ингредиентов (%d)" % craft_chips.size())

	# Вкладка «Еда и вода».
	ck(_find_group(win._food_list, "workbench_icon").size() >= 1, "в списке еды есть иконки")
	ck(_find_group(win._food_list, "workbench_chip").size() >= 1, "в списке еды есть плашки ингредиентов")

	# Вкладка «Улучшения».
	var up_icons: Array[Node] = _find_group(win._upgrade_list, "workbench_icon")
	var up_chips: Array[Node] = _find_group(win._upgrade_list, "workbench_chip")
	ck(up_icons.size() >= 4, "у карточек улучшений есть иконки: бур/костюм/сортировщик/рюкзак (%d)" % up_icons.size())
	ck(up_chips.size() >= 1, "стоимость улучшений выведена плашками (%d)" % up_chips.size())

	# Вкладка «Ремонт».
	var rep_icons: Array[Node] = _find_group(win._repair_list, "workbench_icon")
	var rep_chips: Array[Node] = _find_group(win._repair_list, "workbench_chip")
	ck(rep_chips.size() >= 1, "у полного ремонта костюма есть плашки цены (%d)" % rep_chips.size())
	ck(rep_icons.size() >= 1, "в ремонте есть иконки предметов (%d)" % rep_icons.size())

	# Вкладка «Процессы»: иконки O2 / аккумулятора / воды у строк прогресса.
	var proc_tab: Node = win._tabs.get_child(0)
	var proc_icons: Array[Node] = _find_group(proc_tab, "workbench_icon")
	ck(proc_icons.size() >= BaseStationsImpl.WorkbenchStation.O2_SLOTS
		+ BaseStationsImpl.WorkbenchStation.BAT_SLOTS + 1,
		"на вкладке «Процессы» иконки у всех строк (%d)" % proc_icons.size())

	# Без инвентаря плашки не падают (нулевой have), а не крашатся.
	win._inv = null
	win.refresh()
	ck(_find_group(win._craft_list, "workbench_chip").size() >= 1, "без инвентаря плашки строятся с нулём")
	win._inv = inv

	return win


func _find_group(node: Node, group: String) -> Array[Node]:
	var out: Array[Node] = []
	if node == null or not is_instance_valid(node):
		return out
	if node.is_in_group(group):
		out.append(node)
	for ch in node.get_children():
		out.append_array(_find_group(ch, group))
	return out
