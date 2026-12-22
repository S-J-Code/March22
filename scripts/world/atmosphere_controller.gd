class_name AtmosphereController extends Node3D
const GraphicsSettings = preload("res://scripts/ui/graphics_settings.gd")
const RenderQuality = preload("res://scripts/world/mine_render_quality.gd")
const VisualAdaptation = preload("res://scripts/world/visual_adaptation.gd")
const PhosphorTrace = preload("res://scripts/world/wall_phosphor_trace.gd")
# ПК-атмосфера (Forward+): тонмаппинг AgX, SSAO, SSIL, объёмный туман по биомам,
# процедурная линза-проектор для фонарика и биомная взвесь в воздухе вокруг игрока.

static var _lens_cache: Dictionary = {}
var _projected_lens := ""
static var _dust_cache: ImageTexture
static var _mist_cache: NoiseTexture3D
const AIR_PARTICLE_STYLES: Dictionary = {
	"dust": 0,
	"spores": 1,
	"ash_and_sparks": 2,
	"ice": 3,
	"bioluminescent": 4,
}

var _env: Environment = null
var _player: Node3D = null
var _wall_lamp: SpotLight3D
var _wall_lamp_active: bool = false
var _phosphor_trace: PhosphorTrace
var _air_particles: GPUParticles3D = null
var _air_proc: ParticleProcessMaterial = null
var _air_mat: ShaderMaterial = null
var _air_wake_velocity := Vector2.ZERO
var _current_level: int = -1
var _local_mist: FogVolume
var _mist_material: ShaderMaterial
const MIST_GRID_SIZE: int = 23
const MIST_GRID_STEP: int = 2
var _mist_image: Image
var _mist_terrain: ImageTexture
var _mist_center := Vector2.INF
var _mist_sample_left: float = 0.0
var _mist_world: WorldManager
var _mist_wake := Vector2.ZERO
var _mist_settings: Dictionary = {}
var _grade_target := Vector4(1.05, 1.06, 0.98, 0.55)
var _grade_current := Vector4(1.05, 1.06, 0.98, 0.55)
var _adaptation: float = 0.0
var _adaptation_target: float = 0.0
var _adaptation_sample_left: float = 0.0
var _adaptation_settings: Dictionary = {}
var _weather_fog_length: float = 65.0


func setup(world_env: WorldEnvironment, player_node: Node3D) -> void:
	var started := Time.get_ticks_msec()
	_adaptation_settings = GameDB.get_world_global().get("visual_adaptation", {}) as Dictionary
	_mist_settings = GameDB.get_world_global().get("local_mist", {}) as Dictionary
	_player = player_node
	# Сцена может дать общий ресурс Environment — работаем на копии, чтобы не портить .tscn.
	if world_env != null and world_env.environment != null:
		var src: Environment = world_env.environment
		if src.resource_local_to_scene or src.get_local_scene() != null:
			_env = src
		else:
			_env = src.duplicate(true) as Environment
		world_env.environment = _env
		_configure_base_postprocess()
	if DisplayServer.get_name() != "headless":
		var phase := Time.get_ticks_msec()
		_apply_flashlight_projector(_player)
		print("[Atmosphere] projector: %d ms" % (Time.get_ticks_msec() - phase))
		phase = Time.get_ticks_msec()
		if not is_instance_valid(_air_particles):
			_build_air_particles()
		print("[Atmosphere] particles: %d ms" % (Time.get_ticks_msec() - phase))
		phase = Time.get_ticks_msec()
		if not is_instance_valid(_local_mist):
			_build_local_mist()
		print("[Atmosphere] fog setup (excluding async generation): %d ms" % (Time.get_ticks_msec() - phase))
	apply_level(0)
	print("[Atmosphere] setup total: %d ms" % (Time.get_ticks_msec() - started))


