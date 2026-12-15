extends SceneTree
# Проверяет возврат к преследованию после прерванного замаха.

func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var crawler := PaleCrawler.new()
	root.add_child(crawler)
	crawler.set_physics_process(false)
	var target := Node3D.new()
	root.add_child(target)

	crawler._set_state(EnemyBase.State.CHASE)
	crawler._set_state(EnemyBase.State.ATTACK)
	crawler.attack.start(target)
	var started: bool = crawler.attack.is_winding_up
	crawler.trigger_light_flinch()
	var resumed: bool = crawler.state == EnemyBase.State.CHASE and not crawler.attack.is_winding_up

	# Отмена при смене состояния не должна возвращать врага из FLEE в CHASE.
	crawler._set_state(EnemyBase.State.ATTACK)
	crawler.attack.start(target)
	crawler._set_state(EnemyBase.State.FLEE)
	var stayed: bool = crawler.state == EnemyBase.State.FLEE and not crawler.attack.is_winding_up
	print("Attack cancel: started=%s resumed=%s stayed=%s" % [started, resumed, stayed])
	crawler.queue_free()
	target.queue_free()
	quit(0 if started and resumed and stayed else 1)
