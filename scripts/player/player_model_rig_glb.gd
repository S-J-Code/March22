class_name PlayerModelRigGLB extends PlayerModelRig
# GLB-тело поверх PlayerModelRig. Родитель по-прежнему считает позы, но на невидимых
# «прокси»-узлах; ноги берутся из клипов, а руки, голова и доворот торса переносятся
# с прокси на кости. Инструменты, рюкзак и колбы строит код родителя.
# Нет файла или нужных костей: строится старый процедурный риг.

static var model_path: String = "res://assets/models/player/player.glb"

const MODEL_YAW: float = PI            # glTF смотрит в +Z, проект — в -Z
const WALK_REF_SPEED: float = 2.5      # подобрать, чтобы ноги не скользили
const RUN_REF_SPEED: float = 5.0
const BONES: Dictionary = {
	"head": ["Head"],
	"arm_l": ["LeftArm"], "forearm_l": ["LeftForeArm"], "hand_l": ["LeftHand"],
	"arm_r": ["RightArm"], "forearm_r": ["RightForeArm"], "hand_r": ["RightHand"],
}
const CLIP_HINTS: Dictionary = {
	"idle": ["idle"], "walk": ["walk"], "run": ["run"],
	"sneak_idle": ["crouch_idle", "sneak_idle"], "sneak_walk": ["crouch_walk", "sneak"],
	"death": ["death", "dead", "dying"],
}

var clips: Dictionary = {}             # можно задать вручную: ключ -> имя клипа
var is_glb: bool = false
var _model: Node3D
var _skel: Skeleton3D
var _anim: AnimationPlayer
var _bones: Dictionary = {}
var _torso_sock: Node3D
var _head_sock: Node3D
var _arm_r_sock: Node3D
var _arm_weight: float = 0.0
var _clip: String = ""
var _posed: Array[Transform3D] = []    # позы костей после модификатора, для разреза
var _cut: Dictionary = {}              # ключи уже отрезанных костей


class PoseModifier extends SkeletonModifier3D:
	var rig: PlayerModelRigGLB
	func _process_modification_with_delta(_delta: float) -> void:
		if rig != null:
			rig._apply_pose(get_skeleton())


func _build_rig() -> void:
	if not _load_model():
		super._build_rig()
		return
	is_glb = true
	_torso_sock = _socket("spine", Transform3D(Basis.IDENTITY, Vector3(0.0, 0.88, 0.0)))
	_head_sock = _socket("head", Transform3D(Basis.IDENTITY, Vector3(0.0, 1.38, 0.0)))
	_arm_r_sock = _socket("arm_r", _limb_frame("arm_r", "forearm_r", "arm_r", 0.0))

	# Строители родителя крепят всё к _torso и _forearm_r: подставляем сокеты.
	_torso = _torso_sock
	_forearm_r = _socket("hand_r", _limb_frame("forearm_r", "hand_r", "hand_r", 0.26))
	_build_backpack_and_canisters()
	_build_pistol()
	_build_drill()
	_build_flamethrower()
	_build_pickaxe()
	_build_held_item_root()
	_build_patch()
	for sx in [-1.0, 1.0]:      # фонари шлема: видно, есть ли питание
		_add_cyl(_head_sock, 0.03, 0.03, 0.02, Vector3(sx * 0.18, 0.20, -0.10), _mat_lamp, Vector3(90, 0, 0))

	_build_proxies()
	var mod := PoseModifier.new()
	mod.rig = self
	_skel.add_child(mod)
	_play("idle", 1.0)


