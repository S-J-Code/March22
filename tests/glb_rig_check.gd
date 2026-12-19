extends SceneTree
const FIXTURE_PATH: String = "user://glb_rig_check_fixture.tscn"
var fails := 0
func ok(c: bool, m: String) -> void:
	print(("OK   " if c else "FAIL ") + m)
	if not c: fails += 1

func fake_model() -> void:
	var root_ := Node3D.new(); root_.name = "Fake"
	var s := Skeleton3D.new(); s.name = "Skeleton3D"; root_.add_child(s); s.owner = root_
	# Т-поза, лицо в +Z, левая рука в +X
	var b := [["Hips","",Vector3(0,.95,0)],["Spine","Hips",Vector3(0,1.15,0)],["Head","Spine",Vector3(0,1.5,0)],
		["LeftArm","Spine",Vector3(.2,1.38,0)],["LeftForeArm","LeftArm",Vector3(.48,1.38,0)],["LeftHand","LeftForeArm",Vector3(.74,1.38,0)],
		["RightArm","Spine",Vector3(-.2,1.38,0)],["RightForeArm","RightArm",Vector3(-.48,1.38,0)],["RightHand","RightForeArm",Vector3(-.74,1.38,0)]]
	var pos := {}
	for e in b:
		var i := s.add_bone("mixamorig_" + e[0]); pos[e[0]] = e[2]
		var p: Vector3 = Vector3.ZERO
		if e[1] != "": s.set_bone_parent(i, s.find_bone("mixamorig_" + e[1])); p = pos[e[1]]
		s.set_bone_rest(i, Transform3D(Basis(), e[2] - p)); s.reset_bone_pose(i)
	# Скиннед-сетка: по кубику на каждую кость
	var st := SurfaceTool.new(); st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var cube := BoxMesh.new(); cube.size = Vector3.ONE * 0.1
	var ca := cube.surface_get_arrays(0)
	var skin := Skin.new()
	for i in s.get_bone_count():
		skin.add_named_bind(s.get_bone_name(i), s.get_bone_global_rest(i).affine_inverse())
		for idx in ca[Mesh.ARRAY_INDEX]:
			st.set_bones(PackedInt32Array([i, 0, 0, 0])); st.set_weights(PackedFloat32Array([1, 0, 0, 0]))
			st.set_normal(ca[Mesh.ARRAY_NORMAL][idx])
			st.add_vertex(ca[Mesh.ARRAY_VERTEX][idx] + s.get_bone_global_rest(i).origin)
	var body := MeshInstance3D.new(); body.name = "Body"; body.mesh = st.commit(); body.skin = skin
	s.add_child(body); body.owner = root_; body.skeleton = NodePath("..")
	var ap := AnimationPlayer.new(); ap.name = "AnimationPlayer"; root_.add_child(ap); ap.owner = root_
	var lib := AnimationLibrary.new()
	for n in ["Idle", "Walking", "Running", "Dead"]:
		var a := Animation.new(); a.length = 1.0
		var t := a.add_track(Animation.TYPE_POSITION_3D)
		a.track_set_path(t, "Skeleton3D:mixamorig_Hips"); a.position_track_insert_key(t, 0.0, Vector3(0,.95,0))
		lib.add_animation(n, a)
	ap.add_animation_library("", lib)
	var p := PackedScene.new(); p.pack(root_)
	ResourceSaver.save(p, FIXTURE_PATH); root_.free()

func frames(r: PlayerModelRig, n: int, vel := Vector3.ZERO) -> void:
	for i in n:
		r.update_animation_v2(0.05, vel, Vector3.FORWARD, false, true, 0.0)
		await process_frame

