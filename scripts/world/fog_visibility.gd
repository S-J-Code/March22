class_name FogVisibility extends Node

const LightBudget = preload("res://scripts/world/mine_light_budget.gd")
const RenderQuality = preload("res://scripts/world/mine_render_quality.gd")
# RG = видимость от игрока и свет ракет. BA = уровень воды и открытая
# линия видимости для каустики, без подсветки ракет и послесвечения.

const SIZE: int = 64
const HALF: int = 32
const UPDATE_INTERVAL: float = 0.05
const PLAYER_RADIUS: float = 28.0   # должен быть < HALF
const FLARE_RADIUS: float = 10.0    # = omni_range ракеты
const RAY_STEP: float = 0.5
const FADE_IN: float = 14.0
const FADE_OUT: float = 24.0
const NEAR_IGNORE: float = 0.9      # первые метры луча не упираются в «стену» (игрок у стены)
const ISO: int = ChunkData.ISO_LEVEL

# ─── Отсечение невидимых объектов (Occlusion + Fog culling) ───
const CULL_INTERVAL: float = 0.12      # раз в ~8 кадров, не каждый кадр
const CULL_RADIUS: float = 34.0        # дальше тумана войны — скрываем (PLAYER_RADIUS + запас)
const CULL_BURNING_EXTRA: float = 6.0  # горящие файеры гаснут только совсем далеко

var world_manager: WorldManager

var _poi_start: float
var _poi_end: float
var _steam_end: float
var _stationary_rays: Dictionary[Vector2, bool] = {}
var _ray_origin := Vector2(INF, INF)
var cull_cache_hits: int = 0
var cull_rays: int = 0
var cull_usec: int = 0
var update_usec: int = 0
var _scratch_los := PackedFloat32Array()
var _scratch_lit := PackedFloat32Array()
var _origin: Vector2i = Vector2i.ZERO
var _solid := PackedByteArray()
var _water := PackedByteArray()
var _cached_water: Dictionary = {}
var _solid_origin := Vector2i(2147483647, 2147483647)
var _cached_density: Dictionary = {}
var _ray_directions: Dictionary = {}
var _last_radius := PLAYER_RADIUS
var _last_player_los := Vector2(INF, INF)
var _tgt_los := PackedFloat32Array()
var _tgt_lit := PackedFloat32Array()
var _cur_los := PackedFloat32Array()
var _cur_lit := PackedFloat32Array()
var _bytes := PackedByteArray()
var _image: Image
var _tex: ImageTexture
var _last_fog_params: Vector4 = Vector4(NAN, NAN, NAN, NAN)
var _accum: float = 0.0
var _cull_accum: float = CULL_INTERVAL
var culled_hidden: int = 0     # сколько объектов скрыто последним проходом (для тестов)
# Временные вспышки в тумане войны (взрыв динамита): {pos: Vector3, radius: float, time_left: float}
var _temp_lights: Array[Dictionary] = []
var _light_cfg: Dictionary = {}
var _render_quality: Dictionary = {}
var _visible_pads: Array[ElevatorPadVisuals] = []
var _reveals: Dictionary = {}


func _ready() -> void:
	add_to_group("mine_visibility_controller")
	var n: int = SIZE * SIZE
	var cfg: Dictionary = world_manager._world_cfg().get("mine_visibility", {})
	_light_cfg = cfg
	_render_quality = world_manager._world_cfg().get("mine_render_quality", {})
	_poi_start = float(cfg.get("poi_fade_start", 13.0))
	_poi_end = maxf(_poi_start + 0.1, float(cfg.get("poi_range", 20.0)))
	_steam_end = maxf(1.0, float(cfg.get("steam_range", 26.0)))
	_scratch_los.resize(n)
	_scratch_lit.resize(n)
	_solid.resize(n)
	_water.resize(n)
	_tgt_los.resize(n)
	_tgt_lit.resize(n)
	_cur_los.resize(n)
	_cur_lit.resize(n)
	_bytes.resize(n * 4)
	_image = Image.create_from_data(SIZE, SIZE, false, Image.FORMAT_RGBA8, _bytes)
	_tex = ImageTexture.create_from_image(_image)
	RenderingServer.global_shader_parameter_set("fog_tex", _tex)
	RenderingServer.global_shader_parameter_set("fog_params", Vector4(0, 0, SIZE, 0))


