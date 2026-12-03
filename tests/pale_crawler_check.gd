extends SceneTree
# Проверка слепыша-ползуна (pale_crawler): модель/компоненты, слух, мини-стан от
# фонаря, рывок-удар, расчленение через GoreFX и иконки лута.
# Запуск: godot --headless --path <proj> --script res://tests/pale_crawler_check.gd

var checks: int = 0
var fails: int = 0
var _wm: WorldManager
var _done: bool = false
var _holder: Node3D


func ck(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  OK   ", label)
	else:
		fails += 1
		print("  FAIL ", label)


func _db() -> Variant:
	if root == null:
		return null
	return root.get_node_or_null("GameDB")


func _initialize() -> void:
	var db: Node = root.get_node_or_null("GameDB")
	if db != null and (db.enemies_db as Dictionary).is_empty():
		db.reload_all()

	_wm = WorldManager.new()
	_wm.name = "CrawlerWorld"
	root.add_child(_wm)
	# Открытая пустая клетка (0..15) в кэше плотности: клетки без чанка кэш считает
	# камнем, поэтому для слуха и фонаря кладём чанк руками.
	var open := ChunkData.new(Vector2i(0, 0))
	for gx in range(ChunkData.GRID_SIZE):
		for gz in range(ChunkData.GRID_SIZE):
			open.set_density(gx, gz, 0)
	_wm.chunk_data_map[Vector2i(0, 0)] = open

	_holder = Node3D.new()
	_holder.name = "CrawlerHolder"
	root.add_child(_holder)
	_run()


func _process(_delta: float) -> bool:
	return _done


func _run() -> void:
	# Каждая фаза — свой кадр: _ready() корня добавляет вложенные узлы отложенно,
	# и компоненты (Health/Attack/Hearing) появляются только в этом кадре.
	await process_frame
	_test_data()
	await process_frame
	_test_build()
	await process_frame
	_test_hearing()
	await process_frame
	_test_light_flinch()
	_test_flashlight_trigger()
	await process_frame
	_test_leap()
	await process_frame
	await _test_dismemberment()
	await process_frame
	_test_icons()
	_test_no_leaks()
	print("RESULT checks=%d fails=%d" % [checks, fails])
	_done = true


func _make(pos: Vector3 = Vector3.ZERO) -> PaleCrawler:
	var e := PaleCrawler.new()
	e.world_manager = _wm
	e.position = pos
	e.set_home_position(pos)
	_holder.add_child(e)
	return e


# Минимальный игрок: только фонарь из scenes/player.tscn (Visuals/Flashlight),
# флаг включён, батарея жива. Настоящий PlayerController тянет камеру/инвентарь.
class FakePlayer extends PlayerController:
	func _ready() -> void:
		pass


func _make_player(pos: Vector3) -> PlayerController:
	var visuals := Node3D.new()
	visuals.name = "Visuals"
	var spot := SpotLight3D.new()
	spot.name = "Flashlight"
	spot.spot_range = 19.0
	spot.spot_angle = 34.0
	spot.position = Vector3(0.0, 0.6, 0.0)
	visuals.add_child(spot)
	var p := FakePlayer.new()
	p.add_to_group("player")
	p.add_child(visuals)
	p.survival = SuitSurvivalComponent.new()
	p.survival.battery = 100.0
	p.add_child(p.survival)
	_holder.add_child(p)
	p.global_position = pos
	p.is_flashlight_on = true
	_aim_flashlight_at(p, Vector3(0.0, 0.0, 1.0))
	return p


# Конус фонаря смотрит вдоль -Z визуала игрока (как в scenes/player.tscn).
func _aim_flashlight_at(p: PlayerController, dir: Vector3) -> void:
	var visuals := p.get_node("Visuals") as Node3D
	var d: Vector3 = dir
	d.y = 0.0
	if d.length_squared() < 0.0001:
		return
	visuals.rotation.y = atan2(-d.x, -d.z)


# ─── 1. Данные ────────────────────────────────────────────────
func _test_data() -> void:
	var db: Variant = _db()
	ck(db != null, "GameDB доступен в тесте")
	if db == null:
		return
	var d: Dictionary = db.get_enemy_def("pale_crawler")
	ck(not d.is_empty(), "enemies.json содержит pale_crawler")
	ck(str(d.get("display_name", "")) == "Слепыш-ползун", "display_name = Слепыш-ползун")
	ck(int(d.get("min_ring", -1)) == 2, "min_ring = 2")
	var loot: Array = d.get("loot_table", [])
	var ids: Array[String] = []
	for e in loot:
		ids.append(str((e as Dictionary).get("item_id", "")))
	ck(ids.has("crawler_finger") and ids.has("torn_cloth"), "лут включает crawler_finger и torn_cloth")
	var finger: ItemData = db.make_item_data("crawler_finger")
	ck(finger != null and finger.item_type == ItemData.ItemType.MONSTER_LOOT, "crawler_finger = MONSTER_LOOT")
	var cloth: ItemData = db.make_item_data("torn_cloth")
	ck(cloth != null and cloth.display_name == "Лоскут комбинезона", "torn_cloth создаётся из items.json")
	var lvl: Dictionary = db.get_level_def(1)
	var has_entry: bool = false
	for e in lvl.get("spawn_table", []):
		var ed: Dictionary = e
		if str(ed.get("enemy_id", "")) == "pale_crawler":
			has_entry = true
			ck(int(ed.get("min_ring", 0)) == 2, "spawn_table уровня 1: pale_crawler min_ring = 2")
	ck(has_entry, "pale_crawler есть в spawn_table уровня 1")
	var errors: PackedStringArray = db.validate_all()
	ck(errors.is_empty(), "GameDB.validate_all() без ошибок: %s" % str(errors))


# ─── 2. Сборка модели и компоненты ────────────────────────────
func _test_build() -> PaleCrawler:
	var c := _make(Vector3(10.0, 0.0, 10.0))
	ck(c.has_method("_build_model"), "у PaleCrawler есть _build_model")
	ck(c.hearing != null and is_instance_valid(c.hearing), "HearingComponent создан")
	ck(c.voice != null and is_instance_valid(c.voice), "EnemyVoiceComponent создан")
	ck(c.attack is LeapAttackComponent, "Attack = LeapAttackComponent")
	ck(c.movement is GroundMovementComponent, "Movement = GroundMovementComponent")
	ck(c.health != null and is_equal_approx(c.health.max_health, 38.0), "max_health из enemies.json = 38")
	var db: Variant = _db()
	if db != null:
		var hd: Dictionary = (db.get_enemy_def("pale_crawler") as Dictionary).get("hearing", {})
		ck(is_equal_approx(c.hearing.sensitivity, float(hd.get("sensitivity", -1.0))),
			"чувствительность слуха из данных = %.2f" % c.hearing.sensitivity)
		ck(is_equal_approx(c.hearing.sniff_time, float(hd.get("sniff_time", -1.0))),
			"обнюхивание из данных = %.2f с" % c.hearing.sniff_time)
		ck(is_equal_approx(c.hearing.alert_others_radius, float(hd.get("alert_others_radius", -1.0))),
			"радиус тревоги соседей = %.2f м" % c.hearing.alert_others_radius)
	ck(c._torso_pivot != null and c._head_pivot != null, "модель собрана (торс + голова)")
	ck(c._legs.size() == 4, "четыре «паучьи» конечности (%d)" % c._legs.size())
	ck(c._spine_bones.size() == 6, "6 позвонков на спине")
	ck(c._cloth_scraps.size() == 3, "3 лоскута комбинезона")
	ck(c._helmet_shard != null, "осколок шлема существует")
	ck(c._second_mouth != null, "вторая пасть существует")
	var lights: int = 0
	_collect_lights(c._model, func() -> void: lights += 1)
	ck(lights == 0, "у моба нет собственных источников света (%d)" % lights)
	ck(c.get_gore_spec().get("chunk_count") == 4, "gore_spec: chunk_count = 4")
	ck(c.voice.silence_before_attack >= 0.8, "тишина перед атакой из данных = %.2f с" % c.voice.silence_before_attack)
	ck(is_equal_approx((c.attack as LeapAttackComponent).leap_speed, 10.5), "leap_speed из данных = 10.5")
	ck(is_equal_approx(c.light_flinch_cooldown, 4.5), "light_flinch_cooldown из данных = 4.5")
	c.queue_free()
	return c


# ─── 3. Слух: шум -> INVESTIGATE -> RETURN/IDLE ───────────────
func _test_hearing() -> void:
	var c := _make(Vector3(4.0, 0.0, 4.0))
	ck(c.state == EnemyBase.State.IDLE, "старт в IDLE")

	var heard: float = NoiseBus.emit_noise(Vector3(7.0, 0.0, 4.0), "laser", 1.0, null)
	ck(heard > 0.0, "лазерный выстрел публикует шум (радиус %.1f)" % heard)
	ck(c.hearing.has_noise(), "шум дошёл до HearingComponent")
	c._physics_process(0.016)
	ck(c.state == EnemyBase.State.INVESTIGATE or c.state == EnemyBase.State.CHASE,
		"IDLE + шум -> INVESTIGATE/CHASE (state=%d)" % c.state)
	ck(c.hearing.last_noise_pos.distance_to(Vector3(7.0, 0.0, 4.0)) < 0.5,
		"точка шума запомнена у слепыша")

	# Шум затих: доходит до точки, обнюхивает sniff_time и уходит в RETURN/IDLE.
	var guard: int = 0
	while c.state == EnemyBase.State.INVESTIGATE and guard < 900:
		c._physics_process(0.05)
		guard += 1
	ck(c.state == EnemyBase.State.RETURN or c.state == EnemyBase.State.IDLE,
		"после обнюхивания — RETURN/IDLE (state=%d, тиков %d)" % [c.state, guard])
	c.queue_free()


# ─── 4. Мини-стан от прямого луча фонаря ──────────────────────
# Мид-функционный await в SceneTree-тесте глушит вывод функции, поэтому состояние
# стана проверяется без ожидания кадров, а поиск фонаря — в отдельном тесте.
func _test_light_flinch() -> void:
	var c := _make(Vector3(20.0, 0.0, 20.0))
	ck(not c.is_flinching(), "до луча стана нет")
	var cd_before: float = c._flinch_cd
	c.trigger_light_flinch()
	ck(c._flinch_left > 0.0, "триггер света выставляет _flinch_left > 0 (%.2f)" % c._flinch_left)
	ck(is_equal_approx(c._flinch_cd, c.light_flinch_cooldown), "кулдаун стана запущен (%.2f с)" % c._flinch_cd)
	ck(c._flinch_left <= c.light_flinch_time + 0.001, "длительность стана = light_flinch_time")
	ck(cd_before <= c._flinch_cd, "кулдаун не уменьшился от триггера")
	ck(c.light_flinches == 1, "счётчик флинчей = 1")

	# Стан останавливает движение и истекает по времени.
	c.velocity = Vector3(2.0, 0.0, 0.0)
	c._physics_process(c.light_flinch_time + 0.01)
	ck(not c.is_flinching(), "стан истекает за light_flinch_time")
	ck(Vector2(c.velocity.x, c.velocity.z).length() < 0.5, "во время стана моб стоит на месте")

	# Пока жив кулдаун, повторный луч не станит (флинч не бесконечный).
	c.trigger_light_flinch()
	ck(c.light_flinches == 2, "повторный триггер вручную считается")
	c._flinch_left = 0.0
	c._light_check_cd = 0.0
	c._physics_process(0.016)
	ck(not c.is_flinching(), "в кулдаун луч не станит повторно")
	c.queue_free()


func _test_flashlight_trigger() -> void:
	# Фонарь игрока: луч из конуса с LOS ловит слепыша, луч за спину — нет.
	var d := _make(Vector3(10.0, 0.0, 10.0))
	var player := _make_player(Vector3(10.0, 0.0, 6.0))
	ck(d._player_flashlight() != null, "фонарь игрока найден у слепыша")
	# Мимо: фонарь вплотную, но светит в другое солнце (> 17° от конуса).
	player.global_position = Vector3(5.0, 0.0, 10.0)
	_aim_flashlight_at(player, Vector3(0.0, 0.0, -1.0))
	ck(not d._flashlight_hits(d._player_flashlight()), "луч мимо (за спиной) не считается")
	# Через _physics_process: под светом моб реально станится.
	player.global_position = Vector3(10.0, 0.0, 6.0)
	_aim_flashlight_at(player, Vector3(0.0, 0.0, 1.0))
	d._flinch_cd = 0.0
	d._light_check_cd = 0.0
	d._physics_process(0.016)
	ck(d.is_flinching(), "луч через _physics_process -> мини-стан")
	player.queue_free()
	d.queue_free()


# ─── 5. Рывок-удар ────────────────────────────────────────────
func _test_leap() -> void:
	var c := _make(Vector3(30.0, 0.0, 30.0))
	var leap := c.attack as LeapAttackComponent
	var started: Array = []
	leap.leap_started.connect(func(from_pos: Vector3, to_pos: Vector3) -> void:
		started.append(to_pos - from_pos)
	)
	# Держим ссылку на сам Node3D: после освобождения Engine.translation (C++) моб
	# может остаться в дереве как «простое» тело, и global_position перестаёт писаться.
	var body: Node3D = c
	body.global_position = Vector3(30.0, 0.0, 30.0)
	var before3: Vector3 = body.global_position
	leap._start_leap()
	ck(leap.is_leaping and leap.stop_move(), "рывок запущен, хост не двигает сам")
	leap._tick_leap(0.05)
	ck(body.global_position.distance_to(before3) > 0.3, "за тик позиция смещается вперёд (%.2f м)" % body.global_position.distance_to(before3))
	var guard: int = 0
	while leap.is_leaping and guard < 200:
		leap._tick_leap(0.02)
		guard += 1
	ck(not leap.is_leaping, "рывок завершается")
	ck(started.size() == 1, "сигнал leap_started сработал один раз")
	ck(body.global_position.distance_to(before3) <= c.leap_range + 0.05,
		"дистанция рывка не превышает leap_range (%.2f м)" % body.global_position.distance_to(before3))
	c.queue_free()


# ─── 6. Расчленение: MELEE и EXPLOSION ────────────────────────
func _test_dismemberment() -> void:
	var HC = preload("res://scripts/enemies/components/health_component.gd")

	var m := _make(Vector3(40.0, 0.0, 40.0))
	m.health.take_damage(999.0, Vector3.FORWARD, Vector3.ZERO, HC.DamageType.MELEE, true)
	ck(m.health.is_dead, "MELEE: слепыш мёртв")
	ck(m.is_dismembered, "MELEE: is_dismembered == true")
	ck(m.is_in_group("lootable_corpses"), "MELEE: тушка в группе lootable_corpses")
	ck(m.collision_layer == 8, "MELEE: collision_layer == 8 (получено %d)" % m.collision_layer)
	ck(m.has_any_loot(), "MELEE: у тушки есть лут")
	ck(m._torso_pivot.visible, "MELEE: торс остался на месте")
	# GoreFX спавнит гибы через call_deferred — ждём кадр главного цикла.
	await _frames(2)
	var hidden: int = _count_hidden_limbs(m._model)
	ck(hidden >= 2, "MELEE: скрыты оторванные части (%d)" % hidden)
	ck(_count_gibs(_holder) >= 3, "MELEE: созданы EnemyGib (%d)" % _count_gibs(_holder))

	var x := _make(Vector3(48.0, 0.0, 40.0))
	x.health.take_damage(999.0, Vector3.FORWARD, Vector3.ZERO, HC.DamageType.EXPLOSION, false)
	ck(x.health.is_dead, "EXPLOSION: слепыш мёртв")
	ck(x.is_dismembered, "EXPLOSION: is_dismembered == true")
	ck(x.is_in_group("lootable_corpses") and x.collision_layer == 8, "EXPLOSION: тушка-лут с layer 8")
	var legs_hidden: int = 0
	for leg in x._legs:
		if not leg.visible:
			legs_hidden += 1
	ck(legs_hidden == 4, "EXPLOSION: оторваны все 4 конечности (%d)" % legs_hidden)
	ck(not x._head_pivot.visible, "EXPLOSION: голова оторвана")
	ck(not x._helmet_shard.visible, "EXPLOSION: осколок шлема оторван")
	ck(not x._spine_bones[0].visible, "EXPLOSION: позвонки оторваны")
	ck(not x._cloth_scraps[0].visible, "EXPLOSION: лоскуты комбинезона оторваны")
	await _frames(2)

	# Восстановление трупа из сейва: торс виден, конечности скрыты.
	x.apply_dismembered_corpse_visuals()
	ck(x._torso_pivot.visible, "restore: лутабельный торс снова виден")
	m.queue_free()
	x.queue_free()


# ─── 7. Иконки предметов ─────────────────────────────────────
func _test_icons() -> void:
	for id in ["crawler_finger", "torn_cloth"]:
		var model: Node3D = ItemIconBaker.build_item_model(id)
		ck(model != null and model.get_child_count() > 0,
			"build_item_model(%s) не пуст (%d узлов)" % [id, model.get_child_count() if model != null else 0])
		if model != null:
			model.free()


# ─── 8. Утечки: удаление трупа не оставляет висящих узлов ────
func _test_no_leaks() -> void:
	var before: int = _holder.get_child_count()
	var c := _make(Vector3(60.0, 0.0, 60.0))
	c.health.take_damage(999.0, Vector3.FORWARD, Vector3.ZERO,
		preload("res://scripts/enemies/components/health_component.gd").DamageType.MELEE, false)
	var alive: int = 0
	for n in root.get_tree().get_nodes_in_group("enemies"):
		if n == c:
			alive += 1
	ck(alive == 0, "мёртвый слепыш ушёл из группы enemies")
	# Удаление трупа не роняет гибы и не оставляет висящих ссылок в модели.
	c.queue_free()
	var leaked: int = 0
	for ch in _holder.get_children():
		if not is_instance_valid(ch):
			leaked += 1
	ck(leaked == 0, "после queue_free() нет висящих узлов")
	ck(_holder.get_child_count() <= before + 8, "число узлов в холдере не растёт бесконечно")


# ─── helpers ─────────────────────────────────────────────────
# Ждём N кадров главного цикла. Мид-функционный await в SceneTree-тесте глушит
# печать своей функции, поэтому ждём только там, где кадр действительно нужен
# (call_deferred в GoreFX), и не ждём внутри самих проверок.
func _frames(count: int) -> void:
	for i in range(count):
		await process_frame

func _collect_lights(node: Node, on_found: Callable) -> void:
	if node is Light3D:
		on_found.call()
	for ch in node.get_children():
		_collect_lights(ch, on_found)


func _count_hidden_limbs(node: Node) -> int:
	if node == null:
		return 0
	var n: int = 0
	if node is Node3D and node.has_meta("detachable_limb") and not (node as Node3D).visible:
		n += 1
	for ch in node.get_children():
		n += _count_hidden_limbs(ch)
	return n


func _count_gibs(node: Node) -> int:
	var n: int = 0
	for ch in node.get_children():
		if ch is EnemyGib:
			n += 1
	return n
