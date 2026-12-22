class_name BaseWorld extends Node3D
# Поверхностная база March22: кратер с чёрным валом, ХАБ-модуль с растворяющейся крышей,
# шлюз-событие, дорожка огней и ажурная вышка над шахтой бур-лифта.
# Сцена самодостаточна: пол, свет, станки и точка спавна живут здесь
# и удаляются вместе со сценой при спуске в шахту.

var chest: BaseStationsImpl.BaseChest
var ore_sorter: BaseStationsImpl.OreSorterStation
var workbench: BaseStationsImpl.WorkbenchStation
var suit_bench: BaseStationsImpl.SuitBenchStation
var elevator_pad: BaseStationsImpl.DrillElevatorPad
var o2_gen: BaseStationsImpl.OxygenGeneratorStation
var ration_fab: BaseStationsImpl.RationFabricatorStation
var water_purifier: BaseStationsImpl.WaterPurifierStation

var hub_module: BaseModule
var airlock: BaseAirlock
var is_player_outside: bool = false

# Постройки игрока (режим строительства): записи для сейва + живые узлы.
var built_entries: Array[Dictionary] = []
var built_modules: Array[BaseModule] = []
var built_stations: Array[BaseStation] = []
var build_mode_active: bool = false
var _blueprints: Array[Dictionary] = []

var surface_gen: SurfaceGenerator
var resurrection_pod: ResurrectionPod
var perimeter_gate: PerimeterGate = null
var _resonance_spikes: Node3D

const HUB_SIZE: Vector2 = Vector2(12.0, 11.0)
const HUB_CENTER: Vector3 = Vector3(0.0, 0.0, -2.0)
const DOOR_Z: float = 3.5                       # южная стена ХАБа (HUB_CENTER.z + HUB_SIZE.y/2)
const TOWER_POS: Vector3 = Vector3(0.0, 0.0, 11.5)
const TOWER_MODEL: PackedScene = preload("res://assets/models/structures/drill_elevator_tower.glb")
const BASE_DITHER_SHADER: Shader = preload("res://shaders/base_dither.gdshader")
const PERIMETER_GATE_POS: Vector3 = Vector3(0.0, 0.0, 31.5) # Южный край кратера (CENTER.z = 4, CRATER_R = 30)
const SPAWN_FALLBACK: Vector3 = Vector3(0.0, 1.0, -6.0)
const BLUEPRINTS_PATH: String = "res://data/base_blueprints.json"

# true — все станки стоят с самого начала (старое поведение базы).
# false — по прогрессии на старте только Хаб, шлюз, сундук, сортировщик и бур-лифт;
# зарядник, генератор O2, верстак и синтезатор пайков игрок строит сам.
const FULL_STARTER_KIT: bool = false

signal player_atmosphere_changed(is_outside: bool)
signal station_spawned(station: BaseStation)
signal surface_exit_requested(player: Node3D)


func _ready() -> void:
	_load_blueprints()
	_build_surface()
	_build_sun()
	_build_hub()
	_build_airlock()
	_build_perimeter_gate()
	_build_stations()
	_build_path_lights()
	_build_tower_and_elevator()
	_build_resurrection_pod()
	suit_bench = BaseStationsImpl.SuitBenchStation.new()
	suit_bench.position = Vector3(4.1, 0.0, -5.0)
	suit_bench.rotation.y = PI
	_register_station(suit_bench)


func get_spawn_position() -> Vector3:
	if resurrection_pod != null:
		return resurrection_pod.global_position + Vector3(0.0, 0.0, 1.35)
	var sp := get_node_or_null("SpawnPoint") as Marker3D
	if sp != null:
		return sp.global_position + Vector3(0.0, 1.0, 0.0)
	return SPAWN_FALLBACK


