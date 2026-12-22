class_name ChunkMesher extends RefCounted

const MineTrace = preload("res://scripts/world/mine_s0_trace.gd")
# Чистый Marching Squares -> 3D экструзия рубленых стен + коллизия + кристаллы руды
# + лёгкий декор на полу (камни, пыль, биомные детали) + меш жидкостей + меш пола.
# Единый слой высоты ChunkData.floor_height: по нему строятся пол, подошва стен, крышка,
# поверхность жидкостей и декор — стыки чанков без щелей.

const ISO_LEVEL: int = ChunkData.ISO_LEVEL
# Высота, амплитуда шума, вынос к пустоте и яркость на границах ярусов.
const LAYER_Y: PackedFloat32Array = [0.0, 0.36, 0.94, 1.25, 2.02, 2.6]
const LAYER_STRENGTH: PackedFloat32Array = [0.10, 0.18, 0.24, 0.26, 0.30, 0.30]
const LAYER_OUTSET: PackedFloat32Array = [0.14, 0.05, -0.04, 0.09, -0.02, 0.0]
const LEDGE_OUTSET: PackedFloat32Array = [0.0, 0.02, -0.08, 0.18, 0.055, 0.0]
const PROFILE_TILT: PackedFloat32Array = [0.0, 0.035, 0.08, 0.10, 0.06, 0.0]
const LAYER_LIGHT: PackedFloat32Array = [0.46, 0.70, 0.84, 0.98, 1.04, 1.16]
const CAP_Y: float = 2.6
# Верхний срез массива лишь слегка следует рельефу (2.6 + dh*0.45), см. cave_wall.gdshader.
const TOP_FOLLOW: float = 0.45
const LIQUID_SKIN: float = 0.07
const LIQUID_BASIN_LIFT: float = 0.30

const MAX_FLOOR_ROCKS: int = 16
const MAX_FLOOR_DUST: int = 10
const MAX_FLOOR_DETAILS: int = 6

const MAT_COLOR_ROCK: Color = Color("#505e69")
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

static var _cap_cache_enabled: bool = not OS.get_cmdline_user_args().has("--mine-s2-off")
const CAP_CORNER_OFFSETS: Array[int] = [0, 1, ChunkData.GRID_SIZE + 1, ChunkData.GRID_SIZE]


static func _db() -> Variant:
	var loop := Engine.get_main_loop()
	if loop is SceneTree and (loop as SceneTree).root != null:
		return (loop as SceneTree).root.get_node_or_null("GameDB")
	return null


static func _new_rock_noise() -> FastNoiseLite:
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.NoiseType.TYPE_SIMPLEX_SMOOTH
	noise.seed = 4242
	noise.frequency = 1.05
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise.fractal_octaves = 2
	return noise


static func _new_facet_noise() -> FastNoiseLite:
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.NoiseType.TYPE_SIMPLEX_SMOOTH
	noise.seed = 9191
	noise.frequency = 2.2
	noise.fractal_type = FastNoiseLite.FRACTAL_NONE
	return noise


static func _shade_color(c: Color, mult: float, add_v: float) -> Color:
	return Color(
		clampf(c.r * mult + add_v, 0.0, 1.0),
		clampf(c.g * mult + add_v, 0.0, 1.0),
		clampf(c.b * mult + add_v, 0.0, 1.0),
		c.a
	)


static func _decor_hash(wx: int, wz: int, salt: int) -> float:
	var h: int = (wx * 374761393 + wz * 668265263 + salt * 1442695041) & 0x7fffffff
	h = ((h ^ (h >> 13)) * 1274126177) & 0x7fffffff
	h = (h ^ (h >> 16)) & 0x7fffffff
	return float(h % 100000) / 100000.0


# ─── Высота пола ──────────────────────────────────────────────
# Билинейно по узлам floor_height; на ребре ячейки это линейная интерполяция
# соседних узлов, поэтому стены/крышки/жидкость стыкуются с полом без щелей.
static func _floor_y_at(data: ChunkData, lx: float, lz: float) -> float:
	var maxc: float = float(ChunkData.CHUNK_SIZE)
	var x: float = clampf(lx, 0.0, maxc)
	var z: float = clampf(lz, 0.0, maxc)
	var ix: int = mini(int(floor(x)), ChunkData.CHUNK_SIZE - 1)
	var iz: int = mini(int(floor(z)), ChunkData.CHUNK_SIZE - 1)
	var fx: float = x - float(ix)
	var fz: float = z - float(iz)
	var h00: float = data.get_floor_height(ix, iz)
	var h10: float = data.get_floor_height(ix + 1, iz)
	var h01: float = data.get_floor_height(ix, iz + 1)
	var h11: float = data.get_floor_height(ix + 1, iz + 1)
	return lerpf(lerpf(h00, h10, fx), lerpf(h01, h11, fx), fz)


static func _wall_top(fh: float) -> float:
	return CAP_Y + fh * TOP_FOLLOW


# Обе ячейки используют только данные общего ребра, в том числе на швах чанков.
static func _edge_outward(data: ChunkData, x: int, z: int, edge: int) -> Vector3:
	if edge == 0 or edge == 2:
		return Vector3.RIGHT if data.get_density(x, z + int(edge == 2)) >= ISO_LEVEL else Vector3.LEFT
	return Vector3.BACK if data.get_density(x + int(edge == 1), z) >= ISO_LEVEL else Vector3.FORWARD


