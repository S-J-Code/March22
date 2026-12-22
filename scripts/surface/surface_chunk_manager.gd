class_name SurfaceChunkManager extends Node3D
# Чанковый рендерер и физика «Покрова»: 64×64 м, общий ArrayMesh сетки,
# текстура высот FORMAT_RF (grid_res + 2)², генерация в WorkerThreadPool,
# коллайдеры HeightMapShape3D в радиусе collision_radius вокруг игрока.

const GROUND_LAYER: int = 2 # слой "Floor" из project.godot

var world_seed: int = 220322
var resonance_level: int = 0
var params: SurfaceTerrain.SurfaceParams = null
var terrain_material: ShaderMaterial = null

var _shared_grid_mesh: ArrayMesh = null
var _cloud_tex: ImageTexture = null
var _chunks: Dictionary = {} # Vector2i -> ChunkEntry
# «Дыхание» Сущности (Фаза 5): одинаково для всех чанков, включая новые.
var _breath_origin: Vector3 = Vector3.ZERO
var _breath_progress: float = 0.0
var _breath_strength: float = 0.0
var _breath_radius: float = 420.0
var _inflight: Dictionary = {} # Vector2i -> int (task id)
var _ready_queue: Array[Dictionary] = []
var _queue_mutex := Mutex.new()
var _last_center_coord := Vector2i(2147483, 2147483)


class ChunkEntry extends RefCounted:
	var coord: Vector2i
	var root: Node3D
	var mesh_inst: MeshInstance3D
	var mat: ShaderMaterial
	var col_body: StaticBody3D
	var col_shape: CollisionShape3D
	var height_map: PackedFloat32Array
	var has_collider: bool = false


func configure(p_seed: int, p_resonance: int) -> void:
	world_seed = p_seed
	resonance_level = clampi(p_resonance, 0, 5)
	var cfg: Dictionary = SurfaceTerrain.load_cfg()
	params = SurfaceTerrain.SurfaceParams.create(world_seed, cfg, resonance_level)
	_build_shared_assets(cfg)


func _ready() -> void:
	if params == null:
		configure(world_seed, resonance_level)
	update_around(Vector3.ZERO, true)


func _exit_tree() -> void:
	# Дожидаемся активных воркеров: иначе лямбда дописала бы в мёртвую очередь.
	for id in _inflight.values():
		WorkerThreadPool.wait_for_task_completion(int(id))
	_inflight.clear()


func _process(_delta: float) -> void:
	_drain_ready_queue()


func update_around(world_pos: Vector3, force: bool = false) -> void:
	if params == null:
		return
	var cs: float = params.chunk_size
	var center := Vector2i(floori(world_pos.x / cs), floori(world_pos.z / cs))
	if not force and center == _last_center_coord:
		return
	_last_center_coord = center

	var ar: int = params.active_radius
	var cr: int = params.collision_radius
	var needed: Dictionary = {}

	for dz in range(-ar, ar + 1):
		for dx in range(-ar, ar + 1):
			var c := Vector2i(center.x + dx, center.y + dz)
			var want_col: bool = (absi(dx) <= cr and absi(dz) <= cr)
			needed[c] = want_col
			if _chunks.has(c):
				_sync_collider_state(_chunks[c], want_col)
			elif not _inflight.has(c):
				_schedule_chunk_job(c)

	var to_remove: Array[Vector2i] = []
	for k in _chunks.keys():
		if not needed.has(k):
			to_remove.append(k as Vector2i)
	for coord in to_remove:
		var entry: ChunkEntry = _chunks[coord]
		if entry.root != null and is_instance_valid(entry.root):
			entry.root.queue_free()
		_chunks.erase(coord)


# Блокирующая подготовка стартовой площадки (во время экрана загрузки):
# без неё игрок успел бы провалиться сквозь ещё не готовый коллайдер.
func prewarm_around(world_pos: Vector3) -> void:
	update_around(world_pos, true)
	var guard: int = 0
	while not _inflight.is_empty() and guard < 512:
		for id in _inflight.values():
			WorkerThreadPool.wait_for_task_completion(int(id))
		_drain_ready_queue(true)
		guard += 1