func _process(delta: float) -> void:
	_advance_reveals(delta)
	for i in range(_visible_pads.size() - 1, -1, -1):
		var pad := _visible_pads[i]
		if not is_instance_valid(pad):
			_visible_pads.remove_at(i)
		else:
			pad.advance_mine_visibility(delta)
			var owner_pad := pad.get_parent() as MineReturnPad
			if owner_pad != null and owner_pad._label_3d != null:
				owner_pad._label_3d.modulate.a = pad._visibility_gain
	_cull_accum += delta
	_accum += delta
	if _accum < UPDATE_INTERVAL and _cull_accum < CULL_INTERVAL:
		return

	var player := Net.local_player as Node3D
	if player == null or world_manager == null:
		return
	var pp: Vector3 = player.global_position
	var update_start := Time.get_ticks_usec()

	_shift_window(Vector2i(roundi(pp.x) - HALF, roundi(pp.z) - HALF))
	if _fill_solid():
		_stationary_rays.clear()
		_last_player_los = Vector2(INF, INF)
	if _cull_accum >= CULL_INTERVAL:
		_cull_accum = 0.0
		_update_culling(pp)
	if _accum < UPDATE_INTERVAL:
		return
	var dt: float = _accum
	_accum = 0.0
	var player_los := Vector2(pp.x, pp.z)
	var radius := PLAYER_RADIUS
	if player is PlayerController:
		var lamp := (player as PlayerController).flashlight
		if lamp.lens_id == "lens_spot" and lamp.main and lamp.main.visible:
			radius = clampf(lamp.main.spot_range, PLAYER_RADIUS, HALF - 1.0)
	if player_los != _last_player_los or radius != _last_radius:
		_last_radius = radius
		_tgt_los.fill(0.0)
		_cast(player_los, radius, _tgt_los, 1.0, false)
		_last_player_los = player_los
	_tgt_lit.fill(0.0)

	for f in world_manager.active_flares:
		if not is_instance_valid(f):
			continue
		var fp: Vector3 = f.global_position
		if absf(fp.x - pp.x) > HALF + FLARE_RADIUS + 1.0 or absf(fp.z - pp.z) > HALF + FLARE_RADIUS + 1.0:
			continue
		var k: float = 1.0
		var light := f.get_node_or_null("FlareVisualRoot/FlareLight") as OmniLight3D
		if light:
			# The graphics preset limits rendered lights, not the flare's reveal radius.
			k = clampf(float(light.get_meta("mine_requested", light.light_energy)) / 3.5, 0.0, 1.0)
		if k < 0.05:
			continue
		_cast(Vector2(fp.x, fp.z), FLARE_RADIUS, _tgt_lit, k, true)

	# Вспышки взрывов используют ту же сетку видимости и затухают по радиусу.
	for i in range(_temp_lights.size() - 1, -1, -1):
		var tl: Dictionary = _temp_lights[i]
		tl["time_left"] = float(tl["time_left"]) - dt
		if float(tl["time_left"]) <= 0.0:
			_temp_lights.remove_at(i)
			continue
		var tp: Vector3 = tl["pos"]
		_cast(Vector2(tp.x, tp.z), float(tl["radius"]), _tgt_lit, 1.0, true)

	_blend_and_upload(dt)
	update_usec = Time.get_ticks_usec() - update_start


# Короткая подсветка тумана войны вокруг точки (взрыв динамита, вспышки).
func add_temp_light(world_pos: Vector3, radius: float, duration: float) -> void:
	if radius <= 0.0 or duration <= 0.0:
		return
	_temp_lights.append({"pos": world_pos, "radius": radius, "time_left": duration})
	# Страховка от накопления вспышек в одном тике.
	while _temp_lights.size() > 8:
		_temp_lights.pop_front()


