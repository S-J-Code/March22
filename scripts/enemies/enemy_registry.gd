class_name EnemyRegistry extends RefCounted
# Реестр врагов: id -> скрипт. Здесь же таблицы спавна по уровням.

const SCRIPTS: Dictionary = {
	"cave_mite": preload("res://scripts/enemies/cave_mite.gd"),
	"cave_bat": preload("res://scripts/enemies/cave_bat.gd"),
	"player_zombie": preload("res://scripts/enemies/player_zombie.gd"),
}

# [id, вес] — уровень -1
const SPAWN_TABLE_L1: Array = [
	["cave_mite", 3.0],
	["cave_bat", 1.0],
]


static func create(id: String) -> EnemyBase:
	var script: GDScript = SCRIPTS.get(id)
	if script == null:
		push_error("EnemyRegistry: неизвестный враг '%s'" % id)
		return null
	return script.new() as EnemyBase


# Взвешенный выбор типа. Ровно один вызов rng -> детерминизм спавна сохраняется.
static func roll_id(rng: RandomNumberGenerator, table: Array = SPAWN_TABLE_L1) -> String:
	var total: float = 0.0
	for e in table:
		total += float(e[1])
	var r: float = rng.randf() * total
	for e in table:
		r -= float(e[1])
		if r <= 0.0:
			return String(e[0])
	return String(table[0][0])