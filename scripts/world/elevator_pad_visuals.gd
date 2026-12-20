
class_name ElevatorPadVisuals extends Node3D

const LightBudget = preload("res://scripts/world/mine_light_budget.gd")
# Процедурная индустриальная модель площадки бур-лифта + стартовое освещение и маячки.

var beacon_meshes: Array[MeshInstance3D] = []
var _beacons: Array[StandardMaterial3D] = []
var _ring_mat: StandardMaterial3D
var _main_light: OmniLight3D
var _rim_light: OmniLight3D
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

	var mat_steel := _make_mat(Color(0.24, 0.27, 0.31), 0.45, 0.65)
	var mat_dark := _make_mat(Color(0.11, 0.12, 0.14), 0.78, 0.35)
	var mat_yellow := _make_mat(Color(0.90, 0.66, 0.12), 0.55, 0.15)

	_ring_mat = _make_mat(
		Color(0.25, 0.85, 1.0) if _is_in_mine else Color(1.0, 0.72, 0.18),
		0.25, 0.1
	)
	_ring_mat.emission_enabled = true
	_ring_mat.emission = _ring_mat.albedo_color
	_ring_mat.emission_energy_multiplier = 2.2

	# 1. Основание платформы (тяжёлая стальная плита 3.2 x 3.2)
	_add_box(Vector3(3.2, 0.12, 3.2), Vector3(0.0, 0.06, 0.0), mat_dark)
	_add_box(Vector3(2.9, 0.14, 2.9), Vector3(0.0, 0.07, 0.0), mat_steel)

	# 2. Жёлто-чёрные полосы безопасности по краям
	for side in [-1.0, 1.0]:
		for i in range(-2, 3):
			var col_mat: StandardMaterial3D = mat_yellow if (absi(i) % 2 == 0) else mat_dark
			_add_box(Vector3(0.48, 0.03, 0.14), Vector3(float(i) * 0.54, 0.145, side * 1.48), col_mat)
			_add_box(Vector3(0.14, 0.03, 0.48), Vector3(side * 1.48, 0.145, float(i) * 0.54), col_mat)

	# 3. Центральный буровой люк + светящееся кольцо
	_add_cyl(1.08, 1.14, 0.06, Vector3(0.0, 0.15, 0.0), mat_dark)
	_add_cyl(0.96, 0.96, 0.07, Vector3(0.0, 0.155, 0.0), _ring_mat)
	_add_cyl(0.86, 0.86, 0.08, Vector3(0.0, 0.16, 0.0), mat_steel)
	# Крестовина решётки в центре люка
	_add_box(Vector3(1.55, 0.025, 0.10), Vector3(0.0, 0.205, 0.0), mat_dark)
	_add_box(Vector3(0.10, 0.025, 1.55), Vector3(0.0, 0.205, 0.0), mat_dark)

	# 4. Четыре угловых столбика-отбойника с мигающими маячками
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			var px: float = sx * 1.38
			var pz: float = sz * 1.38
			_add_cyl(0.10, 0.13, 0.65, Vector3(px, 0.42, pz), mat_dark)
			_add_cyl(0.105, 0.105, 0.14, Vector3(px, 0.56, pz), mat_yellow)

			var bmat := _make_mat(Color(1.0, 0.58, 0.12), 0.2, 0.0)
			bmat.emission_enabled = true
			bmat.emission = Color(1.0, 0.52, 0.10)
			bmat.emission_energy_multiplier = 2.6
			_beacons.append(bmat)
			beacon_meshes.append(_add_cyl(0.075, 0.075, 0.10, Vector3(px, 0.78, pz), bmat))

	# 5. Стартовое освещение площадки
	_main_light = OmniLight3D.new()
	_main_light.name = "ElevatorLight"
	_main_light.position = Vector3(0.0, 2.6, 0.0)
	_main_light.light_color = Color(1.0, 0.84, 0.58) if _is_in_mine else Color(0.95, 0.92, 0.85)
	_main_light.light_energy = 3.2 if _is_in_mine else 1.8
	_main_light.omni_range = 12.0
	_main_light.omni_attenuation = 1.35
	if _is_in_mine:
		var cfg: Dictionary = GameDB.get_world_global().get("mine_visibility", {})
		_main_light.shadow_enabled = bool(cfg.get("lift_shadows", true))
	add_child(_main_light)
	if _is_in_mine:
		LightBudget.register_light(_main_light, 5.0, _main_light.shadow_enabled)

	# Мягкий акцентный свет снизу от центрального кольца
	var rim := OmniLight3D.new()
	_rim_light = rim
	rim.name = "ElevatorRimLight"
	rim.position = Vector3(0.0, 0.45, 0.0)
	rim.light_color = _ring_mat.albedo_color
	rim.light_energy = 1.1
	rim.omni_range = 4.5
	rim.omni_attenuation = 1.8
	rim.shadow_enabled = false
	add_child(rim)
	if _is_in_mine:
		LightBudget.register_light(rim, 2.0, false)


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
	LightBudget.request_energy(_main_light, 3.2 * _visibility_gain)
	LightBudget.request_energy(_rim_light, 1.1 * _visibility_gain)
	for mesh in _meshes:
		mesh.transparency = 1.0 - _visibility_gain
	_process(0.0)


func _process(delta: float) -> void:
	_t += delta
	var pulse: float = 0.5 + 0.5 * sin(_t * 3.4)
	for i in range(_beacons.size()):
		var phase: float = 0.5 + 0.5 * sin(_t * 4.2 + float(i) * 1.57)
		_beacons[i].emission_energy_multiplier = lerpf(0.6, 3.6, phase) * _visibility_gain
	if _ring_mat:
		_ring_mat.emission_energy_multiplier = lerpf(1.6, 2.6, pulse) * _visibility_gain


func _make_mat(col: Color, rough: float, metal: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.roughness = rough
	m.metallic = metal
	return m


func _add_box(sz: Vector3, pos: Vector3, mat: Material) -> void:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = sz
	mi.mesh = bm
	mi.material_override = mat
	mi.position = pos
	add_child(mi)
	_meshes.append(mi)


func _add_cyl(rt: float, rb: float, h: float, pos: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = rt
	cm.bottom_radius = rb
	cm.height = h
	cm.radial_segments = 16
	mi.mesh = cm
	mi.material_override = mat
	mi.position = pos
	add_child(mi)
	_meshes.append(mi)
	return mi
