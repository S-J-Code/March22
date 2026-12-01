class_name BaseStationMeshes extends RefCounted
# Процедурные 3D-модели устройств базы под вид сверху (45–55°).
# Все модели ниже 1.35 м, без Label3D и без OmniLight3D (Mobile-инвариант).


static func build(station_id: String, box_size: Vector3, accent_color: Color) -> Dictionary:
	var root := Node3D.new()
	root.name = "StationModel"
	var ind_mat := _emit_mat(accent_color, 1.4)

	match station_id:
		"workbench":
			_build_workbench(root, box_size, ind_mat)
		"base_chest":
			_build_chest(root, box_size, ind_mat)
		"ore_sorter":
			_build_ore_sorter(root, box_size, ind_mat)
		"battery_charger":
			_build_battery_charger(root, box_size, ind_mat)
		"o2_gen":
			_build_o2_gen(root, box_size, ind_mat)
		"ration_fab":
			_build_ration_fab(root, box_size, ind_mat)
		"solar_array":
			_build_solar_array(root, box_size, ind_mat)
		"water_purifier":
			_build_water_purifier(root, box_size, ind_mat)
		_:
			root.free()
			return {}

	return {"root": root, "indicator_mat": ind_mat}


# ── Вспомогательные примитивы ──

static func _mat(col: Color, rough: float = 0.65, metal: float = 0.25) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.roughness = rough
	m.metallic = metal
	return m


static func _emit_mat(col: Color, energy: float = 1.6) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.roughness = 0.22
	m.metallic = 0.05
	m.emission_enabled = true
	m.emission = col
	m.emission_energy_multiplier = energy
	return m


