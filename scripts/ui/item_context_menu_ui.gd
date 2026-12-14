class_name ItemContextMenuUI extends PopupMenu

enum ActionId {
	INSPECT = 0,
	USE = 1,
	EAT_DRINK = 2,
	EQUIP = 3,
	UNEQUIP = 4,
	TAKE_LOOT = 5,
	DROP = 6,
	CLEAR_HOTBAR = 7,
	UNLOAD = 8,
	SPLIT_STACK = 9,
	DEPOSIT_AMOUNT = 10,
}

signal action_selected(action_id: int, context: Dictionary)

var _current_context: Dictionary = {}


func _init() -> void:
	id_pressed.connect(_on_id_pressed)


func open_for_slot(context: Dictionary, screen_pos: Vector2) -> void:
	var slot_data: Dictionary = context.get("slot_data", {})
	var item: ItemData = slot_data.get("item") as ItemData
	if item == null:
		return

	_current_context = context
	clear()

	var container_id: String = str(context.get("container_id", ""))
	var is_loot: bool = (container_id == "loot")
	var is_equipped: bool = container_id in ["ore_canister", "slag_canister", "o2_tank", "battery"]

	# Всегда можно осмотреть
	add_item("Осмотреть", ActionId.INSPECT)

	# Split is only offered for ordinary stack slots; item metadata may encode unique state.
	if (container_id in ["backpack", "belt", "chest"] or (is_loot and context.get("loot_owner") != null)) \
		and item.max_stack > 1 and int(slot_data.get("count", 0)) > 1 \
		and (slot_data.get("meta", {}) as Dictionary).is_empty():
		add_separator()
		add_item("Разделить стак…", ActionId.SPLIT_STACK)

	if is_loot:
		add_item("Забрать в инвентарь", ActionId.TAKE_LOOT)
	else:
		var chest := InventorySlotUI.active_loot_owner as BaseStationsImpl.BaseChest
		if is_instance_valid(chest) and container_id in ["backpack", "belt", "chest"] \
				and item.can_drop and item.max_stack > 1 and int(slot_data.get("count", 0)) > 1:
			context["deposit_chest"] = chest
			add_item("Положить в сундук…", ActionId.DEPOSIT_AMOUNT)
		# Действия в зависимости от типа предмета
		match item.item_type:
			ItemData.ItemType.RATION:
				add_item("Съесть", ActionId.EAT_DRINK)
			ItemData.ItemType.WATER_PACK:
				add_item("Выпить", ActionId.EAT_DRINK)
			ItemData.ItemType.INJECTOR_ADRENALINE, ItemData.ItemType.INJECTOR_COAGULANT, ItemData.ItemType.PATCH_KIT:
				add_item("Использовать", ActionId.USE)
			ItemData.ItemType.FLARE:
				add_item("Бросить файер", ActionId.USE)
			ItemData.ItemType.ORE_CANISTER, ItemData.ItemType.SLAG_CANISTER, ItemData.ItemType.O2_TANK, ItemData.ItemType.BATTERY:
				if is_equipped:
					add_item("Снять в рюкзак", ActionId.UNEQUIP)
				else:
					add_item("Надеть / Заменить", ActionId.EQUIP)
			ItemData.ItemType.LASER_PISTOL, ItemData.ItemType.FLAMETHROWER:
				if float((slot_data.get("meta", {}) as Dictionary).get("charge", 0.0)) > 0.001:
					add_item("Разрядить (снять батарею)", ActionId.UNLOAD)

		if container_id == "hotbar":
			add_separator()
			add_item("Убрать с панели", ActionId.CLEAR_HOTBAR)

		if item.can_drop and container_id != "hotbar":
			add_separator()
			add_item("Выбросить на пол", ActionId.DROP)

	position = Vector2i(screen_pos)
	reset_size()
	popup()


func _on_id_pressed(id: int) -> void:
	action_selected.emit(id, _current_context)
