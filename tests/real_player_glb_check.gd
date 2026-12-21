extends Node

const STEP: float = 1.0 / 60.0
var failures := 0

func check(c: bool, label: String) -> void:
	print(("OK " if c else "FAIL ") + label)
	if not c:
		failures += 1

func _ready() -> void:
	var scene := load("res://scenes/player.tscn") as PackedScene
	var player := scene.instantiate() as PlayerController
	var scene_rig := player.get_node_or_null("Visuals/PlayerModelRig") as PlayerModelRigGLB
	check(scene_rig != null and scene_rig.scene_file_path == "res://scenes/player_model_rig.tscn",
		"local scene instances the shared rig before entering the tree")
	var inventory := InventoryComponent.new()
	add_child(inventory)
	add_child(player)
	player.inventory = inventory
	player.set_physics_process(false)
	await get_tree().process_frame
	await get_tree().process_frame
	check(player._model_rig is PlayerModelRigGLB and player._model_rig.is_glb, "player scene loads real GLB")
	check(player.collision_layer == 4, "player physics layer is unchanged")
	var capsule := (player.get_node("CollisionShape3D") as CollisionShape3D).shape as CapsuleShape3D
	check(capsule != null and is_equal_approx(capsule.radius, 0.4) and is_equal_approx(capsule.height, 1.6)
		and player._model_rig == scene_rig and is_equal_approx(scene_rig.position.y, -capsule.height * 0.5),
		"the scene rig starts at the foot of the physical capsule")
	check(player._model_rig._backpack_node != null and player._model_rig._ore_canister_node != null and player._model_rig._slag_canister_node != null, "backpack and canisters are built")
	await _check_posture(player._model_rig as PlayerModelRigGLB)
	await _check_motion(player._model_rig as PlayerModelRigGLB)
	_check_oxygen_service(player)
	await _check_suffocation_idle(player._model_rig as PlayerModelRigGLB)
	player.queue_free()
	await get_tree().process_frame
	print("FAILURES: ", failures)
	get_tree().quit(failures)