func _configure_base_postprocess() -> void:
	if _env == null:
		return
	# Киношный тонмаппинг AgX: яркие кристаллы, лава и огонь не выгорают в кислотный белый.
	_env.tonemap_mode = Environment.TONE_MAPPER_AGX
	_env.tonemap_exposure = 1.05
	_env.tonemap_white = 6.0

	# Реальные контактные тени в углах тоннелей, под камнями и ногами (SSAO).
	_env.ssao_enabled = true
	_env.ssao_radius = 1.15
	_env.ssao_intensity = 1.55
	_env.ssao_power = 1.5
	_env.ssao_detail = 0.65
	_env.ssao_horizon = 0.08
	_env.ssao_sharpness = 0.96

	# Мягкий отражённый свет от рудных жил, файеров, лавы и взрывов (SSIL).
	_env.ssil_enabled = true
	_env.ssil_radius = 3.2
	_env.ssil_intensity = 0.85
	_env.ssil_sharpness = 0.96

	# Отражения в воде, слизи, лужах жижи и на мокром камне (SSR).
	_env.ssr_enabled = true
	_env.ssr_max_steps = 64
	_env.ssr_fade_in = 0.15
	_env.ssr_fade_out = 1.8
	_env.ssr_depth_tolerance = 0.18

	# Аккуратный HDR-блум (работает только на свечении > 1.0).
	_env.glow_enabled = true
	_env.glow_normalized = false
	_env.glow_intensity = 0.55
	_env.glow_strength = 0.82
	_env.glow_bloom = 0.06
	_env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SOFTLIGHT
	_env.glow_hdr_threshold = 1.05

	# Лёгкая коррекция контраста.
	_env.adjustment_enabled = true
	_env.adjustment_contrast = 1.06
	_env.adjustment_saturation = 0.98


func apply_level(level_num: int) -> void:
	_current_level = level_num
	_clear_phosphor_trace()
	if level_num > 0 and DisplayServer.get_name() != "headless":
		var phosphor: Dictionary = GameDB.get_level_def(level_num).get("wall_phosphor", {})
		if not phosphor.is_empty():
			_phosphor_trace = PhosphorTrace.new(phosphor)
	_grade_target = _biome_grade(level_num)
	if _env != null:
		if level_num <= 0:
			# База на поверхности: чистый холодный воздух без плотного тумана.
			_env.ambient_light_color = Color(0.10, 0.13, 0.18, 1.0)
			_env.ambient_light_energy = 0.55
			_env.volumetric_fog_enabled = true
			_env.volumetric_fog_density = 0.008
			_env.volumetric_fog_albedo = Color(0.55, 0.65, 0.82, 1.0)
			_env.volumetric_fog_emission = Color(0.0, 0.0, 0.0, 1.0)
			_env.volumetric_fog_emission_energy = 0.0
			_env.volumetric_fog_anisotropy = 0.35
			_env.volumetric_fog_length = 42.0
		else:
			# Шахта: объёмный туман, в котором физически «режется» луч фонарика и файеров.
			var preset: Dictionary = _mine_preset(level_num)
			_env.ambient_light_color = preset["ambient"] as Color
			_env.ambient_light_energy = float(preset["ambient_energy"])
			_env.volumetric_fog_enabled = true
			_env.volumetric_fog_density = float(preset["fog_density"])
			_env.volumetric_fog_albedo = preset["fog_albedo"] as Color
			_env.volumetric_fog_emission = preset["fog_emission"] as Color
			_env.volumetric_fog_emission_energy = float(preset["fog_emit_energy"])
			_env.volumetric_fog_anisotropy = 0.62
			_env.volumetric_fog_length = 34.0
			_env.volumetric_fog_detail_spread = 1.6

	_update_air_particles_for_level(level_num)
	_update_local_mist(level_num)
	GraphicsSettings.apply_environment(_env)
	GraphicsSettings.apply_fog_budget(_env, _env.volumetric_fog_length)


func refresh_graphics() -> void:
	if _env == null:
		return
	GraphicsSettings.apply_environment(_env)
	_update_grade(0.0)
	if _current_level >= 0:
		apply_level(_current_level)
	elif _current_level == -2:
		_env.volumetric_fog_length = 65.0
		GraphicsSettings.apply_fog_budget(_env, 65.0)
	else:
		GraphicsSettings.apply_fog_budget(_env, _weather_fog_length)
	if is_instance_valid(_local_mist):
		_local_mist.visible = _current_level > 0 and GraphicsSettings.preset > 0


