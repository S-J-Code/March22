class_name BaseStation extends StaticBody3D
# Базовый класс аппаратов и станков базы. Имя станка больше не висит в 3D
# (Label3D убран): его показывает WorldHoverUI при наведении, а состояние
# читается по светящейся полосе-индикатору на верхней грани.

@export var station_id: String = "station"
@export var display_name: String = "Аппарат"
@export var box_size: Vector3 = Vector3(1.2, 1.2, 1.2)
@export var box_color: Color = Color(0.35, 0.45, 0.58)
@export var interact_range: float = 3.2

var network_station_key: String = ""

var _mesh_inst: MeshInstance3D
var _indicator_mat: StandardMaterial3D

signal station_interacted(station: BaseStation, player: Node)
signal station_state_changed(station: BaseStation)


func _ready() -> void:
	collision_layer = 8  # Layer 4: Interactables
	collision_mask = 0
	add_to_group("base_stations")
	_build_placeholder_visuals()


func _build_placeholder_visuals() -> void:
	var col := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = box_size
	col.shape = shape
	col.position.y = box_size.y * 0.5
	add_child(col)

	# Процедурная модель устройства; BoxMesh остаётся только как fallback для неизвестных id.
	var built: Dictionary = BaseStationMeshes.build(station_id, box_size, box_color)
	if not built.is_empty():
		add_child(built["root"] as Node3D)
		_indicator_mat = built["indicator_mat"] as StandardMaterial3D
		return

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

	_build_top_indicator(
		box_color,
		Vector3(box_size.x * 0.72, 0.05, box_size.z * 0.35),
		Vector3(0.0, box_size.y + 0.03, 0.0)
	)


# Светящаяся полоса состояния на верхней грани станка.
func _build_top_indicator(accent: Color, size: Vector3, local_pos: Vector3) -> void:
	var screen := MeshInstance3D.new()
	screen.name = "TopIndicator"
	var sm := BoxMesh.new()
	sm.size = size
	screen.mesh = sm
	screen.position = local_pos
	screen.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	_indicator_mat = StandardMaterial3D.new()
	_indicator_mat.albedo_color = accent
	_indicator_mat.emission_enabled = true
	_indicator_mat.emission = accent
	_indicator_mat.emission_energy_multiplier = 2.0
	screen.material_override = _indicator_mat
	add_child(screen)


func get_hover_title() -> String:
	var suffix: String = _get_status_suffix().replace("\n", " ")
	if suffix.is_empty():
		return display_name
	return "%s · %s" % [display_name, suffix]


func _get_status_suffix() -> String:
	return ""


# Состояние раньше переписывало Label3D; теперь оно уходит в строку наведения.
func _update_label() -> void:
	pass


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
