class_name BaseAirlock extends StaticBody3D
# Шлюз базы как событие: 1.4 с цикл с индикатором давления и тёплым пятном света
# снаружи. Переход переключает атмосферу (снаружи тратится O2, внутри — нет).

@export var cycle_duration: float = 1.4   # апгрейдом можно снижать до 0.5 с
@export var interact_range: float = 3.0
@export var inside_offset: float = -2.05  # куда выставляет игрока цикл «внутрь» (локальный z)
@export var outside_offset: float = 2.10  # куда выставляет игрока цикл «наружу»

var _is_cycling: bool = false
var _status_mat: StandardMaterial3D
var _warm_light: OmniLight3D

signal airlock_cycle_completed(player: Node3D, went_outside: bool)


func _ready() -> void:
	collision_layer = 8  # Layer 4: Interactables (ловит WorldHoverUI)
	collision_mask = 0
	add_to_group("base_stations")
	_build_visuals()


func get_hover_title() -> String:
	if _is_cycling:
		return "Шлюз «Горло» (цикл...)"
	return "Шлюз «Горло»"


func is_cycling() -> bool:
	return _is_cycling


func interact(player: Node) -> void:
	if _is_cycling or not (player is Node3D):
		return
	_run_cycle(player as Node3D)


func _run_cycle(player: Node3D) -> void:
	_is_cycling = true
	_set_lamp_color(Color(1.0, 0.55, 0.12))  # янтарный — идёт цикл

	# Игрок севернее шлюза (внутри модуля) — выводим наружу, иначе заводим внутрь.
	var going_outside: bool = player.global_position.z < global_position.z
	var target_z: float = global_position.z + (outside_offset if going_outside else inside_offset)
	var label_text: String = "Декомпрессия..." if going_outside else "Выравнивание давления..."

	var tw := create_tween()
	tw.tween_method(_apply_cycle_progress.bind(player, label_text), 0.0, 1.0, cycle_duration)
	await tw.finished

	if is_instance_valid(player):
		if player is CharacterBody3D:
			(player as CharacterBody3D).velocity = Vector3.ZERO
		player.global_position = Vector3(global_position.x, player.global_position.y, target_z)
		if player.has_signal("action_progress"):
			player.action_progress.emit(0.0, "")

	_set_lamp_color(Color(0.25, 0.95, 0.55))  # зелёный — готов
	_is_cycling = false
	airlock_cycle_completed.emit(player, going_outside)


func _apply_cycle_progress(p: float, player: Node3D, label_text: String) -> void:
	if is_instance_valid(player) and player.has_signal("action_progress"):
		player.action_progress.emit(p, label_text)


func _set_lamp_color(c: Color) -> void:
	if _status_mat == null:
		return
	_status_mat.albedo_color = c
	_status_mat.emission = c
	if _warm_light != null:
		_warm_light.light_color = c.lerp(Color(1.0, 0.72, 0.38), 0.55)


func _build_visuals() -> void:
	var col := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(2.4, 2.2, 1.3)
	col.shape = shape
	col.position = Vector3(0.0, 1.1, 0.0)
	add_child(col)

	# Pylons по бокам проёма + перекладина: игрок проходит между ними.
	var frame_mat := StandardMaterial3D.new()
	frame_mat.albedo_color = Color(0.24, 0.26, 0.30)
	frame_mat.metallic = 0.45
	frame_mat.roughness = 0.55

	for sx in [-1.16, 1.16]:
		var pylon := MeshInstance3D.new()
		var pm := BoxMesh.new()
		pm.size = Vector3(0.18, 2.2, 1.3)
		pylon.mesh = pm
		pylon.position = Vector3(sx, 1.1, 0.0)
		pylon.material_override = frame_mat
		add_child(pylon)

	var lintel := MeshInstance3D.new()
	var lm_box := BoxMesh.new()
	lm_box.size = Vector3(2.5, 0.22, 1.3)
	lintel.mesh = lm_box
	lintel.position = Vector3(0.0, 2.31, 0.0)
	lintel.material_override = frame_mat
	add_child(lintel)

	# Верхний индикатор состояния, читается сверху при камере 45–55°.
	_status_mat = StandardMaterial3D.new()
	_status_mat.albedo_color = Color(0.25, 0.95, 0.55)
	_status_mat.emission_enabled = true
	_status_mat.emission = _status_mat.albedo_color
	_status_mat.emission_energy_multiplier = 2.4
	var lamp := MeshInstance3D.new()
	var lamp_mesh := BoxMesh.new()
	lamp_mesh.size = Vector3(1.6, 0.08, 0.4)
	lamp.mesh = lamp_mesh
	lamp.position = Vector3(0.0, 2.46, 0.0)
	lamp.material_override = _status_mat
	lamp.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(lamp)

	# Тёплый свет шлюза, растекающийся пятном по грунту снаружи.
	_warm_light = OmniLight3D.new()
	_warm_light.name = "AirlockWarmLight"
	_warm_light.position = Vector3(0.0, 1.7, 1.5)
	_warm_light.light_color = Color(1.0, 0.72, 0.38)
	_warm_light.light_energy = 2.2
	_warm_light.omni_range = 7.5
	_warm_light.shadow_enabled = false
	add_child(_warm_light)
