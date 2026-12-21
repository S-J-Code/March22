extends Node

var main: Node
var st: PlayerStatsComponent
var inv: InventoryComponent
var zone := "base"
var pending := ""
var start_pos := Vector3.ZERO
var timer := 0.0
var scans := {}
var scan_delay := 0.0
var next_status := 0
var waiting := false
var pending_revision := -1
var inventory_before: Dictionary = {}
var crafted_inventory: Dictionary = {}
var ability_hint := Label.new()
var hint_tick := 0
var echo_label := Label.new()
var echo_timeout := 0

func setup(game: Node) -> void:
	main = game
	st = main.player.stats
	inv = main.player.inventory
	st.allocation_requested.connect(_allocate)
	st.ability_requested.connect(_activate)
	st.craft_requested.connect(_craft)
	inv.inventory_changed.connect(_equipment)
	st.stats_changed.connect(_equipment)
	main.player.survival.talent_hit.connect(_cancel)
	Net.talent_command.connect(command)
	Net.talent_update.connect(_receive)
	Net.talent_kill.connect(kill)
	main.ui_layer.add_child(ability_hint)
	ability_hint.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
	ability_hint.position -= Vector2(300, 48)
	ability_hint.size = Vector2(275, 24)
	ability_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	ability_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ability_hint.add_theme_constant_override("outline_size", 5)
	ability_hint.modulate = Color("8feada")
	main.ui_layer.add_child(echo_label)
	echo_label.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	echo_label.grow_horizontal = Control.GROW_DIRECTION_BOTH
	echo_label.position.y = 100
	echo_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	echo_label.add_theme_font_size_override("font_size", 19)
	echo_label.add_theme_color_override("font_color", Color.AQUAMARINE)
	echo_label.add_theme_constant_override("outline_size", 6)
	echo_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_equipment()


func _equipment() -> void:
	inv.frame_allowed = st.perk() == "strength"
	var item: ItemData = inv.backpack_equip_slot.get("item")
	st.wearing_frame = item != null and item.id == "backpack_exoframe"
	main.player.survival.stamina = minf(main.player.survival.stamina, st.get_max_stamina())


func enter_area() -> void:
	_cancel()
	waiting = false
	pending_revision = -1
	ability_hint.text = ""
	scans.clear()
	echo_label.text = ""
	zone = ["base", "outdoors", "depth_%d" % main.current_level][main.current_location]
	st.set_area(zone)
	if Net.mode == Net.MODE_HOST and zone == "base":
		for uuid in main.save_manager.guest_profiles:
			var profile: Dictionary = main.save_manager.guest_profiles[uuid]
			if profile.has("player_stats"):
				var temp := PlayerStatsComponent.new()
				temp.load_save_data(profile.player_stats)
				temp.set_area(zone)
				profile.player_stats = temp.get_save_data()
				temp.free()


func _actor(peer: int) -> PlayerStatsComponent:
	if peer == 1:
		return st
	var uuid := Net.talent_uuid(peer)
	if uuid.is_empty():
		return null
	var profile: Dictionary = main.save_manager.guest_profiles.get(uuid, {})
	var guest := PlayerStatsComponent.new()
	guest.load_save_data(profile.get("player_stats", {}), zone != "base")
	guest.area = zone
	if guest.density_area != zone:
		guest.density_area = zone
		guest.density = 0
	return guest


func _commit(peer: int, actor: PlayerStatsComponent, action: String, persist := false, old: Dictionary = {}) -> void:
	var snapshot := actor.get_save_data()
	var saves: SaveManager = main.save_manager
	if peer == 1:
		saves.capture_player_stats(actor)
	else:
		var uuid := Net.talent_uuid(peer)
		var profile: Dictionary = saves.guest_profiles.get(uuid, {})
		if not crafted_inventory.is_empty():
			inventory_before = profile.get("player_inventory", {})
			profile.player_inventory = crafted_inventory
		profile.player_stats = snapshot
		saves.guest_profiles[uuid] = profile
		actor.free()
	if persist and not saves.save_game():
		push_error("Talent save failed")
		if not old.is_empty():
			scans.erase(peer)
			if peer == 1:
				actor.load_save_data(old)
				saves.capture_player_stats(actor)
				if not inventory_before.is_empty():
					saves.player_profile.player_inventory = inventory_before
					saves.restore_player_inventory(inv)
			else:
				saves.guest_profiles[Net.talent_uuid(peer)].player_stats = old
				if not crafted_inventory.is_empty():
					saves.guest_profiles[Net.talent_uuid(peer)].player_inventory = inventory_before
			snapshot = old
			action = "reject"
	inventory_before = {}
	crafted_inventory = {}
	if peer != 1:
		Net.send_talents(peer, snapshot, action)
	else:
		_result(action)