func apply_surface(resonance: int = 0) -> void:
	_current_level = -2
	_clear_phosphor_trace()
	_grade_target = _surface_grade(resonance, 0)
	if _env != null:
		var r_t: float = clampf(float(resonance) / 5.0, 0.0, 1.0)
		_env.ambient_light_color = Color(0.11, 0.13, 0.17).lerp(Color(0.22, 0.09, 0.12), r_t)
		_env.ambient_light_energy = 0.58
		_env.volumetric_fog_enabled = true
		_env.volumetric_fog_density = lerpf(0.011, 0.022, r_t)
		_env.volumetric_fog_albedo = Color(0.56, 0.52, 0.50).lerp(Color(0.68, 0.34, 0.38), r_t)
		_env.volumetric_fog_emission = Color(0.08, 0.02, 0.03) * r_t
		_env.volumetric_fog_emission_energy = 0.18 * r_t
		_env.volumetric_fog_anisotropy = 0.42
		_env.volumetric_fog_length = 65.0
		GraphicsSettings.apply_fog_budget(_env, 65.0)
	_update_air_particles_for_level(0)
	_update_local_mist(0)


# Фаза 5: единая точка погоды Покрова. WeatherManager зовёт её каждый кадр —
# никакого ручного правления WorldEnvironment из других мест. kind: 0..4 — столько,
# сколько «живой» взвеси в воздухе (от CLEAR к SPORE_BLOOM).
func apply_weather_state(fog_density: float, sun_energy: float, resonance: int, kind: int) -> void:
	var sun := get_node_or_null("PoverSun") as DirectionalLight3D
	if sun == null and get_tree() != null:
		sun = get_tree().get_first_node_in_group("pover_sun") as DirectionalLight3D
	var r_t: float = clampf(float(resonance) / 5.0, 0.0, 1.0)
	var kind_t: float = clampf(float(kind) / 4.0, 0.0, 1.0)
	if _env != null:
		_current_level = -3
		_grade_target = _surface_grade(resonance, kind)
		_update_local_mist(0)
		var d: float = clampf(fog_density, 0.002, 0.12)
		_env.volumetric_fog_enabled = true
		_env.volumetric_fog_density = d
		# Оттенок тумана: пыльный/споровый → багровый след Сущности с ростом Резонанса.
		var base_alb := Color(0.56, 0.52, 0.50).lerp(Color(0.58, 0.62, 0.46), kind_t * 0.5)
		_env.volumetric_fog_albedo = base_alb.lerp(Color(0.68, 0.34, 0.38), r_t)
		_env.volumetric_fog_emission = Color(0.08, 0.02, 0.03) * r_t
		_env.volumetric_fog_emission_energy = 0.18 * r_t
		_env.volumetric_fog_anisotropy = 0.42
		_weather_fog_length = clampf(65.0 - d * 900.0, 25.0, 65.0)
		GraphicsSettings.apply_fog_budget(_env, _weather_fog_length)
		# Окружающий свет темнеет вместе с солнцем и багровеет с Резонансом.
		_env.ambient_light_color = Color(0.11, 0.13, 0.17).lerp(Color(0.22, 0.09, 0.12), r_t)
		_env.ambient_light_energy = 0.58 * clampf(sun_energy / 1.25, 0.35, 1.1)
	if sun != null and is_instance_valid(sun):
		sun.light_energy = clampf(sun_energy, 0.0, 4.0)
		sun.light_color = Color(0.62, 0.72, 0.88).lerp(Color(0.86, 0.30, 0.38), r_t * 0.85)


# Exposure, contrast, saturation and glow intensity by location.
static func _biome_grade(level_num: int) -> Vector4:
	match level_num:
		0: return Vector4(1.05, 1.04, 0.98, 0.48)
		1: return Vector4(1.00, 1.08, 0.90, 0.48)
		2: return Vector4(0.99, 1.07, 0.96, 0.54)
		3: return Vector4(0.94, 1.06, 0.94, 0.62)
		4: return Vector4(1.00, 1.05, 0.88, 0.52)
		_: return Vector4(0.98, 1.08, 0.96, 0.58)


static func _surface_grade(resonance: int, kind: int) -> Vector4:
	var r: float = clampf(float(resonance) / 5.0, 0.0, 1.0)
	var k: float = clampf(float(kind) / 4.0, 0.0, 1.0)
	return Vector4(1.03 - 0.06 * r, 1.05 + 0.03 * r, 0.93 - 0.05 * k, 0.48 + 0.08 * r)


func _update_grade(delta: float) -> void:
	if _env == null:
		return
	_grade_current = _grade_current.lerp(_grade_target, 1.0 - exp(-delta * 3.0))
	_env.tonemap_exposure = VisualAdaptation.exposure(GraphicsSettings.calibrated_exposure(_grade_current.x), _adaptation,
		float(_adaptation_settings.get("max_darkening_stops", 0.18)))
	_env.adjustment_contrast = _grade_current.y
	_env.adjustment_saturation = _grade_current.z
	_env.glow_intensity = _grade_current.w


