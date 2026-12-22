class_name HotbarUI extends CanvasLayer

# Ширина полоски выносливости под 9 слотов хотбара.
const STAMINA_BAR_WIDTH: float = 260.0
# Частота обновления прогнозов O2 и аккумулятора (4 раза в секунду).
const FORECAST_INTERVAL_SEC: float = 0.25


class HotbarSlotButton extends Button:
	var slot_index: int = 0
	var inventory: InventoryComponent = null

	func _init() -> void:
		focus_mode = Control.FOCUS_NONE

	func _can_drop_data(_at_position: Vector2, data: Variant) -> bool:
		if inventory == null or not is_instance_valid(inventory) or not (data is Dictionary) or not data.has("from_container"):
			return false
		var from_c: String = str(data["from_container"])
		var item: ItemData = data.get("item") as ItemData
		if item == null or item.item_type == ItemData.ItemType.BACKPACK:
			return false
		return from_c == "hotbar" or (from_c in InventoryComponent.LINKABLE_CONTAINERS)

	func _drop_data(_at_position: Vector2, data: Variant) -> void:
		if inventory == null or not is_instance_valid(inventory) or not (data is Dictionary):
			return
		inventory.swap_slots(str(data["from_container"]), int(data["from_index"]), "hotbar", slot_index)

	func _get_drag_data(_at_position: Vector2) -> Variant:
		if inventory == null or not is_instance_valid(inventory):
			return null
		var sd: Dictionary = inventory.get_slot("hotbar", slot_index)
		var item: ItemData = sd.get("item") as ItemData
		if item == null:
			return null
		set_drag_preview(InventorySlotUI.make_item_drag_preview(item))
		return {"from_container": "hotbar", "from_index": slot_index, "item": item}

	func _gui_input(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_RIGHT:
			if inventory != null and is_instance_valid(inventory):
				inventory.clear_hotbar_link(slot_index)
				accept_event()


var inventory: InventoryComponent
var survival: SuitSurvivalComponent
var stats: PlayerStatsComponent

var _charge_bars: Array[ProgressBar] = []
var _durability_bars: Array[ProgressBar] = []
var _fill_normal: StyleBoxFlat
var _fill_low: StyleBoxFlat

var _slot_buttons: Array[Button] = []
var _slot_icons: Array[TextureRect] = []
var _slot_meta_labels: Array[Label] = []
var _slot_key_labels: Array[Label] = []
var _slot_frames: Array[Panel] = []
var _root: Control
var _bottom_hotbar_zone: Control
var _stamina_zone: Control
var _entity_gauges: EntityGauges
var _canister_zone: Control
var _bottom_layout_pending: bool = false

func _queue_bottom_layout() -> void:
	if _bottom_layout_pending:
		return
	_bottom_layout_pending = true
	call_deferred("_layout_bottom_zones")

func _layout_bottom_zones() -> void:
	_bottom_layout_pending = false
	if not is_instance_valid(_root) or not is_instance_valid(_bottom_hotbar_zone) \
			or not is_instance_valid(_stamina_zone) or not is_instance_valid(_canister_zone):
		return
	var bar_left: float = _bottom_hotbar_zone.position.x
	var bar_right: float = bar_left + _bottom_hotbar_zone.size.x
	var left_pos: float = (bar_left - _stamina_zone.size.x) * 0.5
	var right_pos: float = (bar_right + _root.size.x - _canister_zone.size.x) * 0.5
	_stamina_zone.position.x = clampf(left_pos, 0.0, maxf(0.0, _root.size.x - _stamina_zone.size.x))
	_canister_zone.position.x = clampf(right_pos, 0.0, maxf(0.0, _root.size.x - _canister_zone.size.x))

var _o2_bar: ProgressBar
var _integrity_bar: ProgressBar
var _battery_bar: ProgressBar
var _sta_bar: ProgressBar
var _sta_label: Label
var _enc_label: Label
var _food_bar: ProgressBar
var _water_bar: ProgressBar
var _breach_label: Label
var _buffs_label: Label
var _o2_no_tank: Label
var _battery_no_tank: Label
var _o2_forecast_label: Label
var _battery_forecast_label: Label
var _forecast_accum: float = 0.0
var _forecast_tank_item: ItemData = null
var _forecast_tank_charge: float = -1.0
var _forecast_battery_item: ItemData = null
var _forecast_battery_charge: float = -1.0
var _sneak_badge: Label
var _sneak_state: bool = false
var _sneak_dark: bool = false

var status_feed: NotificationFeedUI = null
var _cast_bar: ProgressBar
var _cast_label: Label
var _drop_btn: Button
var _tab_btn: Button

var _ore_bar: ProgressBar
var _slag_bar: ProgressBar
var _ore_label: Label
var _slag_label: Label

const VISOR_SHADER: Shader = preload("res://shaders/visor_overlay.gdshader")

var _vignette: ColorRect
var _vignette_mat: ShaderMaterial = null
var _vignette_intensity: float = 0.0
var _visor_feedback: Dictionary = {}
var _visor_hit: float = 0.0
var _visor_suffocation: float = 0.0
var _visor_helmet: float = 0.0
var _visor_helmet_target: float = 0.0
var _visor_frost: float = 0.0
var _visor_frost_target: float = 0.0
var _visor_crack: float = 0.0
var _visor_crack_target: float = 0.0
var _anim_t: float = 0.0
# Схлопывание HUD-обновлений и кэш ссылки на игрока (см. _process).
var _hud_refresh_queued: bool = false
var _gameplay_active: bool = false
# Отпечатки содержимого слотов хотбара: пропускаем перерисовку без изменений.
var _slot_sigs: Array = []
var _player_ref: PlayerController = null
var _vig_target_base: float = 0.0
var _vig_pulse_amp: float = 0.0
var _vig_pulse_speed: float = 6.0
var _vig_tint: Color = Color(0.92, 0.14, 0.12, 1.0)
var _o2_alert_tier: int = 0  # 0 = норма, 1 = <=30%, 2 = <=15%
var _alert_stack: VBoxContainer = null
var _alert_o2_pill: PanelContainer = null
var _alert_o2_lbl: Label = null
var _alert_suit_pill: PanelContainer = null
var _alert_suit_lbl: Label = null
var _alert_bat_pill: PanelContainer = null
var _alert_bat_lbl: Label = null
var _o2_warn30_sent: bool = false
var _o2_warn15_sent: bool = false
var _bat_warn15_sent: bool = false

func _make_panel_style(bg: Color, border: Color = Color(0.3, 0.35, 0.45, 0.7), radius: int = 6) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.border_color = border
	s.set_border_width_all(1)
	s.set_corner_radius_all(radius)
	s.content_margin_left = 10
	s.content_margin_right = 10
	s.content_margin_top = 8
	s.content_margin_bottom = 8
	return s


func bind_inventory(inv: InventoryComponent) -> void:
	inventory = inv
	for b in _slot_buttons:
		if b is HotbarSlotButton:
			(b as HotbarSlotButton).inventory = inv
	if not inventory.inventory_changed.is_connected(_refresh):
		inventory.inventory_changed.connect(_refresh)
	if not inventory.selected_slot_changed.is_connected(_highlight_slot):
		inventory.selected_slot_changed.connect(_highlight_slot)
	if not inventory.canisters_changed.is_connected(_update_canisters):
		inventory.canisters_changed.connect(_update_canisters)
	if not inventory.inventory_changed.is_connected(_on_inventory_changed_forecast):
		inventory.inventory_changed.connect(_on_inventory_changed_forecast)
	_sync_forecast_equipment_tracking()
	_refresh()
	_highlight_slot(inventory.selected_index)
	_update_canisters(inventory.get_ore_fill(), inventory.get_slag_fill())
	_refresh_forecasts()


func bind_stats(st: PlayerStatsComponent) -> void:
	stats = st
	if stats and not stats.stats_changed.is_connected(_refresh_survival_hud):
		stats.stats_changed.connect(_refresh_survival_hud)
	_refresh_survival_hud()


func bind_survival(surv: SuitSurvivalComponent) -> void:
	if is_instance_valid(survival) and survival != surv:
		if survival.suit_hit.is_connected(_on_suit_hit):
			survival.suit_hit.disconnect(_on_suit_hit)
		if survival.environment_changed.is_connected(_on_environment_changed_forecast):
			survival.environment_changed.disconnect(_on_environment_changed_forecast)
	survival = surv
	_visor_feedback = GameDB.get_rpg_section("visor_feedback")
	_visor_hit = 0.0
	_visor_suffocation = 0.0
	if not survival.suit_hit.is_connected(_on_suit_hit):
		survival.suit_hit.connect(_on_suit_hit)
	if not survival.stats_changed.is_connected(_refresh_survival_hud):
		survival.stats_changed.connect(_refresh_survival_hud)
	if not survival.breaches_changed.is_connected(_update_breaches):
		survival.breaches_changed.connect(_update_breaches)
	if not survival.buffs_changed.is_connected(_update_buffs):
		survival.buffs_changed.connect(_update_buffs)
	if not survival.environment_changed.is_connected(_on_environment_changed_forecast):
		survival.environment_changed.connect(_on_environment_changed_forecast)
	_forecast_accum = 0.0
	_refresh_survival_hud()
	_update_breaches(survival.breaches)
	_update_buffs(survival.active_buffs.duplicate())
	_refresh_forecasts()


func _on_suit_hit(integrity_lost: float, new_breach: bool) -> void:
	if not _gameplay_active or survival == null or survival.is_dead:
		return
	var maximum := clampf(float(_visor_feedback.get("hit_max_strength", 0.55)), 0.0, 1.0)
	var minimum := clampf(float(_visor_feedback.get("hit_min_strength", 0.18)), 0.0, maximum)
	var strength := lerpf(minimum, maximum, clampf(integrity_lost / maxf(survival.max_integrity * 0.25, 1.0), 0.0, 1.0))
	if new_breach:
		strength = maxf(strength, clampf(float(_visor_feedback.get("breach_strength", 0.42)), 0.0, maximum))
	_visor_hit = maxf(_visor_hit, strength)


func set_gameplay_active(active: bool) -> void:
	_gameplay_active = active
	visible = active
	process_mode = Node.PROCESS_MODE_INHERIT if active else Node.PROCESS_MODE_DISABLED
	if active:
		_forecast_accum = 0.0
		_refresh_survival_hud()
		_refresh_forecasts()
	else:
		_visor_hit = 0.0
		_visor_suffocation = 0.0
		_o2_warn30_sent = false
		_o2_warn15_sent = false
		_bat_warn15_sent = false


# Хотбар сам подписывается на сигнал ItemIconBaker.icons_baked(): запекание
# идёт асинхронно (сотни кадров), и к моменту первого сигнала предметы уже лежат
# в слотах — их отпечатки в _slot_sigs не меняются, поэтому _refresh() без
# инвалидации кэша отпечатков просто пропустил бы все слоты.
var _icon_baker: ItemIconBaker = null
var _rebind_queued: bool = false


func _ready() -> void:
	_bind_icon_baker()
	_root = Control.new()
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root)
	UITheme.apply_to(_root)

	_vignette = ColorRect.new()
	_vignette.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_vignette.color = Color(0.8, 0.0, 0.0, 0.0)
	_vignette.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_vignette)

	_vignette_mat = ShaderMaterial.new()
	_vignette_mat.shader = VISOR_SHADER
	_vignette_mat.set_shader_parameter("intensity", 0.0)
	_vignette_mat.set_shader_parameter("helmet_vignette", 0.0)
	_vignette_mat.set_shader_parameter("frost_amount", 0.0)
	_vignette_mat.set_shader_parameter("crack_amount", 0.0)
	_vignette.color = Color.WHITE
	_vignette.material = _vignette_mat

	_build_critical_alerts()

	# ═══════════════════════════════════════════
	#  ЗОНА А — Левый верхний угол (выживание)
	# ═══════════════════════════════════════════
	var zone_a := MarginContainer.new()
	zone_a.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	zone_a.grow_horizontal = Control.GROW_DIRECTION_END
	zone_a.grow_vertical = Control.GROW_DIRECTION_END
	zone_a.add_theme_constant_override("margin_left", 16)
	zone_a.add_theme_constant_override("margin_top", 16)
	zone_a.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(zone_a)

	var panel_a := PanelContainer.new()
	panel_a.custom_minimum_size = Vector2(300, 0)
	panel_a.add_theme_stylebox_override("panel", _make_panel_style(Color(0.08, 0.09, 0.12, 0.82)))
	panel_a.mouse_filter = Control.MOUSE_FILTER_IGNORE
	zone_a.add_child(panel_a)

	var vb_a := VBoxContainer.new()
	vb_a.add_theme_constant_override("separation", 5)
	vb_a.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel_a.add_child(vb_a)

	_buffs_label = Label.new()
	_buffs_label.add_theme_font_size_override("font_size", 12)
	_buffs_label.modulate = Color(0.8, 0.95, 1.0)
	_buffs_label.visible = false
	_buffs_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb_a.add_child(_buffs_label)

	_breach_label = Label.new()
	_breach_label.add_theme_font_size_override("font_size", 13)
	_breach_label.modulate = Color(1.0, 0.2, 0.2)
	_breach_label.visible = false
	_breach_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb_a.add_child(_breach_label)

	var status_row := HBoxContainer.new()
	status_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	status_row.add_theme_constant_override("separation", 10)
	vb_a.add_child(status_row)
	var portrait := PanelContainer.new()
	portrait.custom_minimum_size = Vector2(76, 112)
	portrait.mouse_filter = Control.MOUSE_FILTER_IGNORE
	portrait.add_theme_stylebox_override("panel", UITheme.make_box(Color("101c25"), Color("526e80"), 2, 4, 3, 3))
	status_row.add_child(portrait)
	var portrait_image := TextureRect.new()
	portrait_image.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	portrait_image.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	portrait_image.mouse_filter = Control.MOUSE_FILTER_IGNORE
	portrait.add_child(portrait_image)
	call_deferred("_bake_player_portrait", portrait_image)
	var gauges := VBoxContainer.new()
	gauges.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	gauges.mouse_filter = Control.MOUSE_FILTER_IGNORE
	status_row.add_child(gauges)
	var o2_gauge: Array = _make_suit_gauge(gauges, "HUD_SUIT_OXYGEN", "O₂  Кислород", Color("54d7ff"), true)
	_o2_bar = o2_gauge[0] as ProgressBar
	_o2_forecast_label = o2_gauge[1] as Label
	_o2_no_tank = Label.new()
	_o2_no_tank.text = GameDB.t("HUD_NO_TANK", "Нет баллона")
	_o2_no_tank.modulate = Color("ff786e")
	_o2_no_tank.visible = false
	_o2_no_tank.mouse_filter = Control.MOUSE_FILTER_IGNORE
	gauges.add_child(_o2_no_tank)
	var integrity_gauge: Array = _make_suit_gauge(gauges, "HUD_SUIT_INTEGRITY", "◇  Целостность костюма", Color("7be6a0"))
	_integrity_bar = integrity_gauge[0] as ProgressBar
	var battery_gauge: Array = _make_suit_gauge(gauges, "HUD_SUIT_BATTERY", "ϟ  Заряд аккумулятора", Color("ffcf65"), true)
	_battery_bar = battery_gauge[0] as ProgressBar
	_battery_forecast_label = battery_gauge[1] as Label
	_battery_no_tank = Label.new()
	_battery_no_tank.text = GameDB.t("HUD_NO_BATTERY", "Нет аккумулятора")
	_battery_no_tank.modulate = Color("ff786e")
	_battery_no_tank.visible = false
	_battery_no_tank.mouse_filter = Control.MOUSE_FILTER_IGNORE
	gauges.add_child(_battery_no_tank)

	_enc_label = Label.new()
	_enc_label.add_theme_font_size_override("font_size", 13)
	_enc_label.visible = false
	_enc_label.mouse_filter = Control.MOUSE_FILTER_PASS
	vb_a.add_child(_enc_label)

	# ═══════════════════════════════════════════
	#  ЗОНА Б — Низ по центру (хотбар, каст)
	# ═══════════════════════════════════════════
	var zone_b := MarginContainer.new()
	zone_b.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	zone_b.grow_horizontal = Control.GROW_DIRECTION_BOTH
	zone_b.grow_vertical = Control.GROW_DIRECTION_BEGIN
	zone_b.add_theme_constant_override("margin_bottom", 16)
	zone_b.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(zone_b)
	_bottom_hotbar_zone = zone_b

	var vb_b := VBoxContainer.new()
	vb_b.alignment = BoxContainer.ALIGNMENT_END
	vb_b.add_theme_constant_override("separation", 6)
	vb_b.mouse_filter = Control.MOUSE_FILTER_IGNORE
	zone_b.add_child(vb_b)

	_cast_label = Label.new()
	_cast_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_cast_label.modulate = Color(1.0, 0.85, 0.4)
	_cast_label.visible = false
	_cast_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb_b.add_child(_cast_label)

	_cast_bar = ProgressBar.new()
	_cast_bar.custom_minimum_size = Vector2(240, 14)
	_cast_bar.max_value = 1.0
	_cast_bar.value = 0.0
	_cast_bar.show_percentage = false
	_cast_bar.modulate = Color(1.0, 0.85, 0.15)
	_cast_bar.visible = false
	_cast_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb_b.add_child(_cast_bar)

	# Выносливость размещается между левым краем и хотбаром.
	var zone_stamina := MarginContainer.new()
	zone_stamina.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
	zone_stamina.grow_horizontal = Control.GROW_DIRECTION_END
	zone_stamina.grow_vertical = Control.GROW_DIRECTION_BEGIN
	zone_stamina.add_theme_constant_override("margin_bottom", 16)
	zone_stamina.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(zone_stamina)
	_stamina_zone = zone_stamina

	var sta_row := VBoxContainer.new()
	sta_row.alignment = BoxContainer.ALIGNMENT_CENTER
	sta_row.add_theme_constant_override("separation", 1)
	sta_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	zone_stamina.add_child(sta_row)

	_sta_label = Label.new()
	_sta_label.text = "Выносливость 100/100"
	_sta_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_sta_label.add_theme_font_size_override("font_size", 13)
	_sta_label.add_theme_color_override("font_color", Color.WHITE)
	_sta_label.add_theme_color_override("font_outline_color", Color("10151c"))
	_sta_label.add_theme_constant_override("outline_size", 3)
	_sta_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_sta_label.mouse_filter = Control.MOUSE_FILTER_IGNORE

	_sta_bar = ProgressBar.new()
	_sta_bar.custom_minimum_size = Vector2(STAMINA_BAR_WIDTH, 22)
	_sta_bar.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_sta_bar.max_value = 100.0
	_sta_bar.value = 100.0
	_sta_bar.show_percentage = false
	_sta_bar.self_modulate = Color(0.75, 0.95, 0.3)
	_sta_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sta_row.add_child(_sta_bar)
	_sta_bar.add_child(_sta_label)
	_sta_label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_entity_gauges = EntityGauges.new()
	_entity_gauges.custom_minimum_size.x = STAMINA_BAR_WIDTH
	sta_row.add_child(_entity_gauges)

	# Бейдж скрытности: виден, пока игрок крадётся на Ctrl («(ТЬМА)» — с погашенным фонарём).
	_sneak_badge = Label.new()
	_sneak_badge.text = "СКРЫТНОСТЬ"
	_sneak_badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_sneak_badge.add_theme_font_size_override("font_size", 11)
	_sneak_badge.modulate = Color(0.55, 0.78, 0.92)
	_sneak_badge.visible = false
	_sneak_badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb_b.add_child(_sneak_badge)

	var hot_panel := PanelContainer.new()
	hot_panel.add_theme_stylebox_override("panel", _make_panel_style(Color(0.08, 0.09, 0.12, 0.82)))
	hot_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb_b.add_child(hot_panel)

	var h_hot := HBoxContainer.new()
	h_hot.alignment = BoxContainer.ALIGNMENT_CENTER
	h_hot.add_theme_constant_override("separation", 6)
	h_hot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hot_panel.add_child(h_hot)

	var frame_style := StyleBoxFlat.new()
	frame_style.draw_center = false
	frame_style.border_color = Color(1.0, 0.9, 0.2, 1.0)
	frame_style.set_border_width_all(3)
	frame_style.set_corner_radius_all(4)

	_fill_normal = StyleBoxFlat.new()
	_fill_normal.bg_color = Color(0.35, 0.75, 1.0)
	_fill_normal.set_corner_radius_all(2)
	_fill_low = StyleBoxFlat.new()
	_fill_low.bg_color = Color(1.0, 0.25, 0.2)
	_fill_low.set_corner_radius_all(2)
	var bar_bg := StyleBoxFlat.new()
	bar_bg.bg_color = Color(0.05, 0.06, 0.09, 0.9)
	bar_bg.set_corner_radius_all(2)

	for i in range(InventoryComponent.HOTBAR_SIZE):
		var btn := HotbarSlotButton.new()
		btn.slot_index = i
		btn.inventory = inventory
		btn.custom_minimum_size = Vector2(58, 58)
		btn.pressed.connect(_on_slot_clicked.bind(i))
		h_hot.add_child(btn)
		_slot_buttons.append(btn)

		var frame := Panel.new()
		frame.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		frame.add_theme_stylebox_override("panel", frame_style)
		frame.visible = (i == 0)
		frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
		btn.add_child(frame)
		_slot_frames.append(frame)

		var cbar := ProgressBar.new()
		cbar.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
		cbar.offset_left = 5
		cbar.offset_right = -5
		cbar.offset_top = -7
		cbar.offset_bottom = -4
		cbar.max_value = 100.0
		cbar.show_percentage = false
		cbar.visible = false
		cbar.mouse_filter = Control.MOUSE_FILTER_IGNORE
		cbar.add_theme_stylebox_override("background", bar_bg)
		cbar.add_theme_stylebox_override("fill", _fill_normal)
		btn.add_child(cbar)
		_charge_bars.append(cbar)

		var durability_bar := ProgressBar.new()
		durability_bar.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
		durability_bar.offset_left = 5
		durability_bar.offset_right = -5
		durability_bar.offset_top = -3
		durability_bar.offset_bottom = -1
		durability_bar.max_value = 100.0
		durability_bar.show_percentage = false
		durability_bar.visible = false
		durability_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
		durability_bar.add_theme_stylebox_override("background", bar_bg)
		durability_bar.add_theme_stylebox_override("fill", _fill_normal)
		btn.add_child(durability_bar)
		_durability_bars.append(durability_bar)

		var tex_rect := TextureRect.new()
		tex_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		tex_rect.offset_left = 6
		tex_rect.offset_right = -6
		tex_rect.offset_top = 4
		tex_rect.offset_bottom = -19
		tex_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tex_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		tex_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		tex_rect.visible = false
		btn.add_child(tex_rect)
		_slot_icons.append(tex_rect)

		var key_lbl := Label.new()
		key_lbl.position = Vector2(4, 0)
		key_lbl.size = Vector2(20, 18)
		key_lbl.text = str(i + 1)
		key_lbl.add_theme_font_size_override("font_size", 13)
		key_lbl.add_theme_constant_override("outline_size", 3)
		key_lbl.add_theme_color_override("font_outline_color", Color(0.03, 0.04, 0.06, 0.95))
		key_lbl.modulate = Color(1.0, 0.88, 0.25)
		key_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		btn.add_child(key_lbl)
		_slot_key_labels.append(key_lbl)

		var meta_lbl := Label.new()
		meta_lbl.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
		meta_lbl.offset_left = 2
		meta_lbl.offset_right = -2
		meta_lbl.offset_top = -19
		meta_lbl.offset_bottom = -4
		meta_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		meta_lbl.add_theme_font_size_override("font_size", 11)
		meta_lbl.add_theme_constant_override("outline_size", 2)
		meta_lbl.add_theme_color_override("font_outline_color", Color(0.03, 0.04, 0.06, 0.95))
		meta_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		meta_lbl.visible = false
		btn.add_child(meta_lbl)
		_slot_meta_labels.append(meta_lbl)



	# ═══════════════════════════════════════════
	#  ЗОНА В — Правый нижний угол (контейнеры)
	# ═══════════════════════════════════════════
	var zone_c := MarginContainer.new()
	zone_c.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
	zone_c.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	zone_c.grow_vertical = Control.GROW_DIRECTION_BEGIN
	zone_c.add_theme_constant_override("margin_bottom", 16)
	zone_c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(zone_c)
	_canister_zone = zone_c

	var panel_c := PanelContainer.new()
	panel_c.custom_minimum_size = Vector2(225, 0)
	panel_c.add_theme_stylebox_override("panel", _make_panel_style(Color(0.08, 0.09, 0.12, 0.82)))
	panel_c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	zone_c.add_child(panel_c)

	var vb_c := VBoxContainer.new()
	vb_c.add_theme_constant_override("separation", 6)
	vb_c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel_c.add_child(vb_c)

	var header_c := Label.new()
	header_c.name = "ContainersHeader"
	header_c.text = GameDB.t("HUD_CONTAINERS", "КОНТЕЙНЕРЫ")
	GameDB.locale_changed.connect(func(_locale: String): header_c.text = GameDB.t("HUD_CONTAINERS", "КОНТЕЙНЕРЫ"))
	header_c.add_theme_font_size_override("font_size", 12)
	header_c.modulate = Color(0.75, 0.85, 0.95)
	header_c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb_c.add_child(header_c)

	var ore_row: Array = _make_canister_row(vb_c, "ore_canister", Color("52c9ff"))
	_ore_bar = ore_row[0] as ProgressBar
	_ore_label = ore_row[1] as Label
	var slag_row: Array = _make_canister_row(vb_c, "slag_canister", Color("f5a04c"))
	_slag_bar = slag_row[0] as ProgressBar
	_slag_label = slag_row[1] as Label
	_root.resized.connect(_queue_bottom_layout)
	zone_b.resized.connect(_queue_bottom_layout)
	zone_stamina.resized.connect(_queue_bottom_layout)
	zone_c.resized.connect(_queue_bottom_layout)
	_queue_bottom_layout()
	if not GameDB.locale_changed.is_connected(_on_forecast_locale_changed):
		GameDB.locale_changed.connect(_on_forecast_locale_changed)
	_refresh_forecasts()


