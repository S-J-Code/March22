extends BaseStation

signal journal_requested()

const MODEL = preload("res://assets/models/entity_items/cocoon_altar.glb")
const ASPECTS: Array[String] = ["strata", "parasite", "reaper", "darkness"]
var _seals: Dictionary = {}


func _init() -> void:
	station_id = "entity_altar"
	display_name = "Алтарь Кокона"
	box_size = Vector3(0.9, 0.9, 0.25)


func _build_placeholder_visuals() -> void:
	var collision := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = box_size
	collision.shape = shape
	collision.position.y = box_size.y * 0.5
	add_child(collision)
	var model := MODEL.instantiate() as Node3D
	add_child(model)
	model.position.y = 0.45
	model.scale = Vector3.ONE * 0.65


func _on_interact(_player: Node) -> void:
	journal_requested.emit()


func show_seals(seals: Dictionary) -> void:
	for index in ASPECTS.size():
		var aspect := ASPECTS[index]
		if seals.has(aspect) and not _seals.has(aspect):
			var scene := load("res://assets/models/entity_items/seal_%s.glb" % aspect) as PackedScene
			if scene == null:
				continue
			var model := scene.instantiate() as Node3D
			add_child(model)
			model.position = Vector3(-0.29 + index * 0.19, 0.48, 0.14)
			model.scale = Vector3.ONE * 0.14
			_seals[aspect] = model
