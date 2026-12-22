# T-54.9: Dedicated host-authoritative world-prop replication and client replica handling.
extends RefCounted

func send_snapshot(main, peer_id: int) -> void:
	if Net.mode != Net.MODE_HOST or main.world_manager == null or not is_instance_valid(main.world_manager):
		Net.send_prop_snapshot(peer_id, [])
		return
	var props: Array = []
	for node in main.get_tree().get_nodes_in_group("world_pickups"):
		if node is WorldPickup and is_instance_valid(node):
			var pickup: WorldPickup = node as WorldPickup
			if pickup.net_id <= 0 or pickup.item_data == null:
				continue
			props.append({"net_id": pickup.net_id, "item_id": pickup.item_data.id, "count": pickup.count, "meta": pickup.meta_data.duplicate(true), "position": pickup.global_position, "rotation": pickup.global_rotation})
	for node in main.get_tree().get_nodes_in_group("flares"):
		if node is FlareEntity and is_instance_valid(node):
			var flare: FlareEntity = node as FlareEntity
			if flare.net_id <= 0:
				continue
			props.append({"net_id": flare.net_id, "kind": "flare", "position": flare.global_position, "rotation": flare.global_rotation, "velocity": flare.linear_velocity, "burn_left": flare._time_left, "lit": flare.is_burning, "flare_upgrade": flare.upgrade_tier})
	for node in main.get_tree().get_nodes_in_group("dynamite_entities"):
		if node is DynamiteEntity and is_instance_valid(node):
			var dynamite: DynamiteEntity = node as DynamiteEntity
			if dynamite.net_id <= 0 or dynamite._exploded:
				continue
			props.append({"net_id": dynamite.net_id, "kind": "dynamite", "position": dynamite.global_position, "rotation": dynamite.global_rotation, "velocity": dynamite.linear_velocity, "fuse_time": maxf(dynamite._fuse_left, 0.1), "owner_peer_id": dynamite.owner_peer_id})
	Net.send_prop_snapshot(peer_id, props)


func apply_snapshot(main, props: Array) -> void:
	if not NetUtil.is_client() or main.world_manager == null or not is_instance_valid(main.world_manager):
		return
	for node in main.get_tree().get_nodes_in_group("world_pickups") + main.get_tree().get_nodes_in_group("flares") + main.get_tree().get_nodes_in_group("dynamite_entities"):
		if is_instance_valid(node) and int(node.get("net_id")) > 0:
			node.queue_free()
	var seen_net_ids: Dictionary = {}
	for raw_prop in props:
		if not (raw_prop is Dictionary):
			continue
		var prop: Dictionary = raw_prop as Dictionary
		var net_id: int = int(prop.get("net_id", 0))
		var position: Variant = prop.get("position", null)
		var rotation: Variant = prop.get("rotation", null)
		var kind: String = str(prop.get("kind", "pickup"))
		if net_id <= 0 or seen_net_ids.has(net_id):
			continue
		if not (position is Vector3) or not (rotation is Vector3):
			continue
		if not (position as Vector3).is_finite() or not (rotation as Vector3).is_finite():
			continue
		if kind not in ["pickup", "flare", "dynamite"]:
			continue
		seen_net_ids[net_id] = true
		spawn_prop(main, prop)


