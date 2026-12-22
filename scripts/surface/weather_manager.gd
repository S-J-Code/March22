class_name WeatherManager extends Node3D
# Фаза 5 «Погода и Резонанс»: живой Покров.
# Один источник ветра (global_shader_parameter "wind"), переходы между пресетами
# data/surface.json → weather.presets, гроза с молниями через DirectionalLight3D
# и «Дыхание» Сущности (волна по шейдеру земли + сигнал entity_breath_pulse).
# Точечных OmniLight3D не спавнит принципиально — Forward+ и объёмный туман.

signal weather_changed(state: String)
signal entity_breath_pulse(intensity: float)

const CFG_PATH: String = "res://data/surface.json"
const ENTITY_COLOR: Color = Color(0.90, 0.20, 0.35)
const PICKUP_LAYER: int = 8  # Layer 4: Pickups / Interactables
const SOUND_SPEED: float = 343.0
const BREATH_SHADER_RADIUS: float = 420.0
const BREATH_WAVE_SEC: float = 7.0

# Порядок состояний фиксирован: по нему же считается kind (0..4) для атмосферы.
const STATES: Array[String] = ["CLEAR", "DUST", "ACID_RAIN", "STORM", "SPORE_BLOOM"]

# Запасной конфиг на случай отсутствия/порчи секции weather в JSON.
const DEFAULT_PRESETS: Dictionary = {
	"CLEAR": {"fog": 0.011, "sun": 1.25, "wind_x": 1.5, "wind_z": 0.4, "o2": 1.0, "breach_rate": 0.0, "dust_amount": 180},
	"DUST": {"fog": 0.032, "sun": 0.65, "wind_x": 7.0, "wind_z": 1.8, "o2": 1.3, "breach_rate": 0.0, "dust_amount": 900},
	"ACID_RAIN": {"fog": 0.015, "sun": 0.60, "wind_x": 3.0, "wind_z": 0.9, "o2": 1.1, "breach_rate": 0.02, "dust_amount": 520},
	"STORM": {"fog": 0.020, "sun": 0.45, "wind_x": 6.0, "wind_z": 1.5, "o2": 1.2, "breach_rate": 0.0, "dust_amount": 650},
	"SPORE_BLOOM": {"fog": 0.014, "sun": 0.90, "wind_x": 0.6, "wind_z": 0.2, "o2": 1.6, "breach_rate": 0.0, "dust_amount": 480},
}

var presets: Dictionary = {}
var transition_tau: float = 8.0
var cycle_min_sec: float = 35.0
var cycle_max_sec: float = 75.0
var breath_interval_min_sec: float = 120.0
var breath_interval_max_sec: float = 240.0

var resonance: int = 0
var resonance_level: int = 0
var state: String = "CLEAR"
var sun: DirectionalLight3D = null
var atmosphere: Node = null
var player: Node3D = null
var terrain_params: SurfaceTerrain.SurfaceParams = null
var weather_ground: Node3D = null

# Сглаженные (живые) значения — именно они уходят в атмосферу и костюм.
var cur_fog: float = 0.011
var cur_sun: float = 1.25
var cur_wind: Vector2 = Vector2(1.5, 0.4)
var cur_o2: float = 1.0
var cur_breach: float = 0.0
var cur_dust: float = 180.0

var _rng := RandomNumberGenerator.new()
var _cycle_t: float = 0.0
var _cycle_len: float = 40.0
var _state_key: int = 0
var _breath_t: float = 0.0
var _breath_len: float = 180.0
var _breath_active: float = -1.0
var _bolt_t: float = 0.0
var _bolt_len: float = 6.0
var _flash_tween: Tween = null
var _dust: GPUParticles3D = null
var _dust_proc: ParticleProcessMaterial = null
var _rain: GPUParticles3D = null
var _entity_mat: StandardMaterial3D = null
var _breath_origin: Vector3 = Vector3.ZERO
var _breath_strength: float = 0.0


