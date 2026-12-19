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
	add_child(player)
	player.set_physics_process(false)
	await get_tree().process_frame
	await get_tree().process_frame
	check(player._model_rig is PlayerModelRigGLB and player._model_rig.is_glb, "player scene loads real GLB")
	check(player.collision_layer == 4, "player physics layer is unchanged")
	check(player._model_rig._backpack_node != null and player._model_rig._ore_canister_node != null and player._model_rig._slag_canister_node != null, "backpack and canisters are built")
	await _check_posture(player._model_rig as PlayerModelRigGLB)
	await _check_motion(player._model_rig as PlayerModelRigGLB)
	player.queue_free()
	await get_tree().process_frame
	print("FAILURES: ", failures)
	get_tree().quit(failures)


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