# Один кадр настоящей модели игрока, затем только статическая 2D-текстура.
static var _portrait_cache: ImageTexture


func update_entity_gauges(power: int, stage: int, attention: int, paused: bool) -> void:
	if _entity_gauges != null:
		var animate := survival == null or survival.oxygen > 0.0
		_entity_gauges.update_values(power, stage, attention, paused, animate)


func _bake_player_portrait(target: TextureRect) -> void:
	if not is_instance_valid(target):
		return
	if _portrait_cache != null:
		target.texture = _portrait_cache
		return
	if DisplayServer.get_name() == "headless":
		return
	var viewport := SubViewport.new()
	viewport.size = Vector2i(240, 360)
	viewport.own_world_3d = true
	viewport.transparent_bg = true
	viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(viewport)
	var model := preload("res://assets/models/player/player.glb").instantiate() as Node3D
	model.process_mode = Node.PROCESS_MODE_DISABLED
	viewport.add_child(model)
	# Исходный glTF смотрит в +Z. Камера снимает лицо и плечи.
	var bounds := AABB()
	var found: bool = false
	for node: Node in model.find_children("*", "MeshInstance3D", true, false):
		var mesh := node as MeshInstance3D
		if mesh.mesh == null:
			continue
		var box: AABB = mesh.global_transform * mesh.get_aabb()
		bounds = bounds.merge(box) if found else box
		found = true
	if not found or bounds.size.y <= 0.01:
		viewport.queue_free()
		return
	var height: float = bounds.size.y
	var focus: Vector3 = bounds.get_center()
	focus.y = bounds.end.y - height * 0.19
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = height * 0.46
	viewport.add_child(camera)
	camera.position = focus + Vector3(height * 0.10, height * 0.035, height * 2.0)
	camera.look_at(focus, Vector3.UP)
	camera.current = true
	var environment := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("101c25")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("b7c9df")
	env.ambient_light_energy = 0.9
	environment.environment = env
	viewport.add_child(environment)
	var key := DirectionalLight3D.new()
	key.rotation_degrees = Vector3(-30, 145, 0)
	key.light_energy = 1.7
	viewport.add_child(key)
	var rim := DirectionalLight3D.new()
	rim.rotation_degrees = Vector3(-25, -35, 0)
	rim.light_color = Color("80caff")
	rim.light_energy = 0.8
	viewport.add_child(rim)
	await get_tree().process_frame
	if not is_instance_valid(viewport):
		return
	viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	await RenderingServer.frame_post_draw
	if not is_instance_valid(viewport):
		return
	var picture: Image = viewport.get_texture().get_image()
	if picture != null and not picture.is_empty():
		_portrait_cache = ImageTexture.create_from_image(picture)
		if is_instance_valid(target):
			target.texture = _portrait_cache
	viewport.queue_free()


