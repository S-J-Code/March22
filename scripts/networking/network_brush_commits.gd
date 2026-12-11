extends RefCounted
class_name NetworkBrushCommits

func apply_commit(main, commit: Dictionary) -> void:
		if commit.is_empty() or main.world_manager == null or main.current_level <= 0:
			return
		var op_id: int = int(commit.get("op_id", 0))
		if op_id <= 0 or main._network_brush_applied_ops.has(op_id):
			return
		main._network_brush_applied_ops[op_id] = true
		main._network_brush_applied_order.append(op_id)
		while main._network_brush_applied_order.size() > 512:
			var old_op: int = main._network_brush_applied_order.pop_front()
			main._network_brush_applied_ops.erase(old_op)
	
		if Net.mode == Net.MODE_CLIENT:
			if typeof(commit.get("pos")) != TYPE_VECTOR3:
				return
			var pos: Vector3 = commit["pos"]
			var material_whitelist: Array = commit.get("material_whitelist", []) as Array
			var local_result: Dictionary = main.world_manager.apply_brush(
				pos, float(commit.get("radius", 0.0)), float(commit.get("strength", 0.0)),
				int(commit.get("mode_material", -1)), bool(commit.get("can_rock", true)),
				bool(commit.get("can_ore", true)), false, -1.0, material_whitelist,
				float(commit.get("ore_strength_mult", 1.0)), int(commit.get("op_seed", -1))
			)
			var local_versions: Dictionary = local_result.get("chunk_versions", {}) as Dictionary
			var host_versions: Dictionary = commit.get("chunk_versions", {}) as Dictionary
			if not main._brush_chunk_versions_match(local_versions, host_versions):
				push_warning("T-41: brush chunk_version mismatch for op_id=%d; chunk snapshot resync is T-43" % op_id)
	
		# The host creates and replicates ore pickups. Clients only apply the terrain
		# commit; spawning these locally would create non-authoritative duplicate props.
		if Net.mode != Net.MODE_CLIENT:
			var ore_drops: Array = commit.get("ore_drops", []) as Array
			var drop_pos: Vector3 = commit.get("pos", Vector3.ZERO) as Vector3
			var push_dir: Vector3 = commit.get("push_dir", Vector3.FORWARD) as Vector3
			for raw_drop in ore_drops:
				if typeof(raw_drop) != TYPE_DICTIONARY:
					continue
				var drop: Dictionary = raw_drop
				var mat_id: int = int(drop.get("mat_id", -1))
				var count: int = clampi(int(drop.get("count", 0)), 0, 8)
				if not ChunkData.is_ore(mat_id):
					continue
				for _i in range(count):
					main.world_manager.spawn_ore_chip_pickup(drop_pos, mat_id, push_dir)
	
		var requester_peer: int = int(commit.get("requester_peer_id", -1))
		var brush_kind: String = str(commit.get("kind", ""))
		# The requester already emits its local chips in apply_network_brush_commit.
		# Other peers render the same confirmed impact from their local particle emitter.
		if brush_kind == "pickaxe" and requester_peer != Net.get_local_peer_id() \
				and main.player != null and is_instance_valid(main.player):
			var impact_pos: Vector3 = commit.get("pos", Vector3.ZERO)
			var push_dir: Vector3 = commit.get("push_dir", Vector3.FORWARD)
			if impact_pos.is_finite() and push_dir.is_finite():
				if float(commit.get("rock_removed", 0.0)) > 0.0 \
						or not (commit.get("ore_collected", {}) as Dictionary).is_empty():
					main.player.call("_emit_pickaxe_chips", impact_pos, push_dir,
						int(commit.get("hit_material", ChunkData.MaterialType.ROCK)), false)
				elif bool(commit.get("hit_hard_rock", false)):
					main.player.call("_emit_pickaxe_chips", impact_pos, push_dir,
						ChunkData.MaterialType.HARD_ROCK, true)
		if requester_peer == Net.get_local_peer_id() and main.player != null:
			main.player.apply_network_brush_commit(commit)
	

func chunk_versions_match(local_versions: Dictionary, host_versions: Dictionary) -> bool:
	if local_versions.size() != host_versions.size():
		return false
	for key in host_versions.keys():
		if int(local_versions.get(key, -1)) != int(host_versions[key]):
			return false
	return true


func handle_rejected(main, request_id: int, reason: String) -> void:
	if main.player != null:
		main.player.handle_network_brush_rejected(request_id, reason)


func reset_session_state(main) -> void:
	main._network_brush_rate_ms.clear()
	main._network_brush_applied_ops.clear()
	main._network_brush_applied_order.clear()
	main._network_pickaxe_ore_accum.clear()
	if main.player != null:
		main.player.reset_network_brush_session()