func _check_oxygen_service(player: PlayerController) -> void:
	var inventory: InventoryComponent = player.inventory
	var tank: ItemData = GameDB.make_item_data("o2_tank")
	var empty := {"item": null, "count": 0, "meta": {}}
	inventory.set_slot_direct("chest", 0, {"item": tank, "count": 1, "meta": {"charge": 78.0}})
	inventory.set_slot_direct("o2_tank", 0, {"item": tank, "count": 1, "meta": {"charge": 12.0}})

	var preview := CharacterWindowUI.new()
	add_child(preview)
	preview.oxygen_service_pose = player.get_oxygen_service_pose
	preview._preview_model = PlayerModelRigGLB.new()
	preview._preview_root.add_child(preview._preview_model)
	preview.show()
	var tank_slot := InventorySlotUI.new()
	tank_slot.setup("o2_tank", 0, inventory)
	add_child(tank_slot)
	tank_slot._drop_data(Vector2.ZERO, {"from_container": "chest", "from_index": 0, "item": tank})
	check(player._action_anim == PlayerModelRig.ActionAnim.O2_SWAP and inventory.get_o2_fill().x == 12.0,
		"drag replacement starts animation without swapping early")
	player._tick_timed_action(0.5)
	preview._process(STEP)
	check(preview._preview_model._action_anim == PlayerModelRig.ActionAnim.O2_SWAP
		and preview._preview_model._action_progress > 0.0, "inventory preview plays the same service animation")
	player._tick_timed_action(3.0)
	check(inventory.get_o2_fill().x == 78.0, "drag replacement commits the same tank after the timer")

	inventory.set_slot_direct("chest", 0, empty.duplicate(true))
	var chest_slot := InventorySlotUI.new()
	chest_slot.setup("chest", 0, inventory)
	add_child(chest_slot)
	chest_slot._drop_data(Vector2.ZERO, {"from_container": "o2_tank", "from_index": 0, "item": tank})
	check(player._action_anim == PlayerModelRig.ActionAnim.O2_REMOVE, "drag out starts removal")
	player._tick_timed_action(2.0)
	check(inventory.o2_tank_slot.get("item") == null, "tank removed after animation")
	inventory.set_hotbar_link_ref(0, "chest", 0)
	tank_slot._drop_data(Vector2.ZERO, {"from_container": "hotbar", "from_index": 0, "item": tank})
	check(player._action_anim == PlayerModelRig.ActionAnim.O2_INSTALL, "drag from hotbar resolves the actual tank")
	player._tick_timed_action(2.0)
	check(inventory.get_o2_fill().x == 78.0, "install from hotbar moves the cylinder after animation")

	inventory.set_slot_direct("chest", 0, {"item": tank, "count": 1, "meta": {"charge": 92.0}})
	inventory.set_hotbar_link_ref(0, "chest", 0)
	player.use_slot_item("hotbar", 0)
	check(player._action_anim == PlayerModelRig.ActionAnim.O2_SWAP, "using a hotbar tank still starts replacement")
	player._tick_timed_action(3.1)
	check(inventory.get_o2_fill().x == 92.0, "hotbar replacement commits after animation")

	var shift_click := InputEventMouseButton.new()
	shift_click.button_index = MOUSE_BUTTON_LEFT
	shift_click.pressed = true
	shift_click.shift_pressed = true
	tank_slot._gui_input(shift_click)
	player._tick_timed_action(1.0)
	check(player._action_anim == PlayerModelRig.ActionAnim.O2_REMOVE and inventory.get_o2_fill().x == 92.0,
		"shift-click keeps the equipped tank during removal")
	player._tick_timed_action(0.6)
	check(inventory.o2_tank_slot.get("item") == null, "shift-click removes the equipped tank after the timer")

	chest_slot._gui_input(shift_click)
	player._tick_timed_action(1.0)
	check(player._action_anim == PlayerModelRig.ActionAnim.O2_INSTALL and inventory.o2_tank_slot.get("item") == null,
		"shift-click keeps the equipment slot empty during installation")
	player._tick_timed_action(0.6)
	check(inventory.get_o2_fill().x == 78.0, "shift-click installs the selected tank after the timer")

	inventory.set_slot_direct("chest", 0, {"item": tank, "count": 1, "meta": {"charge": 45.0}})
	chest_slot._gui_input(shift_click)
	inventory.set_slot_direct("chest", 0, {"item": tank, "count": 1, "meta": {"charge": 61.0}})
	player._tick_timed_action(3.1)
	check(inventory.get_o2_fill().x == 78.0 and inventory.get_slot("chest", 0)["meta"]["charge"] == 61.0,
		"replacing the source with another tank of the same type cancels the pending swap")

	tank_slot.free()
	chest_slot.free()
	preview.queue_free()


func _check_suffocation_idle(rig: PlayerModelRigGLB) -> void:
	var anim := rig._anim
	var original_mode := anim.callback_mode_process
	anim.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	for i in 45:
		await _tick(rig, Vector3.ZERO)
	anim.advance(0.4)
	anim.seek(0.0, true)
	await get_tree().process_frame
	var head: int = rig._bones["head"]
	var foot: int = rig._legs[0].foot
	var idle_head: Transform3D = rig._posed[head]
	var idle_foot: Transform3D = rig._posed[foot]
	rig.oxygen_starved = true
	await _tick(rig, Vector3.ZERO)
	check(rig._suffocation_weight > 0.0 and rig._suffocation_weight < 1.0, "suffocation blends in")
	for i in 40:
		await _tick(rig, Vector3.ZERO)
	var lean: Transform3D = rig._posed[head]
	for i in 55:
		await _tick(rig, Vector3.ZERO)
	check(rig._clip == rig.clips.get("idle"), "suffocation keeps the authored idle underneath")
	check(not lean.is_equal_approx(idle_head) and not rig._posed[head].is_equal_approx(lean),
		"suffocation bends and sways even with the base idle held at one frame")
	check(rig._posed[foot].is_equal_approx(idle_foot), "suffocation overlay keeps the feet planted")

	rig.oxygen_starved = false
	await _tick(rig, Vector3.ZERO)
	check(rig._suffocation_weight < 1.0 and rig._suffocation_weight > 0.0, "oxygen recovery blends out")
	for i in 20:
		await _tick(rig, Vector3.ZERO)
	check(rig._suffocation_weight == 0.0 and rig._posed[head].is_equal_approx(idle_head),
		"oxygen recovery restores the original idle pose")
	rig.oxygen_starved = true
	rig.set_action_anim(PlayerModelRig.ActionAnim.O2_SWAP, 0.5)
	await _tick(rig, Vector3.ZERO)
	check(rig._suffocation_weight == 0.0, "tank replacement takes precedence over the suffocation overlay")
	rig.set_action_anim(PlayerModelRig.ActionAnim.NONE)
	await _tick(rig, Vector3.FORWARD)
	check(rig._clip == rig.clips.get("unsteady_walk"), "oxygen-starved movement uses the unsteady walk")
	anim.callback_mode_process = original_mode