# ─── Отсечение: прячем то, что за глухой стеной или дальше тумана ───
func force_cull_pass() -> void:
	_cull_accum = CULL_INTERVAL
	_process(0.0)


func hide_until_cull(visual: Node3D) -> void:
	_set_object_visibility(visual, false)


func _exit_tree() -> void:
	RenderingServer.global_shader_parameter_set("lens_fog_cone", Vector4.ZERO)
	for entry: Dictionary in _reveals.values():
		_restore_reveal(entry)
	_reveals.clear()
	LightBudget.release(get_tree())
	# The spawner may outlive a mine session.
	for visual: Node3D in get_tree().get_nodes_in_group("mine_remote_visuals"):
		visual.visible = true


func _clear_ray(pp: Vector3, op: Vector3) -> bool:
	# Never reuse rays crossing the boundary: external chunks are not tracked by _fill_solid.
	var cell := Vector2i(roundi(op.x), roundi(op.z)) - _origin
	var inside := cell.x >= 0 and cell.y >= 0 and cell.x < SIZE and cell.y < SIZE
	var endpoint := Vector2(op.x, op.z)
	if inside and _stationary_rays.has(endpoint):
		cull_cache_hits += 1
		return _stationary_rays[endpoint]
	cull_rays += 1
	var clear := world_manager.grid_los_in_window(pp, op, _solid, _origin, SIZE)
	if inside:
		_stationary_rays[endpoint] = clear
	return clear


func _in_sight(pp: Vector3, op: Vector3, radius: float) -> bool:
	return Vector2(op.x - pp.x, op.z - pp.z).length_squared() < radius * radius and _clear_ray(pp, op)


func _update_culling(pp: Vector3) -> void:
	var start := Time.get_ticks_usec()
	_visible_pads.clear()
	culled_hidden = 0
	cull_rays = 0
	cull_cache_hits = 0
	var origin := Vector2(pp.x, pp.z)
	if origin != _ray_origin or _stationary_rays.size() > SIZE * SIZE:
		_stationary_rays.clear()
		_ray_origin = origin
	var visited: Dictionary = {}
	for group: StringName in [&"enemies", &"lootable_corpses", &"world_pickups", &"mine_remote_visuals"]:
		for obj: Node3D in get_tree().get_nodes_in_group(group):
			if visited.has(obj.get_instance_id()):
				continue
			visited[obj.get_instance_id()] = true
			if group == &"mine_remote_visuals":
				var avatar := obj.get_parent()
				if avatar != null and avatar.has_method("is_network_target_valid") and not bool(avatar.get("has_network_pose")):
					obj.visible = false
					continue
			var shown := _in_sight(pp, obj.global_position, CULL_RADIUS)
			_set_object_visibility(obj, shown)
			culled_hidden += int(not shown)

	for poi: Node3D in get_tree().get_nodes_in_group("points_of_interest"):
		var pos := poi.global_position
		var shown := _in_sight(pp, pos, _poi_end)
		poi.visible = shown
		culled_hidden += int(not shown)
		if poi is MineReturnPad:
			var pad := poi.get_node("PadVisuals") as ElevatorPadVisuals
			var distance := Vector2(pos.x - pp.x, pos.z - pp.z).length()
			if shown:
				_visible_pads.append(pad)
				for beacon in pad.beacon_meshes:
					beacon.visible = _in_sight(pp, beacon.global_position, _poi_end)
			pad.set_mine_visibility(1.0 - smoothstep(_poi_start, _poi_end, distance) if shown else 0.0)
			if poi._label_3d != null:
				poi._label_3d.modulate.a = pad._visibility_gain

	for fx: GPUParticles3D in get_tree().get_nodes_in_group("mine_steam"):
		var shown := _in_sight(pp, fx.global_position, _steam_end)
		fx.visible = shown
		if not fx.one_shot:
			if shown:
				if fx.has_meta("mine_hidden_since"):
					fx.remove_meta("mine_hidden_since")
				fx.speed_scale = 1.0
				var distance := Vector2(fx.global_position.x - pp.x, fx.global_position.z - pp.z).length()
				fx.amount_ratio = RenderQuality.steam_ratio(_render_quality, distance,
					float(_light_cfg.get("steam_full_range", 12.0)), _steam_end,
					float(_light_cfg.get("steam_reduced_ratio", 0.55)))
				if not fx.emitting:
					fx.restart()
					fx.emitting = true
			else:
				if fx.emitting:
					fx.emitting = false
				if not fx.has_meta("mine_hidden_since"):
					fx.set_meta("mine_hidden_since", Time.get_ticks_msec())
				elif Time.get_ticks_msec() - int(fx.get_meta("mine_hidden_since")) > fx.lifetime * 1000.0:
					fx.speed_scale = 0.0
		culled_hidden += int(not shown)
	_cull_flares(pp)
	_update_ore_lod(origin)
	LightBudget.update(get_tree(), pp, _light_cfg, CULL_INTERVAL)
	cull_usec = Time.get_ticks_usec() - start


