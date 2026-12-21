class_name ZombieLootPortrait extends SubViewportContainer
# Изолированная сцена с тем же ригом и материалами, что у двойника в мире.

const RIG_SCENE: PackedScene = preload("res://scenes/player_model_rig.tscn")

var _viewport: SubViewport
var _rig: PlayerModelRig


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	stretch = true
	stretch_shrink = 1
	_viewport = SubViewport.new()
	_viewport.size = Vector2i(280, 440)
	_viewport.own_world_3d = true
	_viewport.transparent_bg = true
	_viewport.msaa_3d = Viewport.MSAA_2X
	_viewport.gui_disable_input = true
	add_child(_viewport)

	var stage := Node3D.new()
	_viewport.add_child(stage)
	var environment := WorldEnvironment.new()
	var sky := Environment.new()
	sky.background_mode = Environment.BG_COLOR
	sky.background_color = Color(0.06, 0.05, 0.10)
	sky.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	sky.ambient_light_color = Color(0.72, 0.68, 0.85)
	sky.ambient_light_energy = 0.75
	environment.environment = sky
	stage.add_child(environment)

	_add_light(stage, Vector3(2.0, 3.0, -3.0), Color(0.88, 0.90, 1.0), 1.5)
	_add_light(stage, Vector3(-2.0, 1.8, 2.0), Color(0.70, 0.35, 1.0), 1.2)

	_rig = RIG_SCENE.instantiate() as PlayerModelRig
	if _rig is PlayerModelRigGLB:
		(_rig as PlayerModelRigGLB).use_custom_idle = false
	stage.add_child(_rig)
	_rig.apply_zombie_visuals()
	_rig.set_back_containers(false, 0.0, false, 0.0, false)

	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 2.15
	stage.add_child(camera)
	camera.position = Vector3(1.45, 1.25, -4.0)
	camera.look_at(Vector3(0.0, 0.86, 0.0))
	camera.current = true
	visibility_changed.connect(_update_rendering)
	_update_rendering()


func _add_light(parent: Node3D, pos: Vector3, color: Color, energy: float) -> void:
	var light := DirectionalLight3D.new()
	light.light_color = color
	light.light_energy = energy
	parent.add_child(light)
	light.position = pos
	light.look_at(Vector3(0.0, 0.85, 0.0))


func set_corpse_equipment(corpse: Node) -> void:
	if _rig == null or not is_instance_valid(corpse) or not corpse.has_method("get_loot_slot"):
		return
	var ore: Dictionary = corpse.call("get_loot_slot", PlayerZombie.SLOT_ORE)
	var slag: Dictionary = corpse.call("get_loot_slot", PlayerZombie.SLOT_SLAG)
	var backpack: Dictionary = corpse.call("get_loot_slot", PlayerZombie.SLOT_BACKPACK_EQUIP)
	var ore_meta: Dictionary = ore.get("meta", {})
	var slag_meta: Dictionary = slag.get("meta", {})
	_rig.set_back_containers(
		ore.get("item") != null, float(ore_meta.get("total", 0.0)) / maxf(float(ore_meta.get("capacity", 100.0)), 1.0),
		slag.get("item") != null, float(slag_meta.get("slag", 0.0)) / maxf(float(slag_meta.get("capacity", 100.0)), 1.0),
		backpack.get("item") != null
	)


func _update_rendering() -> void:
	if _viewport != null:
		_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS if is_visible_in_tree() else SubViewport.UPDATE_DISABLED
