extends WorldManager

var test_level: float = 0.0

func _ready() -> void:
	set_physics_process(false)
	set_process(false)

func peek_liquid_at(_pos: Vector3) -> Dictionary:
	return {"type": ChunkData.LiquidType.WATER, "level": test_level}

func water_current_at(_pos: Vector3) -> Vector3:
	return Vector3.ZERO
