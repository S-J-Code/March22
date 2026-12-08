extends Node3D
## Лёгкий сетевой аватар: только визуальное представление, без ввода,
## камеры, инвентаря, урона и локальной игровой симуляции.

@onready var visuals: Node3D = $Visuals
var model_rig: PlayerModelRig
var target_moving: bool = false
var target_equipped_tool: int = PlayerModelRig.EquippedTool.NONE
var previous_position: Vector3 = Vector3.ZERO

var target_position: Vector3 = Vector3.ZERO
var target_yaw: float = 0.0
var target_flashlight_on: bool = true
@onready var flashlight: SpotLight3D = $Visuals/Flashlight
@onready var flashlight_spill: SpotLight3D = $Visuals/FlashlightSpill
var has_network_pose: bool = false

func _ready() -> void:
	model_rig = PlayerModelRig.new()
	model_rig.name = "RemoteModelRig"
	visuals.add_child(model_rig)
	model_rig.set_suit_powered(true)

func apply_network_pose(world_position: Vector3, yaw: float, flashlight_on: bool = true, moving: bool = false, equipped_tool: int = PlayerModelRig.EquippedTool.NONE) -> void:
	target_position = world_position
	target_yaw = yaw
	target_flashlight_on = flashlight_on
	flashlight.visible = flashlight_on
	flashlight_spill.visible = flashlight_on
	if not has_network_pose:
		global_position = world_position
		visuals.rotation.y = yaw
		has_network_pose = true

func _process(delta: float) -> void:
	if not has_network_pose:
		return
	global_position = global_position.lerp(target_position, minf(delta * 12.0, 1.0))
	visuals.rotation.y = lerp_angle(visuals.rotation.y, target_yaw, minf(delta * 12.0, 1.0))