func _mine_preset(lvl: int) -> Dictionary:
	match lvl:
		-3:
			# Погодный пресет Покрова (Фаза 5): apply_weather_state строит такой же.
			return {
				"ambient": Color(0.11, 0.13, 0.17),
				"ambient_energy": 0.58,
				"fog_density": 0.011,
				"fog_albedo": Color(0.56, 0.52, 0.50),
				"fog_emission": Color(0.0, 0.0, 0.0),
				"fog_emit_energy": 0.0,
				"part_color": Color(0.80, 0.72, 0.58, 0.55),
				"part_emit": Color(0.0, 0.0, 0.0),
				"part_emit_e": 0.0,
				"part_grav": Vector3(0.0, -0.04, 0.0),
				"part_vel": Vector2(0.10, 0.32),
			}
		1:
			return {
				"ambient": Color(0.055, 0.062, 0.082),
				"ambient_energy": 0.62,
				"fog_density": 0.032,
				"fog_albedo": Color(0.42, 0.45, 0.50),
				"fog_emission": Color(0.015, 0.018, 0.025),
				"fog_emit_energy": 0.12,
				"part_color": Color(0.75, 0.72, 0.66, 0.55),
				"part_emit": Color(0.0, 0.0, 0.0),
				"part_emit_e": 0.0,
				"part_grav": Vector3(0.0, -0.06, 0.0),
				"part_vel": Vector2(0.08, 0.24),
			}
		2:
			return {
				"ambient": Color(0.045, 0.075, 0.062),
				"ambient_energy": 0.65,
				"fog_density": 0.038,
				"fog_albedo": Color(0.32, 0.52, 0.38),
				"fog_emission": Color(0.02, 0.05, 0.03),
				"fog_emit_energy": 0.16,
				"part_color": Color(0.45, 0.92, 0.42, 0.72),
				"part_emit": Color(0.35, 0.88, 0.32),
				"part_emit_e": 0.75,
				"part_grav": Vector3(0.0, 0.05, 0.0),
				"part_vel": Vector2(0.10, 0.30),
			}
		3:
			return {
				"ambient": Color(0.085, 0.042, 0.032),
				"ambient_energy": 0.68,
				"fog_density": 0.036,
				"fog_albedo": Color(0.55, 0.32, 0.22),
				"fog_emission": Color(0.08, 0.022, 0.008),
				"fog_emit_energy": 0.22,
				"part_color": Color(1.0, 0.48, 0.14, 0.85),
				"part_emit": Color(1.0, 0.42, 0.10),
				"part_emit_e": 1.6,
				"part_grav": Vector3(0.0, 0.22, 0.0),
				"part_vel": Vector2(0.18, 0.55),
			}
		4:
			return {
				"ambient": Color(0.048, 0.055, 0.095),
				"ambient_energy": 0.66,
				"fog_density": 0.034,
				"fog_albedo": Color(0.42, 0.48, 0.72),
				"fog_emission": Color(0.025, 0.035, 0.08),
				"fog_emit_energy": 0.18,
				"part_color": Color(0.76, 0.86, 1.0, 0.75),
				"part_emit": Color(0.55, 0.72, 1.0),
				"part_emit_e": 0.85,
				"part_grav": Vector3(0.0, -0.14, 0.0),
				"part_vel": Vector2(0.10, 0.28),
			}
		_:
			return {
				"ambient": Color(0.075, 0.032, 0.068),
				"ambient_energy": 0.64,
				"fog_density": 0.042,
				"fog_albedo": Color(0.48, 0.24, 0.52),
				"fog_emission": Color(0.07, 0.015, 0.08),
				"fog_emit_energy": 0.24,
				"part_color": Color(0.85, 0.32, 0.95, 0.80),
				"part_emit": Color(0.78, 0.22, 0.95),
				"part_emit_e": 1.35,
				"part_grav": Vector3(0.0, 0.12, 0.0),
				"part_vel": Vector2(0.14, 0.42),
			}