func _can_play(peer: int) -> bool:
	if not main._session_active or main._is_transitioning or Net.is_client():
		return false
	if peer == 1:
		return not main._is_player_dead and not main.player.is_dead
	return Net.handshake_peers.has(peer) and not Net.confirmed_death_peers.has(peer) and not Net.pending_death_peers.has(peer)


func kill(peer: int, enemy: String, amount: int, reward_multiplier: float = 1.0) -> void:
	if not _can_play(peer) or zone == "base" or enemy == "player_zombie":
		return
	var actor := _actor(peer)
	if actor:
		actor.award("kill", amount, reward_multiplier)
		_commit(peer, actor, "xp")


func dig(peer: int, result: Dictionary) -> void:
	if not _can_play(peer) or zone == "base":
		return
	var actor := _actor(peer)
	if actor:
		actor.dig(result.get("rock_removed", 0.0), result.get("ore_collected", {}))
		_commit(peer, actor, "xp")


func death(peer: int, persist: bool = true) -> int:
	scans.erase(peer)
	var actor := _actor(peer)
	if actor == null:
		return 0
	var before := actor.free_milli
	actor.penalize()
	var lost := before - actor.free_milli
	_commit(peer, actor, "death", persist)
	return lost


func _allocate(plan: Array, expected: int) -> void:
	if not waiting and expected == st.revision:
		_request("allocate", plan)


func _request(action: String, plan: Array = []) -> void:
	if waiting:
		return
	waiting = true
	pending_revision = st.revision
	if action != "allocate" and Net.is_client():
		plan = [main._make_network_death_inventory_snapshot()]
	if Net.is_client():
		Net.request_talent(action, st.revision, plan)
	else:
		command(1, action, st.revision, plan)


func command(peer: int, action: String, revision: int, plan: Array) -> void:
	var actor := _actor(peer)
	if actor == null:
		return
	var accepted := false
	var old := actor.get_save_data()
	var now := Time.get_ticks_msec()
	if _can_play(peer) and actor.revision == revision and not actor.penalized:
		if action == "allocate":
			accepted = actor.allocate(plan, revision)
		elif zone != "base" and actor.cooldown_until <= now and _validate_equipment(peer, action, plan):
			var cfg := GameDB.talents
			if action == "strength" and actor.perk() == action:
				actor.cooldown_until = now + roundi(cfg.exoframe.boost_cooldown_sec * 1000)
				accepted = true
			elif action == "agility" and actor.perk() == action:
				actor.cooldown_until = now + roundi(cfg.echo.cooldown_sec * 1000)
				scans[peer] = now + roundi(cfg.echo.listen_sec * 1000)
				accepted = true
			elif action in ["flare", "patch_kit"] and actor.perk() == "engineering" and actor.crafts < cfg.workshop.crafts_per_raid:
				actor.crafts += 1
				actor.last_craft = "talent:%s:%d" % [Net.talent_uuid(peer), actor.revision + 1]
				if peer != 1:
					var source: InventoryComponent = main._deserialize_network_death_inventory(plan[0])
					source.hotbar_links.assign(plan[0].hotbar_links)
					_assemble(source, action)
					var tmp := SaveManager.new()
					tmp.capture_player_inventory(source)
					crafted_inventory = tmp.player_profile.player_inventory
					tmp.free()
					source.free()
				accepted = true
			if accepted:
				actor._changed()
	if accepted and peer == 1 and action != "allocate":
		inventory_before = main._make_network_death_inventory_snapshot()
		_apply_cost(action)
		main.save_manager.capture_player_inventory(inv)
	if not accepted:
		# Rejected commands must leave the stored profile untouched.
		if peer != 1:
			Net.send_talents(peer, old, "reject")
			actor.free()
		else:
			_result("reject")
		return
	_commit(peer, actor, action, true, old)