static func _wall_edge_profile(world_pos: Vector3, noise: FastNoiseLite, strength: float, material: int) -> Vector2:
	# Sample each endpoint from shared edge data so adjacent segments stay joined.
	var ledge: float = noise.get_noise_2d(world_pos.x * 0.24 + 37.2, world_pos.z * 0.24 - 81.4)
	var tilt: float = noise.get_noise_2d(world_pos.x * 0.38 - 63.7, world_pos.z * 0.38 + 15.9)
	var ore_scale: float = 0.25 if ChunkData.is_ore(material) else 1.0
	return Vector2(smoothstep(-0.20, 0.48, ledge), tilt) * (strength * ore_scale)


static func _wall_vertex(base: Vector3, fh: float, top: float, layer: int, outward: Vector3, noise: FastNoiseLite,
		origin: Vector3, profile: Vector2) -> Vector3:
	var p: Vector3 = _offset_noise(base, LAYER_Y[layer], noise, LAYER_STRENGTH[layer], origin)
	p += outward * (LAYER_OUTSET[layer] + LEDGE_OUTSET[layer] * profile.x)
	p.y = clampf(p.y + PROFILE_TILT[layer] * profile.y, LAYER_Y[layer] - 0.13, LAYER_Y[layer] + 0.13)
	var k: float = p.y / CAP_Y
	return Vector3(p.x, fh + (top - fh) * k, p.z)


static func _material_roughness(mat_id: int) -> float:
	if ChunkData.is_ore(mat_id):
		return 0.55
	match mat_id:
		ChunkData.MaterialType.ROCK:      return 0.86
		ChunkData.MaterialType.HARD_ROCK: return 0.68
		ChunkData.MaterialType.BEDROCK:   return 0.30
		ChunkData.MaterialType.BASALT:    return 0.34
		ChunkData.MaterialType.SLAG:      return 0.92
		_:                                return 0.86


static func build_chunk(data: ChunkData, _noise: FastNoiseLite, biome: BiomeConfig = null, use_cap_cache: bool = true) -> Dictionary:
	var started: int = MineTrace.start()
	var settings: Dictionary = capture_build_settings(biome, use_cap_cache)
	var result: Dictionary = calculate_chunk(data, settings, started >= 0)
	publish_mesh(data, result)
	if started >= 0:
		MineTrace.span(&"build_chunk", started, MineTrace.chunk_fields(data.chunk_coord, data.chunk_version))
	return result


# Main thread only. Copy just the settings read by the wall calculation.
static func capture_build_settings(biome: BiomeConfig, use_cap_cache: bool = true) -> Dictionary:
	var db: Variant = _db()
	var world: Dictionary = db.get_world_global() if db != null else {}
	var depth := biome.level if biome != null else 1
	var level: Dictionary = db.get_level_def(depth) if db != null else {}
	var light: Dictionary = level.get("floor_light", {})
	var detail := _biome_detail_color(depth, biome)
	detail = Color.from_string(str(light.get("color", "")), detail)
	detail.a = clampf(float(light.get("emission", detail.a)), 0.0, 1.0)
	var ore_colors: Dictionary = {}
	var ore_emission: Dictionary = {}
	var ore_archetypes: Dictionary = {}
	for id: int in ChunkData.MaterialType.values():
		if ChunkData.is_ore(id):
			var ore: Dictionary = db.get_ore_by_material(id) if db != null else {}
			ore_colors[id] = Color(str(ore["color"])) if ore.has("color") else _ore_color(id)
			ore_emission[id] = float(ore.get("emission_alpha", _ore_emission_alpha(id)))
			ore_archetypes[id] = int(ore.get("archetype", _ore_archetype(id)))
	return {
		"ore_colors": ore_colors, "ore_emission": ore_emission, "ore_archetypes": ore_archetypes,
		"rock": biome.rock_color if biome else MAT_COLOR_ROCK,
		"hard": biome.hard_rock_color if biome else MAT_COLOR_HARD_ROCK,
		"bedrock": biome.bedrock_color if biome else MAT_COLOR_BEDROCK,
		"floor": biome.floor_primary if biome else Color(0.20, 0.17, 0.15),
		"detail": detail,
		"mushroom_caps": str(light.get("shape", "")) == "mushroom",
		"scree": biome.scree_chance if biome else BiomeConfig.DEFAULT_SCREE_CHANCE,
		"ledge_strength": biome.wall_ledge_strength if biome else 0.7,
		"max_rocks": int(world.get("max_floor_rocks_per_chunk", MAX_FLOOR_ROCKS)),
		"max_dust": int(world.get("max_floor_dust_per_chunk", MAX_FLOOR_DUST)),
		"max_details": int(world.get("max_floor_details_per_chunk", MAX_FLOOR_DETAILS)),
		"cache_caps": use_cap_cache and _cap_cache_enabled,
	}


