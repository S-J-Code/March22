extends Node


func _ready() -> void:
	var avatar := preload("res://scenes/network_player_avatar.tscn").instantiate() as Node3D
	add_child(avatar)
	avatar.call("apply_network_pose", Vector3.ZERO, 0.0, true, false, 0, false, false, false, 0.0, false, 0.0, false, -1, false, 0.7)
	var rig: PlayerModelRig = avatar.get("model_rig") as PlayerModelRig
	assert(rig != null)
	assert(rig._action_anim == PlayerModelRig.ActionAnim.PATCH_SUIT)
	assert(is_equal_approx(rig._action_progress, 0.7))
	assert(rig._held_key.begins_with("patch_kit|"))
	avatar.call("apply_network_pose", Vector3.ZERO, 0.0)
	assert(rig._action_anim == PlayerModelRig.ActionAnim.NONE)
	assert(rig._held_key.is_empty())
	avatar.call("apply_network_pose", Vector3.ZERO, 0.0, true, false, 0, false, false, false, 0.0, false, 0.0, false, -1, false, 0.4)
	avatar.call("apply_network_death", Vector3.ZERO)
	assert(rig._action_anim == PlayerModelRig.ActionAnim.NONE)
	print("Network patch animation check passed")
	get_tree().quit()
