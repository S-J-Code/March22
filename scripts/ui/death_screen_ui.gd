class_name DeathScreenUI extends Control
# Верхнее предупреждение об удушье (15 сек) + лавкрафтовский экран смерти «Сделка с Бездной».

signal respawn_requested()
signal main_menu_requested()

# ── Верхний таймер удушья ──
var _warn_wrap: MarginContainer
var _warn_panel: PanelContainer
var _warn_style: StyleBoxFlat
var _warn_title: Label
var _warn_timer_lbl: Label
var _warn_sub: Label
var _warn_bar: ProgressBar
var _warn_active: bool = false
var _warn_pulse: float = 0.0

# ── Экран смерти ──
var _death_overlay: ColorRect
var _death_card: PanelContainer
var _death_note_lbl: Label
var _spectator_hint: Label
var _spectator_exit_btn: Button
var _respawn_btn: Button
var _menu_btn: Button
var _death_shown: bool = false
var _fade_tween: Tween = null


func _init() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	process_mode = Node.PROCESS_MODE_ALWAYS
	UITheme.apply_to(self)

	_build_suffocation_banner()
	_build_death_overlay()


func _build_suffocation_banner() -> void:
	_warn_wrap = MarginContainer.new()
	_warn_wrap.set_anchors_preset(Control.PRESET_TOP_WIDE)
	_warn_wrap.offset_top = 18.0
	_warn_wrap.offset_bottom = 138.0
	_warn_wrap.add_theme_constant_override("margin_left", 24)
	_warn_wrap.add_theme_constant_override("margin_right", 24)
	_warn_wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_warn_wrap.visible = false
	add_child(_warn_wrap)

	var center := CenterContainer.new()
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_warn_wrap.add_child(center)

	_warn_panel = PanelContainer.new()
	_warn_panel.custom_minimum_size = Vector2(540, 0)
	_warn_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_warn_style = UITheme.make_box(
		Color(0.22, 0.075, 0.01, 0.96),
		Color(1.0, 0.48, 0.05, 1.0),
		2, 8, 22, 12
	)
	_warn_panel.add_theme_stylebox_override("panel", _warn_style)
	center.add_child(_warn_panel)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 4)
	vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_warn_panel.add_child(vb)

	_warn_title = Label.new()
	_warn_title.text = "⚠  КИСЛОРОД ИСЧЕРПАН — УДУШЬЕ  ⚠"
	_warn_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_warn_title.add_theme_font_size_override("font_size", 18)
	_warn_title.modulate = Color(1.0, 0.65, 0.16)
	vb.add_child(_warn_title)

	_warn_timer_lbl = Label.new()
	_warn_timer_lbl.text = "15.0 с"
	_warn_timer_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_warn_timer_lbl.add_theme_font_size_override("font_size", 32)
	_warn_timer_lbl.modulate = Color(1.0, 0.92, 0.86)
	vb.add_child(_warn_timer_lbl)

	_warn_bar = ProgressBar.new()
	_warn_bar.show_percentage = false
	_warn_bar.custom_minimum_size = Vector2(0, 8)
	_warn_bar.max_value = 15.0
	_warn_bar.value = 15.0
	var bar_bg := UITheme.make_box(Color(0.05, 0.02, 0.025, 0.95), Color(0.45, 0.14, 0.14, 0.8), 1, 3, 0, 0)
	var bar_fill := UITheme.make_box(Color(0.92, 0.22, 0.18, 1.0), Color(0.92, 0.22, 0.18, 0.0), 0, 3, 0, 0)
	_warn_bar.add_theme_stylebox_override("background", bar_bg)
	_warn_bar.add_theme_stylebox_override("fill", bar_fill)
	vb.add_child(_warn_bar)

	_warn_sub = Label.new()
	_warn_sub.text = "Срочно замените баллон O₂ (инвентарь [Tab] или слот на панели)"
	_warn_sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_warn_sub.add_theme_font_size_override("font_size", 13)
	_warn_sub.modulate = Color(0.86, 0.72, 0.68)
	vb.add_child(_warn_sub)