# This receives owned data for worker jobs and never accesses scene or render state.
static func calculate_chunk(data: ChunkData, settings: Dictionary, measure_cap: bool = false) -> Dictionary:
	var s0_cap_us: int = 0
	var s0_cap_calls: int = 0
	# Fill only corners used by a cap. Empty and sparse chunks avoid noise work.
	var cache_caps: bool = settings["cache_caps"]
	var cap_corners := PackedVector3Array()
	var cap_valid := PackedByteArray()
	if cache_caps:
		cap_corners.resize(ChunkData.GRID_SIZE * ChunkData.GRID_SIZE)
		cap_valid.resize(cap_corners.size())
	var wall_uv := PackedVector2Array()
	var wall_floor := PackedVector2Array()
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

	var scree_sites: Array[Vector4] = []
	var floor_rocks: Array[Transform3D] = []
	var floor_rock_colors: PackedColorArray = PackedColorArray()
	var floor_dust: Array[Transform3D] = []
	var floor_dust_colors: PackedColorArray = PackedColorArray()
	var floor_details: Array[Transform3D] = []
	var floor_detail_colors: PackedColorArray = PackedColorArray()

	var max_rocks: int = settings["max_rocks"]
	var max_dust: int = settings["max_dust"]
	var max_details: int = settings["max_details"]

	var chunk_origin := Vector3(
		data.chunk_coord.x * ChunkData.CHUNK_SIZE,
		0.0,
		data.chunk_coord.y * ChunkData.CHUNK_SIZE
	)
	var fn: FastNoiseLite = _new_facet_noise()
	var noise: FastNoiseLite = _new_rock_noise()
	var rock_col: Color = settings["rock"]
	var hard_col: Color = settings["hard"]
	var dust_base: Color = (settings["floor"] as Color).lerp(rock_col, 0.35)
	var scree_chance: float = settings["scree"]
	var ledge_strength: float = float(settings.get("ledge_strength", 0.7))
	var ore_colors: Dictionary = settings["ore_colors"]
	var ore_emission: Dictionary = settings["ore_emission"]
	var ore_archetypes: Dictionary = settings["ore_archetypes"]

	for cz in range(ChunkData.CHUNK_SIZE):
		for cx in range(ChunkData.CHUNK_SIZE):
			var cell_case: int = _get_cell_case(data, cx, cz)

			if cell_case == 0:
				var wx_i: int = int(chunk_origin.x) + cx
				var wz_i: int = int(chunk_origin.z) + cz
				var r_gate: float = _decor_hash(wx_i, wz_i, 11)
				if r_gate >= 0.16:
					continue
				if Vector2(float(wx_i) + 0.5, float(wz_i) + 0.5).length() <= 3.6:
					continue
				if data.get_liquid_level(cx, cz) >= ChunkData.DECOR_LIQUID_THRESHOLD:
					continue

				var near_wall: bool = _is_adjacent_to_wall(data, cx, cz)
				if not near_wall and r_gate >= 0.045:
					continue

				var r_kind: float = _decor_hash(wx_i, wz_i, 29)
				var ox_p: float = 0.20 + _decor_hash(wx_i, wz_i, 71) * 0.60
				var oz_p: float = 0.20 + _decor_hash(wx_i, wz_i, 97) * 0.60
				var yaw: float = _decor_hash(wx_i, wz_i, 131) * TAU

				if r_kind < 0.54:
					if floor_rocks.size() < max_rocks:
						var sc: float = 0.35 + _decor_hash(wx_i, wz_i, 113) * (0.48 if near_wall else 0.32)
						var pitch: float = (_decor_hash(wx_i, wz_i, 149) - 0.5) * 0.45
						var ppos := Vector3(float(cx) + ox_p, _floor_y_at(data, float(cx) + ox_p, float(cz) + oz_p) + 0.025 * sc, float(cz) + oz_p)
						var basis := Basis.from_euler(Vector3(pitch, yaw, 0.0)).scaled(Vector3(sc * 1.12, sc * 0.52, sc * 0.88))
						floor_rocks.append(Transform3D(basis, ppos))
						var rc: Color = rock_col.lerp(hard_col, _decor_hash(wx_i, wz_i, 167))
						rc = _shade_color(rc, 0.62 + r_kind * 0.35, 0.0)
						rc.a = 0.0
						floor_rock_colors.append(rc)
				elif r_kind < 0.84:
					if floor_dust.size() < max_dust:
						var dsc: float = 0.55 + _decor_hash(wx_i, wz_i, 241) * 0.65
						var dpos := Vector3(float(cx) + ox_p, _floor_y_at(data, float(cx) + ox_p, float(cz) + oz_p) + 0.015, float(cz) + oz_p)
						var dbasis := Basis.from_euler(Vector3(0.0, yaw, 0.0)).scaled(Vector3(dsc * 1.15, 0.50 + r_gate * 2.0, dsc))
						floor_dust.append(Transform3D(dbasis, dpos))
						var dc: Color = _shade_color(dust_base, 0.72 + r_gate * 0.8, 0.0)
						dc.a = 0.0
						floor_dust_colors.append(dc)
				else:
					if floor_details.size() < max_details:
						var bsc: float = 0.48 + _decor_hash(wx_i, wz_i, 331) * 0.55
						var bpitch: float = (_decor_hash(wx_i, wz_i, 359) - 0.5) * 0.28
						var bpos := Vector3(float(cx) + ox_p, _floor_y_at(data, float(cx) + ox_p, float(cz) + oz_p) + 0.055 * bsc, float(cz) + oz_p)
						var bbasis := Basis.from_euler(Vector3(bpitch, yaw, 0.0)).scaled(Vector3(bsc, bsc * 1.05, bsc))
						floor_details.append(Transform3D(bbasis, bpos))
						floor_detail_colors.append(settings["detail"])
				continue

			var segments: Array = [] if cell_case == 15 else SEGMENT_TABLE[cell_case]

			for seg in segments:
				var e1: int = seg[0]
				var e2: int = seg[1]

				var p1_2d: Vector3 = _edge_point_world(data, cx, cz, e1)
				var p2_2d: Vector3 = _edge_point_world(data, cx, cz, e2)
				var mat_id: int = _get_segment_material(data, cx, cz, e1, e2)
				var edge_mat1 := _wall_edge_material(data, cx, cz, e1)
				var edge_mat2 := _wall_edge_material(data, cx, cz, e2)
				var color1 := _wall_color(edge_mat1, settings)
				var color2 := _wall_color(edge_mat2, settings)

				var fh1: float = _floor_y_at(data, p1_2d.x, p1_2d.z)
				var fh2: float = _floor_y_at(data, p2_2d.x, p2_2d.z)
				var top1: float = _wall_top(fh1)
				var top2: float = _wall_top(fh2)

				var out1: Vector3 = _edge_outward(data, cx, cz, e1)
				var out2: Vector3 = _edge_outward(data, cx, cz, e2)
				# Узлы общей границы выбираются до смещения скалы шумом.
				var uv1 := (Vector2(p1_2d.x, p1_2d.z) + Vector2.ONE * 0.5) / ChunkData.GRID_SIZE
				var uv2 := (Vector2(p2_2d.x, p2_2d.z) + Vector2.ONE * 0.5) / ChunkData.GRID_SIZE
				# UV2.y разрешает декоративные прожилки на боковинах без руды.
				var mineral_mask := 0.0 if ChunkData.is_ore(mat_id) else 1.0
				var bottom1 := Vector2(fh1, edge_mat1 * mineral_mask)
				var bottom2 := Vector2(fh2, edge_mat2 * mineral_mask)
				var profile1 := _wall_edge_profile(p1_2d + chunk_origin, noise, ledge_strength, edge_mat1)
				var profile2 := _wall_edge_profile(p2_2d + chunk_origin, noise, ledge_strength, edge_mat2)
				var p1t: Vector3 = _wall_vertex(p1_2d, fh1, top1, 0, out1, noise, chunk_origin, profile1)
				var p2t: Vector3 = _wall_vertex(p2_2d, fh2, top2, 0, out2, noise, chunk_origin, profile2)
				for layer in range(LAYER_Y.size() - 1):
					var p1b: Vector3 = p1t
					var p2b: Vector3 = p2t
					p1t = _wall_vertex(p1_2d, fh1, top1, layer + 1, out1, noise, chunk_origin, profile1)
					p2t = _wall_vertex(p2_2d, fh2, top2, layer + 1, out2, noise, chunk_origin, profile2)

					var v0: Vector3 = p1b
					var v1: Vector3 = p2b
					var v2: Vector3 = p2t
					var v3: Vector3 = p1t
					var n1: Vector3 = (v2 - v0).cross(v1 - v0).normalized()
					var n2: Vector3 = (v3 - v0).cross(v2 - v0).normalized()
					if n1.length_squared() < 0.5 or n2.length_squared() < 0.5:
						continue

					var m_bot: float = LAYER_LIGHT[layer]
					var m_top: float = LAYER_LIGHT[layer + 1]

					var c1_bot := _shade_color(color1, m_bot, 0.0)
					var c1_top := _shade_color(color1, m_top, 0.0)
					var c2_bot := _shade_color(color2, m_bot, 0.0)
					var c2_top := _shade_color(color2, m_top, 0.0)

					wall_floor.append(bottom1); wall_floor.append(bottom2); wall_floor.append(bottom2)
					wall_floor.append(bottom1); wall_floor.append(bottom2); wall_floor.append(bottom1)
					wall_uv.append(uv1); wall_uv.append(uv2); wall_uv.append(uv2)
					wall_uv.append(uv1); wall_uv.append(uv2); wall_uv.append(uv1)
					vertices.append(v0); vertices.append(v1); vertices.append(v2)
					normals.append(n1); normals.append(n1); normals.append(n1)
					colors.append(c1_bot); colors.append(c2_bot); colors.append(c2_top)

					vertices.append(v0); vertices.append(v2); vertices.append(v3)
					normals.append(n2); normals.append(n2); normals.append(n2)
					colors.append(c1_bot); colors.append(c2_top); colors.append(c1_top)

				var cseg_dir: Vector3 = p2_2d - p1_2d
				if cseg_dir.length_squared() < 1e-8:
					continue
				var cnorm: Vector3 = Vector3.UP.cross(cseg_dir.normalized()).normalized()
				var c1b := Vector3(p1_2d.x, fh1, p1_2d.z)
				var c1t := Vector3(p1_2d.x, top1, p1_2d.z)
				var c2b := Vector3(p2_2d.x, fh2, p2_2d.z)
				var c2t := Vector3(p2_2d.x, top2, p2_2d.z)
				collision_verts.append(c1b); collision_verts.append(c2b); collision_verts.append(c2t)
				collision_verts.append(c1b); collision_verts.append(c2t); collision_verts.append(c1t)

				if not ChunkData.is_ore(mat_id) and cseg_dir.length_squared() > 0.36:
					var site := (p1_2d + p2_2d) * 0.5
					var world_site := site + chunk_origin
					if world_site.length_squared() > 4.4 * 4.4 and _decor_hash(floori(world_site.x), floori(world_site.z), 401) < scree_chance:
						scree_sites.append(Vector4(site.x, site.z, cnorm.x, cnorm.z))

				if ChunkData.is_ore(mat_id):
					var mid: Vector3 = (p1_2d + p2_2d) * 0.5
					var fh_mid: float = _floor_y_at(data, mid.x, mid.z)
					var oc: Color = ore_colors[mat_id]
					var em_alpha: float = ore_emission[mat_id]
					var archetype: int = ore_archetypes[mat_id]
					var packed: Color = Color(oc.r, oc.g, oc.b, em_alpha)
					var sdir: Vector3 = cseg_dir.normalized()
					var cnorm_yaw: float = atan2(cnorm.x, cnorm.z)
					var rs: int = abs(cx * 37 + cz * 17 + mat_id * 1013)

					if em_alpha >= 0.30 and ore_lights.size() < 3:
						var lpos := Vector3(mid.x + cnorm.x * 0.45, fh_mid + 0.85, mid.z + cnorm.z * 0.45)
						var too_close: bool = false
						for existing in ore_lights:
							if lpos.distance_squared_to(existing["pos"] as Vector3) < 25.0:
								too_close = true
								break
						if not too_close:
							ore_lights.append({
								"pos": lpos,
								"material": mat_id,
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
								cpos.y = fh_mid + ch_y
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
								mpos.y = fh_mid + mh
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
								bpos.y = fh_mid + bh
								var bsc: float = 0.70 + float((cx * 17 + cz * 29 + k * 37) % 100) / 100.0 * 0.80
								var byaw: float = cnorm_yaw + (float(k) - 0.5) * 0.90
								var bt: Transform3D = Transform3D(
									Basis.from_euler(Vector3(0.0, byaw, 0.0)).scaled(Vector3(bsc * 1.10, bsc * 0.75, bsc * 1.10)),
									bpos
								)
								ore_blobs.append(bt)
								ore_blob_colors.append(packed)

			var s0_cap: int = Time.get_ticks_usec() if measure_cap else -1
			if cache_caps:
				_add_cap_cached(data, cx, cz, cell_case, noise, chunk_origin, fn, cap_corners, cap_valid, vertices, normals, colors)
			else:
				_add_cap(data, cx, cz, cell_case, noise, chunk_origin, fn, vertices, normals, colors)
			if s0_cap >= 0:
				s0_cap_us += Time.get_ticks_usec() - s0_cap
				s0_cap_calls += 1
			wall_uv.resize(vertices.size())
			wall_floor.resize(vertices.size())

	_add_wall_scree(data, scree_sites, rock_col, hard_col, max_rocks, floor_rocks, floor_rock_colors)

	var arrays: Array = []
	if not vertices.is_empty():
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = vertices
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_COLOR] = colors
		arrays[Mesh.ARRAY_TEX_UV] = wall_uv
		arrays[Mesh.ARRAY_TEX_UV2] = wall_floor
	var result: Dictionary = _pack_result(arrays, collision_verts, ore_crystals, ore_crystal_colors,
		ore_metals, ore_metal_colors, ore_blobs, ore_blob_colors, ore_lights,
		floor_rocks, floor_rock_colors, floor_dust, floor_dust_colors, floor_details, floor_detail_colors)
	result["mushroom_caps"] = settings.get("mushroom_caps", false)
	if measure_cap and not arrays.is_empty():
		result["cap_stats"] = {"duration_us": s0_cap_us, "calls": s0_cap_calls}
	return result


static func publish_mesh(data: ChunkData, result: Dictionary) -> void:
	var arrays: Array = result["surface_arrays"]
	result.erase("surface_arrays")
	var cap_stats: Dictionary = result.get("cap_stats", {})
	result.erase("cap_stats")
	var mesh := ArrayMesh.new()
	if not arrays.is_empty():
		if MineTrace.enabled and not cap_stats.is_empty():
			MineTrace.mark(&"cap_total", MineTrace.chunk_fields(data.chunk_coord, data.chunk_version).merged(cap_stats))
		var started: int = MineTrace.start()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		if started >= 0:
			MineTrace.span(&"array_mesh_build_chunk", started, MineTrace.chunk_fields(data.chunk_coord, data.chunk_version))
	result["mesh"] = mesh


# Интерполяция по диагонали 00–11 из build_floor_mesh.
static func _scree_floor_y(data: ChunkData, pos: Vector2) -> float:
	var x := floori(pos.x)
	var z := floori(pos.y)
	var u := pos.x - x
	var v := pos.y - z
	var corner := data.get_floor_height(x + 1, z) if u > v else data.get_floor_height(x, z + 1)
	return (data.get_floor_height(x, z) * (1.0 - maxf(u, v))
		+ corner * absf(u - v) + data.get_floor_height(x + 1, z + 1) * minf(u, v))


# x,z центра и горизонтальная нормаль сегмента. Осыпь использует остаток бюджета FloorRocks.
static func _add_wall_scree(data: ChunkData, sites: Array[Vector4], rock: Color, hard: Color,
		limit: int, rocks: Array[Transform3D], colors: PackedColorArray) -> void:
	var origin := data.chunk_coord * ChunkData.CHUNK_SIZE
	# При заполнении бюджета распределяем приоритет по всему чанку.
	for i in range(sites.size()):
		if rocks.size() >= limit:
			break
		var pick := i + int(_decor_hash(origin.x, origin.y, 410 + i) * (sites.size() - i))
		var site := sites[pick]
		sites[pick] = sites[i]
		var wx := origin.x + floori(site.x)
		var wz := origin.y + floori(site.y)
		var outward := Vector2(site.z, site.w)
		var along := outward.orthogonal()
		var count := 3 + int(_decor_hash(wx, wz, 420) * 3.0)
		for k in range(count):
			if rocks.size() >= limit:
				break
			var salt := 430 + k * 8
			var size := 1.55 + _decor_hash(wx, wz, salt) * 0.65
			var offset := 0.24
			var side := 0.0
			if k > 0:
				size = 0.38 + _decor_hash(wx, wz, salt) * 0.76
				offset += _decor_hash(wx, wz, salt + 1) * 0.29
				side = (0.11 + 0.25 * _decor_hash(wx, wz, salt + 2)) * (-1.0 if k % 2 else 1.0)
			var pos := Vector2(site.x, site.y) + outward * offset + along * side
			if not Rect2(0, 0, ChunkData.CHUNK_SIZE, ChunkData.CHUNK_SIZE).has_point(pos):
				continue
			var gx := roundi(pos.x)
			var gz := roundi(pos.y)
			if data.get_density(gx, gz) >= ISO_LEVEL or data.get_liquid_level(gx, gz) >= ChunkData.DECOR_LIQUID_THRESHOLD:
				continue
			var yaw := _decor_hash(wx, wz, salt + 3) * TAU
			var tilt := (_decor_hash(wx, wz, salt + 4) - 0.5) * 0.55
			var basis := Basis.from_euler(Vector3(tilt, yaw, 0.0)).scaled_local(Vector3(1.15, 0.83, 0.75) * size)
			var y := _scree_floor_y(data, pos) + 0.012 * size
			rocks.append(Transform3D(basis, Vector3(pos.x, y, pos.y)))
			var color := rock.lerp(hard, _decor_hash(wx, wz, salt + 5))
			color = _shade_color(color, 0.58 + _decor_hash(wx, wz, salt + 6) * 0.32, 0.0)
			color.a = 0.0
			colors.append(color)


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
	arrays: Array,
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
		"surface_arrays": arrays,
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
	match mat_id:
		ChunkData.MaterialType.ORE_LUMIT, ChunkData.MaterialType.ORE_KRIOLIT, ChunkData.MaterialType.ORE_SINGULIT:
			return 0
		ChunkData.MaterialType.ORE_VYAZNIK, ChunkData.MaterialType.ORE_NEKRIT:
			return 2
		_:
			return 1


static func _ore_emission_alpha(mat_id: int) -> float:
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


# Реки и озёра генерируются до 145. Верхний диапазон хранит напор колодца.
static func liquid_surface_offset(level: int, full_depth: float = 1.25) -> float:
	var basin := LIQUID_SKIN + LIQUID_BASIN_LIFT * clampf(float(level - 15) / 110.0, 0.0, 1.0)
	return lerpf(basin, full_depth, clampf(float(level - 145) / 110.0, 0.0, 1.0))


# Меш и коллизия пола по floor_height (узел сетки = вершина). Строится на ВСЕ ячейки,
# даже под породой: пол строится один раз, а стену потом можно выкопать.
static func build_floor_mesh(data: ChunkData) -> Dictionary:
	var s0_started: int = MineTrace.start()
	var result: Dictionary = calculate_floor_mesh(data)
	publish_floor_mesh(data, result)
	if s0_started >= 0:
		MineTrace.span(&"build_floor_mesh", s0_started, MineTrace.chunk_fields(data.chunk_coord, data.chunk_version))
	return result


static func calculate_floor_mesh(data: ChunkData) -> Dictionary:
	var gs: int = ChunkData.GRID_SIZE
	var cs_i: int = ChunkData.CHUNK_SIZE
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()
	verts.resize(gs * gs)
	norms.resize(gs * gs)
	uvs.resize(gs * gs)
	for z in range(gs):
		for x in range(gs):
			var i: int = z * gs + x
			verts[i] = Vector3(float(x), data.get_floor_height(x, z), float(z))
			uvs[i] = Vector2(float(x), float(z))
			var hl: float = data.get_floor_height(maxi(x - 1, 0), z)
			var hr: float = data.get_floor_height(mini(x + 1, gs - 1), z)
			var hd: float = data.get_floor_height(x, maxi(z - 1, 0))
			var hu: float = data.get_floor_height(x, mini(z + 1, gs - 1))
			var dx: float = float(mini(x + 1, gs - 1) - maxi(x - 1, 0))
			var dz: float = float(mini(z + 1, gs - 1) - maxi(z - 1, 0))
			norms[i] = Vector3(-(hr - hl) / dx, 1.0, -(hu - hd) / dz).normalized()

	var indices := PackedInt32Array()
	var faces := PackedVector3Array()
	for z in range(cs_i):
		for x in range(cs_i):
			var i00: int = z * gs + x
			var i10: int = i00 + 1
			var i01: int = i00 + gs
			var i11: int = i01 + 1
			# Порядок (v00, v10, v11) — лицевая сторона вверх (по часовой при взгляде сверху).
			indices.append(i00); indices.append(i10); indices.append(i11)
			indices.append(i00); indices.append(i11); indices.append(i01)
			faces.append(verts[i00]); faces.append(verts[i10]); faces.append(verts[i11])
			faces.append(verts[i00]); faces.append(verts[i11]); faces.append(verts[i01])

	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices
	return {"arrays": arrays, "collision_faces": faces}


static func publish_floor_mesh(data: ChunkData, result: Dictionary) -> void:
	var mesh := ArrayMesh.new()
	var started: int = MineTrace.start()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, result["arrays"])
	result.erase("arrays")
	result["mesh"] = mesh
	if started >= 0:
		MineTrace.span(&"array_mesh_build_floor_mesh", started, MineTrace.chunk_fields(data.chunk_coord, data.chunk_version))


