class_name PerimeterGate extends StaticBody3D
# Ворота Периметра: единственный наземный проход из кратера «Устье» на Покров
# и обратно. Работают как станок базы — наведение мышью + ЛКМ (interact).

@export var interact_range: float = 3.4
## true — ворота ведут наружу (на Покров), false — возвращают в кратер.
var leads_to_surface: bool = true

var _lamp_mat: StandardMaterial3D


signal gate_transition_requested(to_surface: bool, player: Node3D)


func _ready() -> void:
	collision_layer = 8  # Layer 4: Interactables (ловит WorldHoverUI)
	collision_mask = 0
	add_to_group("base_stations")
	_build_visuals()


func get_hover_title() -> String:
	if leads_to_surface:
		return "Ворота Периметра · выход на Покров"
	return "Ворота Периметра · возврат в кратер"


func interact(player: Node) -> void:
	if not (player is Node3D):
		return
	var n3 := player as Node3D
	if n3.has_signal("action_progress"):
		n3.action_progress.emit(0.0, "")
	gate_transition_requested.emit(leads_to_surface, n3)


func _build_visuals() -> void:
	var col := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(3.4, 2.6, 0.9)
	col.shape = shape
	col.position = Vector3(0.0, 1.3, 0.0)
	add_child(col)

	var frame_mat := BaseGfx.solid_mat(Color(0.22, 0.24, 0.28), 0.55, 0.5)
	for sx in [-1.62, 1.62]:
		BaseGfx.add_box(self, Vector3(0.22, 2.7, 0.9), Vector3(sx, 1.35, 0.0), frame_mat)
	BaseGfx.add_box(self, Vector3(3.5, 0.26, 0.9), Vector3(0.0, 2.78, 0.0), frame_mat)

	# Светящаяся перекладина-индикатор: голубая — наружу, янтарная — внутрь.
	var lamp_col: Color = Color(0.28, 0.86, 1.0) if leads_to_surface else Color(1.0, 0.62, 0.22)
	_lamp_mat = BaseGfx.solid_mat(lamp_col, 0.4, 0.1, lamp_col, 2.4)
	BaseGfx.add_box(self, Vector3(2.6, 0.07, 0.34), Vector3(0.0, 2.92, 0.0), _lamp_mat)

	# Тёплое пятно света у прохода.
	var light := OmniLight3D.new()
	light.name = "GateLight"
	light.position = Vector3(0.0, 2.1, 0.8)
	light.light_color = lamp_col.lerp(Color.WHITE, 0.25)
	light.light_energy = 1.8
	light.omni_range = 8.0
	light.shadow_enabled = false
	add_child(light)