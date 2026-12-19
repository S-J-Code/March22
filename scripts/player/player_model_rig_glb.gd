class_name PlayerModelRigGLB extends PlayerModelRig
# GLB-тело поверх PlayerModelRig. Родитель по-прежнему считает позы, но на невидимых
# «прокси»-узлах; ноги берутся из клипов, а руки, голова и доворот торса переносятся
# с прокси на кости. Инструменты, рюкзак и колбы строит код родителя.
# Нет файла или нужных костей: строится старый процедурный риг.

static var model_path: String = "res://assets/models/player/player.glb"
static var hand_scene_path: String = "res://scenes/player_hand_attachments.tscn"
static var idle_animation_path: String = "res://animations/player_idle.tres"
static var walk_animation_path: String = "res://animations/player_walk.tres"

const LIMB_CUTTER = preload("res://scripts/player/skinned_limb_cutter.gd")
const BACKPACK_MODEL_PATH := "res://assets/models/equipment/backpack.glb"
const DRILL_MODEL_PATH := "res://assets/models/equipment/disintegrator.glb"
const BATTERY_MODEL_PATH := "res://assets/models/equipment/battery.glb"
const MODEL_YAW: float = PI            # glTF смотрит в +Z, проект — в -Z
const WALK_REF_SPEED: float = 2.5      # подобрать, чтобы ноги не скользили
const RUN_REF_SPEED: float = 5.0
const VISOR_MASK_PATH := "res://assets/models/player/player_visor_mask.png"
const VISOR_GLOW := Color(0.25, 0.78, 1.0)
const VISOR_ENERGY: float = 1.65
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


func _headlamp_parent() -> Node3D:
	return _head_sock if is_glb else super._headlamp_parent()


func _headlamp_mount_transform() -> Transform3D:
	if not is_glb:
		return super._headlamp_mount_transform()
	return Transform3D(Basis(Vector3.UP, deg_to_rad(-45.0)), Vector3(0.20, 0.22, -0.055))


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
	_model = model
	_model.rotation.y = MODEL_YAW
	add_child(_model)
	_setup_visor_mask()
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
func _setup_visor_mask() -> void:
	_visor_materials.clear()
	if model_path != "res://assets/models/player/player.glb" or not ResourceLoader.exists(VISOR_MASK_PATH):
		return
	var mask := load(VISOR_MASK_PATH) as Texture2D
	if mask == null:
		return
	for node in _model.find_children("*", "MeshInstance3D", true, false):
		var mesh_instance := node as MeshInstance3D
		if mesh_instance.mesh == null:
			continue
		for surface in mesh_instance.mesh.get_surface_count():
			var source := mesh_instance.get_active_material(surface) as StandardMaterial3D
			if source == null:
				continue
			var material := source.duplicate() as StandardMaterial3D
			material.emission_texture = mask
			material.emission_operator = BaseMaterial3D.EMISSION_OP_MULTIPLY
			material.emission = VISOR_GLOW
			material.emission_energy_multiplier = VISOR_ENERGY
			material.emission_enabled = _suit_powered
			mesh_instance.set_surface_override_material(surface, material)
			_visor_materials.append(material)


func set_suit_powered(powered: bool) -> void:
	if _suit_powered == powered:
		return
	super.set_suit_powered(powered)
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
	return resource.instantiate() as Node3D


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
		_rotate_bone(skel, _bones["spine"], Basis(up, _torso.rotation.y))
		var w: float = _arm_weight
		if w > 0.001:
			var torso: Basis = _hips.basis * _torso.basis
			for side in ["l", "r"]:
				var arm: Node3D = _arm_l if side == "l" else _arm_r
				var fore: Node3D = _forearm_l if side == "l" else _forearm_r
				var upper: Basis = torso * arm.basis.orthonormalized()
				if _action_anim in [ActionAnim.PATCH_SUIT, ActionAnim.INJECT] or (_equipped_tool != EquippedTool.NONE and _action_anim == ActionAnim.NONE):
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


func _drive_legs(speed: float, sprinting: bool, sneaking: bool, backward: bool, oxygen_starved: bool = false) -> void:
	_model.rotation.y = MODEL_YAW + _hips.rotation.y
	var sign_: float = -1.0 if backward else 1.0
	if speed <= 0.25:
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
	_drive_legs(Vector2(move_vel.x, move_vel.z).length(), is_sprinting, is_sneaking, _walk_phase < phase, oxygen_starved)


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
