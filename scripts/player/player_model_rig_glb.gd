class_name PlayerModelRigGLB extends PlayerModelRig
# GLB-тело поверх PlayerModelRig. Родитель по-прежнему считает позы, но на невидимых
# «прокси»-узлах; ноги берутся из клипов или IK, а руки, голова и доворот торса переносятся
# с прокси на кости. Инструменты, рюкзак и колбы строит код родителя.
# Нет файла или нужных костей: строится старый процедурный риг.

static var model_path: String = "res://assets/models/player/player.glb"
static var hand_scene_path: String = "res://scenes/player_hand_attachments.tscn"
static var idle_animation_path: String = "res://animations/player_idle.tres"
static var walk_animation_path: String = "res://animations/player_walk.tres"

const LIMB_CUTTER = preload("res://scripts/player/skinned_limb_cutter.gd")
const ProceduralMotion = preload("res://scripts/player/player_procedural_motion.gd")
const BACKPACK_MODEL_PATH := "res://assets/models/equipment/backpack.glb"
const DRILL_MODEL_PATH := "res://assets/models/equipment/disintegrator.glb"
const BATTERY_MODEL_PATH := "res://assets/models/equipment/battery.glb"
const MODEL_YAW: float = PI            # glTF смотрит в +Z, проект — в -Z
const WALK_REF_SPEED: float = 2.5      # подобрать, чтобы ноги не скользили
const RUN_REF_SPEED: float = 5.0
const SPRINT_LEAN: float = deg_to_rad(14.0)
const IDLE_SPEED: float = 0.25
const SUFFOCATION_CYCLE_SEC: float = 3.4
const ELBOW_CLEARANCE: float = 0.315 # от оси груди до центра налокотника, м
const VISOR_MASK_PATH := "res://assets/models/player/player_visor_mask.png"
const VISOR_GLOW := Color(0.25, 0.78, 1.0)
const VISOR_ENERGY: float = 1.65
const VISOR_CLEARCOAT: float = 0.72
const VISOR_COAT_ROUGHNESS: float = 0.18
const LOCAL_SUIT_FILL_MASK: int = 1 << 18
const BONES: Dictionary = {
	"head": ["Head"],
	"arm_l": ["LeftArm"], "forearm_l": ["LeftForeArm"], "hand_l": ["LeftHand"],
	"arm_r": ["RightArm"], "forearm_r": ["RightForeArm"], "hand_r": ["RightHand"],
}
const CLIP_HINTS: Dictionary = {
	"idle": ["idle"], "walk": ["walking", "walk"], "run": ["run"],
	"unsteady_walk": ["unsteady_walk", "unsteady walk"],
	"sneak_idle": ["crouch_idle", "sneak_idle"], "sneak_walk": ["crouch_walk", "sneak"],
	"death": ["death", "dead", "dying"],
}

var oxygen_starved: bool = false
var use_custom_idle: bool = true      # зомби оставляем прежнюю стойку
var use_custom_walk: bool = true      # зомби оставляем прежнюю походку
var clips: Dictionary = {}             # можно задать вручную: ключ -> имя клипа
var is_glb: bool = false
var _model: Node3D
var _visor_materials: Array[StandardMaterial3D] = []
var _local_suit_fill: OmniLight3D
var _local_wear_material: ShaderMaterial
var _suit_dirt: float = 0.0
var _suit_wetness: float = 0.0
var _shown_suit_wear := Vector3.ZERO
static var _equipment_finishes: Dictionary = {}
var _skel: Skeleton3D
var _anim: AnimationPlayer
var _bones: Dictionary = {}
var _torso_sock: Node3D
var _head_sock: Node3D
var _arm_r_sock: Node3D
var _left_hand: bool = false
var _hand_sockets: Array[Node3D] = []
var _rest_offsets: Dictionary = {}
var _arm_weight: float = 0.0
var _clip: String = ""
var _posed: Array[Transform3D] = []    # позы костей после модификатора, для разреза
var _cut: Dictionary = {}              # ключи уже отрезанных костей
var _left_grips: Dictionary = {}
var _grip_nodes: Dictionary = {}
var _hand_scene_grips: Dictionary = {} # трансформации Grip_* из редакторской сцены
var _motion: ProceduralMotion
var _pelvis: int
var _legs: Array[LegChain] = []
var _skel_to_gait: Transform3D
var _gait_to_skel: Transform3D
var _hands_busy: bool = false
var _lower_spine: int = -1
var _neck: int = -1
var _run_tilt := Vector3.ZERO
var _elbow_weight: float = 0.0
var _suffocation_weight: float = 0.0
var _suffocation_phase: float = 0.0


class LegChain:
	var thigh: int
	var shin: int
	var foot: int
	var upper_length: float
	var lower_length: float
	var upper_direction: Vector3
	var lower_direction: Vector3


func _headlamp_parent() -> Node3D:
	return _head_sock if is_glb else super._headlamp_parent()


