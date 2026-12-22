extends Node

var failures: int = 0


func _check(condition: bool, label: String) -> void:
	if not condition:
		failures += 1
		push_error(label)


func _ready() -> void:
	var suit := SuitSurvivalComponent.new()
	add_child(suit)
	suit.max_integrity = 125.0
	suit.integrity = 0.0
	suit.breaches = 3
	var last_breaches: Array[int] = [-1]
	suit.breaches_changed.connect(func(count: int) -> void: last_breaches[0] = count)
	_check(is_equal_approx(CraftRecipes.get_suit_repair_ratio_per_step(), 0.25), "Рецепт задаёт 25%")
	suit.repair_suit_step()
	_check(is_equal_approx(suit.integrity, 31.25), "Первый шаг восстанавливает 25% максимума")
	_check(suit.breaches == 3 and last_breaches[0] == -1, "Ремонт прочности не меняет пробоины")
	for i in range(3):
		suit.repair_suit_step()
	_check(is_equal_approx(suit.integrity, 125.0), "Четыре шага восстанавливают костюм")
	suit.integrity = 120.0
	suit.repair_suit_step()
	_check(is_equal_approx(suit.integrity, 125.0), "Ремонт ограничен максимумом")
	var original: Variant = GameDB.recipes_db["suit_repair"]["integrity_ratio_per_step"]
	GameDB.recipes_db["suit_repair"]["integrity_ratio_per_step"] = 0.75
	suit.integrity = 0.0
	suit.repair_suit_step()
	_check(is_equal_approx(suit.integrity, 31.25), "Предел 25% соблюдается при завышенном значении рецепта")
	GameDB.recipes_db["suit_repair"]["integrity_ratio_per_step"] = original
	_check_zero_integrity(suit)
	_check_patches(suit)
	_check_workbench_payment(suit)
	print("Suit repair check: ", "PASS" if failures == 0 else "FAIL")
	get_tree().quit(1 if failures > 0 else 0)


func _check_zero_integrity(suit: SuitSurvivalComponent) -> void:
	suit.reset_suit()
	suit.safe_zone = false
	suit.integrity = 0.0
	var interval: float = suit.get_zero_integrity_interval()
	var expected: float = suit.oxygen - suit._compute_o2_drain(1.0)
	suit._process(1.0)
	_check(is_equal_approx(suit.oxygen, expected), "При нуле нет отдельной утечки")
	suit.safe_zone = true
	suit._process(interval)
	_check(suit.breaches == 0 and suit.zero_integrity_elapsed == 1.0, "На базе пробоины не появляются")
	suit.safe_zone = false
	suit._tick_zero_integrity(interval - 2.0)
	var save := SaveManager.new()
	save.capture_player_survival(suit)
	suit.reset_suit()
	save.restore_player_survival(suit)
	save.free()
	_check(suit.breaches == 0, "До конца интервала пробоин нет")
	suit._process(1.0)
	_check(suit.breaches == 1, "Отсчёт продолжается после загрузки")
	suit.patch_breach()
	_check(suit.integrity == 0.0 and suit.breaches == 0, "Заплатка только герметизирует")
	suit._tick_zero_integrity(interval)
	_check(suit.breaches == 1 and suit.patch_seconds_left.size() == 1, "При нуле появляется следующая пробоина")
	suit.repair_suit_step()
	suit._process(interval)
	_check(suit.breaches == 1 and suit.zero_integrity_elapsed == 0.0, "Ремонт прочности останавливает появление дыр")
	suit.reset_suit()