func _initialize() -> void:
	fake_model()
	PlayerModelRigGLB.model_path = FIXTURE_PATH
	var r := PlayerModelRigGLB.new(); root.add_child(r)
	await process_frame
	ok(r.is_glb, "GLB-режим включён")
	ok(r._motion == null, "без костей ног риг использует клипы")
	ok(r.clips.get("walk") == "Walking" and r.clips.get("death") == "Dead", "клипы найдены: %s" % r.clips)
	for t in [[PlayerModelRig.EquippedTool.PISTOL, "get_pistol_muzzle_world_pos"], [PlayerModelRig.EquippedTool.DRILL, "get_drill_nozzle_world_pos"], [PlayerModelRig.EquippedTool.FLAMETHROWER, "get_flamer_muzzle_world_pos"]]:
		r.set_equipped_tool(t[0]); await frames(r, 40)
		var m: Vector3 = r.call(t[1])
		ok(m.z < -0.25 and m.x > -0.15 and m.y > 0.6 and m.y < 1.6, "%s впереди и справа: %s" % [t[1], m])
		r.set_left_hand(true)
		await frames(r, 10)
		var left: Vector3 = r.call(t[1])
		ok(left.x < 0.0 and left.z < -0.25, "left-hand muzzle: %s" % left)
		r.set_left_hand(false)
	await frames(r, 10, Vector3(0, 0, -3))
	ok(r._anim.current_animation == "Walking" and r._anim.speed_scale > 0, "ходьба вперёд")
	await frames(r, 10, Vector3(0, 0, 3))
	ok(r._anim.speed_scale < 0, "пятится: клип назад")
	await frames(r, 20, Vector3(3, 0, 0))
	ok(absf(r._model.rotation.y - PlayerModelRigGLB.MODEL_YAW) > 0.5, "стрейф: таз развёрнут")
	r.set_back_containers(true, 0.5, true, 0.5, true)
	r.set_action_anim(PlayerModelRig.ActionAnim.PATCH_SUIT); await frames(r, 20)
	r.play_death_fall(); await process_frame
	ok(r._anim.current_animation == "Dead", "смерть")
	r.reset_death_pose(); await process_frame
	ok(r._anim.current_animation == "Idle", "воскрешение")
	var z := PlayerModelRigGLB.new(); root.add_child(z); await process_frame
	z.apply_zombie_visuals()
	for i in 10:
		z.update_zombie_animation(0.05, 2.0, false, false, 0.0); await process_frame
	ok(z._bio_growths.size() == 6 and z._bio_growths[0].get_parent() == z._torso_sock, "наросты на костях")
	var body := z._model.find_children("*", "MeshInstance3D", true, false)[0] as MeshInstance3D
	var shared: Mesh = body.mesh
	var before: int = body.mesh.surface_get_arrays(0)[Mesh.ARRAY_INDEX].size() if body.mesh.surface_get_arrays(0)[Mesh.ARRAY_INDEX] != null else body.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX].size()
	var gib := z.cut_limb(z._arm_r)
	ok(gib != null, "рука отрезана")
	var after: int = body.mesh.surface_get_arrays(0)[Mesh.ARRAY_INDEX].size()
	var part: int = gib.get_child(0).mesh.surface_get_arrays(0)[Mesh.ARRAY_INDEX].size()
	ok(after + part == before and part == 36 * 3, "треугольники: было %d, тело %d, кусок %d" % [before, after, part])
	var c: Vector3 = gib.get_meta("world_xform").origin
	ok(c.x > 0.1 and c.y > 0.4 and c.y < 1.6, "кусок там, где правая рука: %s" % c)
	var fresh := (load(FIXTURE_PATH) as PackedScene).instantiate()
	ok(fresh.get_node("Skeleton3D/Body").mesh == shared and body.mesh != shared, "общий ресурс не тронут")
	fresh.free()
	ok(z.cut_limb(z._arm_r) == null, "повторно не режется")
	var head := z.cut_limb(z._head)
	ok(head != null and head.get_child_count() >= 4, "голова с наростами: %d узлов" % (head.get_child_count() if head else 0))
	root.add_child(gib); gib.global_transform = gib.get_meta("world_xform"); root.add_child(head)
	for p in z.get_dismemberable_parts(): p.visible = false
	await process_frame; z.freeze_corpse()
	PlayerModelRigGLB.model_path = "res://nope.glb"
	var f := PlayerModelRigGLB.new(); root.add_child(f); await process_frame
	ok(not f.is_glb and f._hips.get_child_count() > 0, "без файла строится старый риг")
	print("провалов: ", fails); quit(fails)
