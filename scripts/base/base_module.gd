class_name BaseModule extends Node3D
# Модуль базы March22: пол с цветовой полосой функции, стены с dither-вырезанием,
# отдельная крыша БЕЗ коллизий, которая растворяется, когда игрок заходит внутрь.
# Пол и коллизия пола общие (бесконечная плоскость в BaseWorld) — модуль только визуал.

@export var module_size: Vector2 = Vector2(12.0, 11.0)  # x, z в метрах
@export var wall_height: float = 2.9
@export var wall_thickness: float = 0.24
@export var accent_color: Color = Color(0.25, 0.80, 1.0)
@export var open_south: bool = true
@export var door_width: float = 2.4
@export var build_roof: bool = true

const DITHER_SHADER_PATH: String = "res://shaders/base_dither.gdshader"
const ROOF_FADE_TIME: float = 0.22

var _roof_mat: ShaderMaterial
var _roof_trim_mat: ShaderMaterial
var _roof_tween: Tween
var _player_inside: bool = false
var _build_mode_forced: bool = false
# Стены по сторонам света: "north"/"south"/"west"/"east" → Array[StaticBody3D].
var _walls: Dictionary = {}

signal player_occupancy_changed(module: BaseModule, inside: bool)


func _ready() -> void:
	_build_floor()
	_build_walls()
	if build_roof:
		_build_roof()
	_build_interior_lights()
	_build_trigger_area()


# Принудительно открыть/закрыть крыши (режим строительства).
func set_build_mode_reveal(reveal: bool) -> void:
	_build_mode_forced = reveal
	_animate_roof(1.0 if (_player_inside or _build_mode_forced) else 0.0)


func is_player_inside() -> bool:
	return _player_inside


func _build_floor() -> void:
	var floor_mi := MeshInstance3D.new()
	floor_mi.name = "ModuleFloor"
	var floor_mesh := BoxMesh.new()
	floor_mesh.size = Vector3(module_size.x - 0.1, 0.08, module_size.y - 0.1)
	floor_mi.mesh = floor_mesh
	floor_mi.position = Vector3(0.0, 0.04, 0.0)
	floor_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var floor_mat := StandardMaterial3D.new()
	floor_mat.albedo_color = Color(0.16, 0.18, 0.21)
	floor_mat.roughness = 0.72
	floor_mi.material_override = floor_mat
	add_child(floor_mi)

	# Цветная полоса-ориентир функции модуля (жилой хаб — голубой O2).
	var trim_mi := MeshInstance3D.new()
	trim_mi.name = "FunctionTrim"
	var trim_mesh := BoxMesh.new()
	trim_mesh.size = Vector3(module_size.x - 0.9, 0.03, 0.14)
	trim_mi.mesh = trim_mesh
	trim_mi.position = Vector3(0.0, 0.1, -module_size.y * 0.5 + 0.5)
	trim_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var trim_mat := StandardMaterial3D.new()
	trim_mat.albedo_color = accent_color
	trim_mat.emission_enabled = true
	trim_mat.emission = accent_color
	trim_mat.emission_energy_multiplier = 1.4
	trim_mi.material_override = trim_mat
	add_child(trim_mi)


