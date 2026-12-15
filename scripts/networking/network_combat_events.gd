extends RefCounted
## T-54.9: host-authoritative validation and execution of remote combat requests.

var _rate_ms: Dictionary = {}

func handle_combat_request(main, peer_id: int, request_id: int,
		attack_type: String, payload: Dictionary) -> void:
	if Net.mode != Net.MODE_HOST or int(main.current_location) != 2 or main.world_manager == null \
			or not is_instance_valid(main.world_manager) or NetUtil.in_barrier():
		Net.complete_enemy_combat_request(peer_id, request_id, false, "world_unavailable")
		return
	if main.network_player_spawner == null:
		Net.complete_enemy_combat_request(peer_id, request_id, false, "unknown_peer")
		return
	var avatars: Dictionary = main.network_player_spawner.get("avatars_by_peer")
	var avatar: Node3D = avatars.get(peer_id) as Node3D
	if avatar == null or not is_instance_valid(avatar) or bool(avatar.get("is_network_dead")) \
			or not bool(avatar.get("has_network_pose")) or Net.confirmed_death_peers.has(peer_id):
		Net.complete_enemy_combat_request(peer_id, request_id, false, "actor_unavailable")
		return

	var actor_position: Vector3 = avatar.get("target_position")
	var actor_yaw: float = float(avatar.get("target_yaw"))
	var equipped_tool: int = int(avatar.get("target_equipped_tool"))
	if not _vector_is_valid(actor_position) or not is_finite(actor_yaw):
		Net.complete_enemy_combat_request(peer_id, request_id, false, "invalid_actor")
		return
	var expected_tool: int = -1
	match attack_type:
		"laser": expected_tool = PlayerModelRig.EquippedTool.PISTOL
		"melee": expected_tool = PlayerModelRig.EquippedTool.PICKAXE
		"flame": expected_tool = PlayerModelRig.EquippedTool.FLAMETHROWER
		"dynamite": expected_tool = PlayerModelRig.EquippedTool.ITEM
		_: expected_tool = -1
	if expected_tool < 0 or equipped_tool != expected_tool:
		Net.complete_enemy_combat_request(peer_id, request_id, false, "tool_mismatch")
		return

	var efficiency: float = 1.0
	if attack_type != "dynamite":
		var raw_efficiency: Variant = payload.get("efficiency")
		if not (raw_efficiency is float or raw_efficiency is int):
			Net.complete_enemy_combat_request(peer_id, request_id, false, "invalid_payload")
			return
		efficiency = float(raw_efficiency)
		if not is_finite(efficiency) or efficiency < 0.5 or efficiency > 1.0:
			Net.complete_enemy_combat_request(peer_id, request_id, false, "invalid_payload")
			return

	var minimum_interval_ms: int = 700
	match attack_type:
		"melee": minimum_interval_ms = 500
		"flame": minimum_interval_ms = 90
		"dynamite": minimum_interval_ms = 1200
	var rate_key: String = "%d:%s" % [peer_id, attack_type]
	var now_ms: int = Time.get_ticks_msec()
	var previous_ms: int = int(_rate_ms.get(rate_key, -1000000))
	if now_ms - previous_ms < minimum_interval_ms:
		Net.complete_enemy_combat_request(peer_id, request_id, false, "cooldown")
		return
	_rate_ms[rate_key] = now_ms

	var actor_forward := Vector3(-sin(actor_yaw), 0.0, -cos(actor_yaw)).normalized()
	var accepted: bool = true
	match attack_type:
		"laser":
			var direction_raw: Variant = payload.get("direction", null)
			var origin_raw: Variant = payload.get("origin", null)
			var requested_net_id: int = int(payload.get("target_net_id", 0))
			if not (direction_raw is Vector3) or not _vector_is_valid(direction_raw) \
					or not (origin_raw is Vector3) or not _vector_is_valid(origin_raw) \
					or requested_net_id < 0 or (origin_raw as Vector3).distance_to(actor_position) > 2.5:
				accepted = false
			else:
				var laser_direction: Vector3 = (direction_raw as Vector3).normalized()
				var laser_flat_direction := Vector3(laser_direction.x, 0.0, laser_direction.z).normalized()
				if laser_flat_direction.length_squared() < 0.001 or actor_forward.dot(laser_flat_direction) < cos(deg_to_rad(85.0)):
					accepted = false
				else:
					var laser_origin: Vector3 = origin_raw
					var laser_query := PhysicsRayQueryParameters3D.create(laser_origin, laser_origin + laser_direction * 45.0, 1 | 2 | 16)
					var laser_hit: Dictionary = main.get_world_3d().direct_space_state.intersect_ray(laser_query)
					if not laser_hit.is_empty():
						var laser_enemy := laser_hit.get("collider") as EnemyBase
						if laser_enemy != null and laser_enemy.net_id > 0 and not laser_enemy.is_dead() \
								and (requested_net_id == 0 or laser_enemy.net_id == requested_net_id):
							laser_enemy.last_attacker_peer_id = peer_id
							var laser_db: Node = main.get_node_or_null("/root/GameDB")
							var laser_damage: float = 5.0
							if laser_db != null:
								laser_damage = float(laser_db.get_weapon("laser_pistol").get("damage", laser_damage))
							laser_enemy.take_laser_hit(laser_damage * efficiency, laser_direction, laser_hit.get("position", laser_enemy.global_position), false)
		"melee":
			var melee_range: float = 1.85
			var melee_angle: float = 50.0
			var melee_damage: float = 8.0
			var melee_knockback: float = 4.2
			var melee_db: Node = main.get_node_or_null("/root/GameDB")
			if melee_db != null:
				var melee_cfg: Dictionary = melee_db.get_weapon("pickaxe_hatchet")
				melee_range = float(melee_cfg.get("range", melee_range))
				melee_angle = float(melee_cfg.get("arc_half_angle_deg", melee_angle))
				melee_damage = float(melee_cfg.get("damage", melee_damage))
				melee_knockback = float(melee_cfg.get("knockback", melee_knockback))
			var melee_cos_limit: float = cos(deg_to_rad(melee_angle))
			for node in main.get_tree().get_nodes_in_group("enemies"):
				var melee_enemy := node as EnemyBase
				if melee_enemy == null or melee_enemy.net_id <= 0 or melee_enemy.is_dead():
					continue
				var melee_to_enemy: Vector3 = melee_enemy.global_position - actor_position
				melee_to_enemy.y = 0.0
				var melee_distance: float = melee_to_enemy.length()
				if melee_distance < 0.05 or melee_distance > melee_range or actor_forward.dot(melee_to_enemy / melee_distance) < melee_cos_limit:
					continue
				if not _has_los(main, actor_position + Vector3.UP * 0.7,
						melee_enemy.global_position + Vector3.UP * melee_enemy.center_offset):
					continue
				melee_enemy.last_attacker_peer_id = peer_id
				melee_enemy.take_damage(melee_damage * efficiency, melee_to_enemy.normalized(), melee_enemy.global_position, HealthComponent.DamageType.MELEE)
				melee_enemy.apply_knockback(melee_to_enemy.normalized() * melee_knockback)
		"flame":
			var flame_range: float = 5.5
			var flame_angle: float = 15.0
			var flame_dps: float = 3.0
			var burn_duration: float = 3.5
			var burn_dps: float = 4.0
			var flame_db: Node = main.get_node_or_null("/root/GameDB")
			if flame_db != null:
				var flame_cfg: Dictionary = flame_db.get_weapon("flamethrower")
				flame_range = float(flame_cfg.get("range", flame_range))
				flame_angle = float(flame_cfg.get("half_angle_deg", flame_angle))
				flame_dps = float(flame_cfg.get("dps", flame_dps))
				burn_duration = float(flame_cfg.get("burn_duration", burn_duration))
				burn_dps = float(flame_cfg.get("burn_dps", burn_dps))
			var flame_cos_limit: float = cos(deg_to_rad(flame_angle))
			for node in main.get_tree().get_nodes_in_group("enemies"):
				var flame_enemy := node as EnemyBase
				if flame_enemy == null or flame_enemy.net_id <= 0 or flame_enemy.is_dead():
					continue
				var flame_to_enemy: Vector3 = flame_enemy.global_position - actor_position
				flame_to_enemy.y = 0.0
				var flame_distance: float = flame_to_enemy.length()
				if flame_distance < 0.05 or flame_distance > flame_range or actor_forward.dot(flame_to_enemy / flame_distance) < flame_cos_limit:
					continue
				if not _has_los(main, actor_position + Vector3.UP * 0.65,
						flame_enemy.global_position + Vector3.UP * flame_enemy.center_offset):
					continue
				flame_enemy.last_attacker_peer_id = peer_id
				flame_enemy.take_damage(flame_dps * 0.10 * efficiency, Vector3.ZERO, flame_enemy.global_position, HealthComponent.DamageType.FIRE)
				flame_enemy.apply_burn(burn_duration, burn_dps * efficiency)
		"dynamite":
			var aim_raw: Variant = payload.get("aim_position", null)
			if not (aim_raw is Vector3) or not _vector_is_valid(aim_raw):
				accepted = false
			else:
				var aim_position: Vector3 = aim_raw
				var dynamite_spawn_pos: Vector3 = actor_position + actor_forward * 0.65 + Vector3.UP * 0.45
				var dynamite_to_target: Vector3 = aim_position - dynamite_spawn_pos
				dynamite_to_target.y = 0.0
				var dynamite_direction: Vector3 = dynamite_to_target.normalized() if dynamite_to_target.length_squared() > 0.0001 else actor_forward
				if dynamite_direction.length_squared() < 0.001 or actor_forward.dot(dynamite_direction) < cos(deg_to_rad(85.0)):
					accepted = false
				else:
					var dynamite_distance: float = clampf(dynamite_to_target.length(), 0.8, 6.4)
					var dynamite_db: Node = main.get_node_or_null("/root/GameDB")
					var heavy_k: float = 0.22
					if dynamite_db != null:
						heavy_k = float(dynamite_db.get_rpg_section("throw_ballistics").get("heavy_arc_factor", 0.22))
					var gravity: float = float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8))
					var ratio: float = clampf(dynamite_distance / 6.4, 0.0, 1.0)
					var vertical_speed: float = lerpf(1.4, 4.0, ratio) * clampf(1.0 / (1.0 + 0.5 * heavy_k), 0.55, 1.0)
					var drop_height: float = maxf(dynamite_spawn_pos.y - 0.15, 0.0)
					var flight_time: float = (vertical_speed + sqrt(vertical_speed * vertical_speed + 2.0 * gravity * drop_height)) / maxf(gravity, 0.1)
					var horizontal_speed: float = (dynamite_distance / maxf(flight_time, 0.1)) * (1.0 + flight_time * 0.35)
					main.world_manager.spawn_dynamite(dynamite_spawn_pos, dynamite_direction * horizontal_speed + Vector3.UP * vertical_speed, peer_id)
	if not accepted:
		Net.complete_enemy_combat_request(peer_id, request_id, false, "invalid_payload")
		return
	Net.complete_enemy_combat_request(peer_id, request_id, true, "ok")


func _vector_is_valid(value: Variant) -> bool:
	if not (value is Vector3):
		return false
	var v: Vector3 = value
	return is_finite(v.x) and is_finite(v.y) and is_finite(v.z) \
		and absf(v.x) <= 100000.0 and absf(v.y) <= 100000.0 and absf(v.z) <= 100000.0


func _has_los(main, from_pos: Vector3, to_pos: Vector3) -> bool:
	var query := PhysicsRayQueryParameters3D.create(from_pos, to_pos, 1 | 2)
	return main.get_world_3d().direct_space_state.intersect_ray(query).is_empty()
