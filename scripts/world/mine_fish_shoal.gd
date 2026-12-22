extends MultiMeshInstance3D

const NEIGHBORS: Array[Vector2i] = [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]
const SAMPLE_INTERVAL := 0.2
const SEARCH_INTERVAL := 0.9
const MAX_POND_CELLS := 256
const FISH_COUNT := 3
const NO_SITE := Vector2i(2147483647, 2147483647)

var _world: WorldManager
var _chance: float
var _seed: int
var _min_depth: float
var _full_depth: float
var _range: float
var _bank_range: float
var _water_range: float
var _recovery: float
var _material: ShaderMaterial
var _site := NO_SITE
var _sample_left := 0.0
var _search_left := 0.0
var _recovery_left := 0.0
var _swim_time := 0.0
var _scatter := 0.0
var _opacity := 0.0
var _site_visible := false


func _init(world: WorldManager, profile: Dictionary) -> void:
	_world = world
	_chance = clampf(float(profile.get("chance", 0.0)), 0.0, 1.0)
	_seed = int(hash(world.world_seed)) & 0xffff
	var global_config := GameDB.get_world_global()
	var config: Dictionary = global_config.get("fish_shoal", {})
	_full_depth = float(global_config.get("water_full_depth", 1.25))
	_min_depth = maxf(0.35, float(config.get("min_depth", 0.65)))
	_range = clampf(float(config.get("view_range", 13.0)), 4.0, 18.0)
	_bank_range = maxf(0.0, float(config.get("bank_startle_range", 1.5)))
	_water_range = maxf(_bank_range, float(config.get("water_startle_range", 3.0)))
	_recovery = maxf(0.0, float(config.get("recovery_seconds", 4.0)))
	name = "MineFishShoal"
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	hide()

	_material = ShaderMaterial.new()
	_material.shader = preload("res://shaders/mine_fish.gdshader")
	_material.set_shader_parameter("fish_color", Color.from_string(str(profile.get("color", "")), Color.WHITE))
	material_override = _material
	var quad := QuadMesh.new()
	quad.size = Vector2(0.46, 0.24)
	multimesh = MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.mesh = quad
	multimesh.custom_aabb = AABB(Vector3(-1.6, -1.3, -1.6), Vector3(3.2, 2.6, 3.2))
	multimesh.instance_count = FISH_COUNT


func _process(delta: float) -> void:
	_sample_left -= delta
	_search_left -= delta
	_recovery_left = maxf(0.0, _recovery_left - delta)
	if _sample_left <= 0.0:
		_sample_left = SAMPLE_INTERVAL
		_sample_observer(NetUtil.local_player() as PlayerController)
	_opacity = move_toward(_opacity, float(_site_visible), delta * 3.6)
	visible = _opacity > 0.0
	if not visible:
		return
	var startled := _recovery_left > 0.0
	_scatter = move_toward(_scatter, float(startled), delta * (2.8 if startled else 0.75))
	_swim_time += delta * (0.8 + 2.1 * _scatter)
	_material.set_shader_parameter("visibility_gain", _opacity * (1.0 - _scatter * 0.52))
	var target := Vector3(_site.x, global_position.y, _site.y)
	var center := global_position.move_toward(target, delta * 2.0)
	center.y = _world.get_floor_height_at(center)
	global_position = center
	_swim()


func _sample_observer(observer: PlayerController) -> void:
	_site_visible = false
	if not is_instance_valid(observer) or observer.is_dead:
		return
	var pos := observer.global_position
	if _site != NO_SITE and pos.distance_squared_to(global_position) < _range * _range and _keep_swim_site():
		_site_visible = _world.has_grid_los(pos, global_position)
		if _site_visible:
			_check_startle(pos)
			return
	if _opacity > 0.0 or _search_left > 0.0:
		return
	_search_left = SEARCH_INTERVAL
	_site = _find_site(pos)
	if _site == NO_SITE:
		return
	var center := _water_point(_site)
	center.y = _world.get_floor_height_at(center)
	global_position = center
	_site_visible = true
	_scatter = 0.0
	_recovery_left = 0.0
	_check_startle(pos)


func _find_site(observer: Vector3) -> Vector2i:
	var focus := Vector2i(roundi(observer.x), roundi(observer.z))
	var radius := ceili(_range)
	var visited: Dictionary[Vector2i, Vector2i] = {}
	var best := NO_SITE
	var best_distance := _range * _range
	for z in range(focus.y - radius, focus.y + radius + 1):
		for x in range(focus.x - radius, focus.x + radius + 1):
			var cell := Vector2i(x, z)
			if visited.has(cell) or (cell - focus).length_squared() >= best_distance or _water_depth(cell) < _min_depth:
				continue
			var pond := _collect_pond(cell, visited)
			if pond.is_empty():
				continue
			var key := pond[0]
			for tile: Vector2i in pond:
				if tile.x < key.x or (tile.x == key.x and tile.y < key.y):
					key = tile
			if ChunkMesher._decor_hash(key.x, key.y, _seed + 8251) >= _chance:
				continue
			for tile: Vector2i in pond:
				var point := Vector3(tile.x, observer.y, tile.y)
				var distance := observer.distance_squared_to(point)
				if distance >= best_distance or not _can_swim_at(tile) or not _world.has_grid_los(observer, point):
					continue
				best = tile
				best_distance = distance
	return best