func _update_ore_lod(observer: Vector2) -> void:
	if DisplayServer.get_name() == "headless" or not is_instance_valid(world_manager):
		return
	for node in world_manager.active_chunks.values():
		var chunk := node as ChunkNode
		if not is_instance_valid(chunk):
			continue
		var corner := Vector2(chunk.global_position.x, chunk.global_position.z)
		var nearest := observer.clamp(corner, corner + Vector2.ONE * ChunkData.CHUNK_SIZE)
		var distance := nearest.distance_to(observer)
		chunk.set_ore_low_detail(RenderQuality.ore_uses_low_detail(_render_quality, distance, chunk._ore_low_detail))


func _set_object_visibility(obj: Node3D, shown: bool) -> void:
	var id := obj.get_instance_id()
	if not shown:
		obj.visible = false
		if _reveals.has(id):
			_restore_reveal(_reveals[id])
			_reveals.erase(id)
		return
	if obj.visible:
		return
	obj.visible = true
	var meshes: Array[Dictionary] = []
	if obj is MeshInstance3D:
		meshes.append({"mesh": obj, "base": (obj as MeshInstance3D).transparency})
	for child in obj.find_children("*", "MeshInstance3D", true, false):
		var mesh := child as MeshInstance3D
		meshes.append({"mesh": mesh, "base": mesh.transparency})
	if meshes.is_empty():
		return
	for item: Dictionary in meshes:
		(item.mesh as MeshInstance3D).transparency = 1.0
	_reveals[id] = {"owner": weakref(obj), "meshes": meshes, "elapsed": 0.0}


func _advance_reveals(delta: float) -> void:
	var duration := maxf(0.01, float(_light_cfg.get("reveal_seconds", 0.2)))
	for id in _reveals.keys():
		var entry: Dictionary = _reveals[id]
		var owner: Node3D = (entry.owner as WeakRef).get_ref() as Node3D
		if owner == null:
			_reveals.erase(id)
			continue
		entry.elapsed = float(entry.elapsed) + delta
		var gain := smoothstep(0.0, duration, float(entry.elapsed))
		if gain >= 1.0:
			_restore_reveal(entry)
			_reveals.erase(id)
			continue
		for item: Dictionary in entry.meshes:
			if is_instance_valid(item.mesh):
				var mesh: MeshInstance3D = item.mesh as MeshInstance3D
				mesh.transparency = 1.0 - (1.0 - float(item.base)) * gain


func _restore_reveal(entry: Dictionary) -> void:
	for item: Dictionary in entry.meshes:
		if is_instance_valid(item.mesh):
			var mesh: MeshInstance3D = item.mesh as MeshInstance3D
			mesh.transparency = float(item.base)


