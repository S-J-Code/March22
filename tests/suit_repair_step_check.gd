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
	_check(suit.breaches == 0 and last_breaches[0] == 0, "Пробоины герметизированы, сигнал отправлен")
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
	_check_workbench_payment(suit)
	print("Suit repair check: ", "PASS" if failures == 0 else "FAIL")
	get_tree().quit(1 if failures > 0 else 0)


func _check_workbench_payment(suit: SuitSurvivalComponent) -> void:
	var inventory := InventoryComponent.new()
	var workbench := WorkbenchWindowUI.new()
	add_child(workbench)
	workbench._inv = inventory
	workbench._survival = suit
	suit.integrity = 0.0
	workbench._on_repair_suit()
	_check(is_equal_approx(suit.integrity, 0.0), "Без оплаты ремонт не выполняется")
	for ingredient in CraftRecipes.get_suit_repair_ingredients():
		inventory.add_item(GameDB.make_item_data(ingredient.item_id), ingredient.count)
	workbench._on_repair_suit()
	_check(is_equal_approx(suit.integrity, 31.25), "Верстак выполняет один шаг за оплату")
	for ingredient in CraftRecipes.get_suit_repair_ingredients():
		_check(inventory.count_item_id(ingredient.item_id) == 0, "Ресурс списан: %s" % ingredient.item_id)
	inventory.free()
