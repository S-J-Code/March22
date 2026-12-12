class_name SurfaceAnomalySpawner extends Node3D
# Фаза 4 «Покрова». Спавнит содержимое строго по активным чанкам
# SurfaceChunkManager.active_radius и выгружает его вместе с чанком:
#  • до 6 типов «Узлов Покрова» (аномалии по секторам 96 м, чистая раскладка
#    в SurfaceAnomalies — здесь только визуал/коллизии/эффекты);
#  • кольцо обломков капсул диггеров-предшественников с логами, лутом и
#    деталями вездехода (слой физики 8: Interactables).
# Экономия света: только эмиссивные материалы, ни одного OmniLight3D.

const GROUND_LAYER: int = 2
const WALL_LAYER: int = 1
const INTERACT_LAYER: int = 8
const PLAYER_LAYER: int = 4

const KIND_CRYSTAL: int = SurfaceAnomalies.Kind.CRYSTAL_SPIRES
const KIND_CHASM: int = SurfaceAnomalies.Kind.ENTITY_CHASM
const KIND_SPORE: int = SurfaceAnomalies.Kind.SPORE_CLOUD
const KIND_ROOTS: int = SurfaceAnomalies.Kind.ROOT_VEINS
const KIND_BONES: int = SurfaceAnomalies.Kind.BONE_ARCHES
const KIND_FIELD: int = SurfaceAnomalies.Kind.MAGNETIC_FIELD

var world_seed: int = 0
var resonance: int = 0
var params: SurfaceTerrain.SurfaceParams = null
var anomaly_cfg: Dictionary = {}
var wreck_cfg: Dictionary = {}
var save_manager: SaveManager = null

var _chunks: Dictionary = {}          # Vector2i -> Node3D
var _wrecks: Array[Dictionary] = []   # детерминированный список, строится один раз
var _last_center := Vector2i(2147483, 2147483)

var _mat_rock: StandardMaterial3D
var _mat_crystal: StandardMaterial3D
var _mat_spore: StandardMaterial3D
var _mat_root: StandardMaterial3D
var _mat_bone: StandardMaterial3D
var _mat_field: StandardMaterial3D
var _mat_burn: StandardMaterial3D
var _mat_metal: StandardMaterial3D
var _mat_amber: StandardMaterial3D
var _mat_particle: StandardMaterial3D


func configure(p_seed: int, p_resonance: int, p_params: SurfaceTerrain.SurfaceParams,
		p_save_manager: SaveManager = null) -> void:
	world_seed = p_seed
	resonance = clampi(p_resonance, 0, 5)
	params = p_params
	save_manager = p_save_manager
	var cfg: Dictionary = SurfaceTerrain.load_cfg()
	var raw_an: Variant = cfg.get("anomalies", {})
	anomaly_cfg = raw_an if raw_an is Dictionary else {}
	var raw_w: Variant = cfg.get("wrecks", {})
	wreck_cfg = raw_w if raw_w is Dictionary else {}
	_build_wreck_layout()


func _ready() -> void:
	_build_materials()


# ─── Активные чанки ──────────────────────────────────────────

func update_around(world_pos: Vector3) -> void:
	if params == null:
		return
	var cs: float = params.chunk_size
	var center := Vector2i(floori(world_pos.x / cs), floori(world_pos.z / cs))
	if center == _last_center:
		return
	_last_center = center

	var ar: int = params.active_radius
	var needed: Dictionary = {}
	for dz in range(-ar, ar + 1):
		for dx in range(-ar, ar + 1):
			needed[Vector2i(center.x + dx, center.y + dz)] = true

	for coord in needed.keys():
		var c: Vector2i = coord
		if not _chunks.has(c):
			_spawn_chunk(c)

	var stale: Array[Vector2i] = []
	for k in _chunks.keys():
		if not needed.has(k):
			stale.append(k as Vector2i)
	for c in stale:
		var root: Node = _chunks[c]
		if root != null and is_instance_valid(root):
			root.queue_free()
		_chunks.erase(c)


func _spawn_chunk(coord: Vector2i) -> void:
	var cs: float = params.chunk_size
	var min_x: float = float(coord.x) * cs
	var min_z: float = float(coord.y) * cs
	var root := Node3D.new()
	root.name = "SurfaceContent_%d_%d" % [coord.x, coord.y]
	add_child(root)
	_spawn_anomalies_in(root, min_x, min_z, cs)
	_spawn_wrecks_in(root, min_x, min_z, cs)
	_chunks[coord] = root