# All suit gauges share the same row geometry: bar + fixed percent column.
# Only O2 and battery have an overlaid forecast label.
func _make_suit_gauge(parent: VBoxContainer, key: String, fallback: String, accent: Color, with_forecast: bool = false) -> Array:
	var title := Label.new()
	title.text = GameDB.t(key, fallback)
	title.add_theme_font_size_override("font_size", 14)
	title.modulate = accent
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(title)
	GameDB.locale_changed.connect(func(_locale: String): title.text = GameDB.t(key, fallback))

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(row)
	var bar := ProgressBar.new()
	bar.custom_minimum_size = Vector2(180, 20)
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.max_value = 100.0
	bar.value = 100.0
	bar.show_percentage = false
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar.add_theme_stylebox_override("background", UITheme.make_box(Color("15212b"), Color("40515c"), 1, 3, 0, 0))
	bar.add_theme_stylebox_override("fill", UITheme.make_box(Color("b9c5cc"), Color("e3edf2"), 1, 3, 0, 0))
	# Tint the gauge itself, not the white timer on top of it.
	bar.self_modulate = accent
	row.add_child(bar)

	var percent := Label.new()
	percent.name = "Percent"
	percent.custom_minimum_size = Vector2(46, 0)
	percent.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	percent.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	percent.add_theme_font_size_override("font_size", 14)
	percent.add_theme_color_override("font_color", Color.WHITE)
	percent.add_theme_color_override("font_outline_color", Color("10151c"))
	percent.add_theme_constant_override("outline_size", 2)
	percent.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(percent)
	var refresh_percent := func(): percent.text = "%d%%" % roundi(bar.value * 100.0 / maxf(bar.max_value, 1.0))
	bar.changed.connect(refresh_percent)
	bar.value_changed.connect(func(_value: float): refresh_percent.call())
	refresh_percent.call()

	var forecast: Label = null
	if with_forecast:
		forecast = Label.new()
		forecast.text = GameDB.t("HUD_ETA_NONE", "—")
		forecast.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		forecast.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		forecast.add_theme_font_size_override("font_size", 14)
		forecast.add_theme_color_override("font_color", Color.WHITE)
		forecast.add_theme_color_override("font_outline_color", Color("10151c"))
		forecast.add_theme_constant_override("outline_size", 3)
		forecast.mouse_filter = Control.MOUSE_FILTER_PASS
		bar.add_child(forecast)
		forecast.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	return [bar, forecast]