# ─── Публичный API ───────────────────────────────────────────
func configure(p_resonance: int, p_sun: DirectionalLight3D, p_atmosphere: Node,
		p_player: Node3D, p_params: SurfaceTerrain.SurfaceParams, p_ground: Node3D) -> void:
	resonance = clampi(p_resonance, 0, 5)
	resonance_level = resonance
	sun = p_sun
	atmosphere = p_atmosphere
	player = p_player
	terrain_params = p_params
	weather_ground = p_ground
	_load_cfg()
	_rng.seed = (terrain_params.terrain_seed if terrain_params != null else 1) ^ 0x5EED
	_cycle_len = maxf(cycle_min_sec, _roll_cycle() * (1.0 - 0.22 * float(resonance) / 5.0))
	_breath_len = _roll_breath()
	_bolt_len = _roll_bolt_interval()
	_apply_preset_snap("CLEAR")
	_push_wind()


func set_resonance(value: int) -> void:
	resonance = clampi(value, 0, 5)
	resonance_level = resonance


# Резонанс только что изменился — грозы и «Дыхание» приходят чаще сразу.
func on_resonance_changed(value: int) -> void:
	var before: int = resonance
	set_resonance(value)
	if resonance > before:
		_cycle_t = maxf(_cycle_t, _cycle_len * (1.0 - 0.18 * float(resonance)))
		_bolt_t = minf(_bolt_t, _roll_bolt_interval())
		_breath_len = minf(_breath_len, _roll_breath() * 0.5)
		_breath_t = maxf(_breath_t, _breath_len * 0.6)


func get_o2_mult() -> float:
	return maxf(cur_o2, 0.05)


func get_breach_rate() -> float:
	return maxf(cur_breach, 0.0)


func get_state_kind() -> int:
	return _state_key


func get_state_name() -> String:
	return state


# Чистая математика перехода: тестируется без сцены.
static func lerp_preset(a: Dictionary, b: Dictionary, w: float) -> Dictionary:
	return {
		"fog": lerpf(float(a.get("fog", 0.011)), float(b.get("fog", 0.011)), w),
		"sun": lerpf(float(a.get("sun", 1.25)), float(b.get("sun", 1.25)), w),
		"wind_x": lerpf(float(a.get("wind_x", 1.5)), float(b.get("wind_x", 1.5)), w),
		"wind_z": lerpf(float(a.get("wind_z", 0.4)), float(b.get("wind_z", 0.4)), w),
		"o2": lerpf(float(a.get("o2", 1.0)), float(b.get("o2", 1.0)), w),
		"breach_rate": lerpf(float(a.get("breach_rate", 0.0)), float(b.get("breach_rate", 0.0)), w),
		"dust_amount": lerpf(float(a.get("dust_amount", 180.0)), float(b.get("dust_amount", 180.0)), w),
	}


# Интервал молний: чем выше Резонанс, тем чаще (и от «шторма» к «шторму» злее).
static func bolt_interval_for_resonance(r: int, roll01: float) -> float:
	var base: float = lerpf(11.0, 4.5, clampf(roll01, 0.0, 1.0))
	return base * lerpf(1.0, 0.45, clampf(float(r) / 5.0, 0.0, 1.0))


# ─── Жизненный цикл ──────────────────────────────────────────
func _ready() -> void:
	_build_particles()
	_build_entity_bolt_material()