func _spawn_anomalies_in(root: Node3D, min_x: float, min_z: float, cs: float) -> void:
	var sectors: Array[Vector2i] = SurfaceAnomalies.sectors_in_rect(
		min_x, min_z, min_x + cs - 0.001, min_z + cs - 0.001, anomaly_cfg)
	for sector in sectors:
		var a: SurfaceAnomalies.AnomalyParams = SurfaceAnomalies.sample_sector(
			sector, world_seed, resonance, anomaly_cfg)
		if a == null:
			continue
		# Содержимое принадлежит ровно одному чанку — своему центру.
		if a.center.x < min_x or a.center.x >= min_x + cs:
			continue
		if a.center.z < min_z or a.center.z >= min_z + cs:
			continue
		var node: Node3D = _build_anomaly(a)
		if node != null:
			root.add_child(node)


func _spawn_wrecks_in(root: Node3D, min_x: float, min_z: float, cs: float) -> void:
	for w in _wrecks:
		var c: Vector2 = w["center"]
		if c.x < min_x or c.x >= min_x + cs or c.y < min_z or c.y >= min_z + cs:
			continue
		_build_wreck(w, root)


# ─── Детерминированная раскладка обломков ────────────────────

func _build_wreck_layout() -> void:
	_wrecks.clear()
	if wreck_cfg.is_empty():
		return
	var count: int = maxi(int(wreck_cfg.get("capsule_count", 9)), 0)
	if count <= 0:
		return
	var inner: float = float(wreck_cfg.get("ring_inner", 55.0))
	var outer: float = maxf(float(wreck_cfg.get("ring_outer", 165.0)), inner + 1.0)
	var parts_pool: Array = wreck_cfg.get("parts", [])
	var loot_pool: Array = wreck_cfg.get("loot", [])
	var logs: Array = wreck_cfg.get("logs", [])
	var p_min: int = int(wreck_cfg.get("parts_per_wreck_min", 1))
	var p_max: int = int(wreck_cfg.get("parts_per_wreck_max", 2))
	var l_min: int = int(wreck_cfg.get("loot_per_wreck_min", 1))
	var l_max: int = int(wreck_cfg.get("loot_per_wreck_max", 2))

	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed ^ 0x5EED1234

	for i in range(count):
		var entry: Dictionary = {}
		entry["uid"] = "wreck_%02d" % i
		# Кольцо разбито равномерно с джиттером, чтобы обломки не стояли дугой-линейкой.
		var ang: float = (float(i) + rng.randf_range(0.18, 0.82)) / float(count) * TAU + 0.35
		var rad: float = lerpf(inner, outer, rng.randf())
		entry["center"] = Vector2(cos(ang) * rad, sin(ang) * rad)
		entry["yaw"] = rng.randf() * TAU

		var parts: Array = []
		if not parts_pool.is_empty():
			var pn: int = rng.randi_range(p_min, maxi(p_min, p_max))
			for n in range(pn):
				var pid: String = str(parts_pool[rng.randi_range(0, parts_pool.size() - 1)])
				var off_a: float = rng.randf() * TAU
				var off_r: float = rng.randf_range(1.2, 3.4)
				parts.append({
					"uid": "%s_part_%d" % [str(entry["uid"]), n],
					"item": pid,
					"offset": Vector2(cos(off_a) * off_r, sin(off_a) * off_r),
				})
		entry["parts"] = parts

		var loot: Array = []
		if not loot_pool.is_empty():
			var ln: int = rng.randi_range(l_min, maxi(l_min, l_max))
			for n in range(ln):
				var lid: String = str(loot_pool[rng.randi_range(0, loot_pool.size() - 1)])
				var loff: float = rng.randf() * TAU
				var lr: float = rng.randf_range(0.9, 2.6)
				loot.append({
					"uid": "%s_loot_%d" % [str(entry["uid"]), n],
					"item": lid,
					"offset": Vector2(cos(loff) * lr, sin(loff) * lr),
				})
		entry["loot"] = loot

		if not logs.is_empty():
			entry["log"] = logs[i % logs.size()]
			entry["log_uid"] = "%s_log" % str(entry["uid"])
		_wrecks.append(entry)


