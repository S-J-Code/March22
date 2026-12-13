class_name ItemInspectWindowUI extends DraggableWindow

# Высота блока описания подгоняется под текст: пустого объёма нет,
# но и окно не растёт бесконечно — выше потолка текст скроллится.
const BODY_MIN_HEIGHT: float = 140.0
const BODY_MAX_HEIGHT: float = 420.0

var _viewport_container: SubViewportContainer
var _viewport: SubViewport
var _model_pivot: Node3D
var _camera: Camera3D

var _title_lbl: Label
var _icon_preview: TextureRect
var _meta_lbl: Label
var _body_rich: RichTextLabel

# Карточка запечённой иконки 88x88 (тёмный фон), фолбэк — цветной квадрат с short_label
var _icon_card: PanelContainer
var _icon_tex: TextureRect
var _icon_fallback: ColorRect
var _icon_label: Label
var _current_item: ItemData = null

var _rotating: bool = false
var _cam_dist: float = 2.4


func _init() -> void:
	window_id = "item_inspect"
	window_title = "Осмотр предмета"
	super._init()
	visible = false
	custom_minimum_size = Vector2(560, 300)

	var hbox := HBoxContainer.new()
	hbox.add_theme_constant_override("separation", 12)
	content_box.add_child(hbox)

	# ── Левая часть: 3D-превью ──
	var vp_frame := PanelContainer.new()
	vp_frame.custom_minimum_size = Vector2(240, 260)
	var vp_style := StyleBoxFlat.new()
	vp_style.bg_color = Color(0.04, 0.05, 0.07, 1.0)
	vp_style.border_color = Color(0.25, 0.32, 0.4, 0.9)
	vp_style.set_border_width_all(1)
	vp_frame.add_theme_stylebox_override("panel", vp_style)
	hbox.add_child(vp_frame)

	_viewport_container = SubViewportContainer.new()
	_viewport_container.stretch = true
	_viewport_container.custom_minimum_size = Vector2(236, 256)
	_viewport_container.mouse_filter = Control.MOUSE_FILTER_STOP
	_viewport_container.gui_input.connect(_on_viewport_input)
	vp_frame.add_child(_viewport_container)

	_viewport = SubViewport.new()
	_viewport.own_world_3d = true
	_viewport.transparent_bg = false
	_viewport.msaa_3d = Viewport.MSAA_2X
	_viewport.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	_viewport_container.add_child(_viewport)

	var world_env := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.05, 0.06, 0.09)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.55, 0.62, 0.72)
	env.ambient_light_energy = 0.85
	world_env.environment = env
	_viewport.add_child(world_env)

	var key_light := DirectionalLight3D.new()
	key_light.rotation_degrees = Vector3(-35, 35, 0)
	key_light.light_energy = 1.6
	_viewport.add_child(key_light)

	var rim_light := OmniLight3D.new()
	rim_light.position = Vector3(-1.5, 1.0, -1.5)
	rim_light.light_color = Color(0.4, 0.75, 1.0)
	rim_light.light_energy = 1.2
	_viewport.add_child(rim_light)

	_model_pivot = Node3D.new()
	_viewport.add_child(_model_pivot)

	_camera = Camera3D.new()
	_camera.position = Vector3(0.0, 0.25, _cam_dist)
	_viewport.add_child(_camera)
	# Ориентация считается математикой Transform3D: узел ещё не в дереве (look_at() ругался бы)
	_camera.transform = Transform3D(Basis.IDENTITY, _camera.position).looking_at(Vector3.ZERO, Vector3.UP)

	var rot_hint := Label.new()
	rot_hint.text = "ЛКМ — вращать | Колесо — зум"
	rot_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	rot_hint.add_theme_font_size_override("font_size", 10)
	rot_hint.modulate = Color(0.6, 0.68, 0.75)
	rot_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rot_hint.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	_viewport_container.add_child(rot_hint)

	# ── Правая часть: подробное описание ──
	var right_vbox := VBoxContainer.new()
	right_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right_vbox.add_theme_constant_override("separation", 6)
	hbox.add_child(right_vbox)

	var head_row := HBoxContainer.new()
	head_row.add_theme_constant_override("separation", 10)
	right_vbox.add_child(head_row)

	# ── Карточка иконки предмета (запечённая 3D-иконка или цветной фолбэк) ──
	_icon_card = PanelContainer.new()
	_icon_card.custom_minimum_size = Vector2(88, 88)
	var card_style := StyleBoxFlat.new()
	card_style.bg_color = Color(0.07, 0.08, 0.11, 1.0)
	card_style.border_color = Color(0.28, 0.34, 0.44, 0.9)
	card_style.set_border_width_all(1)
	card_style.set_corner_radius_all(4)
	_icon_card.add_theme_stylebox_override("panel", card_style)
	head_row.add_child(_icon_card)

	var icon_host := Control.new()
	icon_host.custom_minimum_size = Vector2(88, 88)
	icon_host.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_icon_card.add_child(icon_host)

	_icon_fallback = ColorRect.new()
	_icon_fallback.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_icon_fallback.color = Color(0.18, 0.19, 0.24)
	_icon_fallback.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon_host.add_child(_icon_fallback)

	_icon_label = Label.new()
	_icon_label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_icon_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_icon_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_icon_label.add_theme_font_size_override("font_size", 16)
	_icon_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon_host.add_child(_icon_label)

	_icon_tex = TextureRect.new()
	_icon_tex.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_icon_tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_icon_tex.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_icon_tex.visible = false
	_icon_tex.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon_host.add_child(_icon_tex)

	var head_col := VBoxContainer.new()
	head_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# Минимальная ширина колонки заголовка: без неё Label с автопереносом в кадре
	# открытия считает перенос по нулевой ширине и раздувает минимум окна в высоту.
	head_col.custom_minimum_size = Vector2(268, 0)
	head_col.add_theme_constant_override("separation", 4)
	head_row.add_child(head_col)

	var title_row := HBoxContainer.new()
	title_row.add_theme_constant_override("separation", 8)
	head_col.add_child(title_row)

	_icon_preview = TextureRect.new()
	_icon_preview.custom_minimum_size = Vector2(44, 44)
	_icon_preview.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_icon_preview.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_icon_preview.visible = false
	title_row.add_child(_icon_preview)

	_title_lbl = Label.new()
	_title_lbl.add_theme_font_size_override("font_size", 18)
	_title_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title_row.add_child(_title_lbl)

	_meta_lbl = Label.new()
	_meta_lbl.add_theme_font_size_override("font_size", 12)
	_meta_lbl.modulate = Color(0.7, 0.82, 0.92)
	_meta_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	head_col.add_child(_meta_lbl)

	right_vbox.add_child(HSeparator.new())

	_body_rich = RichTextLabel.new()
	_body_rich.bbcode_enabled = true
	_body_rich.size_flags_vertical = Control.SIZE_FILL
	_body_rich.custom_minimum_size = Vector2(280, BODY_MIN_HEIGHT)
	right_vbox.add_child(_body_rich)