func _validate_equipment(peer: int, action: String, plan: Array) -> bool:
	var source := inv
	if peer != 1:
		if plan.size() != 1 or not plan[0] is Dictionary:
			return false
		source = main._deserialize_network_death_inventory(plan[0])
		if source == null:
			return false
	var valid := false
	if action in ["strength", "agility"]:
		var frame: ItemData = source.backpack_equip_slot.get("item")
		var power := source.get_battery_fill()
		var pct := float(GameDB.talents.echo.cost_pct if action == "agility" else GameDB.talents.exoframe.boost_cost_pct)
		valid = power.y > 0 and power.x >= power.y * pct / 100.0
		if action == "strength":
			valid = valid and frame != null and frame.id == "backpack_exoframe"
	elif action in ["flare", "patch_kit"]:
		valid = _has_parts(action, source)
	if peer != 1:
		source.free()
	return valid


func _receive(snapshot: Dictionary, action: String, payload: Array) -> void:
	if not main._session_active:
		return
	if action == "scan":
		_display_scan(payload)
		return
	var received := int(snapshot.get("revision", -1))
	if received < st.revision:
		return
	st.load_save_data(snapshot)
	if action not in ["xp", "death", "reject"]:
		if not waiting or pending_revision + 1 != received:
			return
		_apply_cost(action)
	_result(action)


func _assemble(source: InventoryComponent, action: String) -> void:
	var parts := _parts(action)
	source.set_block_signals(true)
	for id in parts:
		source.consume_item_id(id, parts[id])
	source.add_item(GameDB.make_item_data(action), 1)
	source.set_block_signals(false)
	source.inventory_changed.emit()


func _apply_cost(action: String) -> void:
	if action in ["flare", "patch_kit"] and _has_parts(action):
		_assemble(inv, action)
		if Net.is_client():
			if not ClientChestInventoryRecovery.commit_inventory(main.save_manager, inv, st.last_craft, Net.client_chest_world_id, 0, main.player.survival):
				push_error("Field craft checkpoint failed")
	elif action in ["strength", "agility"]:
		var cost := _power_cost(action)
		if cost > 0:
			inv.drain_equipped_battery(cost)


func _result(action: String) -> void:
	if action == "xp":
		return
	waiting = false
	if action == "death":
		_cancel()
		return
	if action == "reject":
		_notify("TAL_REJECT")
		return
	if action in ["flare", "patch_kit"]:
		main._checkpoint_client_inventory_at_safe_point()
		main._submit_guest_profile()
		_notify("TAL_DONE")
	elif action in ["strength", "agility"]:
		if action == "strength":
			st.boost_until = Time.get_ticks_msec() + roundi(GameDB.talents.exoframe.boost_sec * 1000)
			_notify("TAL_BOOST")
	elif action == "allocate":
		_notify("TAL_SAVED")


func _notify(key: String, suffix := "") -> void:
	main.player.status_message.emit(GameDB.t(key, key) + suffix, 2.0)


func _power_cost(action: String) -> float:
	var cfg := GameDB.talents
	var pct := float(cfg.echo.cost_pct if action == "agility" else cfg.exoframe.boost_cost_pct)
	return inv.get_battery_fill().y * pct / 100.0 / maxf(0.01, inv.get_equipped_battery_loss_multiplier())


func _activate() -> void:
	if not main._session_active or main._is_transitioning or waiting or main._is_player_dead:
		return
	if not pending.is_empty():
		_cancel()
		return
	var ability := st.perk()
	if zone == "base" or ability.is_empty():
		_notify("TAL_LOCK")
		return
	if ability == "engineering":
		main.player.is_inventory_open = true
		main.player.inventory_toggled.emit(true)
		main.character_window.show_stats_tab()
		return
	if ability == "strength" and not st.frame_active():
		_notify("TAL_FRAME")
		return
	if st.cooldown_until > Time.get_ticks_msec():
		_notify("TAL_WAIT", str(ceili((st.cooldown_until - Time.get_ticks_msec()) / 1000.0)))
		return
	var power := inv.get_battery_fill()
	if power.y <= 0 or power.x < _power_cost(ability) * inv.get_equipped_battery_loss_multiplier():
		_notify("TAL_POWER")
		return
	if ability == "agility":
		_begin(ability, GameDB.talents.echo.prepare_sec)
	else:
		_request(ability)


func _parts(product: String) -> Dictionary:
	var cfg: Dictionary = GameDB.talents.workshop
	var prefix := "flare" if product == "flare" else "patch"
	var parts := {"torn_cloth": int(cfg.cloth_each)}
	var material: String = cfg[prefix + "_material"]
	parts[material] = int(parts.get(material, 0)) + int(cfg[prefix + "_count"])
	return parts


