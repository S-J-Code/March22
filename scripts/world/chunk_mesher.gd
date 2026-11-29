class_name ChunkMesher extends RefCounted
# Чистый Marching Squares -> 3D экструзия рубленых стен + коллизия + кристаллы руды + меш жидкостей.

const ISO_LEVEL: int = ChunkData.ISO_LEVEL
const LAYER_Y: PackedFloat32Array = [0.0, 0.75, 1.75, 2.6]
const LAYER_STRENGTH: PackedFloat32Array = [0.10, 0.32, 0.28, 0.30]
const CAP_Y: float = 2.6

# Контрастная палитра пород
const MAT_COLOR_ROCK: Color = Color(0.42, 0.35, 0.28)
const MAT_COLOR_HARD_ROCK: Color = Color(0.28, 0.31, 0.38)
const MAT_COLOR_ORE_LUMIT: Color = Color(0.16, 0.72, 0.95)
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


static func _shade_color(c: Color, mult: float, add_v: float) -> Color:
	return Color(
		clampf(c.r * mult + add_v, 0.0, 1.0),
		clampf(c.g * mult + add_v, 0.0, 1.0),
		clampf(c.b * mult + add_v, 0.0, 1.0),
		1.0
	)


static func build_chunk(data: ChunkData, noise: FastNoiseLite, biome: BiomeConfig = null) -> Dictionary:
	var vertices: PackedVector3Array = PackedVector3Array()
	var normals: PackedVector3Array = PackedVector3Array()
	var colors: PackedColorArray = PackedColorArray()
	var collision_verts: PackedVector3Array = PackedVector3Array()
	# 3 архетипа руд — по массиву на каждый (в ChunkNode это 3 MultiMeshInstance3D)
	var ore_crystals: Array[Transform3D] = []
	var ore_crystal_colors: PackedColorArray = PackedColorArray()
	var ore_metals: Array[Transform3D] = []
	var ore_metal_colors: PackedColorArray = PackedColorArray()
	var ore_blobs: Array[Transform3D] = []
	var ore_blob_colors: PackedColorArray = PackedColorArray()

	var chunk_origin := Vector3(
		data.chunk_coord.x * ChunkData.CHUNK_SIZE,
		0.0,
		data.chunk_coord.y * ChunkData.CHUNK_SIZE
	)
	var fn: FastNoiseLite = _get_facet_noise()

	for cz in range(ChunkData.CHUNK_SIZE):
		for cx in range(ChunkData.CHUNK_SIZE):
			var cell_case: int = _get_cell_case(data, cx, cz)
			if cell_case == 0:
				continue

			var segments: Array = [] if cell_case == 15 else SEGMENT_TABLE[cell_case]

			for seg in segments:
				var e1: int = seg[0]
				var e2: int = seg[1]

				var p1_2d: Vector3 = _edge_point_world(data, cx, cz, e1)
				var p2_2d: Vector3 = _edge_point_world(data, cx, cz, e2)
				var mat_id: int = _get_segment_material(data, cx, cz, e1, e2)
				var c_base: Color = _material_color(mat_id, biome)

				# Телеграфирование: если рядом за стеной есть карман с водой или лавой
				var hint_liq: int = _get_nearby_liquid_hint(data, cx, cz)
				if hint_liq == ChunkData.LiquidType.WATER:
					c_base = c_base.lerp(Color(0.14, 0.34, 0.48), 0.35)
				elif hint_liq == ChunkData.LiquidType.LAVA:
					c_base = c_base.lerp(Color(0.85, 0.28, 0.06), 0.42)

				for layer in range(3):
					var y_bottom: float = LAYER_Y[layer]
					var y_top: float = LAYER_Y[layer + 1]
					var sb: float = LAYER_STRENGTH[layer]
					var st: float = LAYER_STRENGTH[layer + 1]

					var p1b: Vector3 = _offset_noise(p1_2d, y_bottom, noise, sb, chunk_origin)
					var p1t: Vector3 = _offset_noise(p1_2d, y_top, noise, st, chunk_origin)
					var p2b: Vector3 = _offset_noise(p2_2d, y_bottom, noise, sb, chunk_origin)
					var p2t: Vector3 = _offset_noise(p2_2d, y_top, noise, st, chunk_origin)

					var v0: Vector3 = p1b
					var v1: Vector3 = p2b
					var v2: Vector3 = p2t
					var v3: Vector3 = p1t
					var n1: Vector3 = (v2 - v0).cross(v1 - v0).normalized()
					var n2: Vector3 = (v3 - v0).cross(v2 - v0).normalized()
					if n1.length_squared() < 0.5 or n2.length_squared() < 0.5:
						continue

					var m_bot: float = [0.46, 0.88, 1.00][layer]
					var m_top: float = [0.88, 1.00, 1.16][layer]

					var tc1: Vector3 = (v0 + v1 + v2) / 3.0 + chunk_origin
					var tc2: Vector3 = (v0 + v2 + v3) / 3.0 + chunk_origin
					# Слоистость породы: геологические пласты по высоте + сколы
					var strata1: float = sin(tc1.y * 5.2 + fn.get_noise_2d(tc1.x * 0.4, tc1.z * 0.4) * 3.0) * 0.055
					var strata2: float = sin(tc2.y * 5.2 + fn.get_noise_2d(tc2.x * 0.4, tc2.z * 0.4) * 3.0) * 0.055
					var vv1: float = fn.get_noise_3d(tc1.x, tc1.y * 1.5, tc1.z) * 0.14 + strata1
					var vv2: float = fn.get_noise_3d(tc2.x, tc2.y * 1.5, tc2.z) * 0.14 + strata2

					var c1_bot: Color = _shade_color(c_base, m_bot, vv1)
					var c1_top: Color = _shade_color(c_base, m_top, vv1)
					var c2_bot: Color = _shade_color(c_base, m_bot, vv2)
					var c2_top: Color = _shade_color(c_base, m_top, vv2)

					vertices.append(v0); vertices.append(v1); vertices.append(v2)
					normals.append(n1); normals.append(n1); normals.append(n1)
					colors.append(c1_bot); colors.append(c1_bot); colors.append(c1_top)

					vertices.append(v0); vertices.append(v2); vertices.append(v3)
					normals.append(n2); normals.append(n2); normals.append(n2)
					colors.append(c2_bot); colors.append(c2_top); colors.append(c2_top)

				# ── Коллизия ──
				var cseg_dir: Vector3 = p2_2d - p1_2d
				if cseg_dir.length_squared() < 1e-8:
					continue
				var cnorm: Vector3 = Vector3.UP.cross(cseg_dir.normalized()).normalized()
				var c1b := Vector3(p1_2d.x, 0.0, p1_2d.z)
				var c1t := Vector3(p1_2d.x, CAP_Y, p1_2d.z)
				var c2b := Vector3(p2_2d.x, 0.0, p2_2d.z)
				var c2t := Vector3(p2_2d.x, CAP_Y, p2_2d.z)
				collision_verts.append(c1b); collision_verts.append(c2b); collision_verts.append(c2t)
				collision_verts.append(c1b); collision_verts.append(c2t); collision_verts.append(c1t)

				# ── Руда: 3 архетипа силуэта (кристаллы / металлы / натёки) ──
				# Сила свечения упакована в COLOR.a инстанса — её читает шейдер руд.
				if ChunkData.is_ore(mat_id):
					var mid: Vector3 = (p1_2d + p2_2d) * 0.5
					var oc: Color = _ore_color(mat_id)
					var archetype: int = _ore_archetype(mat_id)
					var packed: Color = Color(oc.r, oc.g, oc.b, _ore_emission_alpha(mat_id))
					var sdir: Vector3 = cseg_dir.normalized()
					var cnorm_yaw: float = atan2(cnorm.x, cnorm.z)
					var rs: int = abs(cx * 37 + cz * 17 + mat_id * 1013)

					match archetype:
						0:
							# Кристаллы-шпили: пучок из 2–3 острых игл под разными углами
							var needles: int = 2 + (rs % 2)
							for k in range(needles):
								var ch_y: float = 0.62 + float((rs + k * 53) % 100) / 100.0 * 1.15
								var ca: float = -0.26 + float(k) * (0.52 / maxf(1.0, float(needles - 1)))
								var cpos: Vector3 = mid + sdir * ca + cnorm * 0.12
								cpos.y = ch_y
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
							# Металлические жилы: 2 массивных скошенных блока, утопленных в стену
							for k in range(2):
								var mh: float = 0.45 + float((rs + k * 71) % 100) / 100.0 * 0.85
								var ma: float = -0.20 + float(k) * 0.40
								var mpos: Vector3 = mid + sdir * ma + cnorm * 0.06
								mpos.y = mh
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
							# Натёки / кластеры: 2–3 приплюснутые глянцевые капли
							var blobs: int = 2 + (rs % 2)
							for k in range(blobs):
								var bh: float = 0.35 + float((rs + k * 41) % 100) / 100.0 * 0.90
								var ba: float = -0.24 + float(k) * (0.48 / maxf(1.0, float(blobs - 1)))
								var bpos: Vector3 = mid + sdir * ba + cnorm * 0.16
								bpos.y = bh
								var bsc: float = 0.70 + float((cx * 17 + cz * 29 + k * 37) % 100) / 100.0 * 0.80
								var byaw: float = cnorm_yaw + (float(k) - 0.5) * 0.90
								var bt: Transform3D = Transform3D(
									Basis.from_euler(Vector3(0.0, byaw, 0.0)).scaled(Vector3(bsc * 1.10, bsc * 0.75, bsc * 1.10)),
									bpos
								)
								ore_blobs.append(bt)
								ore_blob_colors.append(packed)

			# ── Верхняя крышка ──
			_add_cap(data, cx, cz, cell_case, noise, chunk_origin, fn, vertices, normals, colors)

	var mesh := ArrayMesh.new()
	if vertices.size() == 0:
		return _pack_result(mesh, collision_verts, ore_crystals, ore_crystal_colors,
			ore_metals, ore_metal_colors, ore_blobs, ore_blob_colors)

	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)

	return _pack_result(mesh, collision_verts, ore_crystals, ore_crystal_colors,
		ore_metals, ore_metal_colors, ore_blobs, ore_blob_colors)