func inspect_slot(slot_data: Dictionary) -> void:
	var item: ItemData = slot_data.get("item") as ItemData
	if item == null:
		return

	var count: int = int(slot_data.get("count", 1))
	var meta: Dictionary = slot_data.get("meta", {})

	var pickaxe_stats: Dictionary = {}
	if item.item_type == ItemData.ItemType.MELEE_PICKAXE:
		pickaxe_stats = InventoryComponent.get_pickaxe_stats(item, meta)
	var lvl_suffix: String = ""
	if not pickaxe_stats.is_empty() and int(pickaxe_stats["level"]) > 0:
		lvl_suffix = " +%d" % int(pickaxe_stats["level"])

	set_title("Осмотр: %s%s" % [item.display_name, lvl_suffix])
	_title_lbl.text = item.display_name + lvl_suffix
	_title_lbl.modulate = item.icon_color.lightened(0.35)
	_meta_lbl.text = "%s  •  Вес: %.2f кг  •  В стаке: %d / %d" % [
		item.get_type_display_name(), item.weight, count, item.max_stack
	]

	var text: String = ""
	text += "[b]Описание:[/b]\n%s\n\n" % (
		item.detailed_description if not item.detailed_description.is_empty() else item.short_description
	)
	if not item.usage_hint.is_empty():
		text += "[b]Применение:[/b]\n%s\n\n" % item.usage_hint

	text += "[b]Параметры:[/b]\n"
	text += "• Можно выбросить: %s\n" % ("Да" if item.can_drop else "Нет")
	if meta.has("charge"):
		text += "• Текущий заряд: %.1f / %.0f\n" % [float(meta["charge"]), float(meta.get("max_charge", 100.0))]
	if meta.has("slag"):
		text += "• Заполнено шлаком: %.1f / %.0f\n" % [float(meta["slag"]), float(meta.get("capacity", 100.0))]
	if meta.has("total"):
		text += "• Заполнено рудой: %.1f / %.0f\n" % [float(meta["total"]), float(meta.get("capacity", 100.0))]
	if item.item_type == ItemData.ItemType.BACKPACK:
		var base_c: int = maxi(1, int(round(item.max_capacity)))
		var bonus_c: int = int(meta.get("bonus_slots", 0))
		text += "• Вместимость: %d ячеек%s\n" % [base_c + bonus_c, (" (+%d ур.)" % bonus_c if bonus_c > 0 else "")]
	if not pickaxe_stats.is_empty():
		text += "• Урон: %.1f  |  Вес: %.2f кг  (Ур. %d/%d)\n" % [
			float(pickaxe_stats["damage"]), float(pickaxe_stats["weight"]),
			int(pickaxe_stats["level"]), int(pickaxe_stats["max_level"])
		]
		text += "• Добыча: %s\n" % InventoryComponent.get_pickaxe_tier_unlock_label(int(pickaxe_stats["level"]))

	_body_rich.text = text
	_current_item = item
	_refresh_icon_card()
	_rebuild_preview_model(item, meta)
	_fit_body_height()
	open_window()