func _build_walls() -> void:
	var dither_shader: Shader = load(DITHER_SHADER_PATH)
	if dither_shader == null:
		push_error("BaseModule: не найден шейдер %s" % DITHER_SHADER_PATH)
		return

	var wall_mat := ShaderMaterial.new()
	wall_mat.shader = dither_shader
	wall_mat.set_shader_parameter("albedo_color", Color(0.28, 0.31, 0.36, 1.0))
	wall_mat.set_shader_parameter("roughness_val", 0.7)
	wall_mat.set_shader_parameter("metallic_val", 0.3)
	wall_mat.set_shader_parameter("enable_player_cutout", true)
	wall_mat.set_shader_parameter("cutout_radius", 2.2)

	var hw: float = module_size.x * 0.5
	var hd: float = module_size.y * 0.5
	var t: float = wall_thickness

	# Север (глухая), запад, восток.
	_add_wall("north", Vector3(module_size.x, wall_height, t), Vector3(0.0, wall_height * 0.5, -hd), wall_mat)
	_add_wall("west", Vector3(t, wall_height, module_size.y), Vector3(-hw, wall_height * 0.5, 0.0), wall_mat)
	_add_wall("east", Vector3(t, wall_height, module_size.y), Vector3(hw, wall_height * 0.5, 0.0), wall_mat)

	if not open_south:
		_add_wall("south", Vector3(module_size.x, wall_height, t), Vector3(0.0, wall_height * 0.5, hd), wall_mat)
	else:
		# Юг с проёмом под шлюз.
		var side_w: float = maxf((module_size.x - door_width) * 0.5, 0.4)
		_add_wall("south", Vector3(side_w, wall_height, t), Vector3(-hw + side_w * 0.5, wall_height * 0.5, hd), wall_mat)
		_add_wall("south", Vector3(side_w, wall_height, t), Vector3(hw - side_w * 0.5, wall_height * 0.5, hd), wall_mat)


# Снести стену(ы) стороны side ("north"/"south"/"west"/"east"), чтобы открыть проход.
func open_doorway(side: String) -> void:
	if not _walls.has(side):
		return
	for n in (_walls[side] as Array):
		if is_instance_valid(n):
			(n as Node).queue_free()
	_walls.erase(side)


func _add_wall(side: String, sz: Vector3, pos: Vector3, mat: Material) -> void:
	var body := StaticBody3D.new()
	body.name = "ModuleWall"
	body.collision_layer = 1  # WorldWalls
	body.collision_mask = 0
	body.position = pos

	var col := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = sz
	col.shape = shape
	body.add_child(col)

	var bm := BoxMesh.new()
	bm.size = sz

	# Видимая стена (dither) — не отбрасывает тень.
	var mi := MeshInstance3D.new()
	mi.mesh = bm
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	body.add_child(mi)

	# shadow_proxy: двойник той же формы, только для теней.
	var shadow_mi := MeshInstance3D.new()
	shadow_mi.name = "ShadowProxy"
	shadow_mi.mesh = bm
	shadow_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	body.add_child(shadow_mi)

	add_child(body)
	if not _walls.has(side):
		_walls[side] = []
	(_walls[side] as Array).append(body)


