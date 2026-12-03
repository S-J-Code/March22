class_name ChunkMesher extends RefCounted
# Чистый Marching Squares -> 3D экструзия рубленых стен + коллизия + кристаллы руды
# + лёгкий декор на полу (камни, пыль, биомные детали) + меш жидкостей.

const ISO_LEVEL: int = ChunkData.ISO_LEVEL
# Ярусы стены (снизу вверх). Первый ярус -0.08..0.24 — скруглённая каменная
# подошва, которая мягко «вырастает» из пола вместо резкого 90°-угла.
const LAYER_Y: PackedFloat32Array = [-0.08, 0.24, 0.72, 1.72, 2.6]
const LAYER_STRENGTH: PackedFloat32Array = [0.06, 0.14, 0.30, 0.28, 0.30]
# Вынос подошвы наружу от плоскости Marching Squares: на полу шире, кверху — нет.
# Направление выноса берётся из поля плотности (см. _edge_outward_dir), поэтому
# в общих вершинах соседних сегментов и на границах чанков оно совпадает.
const LAYER_SKIRT_OUT: PackedFloat32Array = [0.12, 0.04, 0.0, 0.0, 0.0]
# Насколько подошва (layer 0) утоплена под пол — закрывает щель на склонах.
const SOLE_SINK: float = 0.28
# Запас коллизии стены: толщина вдоль нормали (±) и вылет за концы сегмента,
# чтобы на стыках соседних сегментов не оставалось щелей. Вылет не может быть
# больше половины длины сегмента: при PAD > L/2 торцы призмы уезжают за общий
# узел, а вывернутая по cnorm половинка соседа выходит с другой стороны стены.
# Длина сегмента Marching Squares не ограничена снизу (при плотности у порога
# |p2 - p1| доходит до ~0.01 м), поэтому запас подрезается на месте — см.
# _collision_pad().
const COLLISION_HALF_THICK: float = 0.16
const COLLISION_END_PAD_MIN: float = 0.04
const CAP_Y: float = 2.6

const MAX_FLOOR_ROCKS: int = 38
const MAX_FLOOR_DUST: int = 22
const MAX_FLOOR_DETAILS: int = 16

const MAT_COLOR_ROCK: Color = Color(0.42, 0.35, 0.28)
const MAT_COLOR_HARD_ROCK: Color = Color(0.28, 0.31, 0.38)
const MAT_COLOR_ORE_LUMIT: Color = Color(0.10, 0.72, 1.00)
const MAT_COLOR_BEDROCK: Color = Color(0.08, 0.08, 0.10)
const MAT_COLOR_SLAG: Color = Color(0.48, 0.20, 0.10)
const MAT_COLOR_BASALT: Color = Color(0.15, 0.16, 0.20)
const MAT_COLOR_EMPTY: Color = Color(0.3, 0.3, 0.3)
const CAP_COLOR: Color = Color(0.045, 0.048, 0.065)

const SEGMENT_TABLE: Dictionary = {
	0: [],
	1: [[0, 3]],
	2: [[1, 0]],
	3: [[1, 3]],
	4: [[2, 1]],
	5: [[0, 3], [2, 1]],
	6: [[2, 0]],
	7: [[2, 3]],
	8: [[3, 2]],
	9: [[0, 2]],
	10: [[1, 0], [3, 2]],
	11: [[1, 2]],
	12: [[3, 1]],
	13: [[0, 1]],
	14: [[3, 0]],
	15: [],
}

const CAP_TABLE: Dictionary = {
	0: [],
	1: [[0, 0, 1, 0, 1, 3]],
	2: [[1, 0, 0, 1, 1, 1]],
	3: [[0, 0, 0, 1, 1, 1, 1, 3]],
	4: [[1, 1, 0, 2, 1, 2]],
	5: [[0, 0, 1, 0, 1, 3], [1, 1, 0, 2, 1, 2]],
	6: [[1, 0, 0, 1, 0, 2, 1, 2]],
	7: [[0, 0, 0, 1, 0, 2, 1, 2, 1, 3]],
	8: [[1, 2, 0, 3, 1, 3]],
	9: [[0, 0, 1, 0, 1, 2, 0, 3]],
	10: [[1, 0, 0, 1, 1, 1], [1, 2, 0, 3, 1, 3]],
	11: [[0, 0, 0, 1, 1, 1, 1, 2, 0, 3]],
	12: [[1, 1, 0, 2, 0, 3, 1, 3]],
	13: [[0, 0, 1, 0, 1, 1, 0, 2, 0, 3]],
	14: [[1, 0, 0, 1, 0, 2, 0, 3, 1, 3]],
	15: [[0, 0, 0, 1, 0, 2, 0, 3]],
}

static var _rock_noise: FastNoiseLite = null
static var _facet_noise: FastNoiseLite = null


static func _db() -> Variant:
	var loop := Engine.get_main_loop()
	if loop is SceneTree and (loop as SceneTree).root != null:
		return (loop as SceneTree).root.get_node_or_null("GameDB")
	return null


static func _get_rock_noise() -> FastNoiseLite:
	if _rock_noise == null:
		_rock_noise = FastNoiseLite.new()
		_rock_noise.noise_type = FastNoiseLite.NoiseType.TYPE_SIMPLEX_SMOOTH
		_rock_noise.seed = 4242
		_rock_noise.frequency = 1.05
		_rock_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
		_rock_noise.fractal_octaves = 2
	return _rock_noise


static func _get_facet_noise() -> FastNoiseLite:
	if _facet_noise == null:
		_facet_noise = FastNoiseLite.new()
		_facet_noise.noise_type = FastNoiseLite.NoiseType.TYPE_SIMPLEX_SMOOTH
		_facet_noise.seed = 9191
		_facet_noise.frequency = 2.2
		_facet_noise.fractal_type = FastNoiseLite.FRACTAL_NONE
	return _facet_noise


static func _shade_color(c: Color, mult: float, add_v: float, alpha_val: float = 1.0) -> Color:
	return Color(
		clampf(c.r * mult + add_v, 0.0, 1.0),
		clampf(c.g * mult + add_v, 0.0, 1.0),
		clampf(c.b * mult + add_v, 0.0, 1.0),
		clampf(alpha_val, 0.0, 1.0)
	)


# Целевая шероховатость породы, запекаемая в COLOR.a вершин стен:
# шейдер cave_wall.gdshader читает её в ROUGHNESS/METALLIC/SPECULAR.
# Мягкая матовая порода -> полуматовый гранит -> влажный базальт ->
# металлический бедрок; мокрые стены у воды и колодцев блестят сильнее.
static func _material_roughness(mat_id: int, hint_liq: int) -> float:
	var r: float = 0.90
	if ChunkData.is_ore(mat_id):
		r = 0.44
	else:
		match mat_id:
			ChunkData.MaterialType.ROCK:      r = 0.92
			ChunkData.MaterialType.SLAG:      r = 0.88
			ChunkData.MaterialType.HARD_ROCK: r = 0.52
			ChunkData.MaterialType.BASALT:    r = 0.34
			ChunkData.MaterialType.BEDROCK:   r = 0.22
			_:                                r = 0.88
	if hint_liq == ChunkData.LiquidType.WATER:
		r = maxf(0.18, r - 0.32)
	return r


# Единое направление выноса подошвы наружу из стены для ребра ячейки.
# Градиент плотности считается по общим узлам сетки, поэтому соседние клетки
# и соседние чанки дают на общей вершине один и тот же вектор — без V-щелей
# на углах и границах чанков.
static func _edge_outward_dir(data: ChunkData, cx: int, cz: int, edge: int) -> Vector3:
	var gx: float = 0.0
	var gz: float = 0.0
	var max_i: int = ChunkData.GRID_SIZE - 1
	match edge:
		0, 2:
			var ez: int = cz if edge == 0 else cz + 1
			gx = float(data.get_density(cx + 1, ez) - data.get_density(cx, ez))
			if ez > 0 and ez < max_i:
				gz = 0.5 * (
					float(data.get_density(cx, ez + 1) - data.get_density(cx, ez - 1)) +
					float(data.get_density(cx + 1, ez + 1) - data.get_density(cx + 1, ez - 1))
				)
		1, 3:
			var ex: int = cx + 1 if edge == 1 else cx
			gz = float(data.get_density(ex, cz + 1) - data.get_density(ex, cz))
			if ex > 0 and ex < max_i:
				gx = 0.5 * (
					float(data.get_density(ex + 1, cz) - data.get_density(ex - 1, cz)) +
					float(data.get_density(ex + 1, cz + 1) - data.get_density(ex - 1, cz + 1))
				)
	var v := Vector3(-gx, 0.0, -gz)
	if v.length_squared() < 1e-6:
		return Vector3.ZERO
	return v.normalized()