static func _pack_result(
	mesh: ArrayMesh,
	collision_verts: PackedVector3Array,
	crystals: Array[Transform3D], crystal_cols: PackedColorArray,
	metals: Array[Transform3D], metal_cols: PackedColorArray,
	blobs: Array[Transform3D], blob_cols: PackedColorArray
) -> Dictionary:
	# Плоские ключи ore_transforms/ore_colors — сумма всех трёх архетипов (обратная совместимость).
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
	}


static func _ore_archetype(mat_id: int) -> int:
	# 0 — кристаллы-шпили, 1 — металлические жилы, 2 — натёки/кластеры
	match mat_id:
		ChunkData.MaterialType.ORE_LUMIT, ChunkData.MaterialType.ORE_KRIOLIT, ChunkData.MaterialType.ORE_SINGULIT:
			return 0
		ChunkData.MaterialType.ORE_VYAZNIK, ChunkData.MaterialType.ORE_NEKRIT:
			return 2
		_:
			return 1


static func _ore_emission_alpha(mat_id: int) -> float:
	# Сила свечения в альфа-канале цвета инстанса (в шейдере умножается на 3.2)
	match mat_id:
		ChunkData.MaterialType.ORE_LUMIT:     return 0.90
		ChunkData.MaterialType.ORE_SINGULIT:  return 1.00
		ChunkData.MaterialType.ORE_KRIOLIT:   return 0.78
		ChunkData.MaterialType.ORE_PIROKLAST: return 0.65
		ChunkData.MaterialType.ORE_NEKRIT:    return 0.55
		ChunkData.MaterialType.ORE_VYAZNIK:   return 0.45
		ChunkData.MaterialType.ORE_AURIT:     return 0.30
		_:
			return 0.14  # Корит, Вальф — больше металлический блик