func _load_cfg() -> void:
	presets = {}
	var cfg: Dictionary = {}
	if FileAccess.file_exists(CFG_PATH):
		var f := FileAccess.open(CFG_PATH, FileAccess.READ)
		if f != null:
			var parsed: Variant = JSON.parse_string(f.get_as_text())
			f.close()
			if parsed is Dictionary:
				cfg = parsed
	var w: Dictionary = {}
	var raw_w: Variant = cfg.get("weather", {})
	if raw_w is Dictionary:
		w = raw_w
	transition_tau = maxf(float(w.get("transition_tau", 8.0)), 0.25)
	cycle_min_sec = maxf(float(w.get("cycle_min_sec", 35.0)), 5.0)
	cycle_max_sec = maxf(float(w.get("cycle_max_sec", 75.0)), cycle_min_sec)
	breath_interval_min_sec = maxf(float(w.get("breath_interval_min_sec", 120.0)), 10.0)
	breath_interval_max_sec = maxf(float(w.get("breath_interval_max_sec", 240.0)), breath_interval_min_sec)
	var raw_presets: Variant = w.get("presets", {})
	for key in STATES:
		var src: Dictionary = {}
		if raw_presets is Dictionary and (raw_presets as Dictionary).has(key) \
				and (raw_presets as Dictionary)[key] is Dictionary:
			src = (raw_presets as Dictionary)[key]
		var dflt: Dictionary = DEFAULT_PRESETS[key]
		var p := {}
		for field in dflt.keys():
			p[field] = float(src.get(field, dflt[field]))
		# Безопасные границы — даже если JSON подсунул что-то странное.
		p["fog"] = clampf(float(p["fog"]), 0.002, 0.12)
		p["sun"] = clampf(float(p["sun"]), 0.0, 4.0)
		p["o2"] = clampf(float(p["o2"]), 0.1, 4.0)
		p["breach_rate"] = clampf(float(p["breach_rate"]), 0.0, 0.25)
		p["wind_x"] = clampf(float(p["wind_x"]), -60.0, 60.0)
		p["wind_z"] = clampf(float(p["wind_z"]), -60.0, 60.0)
		p["dust_amount"] = clampf(float(p["dust_amount"]), 0.0, 4000.0)
		presets[key] = p


func _roll_cycle() -> float:
	var r: int = resonance
	# Резонанс сгущает небо: цикл переключения погоды укорачивается.
	return _rng.randf_range(cycle_min_sec, cycle_max_sec) * (1.0 - 0.30 * float(r) / 5.0)


func _roll_breath() -> float:
	var r: int = resonance
	var base: float = _rng.randf_range(breath_interval_min_sec, breath_interval_max_sec)
	return base * lerpf(1.0, 0.42, float(r) / 5.0)


func _roll_bolt_interval() -> float:
	return bolt_interval_for_resonance(resonance, _rng.randf())


func _apply_preset_snap(state_name: String) -> void:
	state = state_name
	_state_key = STATES.find(state_name)
	if _state_key < 0:
		_state_key = 0
	var p: Dictionary = presets.get(state_name, DEFAULT_PRESETS[state_name])
	cur_fog = float(p.get("fog", 0.011))
	cur_sun = float(p.get("sun", 1.25))
	cur_wind = Vector2(float(p.get("wind_x", 1.5)), float(p.get("wind_z", 0.4)))
	cur_o2 = float(p.get("o2", 1.0))
	cur_breach = float(p.get("breach_rate", 0.0))
	cur_dust = float(p.get("dust_amount", 180.0))
	_apply_dust_visuals()
	weather_changed.emit(state)


func _pick_next_state() -> String:
	var weights: Dictionary = {"CLEAR": 3.0, "DUST": 2.0, "ACID_RAIN": 1.2, "STORM": 0.8, "SPORE_BLOOM": 1.0}
	var r01: float = clampf(float(resonance) / 5.0, 0.0, 1.0)
	weights["STORM"] += 2.2 * r01
	weights["ACID_RAIN"] += 1.0 * r01
	weights["SPORE_BLOOM"] += 0.6 * r01
	weights["CLEAR"] -= 1.6 * r01
	weights.erase(state)
	var total: float = 0.0
	for k in weights.keys():
		total += maxf(float(weights[k]), 0.01)
	var pick: float = _rng.randf() * total
	for k in weights.keys():
		pick -= maxf(float(weights[k]), 0.01)
		if pick <= 0.0:
			return str(k)
	return "CLEAR"