static func _decor_hash(wx: int, wz: int, salt: int) -> float:
	var h: int = (wx * 374761393 + wz * 668265263 + salt * 1442695041) & 0x7fffffff
	h = ((h ^ (h >> 13)) * 1274126177) & 0x7fffffff
	h = (h ^ (h >> 16)) & 0x7fffffff
	return float(h % 100000) / 100000.0


# Строки слоя высот пола, использованные текущей сборкой меша.
# Узлы пола внутри чанка не меняются при копании стен, а сэмплер зовётся тысячи
# раз за сборку (стена, подошва, крышка, декор). Кэш сбрасывается в начале
# build_chunk(); чтение всё равно идёт из ChunkData, так что правки слоя
# высот (после вызова build_chunk) подхватываются на следующей сборке.
static var _rows_cache: PackedFloat32Array = PackedFloat32Array()
const FH_ROW_LEN: int = ChunkData.CHUNK_SIZE + 1


static func _row(data: ChunkData, x: int) -> int:
	var total: int = FH_ROW_LEN * FH_ROW_LEN
	if _rows_cache.size() != total:
		_rows_cache.resize(total)
		_rows_cache.fill(NAN)
	var off: int = x * FH_ROW_LEN
	if is_nan(_rows_cache[off]):
		for z in range(FH_ROW_LEN):
			_rows_cache[off + z] = data.get_floor_height(x, z)
	return off


# Билинейная высота пола в локальной точке чанка (lx, lz в [0..16]).
# Один и тот же сэмплер используется полом, стенами, крышкой и декором —
# поэтому вершины на стыке чанков совпадают до пикселя и щелей не бывает.
static func _sample_floor_height(data: ChunkData, lx: float, lz: float) -> float:
	var fi_x: int = floori(clampf(lx, 0.0, float(ChunkData.CHUNK_SIZE)))
	var fi_z: int = floori(clampf(lz, 0.0, float(ChunkData.CHUNK_SIZE)))
	var x0: int = clampi(fi_x, 0, ChunkData.CHUNK_SIZE - 1)
	var z0: int = clampi(fi_z, 0, ChunkData.CHUNK_SIZE - 1)
	var fx: float = clampf(lx - float(x0), 0.0, 1.0)
	var fz: float = clampf(lz - float(z0), 0.0, 1.0)
	var r0: int = _row(data, x0)
	var r1: int = _row(data, x0 + 1)
	var h00: float = _rows_cache[r0 + z0]
	var h10: float = _rows_cache[r1 + z0]
	var h01: float = _rows_cache[r0 + z0 + 1]
	var h11: float = _rows_cache[r1 + z0 + 1]
	return lerpf(lerpf(h00, h10, fx), lerpf(h01, h11, fx), fz)


# Неровный почанковый пол: регулярная сетка 16x16 ячеек (512 треугольников)
# с плавными нормалями из конечных разностей высот. Отдаёт и коллизию — те же
# 512 треугольников. Визуальный меш — лицевой (CW) обход Godot 4, как у воды
# и крышки; коллизия — обратный обход, который Jolt считает лицевым.
static func build_floor_mesh(data: ChunkData) -> Dictionary:
	var vertices: PackedVector3Array = PackedVector3Array()
	var normals: PackedVector3Array = PackedVector3Array()
	var faces: PackedVector3Array = PackedVector3Array()

	var vpos: PackedVector3Array = PackedVector3Array()
	vpos.resize(ChunkData.GRID_SIZE * ChunkData.GRID_SIZE)
	var vnrm: PackedVector3Array = PackedVector3Array()
	vnrm.resize(ChunkData.GRID_SIZE * ChunkData.GRID_SIZE)

	for gz in range(ChunkData.GRID_SIZE):
		for gx in range(ChunkData.GRID_SIZE):
			var idx: int = gz * ChunkData.GRID_SIZE + gx
			var h: float = data.get_floor_height(gx, gz)
			vpos[idx] = Vector3(float(gx), h, float(gz))
			var xl: int = maxi(gx - 1, 0)
			var xr: int = mini(gx + 1, ChunkData.GRID_SIZE - 1)
			var zd: int = maxi(gz - 1, 0)
			var zu: int = mini(gz + 1, ChunkData.GRID_SIZE - 1)
			var dx: float = (data.get_floor_height(xr, gz) - data.get_floor_height(xl, gz)) / float(maxi(xr - xl, 1))
			var dz: float = (data.get_floor_height(gx, zu) - data.get_floor_height(gx, zd)) / float(maxi(zu - zd, 1))
			vnrm[idx] = Vector3(-dx, 1.0, -dz).normalized()

	for cz in range(ChunkData.CHUNK_SIZE):
		for cx in range(ChunkData.CHUNK_SIZE):
			var i00: int = cz * ChunkData.GRID_SIZE + cx
			var i10: int = i00 + 1
			var i01: int = i00 + ChunkData.GRID_SIZE
			var i11: int = i01 + 1
			# Меш: (cx, cz) -> (cx+1, cz) -> (cx+1, cz+1) — лицевой обход Godot 4:
			# по часовой сверху, т.е. cross = (c - a) x (b - a) даёт +Y. Тот же
			# порядок, что в build_liquid_mesh() и _add_cap(). При обратном порядке
			# видеокарта отсекает пол целиком (back-face culling) — пол чёрный.
			for tri in [[i00, i10, i11], [i00, i11, i01]]:
				for vi in tri:
					vertices.append(vpos[vi])
					normals.append(vnrm[vi])
			# Коллизия: у ConcavePolygonShape3D (Jolt) лицевая сторона — это
			# ПРОТИВОПОЛОЖНЫЙ обход, т.е. против часовой сверху. Сверху она
			# нормальна вверх, а снизу проницаема: луч/игрок сверху цепляют пол,
			# а из-под земли не застревают. Поэтому индексы разворачиваем.
			for tri_back in [[i00, i11, i01], [i00, i10, i11]]:
				for vi in tri_back:
					faces.append(vpos[vi])

	var mesh := ArrayMesh.new()
	if vertices.size() > 0:
		var arrays: Array = []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = vertices
		arrays[Mesh.ARRAY_NORMAL] = normals
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return {"mesh": mesh, "collision_faces": faces}


# Вылет коллизионной призмы за концы сегмента, ограниченный его длиной.
# Половинка сегмента — предел, за которым торец уезжает за общий узел соседа;
# 2 см у этого предела — чтобы перекрытие шло призму-в-призму, а не внахлёст
# через весь сегмент. Ниже L/4 торцы обеих половин призмы почти совпадают,
# и вылет вырожденного сегмента дал бы там пузырь, поэтому он обнуляется.
static func _collision_pad(seg_len: float) -> float:
	if seg_len < 0.08:
		return 0.0
	return clampf(seg_len * 0.5 - 0.02, COLLISION_END_PAD_MIN, seg_len * 0.5)


# Сдвиг рельефа у верхней кромки стены: к CAP_Y влияние высоты пола падает до 45%,
# поэтому крышка над стеной и стык верха стены/шапки сходятся без ступеньки.
static func _wall_top_shift(fh: float) -> float:
	return CAP_Y + fh * 0.45


