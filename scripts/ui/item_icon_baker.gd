
class_name ItemIconBaker extends Node
# Запекает процедурные 3D-модели предметов в 2D ImageTexture через скрытый SubViewport.

signal icons_baked()

const ICON_SIZE: int = 96
const GROUP: StringName = &"item_icon_baker"
static var _cache: Dictionary = {}  # item_id: String -> ImageTexture
static var _instance: ItemIconBaker = null
var _baked: bool = false


static func get_icon(item_id: String) -> Texture2D:
	return _cache.get(item_id) as Texture2D


# _instance переживает queue_free() прошлой локации: мёртвую ссылку гасим здесь,
# иначе `as ItemIconBaker` на освобождённом объекте молча даёт null в вызывающем.
static func instance() -> ItemIconBaker:
	if _instance != null and not is_instance_valid(_instance):
		_instance = null
	return _instance


func is_baked() -> bool:
	return _baked


func _ready() -> void:
	add_to_group(GROUP)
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
		"backpack_basic", "backpack_tactical", "backpack_heavy",
		"injector_adrenaline", "injector_coagulant", "injector_echolocator",
		"pickaxe_hatchet",
		"ore_lumit", "ore_vyaznik", "ore_aurit", "ore_korit", "ore_valf",
		"ore_piroklast", "ore_kriolit", "ore_nekrit", "ore_singulit",
		"mite_chitin", "mite_legs", "mite_venom", "bat_wing", "bat_echo_gland",
		"mite_meat", "bat_meat", "ration", "water_pack",
		"meal_mite", "meal_bat", "meal_crawler",
		"crawler_finger", "crawler_resonator", "torn_cloth"
	]

	for item_id in ids:
		for ch in holder.get_children():
			ch.queue_free()
		await get_tree().process_frame

		var model: Node3D = build_item_model(item_id)
		if model == null:
			continue
		holder.add_child(model)
		_frame_icon_camera(cam, model)

		vp.render_target_update_mode = SubViewport.UPDATE_ONCE
		await RenderingServer.frame_post_draw
		var img: Image = vp.get_texture().get_image()
		if img != null and not img.is_empty():
			_cache[item_id] = ImageTexture.create_from_image(img)

	vp.queue_free()
	_baked = true
	icons_baked.emit()

static func _frame_icon_camera(cam: Camera3D, model: Node3D) -> void:
	var meshes: Array[Node] = model.find_children("*", "MeshInstance3D", true, false)
	if model is MeshInstance3D:
		meshes.append(model)
	var view_basis: Basis = cam.global_transform.basis.orthonormalized()
	var inverse_basis: Basis = view_basis.inverse()
	var low := Vector3(INF, INF, INF)
	var high := Vector3(-INF, -INF, -INF)
	for node in meshes:
		var mesh := node as MeshInstance3D
		if mesh == null or mesh.mesh == null:
			continue
		var box: AABB = mesh.get_aabb()
		for corner in range(8):
			var point: Vector3 = inverse_basis * (mesh.global_transform * box.get_endpoint(corner))
			low = low.min(point)
			high = high.max(point)
	if not low.is_finite() or not high.is_finite():
		return
	var center: Vector3 = view_basis * ((low + high) * 0.5)
	var span: Vector3 = high - low
	cam.size = maxf(0.01, maxf(span.x, span.y) * 1.14)
	cam.global_position = center + view_basis.z * maxf(1.0, span.length() * 2.0)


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


static func _is_ore_chunk_id(item_id: String) -> bool:
	for definition in OreCatalog.ORE_DEFS.values():
		if str(definition.get("id", "")) == item_id:
			return true
	return false


static func _ore_chunk_color(item_id: String) -> Color:
	for definition in OreCatalog.ORE_DEFS.values():
		if str(definition.get("id", "")) == item_id:
			return definition.get("color", Color.WHITE) as Color
	return Color.WHITE


