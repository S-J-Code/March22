extends SceneTree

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
	call_deferred("_run")

func _run() -> void:
	var CD = preload("res://scripts/world/chunk_data.gd")
	var WM = preload("res://scripts/world/world_manager.gd")
	var Baker = preload("res://scripts/ui/item_icon_baker.gd")
	var ids: Array[String] = ["ore_lumit", "ore_vyaznik", "ore_aurit", "ore_korit", "ore_valf", "ore_piroklast", "ore_kriolit", "ore_nekrit", "ore_singulit"]
	for item_id in ids:
		var model: Node3D = Baker.build_item_model(item_id)
		ck(model != null and model.get_children().any(func(child): return child is MeshInstance3D), "3D модель " + item_id)
		if model != null:
			model.free()

	var wm = WM.new()
	wm.set_level_and_seed(1, 424242)
	var data = wm._get_or_create_data(Vector2i(0, 0))
	for x in range(2, 14):
		for z in range(2, 14):
			data.set_density(x, z, 255)
			data.set_material(x, z, CD.MaterialType.ROCK)
	data.set_material(5, 5, CD.MaterialType.ROCK)
	data.set_material(8, 5, CD.MaterialType.SLAG)
	var before_rock: int = data.get_density(5, 5)
	var before_slag: int = data.get_density(8, 5)
	wm.apply_brush(Vector3(5, 0, 5), 0.5, -52.0, -1, true, true, false, 1.0, [1.0, 5.0])
	wm.apply_brush(Vector3(8, 0, 5), 0.5, -52.0, -1, true, true, false, 1.0, [1.0, 5.0])
	ck(data.get_density(5, 5) < before_rock, "float whitelist добывает ROCK")
	ck(data.get_density(8, 5) < before_slag, "float whitelist добывает SLAG")

	for test_case in [
		{"pos": Vector3(5, 0, 8), "mat": CD.MaterialType.ORE_LUMIT},
		{"pos": Vector3(8, 0, 8), "mat": CD.MaterialType.ORE_KORIT},
		{"pos": Vector3(11, 0, 8), "mat": CD.MaterialType.HARD_ROCK},
		{"pos": Vector3(5, 0, 11), "mat": CD.MaterialType.ORE_VALF},
	]:
		var pos: Vector3 = test_case.pos
		var mat_id: int = test_case.mat
		var cell := Vector2i(roundi(pos.x), roundi(pos.z))
		data.set_density(cell.x, cell.y, 255)
		data.set_material(cell.x, cell.y, mat_id)
		var before: int = data.get_density(cell.x, cell.y)
		var res: Dictionary = wm.apply_brush(pos, 0.5, -52.0, -1, true, true, false, 1.0, [1, 5, 3, 7, 9], 0.35)
		if mat_id in [CD.MaterialType.ORE_LUMIT, CD.MaterialType.ORE_KORIT]:
			var slow_change: int = before - data.get_density(cell.x, cell.y)
			ck(slow_change > 0 and res.ore_collected.has(mat_id), "медленная добыча руды %d" % mat_id)
			data.set_density(cell.x, cell.y, 255)
			wm.apply_brush(pos, 0.5, -52.0, -1, true, true, false, 1.0, [1, 5, 3, 7, 9], 1.0)
			ck(slow_change < 255 - data.get_density(cell.x, cell.y), "множитель 0.35 замедляет руду %d" % mat_id)
		else:
			ck(data.get_density(cell.x, cell.y) == before and res.get("hit_hard_rock", false), "запрет материала %d с сигналом удара" % mat_id)

	data.set_material(11, 11, CD.MaterialType.BASALT)
	var basalt_hit: Dictionary = wm.apply_brush(Vector3(11, 0, 11), 0.5, -52.0, -1, true, true, false, 1.0, [1, 5, 3, 7, 9], 0.35)
	ck(basalt_hit.hit_hard_rock and data.get_density(11, 11) == 255, "сигнал для любого запрещённого материала")
	var mixed_hit: Dictionary = wm.apply_brush(Vector3(10.5, 0, 11), 0.75, -52.0, -1, true, true, false, 1.0, [1, 5, 3, 7, 9], 0.35)
	ck(not mixed_hit.hit_hard_rock and mixed_hit.rock_removed > 0, "смешанная кисть добывает разрешённую породу")

	# Изолированный узел проверяет тот же фильтр в очистке игл.
	for x in range(2, 14):
		for z in range(2, 14):
			data.set_density(x, z, 0)
	data.set_density(6, 6, 255)
	data.set_material(6, 6, CD.MaterialType.ROCK)
	var needle: Dictionary = wm.apply_brush(Vector3(6, 0, 6), 0.5, -1.0, -1, true, true, false, 1.0, [1.0, 5.0])
	ck(data.get_density(6, 6) == 0 and needle.rock_removed > 0, "очистка иглы использует float whitelist")
	wm.free()

	_test_player_swings()
	print("RESULT checks=%d fails=%d" % [checks, fails])
	quit(1 if fails > 0 else 0)