static func build_chunk(data: ChunkData, noise: FastNoiseLite, biome: BiomeConfig = null) -> Dictionary:
	_rows_cache = PackedFloat32Array()
	var vertices: PackedVector3Array = PackedVector3Array()
	var normals: PackedVector3Array = PackedVector3Array()
	var colors: PackedColorArray = PackedColorArray()
	var collision_verts: PackedVector3Array = PackedVector3Array()

	var ore_crystals: Array[Transform3D] = []
	var ore_crystal_colors: PackedColorArray = PackedColorArray()
	var ore_metals: Array[Transform3D] = []
	var ore_metal_colors: PackedColorArray = PackedColorArray()
	var ore_blobs: Array[Transform3D] = []
	var ore_blob_colors: PackedColorArray = PackedColorArray()
	var ore_lights: Array[Dictionary] = []

	var floor_rocks: Array[Transform3D] = []
	var floor_rock_colors: PackedColorArray = PackedColorArray()
	var floor_dust: Array[Transform3D] = []
	var floor_dust_colors: PackedColorArray = PackedColorArray()
	var floor_details: Array[Transform3D] = []
	var floor_detail_colors: PackedColorArray = PackedColorArray()

	var max_rocks: int = MAX_FLOOR_ROCKS
	var max_dust: int = MAX_FLOOR_DUST
	var max_details: int = MAX_FLOOR_DETAILS
	var db: Variant = _db()
	if db != null:
		var g: Dictionary = db.get_world_global()
		max_rocks = int(g.get("max_floor_rocks_per_chunk", max_rocks))
		max_dust = int(g.get("max_floor_dust_per_chunk", max_dust))
		max_details = int(g.get("max_floor_details_per_chunk", max_details))

	var chunk_origin := Vector3(
		data.chunk_coord.x * ChunkData.CHUNK_SIZE,
		0.0,
		data.chunk_coord.y * ChunkData.CHUNK_SIZE
	)
	var fn: FastNoiseLite = _get_facet_noise()
	var rock_col: Color = biome.rock_color if biome else MAT_COLOR_ROCK
	var hard_col: Color = biome.hard_rock_color if biome else MAT_COLOR_HARD_ROCK
	var dust_base: Color = (biome.floor_primary if biome else Color(0.20, 0.17, 0.15)).lerp(rock_col, 0.35)
	var biome_lvl: int = biome.level if biome else 1

	# Узел сетки принадлежит четырём клеткам: плотность одного узла нужна для
	# четырёх cell_case, четырёх _edge_point_world и градиентов подошвы. Читаем
	# каждый байт плотности один раз за сборку, а не в четырёх проходах.
	var density: PackedByteArray = _iso_field(data.density)["density"]
	var cases: PackedByteArray = PackedByteArray()
	cases.resize(ChunkData.CHUNK_SIZE * ChunkData.CHUNK_SIZE)
	for cz in range(ChunkData.CHUNK_SIZE):
		var row_i: int = cz * ChunkData.GRID_SIZE
		var row_u: int = (cz + 1) * ChunkData.GRID_SIZE
		for cx in range(ChunkData.CHUNK_SIZE):
			var d_bl: bool = density[row_i + cx] >= ISO_LEVEL
			var d_br: bool = density[row_i + cx + 1] >= ISO_LEVEL
			var d_tr: bool = density[row_u + cx + 1] >= ISO_LEVEL
			var d_tl: bool = density[row_u + cx] >= ISO_LEVEL
			cases[cz * ChunkData.CHUNK_SIZE + cx] = (
				(1 if d_bl else 0) | ((1 if d_br else 0) << 1)
				| ((1 if d_tr else 0) << 2) | ((1 if d_tl else 0) << 3)
			)

	# Точки рёбер и углы считаются один раз на узел: и стена, и крышка берут
	# их из этих массивов (_edge_point_world / _edge_positions звались
	# повторно для каждого сегмента и каждой крышки клетки).
	var edge_pts: PackedVector3Array = PackedVector3Array()
	edge_pts.resize(ChunkData.GRID_SIZE * ChunkData.GRID_SIZE)
	var corners: PackedVector3Array = PackedVector3Array()
	corners.resize(ChunkData.GRID_SIZE * ChunkData.GRID_SIZE)
	for i in range(corners.size()):
		corners[i] = Vector3(float(i % ChunkData.GRID_SIZE), 0.0, float(i / ChunkData.GRID_SIZE))

	for cz in range(ChunkData.CHUNK_SIZE):
		for cx in range(ChunkData.CHUNK_SIZE):
			var cell_case: int = int(cases[cz * ChunkData.CHUNK_SIZE + cx])

			if cell_case == 0:
				var wx_i: int = int(chunk_origin.x) + cx
				var wz_i: int = int(chunk_origin.z) + cz
				var r_gate: float = _decor_hash(wx_i, wz_i, 11)
				if r_gate >= 0.28:
					continue
				if Vector2(float(wx_i) + 0.5, float(wz_i) + 0.5).length() <= 3.6:
					continue
				if data.get_liquid_level(cx, cz) >= 20:
					continue

				var near_wall: bool = _is_adjacent_to_wall(data, cx, cz)
				if not near_wall and r_gate >= 0.10:
					continue

				var r_kind: float = _decor_hash(wx_i, wz_i, 29)
				var ox_p: float = 0.20 + _decor_hash(wx_i, wz_i, 71) * 0.60
				var oz_p: float = 0.20 + _decor_hash(wx_i, wz_i, 97) * 0.60
				var yaw: float = _decor_hash(wx_i, wz_i, 131) * TAU
				# Декор лежит на настоящем рельефе, а не на плоскости y = 0.
				var fy: float = _sample_floor_height(data, float(cx) + ox_p, float(cz) + oz_p)

				if r_kind < 0.54:
					if floor_rocks.size() < max_rocks:
						var sc: float = 0.35 + _decor_hash(wx_i, wz_i, 113) * (0.48 if near_wall else 0.32)
						var pitch: float = (_decor_hash(wx_i, wz_i, 149) - 0.5) * 0.45
						var ppos := Vector3(float(cx) + ox_p, fy + 0.025 * sc, float(cz) + oz_p)
						var basis := Basis.from_euler(Vector3(pitch, yaw, 0.0)).scaled(Vector3(sc * 1.12, sc * 0.52, sc * 0.88))
						floor_rocks.append(Transform3D(basis, ppos))
						var rc: Color = rock_col.lerp(hard_col, _decor_hash(wx_i, wz_i, 167))
						rc = _shade_color(rc, 0.62 + r_kind * 0.35, 0.0)
						rc.a = 0.0
						floor_rock_colors.append(rc)
				elif r_kind < 0.84:
					if floor_dust.size() < max_dust:
						var dsc: float = 0.55 + _decor_hash(wx_i, wz_i, 241) * 0.65
						var dpos := Vector3(float(cx) + ox_p, fy + 0.015, float(cz) + oz_p)
						var dbasis := Basis.from_euler(Vector3(0.0, yaw, 0.0)).scaled(Vector3(dsc * 1.15, 0.50 + r_gate * 2.0, dsc))
						floor_dust.append(Transform3D(dbasis, dpos))
						var dc: Color = _shade_color(dust_base, 0.72 + r_gate * 0.8, 0.0)
						dc.a = 0.0
						floor_dust_colors.append(dc)
				else:
					if floor_details.size() < max_details:
						var bsc: float = 0.48 + _decor_hash(wx_i, wz_i, 331) * 0.55
						var bpitch: float = (_decor_hash(wx_i, wz_i, 359) - 0.5) * 0.28
						var bpos := Vector3(float(cx) + ox_p, fy + 0.055 * bsc, float(cz) + oz_p)
						var bbasis := Basis.from_euler(Vector3(bpitch, yaw, 0.0)).scaled(Vector3(bsc, bsc * 1.05, bsc))
						floor_details.append(Transform3D(bbasis, bpos))
						floor_detail_colors.append(_biome_detail_color(biome_lvl, biome))
				continue

			var segments: Array = [] if cell_case == 15 else SEGMENT_TABLE[cell_case]
			# «Рядом жидкость» зависит только от клетки (cx, cz) и её соседей:
			# один раз на клетку, а не на каждый сегмент стены.
			var hint_liq: int = ChunkData.LiquidType.NONE
			if not segments.is_empty():
				hint_liq = _get_nearby_liquid_hint(data, cx, cz)

			for seg in segments:
				var e1: int = seg[0]
				var e2: int = seg[1]

				var p1_2d: Vector3 = _edge_point(data, cx, cz, e1, edge_pts, corners)
				var p2_2d: Vector3 = _edge_point(data, cx, cz, e2, edge_pts, corners)
				var mat_id: int = _get_segment_material(data, cx, cz, e1, e2)
				var c_base: Color = _material_color(mat_id, biome)

				if hint_liq == ChunkData.LiquidType.WATER:
					# За стеной колодец под давлением — стена «мокрая» вдвое сильнее,
					# чтобы игрок видел, куда бить, и понимал, что его ждёт.
					var wet_t: float = 0.52 if _is_near_pressurized_water(data, cx, cz) else 0.35
					c_base = c_base.lerp(Color(0.10, 0.44, 0.62) if wet_t > 0.4 else Color(0.14, 0.34, 0.48), wet_t)
				elif hint_liq == ChunkData.LiquidType.LAVA:
					c_base = c_base.lerp(Color(0.85, 0.28, 0.06), 0.42)

				# Всё, что зависит только от сегмента, — один раз на 4 яруса.
				var out1: Vector3 = _edge_outward_dir(data, cx, cz, e1)
				var out2: Vector3 = _edge_outward_dir(data, cx, cz, e2)
				var floor_col: Color = biome.floor_primary if biome else Color(0.22, 0.19, 0.16)
				var mat_rough: float = _material_roughness(mat_id, hint_liq)
				# Высота пола в вершинах сегмента: подошва стены садится на рельеф
				# (на склонах — без щели под стеной), а к верхней кромке влияние
				# рельефа плавно падает до 45%, чтобы сойтись с крышкой.
				var fh1: float = _sample_floor_height(data, p1_2d.x, p1_2d.z)
				var fh2: float = _sample_floor_height(data, p2_2d.x, p2_2d.z)
				var fh_mid: float = (fh1 + fh2) * 0.5
				var fh_lo: float = minf(fh1, fh2)
				var fh_hi: float = maxf(fh1, fh2)

				for layer in range(4):
					var y_bottom: float = LAYER_Y[layer]
					var y_top: float = LAYER_Y[layer + 1]
					var sb: float = LAYER_STRENGTH[layer]
					var st: float = LAYER_STRENGTH[layer + 1]
					var sk_b: float = LAYER_SKIRT_OUT[layer]
					var sk_t: float = LAYER_SKIRT_OUT[layer + 1]
					# Доля рельефа на нижней/верхней кромке яруса: 1.0 на подошве ->
					# 0.45 на верхней кромке стены. Сама подошва (layer 0) уходит
					# на fh - SOLE_SINK ниже пола, чтобы не просвечивать на склоне.
					var t_lo: float = clampf(clampf(y_bottom / CAP_Y, 0.0, 1.0), 0.0, 1.0)
					var t_hi: float = clampf(clampf(y_top / CAP_Y, 0.0, 1.0), 0.0, 1.0)
					var w_b: float = lerpf(1.0, 0.45, t_lo)
					var w_t: float = lerpf(1.0, 0.45, t_hi)
					var y1b: float = y_bottom + fh1 * w_b
					var y2b: float = y_bottom + fh2 * w_b
					var y1t: float = y_top + fh1 * w_t
					var y2t: float = y_top + fh2 * w_t
					if layer == 0:
						y1b -= SOLE_SINK
						y2b -= SOLE_SINK

					var p1b: Vector3 = _offset_noise(p1_2d + out1 * sk_b, y1b, noise, sb, chunk_origin)
					var p1t: Vector3 = _offset_noise(p1_2d + out1 * sk_t, y1t, noise, st, chunk_origin)
					var p2b: Vector3 = _offset_noise(p2_2d + out2 * sk_b, y2b, noise, sb, chunk_origin)
					var p2t: Vector3 = _offset_noise(p2_2d + out2 * sk_t, y2t, noise, st, chunk_origin)

					var v0: Vector3 = p1b
					var v1: Vector3 = p2b
					var v2: Vector3 = p2t
					var v3: Vector3 = p1t
					# Нормали считаются по сырому векторному произведению: после
					# normalized() length_squared() == 1 или 0, и порог мог бы
					# отбросить ярус целиком. Вырожденным считаем только
					# треугольник с (почти) нулевой площадью — и пропускаем
					# именно его, а не весь ярус, чтобы не оставлять дыру.
					var n1_raw: Vector3 = (v2 - v0).cross(v1 - v0)
					var n2_raw: Vector3 = (v3 - v0).cross(v2 - v0)
					var tri1_ok: bool = n1_raw.length_squared() > 1e-10
					var tri2_ok: bool = n2_raw.length_squared() > 1e-10
					if not tri1_ok and not tri2_ok:
						continue
					# Для вырожденного треугольника берём нормаль соседнего.
					var n1: Vector3 = n1_raw.normalized() if tri1_ok else n2_raw.normalized()
					var n2: Vector3 = n2_raw.normalized() if tri2_ok else n1_raw.normalized()

					var m_bot: float = [0.62, 0.80, 0.92, 1.00][layer]
					var m_top: float = [0.80, 0.92, 1.00, 1.14][layer]
					# Цветовой мост: подошва подмешивает цвет пола, выше стена
					# уходит в свою породу — стык читается как одно целое.
					var f_bot: float = [0.68, 0.26, 0.00, 0.00][layer]
					var f_top: float = [0.26, 0.00, 0.00, 0.00][layer]
					var col_b: Color = c_base.lerp(floor_col, f_bot)
					var col_t: Color = c_base.lerp(floor_col, f_top)
					var r_bot: float = lerpf(mat_rough, 0.94, f_bot * 0.7)
					var r_top: float = lerpf(mat_rough, 0.94, f_top * 0.7)

					var tc1: Vector3 = (v0 + v1 + v2) / 3.0 + chunk_origin
					var tc2: Vector3 = (v0 + v2 + v3) / 3.0 + chunk_origin
					var strata1: float = sin(tc1.y * 5.2 + fn.get_noise_2d(tc1.x * 0.4, tc1.z * 0.4) * 3.0) * 0.055
					var strata2: float = sin(tc2.y * 5.2 + fn.get_noise_2d(tc2.x * 0.4, tc2.z * 0.4) * 3.0) * 0.055
					var vv1: float = fn.get_noise_3d(tc1.x, tc1.y * 1.5, tc1.z) * 0.14 + strata1
					var vv2: float = fn.get_noise_3d(tc2.x, tc2.y * 1.5, tc2.z) * 0.14 + strata2

					var c1_bot: Color = _shade_color(col_b, m_bot, vv1, r_bot)
					var c1_top: Color = _shade_color(col_t, m_top, vv1, r_top)
					var c2_bot: Color = _shade_color(col_b, m_bot, vv2, r_bot)
					var c2_top: Color = _shade_color(col_t, m_top, vv2, r_top)

					if tri1_ok:
						vertices.append(v0); vertices.append(v1); vertices.append(v2)
						normals.append(n1); normals.append(n1); normals.append(n1)
						colors.append(c1_bot); colors.append(c1_bot); colors.append(c1_top)

					if tri2_ok:
						vertices.append(v0); vertices.append(v2); vertices.append(v3)
						normals.append(n2); normals.append(n2); normals.append(n2)
						colors.append(c2_bot); colors.append(c2_top); colors.append(c2_top)

				var cseg_dir: Vector3 = p2_2d - p1_2d
				if cseg_dir.length_squared() < 1e-8:
					continue
				var cdir_n: Vector3 = cseg_dir.normalized()
				var cnorm: Vector3 = Vector3.UP.cross(cdir_n).normalized()
				# Объёмная стенка: призма ±COLLISION_HALF_THICK вдоль cnorm с вылетом
				# за концы сегмента, чтобы соседние сегменты перекрывались на стыках.
				var c_seg_len: float = cseg_dir.length()
				var c_pad_len: float = _collision_pad(c_seg_len)
				var c_pad: Vector3 = cdir_n * c_pad_len
				var c_th: Vector3 = cnorm * COLLISION_HALF_THICK
				var c_y_lo: float = fh_lo - 0.5
				var c_y1t: float = _wall_top_shift(fh1) + 0.6
				var c_y2t: float = _wall_top_shift(fh2) + 0.6
				var cp1: Vector3 = p1_2d - c_pad
				var cp2: Vector3 = p2_2d + c_pad
				var a_b := Vector3(cp1.x - c_th.x, c_y_lo, cp1.z - c_th.z)
				var a_t := Vector3(cp1.x - c_th.x, c_y1t, cp1.z - c_th.z)
				var b_b := Vector3(cp2.x - c_th.x, c_y_lo, cp2.z - c_th.z)
				var b_t := Vector3(cp2.x - c_th.x, c_y2t, cp2.z - c_th.z)
				var c_b := Vector3(cp1.x + c_th.x, c_y_lo, cp1.z + c_th.z)
				var c_t := Vector3(cp1.x + c_th.x, c_y1t, cp1.z + c_th.z)
				var d_b := Vector3(cp2.x + c_th.x, c_y_lo, cp2.z + c_th.z)
				var d_t := Vector3(cp2.x + c_th.x, c_y2t, cp2.z + c_th.z)
				# Сторона -cnorm (прежний обход c1b, c2b, c2t / c1b, c2t, c1t).
				collision_verts.append(a_b); collision_verts.append(b_b); collision_verts.append(b_t)
				collision_verts.append(a_b); collision_verts.append(b_t); collision_verts.append(a_t)
				# Сторона +cnorm — обратный обход, лицевая к противоположной стороне.
				collision_verts.append(c_b); collision_verts.append(d_t); collision_verts.append(d_b)
				collision_verts.append(c_b); collision_verts.append(c_t); collision_verts.append(d_t)
				# Торцы (закрывают стык с соседним сегментом). При нулевом вылете у
				# торцов нет площади: у вырожденного сегмента (|p2 - p1| < ~0.08) они
				# дали бы вырожденные треугольники, которые Jolt коллизией не считает.
				if c_pad_len > 1e-6:
					collision_verts.append(a_b); collision_verts.append(a_t); collision_verts.append(c_t)
					collision_verts.append(a_b); collision_verts.append(c_t); collision_verts.append(c_b)
					collision_verts.append(b_b); collision_verts.append(d_t); collision_verts.append(b_t)
					collision_verts.append(b_b); collision_verts.append(d_b); collision_verts.append(d_t)
				# Верх и низ призмы.
				collision_verts.append(a_t); collision_verts.append(b_t); collision_verts.append(d_t)
				collision_verts.append(a_t); collision_verts.append(d_t); collision_verts.append(c_t)
				collision_verts.append(a_b); collision_verts.append(d_b); collision_verts.append(b_b)
				collision_verts.append(a_b); collision_verts.append(c_b); collision_verts.append(d_b)

				if ChunkData.is_ore(mat_id):
					var mid: Vector3 = (p1_2d + p2_2d) * 0.5
					var oc: Color = _ore_color(mat_id)
					var em_alpha: float = _ore_emission_alpha(mat_id)
					var archetype: int = _ore_archetype(mat_id)
					var packed: Color = Color(oc.r, oc.g, oc.b, em_alpha)
					var sdir: Vector3 = cseg_dir.normalized()
					var cnorm_yaw: float = atan2(cnorm.x, cnorm.z)
					var rs: int = abs(cx * 37 + cz * 17 + mat_id * 1013)

					if em_alpha >= 0.30 and ore_lights.size() < 3:
						var lpos := Vector3(mid.x + cnorm.x * 0.45, 0.85 + fh_mid, mid.z + cnorm.z * 0.45)
						var too_close: bool = false
						for existing in ore_lights:
							if lpos.distance_squared_to(existing["pos"] as Vector3) < 25.0:
								too_close = true
								break
						if not too_close:
							ore_lights.append({
								"pos": lpos,
								"color": oc,
								"energy": lerpf(0.28, 0.55, em_alpha),
							})

					match archetype:
						0:
							var needles: int = 2 + (rs % 2)
							for k in range(needles):
								var ch_y: float = 0.62 + float((rs + k * 53) % 100) / 100.0 * 1.15
								var ca: float = -0.26 + float(k) * (0.52 / maxf(1.0, float(needles - 1)))
								var cpos: Vector3 = mid + sdir * ca + cnorm * 0.08
								cpos.y = ch_y + fh_mid
								var csc: float = 0.62 + float((cx * 11 + cz * 23 + k * 29) % 100) / 100.0 * 0.60
								var cyaw: float = cnorm_yaw + (float(k) - 0.5) * 0.62
								var cpitch: float = 0.65 + float((cx * 7 + cz * 19 + k * 13) % 100) / 100.0 * 0.50
								var ct: Transform3D = Transform3D(
									Basis.from_euler(Vector3(cpitch, cyaw, 0.0)).scaled(Vector3(csc, csc * 1.45, csc)),
									cpos
								)
								ore_crystals.append(ct)
								ore_crystal_colors.append(packed)
						1:
							for k in range(2):
								var mh: float = 0.45 + float((rs + k * 71) % 100) / 100.0 * 0.85
								var ma: float = -0.20 + float(k) * 0.40
								var mpos: Vector3 = mid + sdir * ma + cnorm * 0.04
								mpos.y = mh + fh_mid
								var msc: float = 0.85 + float((cx * 13 + cz * 31 + k * 17) % 100) / 100.0 * 0.70
								var myaw: float = cnorm_yaw + (float(k) - 0.5) * 0.35
								var mpitch: float = -0.25 + float((cx * 5 + cz * 23 + k * 11) % 100) / 100.0 * 0.50
								var mt: Transform3D = Transform3D(
									Basis.from_euler(Vector3(mpitch, myaw, 0.0)).scaled(Vector3(msc * 0.85, msc, msc * 0.60)),
									mpos
								)
								ore_metals.append(mt)
								ore_metal_colors.append(packed)
						_:
							var blobs: int = 2 + (rs % 2)
							for k in range(blobs):
								var bh: float = 0.35 + float((rs + k * 41) % 100) / 100.0 * 0.90
								var ba: float = -0.24 + float(k) * (0.48 / maxf(1.0, float(blobs - 1)))
								var bpos: Vector3 = mid + sdir * ba + cnorm * 0.10
								bpos.y = bh + fh_mid
								var bsc: float = 0.70 + float((cx * 17 + cz * 29 + k * 37) % 100) / 100.0 * 0.80
								var byaw: float = cnorm_yaw + (float(k) - 0.5) * 0.90
								var bt: Transform3D = Transform3D(
									Basis.from_euler(Vector3(0.0, byaw, 0.0)).scaled(Vector3(bsc * 1.10, bsc * 0.75, bsc * 1.10)),
									bpos
								)
								ore_blobs.append(bt)
								ore_blob_colors.append(packed)

			# Крышка берёт точки рёбер и углы из тех же массивов, что и стена, —
			# без повторного _edge_point_world / _corner_positions на клетку.
			# cell_case 14 (один открытый угол) — узкий клин: его «стена» по трём
			# рёбрам стягивается в отрезок и в меше читается дырой. Закрываем клин
			# прямыми рёбрами от открытого угла до среза.
			if cell_case == 14:
				_add_cc14_skirt(data, cx, cz, edge_pts, chunk_origin, vertices, normals, colors)
			if cell_case != 15 and CAP_TABLE.has(cell_case):
				_add_cap(data, cx, cz, cell_case, noise, chunk_origin, fn, vertices, normals, colors, edge_pts, corners)

	var mesh := ArrayMesh.new()
	if vertices.size() == 0:
		return _pack_result(mesh, collision_verts, ore_crystals, ore_crystal_colors,
			ore_metals, ore_metal_colors, ore_blobs, ore_blob_colors, ore_lights,
			floor_rocks, floor_rock_colors, floor_dust, floor_dust_colors, floor_details, floor_detail_colors)

	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)

	return _pack_result(mesh, collision_verts, ore_crystals, ore_crystal_colors,
		ore_metals, ore_metal_colors, ore_blobs, ore_blob_colors, ore_lights,
		floor_rocks, floor_rock_colors, floor_dust, floor_dust_colors, floor_details, floor_detail_colors)


