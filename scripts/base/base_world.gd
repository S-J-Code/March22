class_name BaseWorld extends Node3D
# Поверхностная база March22: кратер с чёрным валом, ХАБ-модуль с растворяющейся крышей,
# шлюз-событие, дорожка огней и ажурная вышка над шахтой бур-лифта.
# Сцена самодостаточна: пол, свет, станки и точка спавна живут здесь
# и удаляются вместе со сценой при спуске в шахту.

var chest: BaseStationsImpl.BaseChest
var ore_sorter: BaseStationsImpl.OreSorterStation
var battery_charger: BaseStationsImpl.BatteryChargerStation
var workbench: BaseStationsImpl.WorkbenchStation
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

var _cradle_light: OmniLight3D

const HUB_SIZE: Vector2 = Vector2(12.0, 11.0)
const HUB_CENTER: Vector3 = Vector3(0.0, 0.0, -2.0)
const DOOR_Z: float = 3.5                       # южная стена ХАБа (HUB_CENTER.z + HUB_SIZE.y/2)
const CRATER_RADIUS: float = 26.0
const GROUND_SIZE: float = 72.0
const TOWER_POS: Vector3 = Vector3(0.0, 0.0, 11.5)
const SPAWN_FALLBACK: Vector3 = Vector3(0.0, 1.0, -6.0)
const BLUEPRINTS_PATH: String = "res://data/base_blueprints.json"

# true — все станки стоят с самого начала (старое поведение базы).
# false — по прогрессии на старте только Хаб, шлюз, сундук, сортировщик и бур-лифт;
# зарядник, генератор O2, верстак и синтезатор пайков игрок строит сам.
const FULL_STARTER_KIT: bool = false

signal player_atmosphere_changed(is_outside: bool)
signal station_spawned(station: BaseStation)


func _ready() -> void:
	_load_blueprints()
	_build_ground()
	_build_crater_rim()
	_build_sun()
	_build_hub()
	_build_airlock()
	_build_stations()
	_build_path_lights()
	_build_tower_and_elevator()
	_build_resurrection_cradle()


func get_spawn_position() -> Vector3:
	var sp := get_node_or_null("SpawnPoint") as Marker3D
	if sp != null:
		return sp.global_position + Vector3(0.0, 1.0, 0.0)
	return SPAWN_FALLBACK


# ─── Окружение ────────────────────────────────────────────────
func _build_ground() -> void:
	# Бесконечный пол на слое 2 — игрок стоит на нём в любом месте кратера.
	var body := StaticBody3D.new()
	body.name = "CraterFloor"
	body.collision_layer = 2  # Floor
	body.collision_mask = 0
	var col := CollisionShape3D.new()
	var wb := WorldBoundaryShape3D.new()
	wb.plane = Plane(Vector3.UP, 0.0)
	col.shape = wb
	body.add_child(col)
	add_child(body)

	var mi := MeshInstance3D.new()
	mi.name = "CraterGround"
	var pm := PlaneMesh.new()
	pm.size = Vector2(GROUND_SIZE, GROUND_SIZE)
	mi.mesh = pm
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/march22_ground.gdshader")
	mi.material_override = mat
	add_child(mi)