func _tick(rig: PlayerModelRigGLB, velocity: Vector3, on_floor: bool = true,
		vel_y: float = 0.0, sneak: bool = false, sprint: bool = false) -> void:
	rig.update_animation_v2(STEP, velocity, -rig.global_transform.basis.z, sprint, on_floor,
		vel_y, false, false, sneak)
	await get_tree().process_frame


func _pelvis_height(rig: PlayerModelRigGLB) -> float:
	return (rig._skel_to_gait * rig._posed[rig._pelvis].origin).y


func _check_posture(rig: PlayerModelRigGLB) -> void:
	var anim := rig._anim
	var original_mode := anim.callback_mode_process
	anim.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	var forward := -rig.global_transform.basis.z
	var spine: int = rig._bones["spine"]
	var chest_rest := rig._skel.get_bone_global_rest(spine)
	const SAMPLES := 24
	for speed: float in [3.5, 5.4, 0.0]:
		var sprint := speed > 4.0
		for frame in 20:
			rig.update_animation_v2(STEP, forward * speed, forward, sprint, true, 0.0)
			anim.advance(STEP)
		var clearance: float = INF
		var lean: float = 0.0
		for frame in SAMPLES:
			anim.seek(anim.current_animation_length * frame / SAMPLES, true)
			await get_tree().process_frame
			var chest := rig._posed[spine]
			var to_chest := rig._skel_to_gait.basis * chest_rest.basis * chest.basis.inverse()
			var left := to_chest * (rig._posed[rig._bones["forearm_l"]].origin - chest.origin)
			var right := to_chest * (rig._posed[rig._bones["forearm_r"]].origin - chest.origin)
			clearance = minf(clearance, minf(-left.x, right.x))
			var shoulders := rig._posed[rig._bones["arm_l"]].origin.lerp(rig._posed[rig._bones["arm_r"]].origin, 0.5)
			var torso := rig._skel_to_gait.basis * (shoulders - rig._posed[rig._pelvis].origin)
			lean += rad_to_deg(atan2(-torso.z, torso.y)) / SAMPLES
		check(clearance > 0.30, "%s elbow distance from chest axis %.3f m" % [anim.current_animation, clearance])
		if sprint:
			check(lean > 15.0 and lean < 25.0, "sprint leans forward %.1f degrees" % lean)
		else:
			check(absf(lean) < 6.0, "%s stays upright" % anim.current_animation)
	anim.callback_mode_process = original_mode


func _toe(rig: PlayerModelRigGLB, side: int) -> Vector3:
	var name_: String = "Left" if side == 0 else "Right"
	var index: int = rig._skel.find_bone("mixamorig_" + name_ + "ToeBase")
	return rig._skel_to_gait * rig._posed[index].origin


