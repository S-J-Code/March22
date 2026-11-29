class_name BaseWorld extends Node3D
# Локация базы игрока (дом) с аппаратами и площадкой бур-лифта.
# Сцена самодостаточна: пол, стены, свет, станки и точка спавна живут здесь
# и удаляются вместе со сценой при спуске в шахту.

var chest: BaseStationsImpl.BaseChest
var ore_sorter: BaseStationsImpl.OreSorterStation
var battery_charger: BaseStationsImpl.BatteryChargerStation
var workbench: BaseStationsImpl.WorkbenchStation
var elevator_pad: BaseStationsImpl.DrillElevatorPad
var o2_gen: BaseStationsImpl.OxygenGeneratorStation
var ration_fab: BaseStationsImpl.RationFabricatorStation
var water_purifier: BaseStationsImpl.WaterPurifierStation

const ROOM_HALF: float = 9.0
const WALL_HEIGHT: float = 3.2


func _ready() -> void:
	_build_room()
	_build_walls()
	_build_stations()


func get_spawn_position() -> Vector3:
	var sp := get_node_or_null("SpawnPoint") as Marker3D
	if sp != null:
		return sp.global_position + Vector3(0.0, 1.0, 0.0)
	return Vector3(0.0, 1.0, 3.5)


func _build_room() -> void:
	var floor_body := StaticBody3D.new()
	floor_body.name = "BaseFloor"
	floor_body.collision_layer = 2  # Floor
	floor_body.collision_mask = 0
	var f_col := CollisionShape3D.new()
	var f_box := BoxShape3D.new()
	f_box.size = Vector3(ROOM_HALF * 2.0, 1.0, ROOM_HALF * 2.0)
	f_col.shape = f_box
	f_col.position = Vector3(0.0, -0.5, 0.0)
	floor_body.add_child(f_col)

	var f_mesh := MeshInstance3D.new()
	var bmesh := BoxMesh.new()
	bmesh.size = Vector3(ROOM_HALF * 2.0, 1.0, ROOM_HALF * 2.0)
	f_mesh.mesh = bmesh
	f_mesh.position = Vector3(0.0, -0.5, 0.0)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.22, 0.24, 0.28)
	mat.roughness = 0.85
	f_mesh.material_override = mat
	floor_body.add_child(f_mesh)
	add_child(floor_body)

	# Лёгкий базовый свет в доме
	var light := OmniLight3D.new()
	light.position = Vector3(0.0, 4.0, 0.0)
	light.omni_range = 16.0
	light.light_energy = 1.6
	add_child(light)


func _build_walls() -> void:
	# Четыре стены дома: держат игрока внутри локации, чтобы он не ушёл в пустоту
	var sides: Array = [
		{"pos": Vector3(0.0, 0.0, -ROOM_HALF), "size": Vector3(ROOM_HALF * 2.0, WALL_HEIGHT, 0.5)},
		{"pos": Vector3(0.0, 0.0, ROOM_HALF), "size": Vector3(ROOM_HALF * 2.0, WALL_HEIGHT, 0.5)},
		{"pos": Vector3(-ROOM_HALF, 0.0, 0.0), "size": Vector3(0.5, WALL_HEIGHT, ROOM_HALF * 2.0)},
		{"pos": Vector3(ROOM_HALF, 0.0, 0.0), "size": Vector3(0.5, WALL_HEIGHT, ROOM_HALF * 2.0)},
	]
	var wall_mat := StandardMaterial3D.new()
	wall_mat.albedo_color = Color(0.16, 0.17, 0.20)
	wall_mat.roughness = 0.9

	for side: Dictionary in sides:
		var wall := StaticBody3D.new()
		wall.name = "BaseWall"
		wall.collision_layer = 1  # WorldWalls
		wall.collision_mask = 0
		var col := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = side["size"]
		col.shape = box
		col.position.y = WALL_HEIGHT * 0.5
		wall.add_child(col)

		var mi := MeshInstance3D.new()
		var mesh := BoxMesh.new()
		mesh.size = side["size"]
		mi.mesh = mesh
		mi.position.y = WALL_HEIGHT * 0.5
		mi.material_override = wall_mat
		wall.add_child(mi)

		wall.position = side["pos"]
		add_child(wall)


func _build_stations() -> void:
	chest = BaseStationsImpl.BaseChest.new()
	chest.position = Vector3(-4.0, 0.0, -2.0)
	add_child(chest)

	o2_gen = BaseStationsImpl.OxygenGeneratorStation.new()
	o2_gen.position = Vector3(-4.0, 0.0, 1.0)
	add_child(o2_gen)

	ration_fab = BaseStationsImpl.RationFabricatorStation.new()
	ration_fab.position = Vector3(4.0, 0.0, -2.0)
	add_child(ration_fab)

	water_purifier = BaseStationsImpl.WaterPurifierStation.new()
	water_purifier.position = Vector3(4.0, 0.0, 1.0)
	add_child(water_purifier)

	elevator_pad = BaseStationsImpl.DrillElevatorPad.new()
	elevator_pad.position = Vector3(0.0, 0.0, -3.5)
	add_child(elevator_pad)

	ore_sorter = BaseStationsImpl.OreSorterStation.new()
	ore_sorter.position = Vector3(-1.8, 0.0, 2.2)
	add_child(ore_sorter)

	battery_charger = BaseStationsImpl.BatteryChargerStation.new()
	battery_charger.position = Vector3(1.8, 0.0, 2.2)
	add_child(battery_charger)

	workbench = BaseStationsImpl.WorkbenchStation.new()
	workbench.position = Vector3(0.0, 0.0, 2.5)
	add_child(workbench)