# Модели для иконки, осмотра и предмета на земле; при отсутствии GLB
# ниже остаётся старая процедурная визуализация.
static func _equipment_item_model(item_id: String, meta: Dictionary = {}) -> Node3D:
	var path := ""
	var size := 1.0
	var yaw := 0.0
	match item_id:
		"tool_drill":
			path = "res://assets/models/equipment/disintegrator.glb"
			size = 0.55
			yaw = -PI / 2.0
		"laser_pistol":
			# Для иконки инвентаря всегда используем новую GLB-модель.
			# Используем существующий laser-pistol.glb из assets/models/equipment; preview-файла в репозитории нет.
			path = "res://assets/models/equipment/laser-pistol.glb"
			size = 0.55
			yaw = -PI / 2.0
		"battery":
			path = "res://assets/models/equipment/battery.glb"
			# Held model scale is 0.16. WorldPickup applies another 0.85,
			# so use 0.1882 here to match the held battery size on the ground.
			size = 0.1882
		"backpack_basic", "backpack_tactical", "backpack_heavy":
			path = "res://assets/models/equipment/backpack.glb"
			size = 0.35
		_:
			return null

	if not ResourceLoader.exists(path):
		return null
	var packed := load(path) as PackedScene
	if packed == null:
		return null
	var holder := Node3D.new()
	var model := packed.instantiate() as Node3D
	if model == null:
		holder.free()
		return null
	holder.add_child(model)
	holder.scale = Vector3.ONE * size
	holder.rotation.y = yaw
	return holder


