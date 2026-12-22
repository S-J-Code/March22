extends Node3D
## Визуальный сетевой персонаж без локального управления и игровой симуляции.

@onready var visuals: Node3D = $Visuals
@onready var flashlight: SpotLight3D = $Visuals/Flashlight
@onready var flashlight_spill: SpotLight3D = $Visuals/FlashlightSpill
@onready var model_rig: PlayerModelRig = $Visuals/RemoteModelRig
# Сетевая позиция задаёт центр капсулы. Смещение к подошвам задано в сцене.
@onready var _rig_rest_position: Vector3 = model_rig.position

var _remote_patch_item: ItemData
var _leak_particles: GPUParticles3D
var peer_id: int = 0
var move_speed: float = 3.5
var velocity: Vector3 = Vector3.ZERO
var target_position: Vector3 = Vector3.ZERO
var target_yaw: float = 0.0
var target_suit_powered: bool = false
var target_flashlight_on: bool = true
var target_equipped_tool: int = PlayerModelRig.EquippedTool.NONE
var target_sneaking: bool = false
var target_pistol_battery_present: bool = false
var has_network_pose: bool = false
var is_network_dead: bool = false
var has_open_breach: bool = false
var _network_audio_loops: Dictionary = {}
var _flashlight_reference_energy: float = 1.0


func _hide_until_mine_cull() -> void:
	if not is_inside_tree():
		return
	var fog := get_tree().get_first_node_in_group("mine_visibility_controller")
	if fog != null:
		fog.call("hide_until_cull", visuals)


func set_network_audio_loop(loop_id: String, active: bool) -> void:
	if loop_id not in ["drill", "flamer"]:
		return
	if not active:
		var existing: AudioStreamPlayer3D = _network_audio_loops.get(loop_id) as AudioStreamPlayer3D
		if existing != null and is_instance_valid(existing):
			existing.stop()
			existing.queue_free()
		_network_audio_loops.erase(loop_id)
		return
	if is_network_dead or _network_audio_loops.has(loop_id):
		return
	if SoundManager.instance == null or not is_instance_valid(SoundManager.instance):
		return
	var sound_id: String = "drill_loop" if loop_id == "drill" else "flamer_loop"
	var stream: AudioStream = SoundManager.instance.get_stream(sound_id)
	if stream == null:
		return
	if stream is AudioStreamWAV:
		(stream as AudioStreamWAV).loop_mode = AudioStreamWAV.LOOP_FORWARD
	elif stream is AudioStreamOggVorbis:
		(stream as AudioStreamOggVorbis).loop = true
	var player := AudioStreamPlayer3D.new()
	player.name = "RemoteLoop_" + loop_id
	player.stream = stream
	player.bus = "CaveSFX"
	player.volume_db = -8.0 if loop_id == "drill" else -7.0
	player.max_distance = 24.0
	player.unit_size = 8.0
	player.position = Vector3(0.0, 0.45, -0.35)
	add_child(player)
	_network_audio_loops[loop_id] = player
	player.play()


func _stop_network_audio_loops() -> void:
	for raw_loop_id in _network_audio_loops.keys():
		var player: AudioStreamPlayer3D = _network_audio_loops[raw_loop_id] as AudioStreamPlayer3D
		if player != null and is_instance_valid(player):
			player.stop()
			player.queue_free()
	_network_audio_loops.clear()

func is_network_target_valid() -> bool:
	return has_network_pose and not is_network_dead


func get_stealth_aggro_mult() -> float:
	return 1.0


func get_stealth_close_sense_mult() -> float:
	return 1.0


func _ready() -> void:
	visuals.add_to_group("mine_remote_visuals")
	_hide_until_mine_cull()
	_leak_particles = preload("res://scripts/player/suit_leak_vfx.gd").create()
	visuals.add_child(_leak_particles)
	_flashlight_reference_energy = flashlight.light_energy
	model_rig.set_suit_powered(target_suit_powered)
	model_rig.sync_headlamp(flashlight, _flashlight_reference_energy)