func _make_canister_row(parent: VBoxContainer, item_id: String, accent: Color) -> Array:
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 8)
	parent.add_child(row)
	var icon := Control.new()
	icon.custom_minimum_size = Vector2(34, 40)
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(icon)
	# Силуэт контейнера остаётся видимым до завершения запекания 3D-иконок.
	icon.draw.connect(func() -> void:
		var body := Rect2(7, 9, 20, 27)
		icon.draw_rect(body, accent.darkened(0.75))
		icon.draw_rect(body, accent, false, 1.5)
		icon.draw_rect(Rect2(11, 4, 12, 5), accent)
		for y: int in [15, 21, 27]:
			icon.draw_line(Vector2(10, y), Vector2(24, y), accent.darkened(0.2), 1.0)
	)
	var texture := TextureRect.new()
	texture.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	texture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	texture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	texture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon.add_child(texture)
	var refresh_icon := func() -> void:
		texture.texture = ItemIconBaker.get_icon(item_id)
		icon.queue_redraw()
	refresh_icon.call()
	var baker: Node = ItemIconBaker.instance()
	if baker != null:
		baker.connect("icons_baked", refresh_icon)
	var info := VBoxContainer.new()
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(info)
	var title := Label.new()
	title.text = GameDB.get_item_display_name(item_id)
	title.modulate = accent.lightened(0.25)
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	GameDB.locale_changed.connect(func(_locale: String): title.text = GameDB.get_item_display_name(item_id))
	info.add_child(title)
	var meter := HBoxContainer.new()
	meter.mouse_filter = Control.MOUSE_FILTER_IGNORE
	info.add_child(meter)
	var bar := ProgressBar.new()
	bar.custom_minimum_size = Vector2(78, 10)
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.show_percentage = false
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar.add_theme_stylebox_override("background", UITheme.make_box(Color("17232c"), Color("35434c"), 1, 3, 0, 0))
	bar.add_theme_stylebox_override("fill", UITheme.make_box(accent.darkened(0.15), accent, 1, 3, 0, 0))
	meter.add_child(bar)
	var value := Label.new()
	value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	value.add_theme_font_size_override("font_size", 12)
	value.mouse_filter = Control.MOUSE_FILTER_IGNORE
	meter.add_child(value)
	return [bar, value]