static func build_item_model(item_id: String, meta: Dictionary = {}) -> Node3D:
	var equipment := _equipment_item_model(item_id, meta)
	if equipment != null:
		return equipment
	if _is_ore_chunk_id(item_id):
		return build_ore_chunk_model(item_id, _ore_chunk_color(item_id))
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
			var wing_mat := _mat(Color(0.36, 0.22, 0.44), 0.65, 0.05)
			wing_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
			var rim: Array[Vector3] = [Vector3(-0.17, 0, -0.08), Vector3(0.13, 0.01, -0.12),
				Vector3(0.17, 0, -0.01), Vector3(0.10, 0.01, 0.03), Vector3(0.11, 0, 0.12),
				Vector3(0.01, 0.02, 0.09), Vector3(-0.07, 0, 0.14), Vector3(-0.17, 0, 0.06)]
			var membrane := SurfaceTool.new()
			membrane.begin(Mesh.PRIMITIVE_TRIANGLES)
			for index in rim.size():
				membrane.add_vertex(Vector3(0, 0.035, 0))
				membrane.add_vertex(rim[index])
				membrane.add_vertex(rim[(index + 1) % rim.size()])
			membrane.generate_normals()
			var skin := MeshInstance3D.new()
			skin.mesh = membrane.commit()
			skin.material_override = wing_mat
			r.add_child(skin)
		"bat_echo_gland":
			# Резонирующая эхо-железа нетопыря (голубовато-фиолетовое свечение)
			var echo_mat := _mat(Color(0.34, 0.76, 1.0), 0.20, 0.1, 2.0)
			_cyl(r, 0.11, 0.11, 0.22, Vector3(0.0, 0.0, 0.0), echo_mat)
			_cyl(r, 0.125, 0.125, 0.04, Vector3(0.0, 0.04, 0.0), _mat(Color(0.68, 0.45, 0.95), 0.3, 0.2, 1.0))
		"crawler_resonator":
			var membrane := _mat(Color(0.25, 0.58, 0.48), 0.45, 0.0)
			var bone := _mat(Color(0.83, 0.79, 0.66), 0.55, 0.0)
			_cyl(r, 0.072, 0.085, 0.23, Vector3.ZERO, membrane, Vector3(0.0, 0.0, -32.0))
			for i in range(-1, 2):
				_cyl(r, 0.12 - absf(float(i)) * 0.02, 0.09, 0.026,
					Vector3(float(i) * 0.04, float(i) * 0.064, 0.0), bone, Vector3(0.0, 0.0, -32.0))
		"backpack_basic", "backpack_tactical", "backpack_heavy":
			# Базовый шахтёрский ранец (коричневый, клапан, 2 ремешка, верхний свёрток)
			var bag_col := _mat(Color(0.55, 0.40, 0.25), 0.78, 0.05)
			var flap_col := _mat(Color(0.45, 0.31, 0.19), 0.80, 0.05)
			var strap := _mat(Color(0.20, 0.18, 0.16), 0.70, 0.10)
			_box(r, Vector3(0.26, 0.30, 0.16), Vector3(0.0, -0.02, 0.0), bag_col)
			_box(r, Vector3(0.27, 0.10, 0.17), Vector3(0.0, 0.10, 0.01), flap_col, Vector3(8.0, 0.0, 0.0))
			_box(r, Vector3(0.18, 0.11, 0.05), Vector3(0.0, -0.07, 0.10), flap_col)
			_box(r, Vector3(0.035, 0.26, 0.03), Vector3(-0.07, -0.01, 0.09), strap)
			_box(r, Vector3(0.035, 0.26, 0.03), Vector3(0.07, -0.01, 0.09), strap)
			_box(r, Vector3(0.045, 0.035, 0.04), Vector3(-0.07, 0.04, 0.10), metal)
			_box(r, Vector3(0.045, 0.035, 0.04), Vector3(0.07, 0.04, 0.10), metal)
			_cyl(r, 0.042, 0.042, 0.24, Vector3(0.0, 0.16, -0.01), _mat(Color(0.66, 0.56, 0.38), 0.85, 0.0), Vector3(0.0, 0.0, 90.0))
		"injector_adrenaline":
			# Био-шприц «Адреналин» (красная светящаяся ампула, поршень, игла)
			_build_syringe_mesh(r, _mat(Color(1.0, 0.22, 0.16), 0.18, 0.05, 2.0), dark, metal)
		"injector_coagulant":
			# Био-шприц «Коагулянт» (бирюзовая светящаяся ампула)
			_build_syringe_mesh(r, _mat(Color(0.20, 0.88, 0.70), 0.18, 0.05, 1.8), dark, metal)
		"injector_echolocator":
			# Био-шприц «Био-эхолокатор» (ярко-голубая ампула + фиолетовое кольцо)
			_build_syringe_mesh(r, _mat(Color(0.35, 0.78, 1.0), 0.18, 0.05, 2.0), dark, metal)
			_cyl(r, 0.062, 0.062, 0.035, Vector3(0.0, 0.02, 0.0), _mat(Color(0.68, 0.42, 0.98), 0.25, 0.2, 1.2), Vector3(0.0, 0.0, -35.0))
		"pickaxe_hatchet":
			# Кирка-топорик: рукоять, обух, передний клюв и заднее лезвие
			var p := Node3D.new()
			p.rotation_degrees = Vector3(0.0, 0.0, -35.0)
			r.add_child(p)
			_cyl(p, 0.026, 0.030, 0.44, Vector3(0.0, -0.02, 0.0), _mat(Color(0.32, 0.24, 0.17), 0.82, 0.05))
			_box(p, Vector3(0.07, 0.08, 0.11), Vector3(0.0, 0.16, 0.0), dark)
			_box(p, Vector3(0.18, 0.036, 0.036), Vector3(-0.12, 0.15, 0.0), metal, Vector3(0.0, 0.0, 14.0))
			_box(p, Vector3(0.13, 0.12, 0.022), Vector3(0.10, 0.16, 0.0), metal, Vector3(0.0, 0.0, -8.0))
		"mite_meat":
			# Кусок волокнистого мяса клеща с кусочком хитина по краю
			var meat_m := _mat(Color(0.76, 0.34, 0.26), 0.55, 0.05)
			var fat_m := _mat(Color(0.88, 0.68, 0.54), 0.50, 0.0)
			_box(r, Vector3(0.26, 0.10, 0.20), Vector3(0.0, 0.0, 0.0), meat_m, Vector3(10.0, 14.0, -8.0))
			_box(r, Vector3(0.18, 0.06, 0.14), Vector3(0.03, 0.05, -0.02), fat_m, Vector3(10.0, 14.0, -8.0))
			_box(r, Vector3(0.28, 0.03, 0.06), Vector3(0.0, -0.04, 0.08), _mat(Color(0.52, 0.32, 0.16), 0.45, 0.2), Vector3(10.0, 14.0, -8.0))
		"bat_meat":
			# Тёмно-бордовое филе нетопыря на косточке
			var fillet_m := _mat(Color(0.62, 0.18, 0.24), 0.48, 0.05)
			var bone_m := _mat(Color(0.86, 0.83, 0.76), 0.65, 0.0)
			_cyl(r, 0.022, 0.026, 0.34, Vector3(0.0, 0.0, 0.0), bone_m, Vector3(0.0, 0.0, -35.0))
			_box(r, Vector3(0.22, 0.13, 0.16), Vector3(-0.02, 0.03, 0.0), fillet_m, Vector3(8.0, 12.0, -35.0))
		"ration":
			# Вакуумный брикет сухпайка с жёлтой маркировкой
			var pack_m := _mat(Color(0.58, 0.44, 0.22), 0.68, 0.08)
			_box(r, Vector3(0.28, 0.16, 0.20), Vector3.ZERO, pack_m, Vector3(6.0, -10.0, 0.0))
			_box(r, Vector3(0.29, 0.045, 0.21), Vector3(0.0, 0.02, 0.0), yellow, Vector3(6.0, -10.0, 0.0))
		"meal_mite":
			var tin := _mat(Color("#706c64"), 0.56, 0.55)
			var roast := _mat(Color("#ad521e"), 0.54, 0.0)
			var crust := _mat(Color("#e5a44e"), 0.7, 0.0)
			_box(r, Vector3(0.37, 0.056, 0.28), Vector3(0.0, -0.047, 0.0), tin)
			for x: float in [-0.10, 0.0, 0.10]:
				_box(r, Vector3(0.077, 0.095, 0.20), Vector3(x, 0.025, 0.0), roast, Vector3(0.0, 13.0, 0.0))
				_box(r, Vector3(0.065, 0.012, 0.17), Vector3(x, 0.074, 0.0), crust, Vector3(0.0, 13.0, 0.0))
		"meal_bat":
			var wrap := _mat(Color("#665267"), 0.81, 0.0)
			var jerky := _mat(Color("#833d32"), 0.69, 0.0)
			var cord := _mat(Color("#dca087"), 0.84, 0.0)
			_box(r, Vector3(0.26, 0.05, 0.34), Vector3(0.0, -0.036, 0.0), wrap)
			for x: float in [-0.068, 0.068]:
				_box(r, Vector3(0.095, 0.082, 0.27), Vector3(x, 0.026, -0.015), jerky, Vector3(0.0, -12.0, 7.0))
			_box(r, Vector3(0.275, 0.12, 0.046), Vector3(0.0, 0.012, 0.035), wrap)
			_box(r, Vector3(0.282, 0.126, 0.016), Vector3(0.0, 0.012, 0.035), cord)
		"meal_crawler":
			var enamel := _mat(Color("#3f8e80"), 0.36, 0.25)
			var lid := _mat(Color("#d8c7a5"), 0.53, 0.3)
			_cyl(r, 0.14, 0.103, 0.24, Vector3(0.0, -0.015, 0.0), enamel)
			_cyl(r, 0.148, 0.143, 0.042, Vector3(0.0, 0.11, 0.0), lid)
			_cyl(r, 0.043, 0.047, 0.037, Vector3(0.0, 0.14, 0.0), enamel)
			_box(r, Vector3(0.096, 0.03, 0.046), Vector3(0.153, 0.057, 0.0), enamel)
			_box(r, Vector3(0.096, 0.03, 0.046), Vector3(0.153, -0.071, 0.0), enamel)
			_box(r, Vector3(0.035, 0.133, 0.046), Vector3(0.196, -0.007, 0.0), enamel)
		"water_pack":
			# Герметичная фляга-пакет очищенной воды с голубым окном уровня
			var pouch_m := _mat(Color(0.24, 0.30, 0.38), 0.52, 0.25)
			var h2o_m := _mat(Color(0.22, 0.68, 0.96), 0.22, 0.05, 0.8)
			_box(r, Vector3(0.22, 0.30, 0.10), Vector3(0.0, -0.02, 0.0), pouch_m)
			_box(r, Vector3(0.16, 0.18, 0.11), Vector3(0.0, -0.03, 0.0), h2o_m)
			_cyl(r, 0.035, 0.038, 0.06, Vector3(0.0, 0.16, 0.0), metal)
		"crawler_finger":
			# Костяной палец слепыша: три изогнутых сегмента и тёмный коготь
			var bone_m := _mat(Color(0.83, 0.80, 0.72), 0.45, 0.0)
			var claw_m := _mat(Color(0.24, 0.07, 0.09), 0.20, 0.1)
			var joints := [
				{"pos": Vector3(-0.09, -0.05, 0.0), "len": 0.13, "ang": -58.0, "rt": 0.026, "rb": 0.030},
				{"pos": Vector3(-0.01, 0.015, 0.0), "len": 0.13, "ang": -18.0, "rt": 0.022, "rb": 0.026},
				{"pos": Vector3(0.075, 0.055, 0.0), "len": 0.11, "ang": 16.0, "rt": 0.017, "rb": 0.022},
			]
			var mesh := CylinderMesh.new()
			mesh.radial_segments = 12
			for j in joints:
				mesh = CylinderMesh.new()
				mesh.radial_segments = 12
				mesh.top_radius = float(j["rt"])
				mesh.bottom_radius = float(j["rb"])
				mesh.height = float(j["len"])
				var seg := MeshInstance3D.new()
				seg.mesh = mesh
				seg.material_override = bone_m
				seg.position = j["pos"]
				seg.rotation_degrees = Vector3(0.0, 0.0, float(j["ang"]))
				r.add_child(seg)
				var joint := MeshInstance3D.new()
				joint.mesh = _joint_sphere(0.030 if j["rb"] > 0.027 else 0.024)
				joint.material_override = bone_m
				joint.position = j["pos"]
				r.add_child(joint)
			_cyl(r, 0.002, 0.014, 0.075, Vector3(0.135, 0.088, 0.0), claw_m, Vector3(0.0, 0.0, 62.0))
		"torn_cloth":
			# Лоскут комбинезона: два скрученных куска ткани и светоотражающая полоса
			var cloth_m := _mat(Color(0.58, 0.36, 0.21), 0.88, 0.0)
			var reflect_m := _mat(Color(0.85, 0.90, 0.94), 0.30, 0.0, 0.25)
			_box(r, Vector3(0.30, 0.022, 0.20), Vector3(-0.02, 0.0, 0.0), cloth_m, Vector3(4.0, 16.0, -6.0))
			_box(r, Vector3(0.24, 0.020, 0.15), Vector3(0.05, 0.035, 0.05), cloth_m, Vector3(-8.0, -22.0, 12.0))
			_box(r, Vector3(0.26, 0.024, 0.030), Vector3(-0.02, 0.004, 0.0), reflect_m, Vector3(4.0, 16.0, -6.0))
		_:
			r.free()
			return null
	return r