# Какой предмет сейчас показан ("" — окно пустое). По нему main.gd решает,
# переиспользовать окно осмотра или открыть новое.
func get_inspected_item_id() -> String:
	return _current_item.id if _current_item != null else ""


# Высота блока описания = высота текста в пределах [BODY_MIN_HEIGHT, BODY_MAX_HEIGHT].
# Ждём кадр: до пересчёта переноса строк RichTextLabel не знает итоговую ширину.
func _fit_body_height() -> void:
	if _body_rich == null:
		return
	if is_inside_tree():
		await get_tree().process_frame
	if not is_instance_valid(self) or _body_rich == null:
		return
	var content: float = _body_rich.get_content_height()
	var h: float = clampf(content + 6.0, BODY_MIN_HEIGHT, BODY_MAX_HEIGHT)
	if absf(_body_rich.custom_minimum_size.y - h) < 0.5:
		return
	_body_rich.custom_minimum_size = Vector2(280, h)
	if visible:
		fit_to_content()
		_recenter_if_auto()
		_clamp_to_viewport()


# Карточка иконки: запечённая текстура, иначе — цветной квадрат с меткой
func _refresh_icon_card() -> void:
	if _icon_card == null:
		return
	var item: ItemData = _current_item
	_icon_card.visible = item != null
	if item == null:
		return
	var baked: Texture2D = ItemIconBaker.get_icon(item.id)
	if _icon_preview:
		_icon_preview.texture = baked
		_icon_preview.visible = baked != null
	if baked != null:
		_icon_tex.texture = baked
		_icon_tex.visible = true
		_icon_fallback.color = Color(0.09, 0.10, 0.13)
		_icon_label.text = ""
	else:
		_icon_tex.visible = false
		_icon_tex.texture = null
		_icon_fallback.color = item.icon_color
		_icon_label.text = item.short_label