var _motion := preload("res://scripts/networking/net_motion_buffer.gd").new()


func apply_network_pose(world_position: Vector3, yaw: float, flashlight_on: bool = true, moving: bool = false, equipped_tool: int = PlayerModelRig.EquippedTool.NONE, sneaking: bool = false, pistol_battery_present: bool = false, has_ore_canister: bool = false, ore_fill_ratio: float = 0.0, has_slag_canister: bool = false, slag_fill_ratio: float = 0.0, has_backpack: bool = false, stamp: int = -1, suit_powered: bool = false, patch_progress: float = -1.0, suit_leaking: bool = false, helping: bool = false) -> void:
	if is_network_dead:
		return
	if stamp < 0:
		_motion.clear()
	elif not _motion.push(stamp, Time.get_ticks_msec(), world_position, yaw, Vector3.ZERO):
		return
	if not has_network_pose or target_position.distance_squared_to(world_position) > 9.0:
		_hide_until_mine_cull()
	target_position = world_position
	target_yaw = yaw
	target_suit_powered = suit_powered
	target_flashlight_on = flashlight_on
	target_equipped_tool = equipped_tool
	target_sneaking = sneaking
	has_open_breach = suit_leaking
	target_pistol_battery_present = pistol_battery_present
	if _leak_particles != null and _leak_particles.emitting != suit_leaking:
		_leak_particles.emitting = suit_leaking
	flashlight.visible = flashlight_on
	flashlight_spill.visible = flashlight_on
	if model_rig != null:
		model_rig.sync_headlamp(flashlight, _flashlight_reference_energy)
		model_rig.set_suit_powered(suit_powered)
		model_rig.set_equipped_tool(equipped_tool as PlayerModelRig.EquippedTool)
		if is_finite(patch_progress) and patch_progress >= 0.0 and patch_progress <= 1.0:
			if _remote_patch_item == null:
				_remote_patch_item = GameDB.make_item_data("patch_kit")
			model_rig.set_action_anim(PlayerModelRig.ActionAnim.PATCH_TEAMMATE if helping else PlayerModelRig.ActionAnim.PATCH_SUIT, patch_progress)
			model_rig.set_held_item(_remote_patch_item)
		else:
			model_rig.set_held_item(null)
			model_rig.set_action_anim(PlayerModelRig.ActionAnim.NONE)
		model_rig.set_pistol_battery_visible(pistol_battery_present)
		model_rig.set_back_containers(has_ore_canister, ore_fill_ratio, has_slag_canister, slag_fill_ratio, has_backpack)
	if not has_network_pose:
		global_position = world_position
		visuals.rotation.y = yaw
		has_network_pose = true

var _optics: Node
var next_flash_msec: int
var _flashlight_progression: ProgressionManager


func apply_flashlight_optics(optics: Array, progression: ProgressionManager = null) -> void:
	_flashlight_progression = progression
	if not _optics:
		_optics = load("res://scripts/player/flashlight_component.gd").new()
		add_child(_optics)
		_optics.bind_lights(flashlight, flashlight_spill)
		_optics.configure(GameDB.get_weapon("flashlight"))
	_optics.select_lens(str(optics[0]) if optics.size() == 3 else "")
	_optics.select_emitter(str(optics[1]) if optics.size() == 3 else "")
	_optics.select_filter(str(optics[2]) if optics.size() == 3 else "")
	_optics.apply_remote_light(target_flashlight_on, 0.0, _flashlight_progression)


func play_flashlight_flash() -> void:
	if _optics:
		_optics.play_flash_visual()


func get_flashlight_fear_mult() -> float:
	return _optics.fear_mult if _optics else 1.0


func flashlight_filter_id() -> String:
	return _optics.filter_id if _optics else ""


func flashlight_exposure(point: Vector3, world: WorldManager) -> float:
	if not _optics:
		return 0.0
	var forward := -Vector3.BACK.rotated(Vector3.UP, target_yaw)
	var origin := target_position + (flashlight.global_position - global_position)
	return _optics.get_light_exposure(point, origin, forward, world)


