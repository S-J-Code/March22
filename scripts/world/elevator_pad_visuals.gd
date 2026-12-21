
class_name ElevatorPadVisuals extends Node3D

const PAD_MODEL: PackedScene = preload("res://assets/models/structures/drill_elevator.glb")

var beacon_meshes: Array[MeshInstance3D] = []
var _beacons: Array[StandardMaterial3D] = []
var _visibility_gain: float = 1.0
var _visibility_target: float = 1.0
var _meshes: Array[MeshInstance3D] = []
var _t: float = 0.0
var _is_in_mine: bool = true


func setup(in_mine: bool = true) -> void:
	_is_in_mine = in_mine
	_visibility_gain = 0.0 if in_mine else 1.0
	_visibility_target = _visibility_gain
	_build_visuals()
	if _is_in_mine:
		_apply_mine_gain()


func _build_visuals() -> void:
	for ch in get_children():
		ch.queue_free()
	_beacons.clear()
	beacon_meshes.clear()
	_meshes.clear()

	var model := PAD_MODEL.instantiate() as Node3D
	model.name = "DrillElevatorModel"
	add_child(model)
	for child in model.get_children():
		if child is MeshInstance3D:
			_meshes.append(child as MeshInstance3D)

	var ring := model.get_node("DepthRing") as MeshInstance3D
	ring.material_override = _make_mat(Color(0.24, 0.28, 0.29), 0.65, 0.3)
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	# Отдельные линзы для пульсации и проверки видимости каждой лампы в шахте.
	for i in range(1, 5):
		var beacon := model.get_node("Beacon%d" % i) as MeshInstance3D
		var bmat := _make_mat(Color(0.44, 0.23, 0.07), 0.2, 0.0)
		bmat.emission_enabled = true
		bmat.emission = Color(1.0, 0.52, 0.10)
		bmat.emission_energy_multiplier = 2.0
		beacon.material_override = bmat
		beacon.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_beacons.append(bmat)
		beacon_meshes.append(beacon)


func set_mine_visibility(gain: float) -> void:
	if not _is_in_mine:
		return
	_visibility_target = clampf(gain, 0.0, 1.0)
	if _visibility_target == 0.0:
		_visibility_gain = 0.0
		_apply_mine_gain()


# Called by FogVisibility only while the pad has direct LOS.
func advance_mine_visibility(delta: float) -> void:
	if not _is_in_mine:
		return
	var next := move_toward(_visibility_gain, _visibility_target, delta * 5.0)
	if is_equal_approx(next, _visibility_gain):
		return
	_visibility_gain = next
	_apply_mine_gain()


func _apply_mine_gain() -> void:
	set_process(_visibility_gain > 0.0)
	for mesh in _meshes:
		mesh.transparency = 1.0 - _visibility_gain
	_process(0.0)


func _process(delta: float) -> void:
	_t += delta
	for i in range(_beacons.size()):
		var phase: float = 0.5 + 0.5 * sin(_t * 4.2 + float(i) * 1.57)
		_beacons[i].emission_energy_multiplier = lerpf(1.4, 2.6, phase) * _visibility_gain


func _make_mat(col: Color, rough: float, metal: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.roughness = rough
	m.metallic = metal
	return m