static func _box(p: Node3D, sz: Vector3, pos: Vector3, m: Material, rot: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = sz
	mi.mesh = bm
	mi.material_override = m
	mi.position = pos
	mi.rotation_degrees = rot
	p.add_child(mi)
	return mi


static func _cyl(p: Node3D, rt: float, rb: float, h: float, pos: Vector3, m: Material, rot: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = rt
	cm.bottom_radius = rb
	cm.height = h
	cm.radial_segments = 12
	cm.rings = 1
	mi.mesh = cm
	mi.material_override = m
	mi.position = pos
	mi.rotation_degrees = rot
	p.add_child(mi)
	return mi


# ── 1. Универсальный Верстак (1.8 × 1.2 × 1.1) ──
static func _build_workbench(r: Node3D, sz: Vector3, ind_mat: StandardMaterial3D) -> void:
	var frame := _mat(Color(0.20, 0.22, 0.26), 0.72, 0.45)
	var top := _mat(Color(0.28, 0.34, 0.31), 0.58, 0.30)
	var steel := _mat(Color(0.52, 0.56, 0.62), 0.35, 0.70)
	var cyan_glass := _emit_mat(Color(0.22, 0.78, 0.96), 0.9)
	var w: float = sz.x
	var d: float = sz.z

	# 4 опоры и нижняя полка
	for sx in [-w * 0.43, w * 0.43]:
		for sz_i in [-d * 0.40, d * 0.40]:
			_box(r, Vector3(0.12, 0.82, 0.12), Vector3(sx, 0.41, sz_i), frame)
	_box(r, Vector3(w * 0.88, 0.06, d * 0.80), Vector3(0.0, 0.22, 0.0), frame)

	# Массивная столешница с бортиком
	_box(r, Vector3(w, 0.10, d), Vector3(0.0, 0.86, 0.0), top)
	_box(r, Vector3(w, 0.26, 0.08), Vector3(0.0, 1.02, -d * 0.46), frame)

	# Главный наклонный экран процессов (индикатор состояния)
	_box(r, Vector3(0.68, 0.05, 0.26), Vector3(0.0, 1.16, -d * 0.36), ind_mat, Vector3(28.0, 0.0, 0.0))

	# Слева: 2 гнезда под заправку баллонов O2
	for ox in [-0.62, -0.36]:
		_cyl(r, 0.11, 0.12, 0.08, Vector3(ox, 0.95, 0.06), steel)
		_cyl(r, 0.085, 0.085, 0.22, Vector3(ox, 1.06, 0.06), cyan_glass)

	# Справа: конденсатор росы (колба + трубка) и тиски
	_cyl(r, 0.12, 0.12, 0.34, Vector3(0.58, 1.08, -0.14), cyan_glass)
	_cyl(r, 0.14, 0.14, 0.05, Vector3(0.58, 1.26, -0.14), steel)
	_box(r, Vector3(0.24, 0.12, 0.18), Vector3(0.42, 0.97, 0.26), steel)


# ── 2. Сундук лута (1.4 × 1.0 × 1.0) ──
static func _build_chest(r: Node3D, sz: Vector3, ind_mat: StandardMaterial3D) -> void:
	var hull := _mat(Color(0.38, 0.27, 0.16), 0.72, 0.22)
	var dark := _mat(Color(0.18, 0.19, 0.22), 0.65, 0.50)
	var steel := _mat(Color(0.55, 0.58, 0.62), 0.38, 0.70)

	# Основание и корпус контейнера
	_box(r, Vector3(sz.x, 0.12, sz.z), Vector3(0.0, 0.06, 0.0), dark)
	_box(r, Vector3(sz.x * 0.94, 0.64, sz.z * 0.92), Vector3(0.0, 0.44, 0.0), hull)
	# Крышка с рёбрами жёсткости
	_box(r, Vector3(sz.x * 0.98, 0.16, sz.z * 0.96), Vector3(0.0, 0.84, 0.0), dark)
	for rx in [-0.42, 0.0, 0.42]:
		_box(r, Vector3(0.10, 0.06, sz.z * 0.92), Vector3(rx, 0.94, 0.0), steel)
	# 2 передних замка и верхняя полоса-индикатор
	for lx in [-0.32, 0.32]:
		_box(r, Vector3(0.12, 0.18, 0.06), Vector3(lx, 0.76, sz.z * 0.49), steel)
	_box(r, Vector3(0.56, 0.04, 0.14), Vector3(0.0, 0.96, 0.0), ind_mat)


# ── 3. Рудный сортировщик (1.6 × 1.3 × 1.2) ──
static func _build_ore_sorter(r: Node3D, sz: Vector3, ind_mat: StandardMaterial3D) -> void:
	var body := _mat(Color(0.20, 0.36, 0.42), 0.62, 0.38)
	var dark := _mat(Color(0.16, 0.18, 0.22), 0.72, 0.45)
	var steel := _mat(Color(0.52, 0.56, 0.62), 0.35, 0.72)

	# Станина
	_box(r, Vector3(sz.x, 0.56, sz.z), Vector3(0.0, 0.28, 0.0), dark)
	_box(r, Vector3(sz.x * 0.92, 0.44, sz.z * 0.86), Vector3(0.0, 0.78, 0.0), body)

	# Слева: приёмная воронка-бункер под канистру
	_cyl(r, 0.34, 0.18, 0.32, Vector3(-0.44, 1.14, 0.0), steel)
	# Центр: барабан сепаратора
	_cyl(r, 0.26, 0.26, 0.62, Vector3(0.18, 1.04, -0.05), steel, Vector3(0.0, 0.0, 90.0))
	# Верхняя полоса-индикатор работы
	_box(r, Vector3(0.76, 0.05, 0.16), Vector3(0.20, 1.31, 0.28), ind_mat)


# ── 4. Зарядник аккумуляторов (1.4 × 1.3 × 1.1) ──
static func _build_battery_charger(r: Node3D, sz: Vector3, ind_mat: StandardMaterial3D) -> void:
	var hull := _mat(Color(0.26, 0.24, 0.20), 0.65, 0.40)
	var amber := _mat(Color(0.86, 0.64, 0.14), 0.48, 0.25)
	var steel := _mat(Color(0.50, 0.54, 0.60), 0.35, 0.70)

	_box(r, Vector3(sz.x, 0.88, sz.z), Vector3(0.0, 0.44, 0.0), hull)
	_box(r, Vector3(sz.x * 0.96, 0.08, sz.z * 0.96), Vector3(0.0, 0.92, 0.0), amber)
	# 4 вертикальные ячейки-доки сверху
	for i in range(4):
		var x: float = -0.45 + float(i) * 0.30
		_box(r, Vector3(0.20, 0.24, 0.32), Vector3(x, 1.08, -0.14), steel)
	# Светящаяся шина заряда спереди сверху
	_box(r, Vector3(sz.x * 0.80, 0.06, 0.18), Vector3(0.0, 1.02, 0.26), ind_mat)


# ── 5. Генератор O2 (1.2 × 1.3 × 1.0) ──
static func _build_o2_gen(r: Node3D, sz: Vector3, ind_mat: StandardMaterial3D) -> void:
	var base := _mat(Color(0.18, 0.22, 0.28), 0.70, 0.45)
	var tank := _mat(Color(0.18, 0.50, 0.68), 0.42, 0.35)
	var steel := _mat(Color(0.58, 0.62, 0.68), 0.32, 0.75)

	_box(r, Vector3(sz.x, 0.34, sz.z), Vector3(0.0, 0.17, 0.0), base)
	# 2 крупных ресивера O2
	for sx in [-0.28, 0.28]:
		_cyl(r, 0.22, 0.22, 0.86, Vector3(sx, 0.76, -0.06), tank)
		_cyl(r, 0.10, 0.12, 0.10, Vector3(sx, 1.24, -0.06), steel)
	# Коллектор и индикатор давления сверху
	_box(r, Vector3(0.74, 0.12, 0.22), Vector3(0.0, 1.18, 0.22), base)
	_box(r, Vector3(0.62, 0.05, 0.14), Vector3(0.0, 1.26, 0.22), ind_mat)


# ── 6. Синтезатор пайков и воды (1.4 × 1.25 × 1.0) ──
static func _build_ration_fab(r: Node3D, sz: Vector3, ind_mat: StandardMaterial3D) -> void:
	var hull := _mat(Color(0.22, 0.36, 0.28), 0.60, 0.30)
	var dark := _mat(Color(0.16, 0.18, 0.20), 0.70, 0.40)
	var steel := _mat(Color(0.55, 0.58, 0.62), 0.35, 0.70)

	_box(r, Vector3(sz.x, 0.96, sz.z), Vector3(0.0, 0.48, 0.0), hull)
	# Верхний диспенсер и выходной лоток
	_box(r, Vector3(sz.x * 0.72, 0.22, sz.z * 0.52), Vector3(-0.12, 1.07, -0.14), dark)
	_box(r, Vector3(0.44, 0.08, 0.34), Vector3(0.36, 1.00, 0.22), steel)
	_box(r, Vector3(sz.x * 0.70, 0.05, 0.18), Vector3(-0.12, 1.20, -0.14), ind_mat)


# ── 7. Солнечный массив (2.6 × 0.45 × 1.6) ──
static func _build_solar_array(r: Node3D, sz: Vector3, ind_mat: StandardMaterial3D) -> void:
	var frame := _mat(Color(0.22, 0.24, 0.28), 0.65, 0.55)
	var cell := _mat(Color(0.12, 0.24, 0.48), 0.22, 0.65)

	_box(r, Vector3(sz.x * 0.86, 0.16, sz.z * 0.72), Vector3(0.0, 0.08, 0.0), frame)
	# 2 наклонные фотопанели
	for sx in [-0.62, 0.62]:
		_box(r, Vector3(1.12, 0.06, sz.z * 0.88), Vector3(sx, 0.42, 0.0), cell, Vector3(18.0, 0.0, 0.0))
	_box(r, Vector3(0.46, 0.06, 0.16), Vector3(0.0, 0.22, sz.z * 0.42), ind_mat)


# ── 8. Очиститель воды (1.2 × 1.3 × 1.2) ──
static func _build_water_purifier(r: Node3D, sz: Vector3, ind_mat: StandardMaterial3D) -> void:
	var base := _mat(Color(0.18, 0.24, 0.32), 0.65, 0.40)
	var tank := _emit_mat(Color(0.20, 0.60, 0.92), 0.7)
	_box(r, Vector3(sz.x, 0.36, sz.z), Vector3(0.0, 0.18, 0.0), base)
	_cyl(r, 0.38, 0.38, 0.78, Vector3(0.0, 0.75, 0.0), tank)
	_box(r, Vector3(0.60, 0.05, 0.18), Vector3(0.0, 1.18, 0.0), ind_mat)
