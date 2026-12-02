extends SceneTree
# Расчленение киркой (MELEE): тушка остаётся лутом, части/обломки/лимит,
# обычная смерть (LASER) не расчленяет, зомби сохраняет торс/рюкзак.

var checks: int = 0
var fails: int = 0
const GIB = preload("res://scripts/enemies/enemy_gib.gd")


func ck(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  OK   ", label)
	else:
		fails += 1
		print("  FAIL ", label)


func _initialize() -> void:
	var db: Node = root.get_node_or_null("GameDB")
	if db != null and (db.items_db as Dictionary).is_empty():
		db.reload_all()

	var HC = preload("res://scripts/enemies/components/health_component.gd")

	var holder := Node3D.new()
	root.add_child(holder)

	# ── 1. CaveMite, MELEE + crit ───────────────────────────────
	var mite: EnemyBase = _make("cave_mite", holder, Vector3(0, 0, 0))
	ck(mite != null, "EnemyRegistry создаёт cave_mite")
	await process_frame
	await process_frame
	if mite == null:
		_finish()
		return
	mite.health.take_damage(999.0, Vector3.FORWARD, Vector3.ZERO, HC.DamageType.MELEE, true)
	await process_frame
	ck(mite.health.is_dead, "mite мёртв после MELEE")
	ck(mite.is_dismembered, "mite is_dismembered == true")
	ck(mite.is_in_group("lootable_corpses"), "mite остался в группе lootable_corpses")
	ck(mite.collision_layer == 8, "mite collision_layer == 8 (got %d)" % mite.collision_layer)
	ck(mite.get_loot_slot_count() > 0, "mite имеет слоты лута (got %d)" % mite.get_loot_slot_count())
	var hidden_limbs: int = _count_hidden_limbs(mite._model)
	ck(hidden_limbs >= 1, "скрыт хотя бы 1 detachable_limb на тушке (got %d)" % hidden_limbs)
	var gibs: int = _count_gibs(holder)
	ck(gibs >= 1, "заспавнились EnemyGib (got %d)" % gibs)
	var g = _first_gib(holder)
	ck(g != null and g.collision_layer == 0, "EnemyGib collision_layer == 0")
	ck(g != null and g.collision_mask == 3, "EnemyGib collision_mask == 3")

	# ── 2. CaveMite, LASER → обычная смерть ─────────────────────
	var mite2: EnemyBase = _make("cave_mite", holder, Vector3(4, 0, 0))
	await process_frame
	mite2.health.take_damage(999.0, Vector3.FORWARD, Vector3.ZERO, HC.DamageType.LASER, false)
	await process_frame
	ck(mite2.health.is_dead, "mite2 мёртв после LASER")
	ck(not mite2.is_dismembered, "LASER не расчленяет (is_dismembered == false)")

	# ── 3. PlayerZombie, MELEE + crit ───────────────────────────
	var zed: EnemyBase = _make("player_zombie", holder, Vector3(8, 0, 0))
	ck(zed != null, "EnemyRegistry создаёт player_zombie")
	await process_frame
	if zed != null:
		zed.health.take_damage(999.0, Vector3.FORWARD, Vector3.ZERO, HC.DamageType.MELEE, true)
		await process_frame
		ck(zed.health.is_dead, "zombie мёртв после MELEE")
		ck(zed.is_humanoid_corpse(), "zombie остаётся is_humanoid_corpse()")
		ck(zed.get_loot_slot_count() > 0, "zombie слоты лута целы (got %d)" % zed.get_loot_slot_count())
		ck(zed.is_in_group("lootable_corpses"), "zombie в lootable_corpses")
		var spec: Dictionary = zed.get_gore_spec()
		ck((spec.get("blood_color") as Color).is_equal_approx(Color(0.46, 0.12, 0.68)), "zombie blood_color фиолетовый")
		ck((spec.get("emit_color") as Color).is_equal_approx(Color(0.58, 0.20, 0.88)), "zombie emit_color")
		ck(is_equal_approx(float(spec.get("emit_energy", 0.0)), 0.55), "zombie emit_energy == 0.55")
		ck((spec.get("flesh_color") as Color).is_equal_approx(Color(0.20, 0.13, 0.26)), "zombie flesh_color")
		ck(int(spec.get("chunk_count", 0)) == 4, "zombie chunk_count == 4")
		var rig = zed._rig
		var hidden := 0
		if rig != null:
			for p in rig.get_dismemberable_parts():
				if not p.visible:
					hidden += 1
		ck(hidden >= 1, "у рига зомби скрыты отцепленные части (hidden=%d)" % hidden)
		ck(rig != null and rig._torso.visible, "торс зомби на месте")

	# ── 4. Лимит обломков ───────────────────────────────────────
	for i in range(30):
		var gib := GIB.new()
		holder.add_child(gib)
		GIB.register_gib(gib)
	await process_frame
	var active: int = _count_gibs_alive()
	ck(active <= GIB.MAX_ACTIVE_GIBS, "активных gibs <= %d (got %d)" % [GIB.MAX_ACTIVE_GIBS, active])

	# ── 5. <Freed Object> в списке обломков (регресс на .filter()) ──
	# До фикса register_gib() фильтровал типизированной лямбдой: на жёстко
	# освобождённом объекте падало «Cannot convert argument 1» + возвращал
	# нетипизированный Array для Array[EnemyGib].
	for i in range(3):
		var dead := GIB.new()
		holder.add_child(dead)
		GIB.register_gib(dead)
		dead.free()  # жёсткое освобождение, не queue_free()
	var fresh := GIB.new()
	holder.add_child(fresh)
	GIB.register_gib(fresh)
	ck(is_instance_valid(fresh), "register_gib() пережил free() старых обломков")
	ck(GIB._active_gibs.has(fresh), "новый gib попал в _active_gibs")
	var freed_left: int = 0
	for pooled in GIB._active_gibs:
		if not is_instance_valid(pooled):
			freed_left += 1
	ck(freed_left == 0, "в _active_gibs нет освобождённых объектов (got %d)" % freed_left)
	ck(GIB._active_gibs.size() <= GIB.MAX_ACTIVE_GIBS, "_active_gibs в пределах лимита после prune")

	# ── 6. GoreFX.warmup() в headless ───────────────────────────
	# В headless прогрев обязан выйти сразу: без частиц, без узла GoreWarmup и без ошибок.
	var GORE = preload("res://scripts/enemies/gore_fx.gd")
	GORE.warmup(holder, null)
	await process_frame
	ck(holder.get_node_or_null("GoreWarmup") == null, "GoreFX.warmup() в headless не создаёт узлов")
	ck(GORE._warmed_up == false, "GoreFX.warmup() в headless не включает флаг (нет компиляции)")

	_finish()


func _make(id: String, parent: Node, pos: Vector3) -> EnemyBase:
	var e: EnemyBase = EnemyRegistry.create(id)
	if e == null:
		return null
	e.position = pos
	parent.add_child(e)
	return e


func _count_hidden_limbs(node: Node) -> int:
	var n: int = 0
	if node == null:
		return 0
	if node is Node3D and node.has_meta("detachable_limb") and not (node as Node3D).visible:
		n += 1
	for ch in node.get_children():
		n += _count_hidden_limbs(ch)
	return n


func _count_gibs(node: Node) -> int:
	var n: int = 0
	for ch in node.get_children():
		if ch is GIB:
			n += 1
	return n


func _count_gibs_alive() -> int:
	var n: int = 0
	for g in GIB._active_gibs:
		if is_instance_valid(g):
			n += 1
	return n


func _first_gib(node: Node) -> Node:
	for ch in node.get_children():
		if ch is GIB:
			return ch
	return null


func _finish() -> void:
	print("RESULT checks=%d fails=%d" % [checks, fails])
	quit()
