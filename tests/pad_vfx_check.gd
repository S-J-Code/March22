
extends Node
# Проверка визуала бур-лифта (индустриальная площадка + стартовый свет) и
# эффекта всасывания породы дезинфикатором-пылесосом.
# Запуск: godot --headless --path <proj> res://tests/pad_vfx_check.tscn

var checks: int = 0
var fails: int = 0

var _pad_mine: MineReturnPad = null
var _pad_base: BaseStationsImpl.DrillElevatorPad = null
var _rig: PlayerModelRig = null
var _vfx: DisintegratorVFX = null
var _player: PlayerController = null

var _stage: int = 0


func ck(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  OK   ", label)
	else:
		fails += 1
		print("  FAIL ", label)


func _ready() -> void:
	print("── Бур-лифт: визуал и свет + всасывание породы ──")
	_pad_mine = MineReturnPad.new()
	_pad_mine.name = "TestMinePad"
	add_child(_pad_mine)

	_pad_base = BaseStationsImpl.DrillElevatorPad.new()
	_pad_base.name = "TestBasePad"
	add_child(_pad_base)

	_rig = PlayerModelRig.new()
	_rig.name = "TestRig"
	add_child(_rig)

	_vfx = DisintegratorVFX.new()
	_vfx.name = "TestVfx"
	add_child(_vfx)

	_player = (load("res://scenes/player.tscn") as PackedScene).instantiate() as PlayerController
	_player.name = "TestPlayer"
	add_child(_player)

	_stage = 1


func _physics_process(_delta: float) -> void:
	if _stage == 1:
		_stage = 2
		_pad_checks(_pad_mine, "шахтная площадка", true)
		_pad_checks(_pad_base, "площадка на базе", false)
		_rig_checks()
		_vfx_checks()
		_player_checks()
		print("")
		print("RESULT checks=%d fails=%d" % [checks, fails])
		get_tree().quit(1 if fails else 0)


func _find_light(pad: Node3D, light_name: String) -> OmniLight3D:
	return pad.find_child(light_name, true, false) as OmniLight3D


func _pad_checks(pad: Node3D, what: String, in_mine: bool) -> void:
	var vis := pad.find_child("PadVisuals", true, false) as ElevatorPadVisuals
	ck(vis != null, "%s: есть процедурная модель площадки" % what)
	if vis == null:
		return
	if in_mine:
		vis.set_mine_visibility(1.0)
		vis.advance_mine_visibility(0.25)

	var light := _find_light(pad, "ElevatorLight")
	ck(light != null, "%s: над площадкой горит прожектор ElevatorLight" % what)
	if light != null:
		ck(light.omni_range >= 10.0, "%s: радиус света %.1f м (>= 10)" % [what, light.omni_range])
		var cfg: Dictionary = GameDB.get_world_global().get("mine_visibility", {})
		ck(light.shadow_enabled == (in_mine and bool(cfg.get("lift_shadows", true))), "%s: тени соответствуют настройкам шахты" % what)
		ck(light.light_energy > 0.0 and light.visible, "%s: прожектор включён (энергия %.1f)" % [what, light.light_energy])
		ck(light.global_position.y > 1.5, "%s: прожектор поднят над платформой (y=%.2f)" % [what, light.global_position.y])

	var rim := _find_light(pad, "ElevatorRimLight")
	ck(rim != null and not rim.shadow_enabled, "%s: есть мягкая подсветка люка без теней" % what)

	ck(vis._beacons.size() == 4, "%s: 4 угловых маячка" % what)
	ck(vis._ring_mat != null and vis._ring_mat.emission_enabled, "%s: кольцо люка светится" % what)

	var expect: Color = Color(0.25, 0.85, 1.0) if in_mine else Color(1.0, 0.72, 0.18)
	ck(vis._ring_mat.albedo_color.is_equal_approx(expect),
		"%s: цвет кольца соответствует месту (%s)" % [what, str(vis._ring_mat.albedo_color)])

	# Маячки должны мигать
	if vis._beacons.size() > 0:
		var before: float = vis._beacons[0].emission_energy_multiplier
		var changed: bool = false
		for i in range(40):
			vis._process(0.05)
			if absf(vis._beacons[0].emission_energy_multiplier - before) > 0.2:
				changed = true
		ck(changed, "%s: маячки мигают" % what)

	# Платформа стоит на коллизии, а не висит в воздухе
	ck(vis.position.y >= 0.0 and vis.position.y < 0.3, "%s: модель посажена на коллизию (y=%.2f)" % [what, vis.position.y])


func _rig_checks() -> void:
	var nozzle := _rig.find_child("DrillNozzlePoint", true, false) as Marker3D
	ck(nozzle != null, "в модели бура есть точка сопла DrillNozzlePoint")
	var npos: Vector3 = _rig.get_drill_nozzle_world_pos()
	ck(npos.distance_to(_rig.global_position) > 0.2, "сопло бура в стороне от опоры модели (%.2f м)" % npos.distance_to(_rig.global_position))
	ck(npos.distance_to(_rig.get_flamer_muzzle_world_pos()) > 0.02, "сопло бура и сопло огнемёта разнесены")
	_rig.set_equipped_tool(PlayerModelRig.EquippedTool.DRILL)
	ck(_rig._drill_node.visible and nozzle.visible, "при буре в руках сопло активно")


func _vfx_checks() -> void:
	# Пока бурения нет — ни конуса, ни света, ни осколков
	_vfx.set_suction_state(false, Vector3.ZERO, Vector3.ZERO)
	_vfx._process(0.05)
	ck(not _vfx._field.visible and not _vfx._impact_light.visible, "без бурения конус тяги и свет выключены")
	ck(not _vfx._mm_inst.visible, "без бурения осколки скрыты")

	# Включаем всасывание: сопло -> стена в 1.5 м
	var nozzle := Vector3(0.0, 0.8, 0.0)
	var wall := Vector3(0.0, 0.8, -1.5)
	_vfx.set_suction_state(true, nozzle, wall, OreCatalog.ORE_DEFS[ChunkData.MaterialType.ORE_LUMIT]["color"], true)
	for i in range(8):
		_vfx._process(0.05)

	ck(_vfx._field.visible, "при бурении виден конус вакуумной тяги")
	ck(_vfx._impact_light.visible, "при бурении горит свет дезинтеграции")
	# Свет ставится на 0.22 м перед стеной, чтобы не просвечивать породу.
	var light_to_wall: float = _vfx._impact_light.global_position.distance_to(wall)
	var light_to_nozzle: float = _vfx._impact_light.global_position.distance_to(nozzle)
	ck(light_to_wall < 1.0 and light_to_wall < light_to_nozzle,
		"свет стоит перед стеной, ближе к контакту (%.2f м до стены)" % light_to_wall)
	ck(_vfx._mm_inst.visible, "осколки породы втягиваются в сопло")
	ck(_vfx._impact_light.light_color.b > _vfx._impact_light.light_color.r, "свет подкрашен цветом руды")

	var cone := _vfx._field.mesh as CylinderMesh
	ck(cone != null and cone.top_radius < cone.bottom_radius, "конус сужается к соплу (%.2f -> %.2f)" % [cone.top_radius, cone.bottom_radius])
	# Локальная ось Y конуса растянута на дистанцию сопло-стена; пульсация применяется к кольцу контакта.
	var beam_axis_len: float = _vfx._field.global_transform.basis.y.length()
	ck(is_equal_approx(beam_axis_len, 1.5),
		"конус растянут по дистанции до стены (%.2f м)" % beam_axis_len)
	var beam_origin: Vector3 = _vfx._field.global_transform.origin
	ck(beam_origin.distance_to((nozzle + wall) * 0.5) < 0.01, "конус посажен на середину между соплом и стеной")

	# Частицы рождаются у стены и летят ОТ неё в сопло
	var alive: int = 0
	var in_corridor: bool = true
	for i in range(DisintegratorVFX.MAX_PARTICLES):
		if _vfx._life[i] > 0.0:
			alive += 1
			if _vfx._start_pos[i].distance_to(wall) > 1.1:
				in_corridor = false
	ck(alive > 0, "осколки породы рождаются у стены (%d активных)" % alive)
	ck(in_corridor, "точки рождения осколков лежат у стены, а не у сопла")
	ck(_vfx._max_life.size() == DisintegratorVFX.MAX_PARTICLES and _vfx._spiral_amp.size() == DisintegratorVFX.MAX_PARTICLES,
		"буферы осколков рассчитаны на %d частиц" % DisintegratorVFX.MAX_PARTICLES)

	# Выключаем
	_vfx.set_suction_state(false, Vector3.ZERO, Vector3.ZERO)
	_vfx._process(0.05)
	ck(not _vfx._field.visible and not _vfx._impact_light.visible, "после бурения конус и свет гаснут")
	_vfx._process(0.5)
	ck(not _vfx._mm_inst.visible, "осколки догорают и скрываются")

	# Цвет осколков: руда ярче базового камня
	_vfx.set_suction_state(true, nozzle, wall, Color(0.5, 0.5, 0.5), true)
	for i in range(10):
		_vfx._process(0.02)
	var color_ok: bool = true
	var brighter_ok: bool = true
	for i in range(DisintegratorVFX.MAX_PARTICLES):
		if _vfx._life[i] > 0.0:
			if _vfx._colors[i].a <= 0.0:
				color_ok = false
			if _vfx._colors[i].v <= 0.5:
				brighter_ok = false
	ck(color_ok, "у всех живых осколков задан цвет")
	ck(brighter_ok, "осколки руды подсвечены ярче базового камня")

	# Порода (is_ore = false) даёт тёмные/светлые вариации камня, без подсветки
	_vfx.set_suction_state(true, nozzle, wall, Color(0.5, 0.5, 0.5), false)
	for i in range(6):
		_vfx._process(0.02)
	var rock_variation: bool = false
	for i in range(DisintegratorVFX.MAX_PARTICLES):
		if _vfx._life[i] > 0.0 and not is_equal_approx(_vfx._colors[i].v, 0.5):
			rock_variation = true
	ck(rock_variation, "осколки обычной породы получают вариацию оттенка")

	_vfx.set_suction_state(false, Vector3.ZERO, Vector3.ZERO)
	_vfx._process(0.5)


func _player_checks() -> void:
	ck(_player._disintegrator_vfx != null, "у игрока создан DisintegratorVFX")
	ck(_player._disintegrator_vfx.top_level, "эффект работает в мировых координатах (top_level)")
	ck(not _player._disin_active, "на старте всасывание выключено")
	ck(_player._dig_particles.amount <= 12, "старые искры ослаблены (amount=%d)" % _player._dig_particles.amount)

	var ore_color: Color = _player._dig_chunk_color({ChunkData.MaterialType.ORE_LUMIT: 5.0})
	# Цвет берётся из GameDB (data/ores.json) и лишь при его отсутствии — из OreCatalog.
	var db: Variant = PlayerController._db()
	var od: Dictionary = db.get_ore_by_material(ChunkData.MaterialType.ORE_LUMIT) if db != null else {}
	var expect_ore: Color = Color(str(od["color"])) if od.has("color") else (OreCatalog.ORE_DEFS[ChunkData.MaterialType.ORE_LUMIT]["color"] as Color)
	ck(ore_color.is_equal_approx(expect_ore),
		"цвет осколков руды берётся из GameDB/OreCatalog (%s)" % str(ore_color))
	var rock_color: Color = _player._dig_chunk_color({})
	ck(rock_color.is_equal_approx(Color(0.68, 0.54, 0.38)), "без руды и биома — нейтральный цвет породы (%s)" % str(rock_color))