func _build_crater_rim() -> void:
	var count: int = 44
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.instance_count = count

	var rock_mesh := BoxMesh.new()
	rock_mesh.size = Vector3(4.2, 4.5, 3.8)
	mm.mesh = rock_mesh

	var rock_mat := StandardMaterial3D.new()
	rock_mat.albedo_color = Color(0.14, 0.14, 0.17)
	rock_mat.roughness = 0.92

	var mmi := MultiMeshInstance3D.new()
	mmi.name = "CraterRim"
	mmi.multimesh = mm
	mmi.material_override = rock_mat
	add_child(mmi)

	# Один StaticBody3D на слое 1 со всеми сегментами вала.
	var rim_body := StaticBody3D.new()
	rim_body.name = "CraterRimCollision"
	rim_body.collision_layer = 1
	rim_body.collision_mask = 0
	add_child(rim_body)

	var rng := RandomNumberGenerator.new()
	rng.seed = 220322  # сид March22
	for i in range(count):
		var angle: float = (TAU / float(count)) * float(i)
		var r: float = CRATER_RADIUS + rng.randf_range(-1.4, 1.4)
		var pos := Vector3(cos(angle) * r, rng.randf_range(1.6, 2.8), sin(angle) * r)
		var rot := Basis.from_euler(Vector3(
			rng.randf_range(-0.22, 0.22),
			angle + rng.randf_range(-0.4, 0.4),
			rng.randf_range(-0.22, 0.22)
		))
		var sc := Vector3(rng.randf_range(0.85, 1.35), rng.randf_range(0.8, 1.45), rng.randf_range(0.85, 1.3))
		mm.set_instance_transform(i, Transform3D(rot.scaled(sc), pos))

		var col := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(4.2, 5.0, 3.6)
		col.shape = box
		col.transform = Transform3D(
			Basis(Vector3.UP, angle),
			Vector3(cos(angle) * (CRATER_RADIUS - 0.5), 2.5, sin(angle) * (CRATER_RADIUS - 0.5))
		)
		rim_body.add_child(col)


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


# ─── Станки ──────────────────────────────────────────────────
func _build_stations() -> void:
	# Стартовый минимум базы: сундук и сортировщик. Остальные станки
	# (зарядник, генератор O2, верстак, синтезатор пайков) строятся игроком
	# через BaseBuildController — см. FULL_STARTER_KIT выше.
	var chest_node := BaseStationsImpl.BaseChest.new()
	chest_node.position = Vector3(-4.0, 0.0, -2.0)
	_register_station(chest_node)

	var sorter := BaseStationsImpl.OreSorterStation.new()
	sorter.position = Vector3(-1.8, 0.0, 2.2)
	_register_station(sorter)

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

	var charger := BaseStationsImpl.BatteryChargerStation.new()
	charger.position = Vector3(1.8, 0.0, 2.2)
	_register_station(charger)

	# Верстак ушёл с оси проёма шлюза — стоит в северо-западном углу ХАБа.
	var bench := BaseStationsImpl.WorkbenchStation.new()
	bench.position = Vector3(-3.4, 0.0, -5.2)
	_register_station(bench)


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

	var dither_mat := ShaderMaterial.new()
	dither_mat.shader = load("res://shaders/base_dither.gdshader")
	dither_mat.set_shader_parameter("albedo_color", Color(0.32, 0.34, 0.38, 1.0))
	dither_mat.set_shader_parameter("roughness_val", 0.6)
	dither_mat.set_shader_parameter("metallic_val", 0.5)
	dither_mat.set_shader_parameter("enable_player_cutout", true)
	dither_mat.set_shader_parameter("cutout_radius", 2.4)

	var truss := Node3D.new()
	truss.name = "OpenworkTower"
	truss.position = TOWER_POS
	add_child(truss)

	var h: float = 5.4
	for sx in [-1.65, 1.65]:
		for sz in [-1.65, 1.65]:
			_add_truss_bar(truss, Vector3(0.14, h, 0.14), Vector3(sx, h * 0.5, sz), dither_mat)

	# Верхняя рама фермы.
	for side in [-1.65, 1.65]:
		_add_truss_bar(truss, Vector3(3.44, 0.14, 0.14), Vector3(0.0, h, side), dither_mat)
		_add_truss_bar(truss, Vector3(0.14, 0.14, 3.44), Vector3(side, h, 0.0), dither_mat)

	# Диагональные раскосы — «ажурность» издалека.
	for sx in [-1.65, 1.65]:
		var diag := MeshInstance3D.new()
		var dm := BoxMesh.new()
		dm.size = Vector3(0.1, 4.0, 0.1)
		diag.mesh = dm
		diag.position = Vector3(sx, h * 0.5, 0.0)
		diag.rotation_degrees = Vector3(28.0, 0.0, 0.0)
		diag.material_override = dither_mat
		truss.add_child(diag)