# ─── Сборка одной аномалии ───────────────────────────────────

func _build_anomaly(a: SurfaceAnomalies.AnomalyParams) -> Node3D:
	var gx: float = a.center.x
	var gz: float = a.center.z
	var gy: float = ground_height(gx, gz)
	var node := Node3D.new()
	node.name = "Anomaly_%s_%d_%d" % [str(SurfaceAnomalies.KIND_LABELS.get(a.kind, "node")), a.sector.x, a.sector.y]
	node.position = Vector3(gx, gy, gz)

	match a.kind:
		KIND_CRYSTAL:
			_build_crystal_spires(node, a)
		KIND_CHASM:
			_build_chasm(node, a)
		KIND_SPORE:
			_build_spore_cloud(node, a)
		KIND_ROOTS:
			_build_root_veins(node, a)
		KIND_BONES:
			_build_bone_arches(node, a)
		KIND_FIELD:
			_build_magnetic_field(node, a)
	return node


func _build_crystal_spires(node: Node3D, a: SurfaceAnomalies.AnomalyParams) -> void:
	var rng := _local_rng(a)
	var footprint: float = clampf(a.radius * 0.35, 4.0, 10.0)
	var count: int = 7 + int(a.strength * 7.0)

	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	var spire := CylinderMesh.new()
	spire.top_radius = 0.02
	spire.bottom_radius = 0.55
	spire.height = 1.0
	spire.radial_segments = 5
	spire.rings = 2
	mm.mesh = spire
	mm.instance_count = count
	for i in range(count):
		var ang: float = rng.randf() * TAU
		var r: float = sqrt(rng.randf()) * footprint
		var h: float = rng.randf_range(1.8, 6.5) * (0.7 + a.strength * 0.5)
		var pos := Vector3(cos(ang) * r, h * 0.5 - 0.3, sin(ang) * r)
		var tilt := Vector3(rng.randf_range(-0.22, 0.22), rng.randf() * TAU, rng.randf_range(-0.22, 0.22))
		var basis := Basis.from_euler(tilt).scaled(Vector3(rng.randf_range(0.7, 1.35), h, rng.randf_range(0.7, 1.35)))
		mm.set_instance_transform(i, Transform3D(basis, pos))
		mm.set_instance_color(i, Color(0.45, 0.78, 1.0).lerp(Color(0.85, 0.42, 1.0), rng.randf()))

	var mmi := MultiMeshInstance3D.new()
	mmi.name = "CrystalCluster"
	mmi.multimesh = mm
	mmi.material_override = _mat_crystal
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.add_child(mmi)

	var body := StaticBody3D.new()
	body.name = "SpireBody"
	body.collision_layer = WALL_LAYER
	body.collision_mask = 0
	var col := CollisionShape3D.new()
	var shape := CylinderShape3D.new()
	shape.radius = footprint * 0.85
	shape.height = 5.0
	col.shape = shape
	col.position.y = 2.4
	body.add_child(col)
	node.add_child(body)


func _build_chasm(node: Node3D, a: SurfaceAnomalies.AnomalyParams) -> void:
	# Сама воронка уже вырезана в height_at(); здесь — дно, пыль и зона урона.
	var bottom_y: float = -a.depth + 1.2
	var zone := AnomalyZone.new()
	zone.name = "ChasmZone"
	zone.kind = KIND_CHASM
	zone.position.y = bottom_y
	zone.effect_radius = maxf(a.radius * 0.32, 3.0)
	var zcol := CollisionShape3D.new()
	var zshape := CylinderShape3D.new()
	zshape.radius = zone.effect_radius
	zshape.height = 4.0
	zcol.shape = zshape
	zone.add_child(zcol)
	node.add_child(zone)

	node.add_child(_make_particles(a.radius * 0.85, 42, Color(0.55, 0.42, 0.34, 0.35),
		Vector3(0, -0.5, 0), a.radius * 0.9, 2.0, 1.0, 2.8))
	# Пылевой вихрь у края воронки — визуальный маркер, без источника света.
	var ring := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = a.radius * 0.92
	torus.outer_radius = a.radius * 1.02
	torus.rings = 24
	torus.ring_segments = 6
	ring.mesh = torus
	ring.material_override = _mat_rock
	ring.position.y = 0.05
	node.add_child(ring)


