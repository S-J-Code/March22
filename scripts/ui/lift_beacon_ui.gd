extends PanelContainer

var _player: Node3D
var _pad: Node3D
var _suit: SuitSurvivalComponent
var _button: Button
var _reading: Label
var _load_label: Label
var _radar: Control
var _radar_bearing: float = 0.0
var _radar_range: float = 0.0
var _radar_contact: bool = false
var _radar_active: bool = false
var _radar_color: Color = Color("70c8ba")
var _sweep: float = 0.0
var _cfg: Dictionary
var _rng := RandomNumberGenerator.new()
var _enabled: bool = false
var _lost: bool = false
var _sample_in: float = 0.0
var _heading_error: float = 0.0
var _last_limit: float = 0.0


func _ready() -> void:
	_cfg = GameDB.get_rpg_section("lift_beacon")
	_rng.randomize()
	anchor_left = 1.0
	anchor_right = 1.0
	offset_left = -280.0
	offset_right = -16.0
	offset_top = 52.0
	var style := StyleBoxFlat.new()
	style.bg_color = Color("#141e26ee")
	style.border_color = Color("#465b68")
	style.set_border_width_all(1)
	style.set_corner_radius_all(5)
	style.content_margin_left = 10
	style.content_margin_right = 10
	style.content_margin_top = 7
	style.content_margin_bottom = 7
	add_theme_stylebox_override("panel", style)

	var rows := VBoxContainer.new()
	add_child(rows)
	var header := HBoxContainer.new()
	rows.add_child(header)
	var title := Label.new()
	title.text = GameDB.t("LIFT_BEACON_TITLE")
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)
	_button = Button.new()
	_button.focus_mode = Control.FOCUS_NONE
	_button.pressed.connect(_toggle)
	header.add_child(_button)
	_radar = Control.new()
	_radar.custom_minimum_size = Vector2(0, 124)
	_radar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_radar.draw.connect(_draw_radar)
	rows.add_child(_radar)
	_reading = Label.new()
	_reading.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_reading.add_theme_font_size_override("font_size", 17)
	rows.add_child(_reading)
	_load_label = Label.new()
	rows.add_child(_load_label)
	hide()


func update_receiver(delta: float, actor: Node3D, pad: Node3D,
		suit: SuitSurvivalComponent, camera: Camera3D, tier: int, suit_multiplier: float) -> void:
	if not is_instance_valid(pad) or not is_instance_valid(actor) or not is_instance_valid(suit):
		_enabled = false
		_pad = null
		_player = null
		_suit = null
		hide()
		return
	if actor != _player or pad != _pad:
		_enabled = false
		_lost = false
		_sample_in = 0.0
		_player = actor
		_pad = pad
	_suit = suit
	show()
	var fill: Vector2 = _battery_fill()
	if not _enabled or fill.x <= 0.0:
		_show_idle(fill.x > 0.0)
		return

	var direction_3d: Vector3 = pad.global_position - actor.global_position
	var distance: float = Vector2(direction_3d.x, direction_3d.z).length()
	var profile: Dictionary = _cfg.get("tiers", {}).get(str(clampi(tier, 1, 3)), {})
	var range_key: String = profile.get("range_key", "ring_near_radius")
	var fallback: float = BiomeConfig.RING_MID_RADIUS if range_key == "ring_mid_radius" else BiomeConfig.RING_NEAR_RADIUS
	var limit: float = maxf(1.0, float(GameDB.get_world_global().get(range_key, fallback)))
	var fraction: float = distance / limit
	var load_fraction: float = clampf(fraction, 0.0, 1.0)
	var drain: float = lerpf(float(_cfg.get("near_drain_per_sec", 0.02)),
		float(_cfg.get("max_drain_per_sec", 0.15)), load_fraction * load_fraction)
	drain *= float(profile.get("drain_multiplier", 1.0)) * suit_multiplier
	var effective_drain: float = drain
	if suit.inventory != null:
		effective_drain *= suit.inventory.get_equipped_battery_loss_multiplier()
	if delta > 0.0 and (not suit.consume_battery(drain * delta) or _battery_fill().x <= 0.0):
		_show_idle(false)
		return

	_radar_active = true
	_sweep = fposmod(_sweep + delta * 2.2, TAU)
	_button.text = GameDB.t("LIFT_BEACON_OFF_ACTION")
	_button.disabled = false
	_load_label.text = GameDB.t("LIFT_BEACON_LOAD") % (effective_drain * 6000.0 / maxf(fill.y, 1.0))
	if limit != _last_limit:
		_last_limit = limit
		_lost = false
		_sample_in = 0.0
	if fraction >= 1.0 or (_lost and fraction >= float(_cfg.get("reacquire_fraction", 0.98))):
		_lost = true
		_sample_in = 0.0
		_show_reading("LIFT_BEACON_LOST", Color("#ff8b7f"))
		return
	_lost = false
	var interference_start: float = float(_cfg.get("interference_start_fraction", 0.75))
	var interference: float = clampf(inverse_lerp(interference_start, 1.0, fraction), 0.0, 1.0)
	_sample_in -= delta
	if _sample_in <= 0.0:
		_sample_in = float(_cfg.get("sample_interval_sec", 0.4))
		_heading_error = _rng.randf_range(-1.0, 1.0)
	if interference > 0.0 and absf(_heading_error) < interference * 0.30:
		_show_reading("LIFT_BEACON_SEARCHING", Color("#ffc572"))
		return

	var arrows: Array[String] = ["↑", "↗", "→", "↘", "↓", "↙", "←", "↖"]
	var bearing: float = 0.0
	if is_instance_valid(camera) and distance > 0.5:
		var basis: Basis = camera.global_transform.basis
		var right: Vector3 = basis.x
		var forward: Vector3 = -basis.z
		bearing = atan2(direction_3d.dot(Vector3(right.x, 0.0, right.z).normalized()),
			direction_3d.dot(Vector3(forward.x, 0.0, forward.z).normalized()))
	bearing += _heading_error * interference * deg_to_rad(float(_cfg.get("max_bearing_error_deg", 85.0)))
	var arrow: String = arrows[posmod(roundi(bearing / (TAU / 8.0)), arrows.size())] if distance > 0.5 else "●"
	var displayed_distance: float = distance * (1.0 + _heading_error * interference
		* float(_cfg.get("max_distance_error_fraction", 0.30)))
	var reading_key: String = "LIFT_BEACON_WEAK" if interference > 0.0 else "LIFT_BEACON_READING"
	_radar_contact = true
	_radar_bearing = bearing
	_radar_range = clampf(displayed_distance / limit, 0.0, 1.0)
	_radar_color = Color("ffc572") if interference > 0.0 else Color("70e5c5")
	_radar.queue_redraw()
	_reading.text = GameDB.t(reading_key) % [arrow, roundi(displayed_distance)]
	_reading.modulate = Color("#ffc572") if interference > 0.0 else Color("#a9e8db")