static func build_liquid_mesh(data: ChunkData) -> ArrayMesh:
	var s0_started: int = MineTrace.start()
	var db: Variant = _db()
	var depth := float(db.get_world_global().get("water_full_depth", 1.25)) if db != null else 1.25
	var arrays := calculate_liquid_mesh(data, depth)
	var mesh := publish_liquid_mesh(data, arrays)
	if s0_started >= 0:
		MineTrace.span(&"build_liquid_mesh", s0_started, MineTrace.chunk_fields(data.chunk_coord, data.chunk_version))
	return mesh


static func calculate_liquid_mesh(data: ChunkData, depth: float) -> Array:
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

			# At a water/lava boundary, interpolate each liquid only from its own nodes.
			var has_lava: bool = t00 == ChunkData.LiquidType.LAVA or t10 == ChunkData.LiquidType.LAVA or t11 == ChunkData.LiquidType.LAVA or t01 == ChunkData.LiquidType.LAVA
			var has_water: bool = t00 == ChunkData.LiquidType.WATER or t10 == ChunkData.LiquidType.WATER or t11 == ChunkData.LiquidType.WATER or t01 == ChunkData.LiquidType.WATER
			if has_water:
				_append_liquid_quad(data, cx, cz, depth, false,
					Vector4i(l00 if t00 == ChunkData.LiquidType.WATER else 0, l10 if t10 == ChunkData.LiquidType.WATER else 0,
						l11 if t11 == ChunkData.LiquidType.WATER else 0, l01 if t01 == ChunkData.LiquidType.WATER else 0),
					vertices, normals, colors)
			if has_lava:
				_append_liquid_quad(data, cx, cz, depth, true,
					Vector4i(l00 if t00 == ChunkData.LiquidType.LAVA else 0, l10 if t10 == ChunkData.LiquidType.LAVA else 0,
						l11 if t11 == ChunkData.LiquidType.LAVA else 0, l01 if t01 == ChunkData.LiquidType.LAVA else 0),
					vertices, normals, colors)

	if vertices.is_empty():
		return []
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	return arrays