func _load_model() -> bool:
	if not ResourceLoader.exists(model_path):
		return false
	var packed := load(model_path) as PackedScene
	if packed == null:
		return false
	var model := packed.instantiate() as Node3D
	var skels := model.find_children("*", "Skeleton3D", true, false)
	var anims := model.find_children("*", "AnimationPlayer", true, false)
	if skels.is_empty() or anims.is_empty():
		push_warning("PlayerModelRigGLB: нет Skeleton3D или AnimationPlayer")
		model.free()
		return false
	_skel = skels[0] as Skeleton3D
	for key in BONES:
		var idx: int = -1
		for bone_name in BONES[key]:
			for prefix in ["", "mixamorig_"]:
				if idx < 0:
					idx = _skel.find_bone(prefix + bone_name)
		if idx < 0:
			push_warning("PlayerModelRigGLB: не найдена кость '%s'" % key)
			model.free()
			return false
		_bones[key] = idx
	# Грудь = ближайший к руке предок со «spine»/«chest» в имени: нумерация в ригах разная.
	var up: int = _skel.get_bone_parent(_bones["arm_l"])
	while up >= 0 and not (_skel.get_bone_name(up).to_lower().contains("spine") \
			or _skel.get_bone_name(up).to_lower().contains("chest")):
		up = _skel.get_bone_parent(up)
	if up < 0:
		push_warning("PlayerModelRigGLB: не найдена кость позвоночника")
		model.free()
		return false
	_bones["spine"] = up
	_model = model
	_model.rotation.y = MODEL_YAW
	add_child(_model)
	_anim = anims[0] as AnimationPlayer
	_detect_clips()
	return true


func _detect_clips() -> void:
	for key in CLIP_HINTS:
		for hint in CLIP_HINTS[key]:
			for anim_name in _anim.get_animation_list():
				var low := String(anim_name).to_lower()
				var crouch: bool = low.contains("crouch") or low.contains("sneak")
				if not clips.has(key) and low.contains(hint) and (key.begins_with("sneak") or not crouch):
					clips[key] = String(anim_name)
		if clips.has(key) and key != "death":
			_anim.get_animation(clips[key]).loop_mode = Animation.LOOP_LINEAR


func _skel_to_rig() -> Transform3D:
	var t := Transform3D.IDENTITY
	var n: Node3D = _skel
	while n != self:
		t = n.transform * t
		n = n.get_parent() as Node3D
	return t


func _rest_pos(key: String) -> Vector3:
	return _skel_to_rig() * _skel.get_bone_global_rest(_bones[key]).origin


# Система координат «как у процедурной руки»: -Y вдоль конечности, -Z вперёд.
func _limb_frame(from_key: String, to_key: String, anchor_key: String, back: float) -> Transform3D:
	var dir: Vector3 = (_rest_pos(to_key) - _rest_pos(from_key)).normalized()
	var y: Vector3 = -dir
	var z: Vector3 = (Vector3.BACK - y * Vector3.BACK.dot(y)).normalized()
	return Transform3D(Basis(y.cross(z), y, z), _rest_pos(anchor_key) - dir * back)


# Узел на кости, который в позе покоя стоит точно в desired (пространство рига).
func _socket(key: String, desired: Transform3D) -> Node3D:
	var att := BoneAttachment3D.new()
	_skel.add_child(att)
	att.bone_name = _skel.get_bone_name(_bones[key])
	var node := Node3D.new()
	att.add_child(node)
	var bone: Transform3D = _skel_to_rig() * _skel.get_bone_global_rest(_bones[key])
	node.transform = bone.affine_inverse() * desired
	return node


func _proxy(parent: Node3D, pos: Vector3) -> Node3D:
	var n := Node3D.new()
	n.position = pos
	parent.add_child(n)
	return n


func _build_proxies() -> void:
	_hips = _proxy(self, Vector3(0.0, 0.78, 0.0))
	_torso = _proxy(_hips, Vector3(0.0, 0.10, 0.0))
	_head = _proxy(_torso, Vector3(0.0, 0.50, 0.0))
	_arm_l = _proxy(_torso, Vector3(-0.30, 0.40, 0.0))
	_arm_r = _proxy(_torso, Vector3(0.30, 0.40, 0.0))
	_forearm_l = _proxy(_arm_l, Vector3(-0.03, -0.26, 0.0))
	_forearm_r = _proxy(_arm_r, Vector3(0.03, -0.26, 0.0))
	_leg_l = _proxy(_hips, Vector3(-0.13, -0.06, 0.0))
	_leg_r = _proxy(_hips, Vector3(0.13, -0.06, 0.0))
	_shin_l = _proxy(_leg_l, Vector3(0.0, -0.34, 0.0))
	_shin_r = _proxy(_leg_r, Vector3(0.0, -0.34, 0.0))


