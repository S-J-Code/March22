extends SceneTree
# Проверка базы и UI: крафт на верстаке (ресурсы из рюкзака и сундука), ремонт костюма,
# база знаний, меню паузы по Escape и карточки главного меню.

const CD = preload("res://scripts/world/chunk_data.gd")
const OC = preload("res://scripts/inventory/ore_catalog.gd")
const INV = preload("res://scripts/inventory/inventory_component.gd")

var main: Node = null
var t: int = 0
var checks: int = 0
var fails: int = 0
var phase: String = ""
var started_ms: int = 0
var breach_signal_last: int = -1

const TEST_SLOT: String = "__ui_test"


func ck(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  OK   ", label)
	else:
		fails += 1
		print("  FAIL ", label)


func _loot(id: String, name: String) -> ItemData:
	return INV.make_loot_item(id, name, "TST", Color(0.6, 0.6, 0.6), 0.2, "", "", "")


func _recipe(rid: String) -> Dictionary:
	for r in CraftRecipes.get_all_recipes():
		if str(r["id"]) == rid:
			return r
	return {}


func _count_in(inv, item_id: String) -> int:
	return CraftRecipes.count_item_available(item_id, inv, null)


func _initialize() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	started_ms = Time.get_ticks_msec()


func _physics_process(_delta: float) -> bool:
	t += 1
	if t < 5:
		return false

	if t == 5:
		main.save_manager.create_new_game(TEST_SLOT, 909001)
		main.save_menu.visible = false
		main._enter_level_session(0)
		phase = "base"
		return false

	if main._is_transitioning:
		return false

	if phase == "base" and main.current_level == 0 and main.base_world != null:
		phase = "base_done"
		var inv = main.player.inventory
		var chest = main.base_world.chest
		# Верстак стоит в стартовом Хабе; если его нет — ставим вручную.
		if main.base_world.workbench == null:
			main.base_world.spawn_built_entry({"bp_id": "bp_workbench", "x": -3.4, "z": -5.2, "rot_steps": 0})
		var wb = main.base_world.workbench

		# ── A. Реестр рецептов ──
		var recs: Array = CraftRecipes.get_all_recipes()
		ck(not recs.is_empty(), "реестр рецептов загружен")
		var ids_ok: bool = true
		for r in recs:
			if str(r.get("id", "")).is_empty() or (r.get("ingredients", []) as Array).is_empty() or not (r.get("make_item") is Callable):
				ids_ok = false
		ck(ids_ok, "у каждого рецепта есть id, ингредиенты и фабрика предмета")
		var made: ItemData = (_recipe("craft_flares")["make_item"] as Callable).call()
		ck(made != null and made.id == "flare" and made.item_type == ItemData.ItemType.FLARE, "фабрика рецепта отдаёт ItemData")

		# ── B. Ресурсы из рюкзака И из сундука ──
		ck(wb != null, "верстак стоит на базе")
		ck(main.workbench_window != null, "окно верстака создано")
		wb.interact(main.player)
		ck(main.workbench_window.visible, "ЛКМ по верстаку открывает окно крафта")
		ck(main.character_window.visible, "вместе с верстаком открылось окно персонажа")

		# кладём: 2 Вязника в рюкзак, 1 Вязник + хитин + перепонка в сундук
		inv.add_item(OC.make_ore_item(CD.MaterialType.ORE_VYAZNIK), 2, {})
		chest._add_to_chest(OC.make_ore_item(CD.MaterialType.ORE_VYAZNIK), 1, {})
		chest._add_to_chest(_loot("mite_chitin", "Хитин клеща"), 1, {})
		chest._add_to_chest(_loot("bat_wing", "Перепонка крыла"), 1, {})

		ck(CraftRecipes.count_item_available("ore_vyaznik", inv, chest) == 3, "крафт видит ресурсы в рюкзаке и сундуке (3 Вязника)")
		ck(CraftRecipes.count_item_available("ore_vyaznik", inv, null) == 2, "в рюкзаке 2 Вязника")
		ck(CraftRecipes.count_item_available("ore_vyaznik", null, chest) == 1, "в сундуке 1 Вязник")

		# ── C. Крафт заплаток ──
		var patch_rec := _recipe("craft_patch")
		var patches_before: int = _count_in(inv, "patch_kit")
		main.workbench_window._craft_recipe(patch_rec)
		var patches: int = _count_in(inv, "patch_kit") - patches_before
		ck(patches == 2, "скрафчено 2 заплатки (got %d)" % patches)
		ck(CraftRecipes.count_item_available("ore_vyaznik", inv, chest) == 1, "вязник списан: рюкзак в первую очередь")
		ck(CraftRecipes.count_item_available("ore_vyaznik", inv, null) == 0, "из рюкзака вязник ушёл полностью")
		ck(CraftRecipes.count_item_available("ore_vyaznik", null, chest) == 1, "вязник в сундуке не тронут (нужно было 2, взяли 2 из рюкзака)")
		ck(CraftRecipes.count_item_available("mite_chitin", inv, chest) == 0, "хитин израсходован")
		ck(CraftRecipes.count_item_available("bat_wing", inv, chest) == 1, "перепонка осталась после крафта заплаток")

		# ── C2. Жаркое из клеща (категория «Еда и вода») ──
		chest._add_to_chest(_loot("mite_meat", "Мясо клеща"), 2, {})
		chest._add_to_chest(_loot("mite_legs", "Лапки клеща"), 1, {})
		var meals_before: int = _count_in(inv, "meal_mite")
		main.workbench_window._craft_recipe(_recipe("craft_meal_mite"))
		ck(_count_in(inv, "meal_mite") - meals_before == 1, "жаркое из клеща скрафчено (×1)")
		ck(CraftRecipes.count_item_available("mite_meat", inv, chest) == 0, "мясо клеща израсходовано")

		# ── D. Недостаточно ресурсов: ничего не списывается ──
		var canister_rec := _recipe("craft_ore_canister")
		var can_before: int = _count_in(inv, "ore_canister")
		main.workbench_window._craft_recipe(canister_rec)
		ck(CraftRecipes.count_item_available("ore_korit", inv, chest) == 0, "без Корита канистра не крафтится")
		ck(_count_in(inv, "ore_canister") == can_before, "лишняя канистра не появилась в рюкзаке")
		ck(main.workbench_window._status_lbl.text.contains("Недостаточно"), "верстак сообщает о нехватке ресурсов")

		# ── E. Пошаговый ремонт костюма (по 25% за нажатие) ──
		var surv = main.player.survival
		surv.integrity = 41.0
		surv.breaches = 3
		surv.breaches_changed.connect(func(count: int) -> void: breach_signal_last = count)

		# Очистить сундук от остатков предыдущих тестов (вязник от крафта заплаток)
		for i in range(chest.slots.size()):
			chest.slots[i] = {"item": null, "count": 0, "meta": {}}
		chest.loot_changed.emit()
		chest._update_label()

		# 1-е нажатие: 41% → 66%, тратим 2/1/1
		chest._add_to_chest(OC.make_ore_item(CD.MaterialType.ORE_KORIT), 2, {})
		chest._add_to_chest(_loot("mite_chitin", "Хитин клеща"), 1, {})
		chest._add_to_chest(OC.make_ore_item(CD.MaterialType.ORE_VYAZNIK), 1, {})
		main.workbench_window._on_repair_suit()
		ck(is_equal_approx(surv.integrity, 66.0), "1 шаг: 41% → 66%")
		ck(surv.breaches == 3, "платный ремонт сохраняет пробоины")
		main.workbench_window._on_seal_breaches()
		ck(surv.breaches == 0 and is_equal_approx(surv.integrity, 66.0), "бесплатная герметизация")
		ck(breach_signal_last == 0, "breaches_changed эмит")

		# 2-е нажатие: 66% → 91%
		chest._add_to_chest(OC.make_ore_item(CD.MaterialType.ORE_KORIT), 2, {})
		chest._add_to_chest(_loot("mite_chitin", "Хитин клеща"), 1, {})
		chest._add_to_chest(OC.make_ore_item(CD.MaterialType.ORE_VYAZNIK), 1, {})
		main.workbench_window._on_repair_suit()
		ck(is_equal_approx(surv.integrity, 91.0), "2 шаг: 66% → 91%")

		# 3-е нажатие: 91% → 100% (предел)
		chest._add_to_chest(OC.make_ore_item(CD.MaterialType.ORE_KORIT), 2, {})
		chest._add_to_chest(_loot("mite_chitin", "Хитин клеща"), 1, {})
		chest._add_to_chest(OC.make_ore_item(CD.MaterialType.ORE_VYAZNIK), 1, {})
		main.workbench_window._on_repair_suit()
		ck(is_equal_approx(surv.integrity, surv.max_integrity), "3 шаг: 91% → 100%")

		# Ресурсы израсходованы (6/3/3 всего)
		ck(CraftRecipes.count_item_available("ore_korit", inv, chest) == 0, "Корит израсходовано")
		ck(CraftRecipes.count_item_available("mite_chitin", inv, chest) == 0, "Хитин израсходован")
		ck(CraftRecipes.count_item_available("ore_vyaznik", inv, chest) == 0, "Вязник израсходован")

		# ── F. База знаний ──
		var codex = main.codex_window
		ck(codex != null, "окно базы знаний создано")
		codex.open_codex()
		ck(codex.visible, "база знаний открывается")
		ck(codex._tabs.get_tab_count() == 2, "в базе знаний 2 вкладки")
		var ores_scroll: Control = codex._tabs.get_child(0)
		var ores_box: Control = ores_scroll.get_child(0)
		ck(ores_box.get_child_count() == 9, "во вкладке руд 9 записей (got %d)" % ores_box.get_child_count())
		var first_card: Control = ores_box.get_child(0)
		var card_txt: String = ""
		for ch in first_card.get_child(0).get_children():
			card_txt += (ch as Label).text + " | "
		ck(card_txt.contains("Люмит") and card_txt.contains("Где искать") and card_txt.contains("Применение"),
			"карточка руды содержит название, место и применение")
		var bio_scroll: Control = codex._tabs.get_child(1)
		var bio_txt: String = (bio_scroll.get_child(0).get_child(0) as Label).text
		ck(bio_txt.contains("5 ПОДЗЕМНЫХ УРОВНЕЙ") and bio_txt.contains("РАДИАЛЬНЫЕ КОЛЬЦА"), "вкладка уровней описывает 5 уровней и 3 кольца")
		ck(bio_txt.contains("Сингулит"), "вкладка уровней упоминает эндгейм-руду")

		# ── G. Пауза по Escape ──
		ck(main.pause_input != null, "роутер Escape создан")
		codex.close_codex()
		ck(not codex.visible, "база знаний закрыта перед проверкой паузы")

		# Окна, открытые в разделе B (верстак + персонаж), теперь живут в стеке:
		# Escape закрывает их строго по одному до того, как показать меню паузы.
		var open_before: int = main.window_stack.open_count()
		ck(open_before == 2, "в стеке 2 окна после крафта: персонаж и верстак (got %d)" % open_before)
		main._on_escape_pressed()
		ck(main.window_stack.open_count() == open_before - 1, "Escape закрыл верхнее окно, а не открыл паузу")
		ck(not paused and not main.pause_menu.visible, "пока открыты окна, меню паузы не появляется")
		main.window_stack.clear_all()
		ck(not main.window_stack.has_open_windows() and not main.workbench_window.visible, "стек окон очищен перед проверкой паузы")

		main._on_escape_pressed()
		ck(paused, "Escape ставит игру на паузу")
		ck(main.pause_menu.visible, "меню паузы открылось")
		ck(main.pause_menu._title_lbl.text == "МЕНЮ БАЗЫ", "на базе пауза подписана как меню базы (%s)" % main.pause_menu._title_lbl.text)
		ck(main.pause_menu._save_exit_btn.visible, "на базе доступен выход в главное меню")

		codex.open_codex()
		main._on_escape_pressed()
		ck(not codex.visible, "Escape закрывает базу знаний, а не снимает паузу")
		ck(paused, "после закрытия базы знаний пауза осталась")

		main._on_escape_pressed()
		ck(not paused and not main.pause_menu.visible, "повторный Escape снимает паузу")

		# ── H. Главное меню: карточки слотов ──
		var sm = main.save_menu
		ck(sm != null and sm._cards.size() == 3, "в главном меню 3 карточки экспедиций")
		sm._selected_slot = "slot_3"
		sm.refresh_slot_info()
		ck(sm.get_selected_slot() == "slot_3", "выбор карточки меняет слот")
		ck(sm._continue_btn.disabled, "для пустого слота «Продолжить» заблокировано")
		ck(sm._new_btn.text == "Новая игра", "для пустого слота кнопка называется «Новая игра»")
		var empty_body: Label = (sm._cards["slot_3"] as PanelContainer).get_node("Box/Body") as Label
		ck(empty_body.text.contains("Пустой слот"), "карточка пустого слота так и подписана")

		main.save_manager.create_new_game("slot_2", 4242)
		main.save_manager.current_slot = TEST_SLOT
		sm._selected_slot = "slot_2"
		sm.refresh_slot_info()
		ck(not sm._continue_btn.disabled, "для занятого слота «Продолжить» доступно")
		ck(sm._new_btn.text == "Перезаписать", "занятый слот предлагает перезапись")
		var busy_body: Label = (sm._cards["slot_2"] as PanelContainer).get_node("Box/Body") as Label
		ck(busy_body.text.contains("4242"), "карточка показывает сид сохранения (%s)" % busy_body.text.replace("\n", " / "))
		sm._on_delete_slot()
		ck(not main.save_manager.has_save("slot_2"), "кнопка «Удалить» удаляет сохранение слота")
		sm.refresh_slot_info()
		ck(sm._continue_btn.disabled, "после удаления слот снова пуст")

		# ── I. «Сохранить и выйти в меню» ──
		main._on_escape_pressed()
		ck(paused, "пауза перед выходом в меню")
		main._on_save_and_menu_requested()
		ck(not paused, "выход в меню снимает паузу")
		ck(not main.pause_menu.visible, "меню паузы закрыто")
		ck(main.base_world == null, "база выгружена")
		ck(main.save_menu.visible, "открылось главное меню")
		ck(FileAccess.file_exists(main.save_manager.get_slot_path(TEST_SLOT)), "состояние сохранено перед выходом")

		DirAccess.remove_absolute("user://saves/%s.json" % TEST_SLOT)
		print("RESULT checks=%d fails=%d" % [checks, fails])
		return true

	if Time.get_ticks_msec() - started_ms > 90000:
		ck(false, "таймаут, фаза=%s lvl=%d" % [phase, main.current_level])
		print("RESULT checks=%d fails=%d" % [checks, fails])
		return true

	return false
