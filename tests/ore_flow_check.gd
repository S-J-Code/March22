extends SceneTree
# Проверка, что все 9 руд идут через бурение под своим ключом MaterialType и раскладываются
# по своим записям в канистре (та же схема, что использует PlayerController).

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
	var OC = preload("res://scripts/inventory/ore_catalog.gd")
	var INV = preload("res://scripts/inventory/inventory_component.gd")
	var BCFG = preload("res://scripts/world/biome_config.gd")
	var CN = preload("res://scripts/world/chunk_node.gd")
	var CM = preload("res://scripts/world/chunk_mesher.gd")
	var WM = preload("res://scripts/world/world_manager.gd")

	var mats: Array[int] = [
		CD.MaterialType.ORE_LUMIT, CD.MaterialType.ORE_VYAZNIK, CD.MaterialType.ORE_AURIT,
		CD.MaterialType.ORE_KORIT, CD.MaterialType.ORE_VALF, CD.MaterialType.ORE_PIROKLAST,
		CD.MaterialType.ORE_KRIOLIT, CD.MaterialType.ORE_NEKRIT, CD.MaterialType.ORE_SINGULIT,
	]

	var wm: WorldManager = WM.new()
	wm.set_level_and_seed(1, 424242)
	# Стартовый набор теперь строго из GameDB: в _initialize автолоад ещё не прогрелся
	var gdb: Node = root.get_node_or_null("GameDB")
	if gdb != null and (gdb.items_db as Dictionary).is_empty():
		gdb.reload_all()
	var inv: InventoryComponent = INV.new()
	inv._ready()
	inv.ore_canister_slot.meta["capacity"] = 1000.0   # тест: одна канистра на все 9 руд

	var wrong_mat: int = 0
	var no_key: int = 0
	var rock_leak: int = 0
	for m in mats:
		# готовим одиночный блок руды в чистой породе: (5,5) внутри чанка (0,0)
		var data: ChunkData = wm._get_or_create_data(Vector2i(0, 0))
		for lx in range(0, 11):
			for lz in range(0, 11):
				data.set_density(lx, lz, 0)
				data.set_material(lx, lz, CD.MaterialType.EMPTY)
		data.set_density(5, 5, 255)
		data.set_material(5, 5, m)

		var res: Dictionary = wm.apply_brush(Vector3(5.0, 0.0, 5.0), 0.9, -400.0, -1, true, true)
		var ore_d: Dictionary = res.get("ore_collected", {})
		if not ore_d.has(m):
			no_key += 1
			print("     нет ключа mat=", m, " получено: ", ore_d.keys())
		else:
			if float(ore_d[m]) <= 0.0:
				wrong_mat += 1
				print("     нулевое количество mat=", m)
			if ore_d.size() != 1:
				rock_leak += 1
				print("     лишние ключи для mat=", m, ": ", ore_d.keys())
			# та же строка, что в PlayerController: inventory.add_ore(k, ore_d[k] * ORE_INTAKE_RATE)
			for k in ore_d:
				if inv.can_mine_ore():
					inv.add_ore(k, float(ore_d[k]) * PlayerController.ORE_INTAKE_RATE)

	ck(no_key == 0, "все 9 руд возвращаются буром под своим ключом MaterialType")
	ck(wrong_mat == 0, "количество каждой руды > 0")
	ck(rock_leak == 0, "в ore_collected попадает только руда, без пустой породы")

	var breakdown: Dictionary = inv.get_ore_breakdown()
	var keys_ok: bool = breakdown.size() == 9
	for m in mats:
		if not breakdown.has(m):
			keys_ok = false
			print("     в канистре нет ключа ", m)
	ck(keys_ok, "канистра раскладывает 9 руд по 9 отдельным ключам (got %d)" % breakdown.size())

	# не руда — не руда
	ck(not CD.is_ore(CD.MaterialType.ROCK) and not CD.is_ore(CD.MaterialType.HARD_ROCK) \
		and not CD.is_ore(CD.MaterialType.BEDROCK) and not CD.is_ore(CD.MaterialType.SLAG) \
		and not CD.is_ore(CD.MaterialType.BASALT) and not CD.is_ore(CD.MaterialType.EMPTY),
		"порода/бедрок/шлак/базальт не считаются рудой")

	# каталог покрывает ровно те 9 руд, что знает ChunkData
	var catalog_ok: bool = true
	for m in mats:
		var it: ItemData = OC.make_ore_item(m)
		if it.id != "ore_" + CD.get_ore_id_string(m):
			catalog_ok = false
			print("     id не совпадает: ", it.id, " vs ", CD.get_ore_id_string(m))
		if OC.get_ore_name(m) != CD.get_ore_display_name(m):
			catalog_ok = false
			print("     имя не совпадает для ", m)
	ck(catalog_ok, "OreCatalog совпадает с ChunkData по id и названиям всех 9 руд")

	# ── «Простая порода» разрабатывается в 2 раза медленнее (руда — как раньше) ──
	ck(is_equal_approx(WorldManager.PLAIN_ROCK_HARDNESS_MULT, 2.0), "множитель твёрдости простой породы = 2.0")
	var rock_fast: int = _dig_single(CD.MaterialType.ROCK, 1.0)
	var rock_slow: int = _dig_single(CD.MaterialType.ROCK, WorldManager.PLAIN_ROCK_HARDNESS_MULT)
	var ore_slow: int = _dig_single(CD.MaterialType.ORE_LUMIT, WorldManager.PLAIN_ROCK_HARDNESS_MULT)
	ck(rock_slow > 0 and rock_slow * 2 == rock_fast,
		"порода снимается вдвое медленнее (%d против %d за тот же удар)" % [rock_slow, rock_fast])
	ck(ore_slow > 0, "руда продолжает добываться (%d за удар)" % ore_slow)

	# ── Независимость контейнеров: can_mine_rock() только от бака шлака,
	#    can_mine_ore() только от канистры руды ──
	var ore_saved: Dictionary = inv.ore_canister_slot
	var slag_saved: Dictionary = inv.slag_canister_slot
	inv.ore_canister_slot = inv._empty_slot()
	inv.slag_canister_slot = inv._empty_slot()
	ck(not inv.can_mine_rock(), "нет бака шлака -> can_mine_rock() = false")
	ck(not inv.can_mine_ore(), "нет канистры руды -> can_mine_ore() = false")
	ck(inv.add_slag(10.0) == 0.0, "add_slag() без бака возвращает 0.0")
	ck(inv.add_ore(CD.MaterialType.ORE_LUMIT, 10.0) == 0.0, "add_ore() без канистры возвращает 0.0")

	inv.slag_canister_slot = slag_saved
	inv.slag_canister_slot["meta"] = {
		"capacity": 100.0, "slag": 0.0, "max_durability": 100.0, "durability": 100.0,
	}
	inv.ore_canister_slot = inv._empty_slot()
	ck(inv.can_mine_rock(), "есть бак шлака, нет руды -> can_mine_rock() = true")
	ck(not inv.can_mine_ore(), "есть бак шлака, нет руды -> can_mine_ore() = false")

	inv.ore_canister_slot = ore_saved
	inv.ore_canister_slot["meta"] = {
		"capacity": 100.0, "total": 0.0, "ores": {}, "max_durability": 100.0, "durability": 100.0,
	}
	inv.slag_canister_slot = inv._empty_slot()
	ck(inv.can_mine_ore(), "есть канистра руды, нет шлака -> can_mine_ore() = true")
	ck(not inv.can_mine_rock(), "есть канистра руды, нет шлака -> can_mine_rock() = false")

	# Полный бак/канистра: соответствующий can_mine_* выключается, соседний остаётся.
	inv.slag_canister_slot = slag_saved
	inv.slag_canister_slot["meta"] = {
		"capacity": 100.0, "slag": 100.0, "max_durability": 100.0, "durability": 100.0,
	}
	inv.ore_canister_slot["meta"]["total"] = 100.0
	ck(not inv.can_mine_rock(), "полный бак шлака -> can_mine_rock() = false")
	ck(not inv.can_mine_ore(), "полная канистра -> can_mine_ore() = false")
	inv.ore_canister_slot["meta"]["total"] = 0.0
	ck(inv.can_mine_ore(), "полный бак не блокирует канистру руды")

	print("RESULT checks=%d fails=%d" % [checks, fails])
	quit()


# Сколько единиц материала снимает один удар по одиночному блоку. Блок окружён
# плотной породой, поэтому чистка «игл» его не трогает и замер честный.
# strength подобран так, что деление на твёрдость даёт целое число без разброса.
func _dig_single(mat: int, rock_mult: float) -> int:
	var CD = preload("res://scripts/world/chunk_data.gd")
	var WM = preload("res://scripts/world/world_manager.gd")
	var wm: WorldManager = WM.new()
	wm.set_level_and_seed(1, 424242)
	var data: ChunkData = wm._get_or_create_data(Vector2i(0, 0))
	for lx in range(0, 9):
		for lz in range(0, 9):
			data.set_density(lx, lz, 255)
			data.set_material(lx, lz, CD.MaterialType.ROCK)
	data.set_material(4, 4, mat)
	wm.apply_brush(Vector3(4.0, 0.0, 4.0), 0.5, -200.0, -1, true, true, false, rock_mult)
	var left: int = data.get_density(4, 4)
	wm.free()
	return 255 - left