# Вызывается модификатором каждый кадр поверх клипа.
func _apply_pose(skel: Skeleton3D) -> void:
	var to_skel: Basis = _skel_to_rig().basis.orthonormalized().inverse()
	if not _is_dead_pose:
		var up: Vector3 = (to_skel * Vector3.UP).normalized()
		_rotate_bone(skel, _bones["spine"], Basis(up, _torso.rotation.y))
		var w: float = _arm_weight
		if w > 0.001:
			var torso: Basis = _hips.basis * _torso.basis
			for side in ["l", "r"]:
				var arm: Node3D = _arm_l if side == "l" else _arm_r
				var fore: Node3D = _forearm_l if side == "l" else _forearm_r
				var upper: Basis = torso * arm.basis.orthonormalized()
				_aim_bone(skel, _bones["arm_" + side], _bones["forearm_" + side],
					to_skel * (upper * Vector3.DOWN), w)
				_aim_bone(skel, _bones["forearm_" + side], _bones["hand_" + side],
					to_skel * (upper * fore.basis * Vector3.DOWN), w)
			var nod := Basis.from_euler(Vector3(_head.rotation.x, 0.0, _head.rotation.z))
			_rotate_bone(skel, _bones["head"], to_skel * nod * to_skel.inverse())
	# Расчленение: родитель «прячет» прокси, мы схлопываем кость.
	for pair in [[_arm_l, "arm_l"], [_arm_r, "arm_r"], [_head, "head"]]:
		if not (pair[0] as Node3D).visible and not _cut.has(pair[1]):
			skel.set_bone_pose_scale(_bones[pair[1]], Vector3.ONE * 0.001)
	_posed.resize(skel.get_bone_count())
	for i in skel.get_bone_count():
		_posed[i] = skel.get_bone_global_pose(i)


func _rotate_bone(skel: Skeleton3D, bone: int, rot: Basis) -> void:
	var pose: Transform3D = skel.get_bone_global_pose(bone)
	pose.basis = rot * pose.basis
	skel.set_bone_global_pose(bone, pose)


func _aim_bone(skel: Skeleton3D, bone: int, child: int, dir: Vector3, weight: float) -> void:
	var cur: Vector3 = skel.get_bone_global_pose(child).origin - skel.get_bone_global_pose(bone).origin
	var q := Quaternion(cur.normalized(), dir.normalized())
	_rotate_bone(skel, bone, Basis(Quaternion.IDENTITY.slerp(q, weight)))


func _play(key: String, speed: float) -> bool:
	var clip: String = clips.get(key, "")
	if _anim == null or clip == "":
		return false
	_anim.speed_scale = speed
	if clip != _clip or not _anim.is_playing():
		_clip = clip
		_anim.play(clip, 0.15)
	return true


func _drive_legs(speed: float, sprinting: bool, sneaking: bool, backward: bool) -> void:
	_model.rotation.y = MODEL_YAW + _hips.rotation.y
	var sign_: float = -1.0 if backward else 1.0
	if speed <= 0.25:
		if not (sneaking and _play("sneak_idle", 1.0)):
			_play("idle", 1.0)
	elif sneaking and _play("sneak_walk", sign_ * speed / WALK_REF_SPEED):
		pass
	elif sprinting and _play("run", sign_ * speed / RUN_REF_SPEED):
		pass
	else:
		_play("walk", sign_ * speed / WALK_REF_SPEED)


func update_animation_v2(
	delta: float,
	move_vel: Vector3,
	aim_dir: Vector3,
	is_sprinting: bool,
	on_floor: bool,
	vel_y: float,
	is_drilling: bool = false,
	is_firing_flamer: bool = false,
	is_sneaking: bool = false,
	is_exhausted: bool = false
) -> void:
	var phase: float = _walk_phase
	super.update_animation_v2(delta, move_vel, aim_dir, is_sprinting, on_floor, vel_y,
		is_drilling, is_firing_flamer, is_sneaking, is_exhausted)
	if not is_glb or _is_dead_pose:
		return
	var busy: bool = _equipped_tool != EquippedTool.NONE or _action_anim != ActionAnim.NONE \
		or _throw_swing_t > 0.0 or _melee_swing_t > 0.0
	_arm_weight = lerpf(_arm_weight, 1.0 if busy else 0.0, clampf(12.0 * delta, 0.0, 1.0))
	_drive_legs(Vector2(move_vel.x, move_vel.z).length(), is_sprinting, is_sneaking, _walk_phase < phase)