static func build_liquid_mesh(data: ChunkData) -> ArrayMesh:
	var vertices: PackedVector3Array = PackedVector3Array()
	var normals: PackedVector3Array = PackedVector3Array()
	var colors: PackedColorArray = PackedColorArray()

	for cz in range(ChunkData.CHUNK_SIZE):
		for cx in range(ChunkData.CHUNK_SIZE):
			var l00: int = data.get_liquid_level(cx,     cz    )
			var l10: int = data.get_liquid_level(cx + 1, cz    )
			var l11: int = data.get_liquid_level(cx + 1, cz + 1)
			var l01: int = data.get_liquid_level(cx,     cz + 1)

			if l00 < 5 and l10 < 5 and l11 < 5 and l01 < 5:
				continue

			var t00: int = data.get_liquid_type(cx,     cz    )
			var t10: int = data.get_liquid_type(cx + 1, cz    )
			var t11: int = data.get_liquid_type(cx + 1, cz + 1)
			var t01: int = data.get_liquid_type(cx,     cz + 1)

			var is_lava: float = 1.0 if (
				t00 == ChunkData.LiquidType.LAVA or
				t10 == ChunkData.LiquidType.LAVA or
				t11 == ChunkData.LiquidType.LAVA or
				t01 == ChunkData.LiquidType.LAVA
			) else 0.0

			var n00: float = float(l00) / 255.0
			var n10: float = float(l10) / 255.0
			var n11: float = float(l11) / 255.0
			var n01: float = float(l01) / 255.0

			const LIQUID_Y: float = 0.07
			var v0 := Vector3(cx,     LIQUID_Y, cz    )
			var v1 := Vector3(cx + 1, LIQUID_Y, cz    )
			var v2 := Vector3(cx + 1, LIQUID_Y, cz + 1)
			var v3 := Vector3(cx,     LIQUID_Y, cz + 1)

			var c0 := Color(is_lava, n00, 0.0, 1.0)
			var c1 := Color(is_lava, n10, 0.0, 1.0)
			var c2 := Color(is_lava, n11, 0.0, 1.0)
			var c3 := Color(is_lava, n01, 0.0, 1.0)

			vertices.append(v0); vertices.append(v1); vertices.append(v2)
			normals.append(Vector3.UP); normals.append(Vector3.UP); normals.append(Vector3.UP)
			colors.append(c0); colors.append(c1); colors.append(c2)

			vertices.append(v0); vertices.append(v2); vertices.append(v3)
			normals.append(Vector3.UP); normals.append(Vector3.UP); normals.append(Vector3.UP)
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