static func _is_adjacent_to_wall(data: ChunkData, cx: int, cz: int) -> bool:
	if cx > 0 and data.get_density(cx - 1, cz) >= ISO_LEVEL:
		return true
	if cx + 2 < ChunkData.GRID_SIZE and data.get_density(cx + 2, cz) >= ISO_LEVEL:
		return true
	if cz > 0 and data.get_density(cx, cz - 1) >= ISO_LEVEL:
		return true
	if cz + 2 < ChunkData.GRID_SIZE and data.get_density(cx, cz + 2) >= ISO_LEVEL:
		return true
	return false


static func _biome_detail_color(lvl: int, biome: BiomeConfig) -> Color:
	match lvl:
		1: return Color(0.32, 0.34, 0.33, 0.0)
		2: return Color(0.24, 0.56, 0.30, 0.22)
		3: return Color(0.82, 0.28, 0.08, 0.28)
		4: return Color(0.46, 0.36, 0.78, 0.22)
		5: return Color(0.68, 0.14, 0.28, 0.24)
		_:
			var c: Color = biome.floor_accent if biome else Color(0.3, 0.3, 0.3)
			return Color(c.r, c.g, c.b, 0.0)


static func _pack_result(
	mesh: ArrayMesh,
	collision_verts: PackedVector3Array,
	crystals: Array[Transform3D], crystal_cols: PackedColorArray,
	metals: Array[Transform3D], metal_cols: PackedColorArray,
	blobs: Array[Transform3D], blob_cols: PackedColorArray,
	ore_lights: Array[Dictionary],
	f_rocks: Array[Transform3D], f_rock_cols: PackedColorArray,
	f_dust: Array[Transform3D], f_dust_cols: PackedColorArray,
	f_details: Array[Transform3D], f_detail_cols: PackedColorArray
) -> Dictionary:
	var all_t: Array[Transform3D] = []
	var all_c: PackedColorArray = PackedColorArray()
	for pair in [[crystals, crystal_cols], [metals, metal_cols], [blobs, blob_cols]]:
		all_t.append_array(pair[0] as Array[Transform3D])
		all_c.append_array(pair[1] as PackedColorArray)
	return {
		"mesh": mesh,
		"collision_faces": collision_verts,
		"ore_transforms": all_t,
		"ore_colors": all_c,
		"ore_crystals": crystals,
		"ore_crystal_colors": crystal_cols,
		"ore_metals": metals,
		"ore_metal_colors": metal_cols,
		"ore_blobs": blobs,
		"ore_blob_colors": blob_cols,
		"ore_lights": ore_lights,
		"floor_rocks": f_rocks,
		"floor_rock_colors": f_rock_cols,
		"floor_dust": f_dust,
		"floor_dust_colors": f_dust_cols,
		"floor_details": f_details,
		"floor_detail_colors": f_detail_cols,
	}


