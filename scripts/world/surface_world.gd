class_name SurfaceWorld extends Node3D
# Покров: открытая поверхность March22 за воротами Периметра.
# Фаза 2 — чанковый рельеф SurfaceTerrain/SurfaceChunkManager (data/surface.json),
# ворота возврата, трупы игрока и своя атмосфера. Плоская площадка осталась
# только внутри base_flat_inner_r вокруг ворот (см. SurfaceParams).

const PLATEAU_SIZE: float = 220.0
const GROUND_Y: float = 0.0
const SPAWN_OFFSET: Vector3 = Vector3(0.0, 1.0, 3.4) # центр капсулы игрока над грунтом
const RETURN_GATE_POS: Vector3 = Vector3(0.0, 0.0, 0.0)
const BOULDER_COUNT: int = 90

# Падение с обрыва Рубца — цена ошибки, а не невидимая стена.
const SAFE_FALL_DROP: float = 4.5
const FALL_DMG_PER_M: float = 3.2
const FALL_DMG_MIN: float = 4.0
const FALL_DMG_MAX: float = 42.0
const FALL_BREACH_START: float = 5.0
const FALL_BREACH_PER_M: float = 0.06
const FALL_BREACH_MAX: float = 0.65

signal return_to_base_requested(player: Node3D)

var world_seed: int = 0
var resonance: int = 0
var generation_resonance: int = 0
var return_gate: PerimeterGate = null
var chunk_manager: SurfaceChunkManager = null
var anomaly_spawner: SurfaceAnomalySpawner = null
var weather_manager: WeatherManager = null
var sun: DirectionalLight3D = null
var save_manager: SaveManager = null
var player: PlayerController = null

var _rng := RandomNumberGenerator.new()
var _rock_mat: StandardMaterial3D
var _was_in_air: bool = false
var _fall_apex_y: float = 0.0
var _weather_sync_elapsed: float = 0.0


# Чистая математика удара: тестируется без сцены.
static func fall_impact(drop: float) -> Dictionary:
	var dmg: float = 0.0
	if drop > SAFE_FALL_DROP:
		dmg = clampf((drop - SAFE_FALL_DROP) * FALL_DMG_PER_M, FALL_DMG_MIN, FALL_DMG_MAX)
	var chance: float = clampf((drop - FALL_BREACH_START) * FALL_BREACH_PER_M, 0.0, FALL_BREACH_MAX)
	return {"damage": dmg, "breach_chance": chance}


func configure(p_seed: int, p_resonance: int = 0, p_generation_resonance: int = -1) -> void:
	world_seed = p_seed
	resonance = p_resonance
	generation_resonance = p_resonance if p_generation_resonance < 0 else p_generation_resonance


func _ready() -> void:
	_rng.seed = world_seed
	_rock_mat = StandardMaterial3D.new()
	_rock_mat.vertex_color_use_as_albedo = true
	_rock_mat.roughness = 0.94
	_build_terrain()
	_build_sun()
	# Фаза 5: погода/грозы/Дыхание Сущности — один источник ветра и атмосферы.
	_build_weather()
	_build_return_gate()
	_scatter_boulders()


func get_spawn_position() -> Vector3:
	var sp: Vector3 = RETURN_GATE_POS + SPAWN_OFFSET
	sp.y = ground_height_at(sp.x, sp.z) + SPAWN_OFFSET.y
	return sp


# Каждый физический кадр: чанки/коллайдеры идут за игроком даже при падении
# в глубокий Рубец, а перепад высот отрыва превращается в урон костюму.
func _physics_process(delta: float) -> void:
	if player == null or not is_instance_valid(player):
		return
	if chunk_manager != null:
		chunk_manager.update_around(player.global_position)
	if anomaly_spawner != null and is_instance_valid(anomaly_spawner):
		anomaly_spawner.update_around(player.global_position)
	if player.is_dead:
		# Респаун телепортирует игрока: старый пик падения больше не актуален.
		_was_in_air = false
		return

	# WeatherManager interpolates these values continuously, not just on state changes.
	_weather_sync_elapsed += delta
	if _weather_sync_elapsed >= 0.25:
		_weather_sync_elapsed = fmod(_weather_sync_elapsed, 0.25)
		_sync_weather_survival()

	var on_floor: bool = player.is_on_floor()
	if on_floor:
		if _was_in_air:
			_on_player_landed(maxf(0.0, _fall_apex_y - player.global_position.y))
	else:
		if not _was_in_air:
			_fall_apex_y = player.global_position.y
		else:
			_fall_apex_y = maxf(_fall_apex_y, player.global_position.y)
	_was_in_air = not on_floor