static func _get_nearby_liquid_hint(data: ChunkData, cx: int, cz: int) -> int:
	var best: int = ChunkData.LiquidType.NONE
	for dz in range(-1, 3):
		for dx in range(-1, 3):
			var gx: int = cx + dx
			var gz: int = cz + dz
			if not data.is_valid(gx, gz):
				continue
			if data.get_liquid_level(gx, gz) >= 60:
				var lt: int = data.get_liquid_type(gx, gz)
				if lt == ChunkData.LiquidType.LAVA:
					return ChunkData.LiquidType.LAVA
				if lt == ChunkData.LiquidType.WATER:
					best = ChunkData.LiquidType.WATER
	return best


static func _get_cell_case(data: ChunkData, cx: int, cz: int) -> int:
	var bl: int = 1 if data.get_density(cx,     cz    ) >= ISO_LEVEL else 0
	var br: int = 1 if data.get_density(cx + 1, cz    ) >= ISO_LEVEL else 0
	var tr: int = 1 if data.get_density(cx + 1, cz + 1) >= ISO_LEVEL else 0
	var tl: int = 1 if data.get_density(cx,     cz + 1) >= ISO_LEVEL else 0
	return (bl << 0) | (br << 1) | (tr << 2) | (tl << 3)


static func _edge_point_world(data: ChunkData, cx: int, cz: int, edge: int) -> Vector3:
	match edge:
		0:
			var da: float = data.get_density(cx, cz)
			var db: float = data.get_density(cx + 1, cz)
			return Vector3(cx + _lerp_factor(da, db), 0.0, cz)
		1:
			var da: float = data.get_density(cx + 1, cz)
			var db: float = data.get_density(cx + 1, cz + 1)
			return Vector3(cx + 1, 0.0, cz + _lerp_factor(da, db))
		2:
			var da: float = data.get_density(cx + 1, cz + 1)
			var db: float = data.get_density(cx, cz + 1)
			return Vector3(cx + 1 - _lerp_factor(da, db), 0.0, cz + 1)
		3:
			var da: float = data.get_density(cx, cz + 1)
			var db: float = data.get_density(cx, cz)
			return Vector3(cx, 0.0, cz + 1 - _lerp_factor(da, db))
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
	match mat_id:
		ChunkData.MaterialType.ORE_LUMIT:     return Color(0.18, 0.82, 1.00)  # Голубой
		ChunkData.MaterialType.ORE_VYAZNIK:   return Color(0.52, 0.86, 0.22)  # Кислотно-янтарный
		ChunkData.MaterialType.ORE_AURIT:     return Color(1.00, 0.80, 0.16)  # Золотой
		ChunkData.MaterialType.ORE_KORIT:     return Color(0.84, 0.48, 0.24)  # Медно-бронзовый (-1)
		ChunkData.MaterialType.ORE_VALF:      return Color(0.56, 0.68, 0.82)  # Стальной (-2)
		ChunkData.MaterialType.ORE_PIROKLAST: return Color(1.00, 0.34, 0.12)  # Магматический (-3)
		ChunkData.MaterialType.ORE_KRIOLIT:   return Color(0.70, 0.56, 1.00)  # Кристальный (-4)
		ChunkData.MaterialType.ORE_NEKRIT:    return Color(0.92, 0.16, 0.44)  # Некрит (-5)
		ChunkData.MaterialType.ORE_SINGULIT:  return Color(0.82, 0.96, 1.00)  # Сингулит (эндгейм)
		_:                                    return Color(0.30, 0.30, 0.30)