func _apply_flashlight_projector(player_node: Node3D) -> void:
	if player_node == null or not is_instance_valid(player_node):
		return
	var main_light := player_node.get_node_or_null("Visuals/Flashlight") as SpotLight3D
	_wall_lamp = main_light
	var spill_light := player_node.get_node_or_null("Visuals/FlashlightSpill") as SpotLight3D
	var amb_fill := player_node.get_node_or_null("Visuals/AmbientFill") as OmniLight3D

	if main_light != null:
		main_light.light_volumetric_fog_energy = 2.15
		main_light.shadow_enabled = true
		main_light.light_size = 0.06
		main_light.shadow_blur = 1.8
		main_light.shadow_normal_bias = 0.35
		_projected_lens = ""
		main_light.light_projector = _build_lens_projector_texture()
	if spill_light != null:
		spill_light.light_volumetric_fog_energy = 0.32
		spill_light.shadow_enabled = true
		spill_light.light_size = 0.10
		spill_light.shadow_blur = 2.0
		spill_light.shadow_normal_bias = 0.35
	if amb_fill != null:
		amb_fill.light_volumetric_fog_energy = 0.08


static func _build_lens_projector_texture(core_radius: float = 0.24) -> ImageTexture:
	if _lens_cache.has(core_radius):
		return _lens_cache[core_radius]
	# Процедурная линза фонарика: яркое ядро, мягкие концентрические кольца и лёгкая фактура стекла.
	const SZ: int = 512
	var img := Image.create(SZ, SZ, false, Image.FORMAT_RGB8)
	var half: float = float(SZ) * 0.5
	for y in range(SZ):
		for x in range(SZ):
			var nx: float = (float(x) + 0.5 - half) / half
			var ny: float = (float(y) + 0.5 - half) / half
			var r: float = sqrt(nx * nx + ny * ny)
			if r >= 1.0:
				img.set_pixel(x, y, Color(0.0, 0.0, 0.0))
				continue
			var core: float = 1.0 - smoothstep(core_radius, 0.98, r)
			var ring1: float = 0.035 * exp(-pow((r - 0.52) / 0.07, 2.0))
			var ring2: float = 0.018 * exp(-pow((r - 0.78) / 0.05, 2.0))
			var smudge: float = 0.98 + 0.02 * sin(nx * 11.0 + ny * 7.0) * cos(nx * 5.0 - ny * 13.0)
			var v: float = clampf((core * 0.96 + ring1 + ring2) * smudge, 0.0, 1.0)
			# Лёгкий тёплый центр и чуть более холодная кромка линзы
			var c := Color(v, v * lerpf(0.99, 0.95, r), v * lerpf(0.95, 1.0, r))
			img.set_pixel(x, y, c)
	img.generate_mipmaps()
	_lens_cache[core_radius] = ImageTexture.create_from_image(img)
	return _lens_cache[core_radius]


func _build_air_particles() -> void:
	_air_particles = GPUParticles3D.new()
	_air_particles.name = "BiomeAirParticles"
	_air_particles.amount = 260
	_air_particles.lifetime = 4.5
	_air_particles.preprocess = 2.0
	_air_particles.local_coords = false
	_air_particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_air_particles.visibility_aabb = AABB(Vector3(-12, -3, -12), Vector3(24, 8, 24))

	_air_proc = ParticleProcessMaterial.new()
	_air_proc.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	_air_proc.emission_box_extents = Vector3(6.5, 1.8, 6.5)
	_air_proc.direction = Vector3(0.0, 1.0, 0.0)
	_air_proc.spread = 180.0
	_air_proc.initial_velocity_min = 0.08
	_air_proc.initial_velocity_max = 0.25
	_air_proc.gravity = Vector3(0.0, -0.05, 0.0)
	_air_proc.scale_min = 0.25
	_air_proc.scale_max = 1.5
	_air_particles.process_material = _air_proc

	var bm := QuadMesh.new()
	bm.size = Vector2(0.045, 0.045)
	_air_mat = ShaderMaterial.new()
	_air_mat.shader = preload("res://shaders/cave_air_particles.gdshader")
	_air_mat.set_shader_parameter("dust_texture", _build_dust_texture())
	bm.material = _air_mat
	_air_particles.draw_pass_1 = bm

	add_child(_air_particles)


