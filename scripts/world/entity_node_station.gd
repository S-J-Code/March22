extends BaseStation

signal node_requested(node_key: String)

var node_key: String
var aspect: String
var _trial_visual: Node3D
var _trial_motion: Tween


func _build_placeholder_visuals() -> void:
	var collision := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(0.9, 1.1, 0.65)
	collision.shape = shape
	collision.position.y = 0.55
	add_child(collision)
	var model := load("res://assets/models/entity_items/node_%s.glb" % aspect) as PackedScene
	if model != null:
		var visual := model.instantiate() as Node3D
		visual.position.y = 0.65
		add_child(visual)


func _on_interact(_player: Node) -> void:
	node_requested.emit(node_key)


func _ready() -> void:
	super._ready()
	add_to_group("entity_node_stations")


func set_trial_active(active: bool) -> void:
	if active and not is_instance_valid(_trial_visual):
		if aspect == "reaper":
			var tag := preload("res://assets/models/entity_items/predecessor_tag.glb").instantiate() as Node3D
			_trial_visual = tag
			tag.scale = Vector3.ONE * 0.5
		else:
			var visual := MeshInstance3D.new()
			var sphere := SphereMesh.new()
			sphere.radius = 0.13
			sphere.height = 0.26
			var material := StandardMaterial3D.new()
			material.albedo_color = Color("#d79567")
			material.emission_enabled = true
			material.emission = Color("#ff7146")
			material.emission_energy_multiplier = 1.5
			sphere.material = material
			visual.mesh = sphere
			_trial_visual = visual
		add_child(_trial_visual)
		_trial_visual.position = Vector3(0.0, 0.7, 1.1)
		_trial_motion = create_tween().set_loops()
		_trial_motion.tween_property(_trial_visual, "position:y", 0.95, 0.7).set_trans(Tween.TRANS_SINE)
		_trial_motion.tween_property(_trial_visual, "position:y", 0.7, 0.7).set_trans(Tween.TRANS_SINE)
		if aspect == "reaper":
			_trial_motion.parallel().tween_property(_trial_visual, "rotation:y", 0.3, 0.7)
			_trial_motion.parallel().tween_property(_trial_visual, "rotation:y", 0.0, 0.7).set_delay(0.7)
	elif not active and is_instance_valid(_trial_visual):
		if _trial_motion != null:
			_trial_motion.kill()
		_trial_visual.queue_free()
		_trial_visual = null