static func _material_color(mat_id: int, biome: BiomeConfig = null) -> Color:
	if ChunkData.is_ore(mat_id):
		return _ore_color(mat_id)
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
	var fallback: int = ChunkData.MaterialType.ROCK
	var found_any: bool = false
	for e in [e1, e2]:
		var corners := _edge_corners(e)
		for ci in corners:
			var gx: int = cx + [0, 1, 1, 0][ci]
			var gz: int = cz + [0, 0, 1, 1][ci]
			if data.get_density(gx, gz) >= ISO_LEVEL:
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
) -> void:
	if cell_case == 0 or not CAP_TABLE.has(cell_case):
		return

	var corners := _corner_positions(cx, cz)
	var edge_pts := _edge_positions(data, cx, cz)

	for polygon_raw in CAP_TABLE[cell_case]:
		var poly_size: int = polygon_raw.size() / 2
		if poly_size < 3:
			continue

		var poly_verts: PackedVector3Array = PackedVector3Array()
		for vi in range(poly_size):
			var typ: int = polygon_raw[vi * 2]
			var idx: int = polygon_raw[vi * 2 + 1]
			var pos: Vector3 = corners[idx] if typ == 0 else edge_pts[idx]
			poly_verts.append(_offset_noise(pos, CAP_Y, noise, LAYER_STRENGTH[3], chunk_origin))

		var anchor: Vector3 = poly_verts[0]
		for vi in range(1, poly_size - 1):
			var v1: Vector3 = poly_verts[vi]
			var v2: Vector3 = poly_verts[vi + 1]
			var tc: Vector3 = (anchor + v1 + v2) / 3.0 + chunk_origin
			var cv: float = fn.get_noise_3d(tc.x * 0.6, 0.0, tc.z * 0.6) * 0.022
			var cap_col: Color = _shade_color(CAP_COLOR, 1.0, cv)

			vertices.append(anchor); vertices.append(v1); vertices.append(v2)
			normals.append(Vector3.UP); normals.append(Vector3.UP); normals.append(Vector3.UP)
			colors.append(cap_col); colors.append(cap_col); colors.append(cap_col)


static func _corner_positions(cx: int, cz: int) -> PackedVector3Array:
	var r := PackedVector3Array()
	r.resize(4)
	r[0] = Vector3(cx, 0.0, cz)
	r[1] = Vector3(cx + 1, 0.0, cz)
	r[2] = Vector3(cx + 1, 0.0, cz + 1)
	r[3] = Vector3(cx, 0.0, cz + 1)
	return r


static func _edge_positions(data: ChunkData, cx: int, cz: int) -> PackedVector3Array:
	var r := PackedVector3Array()
	r.resize(4)
	for e in range(4):
		r[e] = _edge_point_world(data, cx, cz, e)
	return r