func _update_air_particles_for_level(level_num: int) -> void:
	if _air_particles == null or _air_proc == null or _air_mat == null:
		return
	_air_wake_velocity = Vector2.ZERO
	_air_mat.set_shader_parameter("wake_velocity", _air_wake_velocity)
	if level_num <= 0:
		_air_particles.emitting = false
		_air_particles.visible = false
		return
	_air_particles.amount_ratio = RenderQuality.particle_ratio(GameDB.get_world_global().get("mine_render_quality", {}))
	var p: Dictionary = _mine_preset(level_num)
	var db: Variant = BiomeConfig._db()
	var level_def: Dictionary = db.get_level_def(level_num) if db != null else {}
	var size: float = clampf(float(level_def.get("air_particle_scale", 1.0)), 0.25, 2.0)
	_air_proc.scale_min = 0.25 * size
	_air_proc.scale_max = 1.5 * size
	_air_mat.set_shader_parameter("dust_color", p["part_color"] as Color)
	_air_mat.set_shader_parameter("glow_color", p["part_emit"] as Color)
	_air_mat.set_shader_parameter("glow_energy", float(p["part_emit_e"]) * 0.20)
	var particle_style: String = str(level_def.get("air_particle_style", "dust"))
	_air_mat.set_shader_parameter("particle_style", int(AIR_PARTICLE_STYLES.get(particle_style, 0)))
	_air_mat.set_shader_parameter("cluster_strength", clampf(float(level_def.get("air_particle_cluster_strength", 0.5)), 0.0, 1.0))
	_air_mat.set_shader_parameter("wake_strength", clampf(float(level_def.get("air_particle_wake_strength", 0.65)), 0.0, 1.0))
	_air_proc.gravity = p["part_grav"] as Vector3
	var v: Vector2 = p["part_vel"] as Vector2
	_air_proc.initial_velocity_min = v.x
	_air_proc.initial_velocity_max = v.y
	_air_particles.visible = true
	_air_particles.emitting = true


static func _build_dust_texture() -> ImageTexture:
	if _dust_cache != null:
		return _dust_cache
	var img := Image.create(32, 32, false, Image.FORMAT_RGBA8)
	for y in range(32):
		for x in range(32):
			var p := (Vector2(x, y) + Vector2(0.5, 0.5) - Vector2(16, 16)) / 16.0
			var a: float = pow(1.0 - smoothstep(0.05, 1.0, p.length()), 2.0)
			img.set_pixel(x, y, Color(1.0, 1.0, 1.0, a))
	img.generate_mipmaps()
	_dust_cache = ImageTexture.create_from_image(img)
	return _dust_cache


func _build_local_mist() -> void:
	# Native volumetric density: actual lights and shadow maps illuminate the mist.
	if _mist_cache == null:
		var noise := FastNoiseLite.new()
		noise.seed = 2203
		noise.frequency = 0.055
		noise.fractal_octaves = 3
		_mist_cache = NoiseTexture3D.new()
		_mist_cache.width = 64
		_mist_cache.height = 32
		_mist_cache.depth = 64
		_mist_cache.seamless = true
		_mist_cache.noise = noise
	_mist_material = ShaderMaterial.new()
	_mist_material.shader = preload("res://shaders/local_biome_mist.gdshader")
	_mist_material.set_shader_parameter("density_noise", _mist_cache)
	_mist_image = Image.create(MIST_GRID_SIZE, MIST_GRID_SIZE, false, Image.FORMAT_RGF)
	_mist_terrain = ImageTexture.create_from_image(_mist_image)
	_mist_material.set_shader_parameter("terrain_field", _mist_terrain)
	_mist_material.set_shader_parameter("terrain_span", float(MIST_GRID_SIZE * MIST_GRID_STEP))
	_mist_material.set_shader_parameter("basin_density_boost",
		maxf(float(_mist_settings.get("basin_density_boost", 0.85)), 0.0))
	_mist_material.set_shader_parameter("wake_strength",
		clampf(float(_mist_settings.get("wake_strength", 0.55)), 0.0, 1.0))
	_local_mist = FogVolume.new()
	_local_mist.name = "LocalBiomeMist"
	_local_mist.shape = RenderingServer.FOG_VOLUME_SHAPE_BOX
	_local_mist.size = Vector3(36.0, 4.0, 36.0)
	_local_mist.material = _mist_material
	_local_mist.visible = false
	add_child(_local_mist)