func _headlamp_mount_transform() -> Transform3D:
	if not is_glb:
		return super._headlamp_mount_transform()
	# The imported helmet's built-in lamp is over the character's left ear.
	# Keep the emissive lens on that side, facing outward and slightly forward.
	return Transform3D(Basis(Vector3.UP, deg_to_rad(45.0)), Vector3(-0.20, 0.22, -0.055))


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
	_inject_arm = Vector3(0.10, 0.0, 0.22)
	_inject_fore = Vector3(1.45, 0.85, 0.0)
	_patch_hold = Vector2(0.03, 0.41)
	_patch_reach = Vector2(0.12, -0.52)
	_patch_press = Vector2(-0.30, -1.38)
	_torso_sock = _socket("spine", Transform3D(Basis.IDENTITY, Vector3(0.0, 0.88, 0.0)))
	_head_sock = _socket("head", Transform3D(Basis.IDENTITY, Vector3(0.0, 1.38, 0.0)))
	_arm_r_sock = _socket("arm_r", _limb_frame("arm_r", "forearm_r", "arm_r", 0.0))

	# Строители родителя крепят всё к _torso и _forearm_r: подставляем сокеты.
	_torso = _torso_sock
	_forearm_r = _socket("hand_r", _limb_frame("forearm_r", "hand_r", "hand_r", 0.26))
	_hand_sockets = [_forearm_r, _socket("hand_l", _limb_frame("forearm_l", "hand_l", "hand_l", 0.26))]
	for side in ["l", "r"]:
		var upper := _limb_frame("arm_" + side, "forearm_" + side, "arm_" + side, 0.0).basis
		var lower := _limb_frame("forearm_" + side, "hand_" + side, "hand_" + side, 0.0).basis
		for part in ["arm_", "forearm_", "hand_"]:
			var key: String = part + side
			var frame: Basis = upper if part == "arm_" else lower
			_rest_offsets[key] = frame.inverse() * (_skel_to_rig() * _skel.get_bone_global_rest(_bones[key])).basis.orthonormalized()
	_build_backpack_and_canisters()
	# Две колбы входят в общий габарит торса, а ранец слегка смещён в сторону.
	_backpack_node.position.x += 0.03
	_ore_canister_node.position.x += 0.11
	_slag_canister_node.position.x += 0.11
	_build_pistol()
	_build_drill()
	_build_flamethrower()
	_build_pickaxe()
	_build_held_item_root()
	_build_patch()
	_attach_equipment_models()
	_align_handheld(_pistol_node, Vector3(0.0, -0.01, 0.01))
	_align_handheld(_drill_node, Vector3(0.0, -0.02, 0.02))
	_align_handheld(_flamer_node, Vector3(0.0, -0.02, 0.02))
	_align_handheld(_pickaxe_node, Vector3(0.0, -0.03, 0.0))
	_load_hand_scene_grips()
	_apply_back_scene_transforms()
	_apply_hand_scene_grip("Grip_Pistol", _pistol_node)
	_apply_hand_scene_grip("Grip_Drill", _drill_node)
	_apply_hand_scene_grip("Grip_Flamethrower", _flamer_node)
	_apply_hand_scene_grip("Grip_Pickaxe", _pickaxe_node)

	_build_proxies()
	_setup_motion()
	var mod := PoseModifier.new()
	mod.rig = self
	_skel.add_child(mod)
	if not _play("idle", 1.0):
		_rest_pose()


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
	if model_path == "res://assets/models/player/player.glb":
		_lower_spine = _skel.find_bone("mixamorig_Spine")
		_neck = _skel.find_bone("mixamorig_Neck")
		_elbow_weight = 1.0 if _lower_spine >= 0 else 0.0
	_model = model
	_model.rotation.y = MODEL_YAW
	add_child(_model)
	_setup_suit_materials()
	_anim = anims[0] as AnimationPlayer
	# Анимации могут быть общими ресурсами всех экземпляров GLB.
	# Локальная копия не меняет анимации других игроков или исходный импорт.
	for lib_name in _anim.get_animation_library_list():
		var library := _anim.get_animation_library(lib_name).duplicate(true) as AnimationLibrary
		_anim.remove_animation_library(lib_name)
		_anim.add_animation_library(lib_name, library)
	_install_custom_idle()
	_detect_clips()
	_install_custom_walk()
	_lock_locomotion_hips()
	return true


# The GLB shares one textured material across the suit. Duplicate it per instance
# so powering one character never changes another character's visor.
func _setup_suit_materials() -> void:
	_visor_materials.clear()
	if model_path != "res://assets/models/player/player.glb":
		return
	var mask: Texture2D = load(VISOR_MASK_PATH) as Texture2D if ResourceLoader.exists(VISOR_MASK_PATH) else null
	for node in _model.find_children("*", "MeshInstance3D", true, false):
		var mesh_instance := node as MeshInstance3D
		if mesh_instance.mesh == null:
			continue
		for surface in mesh_instance.mesh.get_surface_count():
			var source := mesh_instance.get_active_material(surface) as StandardMaterial3D
			if source == null:
				continue
			var material := source.duplicate() as StandardMaterial3D
			# Let the imported roughness and metallic maps separate fabric from hardware.
			material.metallic_specular = 0.28
			material.roughness = minf(material.roughness, 0.94)
			if mask != null:
				# Keep the visor opaque and use the existing UV mask for a dielectric coat.
				# Battery state controls the emission only.
				material.clearcoat_enabled = true
				material.clearcoat_texture = mask
				material.clearcoat = VISOR_CLEARCOAT
				material.clearcoat_roughness = VISOR_COAT_ROUGHNESS
				material.emission_texture = mask
				material.emission_operator = BaseMaterial3D.EMISSION_OP_MULTIPLY
				material.emission = VISOR_GLOW
				material.emission_energy_multiplier = VISOR_ENERGY
				material.emission_enabled = _suit_powered
				_visor_materials.append(material)
			mesh_instance.set_surface_override_material(surface, material)


func setup_local_suit_fill() -> void:
	if not is_glb or not is_instance_valid(_model) or is_instance_valid(_local_suit_fill) \
			or DisplayServer.get_name() == "headless":
		return
	# Keep the existing layers and isolate the light to the local suit and backpack.
	for node in _model.find_children("*", "MeshInstance3D", true, false):
		var mesh_instance := node as MeshInstance3D
		mesh_instance.layers |= LOCAL_SUIT_FILL_MASK
		if model_path == "res://assets/models/player/player.glb" and mesh_instance.mesh != null:
			for surface in mesh_instance.mesh.get_surface_count():
				var source := mesh_instance.get_active_material(surface) as StandardMaterial3D
				if source != null and _visor_materials.has(source):
					_apply_local_suit_wear(mesh_instance, surface, source)
	if is_instance_valid(_backpack_node):
		for node in _backpack_node.find_children("*", "MeshInstance3D", true, false):
			(node as MeshInstance3D).layers |= LOCAL_SUIT_FILL_MASK
	var fill_config: Dictionary = GameDB.get_rpg_section("suit_fill")
	var offset: Array = fill_config.get("offset", [-0.90, 1.55, 0.95])
	_local_suit_fill = OmniLight3D.new()
	_local_suit_fill.name = "LocalSuitFill"
	_local_suit_fill.position = Vector3(float(offset[0]), float(offset[1]), float(offset[2]))
	_local_suit_fill.light_color = Color(0.67, 0.76, 1.0)
	_local_suit_fill.light_energy = maxf(float(fill_config.get("energy", 0.52)), 0.0)
	_local_suit_fill.omni_range = 3.0
	_local_suit_fill.light_cull_mask = LOCAL_SUIT_FILL_MASK
	_local_suit_fill.shadow_enabled = false
	_local_suit_fill.light_volumetric_fog_energy = 0.0
	_local_suit_fill.visible = false
	add_child(_local_suit_fill)