func _build_death_overlay() -> void:
	_death_overlay = ColorRect.new()
	_death_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_death_overlay.color = Color(0.015, 0.02, 0.028, 0.88)
	_death_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	_death_overlay.visible = false
	add_child(_death_overlay)

	_spectator_hint = Label.new()
	_spectator_hint.set_anchors_preset(Control.PRESET_TOP_WIDE)
	_spectator_hint.offset_top = 24.0
	_spectator_hint.offset_bottom = 72.0
	_spectator_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_spectator_hint.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_spectator_hint.text = "НАБЛЮДЕНИЕ · ждём возвращения отряда на базу"
	_spectator_hint.add_theme_font_size_override("font_size", 20)
	_spectator_hint.modulate = Color(0.82, 0.92, 0.82, 0.95)
	_spectator_hint.visible = false
	_spectator_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_spectator_hint)

	_spectator_exit_btn = Button.new()
	_spectator_exit_btn.text = "Выйти в меню"
	_spectator_exit_btn.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_spectator_exit_btn.offset_left = -100.0
	_spectator_exit_btn.offset_right = 100.0
	_spectator_exit_btn.offset_top = -72.0
	_spectator_exit_btn.offset_bottom = -24.0
	_spectator_exit_btn.visible = false
	_spectator_exit_btn.pressed.connect(func(): main_menu_requested.emit())
	add_child(_spectator_exit_btn)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	_death_overlay.add_child(center)

	# Внешняя рамка в духе древнего алтаря
	var outer := PanelContainer.new()
	outer.custom_minimum_size = Vector2(600, 0)
	var outer_style := UITheme.make_box(
		Color(0.04, 0.048, 0.055, 0.96),
		Color(0.42, 0.56, 0.44, 0.55),
		1, 10, 6, 6
	)
	outer.add_theme_stylebox_override("panel", outer_style)
	center.add_child(outer)

	_death_card = PanelContainer.new()
	var card_style := UITheme.make_box(
		Color(0.045, 0.052, 0.062, 0.98),
		Color(0.68, 0.24, 0.22, 0.85),
		2, 8, 36, 30
	)
	_death_card.add_theme_stylebox_override("panel", card_style)
	outer.add_child(_death_card)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 14)
	_death_card.add_child(vb)

	var rune_top := Label.new()
	rune_top.text = "──  ❖  ──"
	rune_top.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	rune_top.add_theme_font_size_override("font_size", 16)
	rune_top.modulate = Color(0.46, 0.72, 0.52, 0.85)
	vb.add_child(rune_top)

	var title := Label.new()
	title.text = "СДЕЛКА С БЕЗДНОЙ"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 32)
	title.modulate = Color(0.92, 0.30, 0.26)
	vb.add_child(title)

	var body := Label.new()
	body.text = "Древнее божество не позволит тебе сгинуть так просто — ты проснёшься на поверхности.\n\nПлата за возвращение уже взята: твоя плоть и снаряжение внизу отныне служат Ему."
	body.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_theme_font_size_override("font_size", 17)
	body.modulate = Color(0.88, 0.90, 0.86)
	vb.add_child(body)

	_death_note_lbl = Label.new()
	_death_note_lbl.text = ""
	_death_note_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_death_note_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_death_note_lbl.add_theme_font_size_override("font_size", 13)
	_death_note_lbl.modulate = Color(0.55, 0.76, 0.58, 0.90)
	vb.add_child(_death_note_lbl)

	var rune_bot := Label.new()
	rune_bot.text = "────────────────────────"
	rune_bot.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	rune_bot.modulate = Color(0.45, 0.24, 0.24, 0.65)
	vb.add_child(rune_bot)

	var btn_row := HBoxContainer.new()
	btn_row.add_theme_constant_override("separation", 16)
	btn_row.alignment = BoxContainer.ALIGNMENT_CENTER
	vb.add_child(btn_row)

	_respawn_btn = Button.new()
	_respawn_btn.text = "Возродиться на поверхности"
	_respawn_btn.custom_minimum_size = Vector2(240, 44)
	_respawn_btn.focus_mode = Control.FOCUS_NONE
	_respawn_btn.add_theme_font_size_override("font_size", 15)
	_respawn_btn.add_theme_stylebox_override("normal", UITheme.make_box(Color(0.22, 0.08, 0.09, 0.98), Color(0.78, 0.28, 0.25, 0.95), 2, 6, 14, 8))
	_respawn_btn.add_theme_stylebox_override("hover", UITheme.make_box(Color(0.32, 0.11, 0.12, 0.98), Color(0.95, 0.42, 0.34, 1.0), 2, 6, 14, 8))
	_respawn_btn.add_theme_stylebox_override("pressed", UITheme.make_box(Color(0.16, 0.06, 0.07, 0.98), Color(0.95, 0.42, 0.34, 1.0), 2, 6, 14, 8))
	_respawn_btn.pressed.connect(func(): respawn_requested.emit())
	btn_row.add_child(_respawn_btn)

	_menu_btn = Button.new()
	_menu_btn.text = "Выйти в меню"
	_menu_btn.custom_minimum_size = Vector2(180, 44)
	_menu_btn.focus_mode = Control.FOCUS_NONE
	_menu_btn.add_theme_font_size_override("font_size", 15)
	_menu_btn.add_theme_stylebox_override("normal", UITheme.make_box(Color(0.10, 0.12, 0.15, 0.95), Color(0.34, 0.40, 0.48, 0.85), 1, 6, 14, 8))
	_menu_btn.add_theme_stylebox_override("hover", UITheme.make_box(Color(0.15, 0.18, 0.22, 0.98), Color(0.55, 0.64, 0.74, 0.95), 1, 6, 14, 8))
	_menu_btn.pressed.connect(func(): main_menu_requested.emit())
	btn_row.add_child(_menu_btn)


