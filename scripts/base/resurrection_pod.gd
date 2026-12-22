class_name ResurrectionPod extends BaseStation
# Капсула «Кокон»: точка возврата из глубин March22 + аварийное СЖО (анти-софтлок).
# Заменяет старый StasisCradle в Хабе.

const ENTITY_COLOR: Color = Color(0.9, 0.2, 0.35)
var _lid_pivot: Node3D
var _core_mat: StandardMaterial3D
var entity_altar: BaseStation


func _init() -> void:
	station_id = "resurrection_pod"
	display_name = "Кокон (Аварийное СЖО)"
	box_size = Vector3(1.1, 1.25, 1.7)
	box_color = ENTITY_COLOR


func _build_placeholder_visuals() -> void:
	var col := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = box_size
	col.shape = shape
	col.position.y = box_size.y * 0.5
	add_child(col)

	var bark := BaseGfx.solid_mat(Color(0.11, 0.08, 0.10), 0.92, 0.08)
	var bone := BaseGfx.solid_mat(Color(0.62, 0.56, 0.50), 0.72, 0.10)
	_core_mat = BaseGfx.solid_mat(ENTITY_COLOR, 0.22, 0.05, ENTITY_COLOR, 1.8)
	_indicator_mat = _core_mat

	# Ложе из тёмной коры и внутреннее багровое свечение
	BaseGfx.add_box(self, Vector3(1.05, 0.38, 1.65), Vector3(0.0, 0.19, 0.0), bark)
	BaseGfx.add_box(self, Vector3(0.72, 0.08, 1.32), Vector3(0.0, 0.42, 0.0), _core_mat)

	# Костяные рёбра по бокам
	for i in range(-2, 3):
		var z: float = float(i) * 0.30
		BaseGfx.add_box(self, Vector3(0.10, 0.46, 0.09), Vector3(-0.48, 0.54, z), bone, false, Vector3(0.0, 0.0, -18.0))
		BaseGfx.add_box(self, Vector3(0.10, 0.46, 0.09), Vector3(0.48, 0.54, z), bone, false, Vector3(0.0, 0.0, 18.0))

	# Крышка (откидывается при пробуждении)
	_lid_pivot = Node3D.new()
	_lid_pivot.position = Vector3(0.0, 0.72, -0.78)
	add_child(_lid_pivot)
	BaseGfx.add_box(_lid_pivot, Vector3(0.86, 0.14, 1.46), Vector3(0.0, 0.08, 0.73), bark)
	BaseGfx.add_box(_lid_pivot, Vector3(0.28, 0.05, 0.96), Vector3(0.0, 0.17, 0.73), _core_mat)
	entity_altar = preload("res://scripts/base/entity_altar.gd").new()
	entity_altar.position = Vector3(0.0, 0.15, -0.94)
	entity_altar.rotation.y = PI
	add_child(entity_altar)


func _process(_delta: float) -> void:
	if _core_mat:
		var pulse: float = 0.75 + 0.25 * sin(Time.get_ticks_msec() * 0.0025)
		_core_mat.emission_energy_multiplier = 1.6 * pulse


func play_wake_anim() -> void:
	if _lid_pivot == null:
		return
	_lid_pivot.rotation_degrees.x = 0.0
	var tw := create_tween()
	tw.tween_property(_lid_pivot, "rotation_degrees:x", -62.0, 0.55).set_trans(Tween.TRANS_SINE)
	tw.tween_interval(1.2)
	tw.tween_property(_lid_pivot, "rotation_degrees:x", 0.0, 0.75).set_trans(Tween.TRANS_SINE)


func _on_interact(player: Node) -> void:
	if player == null:
		return
	var surv: SuitSurvivalComponent = player.get("survival") as SuitSurvivalComponent
	if surv == null:
		return
	var restored: PackedStringArray = []
	if surv.oxygen < 60.0:
		surv.refill_oxygen(60.0 - surv.oxygen)
		restored.append("O2 60%")
	if surv.battery < 50.0:
		surv.recharge_battery(50.0 - surv.battery)
		restored.append("BAT 50%")
	var need_f: float = maxf(0.0, 60.0 - surv.food)
	var need_w: float = maxf(0.0, 60.0 - surv.water)
	if need_f > 0.5 or need_w > 0.5:
		surv.restore_food_water(need_f, need_w)
		restored.append("Питание/Вода 60%")
	if player.has_signal("status_message"):
		if restored.is_empty():
			player.status_message.emit("Кокон: показатели костюма выше аварийного минимума.", 1.8)
		else:
			player.status_message.emit("Кокон (аварийное СЖО): " + ", ".join(restored), 2.2)