func _process(delta: float) -> void:
	if not is_inside_tree():
		return
	# 1. Цикл погоды.
	_cycle_t += delta
	if _cycle_t >= _cycle_len:
		_cycle_t = 0.0
		_cycle_len = maxf(cycle_min_sec, _roll_cycle())
		var next_state: String = _pick_next_state()
		if next_state != state:
			state = next_state
			_state_key = STATES.find(state)
			if _state_key < 0:
				_state_key = 0
			_bolt_t = minf(_bolt_t, _roll_bolt_interval())
			weather_changed.emit(state)

	# 2. Плавное перетекание параметров.
	var target: Dictionary = presets.get(state, DEFAULT_PRESETS.get(state, DEFAULT_PRESETS["CLEAR"]))
	var k: float = 1.0 - exp(-delta / maxf(transition_tau, 0.25))
	cur_fog = lerpf(cur_fog, float(target.get("fog", 0.011)), k)
	cur_sun = lerpf(cur_sun, float(target.get("sun", 1.25)), k)
	cur_wind = cur_wind.lerp(Vector2(float(target.get("wind_x", 1.5)), float(target.get("wind_z", 0.4))), k)
	cur_o2 = lerpf(cur_o2, float(target.get("o2", 1.0)), k)
	var target_breach := float(target.get("breach_rate", 0.0))
	cur_breach = lerpf(cur_breach, target_breach, k)
	if absf(cur_breach - target_breach) < 0.00001:
		cur_breach = target_breach
	cur_dust = lerpf(cur_dust, float(target.get("dust_amount", 180.0)), k)

	_push_wind()
	if atmosphere != null and is_instance_valid(atmosphere) and atmosphere.has_method("apply_weather_state"):
		atmosphere.call("apply_weather_state", cur_fog, cur_sun, resonance, _state_key)
	_apply_dust_visuals()

	# 3. Гроза.
	if state == "STORM":
		_bolt_t -= delta
		if _bolt_t <= 0.0:
			_bolt_t = _roll_bolt_interval()
			run_lightning_strike()

	# 4. «Дыхание» Сущности.
	_breath_t += delta
	if _breath_active >= 0.0:
		_update_breath_wave(delta)
	elif _breath_t >= _breath_len:
		_breath_t = 0.0
		_breath_len = _roll_breath()
		start_entity_breath()

	_follow_player()


# ─── Ветер ───────────────────────────────────────────────────
func _push_wind() -> void:
	RenderingServer.global_shader_parameter_set("wind", cur_wind)


# ─── Молния ──────────────────────────────────────────────────
func run_lightning_strike() -> Dictionary:
	var player_pos: Vector3 = _player_pos()
	var target: Vector3 = _pick_strike_point(player_pos)
	var r01: float = clampf(float(resonance) / 5.0, 0.0, 1.0)

	# Вспышка солнцем: короткий импульс + быстрый возврат через Tween.
	if sun != null and is_instance_valid(sun):
		if _flash_tween != null and _flash_tween.is_valid():
			_flash_tween.kill()
		sun.light_energy = maxf(cur_sun * 3.4, 2.2)
		_flash_tween = create_tween()
		_flash_tween.tween_property(sun, "light_energy", cur_sun * 1.35, 0.06)
		_flash_tween.tween_property(sun, "light_energy", cur_sun, 0.22)

	_spawn_bolt_visual(target, r01)

	# Гром с задержкой по дистанции.
	var dist: float = player_pos.distance_to(target)
	var delay: float = clampf(dist / SOUND_SPEED, 0.05, 3.5)
	var t := get_tree().create_timer(delay) if get_tree() != null else null
	if t != null:
		t.timeout.connect(func() -> void:
			if SoundManager.instance != null:
				SoundManager.instance.play_2d("dynamite_boom", clampf(-16.0 - dist * 0.004, -24.0, -6.0), 0.05, 120)
		)

	# Редкий фульгурит: светящийся оплавленный образованец у точки удара.
	var fulgurite: bool = _rng.randf() < 0.22 + 0.14 * r01
	if fulgurite:
		_spawn_fulgurite(target)
		signal_event_bolt(target, fulgurite)
	else:
		signal_event_bolt(target, false)
	return {"point": target, "fulgurite": fulgurite}


func signal_event_bolt(_point: Vector3, _fulgurite: bool) -> void:
	pass


