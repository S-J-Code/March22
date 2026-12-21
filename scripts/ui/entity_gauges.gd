class_name EntityGauges extends Control

const BACKGROUND := Color("#101419")
const TEXT := Color("#F3EEE2")
const SHALE := Color("#32343D")
const POWER := Color("#8C283F")
const EDGE := Color("#FF857A")
const ATTENTION := Color("#F2B85E")
const ROW: float = 25.0

var _power: int = 0
var _stage: int = 0
var _attention: int = -1
var _paused: bool = false
var _shown_power: float = 0.0
var _power_tween: Tween
var _background_style := StyleBoxFlat.new()


func _ready() -> void:
	custom_minimum_size.y = ROW * 2.0 + 1.0
	mouse_filter = Control.MOUSE_FILTER_PASS
	_background_style.bg_color = BACKGROUND
	_background_style.set_corner_radius_all(3)
	GameDB.locale_changed.connect(func(_locale: String) -> void:
		_update_tooltip()
		queue_redraw()
	)


func update_values(power: int, stage: int, attention: int, paused: bool, animate: bool) -> void:
	if _power != power or (not animate and _shown_power != float(power)):
		if _power_tween != null:
			_power_tween.kill()
		if animate and is_visible_in_tree() and DisplayServer.get_name() != "headless":
			_power_tween = create_tween()
			_power_tween.tween_method(_show_power, _shown_power, float(power), 0.6)
		else:
			_shown_power = float(power)
	_power = power
	_stage = stage
	_attention = attention
	_paused = paused
	_update_tooltip()
	queue_redraw()


func _show_power(value: float) -> void:
	_shown_power = value
	queue_redraw()


func set_suffocating(active: bool) -> void:
	if _power_tween == null or not _power_tween.is_valid():
		return
	if active:
		_power_tween.pause()
	elif not _power_tween.is_running():
		_power_tween.play()


func _update_tooltip() -> void:
	var stage_name := GameDB.t("ENTITY_STAGE_%d" % _stage)
	tooltip_text = "%s · %s %d" % [stage_name, GameDB.t("ENTITY_POWER"), _power]
	if _stage > 0:
		var step := int(GameDB.entity_db.get("stage_step", 20))
		var threshold := _stage * step - int(GameDB.entity_db.get("stage_hysteresis", 3))
		tooltip_text += "\n" + (GameDB.t("ENTITY_STAGE_FALL") % [GameDB.t("ENTITY_STAGE_%d" % (_stage - 1)), threshold])
	if _attention >= 0:
		tooltip_text += "\n%s %d" % [GameDB.t("ENTITY_ATTENTION"), _attention]
		if _paused:
			tooltip_text += " · " + GameDB.t("ENTITY_PAUSED")
	if Net.mode != Net.MODE_OFFLINE:
		tooltip_text += "\n" + GameDB.t("ENTITY_SHARED")


func _draw() -> void:
	var width := size.x
	var font := get_theme_default_font()
	var power_label := GameDB.t("ENTITY_POWER")
	if _stage != EntityState.stage_for(_power, 0):
		power_label += "  ◆%d" % _stage
	var attention_label := GameDB.t("ENTITY_ATTENTION")
	if _paused:
		attention_label += " · " + GameDB.t("ENTITY_PAUSED")
	_draw_row(font, width, 0.0, power_label, str(_power))
	_draw_row(font, width, ROW + 1.0, attention_label, str(_attention) if _attention >= 0 else "—")

	var bar_width := width - 16.0
	var plate := bar_width / 5.0
	for i in 5:
		var x := 8.0 + plate * i
		var fill := clampf(_shown_power / 20.0 - i, 0.0, 1.0)
		draw_rect(Rect2(x, 17.0, plate - 2.0, 5.0), SHALE)
		if fill > 0.0:
			draw_rect(Rect2(x, 17.0, (plate - 2.0) * fill, 5.0), POWER)
			draw_line(Vector2(x, 17.0), Vector2(x + (plate - 2.0) * fill, 17.0), EDGE)
		if i > 0:
			draw_line(Vector2(x - 3.0, 21.0), Vector2(x, 17.0), TEXT.darkened(0.36))
	for i in 25:
		var x := 8.0 + bar_width * i / 25.0
		var height := 4.0 + float(i % 4)
		var covered := clampf(float(_attention) / 4.0 - i, 0.0, 1.0)
		var color := SHALE.lerp(ATTENTION, covered * (0.6 if _paused else 1.0))
		draw_rect(Rect2(x, ROW + 23.0 - height, maxf(1.0, bar_width / 25.0 - 2.0), height), color)


func _draw_row(font: Font, width: float, y: float, label: String, value: String) -> void:
	draw_style_box(_background_style, Rect2(0.0, y, width, ROW))
	draw_string(font, Vector2(8.0, y + 13.0), label, HORIZONTAL_ALIGNMENT_LEFT, width - 55.0, 12, TEXT)
	draw_string(font, Vector2(width - 43.0, y + 13.0), value, HORIZONTAL_ALIGNMENT_RIGHT, 35.0, 12, TEXT)
