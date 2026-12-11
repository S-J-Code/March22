extends RefCounted

const ALLOWED_SOUND_IDS: Array[String] = ["laser_shot", "drop_rock", "drop_dirt", "drop_slime", "drop_water", "drop_lava", "step_rock", "step_dirt", "step_slime", "step_water", "step_lava"]


func sound_requested(main, peer_id: int, position: Vector3, sound_id: String) -> void:
	if Net.mode != Net.MODE_HOST or not ALLOWED_SOUND_IDS.has(sound_id) or not position.is_finite():
		return
	if main.network_player_spawner == null:
		return
	var avatars: Dictionary = main.network_player_spawner.get("avatars_by_peer")
	var avatar: Node3D = avatars.get(peer_id) as Node3D
	if avatar == null or not is_instance_valid(avatar) or not bool(avatar.call("is_network_target_valid")):
		return
	var actor_position_raw: Variant = avatar.get("target_position")
	if not (actor_position_raw is Vector3):
		return
	var actor_position: Vector3 = actor_position_raw
	var offset: Vector3 = position - actor_position
	if Vector2(offset.x, offset.z).length() > 18.0 or absf(offset.y) > 8.0:
		return
	if main.sound_manager != null:
		main.sound_manager.play_3d(sound_id, position, -11.0)
	Net.broadcast_sound_event(position, sound_id, peer_id)


func sound_received(main, position: Vector3, sound_id: String) -> void:
	if not NetUtil.is_client() or not ALLOWED_SOUND_IDS.has(sound_id) or not position.is_finite():
		return
	if main.sound_manager != null:
		main.sound_manager.play_3d(sound_id, position, -11.0)