func _schedule_chunk_job(coord: Vector2i) -> void:
	var cfg: Dictionary = SurfaceTerrain.load_cfg()
	var job_seed: int = world_seed
	var job_resonance: int = resonance_level
	var mutex: Mutex = _queue_mutex
	var queue: Array[Dictionary] = _ready_queue

	var job: Callable = func() -> void:
		# Свой SurfaceParams (и свои FastNoiseLite) на каждый чанк — потокобезопасно.
		var local_params := SurfaceTerrain.SurfaceParams.create(job_seed, cfg, job_resonance)
		var g_res: int = local_params.grid_res
		var c_size: float = local_params.chunk_size
		var step: float = c_size / float(maxi(g_res - 1, 1))
		var ox: float = float(coord.x) * c_size
		var oz: float = float(coord.y) * c_size

		# (g_res + 2)² значений: рамка в 1 узел с каждой стороны для нормалей на стыках
		var tex_w: int = g_res + 2
		var tex_heights := PackedFloat32Array()
		tex_heights.resize(tex_w * tex_w)

		for tz in range(tex_w):
			var wz: float = oz + float(tz - 1) * step
			var row: int = tz * tex_w
			for tx in range(tex_w):
				var wx: float = ox + float(tx - 1) * step
				tex_heights[row + tx] = SurfaceTerrain.height_at(wx, wz, local_params)

		# Внутренняя сетка — срез рамки; нужна для HeightMapShape3D.
		var col_heights := PackedFloat32Array()
		col_heights.resize(g_res * g_res)
		for gz in range(g_res):
			var src: int = (gz + 1) * tex_w + 1
			var dst: int = gz * g_res
			for gx in range(g_res):
				col_heights[dst + gx] = tex_heights[src + gx]

		var payload := {
			"coord": coord,
			"tex_w": tex_w,
			"tex_heights": tex_heights,
			"col_heights": col_heights,
		}
		mutex.lock()
		queue.append(payload)
		mutex.unlock()

	# high priority: чанки нужны раньше остальных задач пула
	_inflight[coord] = WorkerThreadPool.add_task(job, true)


func _drain_ready_queue(take_all: bool = false) -> void:
	var batch: Array[Dictionary] = []
	_queue_mutex.lock()
	var take_n: int = _ready_queue.size() if take_all else mini(_ready_queue.size(), 2)
	for i in range(take_n):
		batch.append(_ready_queue.pop_front())
	_queue_mutex.unlock()

	for payload in batch:
		var coord: Vector2i = payload["coord"]
		_inflight.erase(coord)
		if _chunks.has(coord):
			continue
		var ar: int = params.active_radius
		if absi(coord.x - _last_center_coord.x) > ar or absi(coord.y - _last_center_coord.y) > ar:
			continue
		_instantiate_chunk_node(payload)


func _instantiate_chunk_node(payload: Dictionary) -> void:
	var coord: Vector2i = payload["coord"]
	var tex_w: int = int(payload["tex_w"])
	var tex_heights: PackedFloat32Array = payload["tex_heights"]
	var col_heights: PackedFloat32Array = payload["col_heights"]

	var c_size: float = params.chunk_size
	var origin_xz := Vector2(float(coord.x) * c_size, float(coord.y) * c_size)

	var entry := ChunkEntry.new()
	entry.coord = coord
	entry.height_map = col_heights

	var root := Node3D.new()
	root.name = "SurfaceChunk_%d_%d" % [coord.x, coord.y]
	root.position = Vector3(origin_xz.x, 0.0, origin_xz.y)
	add_child(root)
	entry.root = root

	var img := Image.create_from_data(tex_w, tex_w, false, Image.FORMAT_RF, tex_heights.to_byte_array())
	var h_tex := ImageTexture.create_from_image(img)

	var mat := terrain_material.duplicate() as ShaderMaterial
	mat.set_shader_parameter("height_tex", h_tex)
	mat.set_shader_parameter("chunk_origin", origin_xz)
	mat.set_shader_parameter("chunk_size", c_size)
	mat.set_shader_parameter("grid_res", params.grid_res)
	mat.set_shader_parameter("scar_amount", float(resonance_level) / 5.0)
	entry.mat = mat
	_apply_breath(entry)

	var mi := MeshInstance3D.new()
	mi.name = "Mesh"
	mi.mesh = _shared_grid_mesh
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# Сетка плоская (y = 0), а высоты задаёт шейдер: без запаса AABB
	# куллинг выкидывал бы видимые гряды и обрывы.
	mi.extra_cull_margin = 64.0
	root.add_child(mi)
	entry.mesh_inst = mi

	var body := StaticBody3D.new()
	body.name = "Body"
	body.collision_layer = GROUND_LAYER
	body.collision_mask = 0
	root.add_child(body)
	entry.col_body = body

	var col_shape := CollisionShape3D.new()
	col_shape.name = "Shape"
	col_shape.position = Vector3(c_size * 0.5, 0.0, c_size * 0.5)
	body.add_child(col_shape)
	entry.col_shape = col_shape

	_chunks[coord] = entry
	_sync_collider_state(entry, _is_collision_coord(coord))


func _is_collision_coord(coord: Vector2i) -> bool:
	var cr: int = params.collision_radius
	return absi(coord.x - _last_center_coord.x) <= cr and absi(coord.y - _last_center_coord.y) <= cr


