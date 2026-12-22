class_name OreCatalog extends RefCounted
# Единый реестр всех 9 руд: названия, цвета, создание ItemData и форматирование состава канистры.

const ORE_DEFS: Dictionary = {
	ChunkData.MaterialType.ORE_LUMIT: {
		"id": "ore_lumit", "name": "Люмит", "short": "LUM",
		"color": Color(0.18, 0.82, 1.00), "weight": 0.20,
		"desc": "Энергетический кристалл. Питает генератор и станок зарядки аккумуляторов.",
	},
	ChunkData.MaterialType.ORE_VYAZNIK: {
		"id": "ore_vyaznik", "name": "Вязник", "short": "VYZ",
		"color": Color(0.52, 0.86, 0.22), "weight": 0.18,
		"desc": "Химические натёки. Сырьё для заплаток, фильтров O2, динамита и файеров.",
	},
	ChunkData.MaterialType.ORE_AURIT: {
		"id": "ore_aurit", "name": "Аурит", "short": "AUR",
		"color": Color(1.00, 0.80, 0.16), "weight": 0.25,
		"desc": "Редкий золотистый металл для дорогих улучшений базы и снаряжения.",
	},
	ChunkData.MaterialType.ORE_KORIT: {
		"id": "ore_korit", "name": "Корит", "short": "KOR",
		"color": Color(0.84, 0.48, 0.24), "weight": 0.22,
		"desc": "Базовый металл уровня -1. Используется в апгрейдах и ремонте.",
	},
	ChunkData.MaterialType.ORE_VALF: {
		"id": "ore_valf", "name": "Вальф", "short": "VAL",
		"color": Color(0.56, 0.68, 0.82), "weight": 0.25,
		"desc": "Прочный металл уровня -2 (Грибной разлом).",
	},
	ChunkData.MaterialType.ORE_PIROKLAST: {
		"id": "ore_piroklast", "name": "Пирокласт", "short": "PIR",
		"color": Color(1.00, 0.34, 0.12), "weight": 0.25,
		"desc": "Термостойкая руда уровня -3 (Магматическая кора).",
	},
	ChunkData.MaterialType.ORE_KRIOLIT: {
		"id": "ore_kriolit", "name": "Криолит", "short": "KRI",
		"color": Color(0.70, 0.56, 1.00), "weight": 0.25,
		"desc": "Резонансный кристалл уровня -4 (Кристальная бездна).",
	},
	ChunkData.MaterialType.ORE_NEKRIT: {
		"id": "ore_nekrit", "name": "Некрит", "short": "NEK",
		"color": Color(0.92, 0.16, 0.44), "weight": 0.25,
		"desc": "Тёмная руда уровня -5 (Ядро Сущности).",
	},
	ChunkData.MaterialType.ORE_SINGULIT: {
		"id": "ore_singulit", "name": "Сингулит", "short": "SNG",
		"color": Color(0.82, 0.96, 1.00), "weight": 0.25,
		"desc": "Аномальная эндгейм-руда из дальних колец и Разломов.",
	},
}


static func get_ore_name(mat_id: int) -> String:
	if ORE_DEFS.has(mat_id):
		return str(ORE_DEFS[mat_id]["name"])
	return "Руда #%d" % mat_id


static func make_ore_item(mat_id: int) -> ItemData:
	var d: Dictionary = ORE_DEFS.get(mat_id, {})
	var it := ItemData.new()
	it.id = str(d.get("id", "ore_unknown_%d" % mat_id))
	it.display_name = str(d.get("name", "Неизвестная руда"))
	it.item_type = ItemData.ItemType.ORE_CHUNK
	it.max_stack = ItemData.ORE_MAX_STACK
	it.can_drop = true
	it.icon_color = d.get("color", Color.WHITE) as Color
	it.short_label = str(d.get("short", "ORE"))
	it.weight = float(d.get("weight", 0.3))
	it.short_description = str(d.get("desc", "Очищенная руда."))
	it.usage_hint = "Хранится в сундуке базы, используется для крафта и станков."
	return it


static func format_ore_breakdown(ores: Dictionary) -> String:
	if ores.is_empty():
		return "Внутри пусто"
	var lines: PackedStringArray = []
	for raw_k in ores.keys():
		var mat_id: int = int(raw_k)
		var amt: float = float(ores[raw_k])
		if amt >= 0.05:
			lines.append("• %s: %.1f" % [get_ore_name(mat_id), amt])
	if lines.is_empty():
		return "Внутри пусто"
	return "\n".join(lines)