static func _append_liquid_quad(data: ChunkData, x: int, z: int, depth: float, lava: bool,
		levels: Vector4i, vertices: PackedVector3Array, normals: PackedVector3Array, colors: PackedColorArray) -> void:
	var heights: Vector4i = levels.clampi(0, 145) if lava else levels
	var v0 := Vector3(x, data.get_floor_height(x, z) + liquid_surface_offset(heights.x, depth), z)
	var v1 := Vector3(x + 1, data.get_floor_height(x + 1, z) + liquid_surface_offset(heights.y, depth), z)
	var v2 := Vector3(x + 1, data.get_floor_height(x + 1, z + 1) + liquid_surface_offset(heights.z, depth), z + 1)
	var v3 := Vector3(x, data.get_floor_height(x, z + 1) + liquid_surface_offset(heights.w, depth), z + 1)
	var kind: float = 1.0 if lava else 0.0
	var c0 := Color(kind, float(levels.x) / 255.0, 0.0, 1.0)
	var c1 := Color(kind, float(levels.y) / 255.0, 0.0, 1.0)
	var c2 := Color(kind, float(levels.z) / 255.0, 0.0, 1.0)
	var c3 := Color(kind, float(levels.w) / 255.0, 0.0, 1.0)
	if not lava:
		var downhill := Vector2(v0.y + v3.y - v1.y - v2.y, v0.y + v1.y - v2.y - v3.y)
		# Ignore the height drop at dry corners so the shore does not look like an outflow.
		var wet: bool = mini(mini(levels.x, levels.y), mini(levels.z, levels.w)) >= 20
		var flow: Vector2 = (downhill * 2.0).limit_length() if wet else Vector2.ZERO
		var encoded: Vector2 = flow * 0.5 + Vector2(0.5, 0.5)
		c0.b = encoded.x
		c1.b = encoded.x
		c2.b = encoded.x
		c3.b = encoded.x
		c0.a = encoded.y
		c1.a = encoded.y
		c2.a = encoded.y
		c3.a = encoded.y

	vertices.append(v0); vertices.append(v1); vertices.append(v2)
	colors.append(c0); colors.append(c1); colors.append(c2)
	vertices.append(v0); vertices.append(v2); vertices.append(v3)
	colors.append(c0); colors.append(c2); colors.append(c3)
	for i in range(6):
		normals.append(Vector3.UP)