# ─── Окружение ────────────────────────────────────────────────
func _build_surface() -> void:
	# Поверхность целиком (16 плиток грунта, вал кратера, скалы, пол слоя 2) — SurfaceGenerator.
	# Чистые площадки: стройплощадка Хаба/шлюза и полоса тропы к вышке.
	var exclusions: Array[Dictionary] = [
		{"rect": Rect2(-14.0, -12.0, 28.0, 14.0)},
		{"rect": Rect2(-4.0, 0.0, 8.0, 16.0)},
		{"rect": Rect2(-5.0, 26.5, 10.0, 7.0)},  # площадка перед Воротами Периметра
	]
	surface_gen = SurfaceGenerator.new()
	surface_gen.name = "Surface"
	add_child(surface_gen)
	surface_gen.build(220322, exclusions, 0.0, TOWER_POS)


func apply_resonance(resonance_level: int) -> void:
	# Рубцы Сущности на грунте и багровые шипы коры вокруг бур-лифта.
	var scar_amount: float = clampf(float(resonance_level) / 5.0, 0.0, 1.0)
	if surface_gen:
		surface_gen.set_scar_amount(scar_amount)
	if _resonance_spikes:
		_resonance_spikes.queue_free()
	_resonance_spikes = Node3D.new()
	_resonance_spikes.name = "ResonanceSpikes"
	add_child(_resonance_spikes)
	var spike_mat := BaseGfx.solid_mat(Color(0.9, 0.2, 0.35), 0.5, 0.1, Color(0.9, 0.2, 0.35), 1.2)
	var rng := RandomNumberGenerator.new()
	rng.seed = 220322 + resonance_level
	for i in range(resonance_level * 2):
		var a: float = rng.randf() * TAU
		var d: float = rng.randf_range(3.0, 7.0)
		var pos := Vector3(TOWER_POS.x + cos(a) * d, 0.0, TOWER_POS.z + sin(a) * d)
		var h: float = rng.randf_range(1.2, 2.4)
		var mi := BaseGfx.add_cyl(_resonance_spikes, 0.04, h, Vector3(pos.x, h * 0.5, pos.z), spike_mat, false, Vector3(rng.randf_range(-14.0, 14.0), 0.0, rng.randf_range(-14.0, 14.0)), 0.0)
		mi.name = "Spike_%d" % i


func play_energy_drain() -> void:
	# Кокон тянет энергию станции при воскрешении: 3 просадки света ~1.8 c.
	var lights: Array[OmniLight3D] = []
	_collect_omni_lights(self, lights)
	if lights.is_empty():
		return
	var base: Array[float] = []
	for l in lights:
		base.append(l.light_energy)
	var tw := create_tween()
	for _k in range(3):
		tw.tween_method(func(t: float) -> void:
			for i in range(lights.size()):
				if is_instance_valid(lights[i]):
					lights[i].light_energy = base[i] * (1.0 - 0.85 * t)
		, 0.0, 1.0, 0.12)
		tw.tween_method(func(t: float) -> void:
			for i in range(lights.size()):
				if is_instance_valid(lights[i]):
					lights[i].light_energy = base[i] * (0.15 + 0.85 * t)
		, 0.0, 1.0, 0.18)
	tw.tween_callback(func() -> void:
		for i in range(lights.size()):
			if is_instance_valid(lights[i]):
				lights[i].light_energy = base[i])


func _collect_omni_lights(node: Node, out: Array[OmniLight3D]) -> void:
	for c in node.get_children():
		if c is OmniLight3D:
			out.append(c)
		_collect_omni_lights(c, out)


func _build_sun() -> void:
	# Одно низкое холодное светило March22: 20° над горизонтом, 1 каскад теней.
	var sun := DirectionalLight3D.new()
	sun.name = "March22Sun"
	sun.light_color = Color(0.68, 0.80, 0.96)
	sun.light_energy = 1.45
	sun.rotation_degrees = Vector3(-20.0, 38.0, 0.0)
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
	sun.directional_shadow_max_distance = 45.0
	add_child(sun)


