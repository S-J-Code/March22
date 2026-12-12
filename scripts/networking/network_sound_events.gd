extends RefCounted

const ALLOWED_SOUND_IDS: Array[String] = ["laser_shot", "drop_rock", "drop_dirt", "drop_slime", "drop_water", "drop_lava", "step_rock", "step_dirt", "step_slime", "step_water", "step_lava", "pickaxe_swing", "pickaxe_hit_flesh", "pickaxe_hit_rock", "pickaxe_clang", "flare_land"]


func sound_requested(main, peer_id: int, position: Vector3, sound_id: String, sneaking: bool) -> void:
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
	_play_sound(main, position, sound_id, sneaking)
	Net.broadcast_sound_event(position, sound_id, peer_id, sneaking)


func sound_received(main, position: Vector3, sound_id: String, sneaking: bool) -> void:
	if not NetUtil.is_client() or not ALLOWED_SOUND_IDS.has(sound_id) or not position.is_finite():
		return
	_play_sound(main, position, sound_id, sneaking)


func _play_sound(main, position: Vector3, sound_id: String, sneaking: bool = false) -> void:
	if main.sound_manager == null:
		return
	var is_footstep: bool = sound_id.begins_with("step_")
	var is_pickaxe: bool = sound_id.begins_with("pickaxe_")
	var volume_db: float = (-28.0 if sneaking else -20.0) if is_footstep else (-4.0 if is_pickaxe else -11.0)
	var in_mine: bool = main.current_location == main.Location.MINE
	main.sound_manager.play_3d(sound_id, position, volume_db, 0.08, 120, in_mine)