func update_zombie_animation(delta: float, horiz_speed: float, is_sprinting: bool,
		is_winding_up: bool, strike_timer: float) -> void:
	super.update_zombie_animation(delta, horiz_speed, is_sprinting, is_winding_up, strike_timer)
	if not is_glb:
		return
	_arm_weight = 1.0
	_drive_legs(horiz_speed, is_sprinting, false, false)


# Труп зомби: анимация больше не тикает, поэтому замораживаем позу.
func freeze_corpse() -> void:
	if _anim != null:
		_anim.pause()


func play_death_fall() -> void:
	if not is_glb or not clips.has("death"):
		super.play_death_fall()      # запасной вариант: валим весь риг набок
		freeze_corpse()
		return
	if _is_dead_pose:
		return
	_is_dead_pose = true
	set_action_anim(ActionAnim.NONE)
	set_equipped_tool(EquippedTool.NONE)
	_clip = ""
	_play("death", 1.0)


func reset_death_pose() -> void:
	super.reset_death_pose()
	if is_glb:
		_arm_weight = 0.0
		_clip = ""
		_play("idle", 1.0)


func apply_zombie_visuals() -> void:
	if not is_glb:
		super.apply_zombie_visuals()
		return
	# Наросты должны висеть на костях, а не на прокси.
	var keep: Array[Node3D] = [_torso, _head, _arm_r]
	_torso = _torso_sock
	_head = _head_sock
	_arm_r = _arm_r_sock
	super.apply_zombie_visuals()
	_torso = keep[0]
	_head = keep[1]
	_arm_r = keep[2]
	for node in _model.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		for i in mi.mesh.get_surface_count():
			var src := mi.get_active_material(i) as BaseMaterial3D
			if src != null:
				var mat := src.duplicate() as BaseMaterial3D
				mat.albedo_color = src.albedo_color * Color(0.45, 0.32, 0.62)
				mi.set_surface_override_material(i, mat)


# Отрезает руку или голову, соответствующую прокси-части. Возвращает летящий кусок
# (с метой "world_xform") или null: тогда вызывающий обрабатывает часть по-старому.
func cut_limb(part: Node3D) -> Node3D:
	if not is_glb:
		return null
	var key: String = ""
	if part == _arm_l:
		key = "arm_l"
	elif part == _arm_r:
		key = "arm_r"
	elif part == _head:
		key = "head"
	if key == "" or _cut.has(key):
		return null
	var bone: int = _bones[key]
	var pose: Array[Transform3D] = _posed
	if pose.size() != _skel.get_bone_count():
		pose = []
		for i in _skel.get_bone_count():
			pose.append(_skel.get_bone_global_pose(i))
	var joint: Vector3 = _skel.global_transform * pose[bone].origin
	var gib: Node3D = SkinnedLimbCutter.cut(
		_skel, _model.find_children("*", "MeshInstance3D", true, false), bone, pose)
	if gib == null:
		return null
	_cut[key] = true
	var radius: float = 0.09 if key == "head" else 0.07
	var flesh := _make_mat(Color(0.20, 0.13, 0.26), 0.55, 0.0)

	# Срез на куске и культя на теле, чтобы не было видно дыр.
	var center: Vector3 = (gib.get_meta("world_xform") as Transform3D).origin
	_add_sphere(gib, radius, Vector3.ONE, joint - center, flesh).layers = 2
	var att := BoneAttachment3D.new()
	_skel.add_child(att)
	att.bone_name = _skel.get_bone_name(_skel.get_bone_parent(bone))
	var stump := _add_sphere(att, radius, Vector3.ONE, Vector3.ZERO, flesh)
	stump.layers = 2
	stump.global_transform = Transform3D(Basis.IDENTITY, joint)

	# Наросты и фонари, сидевшие на этой части, улетают вместе с ней.
	var sock: Node3D = _head_sock if key == "head" else (_arm_r_sock if key == "arm_r" else null)
	if sock != null:
		for child in sock.get_children():
			if child is MeshInstance3D:
				var xf: Transform3D = (child as Node3D).global_transform
				sock.remove_child(child)
				gib.add_child(child)
				(child as Node3D).transform = Transform3D(xf.basis, xf.origin - center)
	return gib
