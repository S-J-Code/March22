class_name CraftRecipes extends RefCounted
# Рецепты крафта из лута монстров и очищенных руд на базе.
# Ресурсы берутся и из рюкзака, и из сундука базы — перекладывать вручную не нужно.

const SUIT_REPAIR_KORIT: int = 2
const SUIT_REPAIR_CHITIN: int = 1


static func get_all_recipes() -> Array[Dictionary]:
	return [
		{
			"id": "craft_patch",
			"title": "Заплатки костюма ×2",
			"category": "Расходники",
			"ingredients": [
				{"item_id": "mite_chitin", "name": "Хитин клеща", "count": 1},
				{"item_id": "bat_wing", "name": "Перепонка крыла", "count": 1},
				{"item_id": "ore_vyaznik", "name": "Вязник", "count": 2},
			],
			"out_count": 2,
			"make_item": func() -> ItemData:
				var it := ItemData.new()
				it.id = "patch_kit"
				it.display_name = "Patch Kit"
				it.item_type = ItemData.ItemType.PATCH_KIT
				it.max_stack = 8
				it.icon_color = Color(0.3, 0.8, 0.3)
				it.short_label = "PAT"
				it.weight = 0.08
				it.short_description = "Герметизирующая заплатка из хитина и мембраны крыла."
				return it,
		},
		{
			"id": "craft_adrenaline",
			"title": "Инъектор: Адреналин",
			"category": "Био-лаб",
			"ingredients": [
				{"item_id": "mite_legs", "name": "Лапки клеща", "count": 2},
				{"item_id": "mite_venom", "name": "Ядовитая железа", "count": 1},
				{"item_id": "ore_lumit", "name": "Люмит", "count": 1},
			],
			"out_count": 1,
			"make_item": func() -> ItemData:
				var it := ItemData.new()
				it.id = "injector_adrenaline"
				it.display_name = "Adrenaline Injector"
				it.item_type = ItemData.ItemType.INJECTOR_ADRENALINE
				it.max_stack = 4
				it.icon_color = Color(1.0, 0.2, 0.15)
				it.short_label = "ADR"
				it.weight = 0.10
				it.short_description = "Ускоряет бег на 45 с ценой повышенного расхода O2."
				return it,
		},
		{
			"id": "craft_coagulant",
			"title": "Инъектор: Коагулянт",
			"category": "Био-лаб",
			"ingredients": [
				{"item_id": "mite_venom", "name": "Ядовитая железа", "count": 1},
				{"item_id": "mite_chitin", "name": "Хитин клеща", "count": 1},
				{"item_id": "ore_vyaznik", "name": "Вязник", "count": 2},
			],
			"out_count": 1,
			"make_item": func() -> ItemData:
				var it := ItemData.new()
				it.id = "injector_coagulant"
				it.display_name = "Coagulant Injector"
				it.item_type = ItemData.ItemType.INJECTOR_COAGULANT
				it.max_stack = 4
				it.icon_color = Color(0.2, 0.85, 0.7)
				it.short_label = "COG"
				it.weight = 0.10
				it.short_description = "Снижает утечку O2 и защищает от токсинов на 60 с."
				return it,
		},
		{
			"id": "craft_echolocator",
			"title": "Инъектор: Био-эхолокатор",
			"category": "Био-лаб",
			"ingredients": [
				{"item_id": "bat_echo_gland", "name": "Эхо-железа", "count": 1},
				{"item_id": "ore_lumit", "name": "Люмит", "count": 2},
			],
			"out_count": 1,
			"make_item": func() -> ItemData:
				var it := ItemData.new()
				it.id = "injector_echolocator"
				it.display_name = "Био-эхолокатор"
				it.item_type = ItemData.ItemType.INJECTOR_COAGULANT
				it.max_stack = 4
				it.icon_color = Color(0.35, 0.78, 1.0)
				it.short_label = "ECH"
				it.weight = 0.10
				it.short_description = "Синтезирован из эхо-железы нетопыря. Усиливает восприятие в темноте."
				return it,
		},
		{
			"id": "craft_flares",
			"title": "Файеры ×4",
			"category": "Расходники",
			"ingredients": [
				{"item_id": "ore_vyaznik", "name": "Вязник", "count": 2},
				{"item_id": "ore_lumit", "name": "Люмит", "count": 1},
			],
			"out_count": 4,
			"make_item": func() -> ItemData:
				var it := ItemData.new()
				it.id = "flare"
				it.display_name = "Flare"
				it.item_type = ItemData.ItemType.FLARE
				it.max_stack = 16
				it.icon_color = Color(1.0, 0.6, 0.1)
				it.short_label = "FLR"
				it.weight = 0.06
				it.short_description = "Горит 2–3 минуты, после чего остаётся на полу как маркер пути."
				return it,
		},
		{
			"id": "craft_ore_canister",
			"title": "Канистра руды",
			"category": "Контейнеры",
			"ingredients": [
				{"item_id": "ore_korit", "name": "Корит", "count": 6},
				{"item_id": "mite_chitin", "name": "Хитин клеща", "count": 2},
			],
			"out_count": 1,
			"out_meta": {"capacity": 100.0, "total": 0.0, "ores": {}},
			"make_item": func() -> ItemData:
				var it := ItemData.new()
				it.id = "ore_canister"
				it.display_name = "Ore Canister"
				it.item_type = ItemData.ItemType.ORE_CANISTER
				it.max_stack = 1
				it.icon_color = Color(0.2, 0.6, 0.9)
				it.short_label = "ORE"
				it.weight = 1.0
				it.short_description = "Пустая канистра для добычи сыпучей руды (ёмкость 100)."
				return it,
		},
		{
			"id": "craft_slag_canister",
			"title": "Бак шлака",
			"category": "Контейнеры",
			"ingredients": [
				{"item_id": "ore_korit", "name": "Корит", "count": 5},
				{"item_id": "mite_chitin", "name": "Хитин клеща", "count": 1},
			],
			"out_count": 1,
			"out_meta": {"capacity": 100.0, "slag": 0.0},
			"make_item": func() -> ItemData:
				var it := ItemData.new()
				it.id = "slag_canister"
				it.display_name = "Slag Canister"
				it.item_type = ItemData.ItemType.SLAG_CANISTER
				it.max_stack = 1
				it.icon_color = Color(0.9, 0.45, 0.15)
				it.short_label = "SLG"
				it.weight = 0.9
				it.short_description = "Запасной бак для спрессованной пустой породы."
				return it,
		},
		{
			"id": "craft_o2_tank",
			"title": "Баллон O2",
			"category": "Контейнеры",
			"ingredients": [
				{"item_id": "ore_korit", "name": "Корит", "count": 4},
				{"item_id": "bat_wing", "name": "Перепонка крыла", "count": 2},
				{"item_id": "ore_vyaznik", "name": "Вязник", "count": 1},
			],
			"out_count": 1,
			"out_meta": {"charge": 100.0, "max_charge": 100.0},
			"make_item": func() -> ItemData:
				var it := ItemData.new()
				it.id = "o2_tank"
				it.display_name = "O2 Tank"
				it.item_type = ItemData.ItemType.O2_TANK
				it.max_stack = 1
				it.icon_color = Color(0.3, 0.85, 1.0)
				it.short_label = "O2"
				it.weight = 1.2
				it.max_charge = 100.0
				it.short_description = "Герметичный баллон сжатого кислорода из мембраны крыла."
				return it,
		},
		{
			"id": "craft_battery",
			"title": "Аккумулятор",
			"category": "Контейнеры",
			"ingredients": [
				{"item_id": "ore_korit", "name": "Корит", "count": 3},
				{"item_id": "ore_lumit", "name": "Люмит", "count": 4},
			],
			"out_count": 1,
			"out_meta": {"charge": 100.0, "max_charge": 100.0},
			"make_item": func() -> ItemData:
				var it := ItemData.new()
				it.id = "battery"
				it.display_name = "Battery"
				it.item_type = ItemData.ItemType.BATTERY
				it.max_stack = 1
				it.icon_color = Color(1.0, 0.85, 0.2)
				it.short_label = "BAT"
				it.weight = 1.0
				it.max_charge = 100.0
				it.short_description = "Энергоячейка костюма, собранная на Люмите."
				return it,
		},
		{
			"id": "craft_dynamite",
			"title": "Динамит ×2",
			"category": "Расходники",
			"ingredients": [
				{"item_id": "ore_vyaznik", "name": "Вязник", "count": 3},
				{"item_id": "ore_lumit", "name": "Люмит", "count": 2},
				{"item_id": "ore_korit", "name": "Корит", "count": 1},
			],
			"out_count": 2,
			"make_item": func() -> ItemData:
				var it := ItemData.new()
				it.id = "dynamite"
				it.display_name = "Динамит"
				it.item_type = ItemData.ItemType.DYNAMITE
				it.max_stack = 8
				it.icon_color = Color(0.95, 0.25, 0.15)
				it.short_label = "DYN"
				it.weight = 0.25
				it.short_description = "Шашка с фитилём 2.2 с: вырезает породу в радиусе 3.2 м и бьёт всё живое рядом."
				return it,
		},
		{
			"id": "craft_flamethrower",
			"title": "Огнемёт",
			"category": "Оружие",
			"ingredients": [
				{"item_id": "ore_korit", "name": "Корит", "count": 6},
				{"item_id": "ore_vyaznik", "name": "Вязник", "count": 4},
				{"item_id": "ore_lumit", "name": "Люмит", "count": 3},
				{"item_id": "mite_venom", "name": "Ядовитая железа", "count": 2},
			],
			"out_count": 1,
			"out_meta": {"charge": 100.0, "max_charge": 100.0},
			"make_item": func() -> ItemData:
				var it := ItemData.new()
				it.id = "flamethrower"
				it.display_name = "Огнемёт"
				it.item_type = ItemData.ItemType.FLAMETHROWER
				it.max_stack = 1
				it.icon_color = Color(1.0, 0.45, 0.1)
				it.short_label = "FLM"
				it.weight = 2.2
				it.max_charge = 100.0
				it.short_description = "Струя пламени на 5.5 м: жжёт врагов и поджигает их. Заправляется Вязником (R)."
				return it,
		},
		{
			"id": "craft_laser_pistol",
			"title": "Лазерный пистолет",
			"category": "Оружие",
			"ingredients": [
				{"item_id": "ore_korit", "name": "Корит", "count": 6},
				{"item_id": "ore_lumit", "name": "Люмит", "count": 5},
				{"item_id": "ore_aurit", "name": "Аурит", "count": 2},
			],
			"out_count": 1,
			"out_meta": {"charge": 100.0, "max_charge": 100.0},
			"make_item": func() -> ItemData:
				var it := ItemData.new()
				it.id = "laser_pistol"
				it.display_name = "Лазерный пистолет"
				it.item_type = ItemData.ItemType.LASER_PISTOL
				it.max_stack = 1
				it.icon_color = Color(0.3, 0.6, 1.0)
				it.short_label = "LAS"
				it.weight = 1.2
				it.max_charge = 100.0
				it.short_description = "Компактный импульсный лазер с встроенным аккумулятором."
				return it,
		},
	]


