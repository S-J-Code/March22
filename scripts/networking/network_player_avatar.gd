extends Node3D
## Лёгкий сетевой аватар: только визуальное представление, без ввода,
## камеры, инвентаря, урона и локальной игровой симуляции.

@onready var visuals: Node3D = $Visuals

func apply_network_pose(world_position: Vector3, yaw: float) -> void:
	global_position = world_position
	visuals.rotation.y = yaw
