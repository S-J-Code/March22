extends Node3D
## Визуальный сетевой персонаж без локального управления и игровой симуляции.

@onready var visuals: Node3D = $Visuals
@onready var flashlight: SpotLight3D = $Visuals/Flashlight
@onready var flashlight_spill: SpotLight3D = $Visuals/FlashlightSpill

var model_rig: PlayerModelRig
var peer_id: int = 0
var move_speed: float = 3.5
var velocity: Vector3 = Vector3.ZERO
var target_position: Vector3 = Vector3.ZERO
var target_yaw: float = 0.0
var target_flashlight_on: bool = true
var target_equipped_tool: int = PlayerModelRig.EquippedTool.NONE
var has_network_pose: bool = false
var is_network_dead: bool = false

func is_network_target_valid() -> bool:
	return has_network_pose and not is_network_dead


func get_stealth_aggro_mult() -> float:
	return 1.0


func get_stealth_close_sense_mult() -> float:
	return 1.0


func _ready() -> void:
	model_rig = PlayerModelRig.new()
	model_rig.name = "RemoteModelRig"
	# Match the local PlayerModelRig origin: CharacterBody3D is centered on its capsule.
	model_rig.position = Vector3(0.0, -0.8, 0.0)
	visuals.add_child(model_rig)
	model_rig.set_suit_powered(true)

func apply_network_pose(world_position: Vector3, yaw: float, flashlight_on: bool = true, moving: bool = false, equipped_tool: int = PlayerModelRig.EquippedTool.NONE) -> void:
	if is_network_dead:
		return
	target_position = world_position
	target_yaw = yaw
	target_flashlight_on = flashlight_on
	target_equipped_tool = equipped_tool
	flashlight.visible = flashlight_on
	flashlight_spill.visible = flashlight_on
	if model_rig != null:
		model_rig.set_equipped_tool(equipped_tool as PlayerModelRig.EquippedTool)
	if not has_network_pose:
		global_position = world_position
		visuals.rotation.y = yaw
		has_network_pose = true

func _process(delta: float) -> void:
	if not has_network_pose:
		return
	var old_position: Vector3 = global_position
	global_position = global_position.lerp(target_position, minf(delta * 12.0, 1.0))
	visuals.rotation.y = lerp_angle(visuals.rotation.y, target_yaw, minf(delta * 12.0, 1.0))
	if model_rig != null:
		var move_velocity: Vector3 = (global_position - old_position) / maxf(delta, 0.001)
		velocity = move_velocity
		model_rig.set_equipped_tool(target_equipped_tool as PlayerModelRig.EquippedTool)
		model_rig.update_animation_v2(delta, move_velocity, -visuals.global_transform.basis.z, false, true, 0.0)

func apply_network_death(death_position: Vector3) -> void:
	is_network_dead = true
	velocity = Vector3.ZERO
	target_position = death_position
	global_position = death_position
	if model_rig != null:
		model_rig.set_suit_powered(false)
		model_rig.update_animation_v2(0.1, Vector3.ZERO, Vector3.FORWARD, false, true, 0.0)
	visuals.rotation.x = deg_to_rad(82.0)
	flashlight.visible = false
	flashlight_spill.visible = false


func apply_network_revive(world_position: Vector3, yaw: float = 0.0) -> void:
	is_network_dead = false
	target_position = world_position
	target_yaw = yaw
	has_network_pose = true
	global_position = world_position
	visuals.rotation = Vector3(0.0, yaw, 0.0)
	if model_rig != null:
		model_rig.reset_death_pose()
		model_rig.set_suit_powered(true)
		model_rig.set_equipped_tool(target_equipped_tool as PlayerModelRig.EquippedTool)
	flashlight.visible = target_flashlight_on
	flashlight_spill.visible = target_flashlight_on
