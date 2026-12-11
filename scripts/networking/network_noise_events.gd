extends RefCounted

func noise_requested(main, peer_id: int, noise_position: Vector3, noise_id: String, multiplier: float) -> void:
	if Net.mode != Net.MODE_HOST or main.current_location != main.Location.MINE or main.world_manager == null \
			or not is_instance_valid(main.world_manager) or NetUtil.in_barrier():
		return
	if NoiseBus.base_radius(noise_id) <= 0.0 or not noise_position.is_finite():
		return
	if main.network_player_spawner == null:
		return
	var avatars: Dictionary = main.network_player_spawner.get("avatars_by_peer")
	var avatar: Node3D = avatars.get(peer_id) as Node3D
	if avatar == null or not is_instance_valid(avatar) \
			or not bool(avatar.call("is_network_target_valid")):
		return
	var actor_position: Vector3 = avatar.get("target_position")
	if not main._network_combat_vector_is_valid(actor_position):
		return
	var offset: Vector3 = noise_position - actor_position
	if Vector2(offset.x, offset.z).length() > 18.0 or absf(offset.y) > 8.0:
		return
	NoiseBus.emit_authoritative_noise(noise_position, noise_id, multiplier, peer_id)
