class_name BaseStation extends StaticBody3D
# Базовый класс для аппаратов, станков и площадок на базе игрока.

@export var station_id: String = "station"
@export var display_name: String = "Аппарат"
@export var box_size: Vector3 = Vector3(1.2, 1.2, 1.2)
@export var box_color: Color = Color(0.35, 0.45, 0.58)
@export var interact_range: float = 3.2

var _mesh_inst: MeshInstance3D
var _label_3d: Label3D

signal station_interacted(station: BaseStation, player: Node)
signal station_state_changed(station: BaseStation)


func _ready() -> void:
	collision_layer = 8  # Layer 4: Interactables
	collision_mask = 0
	add_to_group("base_stations")
	_build_placeholder_visuals()
	_update_label()


func _build_placeholder_visuals() -> void:
	var col := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = box_size
	col.shape = shape
	col.position.y = box_size.y * 0.5
	add_child(col)

	_mesh_inst = MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = box_size
	_mesh_inst.mesh = box
	_mesh_inst.position.y = box_size.y * 0.5

	var mat := StandardMaterial3D.new()
	mat.albedo_color = box_color
	mat.roughness = 0.55
	mat.metallic = 0.2
	_mesh_inst.material_override = mat
	add_child(_mesh_inst)

	_label_3d = Label3D.new()
	_label_3d.text = display_name
	_label_3d.position = Vector3(0.0, box_size.y + 0.45, 0.0)
	_label_3d.font_size = 34
	_label_3d.outline_size = 8
	_label_3d.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	add_child(_label_3d)


func get_hover_title() -> String:
	return display_name


func _get_status_suffix() -> String:
	return ""


func _update_label() -> void:
	if _label_3d == null:
		return
	var suffix: String = _get_status_suffix()
	_label_3d.text = display_name if suffix.is_empty() else "%s\n%s" % [display_name, suffix]


func interact(player: Node) -> void:
	_on_interact(player)
	_update_label()
	station_state_changed.emit(self)
	station_interacted.emit(self, player)


func _on_interact(_player: Node) -> void:
	pass


func get_save_data() -> Dictionary:
	return {}


func load_save_data(_data: Dictionary) -> void:
	_update_label()