static func _ore_archetype(mat_id: int) -> int:
	var db: Variant = _db()
	if db != null:
		var od: Dictionary = db.get_ore_by_material(mat_id)
		if od.has("archetype"):
			return int(od["archetype"])
	match mat_id:
		ChunkData.MaterialType.ORE_LUMIT, ChunkData.MaterialType.ORE_KRIOLIT, ChunkData.MaterialType.ORE_SINGULIT:
			return 0
		ChunkData.MaterialType.ORE_VYAZNIK, ChunkData.MaterialType.ORE_NEKRIT:
			return 2
		_:
			return 1


static func _ore_emission_alpha(mat_id: int) -> float:
	var db: Variant = _db()
	if db != null:
		var od: Dictionary = db.get_ore_by_material(mat_id)
		if od.has("emission_alpha"):
			return float(od["emission_alpha"])
	match mat_id:
		ChunkData.MaterialType.ORE_LUMIT:     return 0.90
		ChunkData.MaterialType.ORE_SINGULIT:  return 1.00
		ChunkData.MaterialType.ORE_KRIOLIT:   return 0.80
		ChunkData.MaterialType.ORE_PIROKLAST: return 0.72
		ChunkData.MaterialType.ORE_NEKRIT:    return 0.65
		ChunkData.MaterialType.ORE_VYAZNIK:   return 0.58
		ChunkData.MaterialType.ORE_AURIT:     return 0.36
		_:
			return 0.18