func _update_local_mist(level_num: int) -> void:
	if not is_instance_valid(_local_mist):
		return
	_local_mist.visible = level_num > 0 and GraphicsSettings.preset > 0
	if level_num <= 0:
		_mist_center = Vector2.INF
		_mist_wake = Vector2.ZERO
		_mist_world = null
		return
	var preset: Dictionary = _mine_preset(level_num)
	_mist_material.set_shader_parameter("mist_color", preset["fog_albedo"] as Color)
	_mist_material.set_shader_parameter("mist_density", float(preset["fog_density"]) * 0.65)


func _mist_floor_sample(world: WorldManager, cell: Vector2i) -> float:
	if not is_instance_valid(world):
		return INF
	var coord := Vector2i(floori(float(cell.x) / ChunkData.CHUNK_SIZE),
		floori(float(cell.y) / ChunkData.CHUNK_SIZE))
	if not world.active_chunks.has(coord):
		return INF
	var data := world.chunk_data_map.get(coord) as ChunkData
	var local := cell - coord * ChunkData.CHUNK_SIZE
	if data == null or data.get_density(local.x, local.y) >= ChunkData.ISO_LEVEL:
		return INF
	return data.get_floor_height(local.x, local.y)


func _refresh_mist_terrain(world: WorldManager, center: Vector2) -> void:
	var half_grid := MIST_GRID_SIZE >> 1
	var origin := Vector2i(center) - Vector2i.ONE * half_grid * MIST_GRID_STEP
	var heights := PackedFloat32Array()
	heights.resize(MIST_GRID_SIZE * MIST_GRID_SIZE)
	for z in range(MIST_GRID_SIZE):
		for x in range(MIST_GRID_SIZE):
			heights[z * MIST_GRID_SIZE + x] = _mist_floor_sample(world, origin + Vector2i(x, z) * MIST_GRID_STEP)
	var full_depth := maxf(float(_mist_settings.get("basin_full_depth", 0.22)), 0.01)
	for z in range(MIST_GRID_SIZE):
		for x in range(MIST_GRID_SIZE):
			var index := z * MIST_GRID_SIZE + x
			var height := heights[index]
			var depth := 0.0
			if not is_finite(height):
				height = 0.0
			elif x > 1 and z > 1 and x < MIST_GRID_SIZE - 2 and z < MIST_GRID_SIZE - 2:
				for stride in [2, 2 * MIST_GRID_SIZE]:
					var first := heights[index - int(stride)]
					var second := heights[index + int(stride)]
					if is_finite(first) and is_finite(second):
						depth = maxf(depth, minf(first, second) - height)
			_mist_image.set_pixel(x, z, Color(height, smoothstep(0.0, full_depth, depth), 0.0))
	_mist_terrain.update(_mist_image)
	_mist_material.set_shader_parameter("terrain_origin", Vector2(origin) - Vector2.ONE * (MIST_GRID_STEP * 0.5))


func _tick_local_mist(delta: float, p: Vector3, body: CharacterBody3D, velocity: Vector2) -> void:
	var center := Vector2(snappedf(p.x, 8.0), snappedf(p.z, 8.0))
	var player := body as PlayerController
	var world: WorldManager = player.world_manager if player != null else null
	_mist_sample_left -= delta
	if center != _mist_center or world != _mist_world or _mist_sample_left <= 0.0:
		_mist_center = center
		_mist_world = world
		_mist_sample_left = 0.75
		_refresh_mist_terrain(world, center)
		_local_mist.global_position = Vector3(center.x, 0.6, center.y)
	var target := velocity if body != null and body.is_on_floor() else Vector2.ZERO
	var response := 4.0 if target.length_squared() > _mist_wake.length_squared() else 1.8
	_mist_wake = _mist_wake.lerp(target, 1.0 - exp(-delta * response))
	_mist_material.set_shader_parameter("wake_origin", p)
	_mist_material.set_shader_parameter("wake_velocity", _mist_wake)