func _has_parts(product: String, source: InventoryComponent = null) -> bool:
	if not source:
		source = inv
	var parts := _parts(product)
	for id in parts:
		if source.count_item_id(id) < parts[id]:
			return false
	return source.get_add_capacity(GameDB.make_item_data(product), 1) == 1


func _craft(product: String) -> void:
	if waiting or not pending.is_empty() or zone == "base" or st.perk() != "engineering" or st.crafts >= GameDB.talents.workshop.crafts_per_raid:
		return
	if not _has_parts(product):
		_notify("TAL_PARTS")
		return
	main.character_window.close_window()
	_begin(product, GameDB.talents.workshop.craft_sec)


func _begin(action: String, seconds: float) -> void:
	pending = action
	start_pos = main.player.global_position
	timer = seconds
	next_status = 0


func _cancel() -> void:
	pending = ""
	timer = 0


func _process(delta: float) -> void:
	if not main._session_active or main._is_transitioning or main._is_player_dead:
		ability_hint.text = ""
		echo_label.text = ""
		_cancel()
		return
	var now := Time.get_ticks_msec()
	if now >= hint_tick:
		hint_tick = now + 200
		ability_hint.text = ""
		if zone != "base" and not st.perk().is_empty():
			var name_key := str({"strength":"TAL_EXO", "agility":"TAL_ECHO", "engineering":"TAL_CRAFT"}[st.perk()])
			var state := GameDB.t("TAL_READY")
			if st.perk() == "engineering":
				state = "%d / %d" % [GameDB.talents.workshop.crafts_per_raid - st.crafts, GameDB.talents.workshop.crafts_per_raid]
			elif st.perk() == "strength" and not st.frame_active():
				state = "—"
			elif st.cooldown_until > now:
				state = str(ceili((st.cooldown_until - now) / 1000.0))
			ability_hint.text = "[T]  %s   ·   %s" % [GameDB.t(name_key), state]
	if now >= echo_timeout and not echo_label.text.is_empty():
		echo_label.text = ""
	if not pending.is_empty():
		if main._is_transitioning or main.player.is_dead or start_pos.distance_to(main.player.global_position) > 0.15:
			_cancel()
			_notify("TAL_CANCEL")
		else:
			timer -= delta
			if now >= next_status:
				_notify("TAL_WORK", "%.1f" % timer)
				next_status = now + 500
			if timer <= 0:
				var action := pending
				_cancel()
				if action == "agility" or _has_parts(action):
					_request(action)
				else:
					_notify("TAL_PARTS")
	if scans.is_empty():
		return
	scan_delay -= delta
	if scan_delay > 0:
		return
	scan_delay = 1.0 / float(GameDB.talents.echo.samples_hz)
	for peer: int in scans.keys():
		if now >= scans[peer] or not _can_play(peer):
			scans.erase(peer)
			continue
		var origin: Vector3 = main._get_network_actor_position(peer)
		if not origin.is_finite():
			continue
		var contacts: Array = []
		for enemy in get_tree().get_nodes_in_group("enemies"):
			if enemy is EnemyBase and not enemy.is_dead() and enemy.velocity.length_squared() > 0.04:
				var offset: Vector3 = enemy.global_position - origin
				if offset.length() <= GameDB.talents.echo.range_m:
					contacts.append(offset)
		contacts.sort_custom(func(a: Vector3, b: Vector3) -> bool: return a.length_squared() < b.length_squared())
		var payload := []
		for offset: Vector3 in contacts.slice(0, int(GameDB.talents.echo.targets)):
			payload.append([roundi(atan2(offset.x, -offset.z) * 4 / PI), offset.length() <= GameDB.talents.echo.near_m])
		if peer == 1:
			_display_scan(payload)
		else:
			Net.send_talents(peer, {}, "scan", payload)


func _display_scan(payload: Array) -> void:
	var camera := get_viewport().get_camera_3d()
	var yaw := camera.global_rotation.y if camera else 0.0
	var arrows := ["↑", "↗", "→", "↘", "↓", "↙", "←", "↖"]
	var labels := PackedStringArray()
	for contact in payload:
		labels.append(arrows[posmod(int(contact[0]) + roundi(yaw * 4 / PI), 8)] + " " + GameDB.t("TAL_NEAR" if contact[1] else "TAL_FAR"))
	echo_label.text = "◉  " + ("     ".join(labels) if not labels.is_empty() else GameDB.t("TAL_QUIET"))
	echo_timeout = Time.get_ticks_msec() + 650
