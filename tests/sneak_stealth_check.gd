extends SceneTree
# Regression checks for sneaking movement, perception scaling, and crouch animation.

var checks: int = 0
var fails: int = 0
var player: PlayerController
var perception: PerceptionComponent
var rig: PlayerModelRig
var hud: HotbarUI


class TestEnemy extends EnemyBase:
	func _ready() -> void:
		pass

	# Нет тика PerceptionComponent в одиночном тесте — гасим движок врага.
	func _physics_process(_delta: float) -> void:
		pass


func ck(condition: bool, label: String) -> void:
	checks += 1
	if condition:
		print("  OK   ", label)
	else:
		fails += 1
		print("  FAIL ", label)


func _initialize() -> void:
	player = load("res://scenes/player.tscn").instantiate() as PlayerController
	root.add_child(player)
	player.set_physics_process(false)
	player.set_process(false)

	var enemy := TestEnemy.new()
	root.add_child(enemy)
	perception = PerceptionComponent.new()
	enemy.add_child(perception)
	perception.setup(enemy)
	perception.target = player

	rig = PlayerModelRig.new()
	root.add_child(rig)

	hud = HotbarUI.new()
	root.add_child(hud)
	call_deferred("_run_checks")


func _run_checks() -> void:
	var db: Variant = PlayerController._db()
	var sneak_cfg: Dictionary = db.get_rpg_section("sneak") if db != null else {}
	ck(not sneak_cfg.is_empty(), "в player_rpg.json есть секция sneak")

	var dt: float = 1.0 / 60.0
	var loc := PlayerLocomotion.new()
	var walking_speed: float = 3.5
	var sneaking_speed: float = walking_speed * float(sneak_cfg.get("speed_mult", 0.52))

	# ── Скорость и инерция ──
	var v_walk := Vector3.ZERO
	var v_sneak := Vector3.ZERO
	for i in range(180):
		v_walk = loc.compute_horizontal_velocity(v_walk, Vector3.FORWARD, walking_speed, 0, 0, dt, false)
		v_sneak = loc.compute_horizontal_velocity(v_sneak, Vector3.FORWARD, sneaking_speed, 0, 0, dt, true)
	ck(absf(v_sneak.length() / maxf(v_walk.length(), 0.001) - 0.52) < 0.01,
		"скрытность = 0.52× скорости ходьбы (%.2f / %.2f)" % [v_sneak.length(), v_walk.length()])

	# Гасим одинаковую инерцию с обычной и скрытной ходьбой и ищем, когда каждая встала.
	var b_walk := Vector3(4.0, 0.0, 0.0)
	var b_sneak := Vector3(4.0, 0.0, 0.0)
	var walk_stop: int = -1
	var sneak_stop: int = -1
	var walk_trace: String = ""
	for i in range(12):
		b_walk = loc.compute_horizontal_velocity(b_walk, Vector3.ZERO, walking_speed, 0, 0, dt, false)
		b_sneak = loc.compute_horizontal_velocity(b_sneak, Vector3.ZERO, walking_speed, 0, 0, dt, true)
		walk_trace += "%.2f/%.2f " % [b_walk.length(), b_sneak.length()]
		if walk_stop < 0 and b_walk.length() < 0.01:
			walk_stop = i + 1
		if sneak_stop < 0 and b_sneak.length() < 0.01:
			sneak_stop = i + 1
	ck(sneak_stop > 0 and walk_stop > sneak_stop,
		"присед без проскальзывания: встаёт за %d кадр(ов) против %d при ходьбе (%s)" % [sneak_stop, walk_stop, walk_trace.strip_edges()])

	# Присед не тратит стамину: расход даёт только спринт и внешние факторы.
	var stamina_before: float = player.survival.stamina
	player.is_sneaking = true
	player.survival.set_external_factors(0.0, false, false)
	ck(player.survival.stamina >= stamina_before - 0.001, "скрытность не тратит стамину")
	ck(not loc.is_dodging(), "тактический рывок отключён (is_dodging == false)")
	ck(not loc.has_method("try_start_dodge"), "метод try_start_dodge удалён")

	# ── Ввод и конфиг ──
	ck(InputMap.has_action("move_sneak"), "действие move_sneak зарегистрировано")
	var events: Array[InputEvent] = InputMap.action_get_events("move_sneak")
	var has_ctrl: bool = false
	for ev in events:
		if ev is InputEventKey and (ev as InputEventKey).physical_keycode == KEY_CTRL:
			has_ctrl = true
	ck(has_ctrl, "move_sneak висит на Ctrl (physical_keycode)")
	ck(InputMap.has_action("move_sprint") and InputMap.has_action("move_jump"), "спринт и прыжок сохранены")

	var dbn: Node = root.get_node_or_null("GameDB")
	if dbn != null:
		var radii: Dictionary = dbn.noise_db.get("base_radii", {}) as Dictionary
		ck(absf(float(radii.get("step_sneak", -1.0)) - 0.8) < 0.001, "noise.json: step_sneak = 0.8 м")
		ck(not radii.has("dodge"), "noise.json: событие dodge удалено")

	# ── ВОСПРИЯТИЕ: зрение ──
	perception.aggro_range = 12.0
	perception.close_sense_range = 5.0
	perception.distance = 0.8 * perception.aggro_range
	perception.has_los = true
	player.is_flashlight_on = true
	player.is_sneaking = false
	ck(perception.should_aggro(), "стоящего с фонарём видят на 0.8 × aggro (9.6 / 12 м)")
	player.is_sneaking = true
	ck(not perception.should_aggro(), "крадущегося не видят на 9.6 м (порог 7.8 м)")
	perception.distance = 0.6 * perception.aggro_range
	ck(perception.should_aggro(), "крадущегося видят в упор на 0.6 × aggro (7.2 / 7.8 м)")

	# ── ВОСПРИЯТИЕ: чутьё сквозь стены ──
	perception.has_los = false
	perception.distance = 0.7 * perception.close_sense_range
	player.is_sneaking = false
	ck(perception.should_aggro(), "стоящего чуют за стеной на 0.7 × close_sense (3.5 / 5 м)")
	player.is_sneaking = true
	ck(not perception.should_aggro(), "крадущегося за стеной не чуют на 3.5 м (порог 2.0 м)")
	perception.distance = 0.35 * perception.close_sense_range
	ck(perception.should_aggro(), "крадущегося чуют за стеной вплотную (1.75 / 2.0 м)")

	# ── ВОСПРИЯТИЕ: фонарь ──
	perception.has_los = true
	perception.distance = 0.8 * perception.aggro_range
	player.is_flashlight_on = false
	ck(is_equal_approx(player.get_stealth_aggro_mult(), 0.65 * 0.75),
		"фонарь снижает aggro до 0.4875× (%.4f)" % player.get_stealth_aggro_mult())
	ck(not perception.should_aggro(), "крадущегося в темноте не видят на 9.6 м (порог 5.85 м)")
	player.is_flashlight_on = false
	player.is_sneaking = false
	ck(is_equal_approx(player.get_stealth_aggro_mult(), 0.75), "стоя в темноте — только множитель фонаря 0.75×")
	ck(is_equal_approx(player.get_stealth_close_sense_mult(), 1.0), "стоя чутьё сквозь стены не режется")
	player.is_flashlight_on = true
	player.is_sneaking = true
	ck(is_equal_approx(player.get_stealth_close_sense_mult(), 0.40), "крадучись чутьё сквозь стены 0.40×")

	# ── АНИМАЦИЯ ──
	var aim := Vector3(0.0, 0.0, -1.0)
	var step: float = 1.0 / 60.0
	for i in range(90):
		rig.update_animation_v2(step, Vector3.ZERO, aim, false, true, 0.0, false, false, false)
	var stand_y: float = rig._hips.position.y
	ck(absf(stand_y - 0.78) < 0.05, "стоя таз на базовой высоте (%.2f)" % stand_y)

	for i in range(45):
		rig.update_animation_v2(step, Vector3.ZERO, aim, false, true, 0.0, false, false, true)
	var crouch_y: float = rig._hips.position.y
	ck(crouch_y < stand_y - 0.10, "скрытность опускает таз ниже стоячей высоты (%.2f vs %.2f)" % [crouch_y, stand_y])
	ck(absf(crouch_y - (stand_y - 0.14)) < 0.03, "опускание таза ~0.14 (%.2f)" % crouch_y)
	ck(rig._torso.rotation.x > 0.15, "присед наклоняет корпус вперёд (%.2f рад)" % rig._torso.rotation.x)

	# ── HUD ──
	hud.update_sneak_state(true, false)
	ck(hud._sneak_badge.visible and hud._sneak_badge.text == "СКРЫТНОСТЬ", "бейдж «СКРЫТНОСТЬ» виден при приседе")
	ck(hud._sneak_badge.modulate.is_equal_approx(Color(0.55, 0.78, 0.92)), "цвет бейджа сине-серый")
	hud.update_sneak_state(true, true)
	ck(hud._sneak_badge.text == "СКРЫТНОСТЬ (ТЬМА)", "с выключенным фонарём — «СКРЫТНОСТЬ (ТЬМА)»")
	ck(hud._sneak_badge.modulate.is_equal_approx(Color(0.45, 0.90, 0.72)), "цвет бейджа в темноте бирюзовый")
	hud.update_sneak_state(false, false)
	ck(not hud._sneak_badge.visible, "бейдж скрыт при выходе из приседа")

	var errors: PackedStringArray = db.validate_all() if db != null else PackedStringArray(["GameDB недоступна"])
	ck(errors.is_empty(), "GameDB.validate_all() без ошибок (%d)" % errors.size())
	for error in errors:
		push_error(str(error))

	print("RESULT checks=%d fails=%d" % [checks, fails])
	quit(0 if fails == 0 else 1)
