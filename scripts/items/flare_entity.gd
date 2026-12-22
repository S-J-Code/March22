class_name FlareEntity extends RigidBody3D

const LightBudget = preload("res://scripts/world/mine_light_budget.gd")
# Бросаемый файер: после затухания гасит OmniLight3D (бюджет источников света),
# замораживает физику и остаётся лежать на полу как маркер пройденного тоннеля.

@export var min_lifetime: float = 120.0
@export var max_lifetime: float = 180.0
@export var fade_duration: float = 10.0

var net_id: int = 0
var _network_sync_elapsed: float = 0.0
var is_burning: bool = true
var start_lit: bool = true
var _time_left: float = 45.0
var start_burn_left: float = -1.0
var _base_energy: float = 3.5
var start_extinguished: bool = false
var upgrade_tier: int = 0

var _light: OmniLight3D
var _body_mesh: MeshInstance3D
var _body_mat: StandardMaterial3D
var _marker_ring: MeshInstance3D
var _marker_mat: StandardMaterial3D

var _was_airborne: bool = false
var _landing_done: bool = false

signal flare_extinguished(flare)


func _on_body_entered(_body: Node) -> void:
	if not _was_airborne or _landing_done:
		return
	_landing_done = true
	_was_airborne = false
	GroundSurface.announce_landing(self, get_parent())


func _init() -> void:
	continuous_cd = true
	collision_layer = 8   # Pickups (бит 3)
	collision_mask = 3    # WorldWalls + Floor (биты 0, 1)
	linear_damp = 1.2
	angular_damp = 1.5
	mass = 0.5


var _flare_rig: Dictionary = {}
var _entity_warning_tween: Tween
var _entity_glow: float = 1.0


func set_entity_warning(seconds: float) -> void:
	if _entity_warning_tween != null:
		_entity_warning_tween.kill()
	_set_entity_glow(1.0)
	if seconds <= 0.0 or not is_burning or DisplayServer.get_name() == "headless":
		return
	_entity_warning_tween = create_tween().set_trans(Tween.TRANS_SINE)
	_entity_warning_tween.tween_method(_set_entity_glow, 1.0, 0.48, seconds * 0.25)
	_entity_warning_tween.tween_method(_set_entity_glow, 0.48, 0.72, seconds * 0.19)
	_entity_warning_tween.tween_method(_set_entity_glow, 0.72, 0.27, seconds * 0.24)
	_entity_warning_tween.tween_method(_set_entity_glow, 0.27, 0.52, seconds * 0.15)
	_entity_warning_tween.tween_method(_set_entity_glow, 0.52, 1.0, seconds * 0.17)


func _set_entity_glow(value: float) -> void:
	_entity_glow = value
	if is_burning:
		_update_flicker(true)


func _ready() -> void:
	_time_left = start_burn_left if start_burn_left > 0.0 else randf_range(min_lifetime, max_lifetime) * ProgressionManager.flare_multiplier("burn_time", upgrade_tier)
	_base_energy = 3.5 * ProgressionManager.flare_multiplier("light_energy", upgrade_tier)
	add_to_group("flares")

	contact_monitor = true
	max_contacts_reported = 2
	body_entered.connect(_on_body_entered)

	var shape := CylinderShape3D.new()
	shape.radius = 0.08
	shape.height = 0.3
	var col := CollisionShape3D.new()
	col.shape = shape
	col.name = "Collision"
	add_child(col)
	col.owner = self

	_flare_rig = FlareVisual.build_visual(self, 1.0, true, _base_energy, false)
	_body_mesh = _flare_rig.get("body_mesh")
	_body_mat = _flare_rig.get("body_mat")
	_marker_ring = _flare_rig.get("marker_ring")
	_marker_mat = _flare_rig.get("marker_mat")
	_light = _flare_rig.get("light")
	if _light != null:
		_light.omni_range = FlareVisual.LIGHT_RANGE * ProgressionManager.flare_multiplier("light_range", upgrade_tier)

	var initial_lit: bool = is_burning and start_lit and not start_extinguished
	FlareVisual.apply_state(_flare_rig, initial_lit, start_extinguished or not start_lit, _time_left, fade_duration)

	if not start_lit and not start_extinguished:
		_landing_done = true
		_become_spent_marker(false)
	if start_extinguished:
		_landing_done = true
		_become_spent_marker(false)
		freeze = true
		set_process(false)


