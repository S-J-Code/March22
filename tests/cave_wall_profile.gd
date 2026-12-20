extends SceneTree

var noise := FastNoiseLite.new()


func _sample(cx: int) -> ChunkData:
	var data := ChunkData.new(Vector2i(cx, 0))
	for z in range(ChunkData.GRID_SIZE):
		for x in range(ChunkData.GRID_SIZE):
			data.set_floor_height(x, z, 0.02 * z)
			if z <= 7:
				data.set_density(x, z, 255)
				data.set_material(x, z, ChunkData.MaterialType.ROCK)
	# На общем ребре проверяем переход между породами и мокрый камень.
	var seam_x := 16 if cx == -1 else 0
	data.set_material(seam_x, 7, ChunkData.MaterialType.HARD_ROCK)
	data.set_liquid(seam_x, 8, ChunkData.LiquidType.WATER, 128)
	return data


func _vertices(result: Dictionary) -> PackedVector3Array:
	var mesh: ArrayMesh = result.mesh
	return mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]


func _seam(result: Dictionary, origin: float) -> PackedVector3Array:
	var points := PackedVector3Array()
	for v: Vector3 in _vertices(result):
		v.x += origin
		if absf(v.x) < 0.4 and v.z > 7.0 and not points.has(v):
			points.append(v)
	return points


func _check_scree() -> bool:
	var data := _sample(0)
	var wall := ChunkMesher.build_chunk(data, noise)
	var rocks: Array = wall.floor_rocks
	if rocks.size() != wall.floor_rock_colors.size() or rocks != ChunkMesher.build_chunk(data, noise).floor_rocks:
		return false
	var large := 0
	for stone: Transform3D in rocks:
		if stone.basis.x.length() > 1.5:
			large += 1
			if stone.origin.z < 7.5 or stone.origin.z > 8.0:
				return false
	for z in range(8):
		for x in range(ChunkData.GRID_SIZE):
			data.set_density(x, z, 0)
	for stone: Transform3D in ChunkMesher.build_chunk(data, noise).floor_rocks:
		if stone.basis.x.length() > 1.5:
			return false
	print("Scree anchors: ", large, ", total rocks: ", rocks.size())
	return large > 0


func _check_wall_liquid() -> bool:
	var data := _sample(0)
	var shader := load("res://shaders/cave_wall.gdshader") as Shader
	if not shader.get_shader_uniform_list().any(func(u): return u.name == "wall_liquid"):
		return false
	var wet := ChunkNode._wall_liquid_image(data)
	if not is_equal_approx(wet.get_pixel(0, 8).r, 128.0 / 255.0):
		return false
	for level: int in [32, 128, 210, 255]:
		data.set_liquid(0, 8, ChunkData.LiquidType.WATER, level)
		var encoded := ChunkNode._wall_liquid_image(data, 1.6).get_pixel(0, 8).b
		var height := lerpf(ChunkMesher.LIQUID_SKIN, 1.6, encoded)
		if absf(height - ChunkMesher.liquid_surface_offset(level, 1.6)) > 0.004:
			return false
	data.set_liquid(0, 8, ChunkData.LiquidType.LAVA, 255)
	var lava := ChunkNode._wall_liquid_image(data)
	if lava.get_pixel(0, 8) != Color.GREEN:
		return false
	data.set_liquid(0, 8, ChunkData.LiquidType.NONE, 0)
	return ChunkNode._wall_liquid_image(data).get_pixel(0, 8) == Color.BLACK


func _check_mineral_mask() -> bool:
	var data := _sample(0)
	var rock_mesh: ArrayMesh = ChunkMesher.build_chunk(data, noise).mesh
	var rock_uv: PackedVector2Array = rock_mesh.surface_get_arrays(0)[Mesh.ARRAY_TEX_UV2]
	data.set_material(8, 7, ChunkData.MaterialType.ORE_AURIT)
	var mixed_mesh: ArrayMesh = ChunkMesher.build_chunk(data, noise).mesh
	var mixed_uv: PackedVector2Array = mixed_mesh.surface_get_arrays(0)[Mesh.ARRAY_TEX_UV2]
	var contour_uv: PackedVector2Array = mixed_mesh.surface_get_arrays(0)[Mesh.ARRAY_TEX_UV]
	var ore_vertices := 0
	var rock_vertices := 0
	for i in rock_uv.size():
		if rock_uv[i].y < 0.5:
			continue
		var x := contour_uv[i].x * ChunkData.GRID_SIZE - 0.5
		if absf(x - 8.0) < 0.1:
			ore_vertices += 1
			if mixed_uv[i].y > 0.5:
				return false
		elif absf(x - 8.0) > 1.1:
			rock_vertices += 1
			if mixed_uv[i].y < 0.5:
				return false
	return ore_vertices > 0 and rock_vertices > 0


func _initialize() -> void:
	var data := _sample(-1)
	var left := ChunkMesher.build_chunk(data, noise)
	var right := ChunkMesher.build_chunk(_sample(0), noise)
	var a := _seam(left, -16.0)
	var b := _seam(right, 0.0)
	var valid: bool = a.size() == 6 and b.size() == 6 and left.collision_faces.size() == 96
	for p: Vector3 in a:
		var matched := false
		for q: Vector3 in b:
			if p.distance_to(q) < 0.00001:
				matched = true
		valid = valid and matched
	var left_mesh: ArrayMesh = left.mesh
	var right_mesh: ArrayMesh = right.mesh
	var left_colors: PackedColorArray = left_mesh.surface_get_arrays(0)[Mesh.ARRAY_COLOR]
	var right_colors: PackedColorArray = right_mesh.surface_get_arrays(0)[Mesh.ARRAY_COLOR]
	var left_normals: PackedVector3Array = left_mesh.surface_get_arrays(0)[Mesh.ARRAY_NORMAL]
	var right_normals: PackedVector3Array = right_mesh.surface_get_arrays(0)[Mesh.ARRAY_NORMAL]
	var left_vertices := _vertices(left)
	var right_vertices := _vertices(right)
	for i in left_vertices.size():
		var pos := left_vertices[i] - Vector3(16, 0, 0)
		if left_normals[i].y > 0.72 or absf(pos.x) >= 0.4 or pos.z <= 7.0:
			continue
		for j in right_vertices.size():
			if right_normals[j].y <= 0.72 and pos.distance_to(right_vertices[j]) < 0.00001:
				valid = valid and left_colors[i].is_equal_approx(right_colors[j])
	data.set_density(8, 7, 0)
	var cut := ChunkMesher.build_chunk(data, noise)
	valid = valid and _vertices(cut) != _vertices(left)
	valid = valid and _vertices(cut) == _vertices(ChunkMesher.build_chunk(data, noise))
	valid = valid and _check_scree() and _check_wall_liquid() and _check_mineral_mask()
	print("Wall profile ", valid, " seam ", a, " / ", b)
	quit(0 if valid else 1)
