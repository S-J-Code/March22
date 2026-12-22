extends Node3D

# Exercise real world spawns, ring boundaries, and both attack delivery paths.
class TestWorld extends WorldManager:
	func _ready() -> void:
		set_process(false)
		set_physics_process(false)

var failures: int = 0
var world: WorldManager

func _ready() -> void:
	_run.call_deferred()

func _check(ok: bool, label: String) -> void:
	print("PASS " if ok else "FAIL ", label)
	if not ok:
		failures += 1

func _spawn(level: int, distance: float) -> CaveMite:
	world.current_level = level
	var mite := world.spawn_enemy_at(Vector3(distance, 0.0, 0.0), "", "cave_mite", 0, true) as CaveMite
	mite.set_physics_process(false)
	return mite

func _stats(mite: CaveMite, hp: float, damage: float, chance: float, leap_damage: float, leap_chance: float, label: String) -> void:
	var melee := mite.attack as MeleeAttackComponent
	_check(is_equal_approx(mite.health.max_health, hp) and is_equal_approx(mite.health.health, hp)
		and is_equal_approx(melee.integrity_damage, damage) and is_equal_approx(melee.breach_chance, chance)
		and is_equal_approx(mite._leap_integrity_damage(), leap_damage)
		and is_equal_approx(mite._leap_breach_chance(), leap_chance), label)
	print("  ", mite.health.max_health, " HP; bite ", melee.integrity_damage, "/", melee.breach_chance,
		"; leap ", mite._leap_integrity_damage(), "/", mite._leap_breach_chance())

func _run() -> void:
	world = TestWorld.new()
	add_child(world)
	var near := _spawn(1, 149.0)
	_stats(near, 12.0, 5.0, 0.1, 6.5, 0.2, "-1 near")
	var mid := _spawn(1, 150.0)
	_stats(mid, 18.75, 8.75, 0.3125, 10.9375, 0.4325, "-1 middle boundary unchanged")
	var far := _spawn(1, 300.0)
	_stats(far, 22.5, 10.5, 0.375, 13.125, 0.495, "-1 far boundary unchanged")
	var deeper := _spawn(2, 149.0)
	_stats(deeper, 15.0, 7.0, 0.25, 8.75, 0.37, "-2 near unchanged")
	_check(is_equal_approx(float(GameDB.get_enemy_def("cave_mite")["max_health"]), 15.0), "base DB unmodified")
	var player := load("res://scenes/player.tscn").instantiate() as PlayerController
	add_child(player)
	player.set_physics_process(false)
	player.set_process(false)
	player.collision_layer = 0
	player.global_position = near.global_position + Vector3(0.5, 0, 0)
	player.survival.set_process(false)
	player.survival.integrity = 100.0
	player.survival.suit_ranks.clear()
	await get_tree().physics_frame
	var melee := near.attack as MeleeAttackComponent
	_check(melee._deliver(player) and is_equal_approx(player.survival.integrity, 95.0), "normal bite applies 5 suit damage")
	_check(near._try_leap_bite(player, 1.35) and is_equal_approx(player.survival.integrity, 88.5), "leap applies 6.5 suit damage")
	print("RESULT failures=", failures)
	get_tree().quit(1 if failures else 0)
