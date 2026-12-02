extends SceneTree
# Вёрстка окна верстака: вкладка «Заправка и зарядка» с двумя блоками
# (O2 + аккумуляторы), слоты аккумуляторов убраны с вкладки «Процессы».

var checks: int = 0
var fails: int = 0


func ck(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  OK   ", label)
	else:
		fails += 1
		print("  FAIL ", label)


func _has_descendant(node: Node, target: Node) -> bool:
	if node == target:
		return true
	for ch in node.get_children():
		if _has_descendant(ch, target):
			return true
	return false


func _initialize() -> void:
	var win := WorkbenchWindowUI.new()
	root.add_child(win)

	ck(win._tabs != null and win._tabs.get_tab_count() == 6, "в окне 6 вкладок")
	ck(win._tabs.get_tab_title(3) == "Заправка и зарядка",
		"вкладка 4 называется «Заправка и зарядка», got «%s»" % win._tabs.get_tab_title(3))

	# Блок O2: 2 слота баллонов + слот ускорителя.
	ck(win._o2_slot_uis.size() == 2, "в блоке O2 два слота баллонов")
	ck(win._boost_slot_ui != null and win._boost_slot_ui.slot_index == BaseStationsImpl.WorkbenchStation.BOOST_SLOT_IDX,
		"слот руды-ускорителя O2 на месте")

	# Блок аккумуляторов: 2 слота + слот Люмита с подписью.
	ck(win._bat_slot_uis.size() == 2, "в блоке зарядки два слота аккумуляторов")
	ck(win._bat_slot_uis[0].slot_index == BaseStationsImpl.WorkbenchStation.BAT_SLOTS_START
		and win._bat_slot_uis[1].slot_index == BaseStationsImpl.WorkbenchStation.BAT_SLOTS_START + 1,
		"слоты аккумуляторов используют индексы станции 8 и 9")
	ck(win._bat_boost_slot_ui != null
		and win._bat_boost_slot_ui.slot_index == BaseStationsImpl.WorkbenchStation.BAT_BOOST_IDX,
		"слот Люмита использует индекс станции 10")

	# Обе колонки лежат на вкладке «Заправка и зарядка».
	var o2_tab: Node = win._tabs.get_child(3)
	ck(_has_descendant(o2_tab, win._o2_slot_uis[0]) and _has_descendant(o2_tab, win._o2_slot_uis[1]),
		"слоты баллонов находятся на вкладке «Заправка и зарядка»")
	ck(_has_descendant(o2_tab, win._bat_slot_uis[0]) and _has_descendant(o2_tab, win._bat_boost_slot_ui),
		"слоты аккумуляторов и Люмита находятся на вкладке «Заправка и зарядка»")

	# На вкладке «Процессы» — только прогресс-бары и выходной лоток.
	var proc_tab: Node = win._tabs.get_child(0)
	ck(win._proc_o2_rows.size() == BaseStationsImpl.WorkbenchStation.O2_SLOTS,
		"на вкладке «Процессы» есть строки баллонов")
	ck(win._proc_bat_rows.size() == BaseStationsImpl.WorkbenchStation.BAT_SLOTS,
		"на вкладке «Процессы» есть строки аккумуляторов")
	ck(not _has_descendant(proc_tab, win._bat_slot_uis[0])
		and not _has_descendant(proc_tab, win._bat_boost_slot_ui),
		"слотов аккумуляторов на вкладке «Процессы» нет")
	ck(_has_descendant(proc_tab, win._out_slot_uis[0]), "выходной лоток остался на вкладке «Процессы»")

	win.free()
	print("RESULT checks=%d fails=%d" % [checks, fails])
	quit()
