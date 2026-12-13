extends SceneTree

func _initialize() -> void:
	var path := "res://assets/models/player/player.glb"
	var packed := load(path) as PackedScene
	if packed == null:
		push_error("Cannot load " + path)
		quit(1)
		return
	var n := packed.instantiate()
	_dump(n, 0)
	n.free()
	quit()

func _dump(n: Node, depth: int) -> void:
	var pad := "  ".repeat(depth)
	print(pad, n.name, " [", n.get_class(), "]")
	if n is Node3D:
		print(pad, " transform=", n.transform)
	if n is Skeleton3D:
		for i in n.get_bone_count():
			print(pad, " bone ", i, " ", n.get_bone_name(i), " parent=", n.get_bone_parent(i), " rest=", n.get_bone_global_rest(i).origin)
	if n is MeshInstance3D and n.mesh != null:
		print(pad, " aabb=", n.get_aabb(), " surfaces=", n.mesh.get_surface_count())
	if n is AnimationPlayer:
		for a in n.get_animation_list():
			var anim: Animation = n.get_animation(a)
			print(pad, " clip '", a, "' len=", anim.length, " loop=", anim.loop_mode)
			for t in anim.get_track_count():
				if anim.track_get_type(t) == Animation.TYPE_POSITION_3D and anim.track_get_key_count(t) > 1:
					var first: Vector3 = anim.track_get_key_value(t, 0)
					var lo := first
					var hi := first
					for k in anim.track_get_key_count(t):
						var v: Vector3 = anim.track_get_key_value(t, k)
						lo = lo.min(v)
						hi = hi.max(v)
					if (hi - lo).length() > 0.02:
						print(pad, "   movement ", anim.track_get_path(t), " range=", hi - lo)
	for child in n.get_children():
		_dump(child, depth + 1)
