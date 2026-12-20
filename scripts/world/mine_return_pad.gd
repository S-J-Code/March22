class_name MineReturnPad extends StaticBody3D

var level_num: int = 1
var _label_3d: Label3D

signal return_to_base_requested()


func _ready() -> void:
	collision_layer = 8  # Layer 4: Interactables
	collision_mask = 0
	add_to_group("base_stations")
	add_to_group("points_of_interest")
	visible = false
	_build_visuals()


func _build_visuals() -> void:
	var col := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(2.8, 0.25, 2.8)
	col.shape = shape
	col.position = Vector3(0.0, 0.125, 0.0)
	add_child(col)

	# Индустриальная площадка бур-лифта + стартовое освещение островка света
	var vis := ElevatorPadVisuals.new()
	vis.name = "PadVisuals"
	vis.setup(true)
	vis.position = Vector3(0.0, 0.11, 0.0)
	add_child(vis)

	_label_3d = Label3D.new()
	_label_3d.text = "БУР-ЛИФТ [Ур. %d]\nНа базу" % level_num
	_label_3d.position = Vector3(0.0, 1.25, 0.0)
	_label_3d.font_size = 32
	_label_3d.outline_size = 8
	_label_3d.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	add_child(_label_3d)


func set_level(lvl: int) -> void:
	level_num = maxi(1, lvl)
	if _label_3d:
		_label_3d.text = "БУР-ЛИФТ [Ур. %d]\nНа базу" % level_num


func get_hover_title() -> String:
	return "Бур-лифт (Ур. %d) — На базу" % level_num


func interact(_player: Node) -> void:
	# Уезжающий лифт грохочет на всю шахту — монстры у старта это слышат.
	NoiseBus.emit_noise(global_position, "elevator", 1.0, self)
	return_to_base_requested.emit()
