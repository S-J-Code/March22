extends PanelContainer
## One local, powered receiver with two target modes. Host supplies the nearest
## death-created doppelganger to each guest; ordinary PlayerZombie spawns do not count.

enum TargetMode { LIFT, DOPPEL }
const ARROWS: PackedStringArray = ["↑", "↗", "→", "↘", "↓", "↙", "←", "↖"]
const IDLE := Color("c4cdd5")
const GOOD := Color("70e5c5")
const WARN := Color("ffc572")
const DANGER := Color("ff8b7f")

var _player: Node3D
var _pad: Node3D
var _suit: SuitSurvivalComponent
var _title: Label
var _button: Button
var _help: Button
var _help_panel: PanelContainer
var _help_body: Label
var _help_tier: int = -1
var _help_locale: String = ""
var _mode_buttons: Array[Button] = []
var _reading: Label
var _load_label: Label
var _signal: ProgressBar
var _signal_percent: Label
var _distance: Label
var _arrow: Label
var _cfg: Dictionary
var _rng := RandomNumberGenerator.new()
var _mode: TargetMode = TargetMode.LIFT
var _tier: int = 1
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
	add_theme_stylebox_override("panel", UITheme.make_box(Color("141e26ee"), Color("465b68"), 1, 5, 10, 7))
	var rows := VBoxContainer.new()
	rows.add_theme_constant_override("separation", 4)
	add_child(rows)
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 5)
	rows.add_child(header)
	_title = _label(16, Color.WHITE)
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(_title)
	_help = _make_button(14)
	_help.text = "?"
	_help.custom_minimum_size.x = 24.0
	header.add_child(_help)
	_build_help_popup()
	_button = _make_button(13)
	_button.toggle_mode = true
	_button.custom_minimum_size.x = 56.0
	_button.pressed.connect(_toggle)
	header.add_child(_button)

	var modes := HBoxContainer.new()
	modes.add_theme_constant_override("separation", 4)
	rows.add_child(modes)
	for i in range(2):
		var mode_button := _make_button(13)
		mode_button.toggle_mode = true
		mode_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		mode_button.pressed.connect(_set_mode.bind(i))
		_mode_buttons.append(mode_button)
		modes.add_child(mode_button)

	var dial := HBoxContainer.new()
	dial.alignment = BoxContainer.ALIGNMENT_CENTER
	dial.add_theme_constant_override("separation", 12)
	rows.add_child(dial)
	_arrow = _label(34, IDLE)
	_arrow.custom_minimum_size.x = 48.0
	_arrow.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	dial.add_child(_arrow)
	_distance = _label(32, IDLE)
	_distance.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	dial.add_child(_distance)

	var quality := HBoxContainer.new()
	quality.add_theme_constant_override("separation", 6)
	rows.add_child(quality)
	_signal = ProgressBar.new()
	_signal.custom_minimum_size.y = 10
	_signal.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_signal.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_signal.max_value = 1.0
	_signal.show_percentage = false
	_signal.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_signal.add_theme_stylebox_override("background", UITheme.make_box(Color("17232c"), Color("35434c"), 1, 3, 0, 0))
	_signal.add_theme_stylebox_override("fill", UITheme.make_box(Color.WHITE, Color.WHITE, 1, 3, 0, 0))
	quality.add_child(_signal)
	_signal_percent = _label(12, IDLE)
	_signal_percent.custom_minimum_size.x = 40.0
	_signal_percent.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	quality.add_child(_signal_percent)
	_reading = _label(15, IDLE)
	_reading.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	rows.add_child(_reading)
	_load_label = _label(12, Color("a8bbc9"))
	_load_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	rows.add_child(_load_label)
	_refresh_controls()
	_show_idle(false)
	hide()


func _label(font_size: int, color: Color) -> Label:
	var label := Label.new()
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return label


func _make_button(font_size: int) -> Button:
	var button := Button.new()
	button.focus_mode = Control.FOCUS_NONE
	button.add_theme_font_size_override("font_size", font_size)
	button.add_theme_stylebox_override("normal", UITheme.make_box(Color("17232c"), Color("35434c"), 1, 4, 6, 3))
	button.add_theme_stylebox_override("hover", UITheme.make_box(Color("263b45"), Color("70e5c5"), 1, 4, 6, 3))
	button.add_theme_stylebox_override("pressed", UITheme.make_box(Color("24473f"), GOOD, 1, 4, 6, 3))
	button.add_theme_stylebox_override("hover_pressed", UITheme.make_box(Color("30574e"), GOOD, 1, 4, 6, 3))
	return button


# A manual hover panel avoids native tooltip placement off the right edge of
# the viewport. It is not part of the receiver layout and never consumes input.
func _build_help_popup() -> void:
	_help_panel = PanelContainer.new()
	_help_panel.top_level = true
	_help_panel.z_index = 200
	_help_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_help_panel.add_theme_stylebox_override("panel", UITheme.make_box(Color("101820f8"), Color("70e5c5"), 1, 6, 12, 9))
	_help.add_child(_help_panel)
	_help_body = _label(13, Color("e0e8ed"))
	_help_panel.add_child(_help_body)
	_help_panel.hide()
	_help.mouse_entered.connect(_show_help)
	_help.mouse_exited.connect(_help_panel.hide)


