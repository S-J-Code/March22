class_name EnemyRegistry extends RefCounted
# Реестр врагов и взвешенный выбор типа по уровню из GameDB (levels.json).

const SCRIPTS: Dictionary = {
	"cave_mite": preload("res://scripts/enemies/cave_mite.gd"),
	"cave_bat": preload("res://scripts/enemies/cave_bat.gd"),
	"pale_crawler": preload("res://scripts/enemies/pale_crawler.gd"),
	"player_zombie": preload("res://scripts/enemies/player_zombie.gd"),
}

const SPAWN_TABLE_L1: Array = [
	["cave_mite", 3.0],
	["cave_bat", 1.0],
]


static func _db() -> Variant:
	var loop := Engine.get_main_loop()
	if loop is SceneTree and (loop as SceneTree).root != null:
		return (loop as SceneTree).root.get_node_or_null("GameDB")
	return null


static func create(id: String) -> EnemyBase:
	var script: GDScript = SCRIPTS.get(id)
	if script == null:
		push_error("EnemyRegistry: неизвестный враг '%s'" % id)
		return null
	return script.new() as EnemyBase


# ring_index — расстояние спавн-клетки от лифта (0 ближнее / 1 среднее / 2 дальнее).
# Запись с min_ring выпадает из взвешенного выбора в ближних кольцах (слепыш-ползун
# живёт только в дальних коридорах катакомб).
static func roll_id_for_level(rng: RandomNumberGenerator, level_num: int, ring_index: int = 0) -> String:
	var db: Variant = _db()
	if db != null:
		var lvl_def: Dictionary = db.get_level_def(level_num)
		var raw_table: Variant = lvl_def.get("spawn_table", [])
		if raw_table is Array and not (raw_table as Array).is_empty():
			var table: Array = []
			for entry in (raw_table as Array):
				if entry is Dictionary:
					var eid: String = str(entry.get("enemy_id", ""))
					var w: float = float(entry.get("weight", 1.0))
					if ring_index < int((entry as Dictionary).get("min_ring", 0)):
						continue
					if SCRIPTS.has(eid) and w > 0.0:
						table.append([eid, w])
			if not table.is_empty():
				return roll_id(rng, table)
	return roll_id(rng, SPAWN_TABLE_L1)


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