func _test_player_swings() -> void:
	var wm := WorldManager.new()
	wm.set_level_and_seed(1, 424242)
	root.add_child(wm)
	wm.set_process(false)
	wm.set_physics_process(false)
	var data: ChunkData = wm._get_or_create_data(Vector2i(0, 0))
	var player: PlayerController = (load("res://scenes/player.tscn") as PackedScene).instantiate()
	root.add_child(player)
	player.set_process(false)
	player.set_physics_process(false)
	player.position = Vector3(8.0, 0.0, 8.0)
	player.world_manager = wm
	var inv := InventoryComponent.new()
	root.add_child(inv)
	player.inventory = inv
	var db: Node = root.get_node("GameDB")
	inv.set_slot_direct("hand_right", 0, {"item": db.make_item_data("pickaxe_hatchet"), "count": 1, "meta": {"upgrade_lvl": 0}})
	inv.set_hotbar_link_ref(0, "hand_right", 0)
	inv.select_slot(0)
	ck(player._pickaxe_allowed_mats == [1, 5] and player._pickaxe_allowed_ore_mats == [3, 7, 9], "конфигурация кирки преобразована в int")
	ck(is_equal_approx(player._pickaxe_ore_drop_threshold, 180.0) and is_equal_approx(player._pickaxe_ore_dig_mult, 0.35), "загружены порог и скорость добычи")
	for mat_id in [ChunkData.MaterialType.ORE_LUMIT, ChunkData.MaterialType.ORE_KORIT]:
		for x in range(3, 14):
			for z in range(3, 14):
				data.set_density(x, z, 0 if z >= 8 else 255)
				data.set_material(x, z, ChunkData.MaterialType.EMPTY if z >= 8 else mat_id)
		player._pickaxe_ore_accum.clear()
		var pickup_count: int = 0
		var first_swing_count: int = -1
		var first_accum: float = 0.0
		for swing in range(80):
			player._melee_cd = 0.0
			player._try_swing_pickaxe()
			pickup_count = 0
			for child in wm.get_children():
				if child is WorldPickup and child.item_data.id == str(OreCatalog.ORE_DEFS[mat_id].id):
					pickup_count += 1
					ck(child.count == 1 and is_equal_approx(child.global_position.y, 0.55) and wm.get_material_at(child.global_position) == ChunkData.MaterialType.EMPTY, "кусок руды %d в свободной точке" % mat_id)
					var visual_found: bool = false
					for visual in child.get_children():
						if visual is Node3D and visual.get_children().any(func(mesh): return mesh is MeshInstance3D):
							visual_found = true
					ck(visual_found, "WorldPickup руды %d использует 3D-модель" % mat_id)
			if swing == 0:
				first_swing_count = pickup_count
				first_accum = float(player._pickaxe_ore_accum.get(mat_id, 0.0))
			if pickup_count > 0:
				break
		ck(first_swing_count == 0 and first_accum > 0.0 and first_accum < 180.0, "первый удар накапливает руду %d без выпадения" % mat_id)
		ck(pickup_count > 0 and float(player._pickaxe_ore_accum.get(mat_id, 0.0)) < 180.0, "удары киркой породили WorldPickup руды %d" % mat_id)
		for child in wm.get_children():
			if child is WorldPickup:
				child.free()
	player.free()
	inv.free()
	wm.free()