func _check_motion(rig: PlayerModelRigGLB) -> void:
	check(rig._motion != null and rig._legs.size() == 2, "all nine motion bones resolved on player.glb")
	if rig._motion == null:
		return
	var motion := rig._motion
	var stand_height: float = _pelvis_height(rig)
	var contact_count: Array[int] = [0]
	motion.foot_planted.connect(func(_side: int) -> void: contact_count[0] += 1)
	for direction in [Vector3.FORWARD, Vector3.BACK, Vector3.LEFT, Vector3.RIGHT]:
		var velocity: Vector3 = rig.global_transform.basis * direction * 1.82
		for i in 30:
			await _tick(rig, velocity, true, 0.0, true)
		var contact_error: float = 0.0
		var length_error: float = 0.0
		var planted_speed_error: float = 0.0
		var planted_samples: int = 0
		var previous: Vector3 = _toe(rig, 0)
		for i in 60:
			var last_roll: float = motion.roll[0]
			await _tick(rig, velocity, true, 0.0, true)
			var toe: Vector3 = _toe(rig, 0)
			if motion.roll[0] < 0.001 and last_roll < 0.001:
				var phase: float = motion._phase
				if phase > 0.22 and phase < 0.43:
					contact_error = maxf(contact_error, absf(toe.y - motion.rest_toe[0].y))
					var local_velocity: Vector3 = Basis(Vector3.UP, -rig._hips.rotation.y) * direction * 1.82
					planted_speed_error = maxf(planted_speed_error, ((toe - previous) / STEP + local_velocity).length())
					planted_samples += 1
			previous = toe
			var leg := rig._legs[0]
			var length: float = rig._posed[leg.thigh].origin.distance_to(rig._posed[leg.shin].origin)
			length_error = maxf(length_error, absf(length - leg.upper_length))
		check(planted_samples > 0 and contact_error < 0.015 and planted_speed_error < 0.15,
			"planted foot %s: height error %.4f m, slip %.4f m/s" % [direction, contact_error, planted_speed_error])
		check(length_error < 0.001, "thigh length preserved during sneak %s" % direction)
	check(contact_count[0] > 0 and _pelvis_height(rig) < stand_height - 0.04 and not rig._anim.is_playing(),
		"sneak lowers hips and produces contacts without a clip")
	for i in 30:
		await _tick(rig, Vector3.ZERO)
	var before_jump: float = _pelvis_height(rig)
	var contacts_before_jump: int = contact_count[0]
	var apex: float = 0.0
	var peak_arm_lift: float = 0.0
	for i in 42:
		var vy: float = 5.6 - 16.0 * STEP * i
		await _tick(rig, Vector3.ZERO, false, vy)
		if absf(vy) < 0.3:
			apex = maxf(apex, _toe(rig, 0).y - motion.rest_toe[0].y)
		peak_arm_lift = maxf(peak_arm_lift, motion.arm_lift)
	check(apex > 0.24 and motion.in_air and peak_arm_lift > 0.8, "apex tucks feet %.3f m and raises free arms" % apex)
	var landing: float = before_jump
	for i in 25:
		await _tick(rig, Vector3.ZERO)
		landing = minf(landing, _pelvis_height(rig))
	check(before_jump - landing > 0.09 and before_jump - landing < 0.26,
		"landing lowers hips %.3f m" % (before_jump - landing))
	check(contact_count[0] == contacts_before_jump and absf(_toe(rig, 0).y - motion.rest_toe[0].y) < 0.005,
		"landing keeps feet on the floor without emitting gait contacts")
	for i in 45:
		await _tick(rig, Vector3.ZERO)
	check(rig._anim.current_animation == "Idle_Relaxed" and motion.weight == 0.0, "settles back to authored idle")
	await _tick(rig, Vector3.ZERO, false, -0.4)
	await _tick(rig, Vector3.ZERO, true)
	check(not motion.in_air and motion.dip == 0.0, "short floor gap is ignored")
	for i in 16:
		await _tick(rig, Vector3.ZERO, false, -0.3 - i * 0.24)
	check(motion.in_air and _toe(rig, 0).y > motion.rest_toe[0].y + 0.02, "fall without a jump tucks feet")
	await _check_running_jump(rig)


func _check_running_jump(rig: PlayerModelRigGLB) -> void:
	var velocity: Vector3 = -rig.global_transform.basis.z * 5.0
	rig.set_equipped_tool(PlayerModelRig.EquippedTool.DRILL)
	for i in 60:
		await _tick(rig, velocity, true, 0.0, false, true)
	check(rig._anim.current_animation == "Running" and rig._motion.weight == 0.0, "running clip takes over after landing")
	var hand_socket: Node3D = rig._hand_sockets[int(rig._left_hand)]
	var muzzle_local: Vector3 = hand_socket.to_local(rig.get_drill_nozzle_world_pos())
	for i in 21:
		await _tick(rig, velocity, false, 5.6 - 16.0 * STEP * i, false, true)
	var muzzle: Vector3 = rig.to_local(rig.get_drill_nozzle_world_pos())
	check(rig._motion.in_air and rig._hands_busy and rig._drill_node.visible and muzzle.z < -0.25
		and hand_socket.to_local(rig.get_drill_nozzle_world_pos()).is_equal_approx(muzzle_local),
		"running jump holds drill: air=%s, busy=%s, visible=%s, muzzle=%s, socket difference=%.5f m"
		% [rig._motion.in_air, rig._hands_busy, rig._drill_node.visible, muzzle,
			hand_socket.to_local(rig.get_drill_nozzle_world_pos()).distance_to(muzzle_local)])
