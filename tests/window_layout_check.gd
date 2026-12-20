extends SceneTree

func _initialize() -> void:
	var manager := WindowStackManager.new()
	var occupied: Array[Rect2] = [Rect2(100, 100, 200, 200)]
	var point: Vector2 = manager._find_free_position(Vector2(120, 120), Vector2(150, 150), Vector2(800, 600), occupied)
	assert(not Rect2(point, Vector2(150, 150)).intersects(occupied[0]))
	assert(Rect2(Vector2.ZERO, Vector2(800, 600)).encloses(Rect2(point, Vector2(150, 150))))
	var fallback: Vector2 = manager._find_free_position(Vector2.ZERO, Vector2(800, 600), Vector2(800, 600), occupied)
	assert(fallback == Vector2.ZERO)
	print("Window layout checks passed")
	quit()