static func publish_liquid_mesh(data: ChunkData, arrays: Array) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	if arrays.is_empty():
		return mesh
	var s0_upload: int = MineTrace.start()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	if s0_upload >= 0:
		MineTrace.span(&"array_mesh_build_liquid_mesh", s0_upload, MineTrace.chunk_fields(data.chunk_coord, data.chunk_version))
	return mesh


# Обе смежные ячейки видят одинаковые узлы ребра, включая границу чанка.
static func _wall_edge_material(data: ChunkData, cx: int, cz: int, edge: int) -> int:
	for corner: int in _edge_corners(edge):
		var x: int = cx + [0, 1, 1, 0][corner]
		var z: int = cz + [0, 0, 1, 1][corner]
		if data.get_density(x, z) >= ISO_LEVEL:
			return data.get_material(x, z)
	return ChunkData.MaterialType.ROCK


static func _wall_color(mat: int, settings: Dictionary) -> Color:
	var color := _material_color(mat, settings)
	color.a = _material_roughness(mat)
	return color


static func _get_cell_case(data: ChunkData, cx: int, cz: int) -> int:
	var bl: int = 1 if data.get_density(cx,     cz    ) >= ISO_LEVEL else 0
	var br: int = 1 if data.get_density(cx + 1, cz    ) >= ISO_LEVEL else 0
	var c_tr: int = 1 if data.get_density(cx + 1, cz + 1) >= ISO_LEVEL else 0
	var tl: int = 1 if data.get_density(cx,     cz + 1) >= ISO_LEVEL else 0
	return (bl << 0) | (br << 1) | (c_tr << 2) | (tl << 3)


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


