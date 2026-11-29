
class_name ItemIconBaker extends Node
# Запекает процедурные 3D-модели предметов в 2D ImageTexture через скрытый SubViewport.

signal icons_baked()

const ICON_SIZE: int = 96
static var _cache: Dictionary = {}  # item_id: String -> ImageTexture
static var _instance: ItemIconBaker = null


static func get_icon(item_id: String) -> Texture2D:
	return _cache.get(item_id) as Texture2D


func _ready() -> void:
	_instance = self
	# В headless-тестах рендерера нет — слоты безопасно используют цветной fallback
	if DisplayServer.get_name() == "headless":
		return
	call_deferred("_bake_all_async")


func _bake_all_async() -> void:
	var vp := SubViewport.new()
	vp.size = Vector2i(ICON_SIZE, ICON_SIZE)
	vp.transparent_bg = true
	vp.own_world_3d = true
	vp.msaa_3d = Viewport.MSAA_4X
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(vp)

	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0, 0, 0, 0)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.55, 0.62, 0.72)
	e.ambient_light_energy = 1.15
	env.environment = e
	vp.add_child(env)

	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 0.72
	cam.position = Vector3(0.55, 0.45, 0.65)
	vp.add_child(cam)
	# Без look_at(): узел ещё не в дереве, ориентация считается через Transform3D
	cam.transform = Transform3D(Basis.IDENTITY, cam.position).looking_at(Vector3.ZERO, Vector3.UP)

	var key_light := DirectionalLight3D.new()
	key_light.light_energy = 1.8
	key_light.rotation_degrees = Vector3(-42.0, 35.0, 0.0)
	vp.add_child(key_light)

	var rim_light := DirectionalLight3D.new()
	rim_light.light_energy = 0.8
	rim_light.light_color = Color(0.65, 0.85, 1.0)
	rim_light.rotation_degrees = Vector3(-15.0, -140.0, 0.0)
	vp.add_child(rim_light)

	var holder := Node3D.new()
	vp.add_child(holder)

	var ids: Array[String] = [
		"tool_drill", "laser_pistol", "flamethrower",
		"dynamite", "flare", "ore_canister", "slag_canister",
		"o2_tank", "battery", "patch_kit",
		"mite_chitin", "mite_legs", "mite_venom", "bat_wing", "bat_echo_gland"
	]

	for item_id in ids:
		for ch in holder.get_children():
			ch.queue_free()
		await get_tree().process_frame

		var model: Node3D = build_preview_model(item_id)
		if model == null:
			continue
		holder.add_child(model)

		vp.render_target_update_mode = SubViewport.UPDATE_ONCE
		await RenderingServer.frame_post_draw
		var img: Image = vp.get_texture().get_image()
		if img != null and not img.is_empty():
			_cache[item_id] = ImageTexture.create_from_image(img)

	vp.queue_free()
	icons_baked.emit()