static func _joint_sphere(radius: float) -> SphereMesh:
	var m := SphereMesh.new()
	m.radius = radius
	m.height = radius * 2.0
	m.radial_segments = 12
	m.rings = 6
	return m


static func build_ore_chunk_model(item_id: String, ore_color: Color) -> Node3D:
	var root_node := Node3D.new()
	if item_id in ["ore_lumit", "ore_kriolit", "ore_singulit"]:
		# Кристалл: тёмная подложка + друза острых гранёных шпилей (5 сторон)
		_box(root_node, Vector3(0.28, 0.12, 0.25), Vector3.ZERO, _mat(Color(0.12, 0.14, 0.19), 0.82, 0.18), Vector3(12.0, 18.0, -8.0))
		var glow: float = 0.78
		var crystal_count: int = 3
		var spike_radius: float = 0.065
		var spike_height: float = 0.25
		if item_id == "ore_kriolit":
			# Пучок из 4 тонких вытянутых игл
			glow = 0.72
			crystal_count = 4
			spike_radius = 0.048
			spike_height = 0.30
		if item_id == "ore_singulit":
			# Двойной симметричный кристалл с двумя спутниками
			glow = 0.92
			crystal_count = 4
			spike_radius = 0.060
			spike_height = 0.27
		var crystal_mat := _mat(ore_color, 0.20, 0.08, glow)
		for i in range(crystal_count):
			var crystal := MeshInstance3D.new()
			var mesh := CylinderMesh.new()
			mesh.radial_segments = 5
			mesh.top_radius = 0.01
			var is_main: bool = i == 0
			mesh.bottom_radius = spike_radius if is_main else spike_radius * 0.75
			mesh.height = spike_height if is_main else spike_height * 0.72
			crystal.mesh = mesh
			crystal.material_override = crystal_mat
			var angle: float = float(i) * TAU / float(maxi(crystal_count - 1, 1))
			crystal.position = Vector3(cos(angle) * 0.055, mesh.height * 0.5 + 0.03, sin(angle) * 0.055)
			if item_id == "ore_singulit" and not is_main:
				# Спутники наклонены симметрично наружу от главного кристалла
				var side: float = -1.0 if i % 2 == 1 else 1.0
				crystal.rotation_degrees = Vector3(side * 26.0, 0.0, 0.0)
			else:
				crystal.rotation_degrees = Vector3(8.0 + float(i % 2) * 12.0, float(i) * 45.0, (float(i) - 1.5) * 14.0)
			root_node.add_child(crystal)
	elif item_id in ["ore_vyaznik", "ore_nekrit"]:
		# Натёк: кластер приплюснутых глянцевых капель разного размера
		var roughness: float = 0.16 if item_id == "ore_vyaznik" else 0.20
		var emission: float = 0.40 if item_id == "ore_vyaznik" else 0.50
		var material := _mat(ore_color, roughness, 0.12, emission)
		for i in range(4):
			var deposit := MeshInstance3D.new()
			var mesh := SphereMesh.new()
			mesh.radial_segments = 8
			mesh.rings = 5
			mesh.radius = 0.09 if i == 0 else 0.065
			mesh.height = mesh.radius * 2.0
			deposit.mesh = mesh
			# Приплюснутая капля: масштаб задаётся после присвоения mesh, иначе сбрасывается
			deposit.scale = Vector3(1.0, 0.5, 1.0)
			deposit.material_override = material
			deposit.position = Vector3(float(i - 1) * 0.055, 0.0 if i == 0 else 0.035, float(i % 2) * 0.07 - 0.035)
			deposit.rotation_degrees = Vector3(float(i) * 11.0, float(i) * 37.0, float(i) * 17.0)
			root_node.add_child(deposit)
		if item_id == "ore_nekrit":
			# Тёмные шипы по краям органического узла
			var spike_mat := _mat(Color(0.20, 0.05, 0.10), 0.55, 0.25)
			for i in range(3):
				var spike := MeshInstance3D.new()
				var spike_mesh := CylinderMesh.new()
				spike_mesh.radial_segments = 5
				spike_mesh.top_radius = 0.004
				spike_mesh.bottom_radius = 0.026
				spike_mesh.height = 0.13
				spike.mesh = spike_mesh
				spike.material_override = spike_mat
				var spike_angle: float = float(i) * TAU / 3.0
				spike.position = Vector3(cos(spike_angle) * 0.105, 0.015, sin(spike_angle) * 0.105)
				spike.rotation_degrees = Vector3(sin(spike_angle) * 62.0, 0.0, -cos(spike_angle) * 62.0)
				root_node.add_child(spike)
	else:
		# Металл: пересекающиеся угловатые бруски самородка / слитка
		var roughness: float = 0.28
		var emission: float = 0.0
		if item_id == "ore_korit":
			roughness = 0.28
		elif item_id == "ore_valf":
			roughness = 0.24
		elif item_id == "ore_aurit":
			roughness = 0.26
			emission = 0.18
		elif item_id == "ore_piroklast":
			roughness = 0.32
			emission = 0.55
		var metal := _mat(ore_color, roughness, 0.82, emission)
		if item_id == "ore_piroklast":
			# Тёмная магматическая глыба с раскалёнными оранжевыми гранями
			_box(root_node, Vector3(0.25, 0.14, 0.24), Vector3.ZERO, _mat(Color(0.16, 0.11, 0.09), 0.72, 0.38), Vector3(12.0, 18.0, -12.0))
			_box(root_node, Vector3(0.15, 0.045, 0.13), Vector3(0.0, 0.045, 0.0), _mat(Color(1.0, 0.28, 0.045), 0.25, 0.25, 0.85), Vector3(8.0, 28.0, -8.0))
			_box(root_node, Vector3(0.10, 0.035, 0.09), Vector3(0.055, -0.035, 0.045), _mat(Color(1.0, 0.34, 0.06), 0.30, 0.25, 0.70), Vector3(-14.0, 12.0, 20.0))
			_box(root_node, Vector3(0.19, 0.10, 0.18), Vector3(-0.035, 0.005, 0.045), metal, Vector3(-8.0, 26.0, 14.0))
		elif item_id == "ore_aurit":
			# Тёмная порода + золотые жилы
			_box(root_node, Vector3(0.23, 0.13, 0.22), Vector3.ZERO, _mat(Color(0.16, 0.17, 0.19), 0.76, 0.3), Vector3(10.0, 20.0, -8.0))
			_box(root_node, Vector3(0.13, 0.055, 0.12), Vector3(-0.015, 0.065, 0.0), metal, Vector3(18.0, -16.0, 12.0))
			_box(root_node, Vector3(0.17, 0.05, 0.09), Vector3(0.025, 0.025, 0.015), metal, Vector3(-12.0, 34.0, -22.0))
			_box(root_node, Vector3(0.09, 0.04, 0.16), Vector3(0.02, -0.03, -0.02), metal, Vector3(6.0, -40.0, -8.0))
		else:
			# Самородок (korit) / гранёный слиток (valf) из 3 скошенных брусков
			_box(root_node, Vector3(0.23, 0.13, 0.22), Vector3.ZERO, metal, Vector3(10.0, 20.0, -8.0))
			_box(root_node, Vector3(0.13, 0.055, 0.12), Vector3(-0.015, 0.065, 0.0), metal, Vector3(18.0, -16.0, 12.0))
			_box(root_node, Vector3(0.17, 0.05, 0.09), Vector3(0.025, 0.025, 0.015), metal, Vector3(-12.0, 34.0, -22.0))
	return root_node