func _cull_flares(pp: Vector3) -> void:
	for f in world_manager._spent_flares:
		if not is_instance_valid(f):
			continue
		f.visible = _in_sight(pp, f.global_position, CULL_RADIUS)
		culled_hidden += int(not f.visible)
	# Горящий файер светит и сквозь поворот — прячем только далёкие
	var r_burn2: float = (CULL_RADIUS + CULL_BURNING_EXTRA) * (CULL_RADIUS + CULL_BURNING_EXTRA)
	for f in world_manager.get("active_flares"):
		var f3 := f as Node3D
		if f3 == null or not is_instance_valid(f3):
			continue
		var op: Vector3 = f3.global_position
		var hidden: bool = Vector2(op.x, op.z).distance_squared_to(Vector2(pp.x, pp.z)) > r_burn2
		f3.visible = not hidden
		if hidden:
			culled_hidden += 1


# Сдвигаем накопленные значения при смене начала окна, чтобы сглаживание не «ехало».
func _shift_window(new_origin: Vector2i) -> void:
	var d: Vector2i = new_origin - _origin
	if d == Vector2i.ZERO:
		return
	_scratch_los.fill(0.0)
	_scratch_lit.fill(0.0)
	for z in range(SIZE):
		var oz: int = z + d.y
		if oz < 0 or oz >= SIZE:
			continue
		for x in range(SIZE):
			var ox: int = x + d.x
			if ox < 0 or ox >= SIZE:
				continue
			_scratch_los[z * SIZE + x] = _cur_los[oz * SIZE + ox]
			_scratch_lit[z * SIZE + x] = _cur_lit[oz * SIZE + ox]
	var old_los := _cur_los
	var old_lit := _cur_lit
	_cur_los = _scratch_los
	_cur_lit = _scratch_lit
	_scratch_los = old_los
	_scratch_lit = old_lit
	_origin = new_origin


func _fill_solid() -> bool:
	var chunk_size: int = ChunkData.CHUNK_SIZE
	var first := Vector2i(floori(float(_origin.x) / chunk_size), floori(float(_origin.y) / chunk_size))
	var last := Vector2i(
		floori(float(_origin.x + SIZE - 1) / chunk_size),
		floori(float(_origin.y + SIZE - 1) / chunk_size))
	var moved: bool = _solid_origin != _origin
	if moved:
		for coord: Vector2i in _cached_density.keys():
			if coord.x < first.x or coord.x > last.x or coord.y < first.y or coord.y > last.y:
				_cached_density.erase(coord)
				_cached_water.erase(coord)
	var changed: bool = moved
	for cz in range(first.y, last.y + 1):
		for cx in range(first.x, last.x + 1):
			var coord := Vector2i(cx, cz)
			var data: ChunkData = world_manager.chunk_data_map.get(coord) as ChunkData
			var levels := data.liquid_level if data != null else PackedByteArray()
			var kinds := data.liquid_type if data != null else PackedByteArray()
			var cached: Array = _cached_water.get(coord, [])
			if moved or cached.is_empty() or cached[0] != levels or cached[1] != kinds:
				_write_water_chunk(coord * chunk_size - _origin, levels, kinds)
				_cached_water[coord] = [levels.duplicate(), kinds.duplicate()]
			var density: PackedByteArray = data.density if data != null else PackedByteArray()
			if moved or density != _cached_density.get(coord, PackedByteArray()):
				_write_solid_chunk(coord * chunk_size - _origin, density)
				_cached_density[coord] = density.duplicate()
				changed = true
	_solid_origin = _origin
	return changed


func _write_water_chunk(offset: Vector2i, levels: PackedByteArray, kinds: PackedByteArray) -> void:
	for z in range(maxi(0, offset.y), mini(SIZE, offset.y + ChunkData.CHUNK_SIZE)):
		var row := (z - offset.y) * ChunkData.GRID_SIZE - offset.x
		for x in range(maxi(0, offset.x), mini(SIZE, offset.x + ChunkData.CHUNK_SIZE)):
			var wet := not kinds.is_empty() and kinds[row + x] == ChunkData.LiquidType.WATER
			_water[z * SIZE + x] = levels[row + x] if wet else 0