static func _mat(col: Color, rough: float = 0.45, metal: float = 0.3, emit: float = 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.roughness = rough
	m.metallic = metal
	if emit > 0.0:
		m.emission_enabled = true
		m.emission = col
		m.emission_energy_multiplier = emit
	return m


static func _box(p: Node3D, sz: Vector3, pos: Vector3, m: Material, rot: Vector3 = Vector3.ZERO) -> void:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new(); bm.size = sz
	mi.mesh = bm; mi.material_override = m; mi.position = pos; mi.rotation_degrees = rot
	p.add_child(mi)


static func _cyl(p: Node3D, rt: float, rb: float, h: float, pos: Vector3, m: Material, rot: Vector3 = Vector3.ZERO) -> void:
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new(); cm.top_radius = rt; cm.bottom_radius = rb; cm.height = h
	mi.mesh = cm; mi.material_override = m; mi.position = pos; mi.rotation_degrees = rot
	p.add_child(mi)


# Процедурная 3D-модель предмета: используется и для запекания иконки,
# и для живого превью в окне осмотра (окно строится по ней, а не по усреднённому кубу).
static func build_preview_model(item_id: String) -> Node3D:
	var r := Node3D.new()
	var dark := _mat(Color(0.18, 0.20, 0.24), 0.7, 0.2)
	var metal := _mat(Color(0.50, 0.54, 0.60), 0.35, 0.65)
	var yellow := _mat(Color(0.92, 0.68, 0.14), 0.55, 0.1)
	var orange := _mat(Color(0.92, 0.38, 0.12), 0.5, 0.1)
	var cyan := _mat(Color(0.22, 0.88, 1.0), 0.2, 0.0, 2.2)
	var red := _mat(Color(0.95, 0.22, 0.16), 0.4, 0.0, 1.2)
	var green := _mat(Color(0.28, 0.82, 0.36), 0.5, 0.0)

	match item_id:
		"tool_drill":
			_box(r, Vector3(0.18, 0.18, 0.34), Vector3(0, 0.02, 0.08), yellow)
			_box(r, Vector3(0.08, 0.16, 0.08), Vector3(0, -0.10, 0.18), dark, Vector3(15, 0, 0))
			_cyl(r, 0.02, 0.09, 0.28, Vector3(0, 0.02, -0.22), metal, Vector3(90, 0, 0))
			_cyl(r, 0.095, 0.095, 0.05, Vector3(0, 0.02, -0.09), orange, Vector3(90, 0, 0))
		"laser_pistol":
			_box(r, Vector3(0.08, 0.16, 0.09), Vector3(0, -0.08, 0.12), dark, Vector3(16, 0, 0))
			_box(r, Vector3(0.10, 0.12, 0.34), Vector3(0, 0.04, 0.0), metal)
			_box(r, Vector3(0.11, 0.04, 0.18), Vector3(0, 0.05, -0.02), cyan)
			_cyl(r, 0.035, 0.038, 0.16, Vector3(0, 0.04, -0.22), dark, Vector3(90, 0, 0))
		"flamethrower":
			_box(r, Vector3(0.12, 0.12, 0.30), Vector3(0, 0.05, 0.08), dark)
			_cyl(r, 0.075, 0.075, 0.28, Vector3(0, -0.06, 0.04), orange, Vector3(90, 0, 0))
			_cyl(r, 0.036, 0.04, 0.34, Vector3(0, 0.06, -0.20), metal, Vector3(90, 0, 0))
			_cyl(r, 0.045, 0.045, 0.05, Vector3(0, 0.04, -0.36), _mat(Color(1.0, 0.5, 0.1), 0.2, 0.0, 2.5), Vector3(90, 0, 0))
		"dynamite":
			for sx in [-0.05, 0.0, 0.05]:
				_cyl(r, 0.038, 0.038, 0.34, Vector3(sx, 0, 0), red)
			_box(r, Vector3(0.18, 0.06, 0.09), Vector3(0, 0, 0), dark)
			_cyl(r, 0.012, 0.012, 0.10, Vector3(0, 0.20, 0), yellow, Vector3(0, 0, -25))
		"flare":
			_cyl(r, 0.06, 0.06, 0.38, Vector3.ZERO, red, Vector3(0, 0, -22))
			_cyl(r, 0.065, 0.065, 0.07, Vector3(0.03, 0.08, 0), yellow, Vector3(0, 0, -22))
		"ore_canister":
			_cyl(r, 0.14, 0.14, 0.36, Vector3.ZERO, metal)
			_cyl(r, 0.148, 0.148, 0.12, Vector3.ZERO, cyan)
		"slag_canister":
			_cyl(r, 0.14, 0.14, 0.36, Vector3.ZERO, dark)
			_cyl(r, 0.148, 0.148, 0.14, Vector3.ZERO, orange)
		"o2_tank":
			_cyl(r, 0.12, 0.12, 0.38, Vector3.ZERO, cyan)
			_cyl(r, 0.05, 0.06, 0.08, Vector3(0, 0.22, 0), metal)
		"battery":
			_box(r, Vector3(0.22, 0.30, 0.16), Vector3.ZERO, yellow)
			_box(r, Vector3(0.10, 0.05, 0.10), Vector3(0, 0.17, 0), metal)
		"patch_kit":
			_box(r, Vector3(0.30, 0.22, 0.08), Vector3.ZERO, green)
			_box(r, Vector3(0.16, 0.05, 0.09), Vector3.ZERO, _mat(Color.WHITE, 0.4, 0.0))
			_box(r, Vector3(0.05, 0.16, 0.09), Vector3.ZERO, _mat(Color.WHITE, 0.4, 0.0))
		"mite_chitin":
			# Изогнутая хитиновая пластина панциря клеща
			_box(r, Vector3(0.28, 0.06, 0.24), Vector3(0.0, 0.03, 0.0), _mat(Color(0.56, 0.34, 0.16), 0.42, 0.25), Vector3(14.0, 0.0, 0.0))
			_box(r, Vector3(0.22, 0.05, 0.10), Vector3(0.0, 0.07, -0.08), _mat(Color(0.72, 0.46, 0.22), 0.35, 0.30), Vector3(28.0, 0.0, 0.0))
		"mite_legs":
			# Связка сегментированных хитиновых лапок
			for i in range(-1, 2):
				var z_off: float = float(i) * 0.08
				_cyl(r, 0.016, 0.022, 0.24, Vector3(-0.07, 0.04, z_off), _mat(Color(0.45, 0.27, 0.14), 0.5, 0.2), Vector3(0.0, 0.0, 52.0))
				_cyl(r, 0.014, 0.020, 0.22, Vector3(0.07, 0.04, z_off), _mat(Color(0.45, 0.27, 0.14), 0.5, 0.2), Vector3(0.0, 0.0, -52.0))
		"mite_venom":
			# Полупрозрачная ядовитая железа с кислотно-зелёным свечением
			var venom_mat := _mat(Color(0.42, 0.92, 0.22), 0.18, 0.05, 1.8)
			_cyl(r, 0.08, 0.13, 0.26, Vector3(0.0, 0.0, 0.0), venom_mat, Vector3(18.0, 0.0, 8.0))
			_cyl(r, 0.035, 0.05, 0.08, Vector3(0.0, 0.15, 0.02), dark, Vector3(18.0, 0.0, 8.0))
		"bat_wing":
			# Сложенная перепонка крыла нетопыря с костяными лучами
			var wing_mat := _mat(Color(0.36, 0.22, 0.44), 0.65, 0.05)
			_box(r, Vector3(0.34, 0.02, 0.22), Vector3(0.0, 0.0, 0.0), wing_mat, Vector3(0.0, 12.0, -10.0))
			for k in range(-1, 2):
				_cyl(r, 0.012, 0.016, 0.32, Vector3(0.0, 0.02, float(k) * 0.06), _mat(Color(0.75, 0.70, 0.80), 0.5, 0.1), Vector3(0.0, 0.0, 78.0))
		"bat_echo_gland":
			# Резонирующая эхо-железа нетопыря (голубовато-фиолетовое свечение)
			var echo_mat := _mat(Color(0.34, 0.76, 1.0), 0.20, 0.1, 2.0)
			_cyl(r, 0.11, 0.11, 0.22, Vector3(0.0, 0.0, 0.0), echo_mat)
			_cyl(r, 0.125, 0.125, 0.04, Vector3(0.0, 0.04, 0.0), _mat(Color(0.68, 0.45, 0.95), 0.3, 0.2, 1.0))
		_:
			return null
	return r