func _build_roof() -> void:
	var dither_shader: Shader = load(DITHER_SHADER_PATH)
	if dither_shader == null:
		return

	_roof_mat = ShaderMaterial.new()
	_roof_mat.shader = dither_shader
	_roof_mat.set_shader_parameter("albedo_color", Color(0.22, 0.25, 0.30, 1.0))
	_roof_mat.set_shader_parameter("roughness_val", 0.75)
	_roof_mat.set_shader_parameter("metallic_val", 0.35)
	_roof_mat.set_shader_parameter("enable_player_cutout", false)
	_roof_mat.set_shader_parameter("roof_dissolve", 0.0)

	# Рамка по краю крыши светится и растворяется вместе с ней.
	_roof_trim_mat = ShaderMaterial.new()
	_roof_trim_mat.shader = dither_shader
	_roof_trim_mat.set_shader_parameter("albedo_color", accent_color.darkened(0.35))
	_roof_trim_mat.set_shader_parameter("roughness_val", 0.5)
	_roof_trim_mat.set_shader_parameter("metallic_val", 0.2)
	_roof_trim_mat.set_shader_parameter("enable_player_cutout", false)
	_roof_trim_mat.set_shader_parameter("roof_dissolve", 0.0)
	_roof_trim_mat.set_shader_parameter("emission_color", accent_color)
	_roof_trim_mat.set_shader_parameter("emission_energy", 1.6)

	var roof_mi := MeshInstance3D.new()
	roof_mi.name = "ModuleRoof"
	var roof_mesh := BoxMesh.new()
	roof_mesh.size = Vector3(module_size.x + 0.2, 0.18, module_size.y + 0.2)
	roof_mi.mesh = roof_mesh
	roof_mi.position = Vector3(0.0, wall_height + 0.09, 0.0)
	roof_mi.material_override = _roof_mat
	# Тень от растворённой крыши осталась бы висеть в воздухе — отключаем.
	roof_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(roof_mi)

	# shadow_proxy: невидимый двойник крыши только для теней. При растворении
	# крыши через discard свет больше не заливает интерьер Хаба.
	var roof_shadow := MeshInstance3D.new()
	roof_shadow.name = "ModuleRoofShadow"
	roof_shadow.mesh = roof_mesh
	roof_shadow.position = roof_mi.position
	roof_shadow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	add_child(roof_shadow)

	# Светящаяся рамка по краю крыши: растворяется тем же roof_dissolve,
	# чтобы над интерьером не оставалось непрозрачной «крышки».
	var rim_y: float = wall_height + 0.19
	var rw: float = module_size.x + 0.2
	var rd: float = module_size.y + 0.2
	for side in [-1.0, 1.0]:
		_add_roof_rim(Vector3(rw, 0.05, 0.12), Vector3(0.0, rim_y, side * (rd * 0.5 - 0.07)))
		_add_roof_rim(Vector3(0.12, 0.05, rd), Vector3(side * (rw * 0.5 - 0.07), rim_y, 0.0))


func _add_roof_rim(sz: Vector3, pos: Vector3) -> void:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = sz
	mi.mesh = bm
	mi.position = pos
	mi.material_override = _roof_trim_mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)


func _build_interior_lights() -> void:
	var half_len: float = module_size.y * 0.5
	for z in [-half_len * 0.55, half_len * 0.45]:
		var light := OmniLight3D.new()
		light.position = Vector3(0.0, wall_height - 0.35, z)
		light.light_color = Color(0.92, 0.96, 1.0)
		light.light_energy = 1.5
		light.omni_range = 8.0
		light.shadow_enabled = false  # Инвариант: без динамических теней от ламп
		add_child(light)


func _build_trigger_area() -> void:
	var area := Area3D.new()
	area.name = "OccupancyArea"
	area.collision_layer = 0
	area.collision_mask = 4  # Layer 3: Player (player.tscn collision_layer = 4)
	area.monitorable = false
	var col := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(module_size.x - 0.4, wall_height, module_size.y - 0.4)
	col.shape = shape
	col.position = Vector3(0.0, wall_height * 0.5, 0.0)
	area.add_child(col)
	area.body_entered.connect(_on_body_entered)
	area.body_exited.connect(_on_body_exited)
	add_child(area)


func _on_body_entered(body: Node3D) -> void:
	if not (body is CharacterBody3D):
		return
	_player_inside = true
	_animate_roof(1.0)
	player_occupancy_changed.emit(self, true)


func _on_body_exited(body: Node3D) -> void:
	if not (body is CharacterBody3D):
		return
	_player_inside = false
	_animate_roof(1.0 if _build_mode_forced else 0.0)
	player_occupancy_changed.emit(self, false)


func _animate_roof(target: float) -> void:
	if _roof_mat == null:
		return
	if _roof_tween != null and _roof_tween.is_valid():
		_roof_tween.kill()
	var current: float = float(_roof_mat.get_shader_parameter("roof_dissolve"))
	if is_equal_approx(current, target):
		return
	_roof_tween = create_tween()
	_roof_tween.tween_method(_set_roof_dissolve, current, target, ROOF_FADE_TIME)


func _set_roof_dissolve(v: float) -> void:
	if _roof_mat != null:
		_roof_mat.set_shader_parameter("roof_dissolve", v)
	if _roof_trim_mat != null:
		_roof_trim_mat.set_shader_parameter("roof_dissolve", v)