func _process(delta: float) -> void:
	_anim_t += delta

	# Прогнозы таймеров обновляются 4 раза в секунду по игровому времени.
	# На паузе _process не вызывается, поэтому остаток не «сгорает».
	if _gameplay_active and survival != null:
		_forecast_accum += delta
		if _forecast_accum >= FORECAST_INTERVAL_SEC:
			_forecast_accum = fmod(_forecast_accum, FORECAST_INTERVAL_SEC)
			_refresh_forecasts()

	if _sneak_badge != null and is_inside_tree():
		# Ищем игрока один раз и запоминаем: get_first_node_in_group каждый
		# кадр обходит группу и аллоцирует.
		if _player_ref == null or not is_instance_valid(_player_ref):
			_player_ref = Net.local_player as PlayerController
		var pc: PlayerController = _player_ref
		if pc != null:
			update_sneak_state(pc.is_sneaking, not pc.is_flashlight_on)

	if _o2_bar:
		if _o2_alert_tier == 2:
			var p: float = 0.5 + 0.5 * sin(_anim_t * 11.0)
			_o2_bar.self_modulate = Color(1.0, 0.20, 0.18).lerp(Color(1.0, 0.58, 0.48), p)
		elif _o2_alert_tier == 1:
			var p: float = 0.5 + 0.5 * sin(_anim_t * 4.5)
			_o2_bar.self_modulate = Color(1.0, 0.72, 0.18).lerp(Color(1.0, 0.90, 0.48), p)
		else:
			_o2_bar.self_modulate = Color(0.3, 0.85, 1.0)

	if _alert_o2_pill and _alert_o2_pill.visible:
		_alert_o2_pill.modulate.a = 0.72 + 0.28 * sin(_anim_t * 8.0)

	if _vignette_mat:
		_update_visor_feedback(delta)
		var target: float = _vig_target_base + (_vig_pulse_amp * sin(_anim_t * _vig_pulse_speed) if _vig_pulse_amp > 0.0 else 0.0)
		_vignette_intensity = lerpf(_vignette_intensity, maxf(0.0, target), clampf(delta * 8.0, 0.0, 1.0))
		_vignette_mat.set_shader_parameter("tint_color", _vig_tint)
		_vignette_mat.set_shader_parameter("intensity", _vignette_intensity)
		var k: float = clampf(delta * 5.0, 0.0, 1.0)
		_visor_helmet = lerpf(_visor_helmet, _visor_helmet_target, k)
		_visor_frost = lerpf(_visor_frost, _visor_frost_target, k)
		_visor_crack = lerpf(_visor_crack, _visor_crack_target, k)
		_vignette_mat.set_shader_parameter("helmet_vignette", _visor_helmet)
		_vignette_mat.set_shader_parameter("frost_amount", _visor_frost)
		_vignette_mat.set_shader_parameter("crack_amount", _visor_crack)


func _update_visor_feedback(delta: float) -> void:
	var duration := maxf(float(_visor_feedback.get("hit_recovery_seconds", 0.32)), 0.01)
	var maximum := clampf(float(_visor_feedback.get("hit_max_strength", 0.55)), 0.0, 1.0)
	_visor_hit = move_toward(_visor_hit, 0.0, maximum * delta / duration)
	var target := 0.0
	if survival != null and not survival.is_dead and not survival.safe_zone and survival.oxygen <= 0.0:
		var limit := clampf(float(_visor_feedback.get("suffocation_strength", 0.72)), 0.0, 1.0)
		target = lerpf(0.18 * limit, limit, survival.get_suffocation_progress())
	_visor_suffocation = lerpf(_visor_suffocation, target, 1.0 - exp(-delta * 5.0))
	_vignette_mat.set_shader_parameter("hit_flash", _visor_hit)
	_vignette_mat.set_shader_parameter("suffocation", _visor_suffocation)


func _on_slot_clicked(idx: int) -> void:
	if inventory:
		inventory.select_slot(idx)


func _on_tab_pressed() -> void:
	var p = Net.local_player as PlayerController
	if p:
		p.is_inventory_open = not p.is_inventory_open
		p.inventory_toggled.emit(p.is_inventory_open)


func _on_drop_pressed() -> void:
	var p = Net.local_player as PlayerController
	if p:
		p.drop_selected_item()


func show_status_message(text: String, duration: float = 2.0) -> void:
	if status_feed != null:
		status_feed.push_message(text, maxf(duration, 1.2))


func _on_icons_baked() -> void:
	# Кэш отпечатков дублирует содержимое слотов, а не иконки: выкидываем его,
	# чтобы _refresh() перерисовал каждый слот с новой текстурой.
	_slot_sigs.clear()
	_refresh()


func _bind_icon_baker() -> void:
	_icon_baker = null
	if not is_inside_tree():
		return
	var tree: SceneTree = get_tree()
	if tree == null or tree.root == null:
		return
	# Статик _instance может пережить queue_free() прошлой локации: геттер
	# отбрасывает мёртвую ссылку и при необходимости обнуляет её.
	_icon_baker = ItemIconBaker.instance()
	if _icon_baker == null:
		# Бейкер может быть ещё не добавлен (или лежит не под корнем) — ищем по дереву.
		var in_group: Node = tree.get_first_node_in_group(ItemIconBaker.GROUP)
		if in_group is ItemIconBaker:
			_icon_baker = in_group as ItemIconBaker
	if _icon_baker == null:
		var scene: Node = tree.current_scene
		if scene != null:
			_icon_baker = _find_icon_baker(scene)
	if _icon_baker == null:
		# Первый кадр локации: бейкер добавляется после UI — попробуем ещё раз.
		if not _rebind_queued:
			_rebind_queued = true
			tree.process_frame.connect(_retry_bind_icon_baker, CONNECT_ONE_SHOT)
		return
	if not _icon_baker.icons_baked.is_connected(_on_icons_baked):
		_icon_baker.icons_baked.connect(_on_icons_baked)
	# Запекание могло закончиться до подписки (у бейкера очередь кадров, у UI — нет).
	if _icon_baker.is_baked():
		_on_icons_baked()


func _retry_bind_icon_baker() -> void:
	_rebind_queued = false
	if not is_inside_tree():
		return
	_bind_icon_baker()


func _find_icon_baker(node: Node) -> ItemIconBaker:
	if node is ItemIconBaker:
		return node as ItemIconBaker
	for ch in node.get_children():
		var found: ItemIconBaker = _find_icon_baker(ch)
		if found != null:
			return found
	return null