func _pick_strike_point(player_pos: Vector3) -> Vector3:
	# Приоритет — ближайший Хрустальный шпиль в радиусе: они притягивают разряды.
	var nearest: Vector3 = Vector3.ZERO
	var found: bool = false
	var best: float = 145.0
	if terrain_params != null:
		var cs: float = maxf(terrain_params.anomaly_cfg.get("sector_size", 96.0), 32.0)
		var sx: int = int(floor(player_pos.x / cs))
		var sz: int = int(floor(player_pos.z / cs))
		for dz in range(-2, 3):
			for dx in range(-2, 3):
				var a: SurfaceAnomalies.AnomalyParams = SurfaceAnomalies.sample_sector(
					Vector2i(sx + dx, sz + dz), terrain_params.terrain_seed,
					resonance, terrain_params.anomaly_cfg)
				if not a.is_valid() or a.kind != SurfaceAnomalies.Kind.CRYSTAL_SPIRES:
					continue
				var d: float = Vector2(a.center.x - player_pos.x, a.center.z - player_pos.z).length()
				if d < best:
					best = d
					nearest = a.center
					found = true
	var point: Vector3
	if found:
		var ang: float = _rng.randf() * TAU
		var rad: float = _rng.randf_range(0.0, maxf(best * 0.25, 2.0))
		point = Vector3(nearest.x + cos(ang) * rad, 0.0, nearest.z + sin(ang) * rad)
	else:
		var ang2: float = _rng.randf() * TAU
		var r: float = _rng.randf_range(18.0, 85.0)
		point = Vector3(player_pos.x + cos(ang2) * r, 0.0, player_pos.z + sin(ang2) * r)
	if terrain_params != null:
		point.y = SurfaceTerrain.height_at(point.x, point.z, terrain_params)
	elif weather_ground != null and weather_ground.has_method("ground_height_at"):
		point.y = float(weather_ground.call("ground_height_at", point.x, point.z))
	return point


func _spawn_bolt_visual(target: Vector3, r01: float) -> void:
	if _entity_mat == null or get_tree() == null:
		return
	var root := Node3D.new()
	root.name = "LightningBolt"
	add_child(root)
	root.global_position = target
	var top_y: float = target.y + 46.0
	var segments: int = 9
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(1.0, 0.86, 0.94, 1.0).lerp(ENTITY_COLOR, r01 * 0.6)
	mat.emission_enabled = true
	mat.emission = mat.albedo_color
	mat.emission_energy_multiplier = 5.0
	mat.no_depth_test = false
	var prev: Vector3 = Vector3(0.0, top_y, 0.0)
	for i in range(1, segments + 1):
		var t: float = float(i) / float(segments)
		var jitter := Vector3(_rng.randf_range(-2.2, 2.2), 0.0, _rng.randf_range(-2.2, 2.2))
		if i == segments:
			jitter = Vector3.ZERO
		var next := Vector3(lerpf(0.0, 0.0, t) + jitter.x, lerpf(top_y, 0.0, t), jitter.z)
		var mi := MeshInstance3D.new()
		var mesh := BoxMesh.new()
		mesh.size = Vector3(0.10, prev.distance_to(next), 0.10)
		mi.mesh = mesh
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(mi)
		mi.global_position = (prev + next) * 0.5 + root.global_position
		mi.look_at(root.global_position + next, Vector3.UP)
		mi.rotate_object_local(Vector3.RIGHT, PI * 0.5)
		prev = next
	# Живёт ~0.12 с, без теней и без света — налицо грубая половина кадра.
	var timer := get_tree().create_timer(0.12)
	timer.timeout.connect(func() -> void:
		if is_instance_valid(root):
			root.queue_free()
	)


