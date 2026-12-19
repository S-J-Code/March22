extends Node


func _ready() -> void:
	var spawner := preload("res://scripts/networking/player_spawner.gd").new()
	add_child(spawner)
	var avatar: Node3D = spawner.spawn_remote_avatar(2)
	var particles: GPUParticles3D = avatar.get("_leak_particles") as GPUParticles3D
	assert(particles != null and not particles.emitting)
	spawner.update_remote_pose(2, Vector3.ZERO, 0.0, true, false, 0, false, false, false, 0.0, false, 0.0, false, -1, false, -1.0, true)
	assert(particles.emitting)
	spawner.update_remote_pose(2, Vector3.ZERO, 0.0)
	assert(not particles.emitting)
	spawner.update_remote_pose(2, Vector3.ZERO, 0.0, true, false, 0, false, false, false, 0.0, false, 0.0, false, -1, false, -1.0, true)
	spawner.mark_remote_player_dead(2, Vector3.ZERO)
	assert(not particles.emitting)
	spawner.revive_remote_player(2, Vector3.ZERO)
	assert(not particles.emitting)
	print("Network suit leak check passed")
	get_tree().quit()
