class_name EntityGauges extends Control

const TEXT := Color("#F3EEE2")
const SHALE := Color("#353d45")
const POWER := Color("#8C283F")
const EDGE := Color("#FF857A")
const ATTENTION := Color("#F2B85E")
const ROW := 32.0

var _power: int = 0
var _stage: int = 0
var _attention: int = -1
var _paused: bool = false
var _suffocating: bool = false
var _shown_power: float = 0.0
var _pulse: float = 0.0
var _power_tween: Tween
var _pulse_tween: Tween
var _frame := StyleBoxFlat.new()
var _power_label: String
var _attention_label: String
var _shared: bool = false


func _ready() -> void:
	custom_minimum_size.y = ROW * 2.0 + 1.0
	mouse_filter = Control.MOUSE_FILTER_PASS
	_frame.bg_color = Color("#101419")
	_frame.border_color = Color("#505963")
	_frame.set_border_width_all(1)
	_frame.set_corner_radius_all(3)
	_frame.corner_detail = 3
	GameDB.locale_changed.connect(func(_locale: String) -> void: _refresh_text())
	_refresh_text()


func update_values(power: int, stage: int, attention: int, paused: bool, animate: bool) -> void:
	var shared := Net.mode != Net.MODE_OFFLINE
	if _power == power and _stage == stage and _attention == attention and _paused == paused and _shared == shared:
		return
	var motion := animate and not _suffocating and is_visible_in_tree() and DisplayServer.get_name() != "headless"
	if _power != power:
		if _power_tween != null:
			_power_tween.kill()
		if motion:
			_power_tween = create_tween()
			_power_tween.tween_method(_show_power, _shown_power, float(power), 0.6)
		else:
			_shown_power = float(power)
	if _attention != attention or _paused != paused:
		if _pulse_tween != null:
			_pulse_tween.kill()
		_pulse = 0.0
		if motion and not paused and _attention >= 0 and attention > _attention:
			_pulse = clampf(float(attention - _attention) / 7.0, 0.28, 1.0)
			_pulse_tween = create_tween()
			_pulse_tween.tween_method(_show_pulse, _pulse, 0.0, 0.45).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	_power = power
	_stage = stage
	_attention = attention
	_paused = paused
	_shared = shared
	_refresh_text()


func _show_power(value: float) -> void:
	_shown_power = value
	queue_redraw()


func _show_pulse(value: float) -> void:
	_pulse = value
	queue_redraw()


func set_suffocating(active: bool) -> void:
	if _suffocating == active:
		return
	_suffocating = active
	if active:
		if _power_tween != null:
			_power_tween.kill()
		if _pulse_tween != null:
			_pulse_tween.kill()
		_shown_power = float(_power)
		_pulse = 0.0
		queue_redraw()


func _refresh_text() -> void:
	_power_label = GameDB.t("ENTITY_POWER")
	_attention_label = GameDB.t("ENTITY_ATTENTION")
	var stage_name := GameDB.t("ENTITY_STAGE_%d" % _stage)
	tooltip_text = "%s · %s %d" % [stage_name, _power_label, _power]
	if _stage > 0:
		var step := int(GameDB.entity_db.get("stage_step", 20))
		var threshold := _stage * step - int(GameDB.entity_db.get("stage_hysteresis", 3))
		tooltip_text += "\n" + (GameDB.t("ENTITY_STAGE_FALL") % [GameDB.t("ENTITY_STAGE_%d" % (_stage - 1)), threshold])
	if _attention >= 0:
		tooltip_text += "\n%s %d" % [_attention_label, _attention]
		if _paused:
			tooltip_text += " · " + GameDB.t("ENTITY_PAUSED")
			_attention_label += " · " + GameDB.t("ENTITY_PAUSED")
	if _shared:
		tooltip_text += "\n" + GameDB.t("ENTITY_SHARED")
	queue_redraw()