static func build_liquid_mesh(data: ChunkData) -> ArrayMesh:
	var vertices: PackedVector3Array = PackedVector3Array()
	var normals: PackedVector3Array = PackedVector3Array()
	var colors: PackedColorArray = PackedColorArray()

	# Ранний выход: чанк без жидкости вообще не строит сетку и не трогает клетки.
	var levels: PackedByteArray = data.liquid_level
	var any_liquid: bool = false
	for b in levels:
		if b >= 5:
			any_liquid = true
			break
	if not any_liquid:
		return ArrayMesh.new()

	# Один проход по углам сетки вместо четырёх сэмплов на каждую клетку:
	# углы граничат по 4 клетки, и раньше каждый сэмпл заново обходил 4 соседа.
	# Здесь угловой сэмпл, признак открытой жидкости и предел берега считаются
	# ровно один раз на узел.
	var n: int = ChunkData.GRID_SIZE
	var corners: Array[Vector3] = []
	corners.resize(n * n)
	var open_flags: PackedByteArray = PackedByteArray()
	open_flags.resize(n * n)

	for gz in range(n):
		for gx in range(n):
			var s: Vector3 = _corner_liquid_sample(data, gx, gz)
			var limit: float = _dry_surface_limit(data, gx, gz)
			corners[gz * n + gx] = Vector3(s.x, minf(s.y, limit), s.z)
			# Открыта ли жидкость у узла: уровень >= 5 и камень не запечатан.
			open_flags[gz * n + gx] = 1 \
				if data.is_valid(gx, gz) and levels[gz * n + gx] >= 5 \
				and data.get_density(gx, gz) < ISO_LEVEL else 0

	for cz in range(ChunkData.CHUNK_SIZE):
		for cx in range(ChunkData.CHUNK_SIZE):
			var l00: int = int(levels[cz * n + cx])
			var l10: int = int(levels[cz * n + cx + 1])
			var l11: int = int(levels[(cz + 1) * n + cx + 1])
			var l01: int = int(levels[(cz + 1) * n + cx])

			if l00 < 5 and l10 < 5 and l11 < 5 and l01 < 5:
				continue

			# Клетка, целиком зарытая в скалу, воды не содержит: её квадрат дал бы
			# прямоугольный «язык» воды поверх камня. Пропускаем целиком.
			if not (open_flags[cz * n + cx] or open_flags[cz * n + cx + 1]
					or open_flags[(cz + 1) * n + cx + 1] or open_flags[(cz + 1) * n + cx]):
				continue

			# Угол берёт уровень и высоту из своих клеток: стена наследует высоту
			# соседней воды, поэтому поверхность колодца примыкает к скале ровно.
			var s00: Vector3 = corners[cz * n + cx]
			var s10: Vector3 = corners[cz * n + cx + 1]
			var s11: Vector3 = corners[(cz + 1) * n + cx + 1]
			var s01: Vector3 = corners[(cz + 1) * n + cx]

			var v0 := Vector3(cx,     s00.y, cz    )
			var v1 := Vector3(cx + 1, s10.y, cz    )
			var v2 := Vector3(cx + 1, s11.y, cz + 1)
			var v3 := Vector3(cx,     s01.y, cz + 1)

			var c0 := Color(s00.z, s00.x, 0.0, 1.0)
			var c1 := Color(s10.z, s10.x, 0.0, 1.0)
			var c2 := Color(s11.z, s11.x, 0.0, 1.0)
			var c3 := Color(s01.z, s01.x, 0.0, 1.0)

			# Нормаль по фактической высоте: у высокой воды в колодце она плоская,
			# у наклонного берега — чуть наклонена, поэтому блик читает склон.
			var n_a: Vector3 = (v2 - v0).cross(v1 - v0).normalized()
			var n_b: Vector3 = (v3 - v0).cross(v2 - v0).normalized()
			if n_a.y < 0.0:
				n_a = -n_a
			if n_b.y < 0.0:
				n_b = -n_b
			if n_a.length_squared() < 0.5:
				n_a = Vector3.UP
			if n_b.length_squared() < 0.5:
				n_b = Vector3.UP

			vertices.append(v0); vertices.append(v1); vertices.append(v2)
			normals.append(n_a); normals.append(n_a); normals.append(n_a)
			colors.append(c0); colors.append(c1); colors.append(c2)

			vertices.append(v0); vertices.append(v2); vertices.append(v3)
			normals.append(n_b); normals.append(n_b); normals.append(n_b)
			colors.append(c0); colors.append(c2); colors.append(c3)

	var mesh := ArrayMesh.new()
	if vertices.size() == 0:
		return mesh

	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


# Уровень воды в клетке -> высота поверхности НАД дном, в метрах.
# Реки/озёра (<= 145) лежат на 0.14..0.36 м над утопленным дном чаши; вода
# под давлением в зашитом колодце (145..255) поднимается до ~1.25 м — заметно
# ниже верхней кромки стены (2.6 м), чтобы под углом не читаться «парящим листом».
static func liquid_surface_offset(lvl: int) -> float:
	if lvl < 5:
		return 0.02
	if lvl <= 145:
		return 0.14 + (float(lvl) / 145.0) * 0.22
	return 0.36 + pow(float(lvl - 145) / 110.0, 1.15) * 0.95


# Абсолютная высота воды для плоской сетки без рельефа (тесты, база).
static func liquid_surface_y(lvl: int) -> float:
	return liquid_surface_offset(lvl)


# Потолок для поверхности воды в углу: не выше скалы у этого угла.
# Скала «в клетке» считается только если среди четырёх клеток угла есть вода —
# там вода с осколками рельефа не пересекает грань стены. Вне воды над скалой
# воду опускаем на кромку камня: иначе на берегу читался бы вертикальный уступ.
static func _dry_surface_limit(data: ChunkData, gx: int, gz: int) -> float:
	var fh: float = data.get_floor_height(gx, gz)
	if data.is_valid(gx, gz) and data.get_density(gx, gz) >= ISO_LEVEL:
		if _cell_has_open_liquid(data, clampi(gx, 0, ChunkData.CHUNK_SIZE - 1), clampi(gz, 0, ChunkData.CHUNK_SIZE - 1)):
			return fh + 1.40
		return fh + 0.02
	return fh + 0.44


# Есть ли в клетке (cx, cz) открытая жидкость хотя бы в одном углу.
# Углы берутся так же, как в build_liquid_mesh, чтобы стена под краем чаши
# получала поверхность, а полностью зарытая в скалу клетка — нет.
static func _cell_has_open_liquid(data: ChunkData, cx: int, cz: int) -> bool:
	for dz in range(2):
		for dx in range(2):
			var x: int = cx + dx
			var z: int = cz + dz
			if not data.is_valid(x, z):
				continue
			if data.get_liquid_level(x, z) < 5:
				continue
			if data.get_density(x, z) < ISO_LEVEL:
				return true
	return false


# Возвращает Vector3(level_0_1, y_height, is_lava_0_1) для угла сетки.
# Угол — это узел между четырьмя клетками: берём среднее по обводнённым,
# чтобы берег сходился плавно, а не ступенькой. Если воды рядом нет, но узел
# зарыт в камень — наследуем только высоту соседней ОТКРЫТОЙ воды: иначе
# поверхность колодца нырнула бы в пол у самой скалы и по краю пошла бы щель.
static func _corner_liquid_sample(data: ChunkData, gx: int, gz: int) -> Vector3:
	var sum_lvl: float = 0.0
	var sum_y: float = 0.0
	var wet: int = 0
	var lava: int = 0
	for dz in range(-1, 1):
		for dx in range(-1, 1):
			var x: int = gx + dx
			var z: int = gz + dz
			if not data.is_valid(x, z):
				continue
			var lvl: int = data.get_liquid_level(x, z)
			if lvl < 5:
				continue
			wet += 1
			sum_lvl += float(lvl)
			# Дно берётся у САМОЙ клетки с водой: поверхность садится в
			# утопленную чашу русла и не висит над берегом.
			sum_y += data.get_floor_height(x, z) + liquid_surface_offset(lvl)
			if data.get_liquid_type(x, z) == ChunkData.LiquidType.LAVA:
				lava += 1
	if wet == 0 and data.is_valid(gx, gz) and data.get_density(gx, gz) >= ISO_LEVEL:
		# Узел внутри скалы у края воды: высоту берём только у ОТКРЫТОЙ воды
		# вокруг, чтобы за стену не протекал уровень из соседней камеры.
		var best_lvl: int = 0
		var best_x: int = gx
		var best_z: int = gz
		for dz in range(-1, 1):
			for dx in range(-1, 1):
				var x: int = gx + dx
				var z: int = gz + dz
				if not data.is_valid(x, z):
					continue
				if data.get_density(x, z) >= ISO_LEVEL:
					continue
				var lvl_open: int = data.get_liquid_level(x, z)
				if lvl_open < 5:
					continue
				if lvl_open > best_lvl:
					best_lvl = lvl_open
					best_x = x
					best_z = z
				if data.get_liquid_type(x, z) == ChunkData.LiquidType.LAVA:
					lava = 1
		if best_lvl >= 5:
			wet = 1
			sum_lvl = float(best_lvl)
			sum_y = data.get_floor_height(best_x, best_z) + liquid_surface_offset(best_lvl)
	if wet == 0:
		return Vector3(0.0, 0.02, 0.0)
	var n: float = sum_lvl / float(wet) / 255.0
	var y: float = sum_y / float(wet)
	return Vector3(n, y, 1.0 if lava > 0 else 0.0)