func _spawn_fulgurite(at: Vector3) -> void:
	if get_tree() == null:
		return
	var db: Variant = get_tree().root.get_node_or_null("GameDB")
	var item: ItemData = null
	for id in ["flare", "patch_kit", "battery"]:
		if db != null and db.has_method("make_item_data"):
			var cand: Variant = db.call("make_item_data", id)
			if cand != null:
				item = cand as ItemData
				break
	if item == null:
		return
	var pickup := WorldPickup.new()
	pickup.item_data = item
	pickup.count = 1
	pickup.collision_layer = PICKUP_LAYER
	add_child(pickup)
	pickup.global_position = at + Vector3(0.0, 0.6, 0.0)
	# Обгоревший визуал: тёмное стекло + багровое внутреннее свечение.
	var glow := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = Vector3(0.26, 0.42, 0.26)
	glow.mesh = mesh
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.12, 0.08, 0.09, 1.0)
	mat.emission_enabled = true
	mat.emission = ENTITY_COLOR
	mat.emission_energy_multiplier = 0.9
	glow.material_override = mat
	glow.rotation_degrees = Vector3(_rng.randf_range(-20.0, 20.0), _rng.randf() * 360.0, _rng.randf_range(-20.0, 20.0))
	pickup.add_child(glow)


# ─── «Дыхание» Сущности ──────────────────────────────────────
func start_entity_breath() -> void:
	if _breath_active >= 0.0:
		return
	var pos: Vector3 = _player_pos()
	var ang: float = _rng.randf() * TAU
	var dist: float = _rng.randf_range(40.0, 160.0)
	var origin := Vector3(pos.x + cos(ang) * dist, 0.0, pos.z + sin(ang) * dist)
	if terrain_params != null:
		origin.y = SurfaceTerrain.height_at(origin.x, origin.z, terrain_params)
	var strength: float = lerpf(0.45, 1.0, clampf(float(resonance) / 5.0, 0.0, 1.0))
	entity_breath_pulse.emit(strength)
	_breath_active = 0.0
	_set_breath_shader(origin, 0.0, strength)
	# Сам сигнал для соседних систем: звук + короткая проверка костюма.
	if SoundManager.instance != null:
		SoundManager.instance.play_2d("injector_use", -18.0, -0.35, 200)


func _update_breath_wave(delta: float) -> void:
	_breath_active += delta
	var progress: float = _breath_active / BREATH_WAVE_SEC * BREATH_SHADER_RADIUS
	if progress >= BREATH_SHADER_RADIUS:
		_breath_active = -1.0
		if weather_ground != null and weather_ground.has_method("set_breath_state"):
			weather_ground.call("set_breath_state", Vector3.ZERO, 0.0, 0.0, BREATH_SHADER_RADIUS)
		return
	if weather_ground != null and weather_ground.has_method("set_breath_state"):
		weather_ground.call("set_breath_state", _breath_origin, progress, _breath_strength, BREATH_SHADER_RADIUS)



func _set_breath_shader(origin: Vector3, progress: float, strength: float) -> void:
	_breath_origin = origin
	_breath_strength = strength
	if weather_ground != null and weather_ground.has_method("set_breath_state"):
		weather_ground.call("set_breath_state", origin, progress, strength, BREATH_SHADER_RADIUS)