static func get_categories() -> PackedStringArray:
	return PackedStringArray(["Все", "Расходники", "Контейнеры", "Оружие", "Био-лаб"])


static func count_item_available(item_id: String, inv: InventoryComponent, chest: BaseStationsImpl.BaseChest) -> int:
	var total: int = 0
	if inv:
		for s in inv.backpack_slots:
			var it: ItemData = s.get("item") as ItemData
			if it != null and it.id == item_id:
				total += int(s.get("count", 0))
	if chest:
		for s in chest.slots:
			var it: ItemData = s.get("item") as ItemData
			if it != null and it.id == item_id:
				total += int(s.get("count", 0))
	return total


static func consume_item(item_id: String, amount: int, inv: InventoryComponent, chest: BaseStationsImpl.BaseChest) -> bool:
	if count_item_available(item_id, inv, chest) < amount:
		return false
	var left: int = amount
	# Сначала списываем из рюкзака, затем из сундука базы
	if inv:
		for i in range(inv.BACKPACK_SIZE):
			if left <= 0:
				break
			var s: Dictionary = inv.backpack_slots[i]
			var it: ItemData = s.get("item") as ItemData
			if it != null and it.id == item_id:
				var take: int = mini(left, int(s.get("count", 0)))
				inv.consume_from_slot("backpack", i, take)
				left -= take
	if chest and left > 0:
		for i in range(chest.slots.size()):
			if left <= 0:
				break
			var s: Dictionary = chest.slots[i]
			var it: ItemData = s.get("item") as ItemData
			if it != null and it.id == item_id:
				var cur: int = int(s.get("count", 0))
				var take: int = mini(left, cur)
				if cur - take <= 0:
					chest.slots[i] = {"item": null, "count": 0, "meta": {}}
				else:
					s["count"] = cur - take
				left -= take
		chest.loot_changed.emit()
		chest._update_label()
	return true