func _write_solid_chunk(offset: Vector2i, density: PackedByteArray) -> void:
	var chunk_size: int = ChunkData.CHUNK_SIZE
	var x0: int = maxi(0, offset.x)
	var x1: int = mini(SIZE, offset.x + chunk_size)
	var z0: int = maxi(0, offset.y)
	var z1: int = mini(SIZE, offset.y + chunk_size)
	var missing: bool = density.is_empty()
	for z in range(z0, z1):
		var row: int = (z - offset.y) * ChunkData.GRID_SIZE - offset.x
		for x in range(x0, x1):
			_solid[z * SIZE + x] = 1 if missing or density[row + x] >= ISO else 0


func _cast(src: Vector2, radius: float, target: PackedFloat32Array, intensity: float, falloff: bool) -> void:
	var rays: int = int(ceil(TAU * radius * 1.4))
	var steps: int = int(ceil(radius / RAY_STEP))
	var directions: PackedVector2Array = _ray_directions.get(rays, PackedVector2Array())
	if directions.is_empty():
		directions.resize(rays)
		for r in range(rays):
			var angle: float = TAU * float(r) / float(rays)
			directions[r] = Vector2(cos(angle), sin(angle))
		if radius == PLAYER_RADIUS or radius == FLARE_RADIUS or radius == _last_radius:
			_ray_directions[rays] = directions
	for dir: Vector2 in directions:
		var dx: float = dir.x * RAY_STEP
		var dz: float = dir.y * RAY_STEP
		for s in range(steps + 1):
			var nx: int = roundi(src.x + dx * s) - _origin.x
			var nz: int = roundi(src.y + dz * s) - _origin.y
			if nx < 0 or nz < 0 or nx >= SIZE or nz >= SIZE:
				break
			var i: int = nz * SIZE + nx
			var v: float = intensity
			if falloff:
				v *= 1.0 - smoothstep(radius * 0.25, radius, float(s) * RAY_STEP)
			if v > target[i]:
				target[i] = v
			# Клетка стены, в которую упёрся луч, тоже видна, дальше — нет.
			if _solid[i] == 1 and float(s) * RAY_STEP > NEAR_IGNORE:
				break


func _blend_and_upload(dt: float) -> void:
	var n: int = SIZE * SIZE
	var changed: bool = false
	for i in range(n):
		var c: float = _cur_los[i]
		var t: float = _tgt_los[i]
		c = move_toward(c, t, (FADE_IN if t > c else FADE_OUT) * dt)
		_cur_los[i] = c

		var c2: float = _cur_lit[i]
		var t2: float = _tgt_lit[i]
		c2 = move_toward(c2, t2, (FADE_IN if t2 > c2 else FADE_OUT) * dt)
		_cur_lit[i] = c2

		var b0: int = int(c * 255.0)
		var b1: int = int(c2 * 255.0)
		var base := i * 4
		var open := 255 if t > 0.0 and _solid[i] == 0 else 0
		var water := _water[i] if open else 0
		if _bytes[base] != b0 or _bytes[base + 1] != b1 or _bytes[base + 2] != water or _bytes[base + 3] != open:
			_bytes[base] = b0
			_bytes[base + 1] = b1
			_bytes[base + 2] = water
			_bytes[base + 3] = open
			changed = true
	# Текстуру грузим в GPU только если хоть один байт реально поменялся.
	if changed:
		_image.set_data(SIZE, SIZE, false, Image.FORMAT_RGBA8, _bytes)
		_tex.update(_image)
	var params := Vector4(_origin.x, _origin.y, SIZE, _steam_end)
	if params != _last_fog_params:
		_last_fog_params = params
		RenderingServer.global_shader_parameter_set("fog_params", params)


# Пригодится позже для мобов: виден ли объект игроку.
func get_los_at(world_pos: Vector3) -> float:
	var x: int = roundi(world_pos.x) - _origin.x
	var z: int = roundi(world_pos.z) - _origin.y
	if x < 0 or z < 0 or x >= SIZE or z >= SIZE:
		return 0.0
	return _cur_los[z * SIZE + x]