func spawn_prop(main, prop: Dictionary) -> void:
	if not NetUtil.is_client() or main.world_manager == null or not is_instance_valid(main.world_manager):
		return
	var net_id: int = int(prop.get("net_id", 0))
	if net_id <= 0:
		return
	for group_name in ["world_pickups", "dynamite_entities", "flares"]:
		for existing in main.get_tree().get_nodes_in_group(group_name):
			if not is_instance_valid(existing) or existing.is_queued_for_deletion():
				continue
			if int(existing.get("net_id")) == net_id:
				apply_state(main, prop)
				return
	var kind: String = str(prop.get("kind", "pickup"))
	if kind == "dynamite":
		var dyn := DynamiteEntity.new()
		dyn.net_id = int(prop.get("net_id", 0))
		dyn.fuse_time = clampf(float(prop.get("fuse_time", 2.2)), 0.1, 10.0)
		dyn.owner_peer_id = clampi(int(prop.get("owner_peer_id", 1)), 1, 65535)
		main.world_manager.add_child(dyn)
		dyn.global_position = prop.get("position", Vector3.ZERO) as Vector3
		dyn.global_rotation = prop.get("rotation", Vector3.ZERO) as Vector3
		dyn.freeze = true
		return
	if kind == "flare":
		var flare := FlareEntity.new()
		flare.upgrade_tier = clampi(int(prop.get("flare_upgrade", 0)), 0, ProgressionManager.MAX_FLARE_UPGRADES)
		flare.net_id = int(prop.get("net_id", 0))
		flare.start_lit = bool(prop.get("lit", true))
		flare.start_burn_left = float(prop.get("burn_left", -1.0))
		main.world_manager.add_child(flare)
		flare.global_position = prop.get("position", Vector3.ZERO) as Vector3
		flare.global_rotation = prop.get("rotation", Vector3.ZERO) as Vector3
		flare.freeze = true
		return
	var item_id: String = str(prop.get("item_id", ""))
	var db: Node = main.get_tree().root.get_node_or_null("GameDB")
	if item_id.is_empty() or db == null or not db.has_method("make_item_data"):
		return
	var item: ItemData = db.call("make_item_data", item_id) as ItemData
	if item == null:
		return
	var pickup := WorldPickup.new()
	pickup.net_id = int(prop.get("net_id", 0))
	pickup.item_data = item
	pickup.count = clampi(int(prop.get("count", 1)), 1, 9999)
	pickup.meta_data = prop.get("meta", {}) as Dictionary
	main.world_manager.add_child(pickup)
	pickup.global_position = prop.get("position", Vector3.ZERO) as Vector3
	pickup.global_rotation = prop.get("rotation", Vector3.ZERO) as Vector3
	pickup.freeze = true


func apply_state(main, prop: Dictionary) -> void:
	if not NetUtil.is_client():
		return
	var net_id: int = int(prop.get("net_id", 0))
	for node in main.get_tree().get_nodes_in_group("world_pickups") + main.get_tree().get_nodes_in_group("dynamite_entities") + main.get_tree().get_nodes_in_group("flares"):
		if not is_instance_valid(node) or node.is_queued_for_deletion():
			continue
		if int(node.get("net_id")) == net_id and node is Node3D:
			var pickup := node as Node3D
			var smoother: Node = pickup.get_node_or_null("Smoother")
			if smoother == null:
				smoother = preload("res://scripts/networking/net_prop_smoother.gd").new()
				smoother.name = "Smoother"
				pickup.add_child(smoother)
			smoother.call("push", prop.get("position", pickup.global_position), prop.get("rotation", pickup.global_rotation))
			if pickup is WorldPickup and prop.has("count"):
				(pickup as WorldPickup).count = clampi(int(prop.get("count", 1)), 1, 9999)
			if pickup is RigidBody3D:
				var body := pickup as RigidBody3D
				body.linear_velocity = prop.get("velocity", Vector3.ZERO) as Vector3
				# Host owns prop physics. Client replicas stay frozen and are
				# positioned from authoritative snapshots, never locally simulated.
				body.freeze = true
			if pickup is FlareEntity:
				var flare := pickup as FlareEntity
				flare._time_left = maxf(0.0, float(prop.get("burn_left", flare._time_left)))
				var host_lit: bool = bool(prop.get("lit", flare.is_burning))
				if not host_lit and flare.is_burning:
					flare._become_spent_marker(false)
					if main.world_manager != null and is_instance_valid(main.world_manager):
						main.world_manager.register_network_spent_flare(flare)
			return


func apply_settled(main, net_id: int, pos: Vector3, rot: Vector3, vel: Vector3) -> void:
	apply_state(main, {"net_id": net_id, "position": pos, "rotation": rot, "velocity": vel})


func show_dynamite_explosion(main, pos: Vector3, radius: float, rock_color: Color, fx_tier: String) -> void:
	if not NetUtil.is_client() or main.world_manager == null or not is_instance_valid(main.world_manager):
		return
	# Clients render the replicated blast FX and its positional sound; gameplay damage and terrain remain host-authoritative.
	ExplosionFX.spawn(main.get_parent(), pos, radius, rock_color, Color(1.0, 0.55, 0.15), main.world_manager, {}, fx_tier)
	if main.sound_manager != null:
		main.sound_manager.play_3d("dynamite_boom", pos, 2.0, 0.0, 0, true)

func remove_prop(main, net_id: int) -> void:
	for group_name in ["world_pickups", "dynamite_entities", "flares"]:
		for node in main.get_tree().get_nodes_in_group(group_name):
			if int(node.get("net_id")) == net_id:
				node.queue_free()