static func _offset_noise(base: Vector3, y: float, rn: FastNoiseLite, strength: float, world_origin: Vector3 = Vector3.ZERO) -> Vector3:
	if strength <= 0.0:
		return Vector3(base.x, y, base.z)
	var wx: float = base.x + world_origin.x
	var wz: float = base.z + world_origin.z
	var dx: float = rn.get_noise_3d(wx, y * 1.6, wz)
	var dz: float = rn.get_noise_3d(wz + 57.3, y * 1.6, wx + 131.7)
	var dy: float = 0.0
	if y > 0.1 and y < CAP_Y - 0.1:
		dy = rn.get_noise_3d(wx + 19.1, y * 1.8, wz + 83.4) * 0.13
	return Vector3(base.x + dx * strength, y + dy, base.z + dz * strength)


static func _ore_color(mat_id: int) -> Color:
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


static func _material_color(mat_id: int, settings: Dictionary) -> Color:
	if ChunkData.is_ore(mat_id):
		var rock: Color = settings["rock"]
		return rock.lerp(settings["ore_colors"][mat_id], 0.45)
	match mat_id:
		ChunkData.MaterialType.ROCK:
			return settings["rock"]
		ChunkData.MaterialType.HARD_ROCK:
			return settings["hard"]
		ChunkData.MaterialType.BEDROCK:
			return settings["bedrock"]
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