# Вызывается координатором после запекания иконок (icons_baked)
func _refresh_all() -> void:
	_refresh_icon_card()


func _rebuild_preview_model(item: ItemData, meta: Dictionary = {}) -> void:
	for ch in _model_pivot.get_children():
		ch.queue_free()
	_model_pivot.rotation = Vector3(0.25, 0.5, 0.0)
	_cam_dist = 2.4
	_camera.position = Vector3(0.0, 0.25, _cam_dist)

	# Если у предмета назначена 3D-сцена — загружаем её
	if item.model_scene != null:
		var inst: Node = item.model_scene.instantiate()
		_model_pivot.add_child(inst)
		return

	# Процедурная 3D-модель из ItemIconBaker (та же, что запекается в иконку)
	var proc_model: Node3D = ItemIconBaker.build_item_model(item.id, meta)
	if proc_model != null:
		proc_model.scale = Vector3.ONE * 2.4
		_model_pivot.add_child(proc_model)
		return

	# Иначе — та же процедурная модель, что запекается в иконку (никаких усреднённых кубов)
	var shared_model: Node3D = ItemIconBaker.build_preview_model(item.id)
	if shared_model != null:
		_model_pivot.add_child(shared_model)
		return

	# Последний фолбэк: плейсхолдер под тип предмета
	var mi := MeshInstance3D.new()
	var mat := StandardMaterial3D.new()
	mat.albedo_color = item.icon_color
	mat.roughness = 0.45
	mat.metallic = 0.25

	match item.item_type:
		ItemData.ItemType.O2_TANK, ItemData.ItemType.ORE_CANISTER, ItemData.ItemType.SLAG_CANISTER, ItemData.ItemType.FLARE:
			var cyl := CylinderMesh.new()
			cyl.top_radius = 0.28
			cyl.bottom_radius = 0.28
			cyl.height = 0.95
			mi.mesh = cyl
		ItemData.ItemType.INJECTOR_ADRENALINE, ItemData.ItemType.INJECTOR_COAGULANT:
			var cap := CapsuleMesh.new()
			cap.radius = 0.16
			cap.height = 0.85
			mi.mesh = cap
			mat.emission_enabled = true
			mat.emission = item.icon_color
			mat.emission_energy_multiplier = 0.6
		ItemData.ItemType.MONSTER_LOOT:
			var sph := SphereMesh.new()
			sph.radius = 0.36
			sph.height = 0.65
			sph.radial_segments = 8
			sph.rings = 5
			mi.mesh = sph
		_:
			var box := BoxMesh.new()
			box.size = Vector3(0.65, 0.48, 0.65)
			mi.mesh = box

	mi.material_override = mat
	_model_pivot.add_child(mi)


func _process(delta: float) -> void:
	if visible and not _rotating and _model_pivot:
		_model_pivot.rotate_y(delta * 0.45)


func _on_viewport_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_LEFT:
			_rotating = event.pressed
			accept_event()
		elif event.button_index == MOUSE_BUTTON_WHEEL_UP and event.pressed:
			_cam_dist = clampf(_cam_dist - 0.2, 1.2, 4.5)
			_camera.position.z = _cam_dist
			accept_event()
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN and event.pressed:
			_cam_dist = clampf(_cam_dist + 0.2, 1.2, 4.5)
			_camera.position.z = _cam_dist
			accept_event()
	elif event is InputEventMouseMotion and _rotating:
		_model_pivot.rotate_y(event.relative.x * 0.012)
		_model_pivot.rotate_x(event.relative.y * 0.012)
		accept_event()
