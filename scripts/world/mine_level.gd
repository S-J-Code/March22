class_name MineLevel extends Node3D
# Отдельная сцена подземного уровня: своя генерация, свой сид, своя площадка возврата.
# Всё, что здесь создано, удаляется вместе с этой сценой при возврате на базу.

const FireflySwarm = preload("res://scripts/world/mine_firefly_swarm.gd")
const FishShoal = preload("res://scripts/world/mine_fish_shoal.gd")

@export var wall_material: ShaderMaterial

var level_num: int = 1
var level_seed: int = 12345

var world_manager: WorldManager
var return_pad: MineReturnPad
var spawn_marker: Marker3D
var _fireflies: FireflySwarm
var _fish: FishShoal

signal return_to_base_requested()


func _ready() -> void:
	spawn_marker = get_node_or_null("SpawnPoint") as Marker3D
	if spawn_marker == null:
		spawn_marker = Marker3D.new()
		spawn_marker.name = "SpawnPoint"
		spawn_marker.position = Vector3.ZERO
		add_child(spawn_marker)

	world_manager = get_node_or_null("WorldManager") as WorldManager
	if world_manager == null:
		world_manager = WorldManager.new()
		world_manager.name = "WorldManager"
		add_child(world_manager)

	if wall_material != null:
		world_manager.wall_material = wall_material

	_apply_seed_and_reset()
	_spawn_return_pad()


func configure_level(p_level_num: int, p_level_seed: int) -> void:
	level_num = maxi(1, p_level_num)
	level_seed = p_level_seed
	if is_node_ready():
		_apply_seed_and_reset()
		_spawn_return_pad()


func get_spawn_position() -> Vector3:
	if spawn_marker:
		return spawn_marker.global_position + Vector3(0.0, 1.0, 0.0)
	return Vector3(0.0, 1.0, 0.0)


func _apply_seed_and_reset() -> void:
	if world_manager == null:
		return
	# Профиль биома + сид + все шумы уровня (вода/лава/руды/кольца)
	world_manager.set_level_and_seed(level_num, level_seed)
	# Пол получает биомную палитру текущего уровня
	_apply_floor_material()
	world_manager.chunk_data_map.clear()
	for c_node: Node in world_manager.active_chunks.values():
		if is_instance_valid(c_node):
			c_node.queue_free()
	world_manager.active_chunks.clear()
	if is_instance_valid(_fireflies):
		remove_child(_fireflies)
		_fireflies.queue_free()
		_fireflies = null
	if is_instance_valid(_fish):
		remove_child(_fish)
		_fish.queue_free()
		_fish = null
	if DisplayServer.get_name() != "headless":
		var profile := GameDB.get_level_def(level_num)
		var density := clampf(float(profile.get("firefly_density", 0.0)), 0.0, 1.0)
		if density > 0.0:
			_fireflies = FireflySwarm.new(world_manager, density)
			add_child(_fireflies)
		var fish_profile: Dictionary = profile.get("fish_shoal", {})
		if float(fish_profile.get("chance", 0.0)) > 0.0:
			_fish = FishShoal.new(world_manager, fish_profile)
			add_child(_fish)


func _apply_floor_material() -> void:
	var floor_mesh: MeshInstance3D = get_node_or_null("MineFloor/MineFloorMesh") as MeshInstance3D
	if floor_mesh == null:
		return
	# Визуал пола едет за игроком (страховочная плоскость; пол рендерится почанково)
	if world_manager != null:
		world_manager.set_floor_node(floor_mesh)
	var mat: ShaderMaterial = null
	var surf_mat: Material = floor_mesh.get_surface_override_material(0)
	if surf_mat is ShaderMaterial:
		mat = surf_mat as ShaderMaterial
	elif floor_mesh.material_override is ShaderMaterial:
		mat = floor_mesh.material_override as ShaderMaterial
	if mat != null:
		world_manager.set_floor_material(mat)

	# Пол теперь почанковый и неровный (ChunkNode.FloorMesh): плоская плоскость
	# остаётся только носителем материала, поэтому её визуал скрыт.
	floor_mesh.visible = false
	# WorldBoundaryShape3D на y = 0 не даёт спускаться в низины и утопленные
	# русла (до -0.36 м), поэтому вся нода MineFloor опущена на -5 м как
	# страховочная сетка от провала под карту.
	var floor_body: Node3D = get_node_or_null("MineFloor") as Node3D
	if floor_body != null:
		floor_body.position.y = -5.0


func _spawn_return_pad() -> void:
	var pad_pos: Vector3 = spawn_marker.global_position if spawn_marker else Vector3.ZERO
	if return_pad == null or not is_instance_valid(return_pad):
		return_pad = MineReturnPad.new()
		return_pad.name = "MineReturnPad"
		return_pad.return_to_base_requested.connect(func() -> void: return_to_base_requested.emit())
		add_child(return_pad)
	return_pad.global_position = pad_pos
	return_pad.set_level(level_num)