func _show_help() -> void:
	if not visible:
		return
	_help_panel.reset_size()
	var extent := _help_panel.get_combined_minimum_size()
	_help_panel.size = extent
	var bounds := get_viewport_rect().size
	var anchor := get_global_rect().position
	var pos := Vector2(anchor.x - extent.x - 8.0, _help.global_position.y)
	_help_panel.global_position = pos.clamp(Vector2.ZERO, (bounds - extent).max(Vector2.ZERO))
	_help_panel.show()


func reset_receiver() -> void:
	_enabled = false
	_pad = null
	_player = null
	_suit = null
	_reset_sample()
	if is_instance_valid(_help_panel):
		_help_panel.hide()
	hide()


func _reset_sample() -> void:
	_lost = false
	_sample_in = 0.0
	_heading_error = 0.0


func _set_mode(mode: int) -> void:
	if mode != int(_mode):
		_mode = mode as TargetMode
		_reset_sample()
		# Never display the previous target while waiting for the next update.
		_show_reading("LIFT_BEACON_SEARCHING" if _enabled else "LIFT_BEACON_IDLE", IDLE)
	_refresh_controls()


func _profile(tier: int) -> Dictionary:
	return _cfg.get("tiers", {}).get(str(clampi(tier, 1, 3)), {})


func _range(tier: int) -> float:
	var range_key: String = _profile(tier).get("range_key", "ring_near_radius")
	var fallback: float = BiomeConfig.RING_MID_RADIUS if range_key == "ring_mid_radius" else BiomeConfig.RING_NEAR_RADIUS
	return maxf(1.0, float(GameDB.get_world_global().get(range_key, fallback)))


func _help_text() -> String:
	var limit := _range(_tier)
	var weak_start := float(_cfg.get("interference_start_fraction", 0.75))
	var reacquire := float(_cfg.get("reacquire_fraction", 0.98))
	return GameDB.t("BEACON_HELP") % [_range(1), _range(2), _range(3), limit, limit * weak_start,
		float(_cfg.get("max_distance_error_fraction", 0.30)) * 100.0,
		float(_cfg.get("max_bearing_error_deg", 85.0)), limit * reacquire]


func _refresh_controls() -> void:
	_title.text = GameDB.t("BEACON_TITLE") % [ ["I", "II", "III"][clampi(_tier - 1, 0, 2)] ]
	_mode_buttons[0].text = GameDB.t("BEACON_MODE_LIFT")
	_mode_buttons[1].text = GameDB.t("BEACON_MODE_DOPPEL")
	for i in range(2):
		_mode_buttons[i].set_pressed_no_signal(i == int(_mode))
	if _help_tier != _tier or _help_locale != GameDB.current_locale:
		_help_tier = _tier
		_help_locale = GameDB.current_locale
		_help_body.text = _help_text()
		if _help_panel.visible:
			_show_help()


