extends SceneTree
# Рюкзак и колбы за спиной + иконки/превью трофеев монстров (ItemIconBaker, окно осмотра, слот).
# Запуск: godot --headless --path <proj> --script res://tests/rig_back_check.gd

var checks: int = 0
var fails: int = 0

const MONSTER_IDS: Array[String] = [
	"mite_chitin", "mite_legs", "mite_venom", "bat_wing", "bat_echo_gland"
]


func ck(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  OK   ", label)
	else:
		fails += 1
		print("  FAIL ", label)


func _initialize() -> void:
	_run()


func _make_item(id: String, label: String) -> ItemData:
	var it := ItemData.new()
	it.id = id
	it.display_name = label
	it.item_type = ItemData.ItemType.MONSTER_LOOT
	it.max_stack = 5
	it.weight = 0.12
	it.icon_color = Color(0.55, 0.42, 0.28)
	it.short_label = "CHT"
	it.short_description = "Трофей."
	return it


func _run() -> void:
	await process_frame
	await _test_backpack()
	_test_icon_models()
	await _test_slot_and_inspect_icons()
	print("RESULT checks=%d fails=%d" % [checks, fails])
	quit()


# ── 1. Рюкзак и колбы за спиной ──
func _test_backpack() -> void:
	var rig := PlayerModelRig.new()
	root.add_child(rig)
	await process_frame

	ck(rig._backpack_node != null, "рюкзак построен")
	ck(rig._backpack_node != null and rig._backpack_node.visible, "рюкзак виден по умолчанию")
	ck(rig._backpack_node != null and rig._backpack_node.get_child_count() >= 5, "у рюкзака есть корпус, клапан, карман, лямки и индикатор")
	ck(rig._backpack_node != null and rig._backpack_node.get_parent() == rig._torso, "рюкзак сидит на торсе (наклоняется вместе с корпусом)")
	ck(rig._backpack_node != null and rig._backpack_node.position.z > 0.0, "рюкзак на спине (+Z)")

	ck(rig._ore_canister_node != null and rig._slag_canister_node != null, "обе колбы построены")
	ck(rig._ore_canister_node != null and not rig._ore_canister_node.visible, "по умолчанию колба руды скрыта")
	ck(rig._slag_canister_node != null and not rig._slag_canister_node.visible, "по умолчанию колба шлака скрыта")

	if rig._ore_canister_node != null and rig._slag_canister_node != null:
		ck(rig._ore_canister_node.position.y > rig._slag_canister_node.position.y, "колба руды выше колбы шлака")
		ck(rig._ore_canister_node.position.x < 0.0 and rig._slag_canister_node.position.x < 0.0, "обе колбы слева от рюкзака (-X)")
		ck(is_equal_approx(rig._ore_canister_node.position.x, rig._slag_canister_node.position.x), "колбы стоят одна над другой (общий X)")

	# Без канистр — колбы скрыты, столбики пусты
	rig.set_back_containers(false, 0.9, false, 0.9)
	ck(not rig._ore_canister_node.visible and not rig._slag_canister_node.visible, "без экипировки колбы остаются скрытыми")

	# Экипированы обе: колбы видны, столбики по заполнению
	rig.set_back_containers(true, 0.5, true, 0.75)
	ck(rig._ore_canister_node.visible and rig._slag_canister_node.visible, "с экипировкой обе колбы видны")
	ck(is_equal_approx(rig._ore_fill_ratio, 0.5) and is_equal_approx(rig._slag_fill_ratio, 0.75), "коэффициенты заполнения сохранены")
	ck(rig._ore_liquid_mesh != null and is_equal_approx(rig._ore_liquid_mesh.scale.y, 0.5), "столбик руды поднялся на 50%% (%.2f)" % (rig._ore_liquid_mesh.scale.y if rig._ore_liquid_mesh else -1.0))
	ck(rig._slag_liquid_mesh != null and is_equal_approx(rig._slag_liquid_mesh.scale.y, 0.75), "столбик шлака поднялся на 75%% (%.2f)" % (rig._slag_liquid_mesh.scale.y if rig._slag_liquid_mesh else -1.0))
	ck(rig._ore_liquid_mesh != null and rig._ore_liquid_mesh.position.y > -0.075, "столбик руды растёт от дна колбы вверх")

	# Наполнение меняет высоту столбика
	if rig._ore_liquid_mesh != null:
		var h_mid: float = rig._ore_liquid_mesh.scale.y
		rig.set_back_containers(true, 1.0, true, 0.0)
		ck(rig._ore_liquid_mesh.scale.y > h_mid, "долив руды поднимает столбик")
		ck(rig._slag_liquid_mesh.scale.y <= 0.05, "пустой бак шлака оставляет столбик у дна")

	# Одна колба без второй: каждая появляется независимо
	rig.set_back_containers(true, 0.3, false, 0.0)
	ck(rig._ore_canister_node.visible and not rig._slag_canister_node.visible, "колба руды видна без бака шлака")
	rig.set_back_containers(false, 0.0, true, 0.4)
	ck(not rig._ore_canister_node.visible and rig._slag_canister_node.visible, "колба шлака видна без канистры руды")

	# Рюкзак скрывается, когда слот рюкзака пуст (и у игрока, и у двойника)
	rig.set_back_containers(false, 0.0, false, 0.0, false)
	ck(not rig._backpack_node.visible, "без рюкзака в слоте модель ранца скрыта")
	rig.set_back_containers(true, 0.5, true, 0.5, true)
	ck(rig._backpack_node.visible, "надетый рюкзак снова виден")

	# Визор: голубое свечение при рабочем аккумуляторе, тёмное стекло без него
	rig.set_visor_powered(true)
	ck(rig._mat_visor.emission_enabled and rig._mat_visor.emission_energy_multiplier > 1.0,
		"визор светится при питании (%.2f)" % rig._mat_visor.emission_energy_multiplier)
	ck(rig._mat_visor.emission.b > rig._mat_visor.emission.r, "свечение визора голубое")
	rig.set_visor_powered(false)
	ck(not rig._mat_visor.emission_enabled, "без питания визор гаснет")
	ck(rig._mat_visor.albedo_color == Color(0.06, 0.10, 0.13), "погасший визор — тёмное стекло")

	# Обесточивание костюма: гаснут все светящиеся элементы сразу
	var off_mats: Array[StandardMaterial3D] = [
		rig._mat_visor, rig._mat_lamp, rig._mat_screen_cyan, rig._mat_screen_green, rig._mat_led_red
	]
	for i in off_mats.size():
		var m: StandardMaterial3D = off_mats[i]
		ck(not m.emission_enabled and m.emission_energy_multiplier == 0.0, "элемент костюма погашен (#%d)" % (i + 1))
	rig.set_suit_powered(true)
	ck(rig._mat_lamp.emission_enabled and rig._mat_visor.emission_enabled, "при подаче питания всё снова светится")
	ck(rig._mat_screen_cyan.emission_enabled and rig._mat_screen_green.emission_enabled and rig._mat_led_red.emission_enabled,
		"экраны и диод снова светятся")

	rig.queue_free()


# ── 2. Модели трофеев монстров в ItemIconBaker ──
func _test_icon_models() -> void:
	for id in MONSTER_IDS:
		var model: Node3D = ItemIconBaker.build_preview_model(id)
		ck(model != null, "модель превью для %s существует" % id)
		if model != null:
			ck(model.get_child_count() > 0, "модель %s не пустая (%d мешей)" % [id, model.get_child_count()])
			model.free()
	# Старые предметы не сломаны
	for id in ["tool_drill", "ore_canister", "o2_tank", "patch_kit"]:
		var m2: Node3D = ItemIconBaker.build_preview_model(id)
		ck(m2 != null and m2.get_child_count() > 0, "модель %s по-прежнему строится" % id)
		if m2 != null:
			m2.free()
	ck(ItemIconBaker.build_preview_model("нет_такого_предмета") == null, "неизвестный id даёт null (фолбэк на тип предмета)")


# ── 3. Слот инвентаря и карточка окна осмотра: запечённая иконка вместо кубика ──
func _test_slot_and_inspect_icons() -> void:
	var item := _make_item("mite_chitin", "Хитин клеща")

	# Фейковая "запечённая" иконка попадает в статический кеш бейкера
	var tex := PlaceholderTexture2D.new()
	tex.size = Vector2i(64, 64)
	ItemIconBaker._cache[item.id] = tex

	var inv := InventoryComponent.new()
	root.add_child(inv)
	await process_frame
	inv.backpack_slots[0] = {"item": item, "count": 3, "meta": {}}

	var slot := InventorySlotUI.new()
	root.add_child(slot)
	slot.setup("backpack", 0, inv)
	slot.refresh()
	ck(slot.icon_tex.visible, "слот показывает запечённую иконку")
	ck(slot.icon_tex.texture == tex, "в слот подставлена именно запечённая текстура")
	ck(slot.label.text == "", "название-метка убрано, чтобы не перекрывать иконку")
	ck(slot.icon.color == Color(0.09, 0.10, 0.13), "под иконкой — тёмный фон, а не цветной квадрат")

	# Окно осмотра: карточка иконки + живая 3D-модель предмета
	var inspect = ItemInspectWindowUI.new()
	root.add_child(inspect)
	await process_frame
	inspect.inspect_slot({"item": item, "count": 3, "meta": {}})
	ck(inspect.visible, "окно осмотра открылось")
	ck(inspect._icon_tex.visible and inspect._icon_tex.texture == tex, "карточка окна осмотра показывает запечённую иконку")
	ck(inspect._icon_label.text == "", "в карточке нет метки при наличии иконки")
	ck(inspect._model_pivot.get_child_count() > 0, "в превью окна осмотра построена модель предмета")

	# Окно не должно растягиваться пустым объёмом по вертикали:
	# высота = высота содержимого, а не раздутый минимум кадра открытия.
	for i in range(3):
		await process_frame
	ck(inspect.size.y < 700.0, "окно осмотра не растянуто по вертикали (%.0f px)" % inspect.size.y)
	ck(absf(inspect.size.y - inspect.get_combined_minimum_size().y) < 1.0,
		"высота окна равна минимуму содержимого (%.0f vs %.0f)" % [inspect.size.y, inspect.get_combined_minimum_size().y])
	ck(inspect.get_inspected_item_id() == item.id, "окно знает, какой предмет осматривает (%s)" % inspect.get_inspected_item_id())

	# Длинное описание растит блок описания, но не бесконечно (дальше — скролл)
	var long_item := _make_item(item.id, item.display_name)
	long_item.detailed_description = "Очень длинное описание предмета. ".repeat(60)
	inspect.inspect_slot({"item": long_item, "count": 1, "meta": {}})
	for i in range(3):
		await process_frame
	ck(inspect._body_rich.custom_minimum_size.y <= ItemInspectWindowUI.BODY_MAX_HEIGHT,
		"блок описания ограничен потолком (%.0f)" % inspect._body_rich.custom_minimum_size.y)
	ck(inspect.size.y < 900.0, "окно с длинным описанием тоже не растягивается (%.0f px)" % inspect.size.y)

	# Без запечённой иконки — цветной фолбэк с short_label, а не пустая карточка
	ItemIconBaker._cache.erase(item.id)
	inspect.inspect_slot({"item": item, "count": 3, "meta": {}})
	ck(not inspect._icon_tex.visible, "без запечённой иконки текстура скрыта")
	ck(inspect._icon_label.text == item.short_label, "фолбэк показывает метку предмета (%s)" % inspect._icon_label.text)
	ck(inspect._icon_fallback.color == item.icon_color, "фолбэк залит цветом предмета")

	slot.refresh()
	ck(not slot.icon_tex.visible and slot.label.text == item.short_label, "слот без иконки возвращается к цветному квадрату с меткой")

	slot.queue_free()
	inspect.queue_free()
	inv.queue_free()