func _process(delta: float) -> void:
	if _optics:
		_optics.apply_remote_light(target_flashlight_on and is_network_target_valid(), delta, _flashlight_progression)
	if not has_network_pose or is_network_dead:
		return
	var old_position: Vector3 = global_position
	var pose: Dictionary = _motion.sample(Time.get_ticks_msec())
	if not pose.is_empty():
		global_position = pose["position"]
		visuals.rotation.y = pose["yaw"]
	else:
		global_position = global_position.lerp(target_position, minf(delta * 12.0, 1.0))
		visuals.rotation.y = lerp_angle(visuals.rotation.y, target_yaw, minf(delta * 12.0, 1.0))
	if model_rig != null:
		var move_velocity: Vector3 = (global_position - old_position) / maxf(delta, 0.001)
		velocity = move_velocity
		model_rig.set_equipped_tool(target_equipped_tool as PlayerModelRig.EquippedTool)
		model_rig.update_animation_v2(delta, move_velocity, -visuals.global_transform.basis.z, false, true, 0.0, false, false, target_sneaking)
	_update_network_loop_occlusion()

func _update_network_loop_occlusion() -> void:
	if _network_audio_loops.is_empty() or SoundManager.instance == null:
		return
	var sm: SoundManager = SoundManager.instance
	var listener: Node3D = sm.listener_node
	var occluded: bool = false
	if sm.world_manager != null and is_instance_valid(sm.world_manager) \
			and listener != null and is_instance_valid(listener):
		occluded = not sm.world_manager.has_grid_los(listener.global_position, global_position)
	for loop_id in _network_audio_loops.keys():
		var audio: AudioStreamPlayer3D = _network_audio_loops[loop_id] as AudioStreamPlayer3D
		if audio == null or not is_instance_valid(audio):
			continue
		audio.bus = "OccludedSFX" if occluded else "CaveSFX"
		var base_db: float = -8.0 if loop_id == "drill" else -7.0
		audio.volume_db = base_db - (6.0 if occluded else 0.0)


func apply_network_death(death_position: Vector3) -> void:
	if global_position.distance_squared_to(death_position) > 9.0:
		_hide_until_mine_cull()
	_stop_network_audio_loops()
	if _leak_particles != null:
		_leak_particles.emitting = false
	_motion.clear()
	is_network_dead = true
	has_open_breach = false
	velocity = Vector3.ZERO
	target_position = death_position
	global_position = death_position
	if model_rig != null:
		model_rig.set_held_item(null)
		model_rig.set_action_anim(PlayerModelRig.ActionAnim.NONE)
		model_rig.set_suit_powered(false)
		# Падение происходит относительно ног, как у локального игрока.
		model_rig.play_death_fall()
	flashlight.visible = false
	flashlight_spill.visible = false
	if model_rig != null:
		model_rig.sync_headlamp(flashlight, _flashlight_reference_energy)


func apply_network_revive(world_position: Vector3, yaw: float = 0.0) -> void:
	_hide_until_mine_cull()
	if _leak_particles != null:
		_leak_particles.emitting = false
	_motion.clear()
	is_network_dead = false
	target_position = world_position
	target_yaw = yaw
	has_network_pose = true
	global_position = world_position
	visuals.rotation = Vector3(0.0, yaw, 0.0)
	if model_rig != null:
		model_rig.reset_death_pose()
		model_rig.position = _rig_rest_position
		model_rig.set_suit_powered(target_suit_powered)
		model_rig.set_equipped_tool(target_equipped_tool as PlayerModelRig.EquippedTool)
		model_rig.set_pistol_battery_visible(target_pistol_battery_present)
	flashlight.visible = target_flashlight_on
	flashlight_spill.visible = target_flashlight_on
	if model_rig != null:
		model_rig.sync_headlamp(flashlight, _flashlight_reference_energy)