func _apply_local_suit_wear(mesh_instance: MeshInstance3D, surface: int, source: StandardMaterial3D) -> void:
	if source.albedo_texture == null or source.normal_texture == null or source.metallic_texture == null \
			or source.emission_texture == null:
		return
	if _local_wear_material == null:
		_local_wear_material = ShaderMaterial.new()
		_local_wear_material.shader = preload("res://shaders/player_suit_wear.gdshader")
		_local_wear_material.set_shader_parameter("suit_albedo", source.albedo_texture)
		_local_wear_material.set_shader_parameter("suit_normal", source.normal_texture)
		_local_wear_material.set_shader_parameter("suit_orm", source.metallic_texture)
		_local_wear_material.set_shader_parameter("visor_mask", source.emission_texture)
		_local_wear_material.set_shader_parameter("visor_glow", VISOR_GLOW)
		_local_wear_material.set_shader_parameter("visor_energy", VISOR_ENERGY)
		_local_wear_material.set_shader_parameter("visor_clearcoat", VISOR_CLEARCOAT)
		_local_wear_material.set_shader_parameter("visor_roughness", VISOR_COAT_ROUGHNESS)
		_local_wear_material.set_shader_parameter("material_roughness", source.roughness)
		_local_wear_material.set_shader_parameter("material_metallic", source.metallic)
		_local_wear_material.set_shader_parameter("material_specular", source.metallic_specular)
		_local_wear_material.set_shader_parameter("visor_powered", _suit_powered)
	mesh_instance.set_surface_override_material(surface, _local_wear_material)


func add_suit_step_dirt(sprinting: bool) -> void:
	if _local_wear_material != null:
		_suit_dirt = minf(1.0, _suit_dirt + (0.13 if sprinting else 0.08))


func update_local_suit_wear(delta: float, in_mine: bool, feet_in_water: bool, damage: float) -> void:
	if _local_wear_material == null:
		return
	if feet_in_water or not in_mine:
		_suit_dirt = move_toward(_suit_dirt, 0.0, delta * (0.10 if in_mine else 0.25))
	_suit_wetness = move_toward(_suit_wetness, 1.0 if feet_in_water else 0.0,
		delta * (1.20 if feet_in_water else (0.10 if in_mine else 0.32)))
	var wear := Vector3(_suit_dirt, _suit_wetness, clampf(damage, 0.0, 1.0)).snapped(Vector3.ONE / 64.0)
	if wear != _shown_suit_wear:
		_shown_suit_wear = wear
		_local_wear_material.set_shader_parameter("wear", wear)


func set_local_suit_fill_enabled(enabled: bool) -> void:
	if is_instance_valid(_local_suit_fill):
		_local_suit_fill.visible = enabled


func set_suit_powered(powered: bool) -> void:
	if not powered:
		set_local_suit_fill_enabled(false)
	if _suit_powered == powered:
		return
	super.set_suit_powered(powered)
	if _local_wear_material != null:
		_local_wear_material.set_shader_parameter("visor_powered", powered)
	for material in _visor_materials:
		material.emission_enabled = powered


# Отдельный клип относится только к исходному player.glb и его скелету.
# Без файла, при другом персонаже или у зомби остаётся старое поведение.
func _install_custom_idle() -> void:
	if not use_custom_idle or model_path != "res://assets/models/player/player.glb" or not ResourceLoader.exists(idle_animation_path):
		return
	var idle := load(idle_animation_path) as Animation
	if idle == null:
		return
	var library := _anim.get_animation_library("")
	if library == null:
		library = AnimationLibrary.new()
		_anim.add_animation_library("", library)
	if not library.has_animation("Idle_Relaxed"):
		library.add_animation("Idle_Relaxed", idle.duplicate(true))


# Коррекция применяется к копии клипа игрока; оригинальная GLB и другие риги не меняются.
func _install_custom_walk() -> void:
	if not use_custom_walk or model_path != "res://assets/models/player/player.glb" or not ResourceLoader.exists(walk_animation_path):
		return
	var walk := load(walk_animation_path) as Animation
	if walk == null:
		return
	var clip: String = clips.get("walk", "")
	if clip == "" or clip.contains("/"):
		return
	var library := _anim.get_animation_library("")
	if library == null or not library.has_animation(clip):
		return
	library.remove_animation(clip)
	library.add_animation(clip, walk.duplicate(true))


func _detect_clips() -> void:
	for key in CLIP_HINTS:
		for hint in CLIP_HINTS[key]:
			for anim_name in _anim.get_animation_list():
				var low := String(anim_name).to_lower()
				var crouch: bool = low.contains("crouch") or low.contains("sneak")
				if not clips.has(key) and low.contains(hint) and (key.begins_with("sneak") or not crouch) and (key != "walk" or not low.contains("unsteady")):
					clips[key] = String(anim_name)
		if clips.has(key) and key != "death":
			_anim.get_animation(clips[key]).loop_mode = Animation.LOOP_LINEAR


# Убираем горизонтальное перемещение только у циклов движения, не у смерти.
func _lock_locomotion_hips() -> void:
	for key in ["walk", "unsteady_walk", "run", "sneak_walk", "sneak_idle", "idle"]:
		if not clips.has(key):
			continue
		var anim: Animation = _anim.get_animation(clips[key])
		for t in anim.get_track_count():
			if anim.track_get_type(t) != Animation.TYPE_POSITION_3D or anim.track_get_key_count(t) == 0:
				continue
			var bone_name := String(anim.track_get_path(t).get_concatenated_subnames())
			if bone_name not in ["Hips", "mixamorig_Hips", "mixamorig:Hips"]:
				continue
			var first: Vector3 = anim.track_get_key_value(t, 0)
			for k in anim.track_get_key_count(t):
				var v: Vector3 = anim.track_get_key_value(t, k)
				v.x = first.x
				v.z = first.z
				anim.track_set_key_value(t, k, v)


# Если idle отсутствует, возвращаем исходную неподвижную позу модели.
func _rest_pose() -> void:
	if _clip == "@rest":
		return
	_anim.stop()
	for i in _skel.get_bone_count():
		_skel.reset_bone_pose(i)
	_clip = "@rest"