func _update_wall_lamp() -> void:
	if _current_level <= 0 or not is_instance_valid(_wall_lamp) \
			or not _wall_lamp.is_visible_in_tree() or _wall_lamp.light_energy <= 0.01:
		if _wall_lamp_active:
			RenderingServer.global_shader_parameter_set("flashlight_uv", 0.0)
			RenderingServer.global_shader_parameter_set("wall_lamp_position_range", Vector4.ZERO)
			RenderingServer.global_shader_parameter_set("lens_fog_cone", Vector4.ZERO)
			_wall_lamp_active = false
		return
	var uv := 0.0
	if _player is PlayerController:
		uv = 1.0 if (_player as PlayerController).flashlight.filter_id == "filter_uv" else 0.0
	RenderingServer.global_shader_parameter_set("flashlight_uv", uv)
	var pos := _wall_lamp.global_position
	var direction := -_wall_lamp.global_basis.z.normalized()
	RenderingServer.global_shader_parameter_set("wall_lamp_position_range",
		Vector4(pos.x, pos.y, pos.z, _wall_lamp.spot_range))
	RenderingServer.global_shader_parameter_set("wall_lamp_direction_cone",
		Vector4(direction.x, direction.y, direction.z, cos(deg_to_rad(_wall_lamp.spot_angle))))
	var cone := Vector4.ZERO
	if _player is PlayerController:
		var lamp := (_player as PlayerController).flashlight
		if _projected_lens != lamp.lens_id:
			_projected_lens = lamp.lens_id
			_wall_lamp.light_projector = _build_lens_projector_texture(lamp.lens.projector_core) if lamp.lens.has("projector_core") else _build_lens_projector_texture()
		if lamp.lens_id == "lens_spot":
			var axis := Vector2(direction.x, direction.z).normalized()
			cone = Vector4(axis.x, axis.y, cos(deg_to_rad(_wall_lamp.spot_angle)), minf(_wall_lamp.spot_range, FogVisibility.HALF - 1.0))
	RenderingServer.global_shader_parameter_set("lens_fog_cone", cone)
	_wall_lamp_active = true


func _physics_process(delta: float) -> void:
	# Sample only the local beam against terrain. No world generation or GPU readback.
	if _current_level <= 0 or not is_instance_valid(_wall_lamp) or not _wall_lamp.is_visible_in_tree():
		_adaptation_target = 0.0
		_adaptation_sample_left = 0.0
		return
	_adaptation_sample_left -= delta
	if _adaptation_sample_left > 0.0:
		return
	_adaptation_sample_left = maxf(float(_adaptation_settings.get("sample_interval", 0.2)), 0.05)
	var origin := _wall_lamp.global_position
	var end := origin - _wall_lamp.global_basis.z.normalized() * _wall_lamp.spot_range
	var query := PhysicsRayQueryParameters3D.create(origin, end, 3)
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	_adaptation_target = 0.0
	if not hit.is_empty():
		var position: Vector3 = hit["position"]
		var normal: Vector3 = hit["normal"]
		var direction := (position - origin).normalized()
		_adaptation_target = VisualAdaptation.surface_response(origin.distance_to(position),
			normal.dot(-direction), _wall_lamp.light_energy,
			float(_adaptation_settings.get("response_distance", 4.0)))
		if _phosphor_trace != null and absf(normal.y) < 0.65 and normal.dot(-direction) > 0.2 \
				and _wall_lamp.light_energy > 0.01:
			_phosphor_trace.add_hit(position, normal)


func _process(delta: float) -> void:
	if _phosphor_trace != null:
		_phosphor_trace.advance(delta)
	_adaptation = VisualAdaptation.advance(_adaptation, _adaptation_target, delta,
		float(_adaptation_settings.get("attack_seconds", 0.7)),
		float(_adaptation_settings.get("recovery_seconds", 3.5)))
	_update_grade(delta)
	_update_wall_lamp()
	if not is_instance_valid(_player):
		return
	var p := _player.global_position
	var body := _player as CharacterBody3D
	var actual_velocity := body.get_real_velocity() if body != null else Vector3.ZERO
	var target := Vector2(actual_velocity.x, actual_velocity.z).limit_length(8.0)
	if is_instance_valid(_local_mist) and _local_mist.visible:
		_tick_local_mist(delta, p, body, target)

	if is_instance_valid(_air_particles) and _air_particles.visible:
		_air_particles.global_position = Vector3(p.x, 1.45, p.z)
		var wake := _air_wake_velocity.lerp(target, 1.0 - exp(-delta * 8.0))
		if wake.length_squared() < 0.0025:
			wake = Vector2.ZERO
		if not wake.is_equal_approx(_air_wake_velocity):
			_air_wake_velocity = wake
			_air_mat.set_shader_parameter("wake_velocity", wake)


func _clear_phosphor_trace() -> void:
	if _phosphor_trace != null:
		_phosphor_trace.clear()
		_phosphor_trace = null


func _exit_tree() -> void:
	_clear_phosphor_trace()