func _battery_fill() -> Vector2:
	if _suit.inventory != null:
		return _suit.inventory.get_battery_fill()
	return Vector2(_suit.battery, _suit.max_battery)


func _toggle() -> void:
	if not is_instance_valid(_suit) or _battery_fill().x <= 0.0:
		return
	_enabled = not _enabled
	_lost = false
	_sample_in = 0.0


func _show_idle(powered: bool) -> void:
	_enabled = false
	_radar_active = false
	_button.text = GameDB.t("LIFT_BEACON_ON_ACTION")
	_button.disabled = not powered
	_show_reading("LIFT_BEACON_IDLE" if powered else "LIFT_BEACON_NO_POWER", Color("#c4cdd5"))
	_load_label.text = GameDB.t("LIFT_BEACON_LOAD") % 0.0


func _show_reading(key: String, color: Color) -> void:
	_radar_contact = false
	_radar_color = color
	_radar.queue_redraw()
	_reading.text = GameDB.t(key)
	_reading.modulate = color


# Прибор показывает только уже рассчитанные показания приёмника, не истинную
# позицию лифта при потере сигнала или помехах.
func _draw_radar() -> void:
	var center: Vector2 = _radar.size * 0.5
	var radius: float = minf(center.x, center.y) - 8.0
	if radius <= 0.0:
		return
	var grid := Color("36545c")
	_radar.draw_circle(center, radius, Color("0b171e"))
	for i: int in range(1, 4):
		_radar.draw_arc(center, radius * float(i) / 3.0, 0.0, TAU, 64, grid, 1.0, true)
	for i: int in range(8):
		var axis := Vector2.UP.rotated(float(i) * TAU / 8.0)
		_radar.draw_line(center + axis * (radius - 5.0), center + axis * radius, grid.lightened(0.3), 2.0, true)
	_radar.draw_line(center - Vector2(radius, 0), center + Vector2(radius, 0), grid, 1.0)
	_radar.draw_line(center - Vector2(0, radius), center + Vector2(0, radius), grid, 1.0)
	_radar.draw_colored_polygon(PackedVector2Array([center + Vector2(0, -5), center + Vector2(-4, 4), center + Vector2(4, 4)]), Color("b8d9df"))
	if _radar_active:
		for i: int in range(18):
			var angle: float = _sweep - float(i) * 0.045
			var tint := Color(0.25, 0.85, 0.68, 0.28 * (1.0 - float(i) / 18.0))
			_radar.draw_line(center, center + Vector2.UP.rotated(angle) * radius, tint, 2.0, true)
	if _radar_contact:
		var target: Vector2 = center + Vector2.UP.rotated(_radar_bearing) * radius * _radar_range
		_radar.draw_line(center, target, _radar_color.darkened(0.35), 1.5, true)
		_radar.draw_arc(target, 8.0, 0.0, TAU, 24, _radar_color, 1.5, true)
		_radar.draw_circle(target, 3.5, _radar_color)