static func build_preview_model(item_id: String) -> Node3D:
	return build_item_model(item_id)


static func _build_syringe_mesh(r: Node3D, liquid_mat: Material, dark: Material, metal: Material) -> void:
	# Наклон -35° по Z для читаемого силуэта шприца на иконке и в превью
	var pivot := Node3D.new()
	pivot.rotation_degrees = Vector3(0.0, 0.0, -35.0)
	r.add_child(pivot)
	# Колба с составом
	_cyl(pivot, 0.048, 0.048, 0.22, Vector3(0.0, 0.0, 0.0), liquid_mat)
	# Защитные кольца корпуса
	_cyl(pivot, 0.056, 0.056, 0.03, Vector3(0.0, 0.10, 0.0), dark)
	_cyl(pivot, 0.056, 0.056, 0.03, Vector3(0.0, -0.10, 0.0), dark)
	# Упор для пальцев и шток поршня сверху
	_box(pivot, Vector3(0.14, 0.022, 0.05), Vector3(0.0, 0.125, 0.0), dark)
	_cyl(pivot, 0.020, 0.020, 0.10, Vector3(0.0, 0.17, 0.0), metal)
	_cyl(pivot, 0.044, 0.044, 0.022, Vector3(0.0, 0.22, 0.0), dark)
	# Конус и игла снизу
	_cyl(pivot, 0.040, 0.016, 0.05, Vector3(0.0, -0.135, 0.0), metal)
	_cyl(pivot, 0.007, 0.003, 0.11, Vector3(0.0, -0.21, 0.0), metal)
