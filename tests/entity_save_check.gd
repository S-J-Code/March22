extends SceneTree
# Сквозная проверка: убитые монстры не оживают, их трупы с лутом и выброшенные
# на пол предметы восстанавливаются на уровне после перезагрузки.

const CD = preload("res://scripts/world/chunk_data.gd")
const OC = preload("res://scripts/inventory/ore_catalog.gd")

var main: Node = null
var t: int = 0
var checks: int = 0
var fails: int = 0
var phase: String = ""
var started_ms: int = 0

var killed_key: String = ""
var killed_id: String = ""
var killed_pos: Vector3 = Vector3.ZERO
var dropped_pos: Vector3 = Vector3.ZERO
var live_enemies_before: int = 0

const TEST_SLOT: String = "__entity_test"


func ck(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  OK   ", label)
	else:
		fails += 1
		print("  FAIL ", label)


func _initialize() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	started_ms = Time.get_ticks_msec()


func _corpses_of(wm) -> Array:
	var out: Array = []
	for n in get_nodes_in_group("lootable_corpses"):
		if is_instance_valid(n) and wm.is_ancestor_of(n):
			out.append(n)
	return out


func _pickups_of(wm) -> Array:
	var out: Array = []
	for n in get_nodes_in_group("world_pickups"):
		if is_instance_valid(n) and wm.is_ancestor_of(n):
			out.append(n)
	return out


func _live_with_key(wm, key: String) -> int:
	var n: int = 0
	for coord in wm._chunk_enemies.keys():
		for e in wm._chunk_enemies[coord]:
			if is_instance_valid(e) and str(e.spawn_key) == key:
				n += 1
	return n


func _physics_process(_delta: float) -> bool:
	t += 1
	if t < 5:
		return false

	if t == 5:
		main.save_manager.create_new_game(TEST_SLOT, 555001)
		main._enter_level_session(1)
		phase = "mine1"
		return false

	if main._is_transitioning:
		return false

	# ══════════ Первый спуск: убиваем монстра, бросаем предмет ══════════
	if phase == "mine1" and main.current_level == 1 and main.world_manager != null:
		var wm = main.world_manager
		phase = "mine1_done"

		# ищем живого монстра в загруженных чанках
		var victim = null
		var victim_coord := Vector2i.ZERO
		for coord in wm._chunk_enemies.keys():
			for e in wm._chunk_enemies[coord]:
				if is_instance_valid(e) and not e.is_dead() and not str(e.spawn_key).is_empty():
					victim = e
					victim_coord = coord
					break
			if victim != null:
				break
		ck(victim != null, "найден живой монстр для теста")
		if victim == null:
			main._enter_level_session(0)
			return false

		killed_key = str(victim.spawn_key)
		killed_id = str(victim.enemy_id)
		killed_pos = victim.global_position
		live_enemies_before = _live_with_key(wm, killed_key)
		print("     жертва: %s key=%s pos=(%.1f, %.1f)" % [killed_id, killed_key, killed_pos.x, killed_pos.z])

		victim.take_damage(9999.0)
		ck(victim.is_dead(), "монстр убит")
		ck(wm.is_spawn_killed(killed_key), "ключ убитого зарегистрирован в мире")
		victim.set_loot_slot(0, {"item": OC.make_ore_item(CD.MaterialType.ORE_KORIT), "count": 3, "meta": {}})
		ck(victim.has_any_loot(), "в трупе есть лут (3 Корита)")

		# бросаем предмет на пол
		dropped_pos = Vector3(killed_pos.x + 2.0, 0.6, killed_pos.z + 1.0)
		wm.spawn_pickup(OC.make_ore_item(CD.MaterialType.ORE_AURIT), 5, dropped_pos, Vector3.ZERO)
		ck(_pickups_of(wm).size() >= 1, "предмет выброшен на пол")

		# выгружаем чанк с трупом: узел исчезнет, но запись должна сохраниться
		wm._unload_chunk(victim_coord)
		ck(wm._corpse_records.has(killed_key), "запись трупа снята перед выгрузкой чанка")

		main._save_all_state()
		var ent: Dictionary = (main.save_manager.data.get("level_entities", {}) as Dictionary).get("1", {})
		var dead_list: Array = ent.get("dead_spawns", [])
		ck(dead_list.has(killed_key), "ключ убитого записан в сейв (%d записей)" % dead_list.size())
		var corpses: Array = ent.get("corpses", [])
		var found_corpse: Dictionary = {}
		for c in corpses:
			if str((c as Dictionary).get("spawn_key", "")) == killed_key:
				found_corpse = c
		ck(not found_corpse.is_empty(), "труп из выгруженного чанка попал в сейв (%d трупов)" % corpses.size())
		if not found_corpse.is_empty():
			var slots: Array = found_corpse.get("slots", [])
			var first: Dictionary = (slots[0] as Dictionary) if slots.size() > 0 else {}
			ck(str((first.get("item", {}) as Dictionary).get("id", "")) == "ore_korit" and int(first.get("count", 0)) == 3,
				"лут трупа сохранён (3 Корита)")
		ck((ent.get("pickups", []) as Array).size() >= 1, "выброшенный предмет попал в сейв")

		phase = "to_base"
		main._enter_level_session(0)
		return false

	if phase == "to_base" and main.current_level == 0 and main.base_world != null:
		phase = "mine2"
		main._enter_level_session(1)
		return false

	# ══════════ Второй спуск: убитый не ожил, труп и предмет на месте ══════════
	if phase == "mine2" and main.current_level == 1 and main.world_manager != null:
		var wm = main.world_manager
		phase = "mine2_done"

		ck(wm.is_spawn_killed(killed_key), "после перезагрузки ключ убитого в списке мёртвых")
		ck(_live_with_key(wm, killed_key) == 0,
			"монстр с этим ключом не заспавнился заново (живых: %d)" % _live_with_key(wm, killed_key))

		var live_total: int = 0
		for coord in wm._chunk_enemies.keys():
			for e in wm._chunk_enemies[coord]:
				if is_instance_valid(e) and not e.is_dead():
					live_total += 1
		ck(live_total > 0, "остальные монстры уровня живы и на месте (%d)" % live_total)

		var corpse = null
		for c in _corpses_of(wm):
			if str(c.spawn_key) == killed_key:
				corpse = c
		ck(corpse != null, "труп восстановлен на уровне")
		if corpse != null:
			ck(corpse.is_dead(), "восстановленный труп мёртв")
			ck(not corpse.is_physics_processing(), "у восстановленного трупа выключена физика")
			ck(absf(corpse.global_position.x - killed_pos.x) < 0.1 and absf(corpse.global_position.z - killed_pos.z) < 0.1,
				"труп лежит там же (%.1f, %.1f)" % [corpse.global_position.x, corpse.global_position.z])
			var sd: Dictionary = corpse.get_loot_slot(0)
			var it: ItemData = sd.get("item") as ItemData
			ck(it != null and it.id == "ore_korit" and int(sd.get("count", 0)) == 3,
				"лут трупа восстановлен (3 Корита)")
			ck(str(corpse.enemy_id) == killed_id, "вид монстра сохранён (%s)" % str(corpse.enemy_id))

		var pickup_found: bool = false
		for p in _pickups_of(wm):
			if p.item_data != null and p.item_data.id == "ore_aurit" and int(p.count) == 5 \
				and absf(p.global_position.x - dropped_pos.x) < 0.6 and absf(p.global_position.z - dropped_pos.z) < 0.6:
				pickup_found = true
		ck(pickup_found, "выброшенный предмет лежит на том же месте (5 Аурита)")

		# труп с лутом попадает в следующий сейв (история не теряется)
		main._save_all_state()
		var ent2: Dictionary = (main.save_manager.data.get("level_entities", {}) as Dictionary).get("1", {})
		var still: bool = false
		for c2 in ent2.get("corpses", []):
			if str((c2 as Dictionary).get("spawn_key", "")) == killed_key:
				still = true
		ck(still, "труп остаётся в сейве при повторном сохранении")

		DirAccess.remove_absolute("user://saves/%s.json" % TEST_SLOT)
		print("RESULT checks=%d fails=%d" % [checks, fails])
		return true

	if Time.get_ticks_msec() - started_ms > 90000:
		ck(false, "таймаут, фаза=%s lvl=%d" % [phase, main.current_level])
		print("RESULT checks=%d fails=%d" % [checks, fails])
		return true

	return false