# ─── Частицы погоды ──────────────────────────────────────────
func _build_particles() -> void:
	# Пыль/споры: один эмиттер вокруг игрока, управляется ветром и о2.
	_dust = GPUParticles3D.new()
	_dust.name = "WeatherDust"
	_dust.amount = 180
	_dust.lifetime = 6.0
	_dust.preprocess = 3.0
	_dust.local_coords = false
	_dust.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_dust.visibility_aabb = AABB(Vector3(-26, -6, -26), Vector3(52, 18, 52))
	_dust_proc = ParticleProcessMaterial.new()
	_dust_proc.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	_dust_proc.emission_box_extents = Vector3(22.0, 4.0, 22.0)
	_dust_proc.direction = Vector3(1.0, 0.1, 0.3)
	_dust_proc.spread = 26.0
	_dust_proc.initial_velocity_min = 0.6
	_dust_proc.initial_velocity_max = 2.4
	_dust_proc.gravity = Vector3(0.0, -0.08, 0.0)
	_dust_proc.scale_min = 0.4
	_dust_proc.scale_max = 1.5
	_dust.process_material = _dust_proc
	var dm := BoxMesh.new()
	dm.size = Vector3(0.05, 0.05, 0.05)
	_entity_mat = StandardMaterial3D.new()
	_entity_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_entity_mat.albedo_color = Color(0.72, 0.62, 0.46, 0.55)
	_entity_mat.roughness = 0.85
	dm.material = _entity_mat
	_dust.draw_pass_1 = dm
	add_child(_dust)

	# Дождь кислоты: тонкая вертикальная струя, видна только в ACID_RAIN.
	_rain = GPUParticles3D.new()
	_rain.name = "AcidRain"
	_rain.amount = 260
	_rain.lifetime = 1.1
	_rain.local_coords = false
	_rain.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_rain.visibility_aabb = AABB(Vector3(-20, -1, -20), Vector3(40, 20, 40))
	var rp := ParticleProcessMaterial.new()
	rp.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	rp.emission_box_extents = Vector3(16.0, 0.2, 16.0)
	rp.direction = Vector3(0.0, -1.0, 0.0)
	rp.spread = 4.0
	rp.initial_velocity_min = 16.0
	rp.initial_velocity_max = 22.0
	rp.gravity = Vector3(0.0, -6.0, 0.0)
	_rain.process_material = rp
	var rm := BoxMesh.new()
	rm.size = Vector3(0.015, 0.42, 0.015)
	var rmat := StandardMaterial3D.new()
	rmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	rmat.albedo_color = Color(0.55, 0.85, 0.40, 0.55)
	rmat.emission_enabled = true
	rmat.emission = Color(0.35, 0.85, 0.30)
	rmat.emission_energy_multiplier = 0.5
	rm.material = rmat
	_rain.draw_pass_1 = rm
	_rain.emitting = false
	add_child(_rain)


func _build_entity_bolt_material() -> void:
	if _entity_mat == null:
		_entity_mat = StandardMaterial3D.new()


func _apply_dust_visuals() -> void:
	if _dust == null or _dust_proc == null:
		return
	var amount: int = clampi(int(cur_dust), 0, 2000)
	if _dust.amount != amount:
		_dust.amount = amount
	var wl: float = cur_wind.length()
	_dust_proc.direction = Vector3(cur_wind.x, 0.1, cur_wind.y).normalized() if wl > 0.05 else Vector3(1.0, 0.1, 0.3)
	_dust_proc.initial_velocity_min = 0.3 + wl * 0.35
	_dust_proc.initial_velocity_max = 1.0 + wl * 0.9
	if _entity_mat != null:
		# Споры в воздухе зеленеют, пыль — тёплая, при высоком Резонансе — багровая.
		var kind_col := Color(0.72, 0.62, 0.46)
		if state == "SPORE_BLOOM":
			kind_col = Color(0.62, 0.82, 0.48)
		elif state == "ACID_RAIN":
			kind_col = Color(0.60, 0.72, 0.42)
		elif state == "DUST":
			kind_col = Color(0.80, 0.66, 0.44)
		elif state == "STORM":
			kind_col = Color(0.56, 0.56, 0.62)
		_entity_mat.albedo_color = kind_col.lerp(Color(ENTITY_COLOR.r, ENTITY_COLOR.g, ENTITY_COLOR.b), 0.22 * float(resonance) / 5.0)
		_entity_mat.albedo_color.a = 0.55
	if _rain != null:
		var raining: bool = state == "ACID_RAIN"
		_rain.emitting = raining
		_rain.visible = raining


func _follow_player() -> void:
	var pos: Vector3 = _player_pos()
	if _dust != null:
		_dust.global_position = Vector3(pos.x, pos.y + 4.0, pos.z)
		_dust.visible = DisplayServer.get_name() != "headless"
	if _rain != null and _rain.emitting:
		_rain.global_position = Vector3(pos.x, pos.y + 14.0, pos.z)


func _player_pos() -> Vector3:
	if player != null and is_instance_valid(player):
		return player.global_position
	if terrain_params != null:
		return Vector3(0.0, SurfaceTerrain.height_at(0.0, 0.0, terrain_params), 0.0)
	return global_position


static func states_list() -> Array[String]:
	return STATES