func _skel_to_rig() -> Transform3D:
	var t := Transform3D.IDENTITY
	var n: Node3D = _skel
	while n != self:
		t = n.transform * t
		n = n.get_parent() as Node3D
	return t


func _rest_pos(key: String) -> Vector3:
	return _skel_to_rig() * _skel.get_bone_global_rest(_bones[key]).origin


func _find_leg_bone(names: Array[String]) -> int:
	for bare_name in names:
		for prefix in ["", "mixamorig_", "mixamorig:"]:
			var index: int = _skel.find_bone(prefix + bare_name)
			if index >= 0:
				return index
	return -1


func _setup_motion() -> void:
	_pelvis = _find_leg_bone(["Hips", "Pelvis"])
	_skel_to_gait = _skel_to_rig()
	_gait_to_skel = _skel_to_gait.affine_inverse()
	var motion := ProceduralMotion.new()
	var half_stride: float = INF
	for side: String in ["Left", "Right"]:
		var leg := LegChain.new()
		leg.thigh = _find_leg_bone([side + "UpLeg", side + "Thigh"])
		leg.shin = _find_leg_bone([side + "Leg", side + "Shin", side + "Calf"])
		leg.foot = _find_leg_bone([side + "Foot"])
		var toe: int = _find_leg_bone([side + "ToeBase", side + "Toe"])
		if _pelvis < 0 or min(leg.thigh, leg.shin, leg.foot, toe) < 0 \
				or _skel.get_bone_parent(leg.thigh) != _pelvis \
				or _skel.get_bone_parent(leg.shin) != leg.thigh \
				or _skel.get_bone_parent(leg.foot) != leg.shin \
				or _skel.get_bone_parent(toe) != leg.foot:
			push_warning("PlayerModelRigGLB: неполная цепь ноги %s, используется анимация из клипов" % side)
			_legs.clear()
			return
		var hip: Vector3 = _skel_to_gait * _skel.get_bone_global_rest(leg.thigh).origin
		var knee: Vector3 = _skel_to_gait * _skel.get_bone_global_rest(leg.shin).origin
		var foot: Vector3 = _skel_to_gait * _skel.get_bone_global_rest(leg.foot).origin
		leg.upper_length = hip.distance_to(knee)
		leg.lower_length = knee.distance_to(foot)
		if minf(leg.upper_length, leg.lower_length) < 0.001:
			push_warning("PlayerModelRigGLB: нулевая длина кости ноги %s" % side)
			_legs.clear()
			return
		leg.upper_direction = (knee - hip).normalized()
		leg.lower_direction = (foot - knee).normalized()
		var reach: float = ProceduralMotion.MAX_REACH * (leg.upper_length + leg.lower_length)
		var dy: float = maxf(0.0, hip.y - foot.y - ProceduralMotion.STAND_DROP - ProceduralMotion.SNEAK_DROP)
		half_stride = minf(half_stride, sqrt(maxf(reach * reach - dy * dy, 0.0025)))
		_legs.append(leg)
		motion.rest_ankle.append(foot)
		motion.rest_toe.append(_skel_to_gait * _skel.get_bone_global_rest(toe).origin)
	motion.half_stride = half_stride
	_motion = motion
	_reset_motion()


func _reset_motion() -> void:
	if _motion == null:
		return
	var has_idle: bool = clips.has("idle")
	_motion.reset(not has_idle)
	_motion.update(0.0, Vector3.ZERO, false, true, 0.0, has_idle, false)


# Смещаем точку хвата от запястья к ладони, используя кость кончика пальца.
# На скелетах без этой кости сохраняем прежнее положение предметов.
func _align_handheld(node: Node3D, grip: Vector3) -> void:
	if node == null:
		return
	var tip := _skel.find_bone("mixamorig_RightHandMiddle4")
	if tip < 0:
		tip = _skel.find_bone("RightHandMiddle4")
	if tip < 0:
		return
	var to_rig := _skel_to_rig()
	var wrist: Vector3 = to_rig * _skel.get_bone_global_rest(_bones["hand_r"]).origin
	var fingertip: Vector3 = to_rig * _skel.get_bone_global_rest(tip).origin
	var palm: Vector3 = wrist.lerp(fingertip, 0.45)
	var socket_frame := _limb_frame("forearm_r", "hand_r", "hand_r", 0.26)
	var target: Vector3 = socket_frame.affine_inverse() * palm
	node.position += target - node.transform * grip


# Подключаем модели только к GLB-ригу; при отсутствии каждого файла сохраняем
# исходный процедурный предмет. Логика, индикаторы колб и эффекты не меняются.
func _equipment_model(path: String) -> Node3D:
	if not ResourceLoader.exists(path):
		return null
	var resource := load(path) as PackedScene
	if resource == null:
		return null
	var model := resource.instantiate() as Node3D
	if model != null:
		_apply_equipment_finish(model, path)
	return model


static func _apply_equipment_finish(model: Node3D, path: String) -> void:
	var max_roughness: float = 0.86
	match path:
		BACKPACK_MODEL_PATH:
			max_roughness = 0.94
		DRILL_MODEL_PATH:
			max_roughness = 0.80
		BATTERY_MODEL_PATH:
			max_roughness = 0.88
		_:
			return
	var finishes: Dictionary = _equipment_finishes.get_or_add(path, {})
	var meshes: Array[Node] = model.find_children("*", "MeshInstance3D", true, false)
	if model is MeshInstance3D:
		meshes.append(model)
	for node in meshes:
		var mesh_instance := node as MeshInstance3D
		if mesh_instance.mesh == null:
			continue
		for surface in mesh_instance.mesh.get_surface_count():
			var source := mesh_instance.get_active_material(surface) as StandardMaterial3D
			if source == null or source.metallic_texture == null:
				continue
			var finish: StandardMaterial3D = finishes.get(source) as StandardMaterial3D
			if finish == null:
				finish = source.duplicate() as StandardMaterial3D
				finish.roughness = minf(source.roughness, max_roughness)
				finish.metallic_specular = 0.40
				finishes[source] = finish
			mesh_instance.set_surface_override_material(surface, finish)