func _refresh() -> void:
	if not inventory:
		return
	for i in range(InventoryComponent.HOTBAR_SIZE):
		if i >= _slot_buttons.size():
			break
		var btn := _slot_buttons[i]
		var cbar: ProgressBar = _charge_bars[i] if i < _charge_bars.size() else null
		var durability_bar: ProgressBar = _durability_bars[i] if i < _durability_bars.size() else null
		var slot: Dictionary = inventory.get_slot("hotbar", i)
		var item: ItemData = slot.get("item") as ItemData
		var has_charge: bool = false
		var tex_rect: TextureRect = _slot_icons[i] if i < _slot_icons.size() else null
		var meta_lbl: Label = _slot_meta_labels[i] if i < _slot_meta_labels.size() else null
		# Заряд и прочность капают каждый тик: перерисовываем слот только когда
		# меняется то, что реально видно (предмет, счётчик, заряд, тип).
		var m: Dictionary = slot.get("meta", {}) as Dictionary
		var sig := [
			item.id if item != null else "",
			int(slot.get("count", 0)),
			float(m.get("charge", -1.0)),
			float(m.get("durability", -1.0)),
		]
		if i < _slot_sigs.size() and _slot_sigs[i] == sig:
			continue
		if i >= _slot_sigs.size():
			_slot_sigs.resize(_slot_buttons.size())
		_slot_sigs[i] = sig
		if item:
			var cnt: int = int(slot.get("count", 0))
			var sub: String = str(cnt)
			var t: int = item.item_type
			if t == ItemData.ItemType.O2_TANK or t == ItemData.ItemType.BATTERY \
				or t == ItemData.ItemType.LASER_PISTOL or t == ItemData.ItemType.FLAMETHROWER:
				var meta: Dictionary = slot.get("meta", {})
				var ch: float = meta.get("charge", 0.0)
				var pct: float = ch / maxf(meta.get("max_charge", 100.0), 1.0) * 100.0
				sub = "ПУСТ" if ch <= 0.1 else str(roundi(pct)) + "%"
				has_charge = true
				if cbar:
					cbar.value = pct
					cbar.add_theme_stylebox_override("fill", _fill_low if pct < 15.0 else _fill_normal)
			var baked: Texture2D = ItemIconBaker.get_icon(item.id)
			if baked != null and tex_rect != null:
				tex_rect.texture = baked
				tex_rect.visible = true
				# Спрайт рисуется как есть: без цветового множителя (он запечён
				# в текстуру), иначе icon_color перекрывал бы модель предмета.
				tex_rect.modulate = Color.WHITE
				tex_rect.self_modulate = Color.WHITE
				if meta_lbl != null:
					meta_lbl.text = sub
					meta_lbl.visible = not sub.is_empty()
				# Текст кнопки пуст, чтобы не лежать поверх спрайта; цвет предмета
				# тоже снят — он уже в текстуре.
				btn.text = ""
				btn.self_modulate = Color.WHITE
			else:
				if tex_rect != null:
					tex_rect.visible = false
					tex_rect.texture = null
					tex_rect.modulate = Color.WHITE
					tex_rect.self_modulate = Color.WHITE
				if meta_lbl != null:
					meta_lbl.visible = false
				btn.text = item.short_label + ("\n" + sub if not sub.is_empty() else "")
				btn.self_modulate = item.icon_color
		else:
			if tex_rect != null:
				tex_rect.visible = false
				tex_rect.texture = null
				tex_rect.modulate = Color.WHITE
				tex_rect.self_modulate = Color.WHITE
			if meta_lbl != null:
				meta_lbl.visible = false
			btn.text = "—"
			btn.self_modulate = Color(0.55, 0.55, 0.6)
		if cbar:
			cbar.visible = has_charge
		if durability_bar:
			# Пустой слот не содержит ItemData: скрываем полосу и не обращаемся к item_type.
			if item != null and InventoryComponent.has_durability_type(item.item_type):
				var dur_pct: float = InventoryComponent.get_durability_ratio(slot) * 100.0
				durability_bar.value = dur_pct
				durability_bar.add_theme_stylebox_override("fill", _fill_low if dur_pct < 20.0 else _fill_normal)
				durability_bar.visible = true
			else:
				durability_bar.visible = false


func _highlight_slot(idx: int) -> void:
	for i in range(_slot_frames.size()):
		_slot_frames[i].visible = (i == idx)


func _update_canisters(ore_fill: Vector2, slag_fill: Vector2) -> void:
	if _ore_bar:
		_ore_bar.max_value = maxf(ore_fill.y, 1.0)
		_ore_bar.value = ore_fill.x
	if _slag_bar:
		_slag_bar.max_value = maxf(slag_fill.y, 1.0)
		_slag_bar.value = slag_fill.x
	var has_ore: bool = inventory != null and inventory.ore_canister_slot.get("item") != null
	var has_slag: bool = inventory != null and inventory.slag_canister_slot.get("item") != null
	if _ore_label:
		_ore_label.text = _canister_state_text("РУДА", ore_fill, has_ore)
		_ore_label.modulate = _canister_state_color(ore_fill, has_ore, Color(0.7, 0.9, 1.0))
	if _slag_label:
		_slag_label.text = _canister_state_text("ШЛАК", slag_fill, has_slag)
		_slag_label.modulate = _canister_state_color(slag_fill, has_slag, Color(1.0, 0.75, 0.35))


# Подпись полоски контейнера: различаем «не установлен» и «полон», иначе — заполнение.
func _canister_state_text(_prefix: String, fill: Vector2, equipped: bool) -> String:
	if not equipped:
		return GameDB.t("HUD_CANISTER_MISSING", "Не установлен")
	var cap: float = maxf(fill.y, 1.0)
	if fill.x >= cap * 0.995:
		return "%d/%d" % [int(fill.x), int(fill.y)]
	return "%d/%d" % [int(fill.x), int(fill.y)]


func _canister_state_color(fill: Vector2, equipped: bool, base: Color) -> Color:
	if not equipped:
		return Color(0.55, 0.42, 0.42)
	if fill.x >= maxf(fill.y, 1.0) * 0.995:
		return Color(1.0, 0.62, 0.18)
	return base


func update_sneak_state(sneaking: bool, dark: bool) -> void:
	_sneak_state = sneaking
	_sneak_dark = dark
	if _sneak_badge == null:
		return
	_sneak_badge.visible = sneaking
	if not sneaking:
		return
	if dark:
		_sneak_badge.text = "СКРЫТНОСТЬ (ТЬМА)"
		_sneak_badge.modulate = Color(0.45, 0.90, 0.72)
	else:
		_sneak_badge.text = "СКРЫТНОСТЬ"
		_sneak_badge.modulate = Color(0.55, 0.78, 0.92)


# ─── Прогнозы таймеров O2 и аккумулятора ──────────────────────
# HUD только показывает результат: расход O2 берётся из SuitSurvivalComponent,
# средний расход аккумулятора — из InventoryComponent.

func _refresh_forecasts() -> void:
	if _o2_forecast_label != null:
		_o2_forecast_label.text = _format_o2_forecast()
		_o2_forecast_label.tooltip_text = GameDB.t("HUD_ETA_O2_TIP",
			"Прогноз времени до исчерпания кислорода при текущем расходе")
	if _battery_forecast_label != null:
		_battery_forecast_label.text = _format_battery_forecast()
		_battery_forecast_label.tooltip_text = GameDB.t("HUD_ETA_BATTERY_TIP",
			"Прогноз времени до разрядки аккумулятора при среднем расходе за последние 5 секунд")


func _format_o2_forecast() -> String:
	if survival == null:
		return GameDB.t("HUD_ETA_NONE", "—")
	if inventory == null or inventory.o2_tank_slot.get("item") == null:
		return GameDB.t("HUD_ETA_NONE", "—")
	if survival.safe_zone or survival.is_dead:
		return GameDB.t("HUD_ETA_NONE", "—")
	var charge: float = inventory.get_o2_fill().x
	if charge <= 0.0:
		return GameDB.t("HUD_ETA_DEPLETED", "00:00")
	var drain: float = survival.get_o2_drain_per_second()
	if not is_finite(drain) or drain <= 0.000001:
		return GameDB.t("HUD_ETA_NONE", "—")
	return _format_eta(charge / drain)