func _draw() -> void:
	var second := ROW + 1.0
	draw_style_box(_frame, Rect2(0.0, 0.0, size.x, ROW))
	draw_style_box(_frame, Rect2(0.0, second, size.x, ROW))
	var narrow := size.x < 185.0
	var left := 32.0
	var width := maxf(1.0, size.x - left - 8.0)
	_draw_power_icon(Vector2(16.0, 16.0))
	_draw_wave_icon(Vector2(16.0, second + 16.0))
	_draw_readout(0.0, left, "" if narrow else _power_label, str(_power), TEXT)
	_draw_readout(second, left, "" if narrow else _attention_label,
		str(_attention) if _attention >= 0 else "—", TEXT.darkened(0.35) if _paused or _attention < 0 else TEXT)

	var plate_width := width / 5.0
	for i in 5:
		var x := left + plate_width * i
		var skew := 3.0 if i < 4 else 0.0
		var lower_left := 3.0 if i > 0 else 0.0
		var right := x + plate_width - 2.0
		var top := 21.0
		var bottom := 28.0
		_draw_plate(Vector2(x + lower_left, top), Vector2(right, top),
			Vector2(right - skew, bottom), Vector2(x, bottom), SHALE, Color("#20252b"))
		var fill := clampf(_shown_power / 20.0 - float(i), 0.0, 1.0)
		if fill > 0.0:
			var upper := Vector2(x + lower_left, top)
			var lower := Vector2(x, bottom)
			var upper_end := upper.lerp(Vector2(right, top), fill)
			var lower_end := lower.lerp(Vector2(right - skew, bottom), fill)
			_draw_plate(upper, upper_end, lower_end, lower, POWER, Color("#421925"))
			draw_line(upper, upper_end, EDGE, 1.0)
			if not is_equal_approx(_shown_power, float(_power)) and fill < 1.0:
				draw_line(upper_end, lower_end, EDGE, 1.5, true)
		if i > 0:
			draw_line(Vector2(x + 1.0, top), Vector2(x - 2.0, bottom), TEXT.darkened(0.18), 1.0, true)
	if _stage != EntityState.stage_for(_power, 0):
		var center := Vector2(size.x - 47.0, 10.0)
		draw_colored_polygon(PackedVector2Array([center + Vector2.UP * 3.0, center + Vector2.RIGHT * 3.0,
			center + Vector2.DOWN * 3.0, center + Vector2.LEFT * 3.0]), EDGE)

	var teeth := clampi(floori(width / 3.0), 12, 76)
	var pitch := width / float(teeth)
	var active := float(maxi(_attention, 0)) * float(teeth) / 100.0
	for i in teeth:
		var coverage := clampf(active - float(i), 0.0, 1.0)
		var height := 3.0 + float((i * 7 + floori(float(i) / 3.0)) % 4)
		height += maxf(0.0, 1.0 - absf(active - float(i) - 1.0) / 6.0) * _pulse * 4.0
		var color := SHALE.lerp(ATTENTION, coverage * (0.5 if _paused else 1.0))
		var tooth := Rect2(left + float(i) * pitch, second + 28.0 - height, maxf(1.0, pitch - 1.0), height)
		draw_rect(tooth, color.darkened(0.27))
		draw_rect(Rect2(tooth.position, Vector2(1.0, height)), color)


func _draw_plate(a: Vector2, b: Vector2, c: Vector2, d: Vector2, top: Color, bottom: Color) -> void:
	draw_polygon(PackedVector2Array([a, b, c, d]), PackedColorArray([top, top, bottom, bottom]))
	var span := minf(b.x - a.x, c.x - d.x)
	if span < 6.0:
		return
	for i in range(4, floori(span) - 2, 7):
		var x := a.x + float(i)
		var y := a.y + float(i % 3) + 2.0
		draw_line(Vector2(x, y), Vector2(x - 2.0, y + 2.0), top.lightened(0.19), 1.0)


func _draw_readout(y: float, left: float, label: String, value: String, color: Color) -> void:
	var font := get_theme_default_font()
	draw_string(font, Vector2(left, y + 15.0), label, HORIZONTAL_ALIGNMENT_LEFT, size.x - left - 52.0, 15, TEXT)
	draw_string(font, Vector2(size.x - 43.0, y + 16.0), value, HORIZONTAL_ALIGNMENT_RIGHT, 35.0, 18, color)


func _draw_power_icon(center: Vector2) -> void:
	for x in [-5.0, 0.0, 5.0]:
		var origin := center + Vector2(x, 0.0)
		draw_colored_polygon(PackedVector2Array([origin + Vector2(-3, -8), origin + Vector2(2, -3),
			origin + Vector2(2, 3), origin + Vector2(-3, 8), origin + Vector2.ZERO]), TEXT)
	draw_polyline(PackedVector2Array([center + Vector2(-11, 2), center + Vector2(-6, 0),
		center + Vector2(-2, 2), center + Vector2(3, 0), center + Vector2(10, 2)]), TEXT, 1.0, true)


func _draw_wave_icon(center: Vector2) -> void:
	for i in 9:
		var height := 8.0 - absf(float(i - 4)) * 1.65
		var x := center.x - 10.0 + float(i) * 2.5
		var color := ATTENTION if _attention >= 0 and not _paused else ATTENTION.darkened(0.45)
		draw_rect(Rect2(x, center.y - height, 1.25, height * 2.0), color)
