class_name ItemData
extends Resource

const ORE_MAX_STACK: int = 50

enum ItemType {
	TOOL_DRILL,
	FLARE,
	PATCH_KIT,
	BATTERY,
	ORE_CHUNK,
	ORE_CANISTER,
	SLAG_CANISTER,
	GENERIC,
	O2_TANK,
	RATION,
	WATER_PACK,
	INJECTOR_ADRENALINE,
	INJECTOR_COAGULANT,
	LASER_PISTOL,
	MONSTER_LOOT,
	DYNAMITE,
	FLAMETHROWER,
	BACKPACK,
	MELEE_PICKAXE,
}

@export var id: String = ""
@export var display_name: String = ""
@export var item_type: ItemType = ItemType.GENERIC
@export var max_stack: int = 16
@export var can_drop: bool = true
@export var icon_color: Color = Color.WHITE
@export var short_label: String = "ITM"
@export var max_capacity: float = 100.0
@export var max_charge: float = 100.0
@export var weight: float = 0.5

@export_multiline var short_description: String = ""
@export_multiline var detailed_description: String = ""
@export_multiline var usage_hint: String = ""
@export var model_scene: PackedScene = null


# Общая точка истины для цвета предмета по id (icon у UI-хелперов Верстака и др.).
# Использует GameDB проекта, если он в дереве; иначе возвращает запасной цвет.
static func icon_color_for_id(item_id: String) -> Color:
	var loop := Engine.get_main_loop()
	if loop is SceneTree and (loop as SceneTree).root != null:
		var db: Node = (loop as SceneTree).root.get_node_or_null("GameDB")
		if db != null and db.has_method("make_item_data"):
			var it: ItemData = db.call("make_item_data", item_id) as ItemData
			if it != null:
				return it.icon_color
	return Color(0.72, 0.78, 0.86)


func get_type_display_name() -> String:
	match item_type:
		ItemType.TOOL_DRILL: return "Инструмент"
		ItemType.LASER_PISTOL, ItemType.FLAMETHROWER: return "Оружие"
		ItemType.MELEE_PICKAXE: return "Оружие / Кирка"
		ItemType.DYNAMITE: return "Взрывчатка"
		ItemType.FLARE: return "Освещение / Расходник"
		ItemType.PATCH_KIT: return "Ремонт костюма"
		ItemType.BATTERY: return "Энергия (пояс)"
		ItemType.O2_TANK: return "Кислород (экипировка)"
		ItemType.ORE_CANISTER: return "Канистра руды (экипировка)"
		ItemType.SLAG_CANISTER: return "Бак шлака (экипировка)"
		ItemType.BACKPACK: return "Рюкзак (контейнер)"
		ItemType.RATION: return "Провизия (еда)"
		ItemType.WATER_PACK: return "Провизия (вода)"
		ItemType.INJECTOR_ADRENALINE, ItemType.INJECTOR_COAGULANT: return "Био-инъектор"
		ItemType.MONSTER_LOOT: return "Трофей / Биоматериал"
		ItemType.ORE_CHUNK: return "Руда"
		_: return "Предмет"