func _build_spore_cloud(node: Node3D, a: SurfaceAnomalies.AnomalyParams) -> void:
	var radius: float = clampf(a.radius * 0.55, 6.0, 15.0)
	var zone := AnomalyZone.new()
	zone.name = "SporeZone"
	zone.kind = KIND_SPORE
	zone.effect_radius = radius
	zone.position.y = 2.6
	var col := CollisionShape3D.new()
	var shape := CylinderShape3D.new()
	shape.radius = radius
	shape.height = 6.0
	col.shape = shape
	zone.add_child(col)
	node.add_child(zone)

	node.add_child(_make_particles(radius, 64, Color(0.55, 0.85, 0.45, 0.30),
		Vector3(0, 0.12, 0), radius * 0.9, 3.6, 1.6, 4.0))

	var haze := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = radius * 0.95
	sphere.height = radius * 0.9
	sphere.radial_segments = 16
	sphere.rings = 8
	haze.mesh = sphere
	haze.material_override = _mat_spore
	haze.position.y = 2.4
	node.add_child(haze)


func _build_root_veins(node: Node3D, a: SurfaceAnomalies.AnomalyParams) -> void:
	var rng := _local_rng(a)
	var footprint: float = clampf(a.radius * 0.4, 4.0, 11.0)
	var count: int = 8 + int(a.strength * 8.0)

	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	var vein := CylinderMesh.new()
	vein.top_radius = 0.28
	vein.bottom_radius = 0.46
	vein.height = 1.0
	vein.radial_segments = 5
	vein.rings = 1
	mm.mesh = vein
	mm.instance_count = count
	for i in range(count):
		var ang: float = rng.randf() * TAU
		var r: float = sqrt(rng.randf()) * footprint
		var len_v: float = rng.randf_range(1.4, 4.2)
		var pos := Vector3(cos(ang) * r, len_v * 0.35, sin(ang) * r)
		var tilt := Vector3(rng.randf_range(-1.1, 1.1), rng.randf() * TAU, rng.randf_range(-1.1, 1.1))
		var basis := Basis.from_euler(tilt).scaled(Vector3(1.0, len_v, 1.0))
		mm.set_instance_transform(i, Transform3D(basis, pos))
		mm.set_instance_color(i, Color(0.9, 0.2, 0.35).lerp(Color(0.35, 0.05, 0.12), rng.randf()))

	var mmi := MultiMeshInstance3D.new()
	mmi.name = "RootVeins"
	mmi.multimesh = mm
	mmi.material_override = _mat_root
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.add_child(mmi)

	var body := StaticBody3D.new()
	body.name = "RootBody"
	body.collision_layer = WALL_LAYER
	body.collision_mask = 0
	var col := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(footprint * 1.4, 2.6, footprint * 1.4)
	col.shape = shape
	col.position.y = 1.3
	body.add_child(col)
	node.add_child(body)
	# Корневища горят: помечаем группу для огнемёта/взрывов.
	body.add_to_group("burnable_roots")
	node.add_to_group("surface_anomaly")


func _build_bone_arches(node: Node3D, a: SurfaceAnomalies.AnomalyParams) -> void:
	var span: float = clampf(a.radius * 0.55, 6.0, 16.0)
	var height: float = span * 0.55

	var ribs := MultiMesh.new()
	ribs.transform_format = MultiMesh.TRANSFORM_3D
	var seg := CylinderMesh.new()
	seg.top_radius = 0.30
	seg.bottom_radius = 0.42
	seg.height = 1.0
	seg.radial_segments = 6
	ribs.mesh = seg
	var segments: int = 5
	var arch_count: int = 2
	ribs.instance_count = segments * arch_count
	var idx: int = 0
	for arch_i in range(arch_count):
		var lateral: float = (float(arch_i) - 0.5) * span * 0.55
		for s in range(segments):
			var t0: float = float(s) / float(segments)
			var t1: float = float(s + 1) / float(segments)
			var p0 := Vector3(-span * 0.5 + span * t0, sin(t0 * PI) * height, lateral)
			var p1 := Vector3(-span * 0.5 + span * t1, sin(t1 * PI) * height + 0.05, lateral)
			var mid: Vector3 = (p0 + p1) * 0.5
			var dir: Vector3 = (p1 - p0).normalized()
			var basis := Basis(Quaternion(Vector3.UP, dir))
			basis = basis.scaled(Vector3(1.0, 1.0, p0.distance_to(p1) * 1.04))
			ribs.set_instance_transform(idx, Transform3D(basis, mid))
			idx += 1

	var mmi := MultiMeshInstance3D.new()
	mmi.name = "BoneRibs"
	mmi.multimesh = ribs
	mmi.material_override = _mat_bone
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.add_child(mmi)

	# Коллизия только у «ног» арки: под сводом можно пройти.
	for side in [-1.0, 1.0]:
		var body := StaticBody3D.new()
		body.name = "BoneLeg"
		body.collision_layer = WALL_LAYER
		body.collision_mask = 0
		body.position.x = side * span * 0.5
		var col := CollisionShape3D.new()
		var shape := CylinderShape3D.new()
		shape.radius = 0.55
		shape.height = height
		col.shape = shape
		col.position.y = height * 0.5
		body.add_child(col)
		node.add_child(body)