func _add_truss_bar(parent: Node3D, sz: Vector3, pos: Vector3, mat: Material) -> void:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = sz
	mi.mesh = bm
	mi.position = pos
	mi.material_override = mat
	parent.add_child(mi)


func _build_resurrection_cradle() -> void:
	# Стазис-колыбель Сущности у точки спавна: тусклый био-импульс.
	var cradle := Node3D.new()
	cradle.name = "StasisCradle"
	var spawn := SPAWN_FALLBACK
	var sp := get_node_or_null("SpawnPoint") as Marker3D
	if sp != null:
		spawn = sp.position
	cradle.position = Vector3(spawn.x, 0.0, spawn.z)
	add_child(cradle)

	var base_mi := MeshInstance3D.new()
	var base_mesh := CylinderMesh.new()
	base_mesh.top_radius = 1.15
	base_mesh.bottom_radius = 1.3
	base_mesh.height = 0.22
	base_mi.mesh = base_mesh
	base_mi.position = Vector3(0.0, 0.11, 0.0)
	var base_mat := StandardMaterial3D.new()
	base_mat.albedo_color = Color(0.16, 0.17, 0.20)
	base_mat.metallic = 0.6
	base_mat.roughness = 0.4
	base_mi.material_override = base_mat
	cradle.add_child(base_mi)

	var ring_mi := MeshInstance3D.new()
	var ring_mesh := CylinderMesh.new()
	ring_mesh.top_radius = 0.92
	ring_mesh.bottom_radius = 0.92
	ring_mesh.height = 0.06
	ring_mi.mesh = ring_mesh
	ring_mi.position = Vector3(0.0, 0.24, 0.0)
	var ring_mat := StandardMaterial3D.new()
	ring_mat.albedo_color = Color(0.30, 0.72, 0.85)
	ring_mat.emission_enabled = true
	ring_mat.emission = Color(0.25, 0.70, 0.85)
	ring_mat.emission_energy_multiplier = 1.1
	ring_mi.material_override = ring_mat
	ring_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	cradle.add_child(ring_mi)

	var bed_mi := MeshInstance3D.new()
	var bed_mesh := BoxMesh.new()
	bed_mesh.size = Vector3(1.1, 0.12, 1.9)
	bed_mi.mesh = bed_mesh
	bed_mi.position = Vector3(0.0, 0.3, 0.0)
	bed_mi.material_override = base_mat
	cradle.add_child(bed_mi)

	_cradle_light = OmniLight3D.new()
	_cradle_light.name = "CradleGlow"
	_cradle_light.position = Vector3(0.0, 0.9, 0.0)
	_cradle_light.light_color = Color(0.32, 0.78, 0.92)
	_cradle_light.light_energy = 1.0
	_cradle_light.omni_range = 4.5
	_cradle_light.shadow_enabled = false
	cradle.add_child(_cradle_light)

	# Тусклый «био-импульс»: свет дыхания колыбели.
	var pulse := create_tween().set_loops()
	pulse.tween_property(_cradle_light, "light_energy", 1.5, 1.6).set_trans(Tween.TRANS_SINE)
	pulse.tween_property(_cradle_light, "light_energy", 0.65, 1.9).set_trans(Tween.TRANS_SINE)


# ─── Реестр станков и построек ───────────────────────────────
# Любой станок базы регистрируется здесь: он попадает в built_stations,
# в публичное поле по station_id и в сигнал station_spawned (для UI в main.gd).
func _register_station(st: BaseStation) -> void:
	if st == null:
		return
	add_child(st)
	built_stations.append(st)
	match st.station_id:
		"base_chest":
			chest = st as BaseStationsImpl.BaseChest
		"ore_sorter":
			ore_sorter = st as BaseStationsImpl.OreSorterStation
		"battery_charger":
			battery_charger = st as BaseStationsImpl.BatteryChargerStation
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
			if raw is Dictionary:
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
		"BatteryChargerStation":
			return BaseStationsImpl.BatteryChargerStation.new()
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