func _on_player_landed(drop: float) -> void:
	if drop < 1.0:
		return
	# Мягкий звук приземления — до порога урона и чуть громче при жёстком ударе.
	if SoundManager.instance != null:
		SoundManager.instance.play_2d("drop_dirt", clampf(-18.0 + drop * 1.0, -18.0, -8.0), 0.08, 60)
	if drop <= SAFE_FALL_DROP:
		return
	if player == null or player.survival == null:
		return

	var impact: Dictionary = fall_impact(drop)
	var breached: bool = player.survival.roll_breach(float(impact["breach_chance"]))
	player.survival.take_suit_hit(float(impact["damage"]), breached)
	if breached:
		player.status_message.emit("Разгерметизация при падении!", 2.4)
	else:
		player.status_message.emit("Жёсткое приземление: повреждён костюм!", 2.2)


func ground_height_at(x: float, z: float) -> float:
	if chunk_manager != null and chunk_manager.params != null:
		return SurfaceTerrain.height_at(x, z, chunk_manager.params)
	return GROUND_Y


# ─── Рельеф ──────────────────────────────────────────────────
func _build_terrain() -> void:
	chunk_manager = SurfaceChunkManager.new()
	chunk_manager.name = "SurfaceChunks"
	chunk_manager.configure(world_seed, generation_resonance)
	add_child(chunk_manager)

	# Фаза 4: аномалии и обломки капсул живут строго в активных чанках.
	anomaly_spawner = SurfaceAnomalySpawner.new()
	anomaly_spawner.name = "SurfaceAnomalies"
	anomaly_spawner.configure(world_seed, generation_resonance, chunk_manager.params, save_manager)
	add_child(anomaly_spawner)


func _build_sun() -> void:
	# Тот же низкий свет March22, что и над кратером, но чуть холоднее и жёстче:
	# на открытом плато нет вала, который ловит тени.
	sun = DirectionalLight3D.new()
	sun.name = "PoverSun"
	sun.light_color = Color(0.62, 0.72, 0.88)
	sun.light_energy = 1.25
	sun.rotation_degrees = Vector3(-16.0, 52.0, 0.0)
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
	sun.directional_shadow_max_distance = 60.0
	add_child(sun)
	sun.add_to_group("pover_sun")


# ─── Погода (Фаза 5) ─────────────────────────────────────────
func _build_weather() -> void:
	weather_manager = WeatherManager.new()
	weather_manager.name = "WeatherManager"
	add_child(weather_manager)
	weather_manager.configure(resonance, sun, _find_atmosphere(), player,
		chunk_manager.params if chunk_manager != null else null, self)


func _find_atmosphere() -> Node:
	var tree := get_tree()
	if tree == null:
		return null
	return tree.get_first_node_in_group("atmosphere_controller")


func _sync_weather_survival() -> void:
	if player == null or not is_instance_valid(player) or player.survival == null or weather_manager == null:
		return
	var survival := player.survival
	var o2_mult := 0.6 * weather_manager.get_o2_mult()
	var breach_rate := weather_manager.get_breach_rate()
	if survival.env_kind != SuitSurvivalComponent.EnvKind.SURFACE \
			or not is_equal_approx(survival.env_o2_drain_mult, o2_mult) \
			or not is_equal_approx(survival.env_breach_chance_per_sec, breach_rate):
		survival.set_environment(SuitSurvivalComponent.EnvKind.SURFACE, o2_mult, breach_rate)


# Погодный контроллер держит «Дыхание» Сущности в шейдере всех чанков.
func set_breath_state(origin: Vector3, progress: float, strength: float, radius: float) -> void:
	if chunk_manager == null or not chunk_manager.has_method("set_breath_state"):
		return
	chunk_manager.call("set_breath_state", origin, progress, strength, radius)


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
		var pos := Vector3(cos(a) * r, 0.0, sin(a) * r)
		pos.y = ground_height_at(pos.x, pos.z) + size * 0.16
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