func _process(delta: float) -> void:
	if _warn_active and _warn_wrap.visible:
		_warn_pulse += delta * 6.5
		var p: float = 0.5 + 0.5 * sin(_warn_pulse)
		_warn_style.border_color = Color(1.0, 0.42 + p * 0.18, 0.03, 0.85 + p * 0.15)
		_warn_title.modulate = Color(1.0, 0.55 + p * 0.20, 0.12)


func update_suffocation(active: bool, time_left: float, total: float) -> void:
	if _death_shown:
		_warn_active = false
		_warn_wrap.visible = false
		return
	_warn_active = active
	_warn_wrap.visible = active
	if active:
		_warn_timer_lbl.text = "%.1f с" % maxf(time_left, 0.0)
		_warn_bar.max_value = maxf(total, 0.1)
		_warn_bar.value = clampf(time_left, 0.0, total)
		move_to_front()


func show_death(mine_level: int, spectator: bool = false, losses: String = "") -> void:
	_death_shown = true
	_spectator_exit_btn.visible = spectator
	_spectator_exit_btn.disabled = true
	_warn_active = false
	_warn_wrap.visible = false

	if spectator:
		_death_note_lbl.text = "Ты остаёшься у своего тела-зомби и наблюдаешь за отрядом. Возвращение к игре — только после выхода команды на базу."
		_death_card.visible = false
		_death_overlay.color = Color(0.015, 0.02, 0.028, 0.12)
		_spectator_hint.text = GameDB.t("TAL_WATCH") + "\n" + losses
		_spectator_hint.visible = true
		_respawn_btn.visible = false
		_menu_btn.visible = false
	else:
		_death_card.visible = true
		_death_overlay.color = Color(0.015, 0.02, 0.028, 0.88)
		_spectator_hint.visible = false
		_respawn_btn.visible = true
		_menu_btn.visible = true
		_death_note_lbl.text = losses
		if mine_level > 0:
			_death_note_lbl.text += "\n" + GameDB.t("TAL_CORPSE") % mine_level

	_death_overlay.visible = true
	_death_overlay.modulate.a = 0.0
	_respawn_btn.disabled = true
	_menu_btn.disabled = true
	move_to_front()

	if _fade_tween and _fade_tween.is_valid():
		_fade_tween.kill()
	_fade_tween = create_tween()
	# Небольшая пауза, чтобы игрок увидел падение персонажа и отступление монстров
	_fade_tween.tween_interval(1.0)
	_fade_tween.tween_property(_death_overlay, "modulate:a", 1.0, 0.95).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	_fade_tween.tween_callback(func():
		if not spectator:
			_respawn_btn.disabled = false
			_menu_btn.disabled = false
	)


func hide_all() -> void:
	_death_shown = false
	_warn_active = false
	_warn_wrap.visible = false
	_spectator_hint.visible = false
	_spectator_exit_btn.visible = false
	_death_card.visible = true
	_death_overlay.color = Color(0.015, 0.02, 0.028, 0.88)
	_death_overlay.visible = false
	if _fade_tween and _fade_tween.is_valid():
		_fade_tween.kill()


func is_death_shown() -> bool:
	return _death_shown


func allow_spectator_exit() -> void:
	if _death_shown and _spectator_exit_btn.visible:
		_spectator_exit_btn.disabled = false