func _attach_equipment_models() -> void:
	var backpack := _equipment_model(BACKPACK_MODEL_PATH)
	if backpack != null:
		for child in _backpack_node.get_children():
			if child is Node3D:
				(child as Node3D).visible = false
		backpack.name = "BackpackModel"
		backpack.scale = Vector3.ONE * 0.5
		_backpack_node.add_child(backpack)
		# Кольца являются частью ранца, но колбы и их заполнение — отдельные узлы.
		_ore_canister_node.position = _backpack_node.position + Vector3(-0.1545, 0.08875, 0.15)
		_slag_canister_node.position = _backpack_node.position + Vector3(-0.1545, -0.09875, 0.15)
		_ore_canister_node.scale = Vector3.ONE * 0.65
		_slag_canister_node.scale = Vector3.ONE * 0.65
	var drill := _equipment_model(DRILL_MODEL_PATH)
	if drill != null:
		for child in _drill_node.get_children():
			if child is MeshInstance3D:
				var mesh := child as MeshInstance3D
				mesh.visible = mesh.material_override == _drill_glow_mat
				if mesh.visible:
					mesh.position = Vector3(0.0, 0.125, -0.18)
					mesh.scale = Vector3.ONE * 0.6
		drill.name = "DisintegratorModel"
		drill.rotation.y = -PI / 2.0
		drill.scale = Vector3.ONE * 0.7
		drill.position = Vector3(0.0, 0.092, -0.071)
		_drill_node.add_child(drill)
		_drill_bit.position = Vector3(0.0, 0.092, -0.335)
		_drill_bit.scale = Vector3.ONE * 0.25
		_drill_nozzle_point.position = Vector3(0.0, 0.092, -0.405)


func _rebuild_held_item(item: ItemData) -> void:
	super._rebuild_held_item(item)
	if not is_glb or item == null or item.item_type != ItemData.ItemType.BATTERY:
		return
	var battery := _equipment_model(BATTERY_MODEL_PATH)
	if battery == null:
		return
	for child in _held_item_node.get_children():
		if child is Node3D:
			(child as Node3D).visible = false
	battery.name = "BatteryModel"
	battery.scale = Vector3.ONE * 0.16
	battery.position = Vector3(0.0, 0.03, -0.06)
	_held_item_node.add_child(battery)


# Читаем только трансформации узлов Grip_* из сцены, не создавая лишнюю модель
# и не запуская редакторское превью в игре. Если сцены нет, действует старый расчёт.
func _load_hand_scene_grips() -> void:
	_hand_scene_grips.clear()
	# Сцена рассчитана на конкретную GLB; другие скелеты сохраняют автоматический хват.
	if model_path != "res://assets/models/player/player.glb" or not ResourceLoader.exists(hand_scene_path):
		return
	var packed := load(hand_scene_path) as PackedScene
	if packed == null:
		return
	var grips: Dictionary = {}
	var previews: Dictionary = {}
	_read_grip_transforms(packed.get_state(), grips, previews)
	for key in grips:
		_hand_scene_grips[key] = grips[key] * previews.get(key, Transform3D.IDENTITY)
	_left_grips = _hand_scene_grips.duplicate()
	if hand_scene_path == "res://scenes/player_hand_attachments.tscn":
		var left := preload("res://scenes/player_left_hand_attachments.tscn")
		_read_grip_transforms(left.get_state(), grips, previews)
		for key in grips:
			_left_grips[key] = grips[key] * previews.get(key, Transform3D.IDENTITY)


func _read_grip_transforms(state: SceneState, grips: Dictionary, previews: Dictionary) -> void:
	for i in state.get_node_count():
		var parent_path := String(state.get_node_path(i, true)).trim_prefix("./")
		var node_name := String(state.get_node_name(i))
		var grip_name := ""
		var is_preview := false
		if parent_path == "HandSpace" and node_name.begins_with("Grip_"):
			grip_name = node_name
		elif parent_path.begins_with("HandSpace/Grip_") and parent_path.count("/") == 1 and node_name == "Preview":
			grip_name = parent_path.get_slice("/", 1)
			is_preview = true
		else:
			continue
		var transforms: Dictionary = previews if is_preview else grips
		if not transforms.has(grip_name):
			transforms[grip_name] = Transform3D.IDENTITY
		for j in state.get_node_property_count(i):
			if state.get_node_property_name(i, j) == "transform":
				transforms[grip_name] = state.get_node_property_value(i, j)
				break



# В редакторе BackEquipment задан относительно персонажа в позе покоя.
# В игре те же трансформации применяются к сокету спины: колбы остаются
# отдельными узлами, чтобы их наполнение и видимость не зависели от ранца.
func _apply_back_scene_transforms() -> void:
	var backpack := _backpack_node.get_node_or_null("BackpackModel") as Node3D
	if backpack == null or model_path != "res://assets/models/player/player.glb" or not ResourceLoader.exists(hand_scene_path):
		return
	var packed := load(hand_scene_path) as PackedScene
	if packed == null:
		return
	var state := packed.get_state()
	var found: Dictionary = {}
	for i in state.get_node_count():
		var parent := String(state.get_node_path(i, true)).trim_prefix("./")
		var name := String(state.get_node_name(i))
		var key := ""
		if parent == "." and name == "BackEquipment":
			key = "group"
		elif parent == "BackEquipment" and name in ["BackpackModel", "OreCanister", "SlagCanister"]:
			key = name
		else:
			continue
		var xform := Transform3D.IDENTITY
		for j in state.get_node_property_count(i):
			if state.get_node_property_name(i, j) == "transform":
				xform = state.get_node_property_value(i, j)
				break
		found[key] = xform
	if not found.has("group"):
		return
	# _torso_sock в исходной позе размещён в координатах рига на высоте 0.88.
	var relative: Transform3D = Transform3D(Basis.IDENTITY, Vector3(0.0, -0.88, 0.0)) * found["group"]
	_backpack_node.transform = relative
	if found.has("BackpackModel"):
		backpack.transform = found["BackpackModel"]
	if found.has("OreCanister"):
		_ore_canister_node.transform = relative * found["OreCanister"]
	if found.has("SlagCanister"):
		_slag_canister_node.transform = relative * found["SlagCanister"]


func _apply_hand_scene_grip(grip_name: String, node: Node3D) -> void:
	if node != null and _hand_scene_grips.has(grip_name):
		_grip_nodes[node] = grip_name
		node.transform = _left_grips[grip_name] if _left_hand else _hand_scene_grips[grip_name]