# ─── ХАБ и шлюз ──────────────────────────────────────────────
func _build_hub() -> void:
	hub_module = BaseModule.new()
	hub_module.name = "HubModule"
	hub_module.position = HUB_CENTER
	hub_module.module_size = HUB_SIZE
	hub_module.wall_height = 2.9
	hub_module.open_south = true
	hub_module.door_width = 2.4
	hub_module.accent_color = Color(0.25, 0.85, 1.0)  # жилой хаб / O2
	hub_module.player_occupancy_changed.connect(_on_hub_occupancy_changed)
	add_child(hub_module)


func _build_airlock() -> void:
	airlock = BaseAirlock.new()
	airlock.name = "MainAirlock"
	airlock.position = Vector3(0.0, 0.0, DOOR_Z + 0.65)
	airlock.inside_offset = -2.05
	airlock.outside_offset = 2.10
	airlock.airlock_cycle_completed.connect(_on_airlock_cycled)
	add_child(airlock)


func _on_hub_occupancy_changed(_module: BaseModule, inside: bool) -> void:
	_set_player_outside(not inside)


func _on_airlock_cycled(_player: Node3D, went_outside: bool) -> void:
	_set_player_outside(went_outside)


func _set_player_outside(outside: bool) -> void:
	if outside == is_player_outside:
		return
	is_player_outside = outside
	player_atmosphere_changed.emit(outside)


# ─── Ворота Периметра ────────────────────────────────────────
func _build_perimeter_gate() -> void:
	# Единственный наземный выход из кратера: в южном валу, за вышкой бур-лифта.
	perimeter_gate = PerimeterGate.new()
	perimeter_gate.name = "PerimeterGate"
	perimeter_gate.leads_to_surface = true
	perimeter_gate.position = PERIMETER_GATE_POS
	perimeter_gate.gate_transition_requested.connect(func(_to_surf: bool, p: Node3D) -> void:
		surface_exit_requested.emit(p)
	)
	add_child(perimeter_gate)


func get_perimeter_spawn_position() -> Vector3:
	return PERIMETER_GATE_POS + Vector3(0.0, 1.0, -3.2) # Внутри двора перед воротами (капсула 1.6: центр на 1.0)


# ─── Станки ──────────────────────────────────────────────────
func _build_stations() -> void:
	# Стартовый минимум базы: сундук, сортировщик и верстак. Остальные станки
	# (зарядник, генератор O2, синтезатор пайков) строятся игроком
	# через BaseBuildController — см. FULL_STARTER_KIT выше.
	var chest_node := BaseStationsImpl.BaseChest.new()
	chest_node.position = Vector3(-4.0, 0.0, -2.0)
	_register_station(chest_node)

	var sorter := BaseStationsImpl.OreSorterStation.new()
	sorter.position = Vector3(-1.8, 0.0, 2.2)
	_register_station(sorter)

	# Верстак — в стартовом Хабе, северо-западный угол (вне оси проёма шлюза
	# и в стороне от точек установки, которые занимают тесты и игрок).
	var bench := BaseStationsImpl.WorkbenchStation.new()
	bench.position = Vector3(-4.6, 0.0, -4.4)
	_register_station(bench)

	if not FULL_STARTER_KIT:
		return

	var o2_node := BaseStationsImpl.OxygenGeneratorStation.new()
	o2_node.position = Vector3(-4.0, 0.0, 1.0)
	_register_station(o2_node)

	var fab := BaseStationsImpl.RationFabricatorStation.new()
	fab.position = Vector3(4.0, 0.0, -2.0)
	_register_station(fab)

	var purifier := BaseStationsImpl.WaterPurifierStation.new()
	purifier.position = Vector3(4.0, 0.0, 1.0)
	_register_station(purifier)