func _check_patches(suit: SuitSurvivalComponent) -> void:
	suit.integrity = suit.max_integrity
	suit.breaches = 2
	var duration: float = suit.get_patch_duration()
	_check(suit.patch_breach(), "Первая заплатка")
	suit._tick_patches(10.0)
	_check(suit.patch_breach() and not suit.patch_breach(), "Только открытые пробоины")
	var hud := TopBuffBarUI.new()
	add_child(hud)
	hud.survival = suit
	hud.refresh()
	_check(hud.get_buff_count() == 1, "Общая плашка для двух заплаток")
	suit.safe_zone = true
	suit._process(15.0)
	_check(is_equal_approx(suit.patch_seconds_left[0], duration - 10.0), "На базе отсчёт стоит")
	var save := SaveManager.new()
	save.capture_player_survival(suit)
	suit.reset_suit()
	_check(suit.patch_seconds_left.is_empty(), "Сброс костюма снимает заплатки")
	save.restore_player_survival(suit)
	suit.safe_zone = false
	suit._tick_patches(duration - 11.0)
	suit._process(1.0)
	_check(suit.breaches == 1 and suit.patch_seconds_left.size() == 1, "Первая отклеилась после загрузки")
	suit._tick_patches(10.0)
	_check(suit.breaches == 2 and suit.patch_seconds_left.is_empty(), "Вторая отклеилась отдельно")
	hud.refresh()
	_check(hud.get_buff_count() == 0, "После отклейки таймер исчезает")
	hud.queue_free()
	suit.patch_breach()
	save.player_profile["player_survival"] = {"breaches": 1}
	save.restore_player_survival(suit)
	_check(suit.breaches == 1 and suit.patch_seconds_left.is_empty(), "Старое сохранение")
	save.free()
	suit.breaches = suit.get_breach_limit()
	suit.patch_breach()
	suit.take_suit_hit(0.0)
	suit._tick_patches(duration)
	_check(suit.breaches == suit.get_breach_limit(), "Заплатка не увеличивает лимит пробоин")


func _check_workbench_payment(suit: SuitSurvivalComponent) -> void:
	var inventory := InventoryComponent.new()
	var workbench := WorkbenchWindowUI.new()
	add_child(workbench)
	var station := BaseStationsImpl.SuitBenchStation.new()
	add_child(station)
	workbench._station = station
	workbench._inv = inventory
	workbench._survival = suit
	suit.breaches = 2
	suit.patch_breach()
	suit.integrity = 50.0
	workbench._on_seal_breaches()
	suit._tick_patches(suit.get_patch_duration())
	_check(suit.breaches == 0 and is_equal_approx(suit.integrity, 50.0), "Без ресурсов заделаны все пробоины")
	suit.breaches = 1
	suit.patch_breach()
	workbench._on_seal_breaches()
	_check(suit.patch_seconds_left.is_empty(), "Можно заделать только заклеенную пробоину")
	suit.integrity = 0.0
	workbench._on_repair_suit()
	_check(is_equal_approx(suit.integrity, 0.0), "Без оплаты ремонт не выполняется")
	for ingredient in CraftRecipes.get_suit_repair_ingredients():
		inventory.add_item(GameDB.make_item_data(ingredient.item_id), ingredient.count)
	workbench._on_repair_suit()
	_check(is_equal_approx(suit.integrity, 31.25), "Верстак выполняет один шаг за оплату")
	for ingredient in CraftRecipes.get_suit_repair_ingredients():
		_check(inventory.count_item_id(ingredient.item_id) == 0, "Ресурс списан: %s" % ingredient.item_id)

	suit.integrity = 0.0
	suit.breaches = 2
	suit.patch_breach()
	for ingredient in CraftRecipes.get_suit_repair_batch(2):
		inventory.add_item(GameDB.make_item_data(ingredient.item_id), ingredient.count)
	var needed := workbench._suit_repair_steps_needed()
	_check(needed == 4 and workbench._affordable_suit_repair_steps(needed) == 2, "Доступно два шага из четырёх")
	workbench._on_repair_suit(4)
	_check(is_zero_approx(suit.integrity) and suit.breaches == 1, "Отказ в полном ремонте сохраняет состояние")
	workbench._on_repair_suit(2)
	_check(is_equal_approx(suit.integrity, 62.5), "Частичный ремонт покупает два шага")
	_check(suit.breaches == 0 and suit.patch_seconds_left.is_empty(), "Оплаченный ремонт герметизирует костюм")
	suit.integrity = 0.0
	for ingredient in CraftRecipes.get_suit_repair_batch(4):
		inventory.add_item(GameDB.make_item_data(ingredient.item_id), ingredient.count)
	workbench._on_repair_suit(4)
	_check(is_equal_approx(suit.integrity, suit.max_integrity), "Одна операция восстанавливает полную прочность")
	_check(CraftRecipes.suit_repair_steps_from_operation({"repair_steps": 5}) == 0, "Лишние шаги отклоняются")
	_check(CraftRecipes.suit_repair_steps_from_operation({}) == 1, "Старая транзакция означает один шаг")
	inventory.free()