static func _corner_is_lava(data: ChunkData, gx: int, gz: int) -> bool:
	for dz in range(-1, 1):
		for dx in range(-1, 1):
			var x: int = gx + dx
			var z: int = gz + dz
			if data.is_valid(x, z) and data.get_liquid_level(x, z) >= 5 \
				and data.get_liquid_type(x, z) == ChunkData.LiquidType.LAVA:
				return true
	return false


static func _is_near_pressurized_water(data: ChunkData, cx: int, cz: int) -> bool:
	for dz in range(-1, 3):
		for dx in range(-1, 3):
			var gx: int = cx + dx
			var gz: int = cz + dz
			if not data.is_valid(gx, gz):
				continue
			if data.get_liquid_type(gx, gz) == ChunkData.LiquidType.WATER \
				and data.get_liquid_level(gx, gz) >= 190:
				return true
	return false


static func _get_nearby_liquid_hint(data: ChunkData, cx: int, cz: int) -> int:
	# Быстрый проход по байтам уровней: у подавляющего большинства клеток в
	# окрестности сухо, и звать get_liquid_level/get_liquid_type с индексом
	# на каждую из 16 соседок незачем.
	var levels: PackedByteArray = data.liquid_level
	var types: PackedByteArray = data.liquid_type
	var best: int = ChunkData.LiquidType.NONE
	for dz in range(-1, 3):
		var gz: int = cz + dz
		if gz < 0 or gz >= ChunkData.GRID_SIZE:
			continue
		for dx in range(-1, 3):
			var gx: int = cx + dx
			if gx < 0 or gx >= ChunkData.GRID_SIZE:
				continue
			var idx: int = gz * ChunkData.GRID_SIZE + gx
			if levels[idx] < 60:
				continue
			var lt: int = int(types[idx])
			if lt == ChunkData.LiquidType.LAVA:
				return ChunkData.LiquidType.LAVA
			if lt == ChunkData.LiquidType.WATER:
				best = ChunkData.LiquidType.WATER
	return best


static func _get_cell_case(data: ChunkData, cx: int, cz: int) -> int:
	var d: PackedByteArray = _iso_field(data.density)["density"]
	var n: int = ChunkData.GRID_SIZE
	var bl: int = 1 if d[cz * n + cx] >= ISO_LEVEL else 0
	var br: int = 1 if d[cz * n + cx + 1] >= ISO_LEVEL else 0
	var c_tr: int = 1 if d[(cz + 1) * n + cx + 1] >= ISO_LEVEL else 0
	var tl: int = 1 if d[(cz + 1) * n + cx] >= ISO_LEVEL else 0
	return (bl << 0) | (br << 1) | (c_tr << 2) | (tl << 3)


# Поле плотности без узлов ровно на пороге (ISO_LEVEL), в порядке узлов сетки.
# Узел, равный порогу, сдвигается на единицу внутрь твёрдой стороны: среднее
# по твёрдым соседям в окне 3x3 (иначе — чуть ниже порога). Без этого ребро с
# двумя концами на пороге даёт _lerp_factor 0.5 с обеих сторон, сегмент
# вырождается в точку, и в стене остаётся дырка, а в коллизии — проход.
static func _iso_field(raw: PackedByteArray) -> Dictionary:
	var n: int = ChunkData.GRID_SIZE
	var dense: PackedByteArray = raw.duplicate()
	var iso: PackedByteArray = PackedByteArray()
	iso.resize(dense.size())
	var any_iso: bool = false
	for k in range(dense.size()):
		if dense[k] == ISO_LEVEL:
			iso[k] = 1
			any_iso = true
	if any_iso:
		for k in range(dense.size()):
			if iso[k] == 0:
				continue
			var sum: int = 0
			var cnt: int = 0
			var gx: int = k % n
			var gz: int = k / n
			for dz in range(-1, 2):
				var nz: int = gz + dz
				if nz < 0 or nz >= n:
					continue
				for dx in range(-1, 2):
					var nx: int = gx + dx
					if nx < 0 or nx >= n:
						continue
					var ni: int = nz * n + nx
					if iso[ni] != 0 or dense[ni] < ISO_LEVEL:
						continue
					sum += int(dense[ni])
					cnt += 1
			dense[k] = clampi(sum / cnt, ISO_LEVEL + 1, 255) if cnt > 0 else ISO_LEVEL - 1
	return {"density": dense}


static func _edge_point_world(data: ChunkData, cx: int, cz: int, edge: int) -> Vector3:
	var d: PackedByteArray = _iso_field(data.density)["density"]
	match edge:
		0:
			return Vector3(cx + _lerp_factor(float(d[cz * ChunkData.GRID_SIZE + cx]),
				float(d[cz * ChunkData.GRID_SIZE + cx + 1])), 0.0, cz)
		1:
			return Vector3(cx + 1, 0.0, cz + _lerp_factor(
				float(d[cz * ChunkData.GRID_SIZE + cx + 1]),
				float(d[(cz + 1) * ChunkData.GRID_SIZE + cx + 1])))
		2:
			return Vector3(cx + 1 - _lerp_factor(
				float(d[(cz + 1) * ChunkData.GRID_SIZE + cx + 1]),
				float(d[(cz + 1) * ChunkData.GRID_SIZE + cx])), 0.0, cz + 1)
		3:
			return Vector3(cx, 0.0, cz + 1 - _lerp_factor(
				float(d[(cz + 1) * ChunkData.GRID_SIZE + cx]),
				float(d[cz * ChunkData.GRID_SIZE + cx])))
		_:
			return Vector3.ZERO


static func _lerp_factor(da: float, db: float) -> float:
	if absf(db - da) < 1e-6:
		return 0.5
	return clampf((ISO_LEVEL - da) / (db - da), 0.0, 1.0)


static func _offset_noise(base: Vector3, y: float, _noise: FastNoiseLite, strength: float, world_origin: Vector3 = Vector3.ZERO) -> Vector3:
	if strength <= 0.0:
		return Vector3(base.x, y, base.z)
	var rn: FastNoiseLite = _get_rock_noise()
	var wx: float = base.x + world_origin.x
	var wz: float = base.z + world_origin.z
	var dx: float = rn.get_noise_3d(wx, y * 1.6, wz)
	var dz: float = rn.get_noise_3d(wz + 57.3, y * 1.6, wx + 131.7)
	var dy: float = 0.0
	if y > 0.1 and y < CAP_Y - 0.1:
		dy = rn.get_noise_3d(wx + 19.1, y * 1.8, wz + 83.4) * 0.22
	return Vector3(base.x + dx * strength, y + dy, base.z + dz * strength)


static func _ore_color(mat_id: int) -> Color:
	var db: Variant = _db()
	if db != null:
		var od: Dictionary = db.get_ore_by_material(mat_id)
		if od.has("color"):
			return Color(str(od["color"]))
	match mat_id:
		ChunkData.MaterialType.ORE_LUMIT:     return Color(0.10, 0.72, 1.00)
		ChunkData.MaterialType.ORE_VYAZNIK:   return Color(0.38, 0.82, 0.14)
		ChunkData.MaterialType.ORE_AURIT:     return Color(1.00, 0.74, 0.10)
		ChunkData.MaterialType.ORE_KORIT:     return Color(0.86, 0.42, 0.16)
		ChunkData.MaterialType.ORE_VALF:      return Color(0.48, 0.64, 0.84)
		ChunkData.MaterialType.ORE_PIROKLAST: return Color(1.00, 0.28, 0.06)
		ChunkData.MaterialType.ORE_KRIOLIT:   return Color(0.64, 0.36, 1.00)
		ChunkData.MaterialType.ORE_NEKRIT:    return Color(0.92, 0.10, 0.38)
		ChunkData.MaterialType.ORE_SINGULIT:  return Color(0.55, 0.96, 0.92)
		_:                                    return Color(0.30, 0.30, 0.30)


