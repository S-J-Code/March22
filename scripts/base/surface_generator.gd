class_name SurfaceGenerator extends Node3D
# Поверхность March22: 16 плиток грунта (под лимит OmniLight3D на Mobile),
# процедурные скалы (MultiMesh), вал кратера с 28 сегментами коллизии на слое 1
# и пол на слое 2. Заменяет старые _build_ground / _build_crater_rim в BaseWorld.

const CENTER: Vector3 = Vector3(0.0, 0.0, 4.0)
const CRATER_R: float = 30.0
const GROUND_Y: float = -0.02
const TILE: float = 25.0
const TILES_PER_SIDE: int = 4
const ROCK_COUNT: int = 340
const RIM_ROCKS: int = 46
const RIM_COLLIDER_SEGMENTS: int = 28
const MAX_COLLIDER_ROCKS: int = 14
const ROCK_VARIANTS: int = 3

var ground_mat: ShaderMaterial

var _rng := RandomNumberGenerator.new()
var _exclusions: Array[Dictionary] = []
var _rock_mat: StandardMaterial3D
var _collider_rocks: int = 0


func build(p_seed: int, exclusions: Array[Dictionary], scar_amount: float, scar_center: Vector3) -> void:
	_rng.seed = p_seed
	_exclusions = exclusions
	_collider_rocks = 0
	_rock_mat = StandardMaterial3D.new()
	_rock_mat.albedo_color = Color.WHITE
	_rock_mat.vertex_color_use_as_albedo = true
	_rock_mat.roughness = 0.95
	_build_ground(p_seed, scar_amount, scar_center)
	# Пол на слое 2 (единый коллайдер под всей площадкой, без «бесконечного» плоского пола).
	var half: float = TILE * float(TILES_PER_SIDE) * 0.5
	BaseGfx.add_body_box(self, Vector3(half * 2.0, 1.0, half * 2.0), Vector3(CENTER.x, GROUND_Y - 0.5, CENTER.z), 2)
	_build_rim_collider()
	_scatter_rocks(p_seed)


func set_scar_amount(amount: float) -> void:
	if ground_mat:
		ground_mat.set_shader_parameter("scar_amount", clampf(amount, 0.0, 1.0))


func _build_ground(p_seed: int, scar_amount: float, scar_center: Vector3) -> void:
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.seed = p_seed
	noise.frequency = 0.035
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise.fractal_octaves = 4
	var img: Image = noise.get_seamless_image(256, 256)
	img.generate_mipmaps()

	ground_mat = ShaderMaterial.new()
	ground_mat.shader = preload("res://shaders/base_ground.gdshader")
	ground_mat.set_shader_parameter("noise_tex", ImageTexture.create_from_image(img))
	ground_mat.set_shader_parameter("crater_center", CENTER)
	ground_mat.set_shader_parameter("crater_radius", CRATER_R)
	ground_mat.set_shader_parameter("seed_offset", float(posmod(p_seed, 97)) * 0.173)
	ground_mat.set_shader_parameter("scar_center", scar_center)
	ground_mat.set_shader_parameter("scar_amount", clampf(scar_amount, 0.0, 1.0))

	var half: float = TILE * float(TILES_PER_SIDE) * 0.5
	for ix in range(TILES_PER_SIDE):
		for iz in range(TILES_PER_SIDE):
			var plane := PlaneMesh.new()
			plane.size = Vector2(TILE, TILE)
			var mi := MeshInstance3D.new()
			mi.name = "GroundTile_%d_%d" % [ix, iz]
			mi.mesh = plane
			mi.material_override = ground_mat
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			mi.position = Vector3(
				CENTER.x - half + TILE * (float(ix) + 0.5),
				GROUND_Y,
				CENTER.z - half + TILE * (float(iz) + 0.5))
			add_child(mi)


func _build_rim_collider() -> void:
	var r: float = CRATER_R + 1.0
	var seg_len: float = TAU * r / float(RIM_COLLIDER_SEGMENTS) + 0.6
	var rim_body := StaticBody3D.new()
	rim_body.name = "CraterRimCollision"
	rim_body.collision_layer = 1
	rim_body.collision_mask = 0
	add_child(rim_body)
	for i in range(RIM_COLLIDER_SEGMENTS):
		var a: float = TAU * float(i) / float(RIM_COLLIDER_SEGMENTS)
		var col := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(seg_len, 6.0, 2.0)
		col.shape = box
		col.transform = Transform3D(
			Basis(Vector3.UP, -a - PI * 0.5),
			Vector3(CENTER.x + cos(a) * r, 3.0, CENTER.z + sin(a) * r))
		rim_body.add_child(col)