func _process(delta: float) -> void:
	if Net.mode == Net.MODE_CLIENT:
		if not is_burning:
			return
		# Clients predict the countdown locally; host snapshots periodically correct drift.
		_time_left = maxf(0.0, _time_left - delta)
		if _time_left <= 0.0:
			# Predict local extinguishing; the host remains authoritative for gameplay and persistence.
			_become_spent_marker(false)
			return
		_update_flicker()
		return
	if Net.mode == Net.MODE_HOST and net_id > 0 and is_burning:
		_network_sync_elapsed += delta
		var sync_interval: float = 0.1 if linear_velocity.length_squared() > 0.01 else 0.5
		if _network_sync_elapsed >= sync_interval:
			_network_sync_elapsed = 0.0
			Net.broadcast_prop_state({"net_id": net_id, "position": global_position, "rotation": global_rotation, "velocity": linear_velocity, "burn_left": _time_left, "lit": true})
	if not is_burning:
		if not freeze and linear_velocity.length_squared() < 0.01:
			freeze = true
			set_process(false)
		return

	if not _landing_done and absf(linear_velocity.y) > 1.2:
		_was_airborne = true

	_time_left -= delta
	if _time_left <= 0.0:
		_become_spent_marker()
		return

	_update_flicker()


func _update_flicker(force: bool = false) -> void:
	if not force and _time_left >= fade_duration and is_equal_approx(_entity_glow, 1.0):
		return
	var energy := _entity_glow
	if _time_left < fade_duration:
		var t := clampf(_time_left / fade_duration, 0.0, 1.0)
		# Flicker phase is derived from the host-synchronized remaining burn time.
		energy *= t * (0.8 + 0.2 * sin(_time_left * 4.0))
	if _light:
		LightBudget.request_energy(_light, _base_energy * energy)
	if _body_mat:
		_body_mat.emission_energy_multiplier = 4.0 * energy


func _become_spent_marker(emit_sig: bool = true) -> void:
	is_burning = false
	if _entity_warning_tween != null:
		_entity_warning_tween.kill()
	if Net.mode == Net.MODE_HOST and net_id > 0:
		Net.broadcast_prop_state({"net_id": net_id, "position": global_position, "rotation": global_rotation, "velocity": Vector3.ZERO, "burn_left": 0.0, "lit": false})
	freeze = true
	FlareVisual.apply_state(_flare_rig, false, true)

	if _light:
		_light.light_energy = 0.0
		_light.shadow_enabled = false
		_light.light_volumetric_fog_energy = 0.0
		_light.visible = false
	if _body_mat:
		_body_mat.emission_enabled = false
		_body_mat.roughness = 0.9
	if _marker_mat:
		_marker_mat.emission_energy_multiplier = 0.35

	if emit_sig:
		flare_extinguished.emit(self)
	set_process(false)


func get_marker_save_data() -> Dictionary:
	return {
		"x": snappedf(global_position.x, 0.02),
		"y": snappedf(global_position.y, 0.02),
		"z": snappedf(global_position.z, 0.02),
		"rx": snappedf(global_rotation.x, 0.02),
		"ry": snappedf(global_rotation.y, 0.02),
		"rz": snappedf(global_rotation.z, 0.02),
	}


func extinguish_fast() -> void:
	if is_burning and _time_left > 1.5:
		_time_left = 1.5


func extinguish_by_entity() -> void:
	if is_burning and not Net.is_client():
		_become_spent_marker()
		fade_duration = 1.5
