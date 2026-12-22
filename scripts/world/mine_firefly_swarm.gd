extends MultiMeshInstance3D

const SAMPLE_INTERVAL := 0.2
const SEARCH_INTERVAL := 0.6
const OFFSETS: Array[Vector2i] = [
	Vector2i.ZERO, Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN,
]

var _world: WorldManager
var _density: float
var _seed: int
var _spacing: int
var _clearance: float
var _range: float
var _startle_range: float
var _return_range: float
var _material: ShaderMaterial
var _anchor := Vector3.INF
var _observer_sees_anchor := false
var _startled := false
var _spread := 0.0
var _opacity := 0.0
var _sample_left := 0.0
var _search_left := 0.0
var _light: OmniLight3D


func _init(world: WorldManager, density: float) -> void:
	_world = world
	_density = density
	_seed = int(hash(world.world_seed)) & 0xffff
	var config: Dictionary = GameDB.get_world_global().get("firefly_swarm", {})
	_spacing = clampi(int(config.get("site_spacing", 7)), 4, 24)
	_clearance = maxf(0.0, float(config.get("lift_clearance", 12.0)))
	_range = clampf(float(config.get("view_range", 14.0)), 6.0, 18.0)
	_startle_range = clampf(float(config.get("startle_range", 2.8)), 0.5, _range - 1.0)
	_return_range = clampf(float(config.get("return_range", 3.8)), _startle_range, _range)
	name = "MineFireflySwarm"
	_light = OmniLight3D.new()
	_light.light_color = Color("d0e99a")
	_light.omni_range = 2.8
	_light.omni_attenuation = 1.5
	_light.shadow_enabled = true
	_light.light_volumetric_fog_energy = 0.0
	_light.light_energy = 0.0
	add_child(_light)
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	hide()

	_material = ShaderMaterial.new()
	_material.shader = preload("res://shaders/mine_fireflies.gdshader")
	_material.set_shader_parameter("view_range", _range)
	material_override = _material
	var quad := QuadMesh.new()
	quad.size = Vector2(0.18, 0.18)
	multimesh = MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_custom_data = true
	multimesh.mesh = quad
	multimesh.custom_aabb = AABB(Vector3(-4.0, -2.0, -4.0), Vector3(8.0, 4.0, 8.0))
	multimesh.instance_count = clampi(int(config.get("count", 9)), 3, 16)
	for i in multimesh.instance_count:
		var phase := float(i) / multimesh.instance_count
		multimesh.set_instance_transform(i, Transform3D.IDENTITY)
		multimesh.set_instance_custom_data(i, Color(phase, ChunkMesher._decor_hash(i, 0, 7409), 0.0, 1.0))


func _process(delta: float) -> void:
	_sample_left -= delta
	_search_left -= delta
	if _sample_left <= 0.0:
		_sample_left = SAMPLE_INTERVAL
		_sample_observer(Net.local_player as PlayerController)
	if _opacity <= 0.0 and not _observer_sees_anchor:
		_light.light_energy = 0.0
		hide()
		return
	_opacity = move_toward(_opacity, float(_observer_sees_anchor), delta * 3.5)
	_spread = move_toward(_spread, float(_startled), delta * (2.1 if _startled else 0.42))
	_light.global_position = _anchor if _anchor.is_finite() else Vector3.ZERO
	var light_spread := smoothstep(0.0, 1.0, _spread)
	_light.omni_range = lerpf(2.8, 6.0, light_spread)
	_light.light_energy = lerpf(1.6, 0.65, light_spread) * _opacity
	_material.set_shader_parameter("opacity", _opacity)
	_material.set_shader_parameter("spread", smoothstep(0.0, 1.0, _spread))
	visible = _opacity > 0.0


func _sample_observer(observer: PlayerController) -> void:
	_observer_sees_anchor = false
	if not is_instance_valid(observer) or observer.is_dead:
		return
	var pos := observer.global_position
	if _anchor.is_finite():
		var cell := Vector2i(roundi(_anchor.x), roundi(_anchor.z))
		if _site_open(cell) and pos.distance_squared_to(_anchor) < _range * _range:
			_observer_sees_anchor = _world.has_grid_los(pos, _anchor)
			if _observer_sees_anchor:
				_update_startle(pos)
				return
	if _opacity > 0.0 or _search_left > 0.0:
		return
	_search_left = SEARCH_INTERVAL
	_anchor = _find_anchor(pos)
	if not _anchor.is_finite():
		return
	global_position = _anchor
	_observer_sees_anchor = true
	_startled = false
	_update_startle(pos)
	_spread = float(_startled)


func _find_anchor(observer: Vector3) -> Vector3:
	var focus := Vector2i(floori(observer.x / _spacing), floori(observer.z / _spacing))
	var steps := ceili(_range / _spacing)
	var best := Vector3.INF
	var best_distance := _range * _range
	for z in range(focus.y - steps, focus.y + steps + 1):
		for x in range(focus.x - steps, focus.x + steps + 1):
			if ChunkMesher._decor_hash(x, z, _seed + 7411) >= _density:
				continue
			var cell := Vector2i(x, z) * _spacing + Vector2i(
				int(ChunkMesher._decor_hash(x, z, _seed + 7417) * _spacing),
				int(ChunkMesher._decor_hash(x, z, _seed + 7433) * _spacing))
			var candidate := Vector3(cell.x, observer.y, cell.y)
			var distance := observer.distance_squared_to(candidate)
			if distance >= best_distance or cell.length_squared() < _clearance * _clearance or not _site_open(cell):
				continue
			candidate.y = _world.get_floor_height_at(candidate) + 0.85
			if _world.has_grid_los(observer, candidate):
				best = candidate
				best_distance = distance
	return best


func _site_open(cell: Vector2i) -> bool:
	for offset: Vector2i in OFFSETS:
		var tile := cell + offset
		if not _world.has_active_floor_at(Vector3(tile.x, 0.0, tile.y)) \
				or not _world.is_cell_walkable_cached(tile.x, tile.y, true) \
				or _world._get_cached_liquid(tile.x, tile.y).y >= ChunkData.DECOR_LIQUID_THRESHOLD:
			return false
	return true


func _update_startle(observer: Vector3) -> void:
	var radius := _return_range if _startled else _startle_range
	var r2 := radius * radius
	_startled = observer.distance_squared_to(_anchor) < r2
	if _startled:
		return
	for teammate: Node3D in get_tree().get_nodes_in_group("network_teammates"):
		if teammate.global_position.distance_squared_to(_anchor) < r2 and bool(teammate.call("is_network_target_valid")) \
				and _world.has_grid_los(teammate.global_position, _anchor):
			_startled = true
			return