func _build_magnetic_field(node: Node3D, a: SurfaceAnomalies.AnomalyParams) -> void:
	var radius: float = clampf(a.radius * 0.5, 7.0, 16.0)
	var zone := AnomalyZone.new()
	zone.name = "MagneticZone"
	zone.kind = KIND_FIELD
	zone.effect_radius = radius
	zone.position.y = radius * 0.4
	var col := CollisionShape3D.new()
	var shape := SphereShape3D.new()
	shape.radius = radius
	col.shape = shape
	zone.add_child(col)
	node.add_child(zone)

	var pulse := FieldPulse.new()
	pulse.name = "FieldPulse"
	var mi := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = radius * 0.96
	sphere.height = radius * 1.6
	sphere.radial_segments = 20
	sphere.rings = 10
	mi.mesh = sphere
	mi.material_override = _mat_field
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	pulse.add_child(mi)
	pulse.position.y = radius * 0.35
	pulse.mesh_inst = mi
	node.add_child(pulse)

	node.add_child(_make_particles(radius * 0.8, 28, Color(0.55, 0.75, 1.0, 0.22),
		Vector3(0, 0.25, 0), radius, 2.4, 2.0, 3.5))


# ─── Обломки капсул, логи и детали вездехода ──────────────────

func _build_wreck(w: Dictionary, root: Node3D) -> void:
	var uid: String = str(w.get("uid", ""))
	var center: Vector2 = w.get("center", Vector2.ZERO)
	var yaw: float = float(w.get("yaw", 0.0))
	var gy: float = ground_height(center.x, center.y)
	var wreck_root := Node3D.new()
	wreck_root.name = "Wreck_%s" % uid
	wreck_root.position = Vector3(center.x, gy, center.y)
	wreck_root.rotation.y = yaw
	root.add_child(wreck_root)

	# Корпус капсулы: обгоревшие панели + каркас. Один MultiMesh — дёшево.
	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed ^ int(center.x * 13.0 + center.y * 7.0) ^ 0x9A11
	var panels := MultiMesh.new()
	panels.transform_format = MultiMesh.TRANSFORM_3D
	panels.use_colors = true
	var panel := BoxMesh.new()
	panel.size = Vector3(1.0, 0.18, 1.0)
	panels.mesh = panel
	var panel_count: int = 5
	panels.instance_count = panel_count
	for i in range(panel_count):
		var off := Vector3(rng.randf_range(-2.4, 2.4), rng.randf_range(0.05, 0.45), rng.randf_range(-2.4, 2.4))
		var rot := Vector3(rng.randf_range(-0.5, 0.5), rng.randf() * TAU, rng.randf_range(-0.5, 0.5))
		var basis := Basis.from_euler(rot).scaled(Vector3(rng.randf_range(0.9, 2.2), 1.0, rng.randf_range(0.7, 1.8)))
		panels.set_instance_transform(i, Transform3D(basis, off))
		panels.set_instance_color(i, Color(0.16, 0.15, 0.15).lerp(Color(0.34, 0.27, 0.23), rng.randf()))

	var pmmi := MultiMeshInstance3D.new()
	pmmi.name = "BurntPanels"
	pmmi.multimesh = panels
	pmmi.material_override = _mat_burn
	pmmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	wreck_root.add_child(pmmi)

	# Каркас — наклонный цилиндр, «обгоревшая капсула».
	var frame := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = 1.05
	cyl.bottom_radius = 1.35
	cyl.height = 3.4
	cyl.radial_segments = 10
	frame.mesh = cyl
	frame.material_override = _mat_metal
	frame.rotation_degrees = Vector3(72.0, 0.0, 18.0)
	frame.position = Vector3(0.0, 1.0, 0.0)
	frame.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	wreck_root.add_child(frame)

	var body := StaticBody3D.new()
	body.name = "WreckBody"
	body.collision_layer = WALL_LAYER
	body.collision_mask = 0
	var body_col := CollisionShape3D.new()
	var bshape := BoxShape3D.new()
	bshape.size = Vector3(3.2, 1.2, 2.4)
	body_col.shape = bshape
	body_col.position.y = 0.55
	body.add_child(body_col)
	wreck_root.add_child(body)

	# Лог предшественника (слой интерактивности 8).
	var log_data: Variant = w.get("log")
	var log_uid: String = str(w.get("log_uid", ""))
	if log_data is Dictionary and not _is_done("logs", log_uid):
		var log_node := WreckLog.new()
		log_node.name = "Log_%s" % log_uid
		log_node.uid = log_uid
		log_node.saves = save_manager
		log_node.log_title = str((log_data as Dictionary).get("title", "Лог предшественника"))
		var lines_raw: Variant = (log_data as Dictionary).get("lines", [])
		if lines_raw is Array:
			log_node.log_lines.assign(lines_raw)
		log_node.position = Vector3(1.7, 0.0, 0.6)
		wreck_root.add_child(log_node)

	# Детали вездехода.
	var parts: Array = w.get("parts", [])
	for pd in parts:
		if not (pd is Dictionary):
			continue
		var p: Dictionary = pd
		var puid: String = str(p.get("uid", ""))
		if _is_done("loot", puid):
			continue
		var off2: Vector2 = p.get("offset", Vector2.ZERO)
		_spawn_pickup(wreck_root, str(p.get("item", "")), puid,
			Vector3(off2.x, 0.25, off2.y))

	# Ящик с расходниками/рудой.
	var loot: Array = w.get("loot", [])
	for ld in loot:
		if not (ld is Dictionary):
			continue
		var l: Dictionary = ld
		var luid: String = str(l.get("uid", ""))
		if _is_done("loot", luid):
			continue
		var loff2: Vector2 = l.get("offset", Vector2.ZERO)
		_spawn_pickup(wreck_root, str(l.get("item", "")), luid,
			Vector3(loff2.x, 0.3, loff2.y))