# Only a closed component of loaded water provides a stable hash key.
func _collect_pond(start: Vector2i, visited: Dictionary[Vector2i, Vector2i]) -> Array[Vector2i]:
	var pond: Array[Vector2i] = [start]
	var cursor := 0
	var complete := true
	visited[start] = start
	while cursor < pond.size():
		var tile := pond[cursor]
		cursor += 1
		for step: Vector2i in NEIGHBORS:
			var next := tile + step
			if visited.has(next):
				# A component cut off by the cell budget must not qualify in pieces.
				if visited[next] != start:
					complete = false
				continue
			var depth := _water_depth(next)
			if depth < 0.0:
				complete = false
			elif depth > 0.0:
				if pond.size() >= MAX_POND_CELLS:
					return []
				visited[next] = start
				pond.append(next)
	return pond if complete else []


func _can_swim_at(site: Vector2i) -> bool:
	# The entire orbit, including its startled expansion, stays inside these cells.
	for z in range(-1, 2):
		for x in range(-1, 2):
			if _water_depth(site + Vector2i(x, z)) < _min_depth:
				return false
	return true


func _keep_swim_site() -> bool:
	if _can_swim_at(_site):
		return true
	if _water_depth(_site) < _min_depth:
		return false
	for step: Vector2i in NEIGHBORS:
		var adjacent := _site + step
		if _can_swim_at(adjacent):
			_site = adjacent
			return true
	return false


func _water_depth(cell: Vector2i) -> float:
	if not _world.has_active_floor_at(_water_point(cell)):
		return -1.0
	if not _world.is_cell_walkable_cached(cell.x, cell.y, true):
		return 0.0
	var liquid := _world._get_cached_liquid(cell.x, cell.y)
	if liquid.x != ChunkData.LiquidType.WATER or liquid.y < ChunkData.DECOR_LIQUID_THRESHOLD:
		return 0.0
	return ChunkMesher.liquid_surface_offset(liquid.y, _full_depth)


func _check_startle(observer: Vector3) -> void:
	if _actor_startles(observer):
		_recovery_left = _recovery
		return
	for teammate: Node3D in get_tree().get_nodes_in_group("network_teammates"):
		if bool(teammate.call("is_network_target_valid")) and _actor_startles(teammate.global_position):
			_recovery_left = _recovery
			return


func _actor_startles(actor: Vector3) -> bool:
	var center := Vector2(_site)
	var position := Vector2(actor.x, actor.z)
	var distance := position.distance_to(center)
	if absf(actor.y - global_position.y) > _full_depth + 1.1 or distance > _water_range + 0.55:
		return false
	if not _world.has_grid_los(actor, global_position):
		return false
	if distance <= _bank_range + 0.55:
		return true
	var steps := maxi(1, ceili(distance * 2.0))
	for i in range(steps):
		var cell := Vector2i(position.lerp(center, float(i) / steps).round())
		if _water_depth(cell) <= 0.0:
			return false
	return true


func _swim() -> void:
	for i in FISH_COUNT:
		var angle := _swim_time * (0.91 + 0.09 * i) + TAU * i / FISH_COUNT
		var radius := 0.34 + 0.13 * i + _scatter * 0.45
		var offset := Vector2.from_angle(angle) * radius
		var point := global_position + Vector3(offset.x, 0.0, offset.y)
		var cell := Vector2i(roundi(point.x), roundi(point.z))
		var depth := _water_depth(cell)
		if depth < _min_depth:
			multimesh.set_instance_transform(i, Transform3D(Basis.from_scale(Vector3.ZERO), Vector3.ZERO))
			continue
		var height := _world.get_floor_height_at(point) - global_position.y
		height += depth * (0.57 - _scatter * 0.24 + sin(angle * 1.7 + i) * 0.07)
		var forward := Vector3(-sin(angle), 0.0, cos(angle))
		var basis := Basis(forward, Vector3.UP.cross(forward), Vector3.UP)
		multimesh.set_instance_transform(i, Transform3D(basis, Vector3(offset.x, height, offset.y)))


static func _water_point(cell: Vector2i) -> Vector3:
	return Vector3(cell.x, 0.0, cell.y)
