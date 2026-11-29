extends SceneTree
# Проверка: стартовый инвентарь собирается из res://data/items.json

var _inv: InventoryComponent
var _t: int = 0

func _initialize() -> void:
	var db: Node = load("res://scripts/data/game_db.gd").new()
	db.name = "GameDB"
	root.add_child(db)

func _physics_process(_delta: float) -> bool:
	_t += 1
	if _t == 2:
		_inv = InventoryComponent.new()
		_inv.name = "Inv"
		root.add_child(_inv)
		return false
	if _t == 3:
		var eq_bp = _inv.backpack_equip_slot.get("item")
		print("EQUIP bp=", "null" if eq_bp == null else (eq_bp as ItemData).id,
			" cap=", _inv.get_backpack_capacity())
		print("CANISTERS ore=", _inv.ore_canister_slot.get("item") != null,
			" slag=", str(_inv.slag_canister_slot.get("meta", {}).get("slag", -1.0)),
			" o2=", _inv.o2_tank_slot.get("item") != null,
			" bat=", _inv.battery_slot.get("item") != null)
		var names: Array[String] = []
		for i in range(_inv.backpack_slots.size()):
			var s: Dictionary = _inv.backpack_slots[i]
			if s.get("item") != null:
				names.append("%d:%s x%d" % [i, (s["item"] as ItemData).id, int(s.get("count", 1))])
		print("BACKPACK size=", _inv.backpack_slots.size(), " -> ", ", ".join(names))
		var hb: Array[String] = []
		for i in range(_inv.hotbar_links.size()):
			var l: Dictionary = _inv.hotbar_links[i]
			if not str(l.get("container", "")).is_empty():
				hb.append("%d:%s#%d" % [i + 1, str(l["container"]), int(l["index"])])
		print("HOTBAR -> ", ", ".join(hb))
		print("SLOT1 -> ", str(_inv.get_selected_slot().get("item")))
		print("WEIGHT=", snappedf(_inv.get_total_weight(), 0.1))
		return true
	return false