func _spawn_pickup(parent: Node3D, item_id: String, uid: String, local_pos: Vector3) -> void:
	var item: ItemData = _make_item(item_id)
	if item == null:
		return
	var pickup := WreckPickup.new()
	pickup.name = "WreckPart_%s" % uid
	pickup.item_data = item
	pickup.count = 1
	pickup.uid = uid
	pickup.saves = save_manager
	pickup.position = local_pos
	parent.add_child(pickup)


func _is_done(category: String, uid: String) -> bool:
	if save_manager == null or uid.is_empty():
		return false
	return save_manager.is_surface_uid_done(category, uid)


func _make_item(item_id: String) -> ItemData:
	if item_id.is_empty():
		return null
	var db: Node = get_node_or_null("/root/GameDB")
	if db != null and db.has_method("make_item_data"):
		return db.call("make_item_data", item_id) as ItemData
	return null


# ─── Общие помощники визуала ─────────────────────────────────

func ground_height(x: float, z: float) -> float:
	if params == null:
		return 0.0
	return SurfaceTerrain.height_at(x, z, params)


func _local_rng(a: SurfaceAnomalies.AnomalyParams) -> RandomNumberGenerator:
	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed ^ int(a.center.x * 131.0 + a.center.z * 977.0) ^ a.kind * 7919
	return rng