func _format_battery_forecast() -> String:
	if survival == null or inventory == null:
		return GameDB.t("HUD_ETA_NONE", "—")
	if inventory.battery_slot.get("item") == null:
		return GameDB.t("HUD_ETA_NONE", "—")
	if survival.is_dead:
		return GameDB.t("HUD_ETA_NONE", "—")
	var charge: float = inventory.get_battery_fill().x
	if charge <= 0.0:
		return GameDB.t("HUD_ETA_DEPLETED", "00:00")
	var average: float = inventory.get_battery_drain_average_5s()
	if not is_finite(average) or average <= 0.000001:
		return GameDB.t("HUD_ETA_NONE", "—")
	return _format_eta(charge / average)


func _format_eta(seconds: float) -> String:
	if not is_finite(seconds) or seconds <= 0.0:
		return GameDB.t("HUD_ETA_DEPLETED", "00:00")
	return GameDB.t("HUD_ETA_FORMAT", "~%s") % format_forecast_time(seconds)


# ММ:СС, а при времени более часа — Ч:ММ:СС.
static func format_forecast_time(seconds: float) -> String:
	var total: int = maxi(1, ceili(seconds))
	var hours: int = total / 3600
	var minutes: int = (total % 3600) / 60
	var secs: int = total % 60
	if total >= 3600:
		return "%d:%02d:%02d" % [hours, minutes, secs]
	return "%02d:%02d" % [minutes, secs]


# Замена баллона/аккумулятора и их зарядка меняют прогноз сразу; обычный
# расход (заряд падает каждый кадр) перерисовку не провоцирует.
func _on_inventory_changed_forecast() -> void:
	if inventory == null or not is_instance_valid(inventory):
		return
	var changed: bool = false
	var tank_item: ItemData = inventory.o2_tank_slot.get("item") as ItemData
	var tank_charge: float = _slot_charge(inventory.o2_tank_slot, tank_item)
	if tank_item != _forecast_tank_item or tank_charge > _forecast_tank_charge + 0.0001:
		changed = true
	_forecast_tank_item = tank_item
	_forecast_tank_charge = tank_charge
	var battery_item: ItemData = inventory.battery_slot.get("item") as ItemData
	var battery_charge: float = _slot_charge(inventory.battery_slot, battery_item)
	if battery_item != _forecast_battery_item or battery_charge > _forecast_battery_charge + 0.0001:
		changed = true
	_forecast_battery_item = battery_item
	_forecast_battery_charge = battery_charge
	if changed:
		_refresh_forecasts()


func _slot_charge(slot: Dictionary, item: ItemData) -> float:
	if item == null:
		return 0.0
	return float((slot.get("meta", {}) as Dictionary).get("charge", 0.0))


func _sync_forecast_equipment_tracking() -> void:
	if inventory == null or not is_instance_valid(inventory):
		_forecast_tank_item = null
		_forecast_tank_charge = -1.0
		_forecast_battery_item = null
		_forecast_battery_charge = -1.0
		return
	_forecast_tank_item = inventory.o2_tank_slot.get("item") as ItemData
	_forecast_tank_charge = _slot_charge(inventory.o2_tank_slot, _forecast_tank_item)
	_forecast_battery_item = inventory.battery_slot.get("item") as ItemData
	_forecast_battery_charge = _slot_charge(inventory.battery_slot, _forecast_battery_item)


func _on_environment_changed_forecast(_kind: int, _drain_mult: float) -> void:
	_refresh_forecasts()


func _on_forecast_locale_changed(_locale: String) -> void:
	_refresh_forecasts()


func _refresh_survival_hud() -> void:
	if not survival:
		return
	# Копание и бой шлют stats_changed/breaches_changed пачками за кадр:
	# схлопываем в одно обновление HUD на кадр.
	if _hud_refresh_queued:
		return
	_hud_refresh_queued = true
	call_deferred("_flush_survival_hud")


func _flush_survival_hud() -> void:
	_hud_refresh_queued = false
	_do_refresh_survival_hud()


func _do_refresh_survival_hud() -> void:
	if _entity_gauges != null and survival != null:
		_entity_gauges.set_suffocating(survival.oxygen <= 0.0 and not survival.safe_zone)
	if not _gameplay_active or not survival:
		return
	var o2_pct: float = survival.oxygen / maxf(survival.max_oxygen, 1.0)
	if _o2_bar:
		_o2_bar.max_value = maxf(survival.max_oxygen, 1.0)
		_o2_bar.value = survival.oxygen
	if survival.safe_zone or survival.is_dead:
		_o2_alert_tier = 0
	elif o2_pct <= 0.15:
		_o2_alert_tier = 2
	elif o2_pct <= 0.30:
		_o2_alert_tier = 1
	else:
		_o2_alert_tier = 0
	if _o2_no_tank:
		_o2_no_tank.visible = (inventory != null and inventory.o2_tank_slot.get("item") == null)
	if _integrity_bar:
		var r: float = survival.integrity / maxf(survival.max_integrity, 1.0)
		_integrity_bar.max_value = maxf(survival.max_integrity, 1.0)
		_integrity_bar.value = survival.integrity
		if r > 0.6:
			_integrity_bar.self_modulate = Color(0.3, 0.9, 0.3)
		elif r > 0.3:
			_integrity_bar.self_modulate = Color(0.95, 0.75, 0.15)
		else:
			_integrity_bar.self_modulate = Color(0.95, 0.2, 0.2)
	if _battery_bar:
		_battery_bar.max_value = maxf(survival.max_battery, 1.0)
		_battery_bar.value = survival.battery
		_battery_bar.self_modulate = Color("ff786e") if survival.battery / maxf(survival.max_battery, 1.0) <= 0.15 else Color("ffcf65")
	if _battery_no_tank:
		_battery_no_tank.visible = (inventory != null and inventory.battery_slot.get("item") == null)
	if _sta_bar:
		_sta_bar.max_value = maxf(survival.max_stamina, 1.0)
		_sta_bar.value = survival.stamina
		if survival.is_exhausted:
			var pulse: float = 0.55 + 0.45 * sin(Time.get_ticks_msec() * 0.008)
			_sta_bar.self_modulate = Color(1.0, 0.35, 0.2, pulse)
		elif survival.stamina >= survival.max_stamina - 0.01:
			_sta_bar.self_modulate = Color(0.75, 0.95, 0.3, 0.55)
		else:
			_sta_bar.self_modulate = Color(0.75, 0.95, 0.3)
	if _sta_label:
		_sta_label.text = "Выносливость %d/%d" % [roundi(survival.stamina), roundi(survival.max_stamina)]
	if _enc_label:
		if stats:
			var total_w: float = inventory.get_total_weight() if inventory else 0.0
			var enc: Dictionary = stats.get_encumbrance_info(total_w)
			var tier: int = int(enc.get("tier", 0))
			_enc_label.visible = tier >= 2
			if tier >= 2:
				_enc_label.text = "ПЕРЕГРУЗ: %s (%.0f / %.0f кг)" % [str(enc["name"]), total_w, float(enc["limit"])]
				_enc_label.modulate = enc["color"] as Color
				_enc_label.tooltip_text = str(enc["tooltip"])
		else:
			_enc_label.visible = false
	if _food_bar:
		_food_bar.max_value = maxf(survival.max_stamina_food, 1.0)
		_food_bar.value = survival.food
	if _water_bar:
		_water_bar.max_value = maxf(survival.max_stamina_food, 1.0)
		_water_bar.value = survival.water
	_update_critical_alerts_and_vignette(survival.oxygen / maxf(survival.max_oxygen, 1.0))