func set_held_item(item: ItemData, lit: bool = false, burn_left: float = -1.0) -> void:
	super.set_held_item(item, lit, burn_left)
	if not is_glb or item == null:
		return
	var grip := Vector3(0.0, 0.02, -0.08)
	var grip_name := "Grip_Generic"
	match item.item_type:
		ItemData.ItemType.FLARE:
			grip = Vector3(0.0, 0.02, -0.02)
			grip_name = "Grip_Flare"
		ItemData.ItemType.DYNAMITE:
			grip = Vector3(0.0, 0.02, -0.10)
			grip_name = "Grip_Dynamite"
		ItemData.ItemType.WATER_PACK:
			grip_name = "Grip_Water"
		ItemData.ItemType.O2_TANK:
			grip = Vector3(0.0, 0.02, -0.12)
			grip_name = "Grip_Oxygen"
		ItemData.ItemType.INJECTOR_ADRENALINE:
			grip = Vector3(0.0, 0.02, -0.09)
			grip_name = "Grip_Adrenaline"
		ItemData.ItemType.INJECTOR_COAGULANT:
			grip = Vector3(0.0, 0.02, -0.09)
			grip_name = "Grip_Coagulant"
		ItemData.ItemType.BATTERY:
			grip = Vector3(0.0, 0.03, -0.06)
			grip_name = "Grip_Battery"
		ItemData.ItemType.RATION:
			grip_name = "Grip_Ration"
		ItemData.ItemType.PATCH_KIT:
			grip_name = "Grip_PatchKit"
	_align_handheld(_held_item_node, grip)
	_apply_hand_scene_grip(grip_name, _held_item_node)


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
func set_left_hand(left: bool) -> void:
	if not is_glb or left == _left_hand:
		return
	_left_hand = left
	_patch_stuck.position.x = 0.02 if left else -0.02
	for item: Node3D in [_pistol_node, _drill_node, _flamer_node, _pickaxe_node, _held_item_node]:
		item.reparent(_hand_sockets[int(left)], false)
		if _grip_nodes.has(item):
			_apply_hand_scene_grip(_grip_nodes[item], item)


func _orient_arm(skel: Skeleton3D, key: String, frame: Basis, weight: float) -> void:
	var bone: int = _bones[key]
	var pose := skel.get_bone_global_pose(bone)
	var target: Basis = frame * _rest_offsets[key]
	pose.basis = pose.basis.orthonormalized().slerp(target.orthonormalized(), weight).scaled_local(pose.basis.get_scale())
	skel.set_bone_global_pose(bone, pose)


func _apply_pose(skel: Skeleton3D) -> void:
	var to_skel: Basis = _skel_to_rig().basis.orthonormalized().inverse()
	if not _is_dead_pose:
		var up: Vector3 = (to_skel * Vector3.UP).normalized()
		var procedural: float = _motion.weight if _motion != null else 0.0
		if procedural > 0.0:
			_apply_procedural_legs(skel, procedural)
		var tilt: float = _run_tilt.length() * (1.0 - procedural)
		if tilt > 0.0001 and _lower_spine >= 0:
			var axis: Vector3 = (to_skel * _run_tilt).normalized()
			_rotate_bone(skel, _lower_spine, Basis(axis, tilt))
			if _neck >= 0:
				_rotate_bone(skel, _neck, Basis(axis, -tilt * 0.75))
		_rotate_bone(skel, _bones["spine"], Basis(up, _torso.rotation.y))
		if _suffocation_weight > 0.0:
			_apply_suffocation_idle(skel, to_skel * Basis(Vector3.UP, _hips.rotation.y))
		var torso_rotation: Vector3 = _torso.rotation
		if procedural > 0.0:
			var lean_axis: Vector3 = _gait_to_skel.basis * Vector3.RIGHT
			_rotate_bone(skel, _bones["spine"], Basis(lean_axis.normalized(), -_motion.lean * procedural))
			_rotate_bone(skel, _bones["head"], Basis(up, _motion.head_yaw * procedural))
			if not _hands_busy:
				torso_rotation.x = lerpf(torso_rotation.x, -_motion.lean, procedural)
		var w: float = maxf(_arm_weight, procedural)
		if w > 0.001:
			var torso: Basis = _hips.basis * Basis.from_euler(torso_rotation, _torso.rotation_order)
			for side in ["l", "r"]:
				var arm: Node3D = _arm_l if side == "l" else _arm_r
				var fore: Node3D = _forearm_l if side == "l" else _forearm_r
				var upper: Basis = torso * arm.basis.orthonormalized()
				if _action_anim in [ActionAnim.PATCH_SUIT, ActionAnim.PATCH_TEAMMATE, ActionAnim.INJECT] or (_equipped_tool != EquippedTool.NONE and _action_anim == ActionAnim.NONE):
					var dest: String = str(side)
					var lower: Basis = upper * fore.basis
					if _left_hand:
						dest = "r" if side == "l" else "l"
						var mirror := Basis.from_scale(Vector3(-1, 1, 1))
						var mirrored_arm: Basis = torso * mirror * arm.basis
						upper = mirrored_arm * mirror
						lower = mirrored_arm * fore.basis * mirror
					var shoulder := skel.get_bone_parent(_bones["arm_" + dest])
					if shoulder >= 0 and skel.get_bone_name(shoulder).to_lower().contains("shoulder"):
						var rest := skel.get_bone_rest(shoulder).basis.orthonormalized().get_rotation_quaternion()
						skel.set_bone_pose_rotation(shoulder, skel.get_bone_pose_rotation(shoulder).slerp(rest, w))
					_orient_arm(skel, "arm_" + dest, to_skel * upper, w)
					_orient_arm(skel, "forearm_" + dest, to_skel * lower, w)
					_orient_arm(skel, "hand_" + dest, to_skel * lower, w)
					continue
				if procedural > 0.0 and not _hands_busy:
					var spread: float = -1.0 if side == "l" else 1.0
					var jump_pose := Vector3(_motion.arm_lift * 0.85, 0.0, _motion.arm_spread * spread * 0.45)
					upper = torso * Basis.from_euler(jump_pose) * arm.basis.orthonormalized()
				_aim_bone(skel, _bones["arm_" + side], _bones["forearm_" + side],
					to_skel * (upper * Vector3.DOWN), w)
				_aim_bone(skel, _bones["forearm_" + side], _bones["hand_" + side],
					to_skel * (upper * fore.basis * Vector3.DOWN), w)
			var nod := Basis.from_euler(Vector3(_head.rotation.x, 0.0, _head.rotation.z))
			_rotate_bone(skel, _bones["head"], to_skel * nod * to_skel.inverse())
		var clearance_weight: float = _elbow_weight * (1.0 - procedural)
		if clearance_weight > 0.001:
			var chest := skel.get_bone_global_pose(_bones["spine"])
			var chest_rest := skel.get_bone_global_rest(_bones["spine"])
			var chest_axes := (chest.basis * chest_rest.basis.inverse() * _gait_to_skel.basis).orthonormalized()
			_clear_elbow(skel, "l", chest.origin, -chest_axes.x, -chest_axes.z, clearance_weight)
			_clear_elbow(skel, "r", chest.origin, chest_axes.x, -chest_axes.z, clearance_weight)
	# Расчленение: родитель «прячет» прокси, мы схлопываем кость.
	for pair in [[_arm_l, "arm_l"], [_arm_r, "arm_r"], [_head, "head"]]:
		if not (pair[0] as Node3D).visible and not _cut.has(pair[1]):
			skel.set_bone_pose_scale(_bones[pair[1]], Vector3.ONE * 0.001)
	_posed.resize(skel.get_bone_count())
	for i in skel.get_bone_count():
		_posed[i] = skel.get_bone_global_pose(i)