# ─── Дорожка огней и ажурная вышка ───────────────────────────
func _build_path_lights() -> void:
	var pairs: int = 5
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.instance_count = pairs * 2
	var bm := BoxMesh.new()
	bm.size = Vector3(0.18, 0.08, 0.45)
	mm.mesh = bm

	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(1.0, 0.72, 0.22)
	mat.emission_enabled = true
	mat.emission = Color(1.0, 0.68, 0.18)
	mat.emission_energy_multiplier = 2.6

	var mmi := MultiMeshInstance3D.new()
	mmi.name = "PathLights"
	mmi.multimesh = mm
	mmi.material_override = mat
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mmi)

	var idx: int = 0
	for i in range(pairs):
		var z: float = 5.4 + float(i) * 0.9
		for sx in [-1.15, 1.15]:
			mm.set_instance_transform(idx, Transform3D(Basis.IDENTITY, Vector3(sx, 0.04, z)))
			idx += 1


func _build_tower_and_elevator() -> void:
	# Площадка бур-лифта стоит под вышкой на проколе вглубь March22.
	elevator_pad = BaseStationsImpl.DrillElevatorPad.new()
	elevator_pad.position = TOWER_POS
	_register_station(elevator_pad)

	var tower := TOWER_MODEL.instantiate() as Node3D
	tower.name = "OpenworkTower"
	tower.position = TOWER_POS
	_apply_tower_cutout(tower)
	add_child(tower)


func _apply_tower_cutout(tower: Node3D) -> void:
	# Оставляем цвета и свечение GLB, применяя вырезание фермы перед игроком.
	for child in tower.get_children():
		var part := child as MeshInstance3D
		if part == null or part.mesh == null:
			continue
		for surface in range(part.mesh.get_surface_count()):
			var source := part.mesh.surface_get_material(surface) as StandardMaterial3D
			if source == null:
				continue
			var material := ShaderMaterial.new()
			material.shader = BASE_DITHER_SHADER
			material.set_shader_parameter("albedo_color", source.albedo_color)
			material.set_shader_parameter("roughness_val", source.roughness)
			material.set_shader_parameter("metallic_val", source.metallic)
			material.set_shader_parameter("cutout_radius", 2.4)
			if source.emission_enabled:
				material.set_shader_parameter("emission_color", source.emission)
				material.set_shader_parameter("emission_energy", source.emission_energy_multiplier)
			part.set_surface_override_material(surface, material)


func _build_resurrection_pod() -> void:
	# «Кокон» (аварийное СЖО) у точки спавна — заменяет прежнюю StasisCradle.
	resurrection_pod = ResurrectionPod.new()
	resurrection_pod.name = "ResurrectionPod"
	var spawn := SPAWN_FALLBACK
	var sp := get_node_or_null("SpawnPoint") as Marker3D
	if sp != null:
		spawn = sp.position
	resurrection_pod.position = Vector3(spawn.x, 0.0, spawn.z)
	add_child(resurrection_pod)


# ─── Реестр станков и построек ───────────────────────────────
# Любой станок базы регистрируется здесь: он попадает в built_stations,
# в публичное поле по station_id и в сигнал station_spawned (для UI в main.gd).
func _register_station(st: BaseStation) -> void:
	if st == null:
		return
	add_child(st)
	if st == suit_bench:
		st.network_station_key = "suit_bench:0"
	else:
		var index := built_stations.size() - int(suit_bench != null and built_stations.has(suit_bench))
		st.network_station_key = "%s:%d" % [st.station_id, index]
	built_stations.append(st)
	match st.station_id:
		"base_chest":
			var chest_station := st as BaseStationsImpl.BaseChest
			# The starter chest is the common resource and network chest in every mode.
			if chest == null:
				chest = chest_station
			chest_station.is_primary_chest = chest_station == chest
		"ore_sorter":
			ore_sorter = st as BaseStationsImpl.OreSorterStation
		"workbench":
			workbench = st as BaseStationsImpl.WorkbenchStation
		"o2_gen":
			o2_gen = st as BaseStationsImpl.OxygenGeneratorStation
		"ration_fab":
			ration_fab = st as BaseStationsImpl.RationFabricatorStation
		"water_purifier":
			water_purifier = st as BaseStationsImpl.WaterPurifierStation
		"drill_elevator":
			elevator_pad = st as BaseStationsImpl.DrillElevatorPad
	station_spawned.emit(st)


