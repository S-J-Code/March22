class_name CraftRecipes extends RefCounted
# Рецепты крафта из лута монстров и очищенных руд на базе.
# Читаются из GameDB (res://data/recipes.json) с безопасным фолбэком.


static func _db() -> Variant:
	var loop := Engine.get_main_loop()
	if loop is SceneTree and (loop as SceneTree).root != null:
		return (loop as SceneTree).root.get_node_or_null("GameDB")
	return null


const MAX_SUIT_REPAIR_RATIO_PER_STEP: float = 0.25


const SUIT_REPAIR_ID: String = "suit_repair"

static func suit_repair_steps_for(missing_ratio: float) -> int:
	var step := get_suit_repair_ratio_per_step()
	return ceili(clampf(missing_ratio, 0.0, 1.0) / step) if step > 0.0 else 0


# Older saved transactions carry an implicit single step.
static func suit_repair_steps_from_operation(operation: Dictionary) -> int:
	var raw: Variant = operation.get("repair_steps", 1)
	if not (raw is int or raw is float):
		return 0
	var steps := float(raw)
	if not is_finite(steps) or steps != floorf(steps) or steps < 1.0 or steps > suit_repair_steps_for(1.0):
		return 0
	return int(steps)


static func get_suit_repair_batch(steps: int) -> Array[Dictionary]:
	if steps <= 0:
		return []
	var ingredients := get_suit_repair_ingredients()
	for ingredient in ingredients:
		ingredient["count"] = int(ingredient["count"]) * steps
	return ingredients


static func get_suit_repair_ratio_per_step() -> float:
	var db: Variant = _db()
	if db == null:
		return MAX_SUIT_REPAIR_RATIO_PER_STEP
	var recipe: Dictionary = db.recipes_db.get(SUIT_REPAIR_ID, {})
	return clampf(float(recipe.get("integrity_ratio_per_step", MAX_SUIT_REPAIR_RATIO_PER_STEP)), 0.0, MAX_SUIT_REPAIR_RATIO_PER_STEP)


static func get_suit_repair_ingredients() -> Array[Dictionary]:
	var db: Variant = _db()
	if db != null:
		var raw: Variant = db.recipes_db.get(SUIT_REPAIR_ID, {}).get("ingredients", [])
		if raw is Array and not (raw as Array).is_empty():
			var out: Array[Dictionary] = []
			for ing in (raw as Array):
				if ing is Dictionary:
					var iid: String = str(ing.get("item_id", ""))
					out.append({
						"item_id": iid,
						"name": db.get_item_display_name(iid),
						"count": int(ing.get("count", 1)),
					})
			if not out.is_empty():
				return out
	return [
		{"item_id": "ore_korit", "name": "Корит", "count": 2},
		{"item_id": "mite_chitin", "name": "Хитин клеща", "count": 1},
		{"item_id": "ore_vyaznik", "name": "Вязник", "count": 1},
	]


static func get_all_recipes() -> Array[Dictionary]:
	var db: Variant = _db()
	if db != null:
		var raw_wb: Variant = db.recipes_db.get("workbench", [])
		if raw_wb is Array and not (raw_wb as Array).is_empty():
			var out: Array[Dictionary] = []
			for rec in (raw_wb as Array):
				if not (rec is Dictionary):
					continue
				var rid: String = str(rec.get("id", ""))
				var out_id: String = str(rec.get("out_item_id", ""))
				var module_slot := str(db.get_item_def(out_id).get("flashlight_slot", ""))
				if not module_slot.is_empty():
					var slots: Dictionary = db.get_weapon("flashlight").get("module_slots", {})
					if not slots.get(module_slot, {}).get("active", false):
						continue
				var title_fb: String = str(rec.get("title", rid))
				var title: String = db.t("RECIPE_%s_TITLE" % rid.to_upper(), title_fb)

				if not module_slot.is_empty():
					title = db.get_item_display_name(out_id)

				var ings: Array = []
				for ing in rec.get("ingredients", []):
					if ing is Dictionary:
						var iid: String = str(ing.get("item_id", ""))
						var ingredient := {
							"item_id": iid,
							"name": db.get_item_display_name(iid),
							"count": int(ing.get("count", 1)),
						}
						if ing.has("alternatives"):
							ingredient["alternatives"] = ing["alternatives"]
						ings.append(ingredient)

				var entry: Dictionary = {
					"id": rid,
					"title": title,
					"category": str(rec.get("category", "Расходники")),
					"ingredients": ings,
					"out_count": int(rec.get("out_count", 1)),
					"make_item": func() -> ItemData: return db.make_item_data(out_id),
				}
				if rec.has("out_meta") and rec["out_meta"] is Dictionary:
					entry["out_meta"] = (rec["out_meta"] as Dictionary).duplicate(true)
				out.append(entry)
			if not out.is_empty():
				return out

	return _fallback_recipes()