static func _add_cap_cached(
	data: ChunkData,
	cx: int, cz: int,
	cell_case: int,
	noise: FastNoiseLite,
	chunk_origin: Vector3,
	fn: FastNoiseLite,
	cap_corners: PackedVector3Array,
	cap_valid: PackedByteArray,
	vertices: PackedVector3Array,
	normals: PackedVector3Array,
	colors: PackedColorArray,
) -> void:
	if cell_case == 0 or not CAP_TABLE.has(cell_case):
		return

	for polygon_raw in CAP_TABLE[cell_case]:
		var poly_size: int = polygon_raw.size() / 2
		if poly_size < 3:
			continue
		var poly_verts: PackedVector3Array = PackedVector3Array()
		for vi in range(poly_size):
			var typ: int = polygon_raw[vi * 2]
			var idx: int = polygon_raw[vi * 2 + 1]
			var cp: Vector3
			if typ == 0:
				var corner_index: int = cz * ChunkData.GRID_SIZE + cx + CAP_CORNER_OFFSETS[idx]
				if cap_valid[corner_index] == 0:
					var x: int = cx + int(idx == 1 or idx == 2)
					var z: int = cz + int(idx >= 2)
					var pos := Vector3(x, 0.0, z)
					cp = _offset_noise(pos, CAP_Y, noise, LAYER_STRENGTH[-1], chunk_origin)
					cp.y = _wall_top(_floor_y_at(data, pos.x, pos.z))
					cap_corners[corner_index] = cp
					cap_valid[corner_index] = 1
				else:
					cp = cap_corners[corner_index]
			else:
				var pos: Vector3 = _edge_point_world(data, cx, cz, idx)
				cp = _offset_noise(pos, CAP_Y, noise, LAYER_STRENGTH[-1], chunk_origin)
				cp.y = _wall_top(_floor_y_at(data, pos.x, pos.z))
			poly_verts.append(cp)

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


# Control path retained for geometry comparisons and --mine-s2-off.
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
			var cp: Vector3 = _offset_noise(pos, CAP_Y, noise, LAYER_STRENGTH[-1], chunk_origin)
			cp.y = _wall_top(_floor_y_at(data, pos.x, pos.z))
			poly_verts.append(cp)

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
