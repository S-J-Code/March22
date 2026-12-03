class_name SurfaceWorld extends Node3D
# Покров: открытая поверхность March22 за воротами Периметра.
# Фаза 1 — плоское каменистое плато с воротами возврата, трупами игрока и своей атмосферой.
# Фаза 2 заменит плато на SurfaceTerrain/SurfaceChunkManager (data/surface.json).

const PLATEAU_SIZE: float = 220.0
const GROUND_Y: float = 0.0
const SPAWN_OFFSET: Vector3 = Vector3(0.0, 1.0, 3.4) # центр капсулы игрока над грунтом
const RETURN_GATE_POS: Vector3 = Vector3(0.0, 0.0, 0.0)
const BOULDER_COUNT: int = 90

signal return_to_base_requested(player: Node3D)

var world_seed: int = 0
var resonance: int = 0
var return_gate: PerimeterGate = null

var _rng := RandomNumberGenerator.new()
var _rock_mat: StandardMaterial3D


func configure(p_seed: int, p_resonance: int = 0) -> void:
	world_seed = p_seed
	resonance = p_resonance


func _ready() -> void:
	_rng.seed = world_seed
	_rock_mat = StandardMaterial3D.new()
	_rock_mat.vertex_color_use_as_albedo = true
	_rock_mat.roughness = 0.94
	_build_ground()
	_build_sun()
	_build_return_gate()
	_scatter_boulders()


func get_spawn_position() -> Vector3:
	return RETURN_GATE_POS + SPAWN_OFFSET


# ─── Плато ───────────────────────────────────────────────────
func _build_ground() -> void:
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.seed = world_seed
	noise.frequency = 0.018
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise.fractal_octaves = 4
	var img: Image = noise.get_seamless_image(256, 256)
	img.generate_mipmaps()

	var mat := StandardMaterial3D.new()
	mat.albedo_texture = ImageTexture.create_from_image(img)
	mat.albedo_color = Color(0.30, 0.27, 0.25)
	mat.roughness = 0.96
	mat.uv1_scale = Vector3(14.0, 14.0, 1.0)

	var plane := PlaneMesh.new()
	plane.size = Vector2(PLATEAU_SIZE, PLATEAU_SIZE)
	var mi := MeshInstance3D.new()
	mi.name = "SurfaceGround"
	mi.mesh = plane
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.position = Vector3(0.0, GROUND_Y, 0.0)
	add_child(mi)

	# Коллизия пола на слое 1 — тот же слой, что и у вала кратера.
	BaseGfx.add_body_box(self, Vector3(PLATEAU_SIZE, 1.0, PLATEAU_SIZE), Vector3(0.0, GROUND_Y - 0.5, 0.0), 1)


func _build_sun() -> void:
	# Тот же низкий свет March22, что и над кратером, но чуть холоднее и жёстче:
	# на открытом плато нет вала, который ловит тени.
	var sun := DirectionalLight3D.new()
	sun.name = "PoverSun"
	sun.light_color = Color(0.62, 0.72, 0.88)
	sun.light_energy = 1.25
	sun.rotation_degrees = Vector3(-16.0, 52.0, 0.0)
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
	sun.directional_shadow_max_distance = 60.0
	add_child(sun)


# ─── Ворота возврата ─────────────────────────────────────────
func _build_return_gate() -> void:
	return_gate = PerimeterGate.new()
	return_gate.name = "ReturnGate"
	return_gate.leads_to_surface = false
	return_gate.position = RETURN_GATE_POS
	return_gate.rotation_degrees.y = 180.0
	return_gate.gate_transition_requested.connect(func(_to_surf: bool, p: Node3D) -> void:
		return_to_base_requested.emit(p)
	)
	add_child(return_gate)


# ─── Валуны ──────────────────────────────────────────────────
func _scatter_boulders() -> void:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = _make_boulder_mesh()
	mm.instance_count = BOULDER_COUNT
	for i in range(BOULDER_COUNT):
		var a: float = _rng.randf() * TAU
		var r: float = _rng.randf_range(10.0, PLATEAU_SIZE * 0.45)
		var size: float = _rng.randf_range(0.6, 3.4)
		if r < 22.0:
			size = minf(size, 1.1)  # у ворот и точки спавна — только мелочь
		var pos := Vector3(cos(a) * r, size * 0.16, sin(a) * r)
		var basis := Basis.from_euler(Vector3(
			_rng.randf_range(-0.18, 0.18),
			_rng.randf() * TAU,
			_rng.randf_range(-0.18, 0.18)
		)).scaled(Vector3(
			size * _rng.randf_range(0.8, 1.3),
			size * _rng.randf_range(0.45, 0.8),
			size * _rng.randf_range(0.8, 1.3)
		))
		mm.set_instance_transform(i, Transform3D(basis, pos))
		mm.set_instance_color(i, Color(0.20, 0.18, 0.17).lerp(Color(0.38, 0.34, 0.32), _rng.randf()))

	var mmi := MultiMeshInstance3D.new()
	mmi.name = "SurfaceBoulders"
	mmi.multimesh = mm
	mmi.material_override = _rock_mat
	add_child(mmi)


func _make_boulder_mesh() -> ArrayMesh:
	var sph := SphereMesh.new()
	sph.radius = 0.5
	sph.height = 1.0
	sph.radial_segments = 8
	sph.rings = 5
	var arrays: Array = sph.get_mesh_arrays()
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var noise := FastNoiseLite.new()
	noise.seed = world_seed + 17
	noise.frequency = 2.1
	for i in range(verts.size()):
		var v: Vector3 = verts[i]
		verts[i] = v * (1.0 + noise.get_noise_3d(v.x, v.y, v.z) * 0.42)
	arrays[Mesh.ARRAY_VERTEX] = verts
	var st := SurfaceTool.new()
	st.create_from_arrays(arrays)
	st.deindex()
	st.generate_normals()
	var mesh: ArrayMesh = st.commit()
	mesh.surface_set_material(0, _rock_mat)
	return mesh