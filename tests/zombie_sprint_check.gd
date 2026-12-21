extends Node


func _ready() -> void:
	var zombie := PlayerZombie.new()
	var sense := PerceptionComponent.new()
	zombie.perception = sense
	zombie.state = EnemyBase.State.CHASE
	zombie._apply_db_config()
	sense.distance = 6.0
	var starts: int = 0
	var was_sprinting: bool = false
	var smooth: bool = true
	for tick: int in range(600):
		var previous_speed: float = zombie.move_speed_factor
		zombie._update_sprint_state(1.0 / 60.0)
		if zombie._is_sprinting and not was_sprinting:
			starts += 1
		was_sprinting = zombie._is_sprinting
		if absf(zombie.move_speed_factor - previous_speed) > 0.06:
			smooth = false
	var cycles_ok: bool = starts >= 2 and starts <= 4 and smooth
	sense.distance = 3.0
	zombie._is_sprinting = false
	zombie._update_sprint_state(1.0 / 60.0)
	var range_ok: bool = not zombie._is_sprinting
	sense.free()
	zombie.free()
	if not cycles_ok or not range_ok:
		push_error("Zombie sprint check failed")
		get_tree().quit(1)
		return
	print("Zombie sprint check passed; starts: ", starts)
	get_tree().quit()