static func _fallback_recipes() -> Array[Dictionary]:
	return [
		{
			"id": "craft_patch",
			"title": "Заплатки костюма ×2",
			"category": "Расходники",
			"ingredients": [
				{"item_id": "mite_chitin", "name": "Хитин клеща", "count": 1},
				{"item_id": "ore_vyaznik", "name": "Вязник", "count": 2},
			],
			"out_count": 2,
			"make_item": func() -> ItemData:
				var it := ItemData.new()
				it.id = "patch_kit"; it.display_name = "Заплатка костюма"
				it.item_type = ItemData.ItemType.PATCH_KIT; it.max_stack = 8
				it.icon_color = Color(0.3, 0.8, 0.3); it.short_label = "PAT"; it.weight = 0.08
				return it,
		},
		{
			"id": "craft_flares",
			"title": "Файеры ×4",
			"category": "Расходники",
			"ingredients": [
				{"item_id": "ore_vyaznik", "name": "Вязник", "count": 1},
				{"item_id": "ore_lumit", "name": "Люмит", "count": 2},
				{"item_id": "ore_korit", "name": "Корит", "count": 4},
			],
			"out_count": 4,
			"make_item": func() -> ItemData:
				var it := ItemData.new()
				it.id = "flare"; it.display_name = "Файер"
				it.item_type = ItemData.ItemType.FLARE; it.max_stack = 16
				it.icon_color = Color(1.0, 0.6, 0.1); it.short_label = "FLR"; it.weight = 0.06
				return it,
		},
	]


static func get_recipe(recipe_id: String) -> Dictionary:
	for recipe in get_all_recipes():
		if recipe.get("id", "") == recipe_id:
			return recipe
	return {}

static func resolve_ingredients(recipe: Dictionary, choices: Dictionary) -> Dictionary:
	var resolved := recipe.duplicate()
	var ingredients: Array = []
	var index := 0
	for raw: Dictionary in recipe.get("ingredients", []):
		var ingredient := raw.duplicate()
		var selected := str(choices.get(str(index), raw.get("item_id", "")))
		if selected != str(raw.get("item_id", "")) and not (raw.get("alternatives", []) as Array).has(selected):
			return {}
		ingredient["item_id"] = selected
		ingredient["name"] = _db().get_item_display_name(selected) if _db() != null else selected
		ingredients.append(ingredient)
		index += 1
	resolved["ingredients"] = ingredients
	return resolved


static func get_categories() -> PackedStringArray:
	return PackedStringArray(["Все", "Расходники", "Контейнеры", "Оружие", "Фонарь", "Био-лаб"])


static func count_item_available(item_id: String, inv: InventoryComponent, chest: BaseStationsImpl.BaseChest) -> int:
	var total: int = inv.count_item_id(item_id) if inv != null else 0
	if chest:
		for s in chest.slots:
			var it: ItemData = s.get("item") as ItemData
			if it != null and it.id == item_id:
				total += int(s.get("count", 0))
	return total


static func consume_item(item_id: String, amount: int, inv: InventoryComponent, chest: BaseStationsImpl.BaseChest) -> bool:
	if count_item_available(item_id, inv, chest) < amount:
		return false
	var left: int = inv.consume_item_id(item_id, amount) if inv != null else amount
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
