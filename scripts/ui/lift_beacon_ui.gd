extends PanelContainer

var _player: Node3D
var _pad: Node3D
var _suit: SuitSurvivalComponent
var _button: Button
var _reading: Label
var _load_label: Label
var _signal: ProgressBar
var _distance: Label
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
	_distance = Label.new()
	_distance.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_distance.add_theme_font_size_override("font_size", 34)
	_distance.text = "—"
	rows.add_child(_distance)
	_signal = ProgressBar.new()
	_signal.custom_minimum_size.y = 12
	_signal.max_value = 1.0
	_signal.show_percentage = false
	_signal.add_theme_stylebox_override("background", UITheme.make_box(Color("17232c"), Color("35434c"), 1, 3, 0, 0))
	_signal.add_theme_stylebox_override("fill", UITheme.make_box(Color("70e5c5"), Color("70e5c5"), 1, 3, 0, 0))
	rows.add_child(_signal)
	_reading = Label.new()
	_reading.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_reading.add_theme_font_size_override("font_size", 17)
	rows.add_child(_reading)
	_load_label = Label.new()
	rows.add_child(_load_label)
	hide()


func update_receiver(delta: float, actor: Node3D, pad: Node3D,
		suit: SuitSurvivalComponent, _camera: Camera3D, tier: int, suit_multiplier: float) -> void:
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

	var displayed_distance: float = distance * (1.0 + _heading_error * interference
		* float(_cfg.get("max_distance_error_fraction", 0.30)))
	_distance.text = GameDB.t("HUD_LIFT_DISTANCE", "~%d м") % roundi(displayed_distance)
	_signal.value = clampf(1.0 - displayed_distance / limit, 0.0, 1.0)
	var tint := Color("ffc572") if interference > 0.0 else Color("70e5c5")
	_distance.modulate = tint
	_signal.modulate = tint
	_reading.text = GameDB.t("HUD_LIFT_WEAK", "Слабый сигнал") if interference > 0.0 else GameDB.t("HUD_LIFT_STABLE", "Стабильный сигнал")
	_reading.modulate = tint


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
	_button.text = GameDB.t("LIFT_BEACON_ON_ACTION")
	_button.disabled = not powered
	_show_reading("LIFT_BEACON_IDLE" if powered else "LIFT_BEACON_NO_POWER", Color("#c4cdd5"))
	_load_label.text = GameDB.t("LIFT_BEACON_LOAD") % 0.0


func _show_reading(key: String, color: Color) -> void:
	_distance.text = "—"
	_distance.modulate = color
	_signal.value = 0.0
	_reading.text = GameDB.t(key)
	_reading.modulate = color

