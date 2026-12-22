extends Node

# Real SurfaceChunkManager mesh, shader and height-map body, with a known saddle.
class TestManager extends SurfaceChunkManager:
	func _ready() -> void:
		pass

var failures: int = 0

func _ready() -> void:
	_run.call_deferred()

func _check(ok: bool, label: String) -> void:
	print("PASS " if ok else "FAIL ", label)
	if not ok:
		failures += 1

func _run() -> void:
	var vp := SubViewport.new()
	vp.size = Vector2i(256, 256)
	vp.world_3d = World3D.new()
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(vp)
	var manager := TestManager.new()
	manager.params = SurfaceTerrain.make_params(220322, {"terrain": {"grid_res": 9, "chunk_size": 8.0}})
	manager._build_shared_assets({})
	manager._last_center_coord = Vector2i.ZERO
	vp.add_child(manager)
	var heights := PackedFloat32Array()
	heights.resize(81)
	for z in range(9):
		for x in range(9):
			heights[z * 9 + x] = float((x * 7 + z * 11 + x * z * 3) % 9) * 0.25
	heights[3 * 9 + 3] = 2.0
	var bordered := PackedFloat32Array()
	bordered.resize(121)
	for z in range(9):
		for x in range(9):
			bordered[(z + 1) * 11 + x + 1] = heights[z * 9 + x]
	manager._instantiate_chunk_node({"coord": Vector2i.ZERO, "tex_w": 11, "tex_heights": bordered, "col_heights": heights})
	var arrays := manager._shared_grid_mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	_check(normals.size() == verts.size() and normals[0].dot(Vector3.UP) > 0.999, "grid supplies upward base normals (count=%d, n=%s)" % [normals.size(), normals[0] if not normals.is_empty() else Vector3.ZERO])
	var wrong: int = 0
	for i in range(0, indices.size(), 3):
		var a: Vector3 = verts[indices[i]]
		var b: Vector3 = verts[indices[i + 1]]
		var c: Vector3 = verts[indices[i + 2]]
		# Godot uses clockwise front faces: cross product points away from the front.
		if (b - a).cross(c - a).y >= 0.0:
			wrong += 1
	_check(wrong == 0, "clockwise upward-facing triangles (wrong=%d/%d)" % [wrong, indices.size() / 3])
	await get_tree().physics_frame
	await get_tree().physics_frame
	for sample in [Vector2(2.25, 2.25), Vector2(2.75, 2.75), Vector2(2.75, 2.25)]:
		var point: Vector2 = sample
		var q := PhysicsRayQueryParameters3D.create(Vector3(point.x, 10.0, point.y), Vector3(point.x, -10.0, point.y), 2)
		var hit: Dictionary = vp.world_3d.direct_space_state.intersect_ray(q)
		var expected: float = _mesh_height(point, verts, indices, heights)
		var actual: float = (hit.position as Vector3).y if not hit.is_empty() else -999.0
		_check(is_equal_approx(expected, actual), "mesh/physics %s: mesh=%.3f physics=%.3f" % [point, expected, actual])
	var mismatches: int = 0
	for z in range(8):
		for x in range(8):
			for offset in [Vector2(0.25, 0.25), Vector2(0.75, 0.75), Vector2(0.75, 0.25)]:
				var pt := Vector2(x, z) + (offset as Vector2)
				var ray := PhysicsRayQueryParameters3D.create(Vector3(pt.x, 10, pt.y), Vector3(pt.x, -10, pt.y), 2)
				var result := vp.world_3d.direct_space_state.intersect_ray(ray)
				if result.is_empty() or not is_equal_approx((result.position as Vector3).y, _mesh_height(pt, verts, indices, heights)):
					mismatches += 1
	_check(mismatches == 0, "192 relief samples match collision (mismatches=%d)" % mismatches)
	if DisplayServer.get_name() != "headless":
		var world_environment := WorldEnvironment.new()
		var env := Environment.new()
		env.background_mode = Environment.BG_COLOR
		env.background_color = Color.MAGENTA
		env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
		env.ambient_light_color = Color.WHITE
		env.ambient_light_energy = 1.0
		world_environment.environment = env
		vp.add_child(world_environment)
		var cam := Camera3D.new()
		cam.projection = Camera3D.PROJECTION_ORTHOGONAL
		cam.size = 6.0
		cam.position = Vector3(4, 20, 4)
		cam.rotation_degrees.x = -90.0
		vp.add_child(cam)
		cam.current = true
		for i in range(6):
			await RenderingServer.frame_post_draw
		var above := vp.get_texture().get_image()
		var top_pixel := above.get_pixel(128, 128)
		above.save_png("user://surface_above.png")
		cam.position.y = -20.0
		cam.rotation_degrees.x = 90.0
		for i in range(6):
			await RenderingServer.frame_post_draw
		var below := vp.get_texture().get_image()
		var bottom_pixel := below.get_pixel(128, 128)
		below.save_png("user://surface_below.png")
		print("TOP ", top_pixel, " BOTTOM ", bottom_pixel)
		_check(not _background(top_pixel) and _background(bottom_pixel), "Forward+ ground visible above, culled below")
	print("RESULT failures=", failures)
	get_tree().quit(1 if failures else 0)

func _background(c: Color) -> bool:
	return c.r > 0.5 and c.b > 0.5 and c.g < 0.4

func _mesh_height(point: Vector2, verts: PackedVector3Array, indices: PackedInt32Array, heights: PackedFloat32Array) -> float:
	for i in range(0, indices.size(), 3):
		var a := Vector2(verts[indices[i]].x, verts[indices[i]].z)
		var b := Vector2(verts[indices[i + 1]].x, verts[indices[i + 1]].z)
		var c := Vector2(verts[indices[i + 2]].x, verts[indices[i + 2]].z)
		var den: float = (b - a).cross(c - a)
		var u: float = (point - a).cross(c - a) / den
		var v: float = (b - a).cross(point - a) / den
		if u >= -0.0001 and v >= -0.0001 and u + v <= 1.0001:
			return heights[indices[i]] * (1.0 - u - v) + heights[indices[i + 1]] * u + heights[indices[i + 2]] * v
	return -999.0