func update_receiver(delta: float, actor: Node3D, pad: Node3D,
		suit: SuitSurvivalComponent, camera: Camera3D, tier: int, suit_multiplier: float,
		doppel_target: Vector3 = Vector3.INF, doppel_known: bool = true) -> void:
	if not is_instance_valid(pad) or not is_instance_valid(actor) or not is_instance_valid(suit):
		reset_receiver()
		return
	if actor != _player or pad != _pad:
		_enabled = false
		_reset_sample()
		_player = actor
		_pad = pad
	_suit = suit
	_tier = clampi(tier, 1, 3)
	_refresh_controls()
	show()
	var fill: Vector2 = _battery_fill()
	if not _enabled or fill.x <= 0.0:
		_show_idle(fill.x > 0.0)
		return

	var target: Vector3 = pad.global_position if _mode == TargetMode.LIFT else doppel_target
	var has_target := target.is_finite()
	var direction: Vector3 = target - actor.global_position if has_target else Vector3.ZERO
	var distance: float = Vector2(direction.x, direction.z).length()
	var profile: Dictionary = _profile(_tier)
	var limit: float = _range(_tier)
	var fraction: float = distance / limit
	var load_fraction: float = clampf(fraction, 0.0, 1.0)
	# A powered receiver with no target scans at its minimum load.
	var drain: float = lerpf(float(_cfg.get("near_drain_per_sec", 0.02)),
		float(_cfg.get("max_drain_per_sec", 0.15)), load_fraction * load_fraction)
	drain *= float(profile.get("drain_multiplier", 1.0)) * suit_multiplier
	var effective_drain: float = drain
	if suit.inventory != null:
		effective_drain *= suit.inventory.get_equipped_battery_loss_multiplier()
	if delta > 0.0 and (not suit.consume_battery(drain * delta) or _battery_fill().x <= 0.0):
		_show_idle(false)
		return

	_button.text = GameDB.t("LIFT_BEACON_ON_ACTION")
	_button.tooltip_text = GameDB.t("BEACON_POWER_DISABLE")
	_button.disabled = false
	_button.set_pressed_no_signal(true)
	_load_label.text = GameDB.t("LIFT_BEACON_LOAD") % (effective_drain * 6000.0 / maxf(fill.y, 1.0))
	if limit != _last_limit:
		_last_limit = limit
		_reset_sample()
	if not has_target:
		_reset_sample()
		_show_reading("BEACON_NO_DOPPEL" if doppel_known else "LIFT_BEACON_SEARCHING", IDLE)
		return
	if fraction >= 1.0 or (_lost and fraction >= float(_cfg.get("reacquire_fraction", 0.98))):
		_lost = true
		_sample_in = 0.0
		_show_reading("LIFT_BEACON_LOST", DANGER)
		return
	_lost = false
	var interference_start: float = float(_cfg.get("interference_start_fraction", 0.75))
	var interference: float = clampf(inverse_lerp(interference_start, 1.0, fraction), 0.0, 1.0)
	_sample_in -= delta
	if _sample_in <= 0.0:
		_sample_in = float(_cfg.get("sample_interval_sec", 0.4))
		_heading_error = _rng.randf_range(-1.0, 1.0)
	if interference > 0.0 and absf(_heading_error) < interference * 0.30:
		_show_reading("LIFT_BEACON_SEARCHING", WARN)
		return

	var displayed_distance: float = distance * (1.0 + _heading_error * interference
		* float(_cfg.get("max_distance_error_fraction", 0.30)))
	var error_rad := deg_to_rad(_heading_error * interference * float(_cfg.get("max_bearing_error_deg", 85.0)))
	var bearing := _relative_bearing(direction, camera) + error_rad
	_arrow.text = "•" if distance < 0.5 else ARROWS[posmod(roundi(bearing / (PI / 4.0)), ARROWS.size())]
	_distance.text = GameDB.t("BEACON_DISTANCE") % roundi(displayed_distance)
	var tint := WARN if interference > 0.0 else GOOD
	_arrow.modulate = tint
	_distance.modulate = tint
	_set_signal(clampf(1.0 - displayed_distance / limit, 0.01, 1.0), tint)
	_reading.text = GameDB.t("BEACON_WEAK" if interference > 0.0 else "BEACON_STABLE")
	_reading.modulate = tint


static func _relative_bearing(direction: Vector3, camera: Camera3D) -> float:
	var basis := camera.global_transform.basis if is_instance_valid(camera) else Basis.IDENTITY
	var right := Vector2(basis.x.x, basis.x.z).normalized()
	var forward := Vector2(-basis.z.x, -basis.z.z).normalized()
	if forward.length_squared() < 0.001:
		forward = Vector2(right.y, -right.x)
	var flat := Vector2(direction.x, direction.z)
	return atan2(flat.dot(right), flat.dot(forward))


func _battery_fill() -> Vector2:
	if not is_instance_valid(_suit):
		return Vector2.ZERO
	if _suit.inventory != null:
		return _suit.inventory.get_battery_fill()
	return Vector2(_suit.battery, _suit.max_battery)


func _toggle() -> void:
	if not is_instance_valid(_suit) or _battery_fill().x <= 0.0:
		_show_idle(false)
		return
	_enabled = not _enabled
	_reset_sample()
	if not _enabled:
		_show_idle(true)
	else:
		_button.set_pressed_no_signal(true)
		_button.text = GameDB.t("LIFT_BEACON_ON_ACTION")
		_button.tooltip_text = GameDB.t("BEACON_POWER_DISABLE")
		_show_reading("LIFT_BEACON_SEARCHING", IDLE)


func _show_idle(powered: bool) -> void:
	_enabled = false
	_button.text = GameDB.t("LIFT_BEACON_OFF_ACTION")
	_button.tooltip_text = GameDB.t("BEACON_POWER_ENABLE" if powered else "LIFT_BEACON_NO_POWER")
	_button.disabled = not powered
	_button.set_pressed_no_signal(false)
	_show_reading("LIFT_BEACON_IDLE" if powered else "LIFT_BEACON_NO_POWER", IDLE)
	_load_label.text = GameDB.t("LIFT_BEACON_LOAD") % 0.0


func _set_signal(value: float, tint: Color) -> void:
	_signal.value = value
	_signal.self_modulate = tint
	_signal_percent.text = "%d%%" % roundi(value * 100.0)
	_signal_percent.modulate = tint


func _show_reading(key: String, color: Color) -> void:
	_arrow.text = "—"
	_distance.text = "—"
	_arrow.modulate = color
	_distance.modulate = color
	_set_signal(0.0, color)
	_reading.text = GameDB.t(key)
	_reading.modulate = color
