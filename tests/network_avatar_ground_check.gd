extends Node


func _ready() -> void:
	var avatar := preload("res://scenes/network_player_avatar.tscn").instantiate() as Node3D
	add_child(avatar)
	var floor_y: float = 2.0
	var center := Vector3(0.0, floor_y + 0.8, 0.0)
	avatar.call("apply_network_pose", center, 0.6)
	var rig: PlayerModelRig = avatar.get("model_rig") as PlayerModelRig
	assert(rig != null)
	assert(is_equal_approx(rig.global_position.y, floor_y))
	avatar.call("apply_network_death", center)
	assert(rig._is_dead_pose)
	assert(is_zero_approx((avatar.get_node("Visuals") as Node3D).rotation.x))
	await get_tree().create_timer(1.0).timeout
	avatar.call("apply_network_revive", center, 0.6)
	assert(not rig._is_dead_pose)
	assert(is_equal_approx(rig.global_position.y, floor_y))
	assert(rig.rotation.is_zero_approx())
	print("Network avatar ground check passed")
	get_tree().quit()