func _make_particles(radius: float, amount: int, color: Color, gravity: Vector3,
		spread: float, lifetime: float, size_min: float, size_max: float) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.name = "AnomalyParticles"
	p.amount = amount
	p.lifetime = lifetime
	p.emitting = true
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = maxf(radius, 0.5)
	pm.direction = Vector3(0, 1, 0)
	pm.spread = 25.0
	pm.initial_velocity_min = 0.15
	pm.initial_velocity_max = 0.9
	pm.gravity = gravity
	pm.scale_min = size_min
	pm.scale_max = size_max
	pm.color = color
	pm.angular_velocity_min = -40.0
	pm.angular_velocity_max = 40.0
	p.process_material = pm

	var quad := QuadMesh.new()
	quad.size = Vector2(0.55, 0.55)
	p.draw_pass_1 = quad
	p.material_override = _mat_particle
	p.visibility_aabb = AABB(Vector3(-spread, -3.0, -spread), Vector3(spread * 2.0, 10.0, spread * 2.0))
	p.position.y = 0.6
	return p


func _build_materials() -> void:
	if _mat_rock != null:
		return

	_mat_rock = StandardMaterial3D.new()
	_mat_rock.albedo_color = Color(0.24, 0.21, 0.20)
	_mat_rock.roughness = 0.95

	_mat_crystal = StandardMaterial3D.new()
	_mat_crystal.vertex_color_use_as_albedo = true
	_mat_crystal.roughness = 0.18
	_mat_crystal.metallic = 0.15
	_mat_crystal.emission_enabled = true
	_mat_crystal.emission = Color(0.42, 0.72, 1.0)
	_mat_crystal.emission_energy_multiplier = 1.5

	_mat_spore = StandardMaterial3D.new()
	_mat_spore.albedo_color = Color(0.45, 0.75, 0.40, 0.16)
	_mat_spore.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_mat_spore.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_mat_spore.cull_mode = BaseMaterial3D.CULL_DISABLED
	_mat_spore.emission_enabled = true
	_mat_spore.emission = Color(0.40, 0.72, 0.35)
	_mat_spore.emission_energy_multiplier = 0.55

	_mat_root = StandardMaterial3D.new()
	_mat_root.vertex_color_use_as_albedo = true
	_mat_root.roughness = 0.55
	_mat_root.emission_enabled = true
	_mat_root.emission = Color(0.9, 0.2, 0.35)
	_mat_root.emission_energy_multiplier = 0.55

	_mat_bone = StandardMaterial3D.new()
	_mat_bone.albedo_color = Color(0.78, 0.75, 0.66)
	_mat_bone.roughness = 0.8

	_mat_field = StandardMaterial3D.new()
	_mat_field.albedo_color = Color(0.55, 0.72, 1.0, 0.10)
	_mat_field.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_mat_field.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_mat_field.cull_mode = BaseMaterial3D.CULL_DISABLED
	_mat_field.emission_enabled = true
	_mat_field.emission = Color(0.45, 0.65, 1.0)
	_mat_field.emission_energy_multiplier = 0.7

	_mat_burn = StandardMaterial3D.new()
	_mat_burn.vertex_color_use_as_albedo = true
	_mat_burn.roughness = 0.92

	_mat_metal = StandardMaterial3D.new()
	_mat_metal.albedo_color = Color(0.30, 0.28, 0.27)
	_mat_metal.metallic = 0.45
	_mat_metal.roughness = 0.7

	_mat_amber = StandardMaterial3D.new()
	_mat_amber.albedo_color = Color(0.85, 0.62, 0.22)
	_mat_amber.roughness = 0.45
	_mat_amber.emission_enabled = true
	_mat_amber.emission = Color(1.0, 0.72, 0.25)
	_mat_amber.emission_energy_multiplier = 1.2

	_mat_particle = StandardMaterial3D.new()
	_mat_particle.albedo_color = Color(1, 1, 1, 1)
	_mat_particle.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_mat_particle.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_mat_particle.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	_mat_particle.vertex_color_use_as_albedo = true
	_mat_particle.cull_mode = BaseMaterial3D.CULL_DISABLED


# ─── Логика зон аномалий (Area3D, без узлов-источников света) ──