func get_all_stations() -> Array[BaseStation]:
	return built_stations


func get_all_modules() -> Array[BaseModule]:
	var out: Array[BaseModule] = []
	if hub_module != null:
		out.append(hub_module)
	for m in built_modules:
		if m != null and is_instance_valid(m):
			out.append(m)
	return out


func _load_blueprints() -> void:
	_blueprints.clear()
	var f := FileAccess.open(BLUEPRINTS_PATH, FileAccess.READ)
	if f == null:
		push_error("BaseWorld: не найден %s" % BLUEPRINTS_PATH)
		return
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	if parsed is Dictionary:
		for raw in (parsed as Dictionary).get("blueprints", []):
			if raw is Dictionary and bool(raw.get("enabled", true)):
				_blueprints.append(raw)


func get_blueprints() -> Array[Dictionary]:
	return _blueprints


func get_blueprint(bp_id: String) -> Dictionary:
	for bp in _blueprints:
		if str(bp.get("id", "")) == bp_id:
			return bp
	return {}


func _make_station_by_class(class_name_str: String) -> BaseStation:
	match class_name_str:
		"OxygenGeneratorStation":
			return BaseStationsImpl.OxygenGeneratorStation.new()
		"WorkbenchStation":
			return BaseStationsImpl.WorkbenchStation.new()
		"RationFabricatorStation":
			return BaseStationsImpl.RationFabricatorStation.new()
		"BaseChest":
			return BaseStationsImpl.BaseChest.new()
		"SolarArrayStation":
			return BaseStationsImpl.SolarArrayStation.new()
	return null


# Ставит постройку по записи сейва/чертежа. Возвращает созданный узел (или null).
func spawn_built_entry(entry: Dictionary) -> Node3D:
	var bp: Dictionary = get_blueprint(str(entry.get("bp_id", "")))
	if bp.is_empty():
		push_warning("BaseWorld: неизвестный чертёж %s" % str(entry.get("bp_id", "")))
		return null
	var pos := Vector3(float(entry.get("x", 0.0)), 0.0, float(entry.get("z", 0.0)))
	var rot_steps: int = int(entry.get("rot_steps", 0))
	var placement: String = str(bp.get("placement", "indoor"))

	if placement == "module":
		var fp: Array = bp.get("footprint", [6, 6])
		var mod := BaseModule.new()
		mod.module_size = Vector2(float(fp[0]), float(fp[1]))
		mod.accent_color = Color(str(bp.get("accent_color", "#48e078")))
		mod.position = pos
		mod.rotation_degrees.y = 90.0 * float(rot_steps)
		add_child(mod)
		built_modules.append(mod)
		if build_mode_active:
			mod.set_build_mode_reveal(true)
		built_entries.append(entry.duplicate(true))
		return mod

	var st: BaseStation = _make_station_by_class(str(bp.get("station_class", "")))
	if st == null:
		push_warning("BaseWorld: чертёж %s без класса станка" % str(bp.get("id", "")))
		return null
	st.position = pos
	st.rotation_degrees.y = 90.0 * float(rot_steps)
	_register_station(st)
	built_entries.append(entry.duplicate(true))
	return st


# Принудительно раскрыть/закрыть крыши всех модулей (режим строительства).
func set_modules_build_reveal(reveal: bool) -> void:
	build_mode_active = reveal
	for m in get_all_modules():
		m.set_build_mode_reveal(reveal)