func _apply_suffocation_idle(skel: Skeleton3D, body_to_skel: Basis) -> void:
	# Два коротких вдоха и длинная пауза. Таз и стопы остаются в позе idle.
	var phase: float = _suffocation_phase
	var first_gasp: float = smoothstep(0.08, 0.21, phase) * (1.0 - smoothstep(0.21, 0.33, phase))
	var second_gasp: float = smoothstep(0.36, 0.44, phase) * (1.0 - smoothstep(0.44, 0.64, phase))
	var gasp: float = first_gasp * 0.75 + second_gasp
	var sway: float = sin(phase * TAU)
	var weight: float = _suffocation_weight
	var chest: int = _bones["spine"]
	var lower: int = _lower_spine if _lower_spine >= 0 else chest
	var lean := Basis.from_euler(Vector3(-0.18 + 0.06 * gasp, sway * 0.035, sway * 0.11) * weight)
	var breath := Basis(Vector3.RIGHT, 0.13 * gasp * weight)
	var head := Basis.from_euler(Vector3(0.11 * gasp - 0.06, 0.0, -sway * 0.05) * weight)
	var from_skel: Basis = body_to_skel.inverse()
	_rotate_bone(skel, lower, body_to_skel * lean * from_skel)
	_rotate_bone(skel, chest, body_to_skel * breath * from_skel)
	_rotate_bone(skel, _bones["head"], body_to_skel * head * from_skel)


# Отводим плечо только там, где налокотник проходит рядом с бронёй.
# У свободной руки кисть остаётся ближе к бедру, у занятой сохраняем угол инструмента.
func _clear_elbow(skel: Skeleton3D, side: String, center: Vector3, outward: Vector3,
		forward: Vector3, weight: float) -> void:
	var arm: int = _bones["arm_" + side]
	var fore: int = _bones["forearm_" + side]
	var elbow := skel.get_bone_global_pose(fore)
	var offset := elbow.origin - center
	var clearance: float = ELBOW_CLEARANCE * (1.0 - smoothstep(0.11, 0.23, offset.dot(forward)))
	if offset.dot(outward) >= clearance:
		return
	var shoulder := skel.get_bone_global_pose(arm).origin
	var upper := elbow.origin - shoulder
	var lateral: float = clearance - (shoulder - center).dot(outward)
	var distance: float = sqrt(maxf(0.0, upper.length_squared() - lateral * lateral))
	var target := outward * lateral + upper.slide(outward).normalized() * distance
	_aim_bone(skel, arm, fore, target, weight * lerpf(0.8, 1.0, _arm_weight))
	var adjusted := skel.get_bone_global_pose(fore)
	adjusted.basis = elbow.basis
	if _arm_weight < 0.999:
		var hand: int = _bones["hand_" + side]
		var lower: Vector3 = elbow.basis * skel.get_bone_pose_position(hand)
		var wrist_dir := lower - (adjusted.origin - elbow.origin) * 0.6 * (1.0 - _arm_weight)
		adjusted.basis = Basis(Quaternion(lower.normalized(), wrist_dir.normalized())) * elbow.basis
	skel.set_bone_global_pose(fore, adjusted)


func _apply_procedural_legs(skel: Skeleton3D, weight: float) -> void:
	var pelvis: Transform3D = skel.get_bone_global_pose(_pelvis)
	var rest: Transform3D = skel.get_bone_global_rest(_pelvis)
	var target: Vector3 = rest.origin + _gait_to_skel.basis * _motion.hips_offset
	pelvis.origin = pelvis.origin.lerp(target, weight)
	skel.set_bone_global_pose(_pelvis, pelvis)
	for side in 2:
		_solve_leg(skel, _legs[side], side, weight)


func _solve_leg(skel: Skeleton3D, leg: LegChain, side: int, weight: float) -> void:
	var hip: Vector3 = _skel_to_gait * skel.get_bone_global_pose(leg.thigh).origin
	var offset: Vector3 = _motion.ankle[side] - hip
	var axis: Vector3 = offset.normalized() if offset.length_squared() > 0.000001 else Vector3.DOWN
	var l1: float = leg.upper_length
	var l2: float = leg.lower_length
	var distance: float = clampf(offset.length(), absf(l1 - l2) + 0.0001, (l1 + l2) * ProceduralMotion.MAX_REACH)
	var pole := Vector3(-0.12 if side == 0 else 0.12, 0.0, -1.0)
	var bend: Vector3 = pole.slide(axis).normalized()
	if bend.is_zero_approx():
		bend = Vector3.UP.slide(axis).normalized()
	var along: float = (l1 * l1 - l2 * l2 + distance * distance) / (2.0 * distance)
	var knee: Vector3 = axis * along + bend * sqrt(maxf(0.0, l1 * l1 - along * along))
	var upper: Basis = Basis(Quaternion(leg.upper_direction, knee.normalized()))
	var lower: Basis = Basis(Quaternion(leg.lower_direction, (axis * distance - knee).normalized()))
	# Сначала вычисляем полную IK-позу, затем смешиваем локальные повороты с клипом.
	var thigh_clip: Quaternion = skel.get_bone_pose_rotation(leg.thigh)
	var shin_clip: Quaternion = skel.get_bone_pose_rotation(leg.shin)
	var foot_clip: Quaternion = skel.get_bone_pose_rotation(leg.foot)
	_set_leg_rotation(skel, leg.thigh, upper)
	_set_leg_rotation(skel, leg.shin, lower)
	_set_leg_rotation(skel, leg.foot, Basis(Vector3.RIGHT, -_motion.roll[side]))
	var thigh_ik: Quaternion = skel.get_bone_pose_rotation(leg.thigh)
	var shin_ik: Quaternion = skel.get_bone_pose_rotation(leg.shin)
	var foot_ik: Quaternion = skel.get_bone_pose_rotation(leg.foot)
	skel.set_bone_pose_rotation(leg.thigh, thigh_clip.slerp(thigh_ik, weight))
	skel.set_bone_pose_rotation(leg.shin, shin_clip.slerp(shin_ik, weight))
	skel.set_bone_pose_rotation(leg.foot, foot_clip.slerp(foot_ik, weight))


