extends SceneTree
# Проверка пакета UI/графики: 3 архетипа руды, летящие цифры урона, чат-лента оповещений,
# верхняя панель баффов/дебаффов, 2 вкладки окна персонажа и чёрный фон мира шахты.
# Запуск: godot --headless --path <proj> --script res://tests/ui_pack_check.gd

var checks: int = 0
var fails: int = 0
var _stage: int = 0

var _wm: WorldManager = null
var _surv: SuitSurvivalComponent = null
var _inv: InventoryComponent = null
var _stats: PlayerStatsComponent = null


func ck(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  OK   ", label)
	else:
		fails += 1
		print("  FAIL ", label)


func _initialize() -> void:
	print("── Пакет UI/графики: руды, урон, лента, баффы, вкладки, фон ──")
	_stage = 1


func _physics_process(_delta: float) -> bool:
	if _stage == 1:
		_stage = 2
		_ore_checks()
		_ui_checks()
		_damage_checks()
		_environment_checks()
		_shader_checks()
		_cleanup()
		print("")
		print("RESULT checks=%d fails=%d" % [checks, fails])
		return true
	return true


# ══════════════════════════════════════════════════════════════
#  1. Три архетипа руды
# ══════════════════════════════════════════════════════════════
func _ore_checks() -> void:
	print("── Архетипы руды (кристаллы / металлы / натёки) ──")

	var MT: int = 0
	ck(ChunkMesher._ore_archetype(ChunkData.MaterialType.ORE_LUMIT) == 0, "Люмит — кристалл-шпиль")
	ck(ChunkMesher._ore_archetype(ChunkData.MaterialType.ORE_KRIOLIT) == 0, "Криолит — кристалл-шпиль")
	ck(ChunkMesher._ore_archetype(ChunkData.MaterialType.ORE_SINGULIT) == 0, "Сингулит — кристалл-шпиль")
	ck(ChunkMesher._ore_archetype(ChunkData.MaterialType.ORE_VYAZNIK) == 2, "Вязник — натёк-кластер")
	ck(ChunkMesher._ore_archetype(ChunkData.MaterialType.ORE_NEKRIT) == 2, "Некрит — натёк-кластер")
	for m in [ChunkData.MaterialType.ORE_KORIT, ChunkData.MaterialType.ORE_VALF,
			ChunkData.MaterialType.ORE_AURIT, ChunkData.MaterialType.ORE_PIROKLAST]:
		ck(ChunkMesher._ore_archetype(m) == 1, "%s — металлическая жила" % ChunkData.get_ore_display_name(m))

	ck(ChunkMesher._ore_emission_alpha(ChunkData.MaterialType.ORE_SINGULIT)
			> ChunkMesher._ore_emission_alpha(ChunkData.MaterialType.ORE_AURIT),
		"Сингулит светится сильнее Аурита (%.2f > %.2f)" % [
			ChunkMesher._ore_emission_alpha(ChunkData.MaterialType.ORE_SINGULIT),
			ChunkMesher._ore_emission_alpha(ChunkData.MaterialType.ORE_AURIT)])
	ck(is_equal_approx(ChunkMesher._ore_emission_alpha(ChunkData.MaterialType.ORE_SINGULIT), 1.0), "Сингулит: свечение 1.0")
	ck(ChunkMesher._ore_emission_alpha(ChunkData.MaterialType.ORE_KORIT) <= 0.20, "Корит почти не светится (металл)")

	_wm = WorldManager.new()
	_wm.name = "UiPackWorldManager"
	root.add_child(_wm)
	_wm.set_level_and_seed(5, 77701)
	MT = ChunkData.MaterialType.ORE_SINGULIT

	var crystal_alphas: Dictionary = {}
	var metal_alphas: Dictionary = {}
	var blob_alphas: Dictionary = {}
	var nonempty: Dictionary = {}
	var size_ok: bool = true
	var total_ok: bool = true
	var covered: Dictionary = {}
	var ore_chunk := Vector2i(0, 0)
	var ore_transforms_count: int = 0

	for cz in range(1, 7):
		for cx in range(1, 7):
			var data: ChunkData = _wm._get_or_create_data(Vector2i(cx, cz))
			var res: Dictionary = ChunkMesher.build_chunk(data, _wm._cave_noise, _wm.biome)
			for key in ["ore_crystals", "ore_crystal_colors", "ore_metals", "ore_metal_colors", "ore_blobs", "ore_blob_colors"]:
				if not res.has(key):
					size_ok = false
			var cxf: Array = res.get("ore_crystals", [])
			var cc: PackedColorArray = res.get("ore_crystal_colors", PackedColorArray())
			var mxf: Array = res.get("ore_metals", [])
			var mc: PackedColorArray = res.get("ore_metal_colors", PackedColorArray())
			var bxf: Array = res.get("ore_blobs", [])
			var bc: PackedColorArray = res.get("ore_blob_colors", PackedColorArray())

			if cxf.size() != cc.size() or mxf.size() != mc.size() or bxf.size() != bc.size():
				size_ok = false
			if cxf.size() + mxf.size() + bxf.size() != (res.get("ore_transforms", []) as Array).size():
				total_ok = false
			if cxf.size() + mxf.size() + bxf.size() > 0 and ore_chunk.x == 0:
				ore_chunk = Vector2i(cx, cz)
				ore_transforms_count = cxf.size() + mxf.size() + bxf.size()

			if not cxf.is_empty():
				nonempty["crystals"] = true
				covered["crystals"] = true
			if not mxf.is_empty():
				nonempty["metals"] = true
			if not bxf.is_empty():
				nonempty["blobs"] = true
			for c in cc:
				crystal_alphas[c.a] = true
				covered["crystals"] = true
			for c in mc:
				metal_alphas[c.a] = true
				covered["metals"] = true
			for c in bc:
				blob_alphas[c.a] = true
				covered["blobs"] = true

	ck(size_ok, "трансформы и цвета каждого архетипа совпадают по размеру")
	ck(total_ok, "ore_transforms = кристаллы + металлы + натёки")
	ck(nonempty.size() >= 2, "в рейде встречается минимум 2 архетипа из 3 (%d)" % nonempty.size())
	ck(not crystal_alphas.is_empty(), "у кристаллов COLOR.a заполнен (%d значений)" % crystal_alphas.size())
	if nonempty.has("metals"):
		ck(not metal_alphas.is_empty(), "у металлических жил COLOR.a заполнен (%d значений)" % metal_alphas.size())
	else:
		ck(true, "металлические жилы в сэмпле не встретились — пропускаем проверку альф")
	if nonempty.has("blobs"):
		ck(not blob_alphas.is_empty(), "у натёков COLOR.a заполнен (%d значений)" % blob_alphas.size())
	else:
		ck(true, "натёки в сэмпле не встретились — пропускаем проверку альф")

	# Сила свечения каждого архетипа должна совпадать с emission_alpha из data/ores.json
	var decl: Dictionary = {0: [], 1: [], 2: []}
	var gdb: Node = root.get_node_or_null("GameDB")
	if gdb != null:
		for oid in (gdb.ores_db.get("ores", {}) as Dictionary).keys():
			var od: Dictionary = gdb.ores_db["ores"][oid]
			var mid: int = int(od.get("material_id", -1))
			var arch: int = ChunkMesher._ore_archetype(mid)
			if decl.has(arch):
				(decl[arch] as Array).append(float(od.get("emission_alpha", -1.0)))
	var bad_alpha: int = 0
	for pair in [[crystal_alphas, 0, "кристалл"], [metal_alphas, 1, "металл"], [blob_alphas, 2, "натёк"]]:
		var observed: Dictionary = pair[0]
		var allowed: Array = decl.get(pair[1], [])
		for a in observed.keys():
			var found: bool = false
			for av in allowed:
				if absf(float(av) - float(a)) < 0.01:
					found = true
					break
			if not found:
				bad_alpha += 1
				print("    альфа %.2f отсутствует в ores.json для архетипа %s" % [float(a), str(pair[2])])
	ck(bad_alpha == 0, "сила свечения руды берётся из data/ores.json (расхождений: %d)" % bad_alpha)

	# Меши и материалы архетипов
	ck(ChunkNode.get_ore_mesh(ChunkNode.ARCH_CRYSTALS) is CylinderMesh, "кристаллы — CylinderMesh (шпиль)")
	ck(ChunkNode.get_ore_mesh(ChunkNode.ARCH_METALS) is BoxMesh, "металлы — BoxMesh (гранёный блок)")
	ck(ChunkNode.get_ore_mesh(ChunkNode.ARCH_BLOBS) is SphereMesh, "натёки — SphereMesh (капля)")
	var cyl := ChunkNode.get_ore_mesh(ChunkNode.ARCH_CRYSTALS) as CylinderMesh
	ck(is_equal_approx(cyl.top_radius, 0.015) and is_equal_approx(cyl.bottom_radius, 0.12), "шпиль сужается кверху (0.015/0.12)")
	var metal_mat := ChunkNode.get_ore_material(ChunkNode.ARCH_METALS)
	ck(is_equal_approx(float(metal_mat.get_shader_parameter("ore_metallic")), 0.82), "металл блестит (METALLIC 0.82)")
	ck(is_equal_approx(float(metal_mat.get_shader_parameter("ore_roughness")), 0.24), "металл гладкий (ROUGHNESS 0.24)")

	# Три MultiMeshInstance3D на чанк
	ck(ore_chunk.x != 0 and ore_transforms_count > 0, "найден чанк с рудой для проверки слоёв (%s, %d шт.)" % [str(ore_chunk), ore_transforms_count])
	var data0: ChunkData = _wm._get_or_create_data(ore_chunk)
	var res0: Dictionary = ChunkMesher.build_chunk(data0, _wm._cave_noise, _wm.biome)
	var node := ChunkNode.new()
	root.add_child(node)
	node.rebuild(data0, _wm._cave_noise, _wm.wall_material, _wm.liquid_material, _wm.biome)
	ck(node.ore_multimesh != null and node.ore_multimesh.name == "OreCrystals", "слой OreCrystals построен")
	ck(node.ore_metals_multimesh != null and node.ore_metals_multimesh.name == "OreMetals", "слой OreMetals построен")
	ck(node.ore_blobs_multimesh != null and node.ore_blobs_multimesh.name == "OreBlobs", "слой OreBlobs построен")
	ck(node.ore_multimesh.multimesh.use_colors, "MultiMesh.use_colors включён (цвет на инстанс)")
	ck(node.get_total_ore_instances() == (res0.get("ore_transforms", []) as Array).size() and node.get_total_ore_instances() > 0,
		"сумма инстансов трёх слоёв = число кристаллов чанка (%d)" % node.get_total_ore_instances())
	var crystals_shown: int = node.ore_multimesh.multimesh.instance_count
	var metals_shown: int = node.ore_metals_multimesh.multimesh.instance_count
	var blobs_shown: int = node.ore_blobs_multimesh.multimesh.instance_count
	ck(crystals_shown + metals_shown + blobs_shown == node.get_total_ore_instances(),
		"руда разложена по своим слоям (кристаллы %d / металлы %d / натёки %d)" % [crystals_shown, metals_shown, blobs_shown])
	ck(not node.ore_multimesh.multimesh.mesh is BoxMesh, "слой кристаллов использует не бокс")
	root.remove_child(node)
	node.free()

	# Пол получает уровень для биомных вкраплений
	var floor_mat := ShaderMaterial.new()
	floor_mat.shader = load("res://shaders/cave_floor.gdshader")
	_wm.set_floor_material(floor_mat)
	ck(int(floor_mat.get_shader_parameter("biome_level")) == _wm.current_level,
		"полу передан biome_level уровня (%s)" % str(floor_mat.get_shader_parameter("biome_level")))


# ══════════════════════════════════════════════════════════════
#  2. Чат-лента, верхняя панель баффов, 2 вкладки окна персонажа
# ══════════════════════════════════════════════════════════════
func _ui_checks() -> void:
	print("── Чат-лента, баффы сверху, 2 вкладки окна персонажа ──")

	_inv = InventoryComponent.new()
	_inv.name = "UiPackInventory"
	root.add_child(_inv)
	_stats = PlayerStatsComponent.new()
	_stats.name = "UiPackStats"
	root.add_child(_stats)
	_surv = SuitSurvivalComponent.new()
	_surv.name = "UiPackSurvival"
	root.add_child(_surv)
	_surv.set_process(false)

	# ── Лента оповещений ──
	var feed := NotificationFeedUI.new()
	root.add_child(feed)
	ck(feed.get_message_count() == 0, "пустая лента не держит сообщений")
	for i in range(5):
		feed.push_message("сообщение %d" % i, 2.0, Color.WHITE)
	ck(feed.get_message_count() == 4, "лента держит не больше 4 сообщений (сейчас %d)" % feed.get_message_count())
	var texts: PackedStringArray = feed.get_message_texts()
	ck(texts.size() == 4, "в ленте 4 строки")
	if texts.size() == 4:
		ck(texts[3] == "сообщение 4", "новое сообщение внизу (%s)" % texts[3])
		ck(texts[0] == "сообщение 1", "самое старое вытеснено (%s)" % texts[0])
	feed.push_message("   ", 2.0)
	ck(feed.get_message_count() == 4, "пустое сообщение игнорируется")
	feed._process(2.5)
	var youngest: Control = feed.get_child(feed.get_child_count() - 1) as Control
	ck(youngest != null and youngest.modulate.a < 1.0, "сообщение начало гаснуть (a=%.2f)" % (youngest.modulate.a if youngest else -1.0))
	feed._process(1.0)
	ck(feed.get_message_count() == 0, "после паузы сообщения гаснут и убираются")
	feed.push_message("тест ленты", 2.0)
	ck(feed.get_message_texts().size() == 1, "лента снова принимает сообщения после очистки")
	root.remove_child(feed)
	feed.free()

	# ── Верхняя панель баффов/дебаффов ──
	var bar := TopBuffBarUI.new()
	root.add_child(bar)
	bar.bind_sources(_surv, null, null)
	ck(bar.get_buff_count() == 0 and bar.get_debuff_count() == 0, "чистый костюм: верхняя панель пуста")
	_surv.breaches = 2
	_surv.food = 10.0
	_surv.apply_buff("adrenaline", 45.0)
	bar.refresh()
	ck(bar.get_buff_count() == 1, "адреналин показан баффом на верхней панели")
	ck(bar.get_debuff_count() == 2, "пробоины и голод показаны дебаффами (%d)" % bar.get_debuff_count())
	ck(bar.get_children().size() > 0, "панель нарисовала плашки")
	var first_badge := bar.get_child(0) as PanelContainer
	ck(first_badge != null and first_badge.tooltip_text != "", "у плашки есть подсказка")
	_surv.breaches = 0
	_surv.food = 100.0
	_surv.remove_buff("adrenaline")
	bar.refresh()
	ck(bar.get_buff_count() == 0 and bar.get_debuff_count() == 0, "панель очистилась вместе с эффектами")

	# ── 2 вкладки окна персонажа ──
	var win := CharacterWindowUI.new()
	root.add_child(win)
	win.bind_inventory(_inv)
	win.bind_survival(_surv)
	win.bind_stats(_stats)
	ck(win.tabs != null and win.tabs.get_tab_count() == 2, "окно персонажа собрало 2 вкладки (%d)" % (win.tabs.get_tab_count() if win.tabs else -1))
	ck(win.tabs != null and win.tabs.get_tab_title(0) == "Инвентарь", "вкладка 1 — «Инвентарь»")
	ck(win.tabs != null and win.tabs.get_tab_title(1) == "Характеристики", "вкладка 2 — «Характеристики»")
	ck(win._fixed_slot_uis.size() == InventoryComponent.CHEST_SIZE + InventoryComponent.BELT_SIZE + 1 + 6,
		"на вкладке инвентаря %d фиксированных слотов (2 кармана + 4 пояс + батарея + 6 плиток снаряжения)" % win._fixed_slot_uis.size())
	ck(win._bp_slot_uis.size() == _inv.get_backpack_capacity(),
		"сетка рюкзака построена по ёмкости предмета (%d ячеек)" % win._bp_slot_uis.size())
	ck(win._stat_rows.size() == 4, "на вкладке характеристик 4 карточки")
	win.show_stats_tab()
	ck(win.tabs.current_tab == 1, "окно переключается на вкладку характеристик")
	win.show_inventory_tab()
	ck(win.tabs.current_tab == 0, "окно возвращается на вкладку инвентаря")

	_stats.add_xp(200, "test")
	win._refresh_all()
	var row: Dictionary = win._stat_rows.get("strength", {})
	ck(not row.is_empty(), "карточка Силы найдена")
	var lvl_lbl: Label = row["lvl_lbl"] as Label
	var eff_lbl: Label = row["effect_lbl"] as Label
	var nxt_lbl: Label = row["next_lbl"] as Label
	var btn: Button = row["btn"] as Button
	ck(lvl_lbl.text == "Сила: 1", "карточка показывает текущий уровень (%s)" % lvl_lbl.text)
	ck(eff_lbl.text.contains("Лимит веса: 20.0") and eff_lbl.text.contains("Дальность броска"),
		"карточка показывает текущий эффект (%s)" % eff_lbl.text)
	var up_cost: int = _stats.get_upgrade_cost("strength")
	var gdbn: Node = root.get_node_or_null("GameDB")
	var wps: float = float((gdbn.player_rpg.get("rpg_stats", {}) as Dictionary).get("weight_per_str", 1.5)) if gdbn != null else 1.5
	ck(nxt_lbl.text.contains("След. уровень (+1)") and nxt_lbl.text.contains("+%.1f кг" % wps),
		"карточка показывает прибавку следующего уровня (%s)" % nxt_lbl.text)
	ck(btn.text.contains("Улучшить (+1)") and btn.text.contains("%d XP" % up_cost), "кнопка апгрейда подписана (%s)" % btn.text)
	ck(not btn.disabled, "апгрейд доступен при 200 XP")
	btn.pressed.emit()
	ck(_stats.strength == 2, "кнопка повысила Силу до 2")
	ck(_stats.xp == 200 - up_cost, "списано %d XP (осталось %d)" % [up_cost, _stats.xp])
	ck(eff_lbl.text.contains("Лимит веса: %.1f" % _stats.get_max_comfortable_weight()), "текущий эффект пересчитан (%s)" % eff_lbl.text)
	ck(win._xp_lbl.text.contains("%d XP" % _stats.xp), "шапка вкладки показывает свободный опыт (%s)" % win._xp_lbl.text)
	ck(win._xp_total_lbl.text.contains("200 XP"), "шапка вкладки показывает всего заработано (%s)" % win._xp_total_lbl.text)
	ck(win._xp_hint_lbl.text.contains("Источники XP"), "в шапке есть подсказка об источниках XP")
	root.remove_child(win)
	win.free()
	root.remove_child(bar)
	bar.free()


# ══════════════════════════════════════════════════════════════
#  3. Летящие цифры урона
# ══════════════════════════════════════════════════════════════
func _damage_checks() -> void:
	print("── Летящие цифры урона ──")
	var host := Node3D.new()
	host.name = "DamageHost"
	root.add_child(host)

	ck(DamageNumber.spawn(host, Vector3.ZERO, 0.0) == null, "нулевой урон не создаёт цифру")
	ck(DamageNumber.spawn(null, Vector3.ZERO, 10.0) == null, "без родителя цифра не создаётся")

	var dn: DamageNumber = DamageNumber.spawn(host, Vector3(0.0, 1.0, 0.0), 12.4)
	ck(dn != null, "цифра урона создана")
	if dn == null:
		return
	ck(dn.text == "12", "текст цифры — округлённое целое (%s)" % dn.text)
	ck(dn.no_depth_test, "цифра всегда поверх модели (no_depth_test)")
	ck(dn.billboard == BaseMaterial3D.BILLBOARD_ENABLED, "цифра развёрнута к камере (billboard)")
	ck(dn.outline_size > 0, "у цифры есть обводка")
	var y0: float = dn.position.y
	dn._process(0.05)
	ck(dn.position.y > y0, "цифра летит вверх (%.2f -> %.2f)" % [y0, dn.position.y])

	var burn: DamageNumber = DamageNumber.spawn(host, Vector3.ZERO, 7.0, DamageNumber.Kind.BURN)
	ck(burn.modulate.r > burn.modulate.b, "цифра горения — тёплая (оранжевая)")
	var boom: DamageNumber = DamageNumber.spawn(host, Vector3.ZERO, 33.0, DamageNumber.Kind.EXPLOSION)
	ck(boom.text == "33" and boom.modulate.r > boom.modulate.b, "цифра взрыва — красная и крупная")
	var crit: DamageNumber = DamageNumber.spawn(host, Vector3.ZERO, 9.0, DamageNumber.Kind.CRIT)
	ck(crit.text.ends_with("!"), "крит помечен восклицательным знаком (%s)" % crit.text)
	ck(dn.pixel_size >= 0.012, "цифры урона крупнее прежнего (pixel_size %.4f)" % dn.pixel_size)
	ck(crit.font_size > dn.font_size, "крит крупнее обычной цифры (%d > %d)" % [crit.font_size, dn.font_size])

	# Крит от Ловкости доходит до летящей цифры: враг получает помеченный удар
	var mite := CaveMite.new()
	host.add_child(mite)
	mite.global_position = Vector3(0.0, 1.0, 0.0)
	mite.take_laser_hit(17.0, Vector3.ZERO, Vector3(0.0, 1.0, 0.0), true)
	var crit_from_enemy: bool = false
	for ch in host.get_children():
		if ch is DamageNumber and str(ch.text) == "17!":
			crit_from_enemy = true
	ck(crit_from_enemy, "критический выстрел лазера даёт цифру с «!» у врага")
	mite.queue_free()

	var life: float = dn._duration
	var steps: int = 0
	while not dn.is_queued_for_deletion() and steps < 500:
		dn._process(life / 50.0)
		steps += 1
	ck(dn.is_queued_for_deletion(), "цифра удаляется после _duration (шагов %d)" % steps)
	root.remove_child(host)
	host.free()


# ══════════════════════════════════════════════════════════════
#  4. Чёрный фон мира (край чанков не должен рисовать прямоугольник)
# ══════════════════════════════════════════════════════════════
func _environment_checks() -> void:
	print("── Фон мира и шейдеры (бесшовный чёрный край) ──")

	var main_scn := load("res://scenes/main.tscn") as PackedScene
	ck(main_scn != null, "main.tscn загружается")
	if main_scn == null:
		return
	var root_node: Node = main_scn.instantiate()
	var we := root_node.get_node_or_null("WorldEnvironment") as WorldEnvironment
	ck(we != null, "у мира есть WorldEnvironment")
	if we != null and we.environment != null:
		var env: Environment = we.environment
		ck(env.background_mode == Environment.BG_COLOR, "фон мира — BG_COLOR")
		ck(env.background_color == Color.BLACK, "фон мира — чистый чёрный (%s)" % str(env.background_color))
	var clear_col = ProjectSettings.get_setting("rendering/environment/defaults/default_clear_color")
	ck(clear_col == Color.BLACK, "default_clear_color — чистый чёрный (%s)" % str(clear_col))
	root_node.free()


# ══════════════════════════════════════════════════════════════
#  5. Шейдеры: чёрная шапка стен, микро-рельеф, Voronoi-пол
# ══════════════════════════════════════════════════════════════
func _shader_checks() -> void:
	var wall_src: String = FileAccess.get_file_as_string("res://shaders/cave_wall.gdshader")
	ck(wall_src.contains("blackout"), "шейдер стен гасит шапку/дальний план в чёрный")
	ck(wall_src.contains("col = mix(col, vec3(0.0), blackout)"), "шапка получает ровно vec3(0.0)")
	ck(wall_src.contains("SPECULAR = 1.0 - blackout"), "на шапке обнуляется блик (SPECULAR)")
	ck(wall_src.contains("step(2.52, world_pos.y)"), "верхняя шапка определяется по высоте массива")
	ck(wall_src.contains("w_grain") and wall_src.contains("w_strata"), "у стен появился процедурный микро-рельеф")

	var floor_src: String = FileAccess.get_file_as_string("res://shaders/cave_floor.gdshader")
	ck(floor_src.contains("voronoi_stone"), "пол использует Voronoi-плиты")
	ck(floor_src.contains("biome_level"), "пол знает уровень шахты (биомные вкрапления)")
	ck(floor_src.contains("SPECULAR = spec_fade"), "дальний край пола не даёт блик")
	ck(floor_src.contains("EMISSION = emit * fog_vis"), "свечение пола гаснет вместе с туманом")


func _cleanup() -> void:
	if _wm != null and is_instance_valid(_wm):
		root.remove_child(_wm)
		_wm.free()