static func _material_color(mat_id: int, biome: BiomeConfig = null) -> Color:
	if ChunkData.is_ore(mat_id):
		var rock: Color = biome.rock_color if biome else MAT_COLOR_ROCK
		return rock.lerp(_ore_color(mat_id), 0.45)
	match mat_id:
		ChunkData.MaterialType.ROCK:
			return biome.rock_color if biome else MAT_COLOR_ROCK
		ChunkData.MaterialType.HARD_ROCK:
			return biome.hard_rock_color if biome else MAT_COLOR_HARD_ROCK
		ChunkData.MaterialType.BEDROCK:
			return biome.bedrock_color if biome else MAT_COLOR_BEDROCK
		ChunkData.MaterialType.SLAG:
			return MAT_COLOR_SLAG
		ChunkData.MaterialType.BASALT:
			return MAT_COLOR_BASALT
		_:
			return MAT_COLOR_EMPTY


static func _get_segment_material(data: ChunkData, cx: int, cz: int, e1: int, e2: int) -> int:
	# Сегмент стены примыкает к углам ячейки на рёбрах e1/e2. Проверяем ВСЕ
	# твёрдые углы: пока в стене остаётся хоть один рудный узел, сегмент должен
	# красить стену и растить кристаллы именно этой руды (приоритет над породой).
	var fallback: int = ChunkData.MaterialType.ROCK
	var found_any: bool = false
	for e in [e1, e2]:
		for ci in _edge_corners(e):
			var gx: int = cx + [0, 1, 1, 0][ci]
			var gz: int = cz + [0, 0, 1, 1][ci]
			if data.get_density(gx, gz) < ISO_LEVEL:
				continue
			var m: int = data.get_material(gx, gz)
			if ChunkData.is_ore(m):
				return m
			if not found_any:
				fallback = m
				found_any = true
	return fallback


static func _edge_corners(edge: int) -> Array:
	match edge:
		0: return [0, 1]
		1: return [1, 2]
		2: return [2, 3]
		3: return [3, 0]
		_: return []


static func _add_cap(
	data: ChunkData,
	cx: int, cz: int,
	cell_case: int,
	noise: FastNoiseLite,
	chunk_origin: Vector3,
	fn: FastNoiseLite,
	vertices: PackedVector3Array,
	normals: PackedVector3Array,
	colors: PackedColorArray,
	edge_pts: PackedVector3Array,
	corners: PackedVector3Array,
) -> void:
	if cell_case == 0 or not CAP_TABLE.has(cell_case):
		return

	var base: int = cz * ChunkData.GRID_SIZE + cx

	for polygon_raw in CAP_TABLE[cell_case]:
		var poly_size: int = polygon_raw.size() / 2
		if poly_size < 3:
			continue

		var poly_verts: PackedVector3Array = PackedVector3Array()
		for vi in range(poly_size):
			var typ: int = polygon_raw[vi * 2]
			var idx: int = polygon_raw[vi * 2 + 1]
			var pos: Vector3
			if typ == 0:
				pos = corners[base + [0, 1, ChunkData.GRID_SIZE + 1, ChunkData.GRID_SIZE][idx]]
			else:
				pos = edge_pts[base + [0, 1, ChunkData.GRID_SIZE + 1, ChunkData.GRID_SIZE][idx]]
			# Крышка повторяет рельеф в той же доле (45%), что и верх стены:
			# стык шапки и кромки стены совпадает без ступеньки.
			var cap_fh: float = _sample_floor_height(data, pos.x, pos.z)
			pos.y = _wall_top_shift(cap_fh)
			poly_verts.append(_offset_noise(pos, _wall_top_shift(cap_fh), noise, LAYER_STRENGTH[4], chunk_origin))

		var anchor: Vector3 = poly_verts[0]
		for vi in range(1, poly_size - 1):
			var v1: Vector3 = poly_verts[vi]
			var v2: Vector3 = poly_verts[vi + 1]
			var tc: Vector3 = (anchor + v1 + v2) / 3.0 + chunk_origin
			var cv: float = fn.get_noise_3d(tc.x * 0.6, 0.0, tc.z * 0.6) * 0.022
			var cap_col: Color = _shade_color(CAP_COLOR, 1.0, cv, 0.98)

			vertices.append(anchor); vertices.append(v1); vertices.append(v2)
			normals.append(Vector3.UP); normals.append(Vector3.UP); normals.append(Vector3.UP)
			colors.append(cap_col); colors.append(cap_col); colors.append(cap_col)


static func _add_cc14_skirt(
	data: ChunkData,
	cx: int, cz: int,
	edge_pts: PackedVector3Array,
	chunk_origin: Vector3,
	vertices: PackedVector3Array,
	normals: PackedVector3Array,
	colors: PackedColorArray
) -> void:
	# В клетке 14 открыт ровно один угол. Три ребра, упирающихся в него, дают
	# точки среза; две из них — на рёбрах открытого угла. Пространство между
	# открытым углом и срезом — узкий клин (до ~0.37 м), который Marching
	# Squares как «стену» строит стянутым в отрезок. Закрываем его прямыми
	# рёбрами от угла до обеих точек среза на всю высоту стены.
	# cc = 14: tl — единственный пустой угол (биты bl|br|tr).
	var corners: PackedVector3Array = _corners_for(data, cx, cz)
	var corner: Vector3 = Vector3(float(cx), 0.0, float(cz + 1))
	# Точки среза на рёбрах, упирающихся в открытый угол: 2 (tr..tl) и 3 (tl..bl).
	var e2: Vector3 = _edge_point(data, cx, cz, 2, edge_pts, corners)
	var e3: Vector3 = _edge_point(data, cx, cz, 3, edge_pts, corners)
	var fh_e2: float = _sample_floor_height(data, e2.x, e2.z)
	var fh_e3: float = _sample_floor_height(data, e3.x, e3.z)
	var fh_c: float = _sample_floor_height(data, corner.x, corner.z)
	var y_lo: float = minf(minf(fh_e2, fh_e3), fh_c) - 0.5
	var y_hi: float = _wall_top_shift(maxf(maxf(fh_e2, fh_e3), fh_c)) + 0.55
	var col: Color = _material_color(ChunkData.MaterialType.ROCK)
	# Вертикальные стенки: (угол, e2) и (угол, e3) на всю высоту.
	for pair in [[corner, e2], [corner, e3]]:
		var a: Vector3 = pair[0]
		var b: Vector3 = pair[1]
		var bot_a := Vector3(a.x, y_lo, a.z)
		var bot_b := Vector3(b.x, y_lo, b.z)
		var top_a := Vector3(a.x, y_hi, a.z)
		var top_b := Vector3(b.x, y_hi, b.z)
		var nrm: Vector3 = (bot_b - bot_a).cross(top_a - bot_a)
		if nrm.length_squared() < 1e-12:
			continue
		nrm = nrm.normalized()
		var tri: Array[Vector3] = [bot_a, bot_b, top_b, bot_a, top_b, top_a]
		for v in tri:
			vertices.append(v)
			normals.append(nrm)
			colors.append(_shade_color(col, 0.78, 0.0, 0.9))
	# Крышка клина на той же высоте, что и шапка соседних клеток.
	var cap_v: Array[Vector3] = [
		Vector3(corner.x, y_hi, corner.z),
		Vector3(e2.x, y_hi, e2.z),
		Vector3(e3.x, y_hi, e3.z),
	]
	vertices.append(cap_v[0]); vertices.append(cap_v[1]); vertices.append(cap_v[2])
	for k in range(3):
		normals.append(Vector3.UP)
		colors.append(_shade_color(CAP_COLOR, 1.0, 0.0, 0.98))


# Углы клетки в мировых координатах чанка: [bl, br, tr, tl].
static func _corners_for(_data: ChunkData, cx: int, cz: int) -> PackedVector3Array:
	var arr: PackedVector3Array = PackedVector3Array()
	arr.resize(4)
	arr[0] = Vector3(float(cx), 0.0, float(cz))
	arr[1] = Vector3(float(cx + 1), 0.0, float(cz))
	arr[2] = Vector3(float(cx + 1), 0.0, float(cz + 1))
	arr[3] = Vector3(float(cx), 0.0, float(cz + 1))
	return arr


static func _edge_point(
	data: ChunkData, cx: int, cz: int, edge: int,
	edge_pts: PackedVector3Array, corners: PackedVector3Array
) -> Vector3:
	# Точка ребра лежит в узле сетки и общая для четырёх клеток: считаем один
	# раз за сборку чанка и переиспользуем для сегментов и крышки.
	var idx: int = cz * ChunkData.GRID_SIZE + cx + [0, 1, ChunkData.GRID_SIZE + 1, ChunkData.GRID_SIZE][edge]
	var cached: Vector3 = edge_pts[idx]
	if cached != Vector3.ZERO:
		return cached
	var p: Vector3 = _edge_point_world(data, cx, cz, edge)
	edge_pts[idx] = p
	return p
