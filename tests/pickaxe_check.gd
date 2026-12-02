extends SceneTree
# Кирка-топорик (pickaxe_hatchet): данные GameDB, стартовый пояс, экипировка в руку,
# апгрейд 0..3 (урон/вес), копание ТОЛЬКО мягкой породы (ROCK/SLAG — не HARD_ROCK и не руда)
# и наличие 4 звуков. Копание проверяется тем же вызовом кисти, что делает _try_swing_pickaxe.

var checks: int = 0
var fails: int = 0


func ck(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  OK   ", label)
	else:
		fails += 1
		print("  FAIL ", label)


func _initialize() -> void:
	var CD = preload("res://scripts/world/chunk_data.gd")
	var ID = preload("res://scripts/inventory/item_data.gd")
	var INV = preload("res://scripts/inventory/inventory_component.gd")
	var WM = preload("res://scripts/world/world_manager.gd")

	# Автолоад GameDB в _initialize ещё не прогрет — данные читались бы пустыми
	var db: Node = root.get_node_or_null("GameDB")
	if db == null:
		ck(false, "автолоад GameDB доступен")
		print("RESULT checks=%d fails=%d" % [checks, fails])
		quit()
		return
	if (db.items_db as Dictionary).is_empty():
		db.reload_all()

	# ── 1. Данные предмета, стартовый пояс, экипировка ──────────
	var it: ItemData = db.make_item_data("pickaxe_hatchet")
	ck(it != null, "GameDB.make_item_data('pickaxe_hatchet') возвращает предмет")
	if it == null:
		print("RESULT checks=%d fails=%d" % [checks, fails])
		quit()
		return
	ck(it.item_type == ID.ItemType.MELEE_PICKAXE, "тип предмета — MELEE_PICKAXE (got %d)" % int(it.item_type))
	ck(is_equal_approx(it.weight, 1.6), "базовый вес 1.60 кг (got %.2f)" % it.weight)
	ck(ID.ItemType.has("MELEE_PICKAXE"), "ItemType.MELEE_PICKAXE зарегистрирован в enum")

	var weapon: Dictionary = db.get_weapon("pickaxe_hatchet")
	ck(not weapon.is_empty(), "weapons_tools.json содержит секцию pickaxe_hatchet")
	ck(int(weapon.get("max_upgrade_tier", 0)) == 4, "максимальный уровень кирки = 4")
	var by_level: Variant = weapon.get("allowed_materials_by_level", {})
	ck(by_level is Dictionary and (by_level as Dictionary).has("0") and (by_level as Dictionary).has("4"),
		"allowed_materials_by_level содержит уровни 0..4")
	var lvl0: Array = (by_level as Dictionary).get("0", []) if by_level is Dictionary else []
	ck(lvl0.size() == 5 and int(lvl0[0]) == CD.MaterialType.ROCK and int(lvl0[1]) == CD.MaterialType.SLAG,
		"уровень +0 копает ROCK и SLAG (got %s)" % str(lvl0))

	# Кирку больше не выдают в стартовом поясе (стартовый набор вернули по ТЗ плагина),
	# поэтому её путь получения — крафт на верстаке.
	var craft_ok: bool = false
	for r in (db.recipes_db.get("workbench", []) as Array):
		if r is Dictionary and str(r.get("out_item_id", "")) == "pickaxe_hatchet":
			craft_ok = true
	ck(craft_ok, "кирка крафтится на верстаке (craft_pickaxe_hatchet)")

	var inv: InventoryComponent = INV.new()
	inv._ready()
	# Восстановленный стартовый набор занимает обе руки (бур + пистолет) — освобождаем их,
	# чтобы быстрая замена положила кирку предсказуемо в правую руку.
	inv.set_slot_direct("hand_right", 0, {"item": null, "count": 0, "meta": {}})
	inv.set_slot_direct("hand_left", 0, {"item": null, "count": 0, "meta": {}})
	# Кладём кирку в пояс вручную — дальше проверяем экипировку из пояса в руку
	inv.set_slot_direct("belt", 2, {"item": it, "count": 1, "meta": {"upgrade_lvl": 0}})
	var belt_item: ItemData = inv.belt_slots[2].get("item") as ItemData
	ck(belt_item != null and belt_item.id == "pickaxe_hatchet", "кирка лежит в поясе (слот 2)")
	ck(inv.quick_swap_equipment_from("belt", 2), "кирка экипируется из пояса в руку")
	var hand_item: ItemData = inv.hand_right_slot.get("item") as ItemData
	ck(hand_item != null and hand_item.id == "pickaxe_hatchet", "после быстрой замены кирка в hand_right")
	ck(InventoryComponent.is_hand_weapon_type(ID.ItemType.MELEE_PICKAXE),
		"кирка считается ручным оружием (is_hand_weapon_type)")

	# ── 2. Апгрейд 0..3: урон и вес ─────────────────────────────
	# Баланс берётся из weapons_tools.json: damage 8.0, damage_per_upgrade 1.5,
	# weight_reduction_per_upgrade 0.20 (вес 1.60 -> 0.80).
	var exp_dmg: Array[float] = [8.0, 9.5, 11.0, 12.5, 14.0]
	var exp_w: Array[float] = [1.60, 1.40, 1.20, 1.00, 0.80]
	var stats_ok: bool = true
	for lvl in range(5):
		var st: Dictionary = InventoryComponent.get_pickaxe_stats(it, {"upgrade_lvl": lvl})
		if not is_equal_approx(float(st["damage"]), exp_dmg[lvl]) \
			or not is_equal_approx(float(st["weight"]), exp_w[lvl]) \
			or int(st["level"]) != lvl or int(st["max_level"]) != 4:
			stats_ok = false
			print("     lvl %d: урон %.2f (ждём %.2f), вес %.2f (ждём %.2f), max %d"
				% [lvl, float(st["damage"]), exp_dmg[lvl], float(st["weight"]), exp_w[lvl], int(st["max_level"])])
	ck(stats_ok, "get_pickaxe_stats: урон 8/9.5/11/12.5/14 и вес 1.60/1.40/1.20/1.00/0.80 на уровнях 0..4")

	var found: Dictionary = inv.find_upgradable_pickaxe()
	ck(not found.is_empty() and str(found.get("container", "")) == "hand_right",
		"find_upgradable_pickaxe находит кирку в руке (got %s)" % str(found))
	ck(inv.upgrade_pickaxe_in_slot("hand_right", 0), "upgrade_pickaxe_in_slot поднимает уровень")
	ck(int((inv.hand_right_slot.get("meta", {}) as Dictionary).get("upgrade_lvl", 0)) == 1,
		"уровень кирки в руке стал +1")
	inv.upgrade_pickaxe_in_slot("hand_right", 0)
	inv.upgrade_pickaxe_in_slot("hand_right", 0)
	inv.upgrade_pickaxe_in_slot("hand_right", 0)
	var st4: Dictionary = InventoryComponent.get_pickaxe_stats(hand_item, inv.hand_right_slot.get("meta", {}) as Dictionary)
	ck(int(st4["level"]) == 4, "кирка доведена до +4 (got %d)" % int(st4["level"]))
	ck(not inv.upgrade_pickaxe_in_slot("hand_right", 0), "на +4 апгрейд больше не проходит (потолок tier)")

	# ── 3. get_material_at по реальному миру ────────────────────
	# Чанк (0,0) целиком вырезан стартовой площадкой лифта — берём соседний (1,1).
	var wm: WorldManager = WM.new()
	wm.set_level_and_seed(1, 424242)
	var target_coord := Vector2i(1, 1)
	var data: ChunkData = wm._get_or_create_data(target_coord)
	var origin := Vector3(float(target_coord.x * ChunkData.CHUNK_SIZE), 0.0, float(target_coord.y * ChunkData.CHUNK_SIZE))

	var solid := Vector2i(-1, -1)
	var hole := Vector2i(-1, -1)
	for lx in range(ChunkData.CHUNK_SIZE):
		for lz in range(ChunkData.CHUNK_SIZE):
			var d: int = data.get_density(lx, lz)
			if d >= ChunkData.ISO_LEVEL and data.get_material(lx, lz) != ChunkData.MaterialType.EMPTY:
				if solid.x < 0:
					solid = Vector2i(lx, lz)
			elif d < ChunkData.ISO_LEVEL and hole.x < 0:
				hole = Vector2i(lx, lz)

	if solid.x >= 0:
		var wp: Vector3 = origin + Vector3(float(solid.x), 0.0, float(solid.y))
		var expect: int = data.get_material(solid.x, solid.y)
		ck(wm.get_material_at(wp) == expect,
			"get_material_at возвращает материал сплошной ячейки %s (%d == %d)" % [str(solid), wm.get_material_at(wp), expect])
	else:
		ck(false, "найдена сплошная ячейка породы в чанке (1,1)")

	if hole.x >= 0:
		var hp: Vector3 = origin + Vector3(float(hole.x), 0.0, float(hole.y))
		ck(wm.get_material_at(hp) == ChunkData.MaterialType.EMPTY,
			"get_material_at в пустоте возвращает EMPTY")
	else:
		ck(false, "найдена пустая ячейка в чанке (1,1)")

	var chunks_before: int = wm.chunk_data_map.size()
	ck(wm.get_material_at(Vector3(9999.0, 0.0, 9999.0)) == ChunkData.MaterialType.EMPTY,
		"get_material_at в неисследованном чанке = EMPTY")
	ck(wm.chunk_data_map.size() == chunks_before,
		"get_material_at не генерирует чанки (было %d, стало %d)" % [chunks_before, wm.chunk_data_map.size()])
	wm.free()

	# ── 4. Копание: ROCK/SLAG — да, HARD_ROCK/ORE — нет ─────────
	# Фикстура: 4 одиночные ячейки разных материалов в плотной породе. Радиус кирки 0.95 м
	# на метровых ячейках достаёт ровно до центральной, поэтому удары независимы.
	var wm2: WorldManager = WM.new()
	wm2.set_level_and_seed(1, 424242)
	var d2: ChunkData = wm2._get_or_create_data(Vector2i(0, 0))
	for lx in range(2, 14):
		for lz in range(2, 14):
			d2.set_density(lx, lz, 255)
			d2.set_material(lx, lz, CD.MaterialType.ROCK)
	d2.set_material(5, 5, CD.MaterialType.ROCK)
	d2.set_material(8, 5, CD.MaterialType.SLAG)
	d2.set_material(5, 8, CD.MaterialType.HARD_ROCK)
	d2.set_material(8, 8, CD.MaterialType.ORE_KORIT)

	var whitelist: Array = [CD.MaterialType.ROCK, CD.MaterialType.SLAG]
	var before_rock: int = d2.get_density(5, 5)
	var before_slag: int = d2.get_density(8, 5)
	var before_hard: int = d2.get_density(5, 8)
	var before_ore: int = d2.get_density(8, 8)

	# Тот же вызов, что в PlayerController._try_swing_pickaxe: (pos, radius, -strength, -1, true, false, true, -1.0, whitelist)
	wm2.apply_brush(Vector3(5.0, 0.0, 5.0), 0.95, -42.0, -1, true, false, true, -1.0, whitelist)
	wm2.apply_brush(Vector3(8.0, 0.0, 5.0), 0.95, -42.0, -1, true, false, true, -1.0, whitelist)
	wm2.apply_brush(Vector3(5.0, 0.0, 8.0), 0.95, -42.0, -1, true, false, true, -1.0, whitelist)
	wm2.apply_brush(Vector3(8.0, 0.0, 8.0), 0.95, -42.0, -1, true, false, true, -1.0, whitelist)

	ck(d2.get_density(5, 5) < before_rock,
		"кирка скалывает ROCK (было %d, стало %d)" % [before_rock, d2.get_density(5, 5)])
	ck(d2.get_density(8, 5) < before_slag,
		"кирка скалывает SLAG (было %d, стало %d)" % [before_slag, d2.get_density(8, 5)])
	ck(d2.get_density(5, 8) == before_hard,
		"HARD_ROCK не разрушается (было %d, стало %d)" % [before_hard, d2.get_density(5, 8)])
	ck(d2.get_density(8, 8) == before_ore,
		"ORE_KORIT не разрушается (было %d, стало %d)" % [before_ore, d2.get_density(8, 8)])
	wm2.free()

	# Контроль (защита от вырожденного теста): БЕЗ белого списка та же кисть съедает HARD_ROCK.
	var wm3: WorldManager = WM.new()
	wm3.set_level_and_seed(1, 424242)
	var d3: ChunkData = wm3._get_or_create_data(Vector2i(0, 0))
	for lx in range(0, 9):
		for lz in range(0, 9):
			d3.set_density(lx, lz, 255)
			d3.set_material(lx, lz, CD.MaterialType.ROCK)
	d3.set_material(4, 4, CD.MaterialType.HARD_ROCK)
	wm3.apply_brush(Vector3(4.0, 0.0, 4.0), 0.5, -200.0, -1, true, true)
	ck(d3.get_density(4, 4) < 255,
		"контроль: без белого списка HARD_ROCK пробивается (значит фильтр и есть защита)")
	wm3.free()

	# ── 5. Звуки и целостность базы ─────────────────────────────
	var snds: Array[String] = ["pickaxe_swing", "pickaxe_hit_flesh", "pickaxe_hit_rock", "pickaxe_clang"]
	var sm_txt: String = FileAccess.get_file_as_string("res://scripts/audio/sound_manager.gd")
	for snd in snds:
		ck(FileAccess.file_exists("res://assets/sfx/%s.wav" % snd), "звук %s.wav существует" % snd)
	for snd in snds:
		ck(sm_txt.contains("\"%s\"" % snd), "SoundManager предзагружает %s" % snd)

	var errs: PackedStringArray = db.validate_all()
	ck(errs.is_empty(), "GameDB.validate_all() без ошибок (got %d)" % errs.size())
	for e in errs:
		print("     ", e)

	print("RESULT checks=%d fails=%d" % [checks, fails])
	quit()