func _set_leg_rotation(skel: Skeleton3D, bone: int, rotation: Basis) -> void:
	var pose: Transform3D = skel.get_bone_global_pose(bone)
	var to_skel: Basis = _gait_to_skel.basis.orthonormalized()
	var rest: Basis = skel.get_bone_global_rest(bone).basis
	pose.basis = to_skel * rotation * to_skel.inverse() * rest
	skel.set_bone_global_pose(bone, pose)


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


func _drive_legs(speed: float, sprinting: bool, sneaking: bool, backward: bool, oxygen_starved: bool = false) -> void:
	_model.rotation.y = MODEL_YAW + _hips.rotation.y
	var sign_: float = -1.0 if backward else 1.0
	if speed <= IDLE_SPEED:
		if not (sneaking and _play("sneak_idle", 1.0)) and not _play("idle", 1.0):
			_rest_pose()
	elif oxygen_starved and _play("unsteady_walk", sign_ * speed / WALK_REF_SPEED):
		pass
	elif sneaking and _play("sneak_walk", sign_ * speed / WALK_REF_SPEED):
		pass
	elif sprinting and _play("run", sign_ * speed / RUN_REF_SPEED):
		pass
	else:
		_play("walk", sign_ * speed / WALK_REF_SPEED)


func _drive_motion(delta: float, velocity: Vector3, sprinting: bool, sneaking: bool,
		backward: bool, on_floor: bool, vel_y: float, starved: bool = false) -> void:
	var speed: float = velocity.length()
	if _motion == null:
		_drive_legs(speed, sprinting, sneaking, backward, starved)
		return
	_model.rotation.y = MODEL_YAW + _hips.rotation.y
	var moving: bool = speed > IDLE_SPEED
	var key: String = "idle"
	var reference_speed: float = WALK_REF_SPEED
	if moving:
		key = "walk"
		if starved and clips.has("unsteady_walk"):
			key = "unsteady_walk"
		elif sprinting and clips.has("run"):
			key = "run"
			reference_speed = RUN_REF_SPEED
	var gait_velocity: Vector3 = Basis(Vector3.UP, -_hips.rotation.y) * velocity
	_motion.update(delta, gait_velocity, sneaking, on_floor, vel_y, clips.has(key), moving)
	if _motion.weight >= 1.0:
		_rest_pose()
	elif clips.has(key):
		_play(key, speed / reference_speed * (-1.0 if backward else 1.0) if moving else 1.0)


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
	var acting: bool = _action_anim != ActionAnim.NONE or _throw_swing_t > 0.0 or _melee_swing_t > 0.0
	_hands_busy = _equipped_tool != EquippedTool.NONE or acting
	_arm_weight = lerpf(_arm_weight, float(_hands_busy), clampf(12.0 * delta, 0.0, 1.0))
	var local_velocity: Vector3 = global_transform.basis.orthonormalized().inverse() * Vector3(move_vel.x, 0.0, move_vel.z)
	local_velocity.y = 0.0
	var gasping: bool = oxygen_starved and on_floor and local_velocity.length_squared() <= IDLE_SPEED * IDLE_SPEED and not acting
	var blend_time: float = 0.32 if gasping else 0.22
	_suffocation_weight = move_toward(_suffocation_weight, float(gasping), delta / blend_time)
	_suffocation_phase = fposmod(_suffocation_phase + delta / SUFFOCATION_CYCLE_SEC, 1.0) if _suffocation_weight > 0.0 else 0.0
	_drive_motion(delta, local_velocity, is_sprinting, is_sneaking, _walk_phase < phase, on_floor, vel_y, oxygen_starved)
	if _lower_spine >= 0:
		var target_tilt := Vector3.ZERO
		if on_floor and is_sprinting and not is_sneaking and _clip == clips.get("run", ""):
			var speed_weight: float = smoothstep(0.25, RUN_REF_SPEED, local_velocity.length())
			target_tilt = Vector3.UP.cross(local_velocity.normalized()) * SPRINT_LEAN * speed_weight
		_run_tilt = _run_tilt.move_toward(target_tilt, SPRINT_LEAN * delta / 0.15)
		_elbow_weight = move_toward(_elbow_weight, 0.0 if acting else 1.0, delta / 0.10)


func update_zombie_animation(delta: float, horiz_speed: float, is_sprinting: bool,
		is_winding_up: bool, strike_timer: float) -> void:
	super.update_zombie_animation(delta, horiz_speed, is_sprinting, is_winding_up, strike_timer)
	if not is_glb:
		return
	_hands_busy = true
	_elbow_weight = 0.0
	_arm_weight = 1.0
	_drive_motion(delta, Vector3.FORWARD * horiz_speed, is_sprinting, false, false, true, 0.0)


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
		_reset_motion()
		_run_tilt = Vector3.ZERO
		_suffocation_weight = 0.0
		_suffocation_phase = 0.0
		_elbow_weight = 1.0 if _lower_spine >= 0 else 0.0
		_hands_busy = false
		_arm_weight = 0.0
		_clip = ""
		if not _play("idle", 1.0):
			_rest_pose()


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
				mat.emission_enabled = false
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
	var gib: Node3D = LIMB_CUTTER.cut(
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