func _scatter_rocks(p_seed: int) -> void:
	var buckets: Array = []
	for v in range(ROCK_VARIANTS):
		buckets.append({"xf": [], "col": []})

	for i in range(RIM_ROCKS):
		var a: float = TAU * (float(i) + _rng.randf() * 0.8) / float(RIM_ROCKS)
		var rr: float = CRATER_R + _rng.randf_range(-1.5, 4.0)
		_add_rock(buckets, Vector3(CENTER.x + cos(a) * rr, 0.0, CENTER.z + sin(a) * rr), _rng.randf_range(3.0, 6.0), 0.95)

	var placed: int = 0
	var tries: int = ROCK_COUNT * 4
	while tries > 0 and placed < ROCK_COUNT:
		tries -= 1
		var a2: float = _rng.randf() * TAU
		var rr2: float = sqrt(_rng.randf()) * (CRATER_R - 2.0)
		var p2 := Vector2(CENTER.x + cos(a2) * rr2, CENTER.z + sin(a2) * rr2)
		if _is_excluded(p2):
			continue
		var near_rim: float = clampf((rr2 - 18.0) / 10.0, 0.0, 1.0)
		var sz: float = lerpf(0.18, 0.7, _rng.randf()) * (1.0 + near_rim * 1.6)
		if _rng.randf() < 0.06:
			sz *= 2.6
		var pos := Vector3(p2.x, 0.0, p2.y)
		_add_rock(buckets, pos, sz, 0.7)
		if sz > 1.3 and rr2 < 24.0 and _collider_rocks < MAX_COLLIDER_ROCKS:
			_add_rock_collider(pos, sz)
			_collider_rocks += 1
		placed += 1

	for v in range(ROCK_VARIANTS):
		var xf: Array = buckets[v]["xf"]
		if xf.is_empty():
			continue
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.mesh = _make_rock_mesh(p_seed + v * 101)
		mm.instance_count = xf.size()
		for k in range(xf.size()):
			mm.set_instance_transform(k, xf[k])
			mm.set_instance_color(k, buckets[v]["col"][k])
		var mmi := MultiMeshInstance3D.new()
		mmi.name = "Rocks_%d" % v
		mmi.multimesh = mm
		add_child(mmi)


func _add_rock(buckets: Array, pos: Vector3, size: float, flatten: float) -> void:
	var b: Dictionary = buckets[_rng.randi() % ROCK_VARIANTS]
	var basis := Basis.from_euler(Vector3(_rng.randf_range(-0.2, 0.2), _rng.randf() * TAU, _rng.randf_range(-0.2, 0.2)))
	basis = basis.scaled(Vector3(
		size * _rng.randf_range(0.8, 1.3),
		size * flatten * _rng.randf_range(0.55, 0.85),
		size * _rng.randf_range(0.8, 1.3)))
	(b["xf"] as Array).append(Transform3D(basis, Vector3(pos.x, size * 0.18, pos.z)))
	(b["col"] as Array).append(Color(0.20, 0.18, 0.17).lerp(Color(0.36, 0.33, 0.31), _rng.randf()))


func _add_rock_collider(pos: Vector3, size: float) -> void:
	var body := StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	body.position = pos
	var col := CollisionShape3D.new()
	var cyl := CylinderShape3D.new()
	cyl.radius = size * 0.42
	cyl.height = 2.0
	col.shape = cyl
	col.position.y = 1.0
	body.add_child(col)
	add_child(body)


func _is_excluded(p: Vector2) -> bool:
	for e in _exclusions:
		if e.has("rect"):
			if (e["rect"] as Rect2).has_point(p):
				return true
		elif p.distance_to(e["pos"] as Vector2) < float(e["r"]):
			return true
	return false


func _make_rock_mesh(seed_val: int) -> ArrayMesh:
	var sph := SphereMesh.new()
	sph.radius = 0.5
	sph.height = 1.0
	sph.radial_segments = 8
	sph.rings = 5
	var arrays: Array = sph.get_mesh_arrays()
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var noise := FastNoiseLite.new()
	noise.seed = seed_val
	noise.frequency = 2.3
	for i in range(verts.size()):
		var v: Vector3 = verts[i]
		verts[i] = v * (1.0 + noise.get_noise_3d(v.x, v.y, v.z) * 0.38)
	arrays[Mesh.ARRAY_VERTEX] = verts
	var st := SurfaceTool.new()
	st.create_from_arrays(arrays)
	st.deindex()
	st.generate_normals()
	var mesh: ArrayMesh = st.commit()
	mesh.surface_set_material(0, _rock_mat)
	return mesh