class AnomalyZone extends Area3D:
	var kind: int = 0
	var effect_radius: float = 5.0
	var _player: PlayerController = null
	var _inside: bool = false
	var _warn_cd: float = 0.0

	func _ready() -> void:
		collision_layer = 0
		collision_mask = 4 # Player
		monitoring = true
		monitorable = false
		# Area3D сама по себе не получает _process (нужен set_process(true)),
		# а эффекты зон живут только на таймере в _process.
		set_process(true)
		body_entered.connect(_on_body_entered)
		body_exited.connect(_on_body_exited)

	func _on_body_entered(body: Node3D) -> void:
		if not (body is PlayerController):
			return
		_player = body as PlayerController
		_inside = true
		if kind == SurfaceAnomalies.Kind.ENTITY_CHASM:
			var surv: SuitSurvivalComponent = _player.survival
			if surv != null and not surv.is_dead:
				surv.take_suit_hit(85.0, true)
				_player.status_message.emit("Провал Сущности: критические повреждения костюма!", 3.0)

	func _on_body_exited(body: Node3D) -> void:
		if body == _player:
			_inside = false
			_player = null

	func _process(delta: float) -> void:
		if not _inside or _player == null or not is_instance_valid(_player):
			return
		var surv: SuitSurvivalComponent = _player.survival
		if surv == null or surv.is_dead:
			return
		_warn_cd = maxf(_warn_cd - delta, 0.0)
		match kind:
			SurfaceAnomalies.Kind.SPORE_CLOUD:
				surv.add_spore_contamination(0.05 * delta)
				if surv.inventory != null:
					surv.inventory.drain_equipped_o2(5.5 * delta)
				if _warn_cd <= 0.0:
					_warn_cd = 4.0
					_player.status_message.emit("Споровое облако: O₂ расходуется быстрее, заражение растёт.", 2.4)
			SurfaceAnomalies.Kind.MAGNETIC_FIELD:
				surv.consume_battery(5.0 * delta)
				if _warn_cd <= 0.0:
					_warn_cd = 5.0
					_player.status_message.emit("Магнитное поле: помехи датчикам, батарея разряжается.", 2.2)


class FieldPulse extends Node3D:
	var mesh_inst: MeshInstance3D
	var _t: float = 0.0

	func _process(delta: float) -> void:
		_t += delta
		rotation.y += delta * 0.28
		if mesh_inst != null and is_instance_valid(mesh_inst):
			var s: float = 1.0 + sin(_t * 1.7) * 0.035
			mesh_inst.scale = Vector3(s, s, s)


class WreckLog extends StaticBody3D:
	var uid: String = ""
	var saves: SaveManager = null
	var log_title: String = "Лог предшественника"
	var log_lines: Array = []
	var interact_range: float = 3.0
	var display_name: String = "Лог предшественника"
	var _read: bool = false
	var _mat: StandardMaterial3D

	func _ready() -> void:
		collision_layer = 8 # Interactables
		collision_mask = 0
		add_to_group("base_stations")

		var col := CollisionShape3D.new()
		var shape := BoxShape3D.new()
		shape.size = Vector3(0.5, 0.34, 0.38)
		col.shape = shape
		col.position.y = 0.22
		add_child(col)

		var mi := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(0.46, 0.28, 0.34)
		mi.mesh = box
		_mat = StandardMaterial3D.new()
		_mat.albedo_color = Color(0.16, 0.17, 0.19)
		_mat.roughness = 0.6
		_mat.emission_enabled = true
		_mat.emission = Color(1.0, 0.72, 0.25)
		_mat.emission_energy_multiplier = 0.9
		mi.material_override = _mat
		mi.position.y = 0.22
		mi.rotation_degrees = Vector3(0, 18, 4)
		add_child(mi)

	func get_hover_title() -> String:
		return "Лог: %s%s" % [log_title, " (прочитан)" if _read else ""]

	func interact(player: PlayerController) -> void:
		if _read:
			player.status_message.emit("Лог уже прочитан: %s" % log_title, 1.6)
			return
		_read = true
		if saves != null and not uid.is_empty():
			saves.mark_surface_uid_done("logs", uid)
		if _mat != null:
			_mat.emission_energy_multiplier = 0.2
		for line in log_lines:
			player.status_message.emit(str(line), 4.0)


class WreckPickup extends WorldPickup:
	var uid: String = ""
	var saves: SaveManager = null

	func try_pickup(inv: InventoryComponent, requested_count: int = -1) -> bool:
		var ok: bool = super.try_pickup(inv, requested_count)
		if ok and saves != null and not uid.is_empty():
			saves.mark_surface_uid_done("loot", uid)
		return ok
