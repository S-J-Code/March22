extends Node
## Создание и удаление визуальных сетевых аватаров.
## Этот узел не управляет игровыми персонажами и не меняет офлайн-сцену.

const AVATAR_SCENE: PackedScene = preload("res://scenes/network_player_avatar.tscn")

var avatars_by_peer: Dictionary = {}

func spawn_remote_avatar(peer_id: int, world_position: Vector3 = Vector3.ZERO, yaw: float = 0.0) -> Node3D:
	if peer_id <= 0:
		return null
	if avatars_by_peer.has(peer_id):
		var existing: Node3D = avatars_by_peer[peer_id] as Node3D
		if is_instance_valid(existing):
			existing.call("apply_network_pose", world_position, yaw)
			return existing

	var avatar := AVATAR_SCENE.instantiate() as Node3D
	if avatar == null:
		return null
	avatar.name = "RemotePlayer_%d" % peer_id
	avatar.set("peer_id", peer_id)
	avatar.add_to_group("player")
	avatar.add_to_group("network_teammates")
	add_child(avatar)
	avatar.call("apply_network_pose", world_position, yaw)
	avatars_by_peer[peer_id] = avatar
	return avatar

func update_remote_pose(peer_id: int, world_position: Vector3, yaw: float, flashlight_on: bool = true, moving: bool = false, equipped_tool: int = 0, sneaking: bool = false, pistol_battery_present: bool = false, has_ore_canister: bool = false, ore_fill_ratio: float = 0.0, has_slag_canister: bool = false, slag_fill_ratio: float = 0.0, has_backpack: bool = false, stamp: int = -1, suit_powered: bool = false, patch_progress: float = -1.0, suit_leaking: bool = false, helping: bool = false) -> void:
	var avatar: Node3D = avatars_by_peer.get(peer_id) as Node3D
	if avatar != null and is_instance_valid(avatar):
		avatar.call("apply_network_pose", world_position, yaw, flashlight_on, moving, equipped_tool, sneaking, pistol_battery_present, has_ore_canister, ore_fill_ratio, has_slag_canister, slag_fill_ratio, has_backpack, stamp, suit_powered, patch_progress, suit_leaking, helping)

func despawn_remote_avatar(peer_id: int) -> void:
	var avatar: Node3D = avatars_by_peer.get(peer_id) as Node3D
	avatars_by_peer.erase(peer_id)
	if avatar != null and is_instance_valid(avatar):
		avatar.queue_free()

func clear_remote_avatars() -> void:
	for peer_id in avatars_by_peer.keys():
		despawn_remote_avatar(int(peer_id))

func mark_remote_player_dead(peer_id: int, death_position: Vector3) -> void:
	var avatar: Node3D = avatars_by_peer.get(peer_id) as Node3D
	if avatar != null and is_instance_valid(avatar) and avatar.has_method("apply_network_death"):
		avatar.call("apply_network_death", death_position)


func revive_remote_player(peer_id: int, world_position: Vector3, yaw: float = 0.0) -> void:
	var avatar: Node3D = avatars_by_peer.get(peer_id) as Node3D
	if avatar == null or not is_instance_valid(avatar):
		spawn_remote_avatar(peer_id, world_position, yaw)
		return
	if avatar.has_method("apply_network_revive"):
		avatar.call("apply_network_revive", world_position, yaw)
	else:
		avatar.call("apply_network_pose", world_position, yaw)