func _sync_collider_state(entry: ChunkEntry, want_col: bool) -> void:
	if entry == null or entry.col_shape == null:
		return
	if want_col and not entry.has_collider and entry.height_map.size() == params.grid_res * params.grid_res:
		var hshape := HeightMapShape3D.new()
		hshape.map_width = params.grid_res
		hshape.map_depth = params.grid_res
		hshape.map_data = entry.height_map
		var step: float = params.chunk_size / float(maxi(params.grid_res - 1, 1))
		# HeightMapShape3D жёстко шагает по 1 юниту между узлами: при штатном
		# конфиге (64 м / 65 узлов) шаг ровно 1.0 и масштаб не нужен.
		entry.col_shape.scale = Vector3.ONE if is_equal_approx(step, 1.0) else Vector3(step, 1.0, step)
		entry.col_shape.shape = hshape
		entry.has_collider = true
	elif not want_col and entry.has_collider:
		entry.col_shape.shape = null
		entry.has_collider = false


func _build_shared_assets(cfg: Dictionary) -> void:
	var g_res: int = params.grid_res
	var c_size: float = params.chunk_size
	var step: float = c_size / float(maxi(g_res - 1, 1))

	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()
	verts.resize(g_res * g_res)
	normals.resize(g_res * g_res)
	normals.fill(Vector3.UP)
	uvs.resize(g_res * g_res)

	for z in range(g_res):
		for x in range(g_res):
			var idx: int = z * g_res + x
			verts[idx] = Vector3(float(x) * step, 0.0, float(z) * step)
			uvs[idx] = Vector2(float(x) / float(g_res - 1), float(z) / float(g_res - 1))

	for z in range(g_res - 1):
		for x in range(g_res - 1):
			var i00: int = z * g_res + x
			var i10: int = i00 + 1
			var i01: int = (z + 1) * g_res + x
			var i11: int = i01 + 1
			# Godot: лицевая грань CW. Диагональ i10–i01 совпадает с HeightMapShape3D.
			indices.append(i00)
			indices.append(i10)
			indices.append(i01)
			indices.append(i10)
			indices.append(i11)
			indices.append(i01)

	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices

	_shared_grid_mesh = ArrayMesh.new()
	_shared_grid_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)

	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.seed = world_seed ^ 0x9E37
	noise.frequency = 0.025
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise.fractal_octaves = 3
	var c_img: Image = noise.get_seamless_image(128, 128)
	c_img.generate_mipmaps()
	_cloud_tex = ImageTexture.create_from_image(c_img)

	var sh_cfg: Dictionary = {}
	if cfg is Dictionary:
		var raw: Variant = cfg.get("surface_shader", {})
		if raw is Dictionary:
			sh_cfg = raw
	terrain_material = ShaderMaterial.new()
	terrain_material.shader = preload("res://shaders/surface_terrain.gdshader")
	terrain_material.set_shader_parameter("cloud_tex", _cloud_tex)
	terrain_material.set_shader_parameter("wind_speed", float(sh_cfg.get("cloud_scroll_speed", 2.0)))
	terrain_material.set_shader_parameter("cloud_uv_scale", float(sh_cfg.get("cloud_uv_scale", 0.004)))
	terrain_material.set_shader_parameter("pool_depth_start", float(sh_cfg.get("pool_depth_start", -2.0)))
	terrain_material.set_shader_parameter("pool_depth_end", float(sh_cfg.get("pool_depth_end", -14.0)))
	terrain_material.set_shader_parameter("dust_col", _arr_to_color(sh_cfg.get("dust_col", [0.45, 0.33, 0.24, 1.0]), Color(0.45, 0.33, 0.24)))
	terrain_material.set_shader_parameter("rock_col", _arr_to_color(sh_cfg.get("rock_col", [0.22, 0.20, 0.22, 1.0]), Color(0.22, 0.20, 0.22)))
	terrain_material.set_shader_parameter("scar_col", _arr_to_color(sh_cfg.get("scar_col", [0.90, 0.20, 0.35, 1.0]), Color(0.90, 0.20, 0.35)))


# Погода: волна «Дыхания» Сущности бежит по рельефу во всех активных чанках.
func set_breath_state(origin: Vector3, progress: float, strength: float, radius: float) -> void:
	_breath_origin = origin
	_breath_progress = progress
	_breath_strength = strength
	_breath_radius = radius
	for coord in _chunks.keys():
		_apply_breath(_chunks[coord])


func _apply_breath(entry: ChunkEntry) -> void:
	if entry == null or entry.mat == null:
		return
	entry.mat.set_shader_parameter("breath_origin", _breath_origin)
	entry.mat.set_shader_parameter("breath_progress", _breath_progress)
	entry.mat.set_shader_parameter("breath_strength", _breath_strength)
	entry.mat.set_shader_parameter("breath_radius", _breath_radius)


func height_at(x: float, z: float) -> float:
	if params == null:
		return 0.0
	return SurfaceTerrain.height_at(x, z, params)


static func _arr_to_color(v: Variant, fallback: Color) -> Color:
	if v is Array and (v as Array).size() >= 3:
		var a: Array = v
		return Color(float(a[0]), float(a[1]), float(a[2]), float(a[3]) if a.size() >= 4 else 1.0)
	return fallback
