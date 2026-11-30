extends SceneTree
# Регрессия ближнего боя врагов:
#  1) на кулдауне атаки враг не замирает, а стрейфит/держит дистанцию;
#  2) без LOS внутри attack_range он не стоит, а идёт в обход;
#  3) замах дошагивает к цели, но не вплотную;
#  4) в узком тоннеле (шаг вперёд непроходим) враг не долбится в стену.

var checks: int = 0
var fails: int = 0

var enemy: TestEnemy
var player: PlayerController
var move: StubMovement
var atk: MeleeAttackComponent
var perc: PerceptionComponent
var _ran: bool = false


class StubMovement extends MovementComponent:
	var moved_dir: Vector3 = Vector3.ZERO
	var stop_calls: int = 0
	var nav_calls: int = 0

	func _move(desired: Vector3, _delta: float) -> void:
		moved_dir = desired

	func stop(_delta: float) -> void:
		stop_calls += 1
		moved_dir = Vector3.ZERO

	func navigate_to(_target: Vector3, _speed: float, _delta: float) -> void:
		nav_calls += 1


class TestEnemy extends EnemyBase:
	# Компоненты собираются вручную в тесте, штатная сборка не нужна.
	func _ready() -> void:
		pass


func ck(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  OK   ", label)
	else:
		fails += 1
		print("  FAIL ", label)


func _initialize() -> void:
	player = load("res://scenes/player.tscn").instantiate() as PlayerController
	root.add_child(player)
	player.set_physics_process(false)
	player.set_process(false)

	enemy = TestEnemy.new()
	enemy.base_move_speed = 5.0
	enemy.match_player_speed = false
	enemy.wander_enabled = false
	enemy.set_physics_process(false)
	enemy.set_process(false)

	move = StubMovement.new()
	move.name = "Movement"
	enemy.add_child(move)
	move.setup(enemy)
	enemy.movement = move

	atk = MeleeAttackComponent.new()
	atk.name = "Attack"
	atk.attack_range = 1.35
	enemy.add_child(atk)
	atk.setup(enemy)
	enemy.attack = atk

	perc = PerceptionComponent.new()
	perc.name = "Perception"
	enemy.add_child(perc)
	perc.setup(enemy)
	enemy.perception = perc

	root.add_child(enemy)


func _physics_process(_delta: float) -> bool:
	if _ran:
		return true
	_ran = true
	_run_checks()
	print("RESULT checks=%d fails=%d" % [checks, fails])
	quit(1 if fails > 0 else 0)
	return true


func _run_checks() -> void:
	perc.target = player
	perc.lose_range = 30.0
	perc.to_target = Vector3(1.0, 0.0, 0.0)
	enemy.state = EnemyBase.State.CHASE

	# 1. Кулдаун активен, цель вплотную — враг обязан двигаться, а не стоять.
	atk._cooldown_left = 1.0
	perc.distance = 1.2
	perc.has_los = true
	enemy._state_chase(1.0 / 60.0)
	ck(enemy.state == EnemyBase.State.CHASE, "кулдаун: состояние осталось CHASE")
	ck(move.moved_dir.length() > 0.01, "кулдаун: враг маневрирует (dir=%.2f)" % move.moved_dir.length())
	ck(move.stop_calls == 0, "кулдаун: movement.stop не вызывается")
	ck(absf(move.moved_dir.y) < 0.0001, "кулдаун: движение плоское")

	# 2. Нет LOS, но цель в attack_range — обход, а не замирание.
	move.nav_calls = 0
	move.stop_calls = 0
	atk._cooldown_left = 0.0
	perc.has_los = false
	perc.distance = 1.0
	enemy._state_chase(1.0 / 60.0)
	ck(enemy.state == EnemyBase.State.CHASE, "без LOS: атака не начинается")
	ck(move.nav_calls > 0, "без LOS: враг уходит в navigate_to (обход угла)")
	ck(move.stop_calls == 0, "без LOS: враг не стоит на месте")

	# 3. Готов и достаёт — начинается замах.
	perc.has_los = true
	perc.distance = 1.2
	enemy._state_chase(1.0 / 60.0)
	ck(enemy.state == EnemyBase.State.ATTACK, "готов + LOS + в радиусе: переход в ATTACK")
	ck(atk.is_winding_up, "готов + LOS + в радиусе: замах запущен")

	# 4. Замах дошагивает к цели на дистанции.
	move.moved_dir = Vector3.ZERO
	perc.distance = 1.30
	enemy._state_attack(1.0 / 60.0)
	ck(move.moved_dir.length() > 0.01, "замах: враг дошагивает к цели")

	# 5. Вплотную замах не толкает в игрока.
	move.stop_calls = 0
	perc.distance = 0.6
	enemy._state_attack(1.0 / 60.0)
	ck(move.stop_calls > 0, "замах вплотную: без лишнего дошагивания")

	# 6. Узкий тоннель: оба боковых шага в стену — стоим, а не трёмся о стену.
	atk.is_winding_up = false
	atk._cooldown_left = 1.0
	enemy.state = EnemyBase.State.CHASE
	perc.has_los = true
	perc.distance = 1.2
	var wm := WorldManager.new()
	enemy.world_manager = wm
	move.stop_calls = 0
	move.moved_dir = Vector3.ZERO
	enemy._state_chase(1.0 / 60.0)
	ck(move.moved_dir.length() < 0.01, "тоннель: в стену не двигается")
	ck(move.stop_calls > 0, "тоннель: вызывает stop")
	enemy.world_manager = null
	wm.free()

	# 7. После удара направление стрейфа может смениться, кулдаун переключения задан.
	atk.is_winding_up = true
	enemy._on_attack_finished()
	ck(enemy.state == EnemyBase.State.CHASE, "после удара: возврат в CHASE")
	ck(enemy._strafe_switch_cd > 0.0, "после удара: задан таймер смены стрейфа")
