class_name SkinnedLimbCutter extends RefCounted
# Разрезает скиннед-сетку по весам костей: треугольники конечности убираются из тела,
# а их копия запекается в текущей позе в отдельный статичный узел (кусок для gib).

# pose: глобальные позы костей (в пространстве скелета) на момент удара.
# Возвращает узел с метой "world_xform" или null, если резать нечего.
static func cut(skel: Skeleton3D, meshes: Array, root_bone: int, pose: Array[Transform3D]) -> Node3D:
	var limb_bones: Dictionary = {}
	for i in skel.get_bone_count():
		var b: int = i
		while b >= 0:
			if b == root_bone:
				limb_bones[i] = true
				break
			b = skel.get_bone_parent(b)

	var pieces: Array = []   # [arrays, material]
	var lo := Vector3.INF
	var hi := -Vector3.INF
	for mi: MeshInstance3D in meshes:
		if mi.mesh == null:
			continue
		var bind_bone := PackedInt32Array()
		var bind_xf: Array[Transform3D] = []
		if mi.skin != null:
			for i in mi.skin.get_bind_count():
				var bone: int = mi.skin.get_bind_bone(i)
				var bind_name: String = mi.skin.get_bind_name(i)
				if bind_name != "":
					bone = skel.find_bone(bind_name)
				bind_bone.append(maxi(bone, 0))
				bind_xf.append(mi.skin.get_bind_pose(i))
		else:
			for i in skel.get_bone_count():
				bind_bone.append(i)
				bind_xf.append(skel.get_bone_global_rest(i).affine_inverse())
		var skinning: Array[Transform3D] = []
		for i in bind_bone.size():
			skinning.append(pose[bind_bone[i]] * bind_xf[i])

		var old_mesh: Mesh = mi.mesh
		var body := ArrayMesh.new()
		var body_overrides: Array[Material] = []
		var changed := false
		for s in old_mesh.get_surface_count():
			var arrays: Array = old_mesh.surface_get_arrays(s)
			var material: Material = mi.get_active_material(s)
			var flags: int = 0
			if old_mesh is ArrayMesh:
				flags = (old_mesh as ArrayMesh).surface_get_format(s) & Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS
			var keep := PackedInt32Array()
			var taken := PackedInt32Array()
			var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var index: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
			if index.is_empty():
				index = PackedInt32Array(range(verts.size()))
			if arrays[Mesh.ARRAY_BONES] == null or arrays[Mesh.ARRAY_WEIGHTS] == null:
				keep = index
			else:
				var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
				var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
				var per: int = bones.size() / verts.size()
				var limb_weight := PackedFloat32Array()
				limb_weight.resize(verts.size())
				for v in verts.size():
					for k in per:
						if limb_bones.has(bind_bone[bones[v * per + k]]):
							limb_weight[v] += weights[v * per + k]
				for t in range(0, index.size(), 3):
					var sum: float = limb_weight[index[t]] + limb_weight[index[t + 1]] + limb_weight[index[t + 2]]
					if sum > 1.5:
						taken.append_array(index.slice(t, t + 3))
					else:
						keep.append_array(index.slice(t, t + 3))

				if not taken.is_empty():
					changed = true
					var piece: Array = _bake(arrays, taken, per, skinning, skel.global_transform)
					for p: Vector3 in piece[Mesh.ARRAY_VERTEX]:
						lo = lo.min(p)
						hi = hi.max(p)
					pieces.append([piece, material])

			if not keep.is_empty():
				var rest: Array = arrays.duplicate()
				rest[Mesh.ARRAY_INDEX] = keep
				body.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, rest, [], {}, flags)
				body.surface_set_material(body.get_surface_count() - 1, old_mesh.surface_get_material(s))
				body_overrides.append(mi.get_surface_override_material(s))
		if changed:
			mi.mesh = body          # меняется только этот экземпляр, общий ресурс цел
			for s in body_overrides.size():
				mi.set_surface_override_material(s, body_overrides[s])

	if pieces.is_empty():
		return null
	var center: Vector3 = (lo + hi) * 0.5
	var gib := Node3D.new()
	gib.name = "LimbGib"
	for piece in pieces:
		var arrays: Array = piece[0]
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		for i in verts.size():
			verts[i] -= center
		arrays[Mesh.ARRAY_VERTEX] = verts
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh.surface_set_material(0, piece[1])
		var out := MeshInstance3D.new()
		out.mesh = mesh
		out.layers = 2
		gib.add_child(out)
	gib.set_meta("world_xform", Transform3D(Basis.IDENTITY, center))
	return gib


# Скиннинг на CPU только для взятых вершин; результат в мировых координатах.
static func _bake(arrays: Array, taken: PackedInt32Array, per: int,
		skinning: Array[Transform3D], to_world: Transform3D) -> Array:
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL] if arrays[Mesh.ARRAY_NORMAL] != null else PackedVector3Array()
	var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV] if arrays[Mesh.ARRAY_TEX_UV] != null else PackedVector2Array()
	var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
	var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
	var out_v := PackedVector3Array()
	var out_n := PackedVector3Array()
	var out_uv := PackedVector2Array()
	var out_i := PackedInt32Array()
	var remap: Dictionary = {}
	for old in taken:
		if not remap.has(old):
			remap[old] = out_v.size()
			var p := Vector3.ZERO
			var n := Vector3.ZERO
			var total := 0.0
			for k in per:
				var w: float = weights[old * per + k]
				if w > 0.0:
					var xf: Transform3D = skinning[bones[old * per + k]]
					p += (xf * verts[old]) * w
					if not normals.is_empty():
						n += (xf.basis * normals[old]) * w
					total += w
			out_v.append(to_world * (p / maxf(total, 0.0001)))
			if not normals.is_empty():
				out_n.append((to_world.basis * n).normalized())
			if not uvs.is_empty():
				out_uv.append(uvs[old])
		out_i.append(remap[old])
	var res: Array = []
	res.resize(Mesh.ARRAY_MAX)
	res[Mesh.ARRAY_VERTEX] = out_v
	res[Mesh.ARRAY_INDEX] = out_i
	if not out_n.is_empty():
		res[Mesh.ARRAY_NORMAL] = out_n
	if not out_uv.is_empty():
		res[Mesh.ARRAY_TEX_UV] = out_uv
	return res