func _build_critical_alerts() -> void:
	_alert_stack = VBoxContainer.new()
	_alert_stack.name = "CriticalAlertStack"
	_alert_stack.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_alert_stack.alignment = BoxContainer.ALIGNMENT_BEGIN
	_alert_stack.add_theme_constant_override("separation", 4)
	_alert_stack.anchor_left = 0.5
	_alert_stack.anchor_right = 0.5
	_alert_stack.anchor_top = 0.0
	_alert_stack.anchor_bottom = 0.0
	_alert_stack.offset_left = -220.0
	_alert_stack.offset_right = 220.0
	_alert_stack.offset_top = 52.0
	_alert_stack.offset_bottom = 148.0
	_root.add_child(_alert_stack)

	var o2_pair: Array = _make_alert_pill(Color(1.0, 0.24, 0.20))
	_alert_o2_pill = o2_pair[0] as PanelContainer
	_alert_o2_lbl = o2_pair[1] as Label
	_alert_stack.add_child(_alert_o2_pill)

	var suit_pair: Array = _make_alert_pill(Color(0.98, 0.42, 0.18))
	_alert_suit_pill = suit_pair[0] as PanelContainer
	_alert_suit_lbl = suit_pair[1] as Label
	_alert_stack.add_child(_alert_suit_pill)

	var bat_pair: Array = _make_alert_pill(Color(1.0, 0.78, 0.20))
	_alert_bat_pill = bat_pair[0] as PanelContainer
	_alert_bat_lbl = bat_pair[1] as Label
	_alert_stack.add_child(_alert_bat_pill)


func _make_alert_pill(accent: Color) -> Array:
	var p := PanelContainer.new()
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	p.visible = false
	var st := StyleBoxFlat.new()
	st.bg_color = Color(0.08, 0.04, 0.05, 0.80)
	st.border_color = Color(accent.r, accent.g, accent.b, 0.85)
	st.border_width_left = 3
	st.border_width_top = 1
	st.border_width_right = 1
	st.border_width_bottom = 1
	st.set_corner_radius_all(5)
	st.content_margin_left = 12
	st.content_margin_right = 12
	st.content_margin_top = 4
	st.content_margin_bottom = 4
	p.add_theme_stylebox_override("panel", st)

	var lbl := Label.new()
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.add_theme_font_size_override("font_size", 13)
	lbl.modulate = accent.lightened(0.25)
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(lbl)
	return [p, lbl]


func _update_critical_alerts_and_vignette(o2_pct: float) -> void:

	if survival == null:
		return

	var in_safe: bool = survival.safe_zone
	var bat_pct: float = survival.battery / maxf(survival.max_battery, 1.0)
	var int_pct: float = survival.integrity / maxf(survival.max_integrity, 1.0)
	var no_o2_tank: bool = (inventory != null and inventory.o2_tank_slot.get("item") == null)

	# Сброс гистерезиса: предупреждения снова срабатывают после восстановления
	if in_safe or o2_pct > 0.35:
		_o2_warn30_sent = false
	if in_safe or o2_pct > 0.20:
		_o2_warn15_sent = false
	if in_safe or bat_pct > 0.22:
		_bat_warn15_sent = false

	if not in_safe and not survival.is_dead and status_feed != null:
		if o2_pct <= 0.30 and o2_pct > 0.15 and not _o2_warn30_sent:
			_o2_warn30_sent = true
			status_feed.push_message("[O2] Кислород ниже 30% — проверьте запасной баллон", 9.0, Color(1.0, 0.78, 0.25))
		if o2_pct <= 0.15 and o2_pct > 0.0 and not _o2_warn15_sent:
			_o2_warn15_sent = true
			status_feed.push_message("[O2] КРИТИЧЕСКИЙ O2 (%d%%)! Срочно замените баллон!" % roundi(o2_pct * 100.0), 11.0, Color(1.0, 0.30, 0.26))
		if bat_pct <= 0.15 and not _bat_warn15_sent:
			_bat_warn15_sent = true
			status_feed.push_message("Низкий заряд батареи (%d%%)" % roundi(bat_pct * 100.0), 8.0, Color(1.0, 0.80, 0.28))

	# Стек критических плашек под полосой баффов
	var show_o2_alert: bool = (not in_safe) and (not survival.is_dead) and (survival.oxygen > 0.0) and (no_o2_tank or o2_pct <= 0.15)
	if _alert_o2_pill and _alert_o2_lbl:
		_alert_o2_pill.visible = false
		if show_o2_alert:
			_alert_o2_lbl.text = "⚠ НЕТ БАЛЛОНА КИСЛОРОДА" if no_o2_tank else "⚠ КРИТИЧЕСКИЙ O2: %d%% — ЗАМЕНИТЕ БАЛЛОН" % roundi(o2_pct * 100.0)

	var show_suit_alert: bool = (not survival.is_dead) and (survival.breaches > 0 or int_pct <= 0.25)
	if _alert_suit_pill and _alert_suit_lbl:
		_alert_suit_pill.visible = false
		if show_suit_alert:
			if survival.breaches > 0:
				_alert_suit_lbl.text = "⚠ РАЗГЕРМЕТИЗАЦИЯ: ПРОБОИНЫ ×%d (ЗАКЛЕЙТЕ ЗАПЛАТКОЙ)" % survival.breaches
			else:
				_alert_suit_lbl.text = "⚠ КРИТИЧЕСКАЯ ЦЕЛОСТНОСТЬ КОСТЮМА: %d%%" % roundi(int_pct * 100.0)

	var show_bat_alert: bool = (not in_safe) and (not survival.is_dead) and (bat_pct <= 0.15)
	if _alert_bat_pill and _alert_bat_lbl:
		_alert_bat_pill.visible = false
		if show_bat_alert:
			_alert_bat_lbl.text = "⚠ НИЗКИЙ ЗАРЯД АККУМУЛЯТОРА: %d%%" % roundi(bat_pct * 100.0)

	# Периферийная виньетка: только края/углы, центр экрана остаётся чистым
	_vig_target_base = 0.0
	_vig_pulse_amp = 0.0
	_vig_pulse_speed = 6.0
	_vig_tint = Color(0.92, 0.14, 0.12, 1.0)
	if not in_safe and not survival.is_dead:
		if survival.oxygen <= 0.0:
			_vig_target_base = 0.15
			_vig_tint = Color(0.55, 0.22, 0.25, 1.0)
		elif o2_pct <= 0.15:
			var severity: float = clampf((0.15 - o2_pct) / 0.15, 0.0, 1.0)
			_vig_target_base = lerpf(0.18, 0.34, severity)
			_vig_pulse_amp = 0.07
			_vig_pulse_speed = 6.0
			_vig_tint = Color(0.88, 0.14, 0.18, 1.0)
	if survival.breaches > 0 and not survival.is_dead:
		if 0.14 > _vig_target_base:
			_vig_target_base = 0.14
			_vig_pulse_amp = 0.05
			_vig_pulse_speed = 8.0

	# Диегетические слои шлема:
	# - в шахте лёгкая постоянная рамка шлема (0.26), в безопасном Хабе почти незаметна (0.06)
	_visor_helmet_target = 0.06 if in_safe else 0.26
	# - иней/конденсат появляется при O2 < 35% (только вне Хаба)
	if in_safe or survival.is_dead:
		_visor_frost_target = 0.0
	else:
		_visor_frost_target = clampf((0.35 - o2_pct) / 0.30, 0.0, 1.0)
	# - трещины стекла: при целостности < 55% или >= 1 пробоине (остаются видимыми и на базе до ремонта)
	var int_crack: float = clampf((0.55 - int_pct) / 0.45, 0.0, 1.0)
	var breach_crack: float = clampf(float(survival.breaches) * 0.25, 0.0, 0.90)
	_visor_crack_target = maxf(int_crack, breach_crack)


func _update_breaches(count: int) -> void:
	# Пробоины теперь в стеке тревог и полосе баффов — Zone A не дублирует
	if _breach_label:
		_breach_label.text = "ПРОБОИН: " + str(count) if count > 0 else ""
		_breach_label.visible = false
	# Пробоина или заплатка сразу меняют расход O2 — пересчитываем прогноз.
	_refresh_forecasts()


func _update_buffs(buffs: Dictionary) -> void:
	# Баффы выводятся в TopBuffBarUI — здесь скрываем дубль в Zone A
	if not _buffs_label:
		return
	_buffs_label.text = ""
	_buffs_label.visible = false



func show_cast_progress(progress: float, label: String) -> void:
	if _cast_bar and _cast_label:
		if progress > 0.0:
			_cast_bar.value = progress
			_cast_bar.visible = true
			_cast_label.text = label
			_cast_label.visible = true
		else:
			_cast_bar.value = 0.0
			_cast_bar.visible = false
			_cast_label.visible = false
