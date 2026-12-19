class_name SaveMenuUI extends PanelContainer
# Главное меню: 3 карточки экспедиций со статусом слота, сидом и глубиной.

var save_manager: SaveManager
var _selected_slot: String = "slot_1"
var _cards: Dictionary = {}  # slot_id -> PanelContainer
var _continue_btn: Button
var _new_btn: Button
var _delete_btn: Button
var _detail_lbl: Label
var _main_actions: VBoxContainer
var _slot_shell: PanelContainer
var _network_shell: PanelContainer
var _ip_input: LineEdit
var _title_label: Label
var _subtitle_label: Label
var _back_btn: Button
var _mode: String = "main"
var _notice: Label
const MAIN_BUTTON_KEYS: Dictionary = {
	"НОВАЯ ИГРА": ["UI_NEW_GAME", "UI_NEW_HINT"],
	"ЗАГРУЗИТЬ ИГРУ": ["UI_LOAD_GAME", "UI_LOAD_HINT"],
	"ИГРАТЬ С ДРУГОМ": ["UI_MULTIPLAYER", "UI_MULTI_HINT"],
	"НАСТРОЙКИ": ["UI_SETTINGS", "UI_SETTINGS_HINT"],
	"ВЫХОД": ["UI_EXIT", "UI_EXIT_HINT"],
}
signal settings_requested()
signal multiplayer_requested()
signal network_host_requested()
signal network_join_requested(address: String)
signal network_start_requested()

signal start_new_game_requested(slot: String)
signal load_game_requested(slot: String)
signal network_load_requested(slot: String)


func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP

	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.018, 0.024, 0.038, 0.99)
	add_theme_stylebox_override("panel", bg)

	# Атмосферный процедурный фон: глубокая шахта, слои скал и тёплая лампа.
	var art := Control.new()
	art.name = "Backdrop"
	art.set_anchors_preset(Control.PRESET_FULL_RECT)
	art.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(art)
	art.draw.connect(func():
		var s := art.size
		# Холодный градиент глубины несколькими крупными слоями.
		art.draw_rect(Rect2(Vector2.ZERO, s), Color(0.012, 0.018, 0.030))
		art.draw_rect(Rect2(Vector2(0, s.y * 0.40), Vector2(s.x, s.y * 0.60)), Color(0.025, 0.035, 0.050))
		# Далёкие стены пещеры.
		var far_wall := PackedVector2Array([
			Vector2(0, s.y * 0.57), Vector2(s.x * 0.08, s.y * 0.42), Vector2(s.x * 0.17, s.y * 0.48),
			Vector2(s.x * 0.28, s.y * 0.31), Vector2(s.x * 0.38, s.y * 0.47), Vector2(s.x * 0.51, s.y * 0.36),
			Vector2(s.x * 0.63, s.y * 0.49), Vector2(s.x * 0.77, s.y * 0.30), Vector2(s.x * 0.89, s.y * 0.45),
			Vector2(s.x, s.y * 0.34), Vector2(s.x, s.y * 0.74), Vector2(0, s.y * 0.76)])
		art.draw_colored_polygon(far_wall, Color(0.045, 0.060, 0.078))
		# Передние скальные выступы и уступы.
		var left_rock := PackedVector2Array([Vector2(0, s.y * 0.70), Vector2(s.x * 0.10, s.y * 0.54), Vector2(s.x * 0.20, s.y * 0.65), Vector2(s.x * 0.31, s.y * 0.52), Vector2(s.x * 0.42, s.y * 0.73), Vector2(s.x * 0.34, s.y), Vector2(0, s.y)])
		art.draw_colored_polygon(left_rock, Color(0.030, 0.044, 0.060))
		var right_rock := PackedVector2Array([Vector2(s.x * 0.67, s.y * 0.72), Vector2(s.x * 0.79, s.y * 0.52), Vector2(s.x * 0.88, s.y * 0.62), Vector2(s.x, s.y * 0.47), Vector2(s.x, s.y), Vector2(s.x * 0.72, s.y)])
		art.draw_colored_polygon(right_rock, Color(0.025, 0.038, 0.053))
		# Неровные трещины и тонкие холодные контуры скал.
		for i in range(8):
			var x := s.x * (0.04 + float(i) * 0.13)
			art.draw_line(Vector2(x, s.y * 0.70), Vector2(x + s.x * 0.035, s.y * 0.63), Color(0.12, 0.16, 0.19, 0.35), 1.0)
		# Тёплый световой ореол вокруг подвесной лампы справа.
		var lamp_pos := Vector2(s.x * 0.84, s.y * 0.27)
		for radius in [100.0, 72.0, 48.0, 26.0]:
			art.draw_circle(lamp_pos + Vector2(0, 28), radius, Color(0.72, 0.42, 0.15, 0.025))
		art.draw_line(lamp_pos + Vector2(0, -s.y * 0.10), lamp_pos + Vector2(0, -5), Color(0.22, 0.25, 0.27), 2.0)
		art.draw_rect(Rect2(lamp_pos + Vector2(-7, -5), Vector2(14, 24)), Color(0.16, 0.13, 0.09))
		art.draw_rect(Rect2(lamp_pos + Vector2(-5, 0), Vector2(10, 15)), Color(0.95, 0.63, 0.25))
		art.draw_circle(lamp_pos + Vector2(0, 9), 20, Color(0.95, 0.62, 0.25, 0.10))
	)
	art.queue_redraw()

	var tint := ColorRect.new()
	tint.color = Color(0.008, 0.012, 0.022, 0.48)
	tint.set_anchors_preset(Control.PRESET_FULL_RECT)
	tint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(tint)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)

	var shell := PanelContainer.new()
	shell.name = "MenuShell"
	shell.custom_minimum_size = Vector2(700, 0)
	var shell_st := StyleBoxFlat.new()
	shell_st.bg_color = Color(0.035, 0.052, 0.072, 0.96)
	shell_st.border_color = Color(0.58, 0.43, 0.20, 0.8)
	shell_st.set_border_width_all(1)
	shell_st.set_corner_radius_all(8)
	shell_st.set_content_margin_all(34)
	shell.add_theme_stylebox_override("panel", shell_st)
	center.add_child(shell)

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 13)
	shell.add_child(root)

	var eyebrow := Label.new()
	eyebrow.text = "M A R C H  /  E X P E D I T I O N   P R O T O C O L"
	eyebrow.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	eyebrow.add_theme_font_size_override("font_size", 10)
	eyebrow.modulate = Color(0.56, 0.68, 0.72)
	root.add_child(eyebrow)

	_title_label = Label.new()
	_title_label.text = "MARCH 22"
	_title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title_label.add_theme_font_size_override("font_size", 42)
	_title_label.add_theme_color_override("font_color", Color(0.91, 0.78, 0.49))
	root.add_child(_title_label)

	_subtitle_label = Label.new()
	_subtitle_label.text = "ЭКСПЕДИЦИЯ НАЧИНАЕТСЯ С ТИШИНЫ"
	_subtitle_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_subtitle_label.add_theme_font_size_override("font_size", 11)
	_subtitle_label.modulate = Color(0.60, 0.69, 0.76)
	root.add_child(_subtitle_label)

	var rule := HSeparator.new()
	root.add_child(rule)

	_main_actions = VBoxContainer.new()
	_main_actions.add_theme_constant_override("separation", 9)
	root.add_child(_main_actions)
	_add_main_button("НОВАЯ ИГРА", "Начать новую экспедицию", func(): show_slots("new"))
	_add_main_button("ЗАГРУЗИТЬ ИГРУ", "Продолжить с одного из сохранений", func(): show_slots("load"))
	_add_main_button("ИГРАТЬ С ДРУГОМ", "Совместная экспедиция", show_network_menu)
	_add_main_button("НАСТРОЙКИ", "Качество графики и пресеты", func(): settings_requested.emit())
	_add_main_button("ВЫХОД", "Завершить игру", func(): get_tree().quit(), false)

	_slot_shell = PanelContainer.new()
	_slot_shell.visible = false
	root.add_child(_slot_shell)
	var slot_root := VBoxContainer.new()
	slot_root.add_theme_constant_override("separation", 12)
	_slot_shell.add_child(slot_root)

	var cards_row := HBoxContainer.new()
	cards_row.add_theme_constant_override("separation", 12)
	cards_row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	slot_root.add_child(cards_row)
	for i in range(1, 4):
		var slot_id := "slot_%d" % i
		var card := _make_slot_card(slot_id, i)
		cards_row.add_child(card)
		_cards[slot_id] = card

	_detail_lbl = Label.new()
	_detail_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_detail_lbl.modulate = Color(0.75, 0.82, 0.90)
	_detail_lbl.add_theme_font_size_override("font_size", 12)
	slot_root.add_child(_detail_lbl)

	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 10)
	slot_root.add_child(actions)
	_continue_btn = Button.new()
	_continue_btn.text = "Загрузить"
	_continue_btn.custom_minimum_size = Vector2(0, 42)
	_continue_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_continue_btn.focus_mode = Control.FOCUS_NONE
	_continue_btn.pressed.connect(func():
		if _mode == "network":
			network_load_requested.emit(_selected_slot)
		else:
			load_game_requested.emit(_selected_slot)
	)
	actions.add_child(_continue_btn)

	_new_btn = Button.new()
	_new_btn.text = "Создать"
	_new_btn.custom_minimum_size = Vector2(140, 42)
	_new_btn.focus_mode = Control.FOCUS_NONE
	_new_btn.pressed.connect(func(): start_new_game_requested.emit(_selected_slot))
	actions.add_child(_new_btn)

	_delete_btn = Button.new()
	_delete_btn.text = "Удалить"
	_delete_btn.custom_minimum_size = Vector2(100, 42)
	_delete_btn.focus_mode = Control.FOCUS_NONE
	_delete_btn.pressed.connect(_on_delete_slot)
	actions.add_child(_delete_btn)

	_back_btn = Button.new()
	_back_btn.text = "НАЗАД"
	_back_btn.custom_minimum_size = Vector2(120, 42)
	_back_btn.focus_mode = Control.FOCUS_NONE
	_back_btn.pressed.connect(show_main)
	actions.add_child(_back_btn)

	_network_shell = PanelContainer.new()
	_network_shell.visible = false
	root.add_child(_network_shell)
	var network_root := VBoxContainer.new()
	network_root.add_theme_constant_override("separation", 12)
	_network_shell.add_child(network_root)
	var network_title := Label.new()
	network_title.text = "СОВМЕСТНАЯ ЭКСПЕДИЦИЯ"
	network_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	network_root.add_child(network_title)
	var host_btn := Button.new()
	host_btn.text = "СОЗДАТЬ ИГРУ (HOST)"
	host_btn.custom_minimum_size = Vector2(0, 44)
	host_btn.pressed.connect(func(): network_host_requested.emit())
	network_root.add_child(host_btn)
	_ip_input = LineEdit.new()
	_ip_input.placeholder_text = "IP хоста (например, 127.0.0.1)"
	_ip_input.text = "127.0.0.1"
	network_root.add_child(_ip_input)
	var join_btn := Button.new()
	join_btn.text = "ПОДКЛЮЧИТЬСЯ (JOIN)"
	join_btn.custom_minimum_size = Vector2(0, 44)
	join_btn.pressed.connect(func(): network_join_requested.emit(_ip_input.text.strip_edges()))
	network_root.add_child(join_btn)
	var start_network_btn := Button.new()
	start_network_btn.text = "ВЫБРАТЬ СОХРАНЕНИЕ И НАЧАТЬ"
	start_network_btn.custom_minimum_size = Vector2(0, 44)
	start_network_btn.pressed.connect(func(): network_start_requested.emit())
	network_root.add_child(start_network_btn)
	var network_back := Button.new()
	network_back.text = "НАЗАД"
	network_back.pressed.connect(show_main)
	network_root.add_child(network_back)

	_notice = Label.new()
	_notice.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_notice.add_theme_font_size_override("font_size", 11)
	_notice.modulate = Color(0.88, 0.67, 0.36)
	root.add_child(_notice)


func _add_main_button(caption: String, hint: String, callback: Callable, accent: bool = true) -> void:
	var button := Button.new()
	button.custom_minimum_size = Vector2(0, 48)
	button.focus_mode = Control.FOCUS_NONE
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.text = caption + "     ·     " + hint
	button.set_meta("locale_keys", MAIN_BUTTON_KEYS[caption])
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	var normal := StyleBoxFlat.new()
	normal.bg_color = Color(0.075, 0.098, 0.12, 0.9)
	normal.border_color = Color(0.45, 0.36, 0.22, 0.7) if accent else Color(0.22, 0.28, 0.33, 0.6)
	normal.set_border_width_all(1)
	normal.set_corner_radius_all(4)
	normal.content_margin_left = 18
	var hover := normal.duplicate() as StyleBoxFlat
	hover.bg_color = Color(0.13, 0.16, 0.17, 1.0)
	hover.border_color = Color(0.88, 0.68, 0.32, 0.95)
	button.add_theme_stylebox_override("normal", normal)
	button.add_theme_stylebox_override("hover", hover)
	button.add_theme_stylebox_override("pressed", hover)
	button.add_theme_color_override("font_color", Color(0.90, 0.91, 0.87))
	button.add_theme_color_override("font_hover_color", Color(1.0, 0.83, 0.48))
	button.pressed.connect(callback)
	_main_actions.add_child(button)


func _ready() -> void:
	GameDB.locale_changed.connect(_refresh_language)
	_refresh_language(GameDB.current_locale)


func _refresh_language(_locale: String) -> void:
	for button in _main_actions.get_children():
		var keys: Array = button.get_meta("locale_keys")
		button.text = GameDB.t(str(keys[0])) + "     ·     " + GameDB.t(str(keys[1]))
	if _mode == "main":
		_subtitle_label.text = GameDB.t("UI_MENU_SUBTITLE")


func show_main() -> void:
	_mode = "main"
	_main_actions.visible = true
	_slot_shell.visible = false
	_network_shell.visible = false
	_title_label.text = "MARCH 22"
	_subtitle_label.text = GameDB.t("UI_MENU_SUBTITLE")
	_notice.text = ""


func show_slots(mode: String) -> void:
	_notice.text = ""
	_network_shell.visible = false
	_mode = mode
	_main_actions.visible = false
	_slot_shell.visible = true
	_title_label.text = "ВЫБОР ЭКСПЕДИЦИИ"
	_subtitle_label.text = "ВЫБЕРИТЕ СЛОТ СОХРАНЕНИЯ"
	_new_btn.visible = mode == "new" or mode == "network"
	_continue_btn.visible = mode == "load" or mode == "network"
	if mode == "new":
		_new_btn.text = "Начать заново" if save_manager and save_manager.has_save(_selected_slot) else "Создать"
	elif mode == "network":
		_new_btn.text = "Новая экспедиция HOST"
		_continue_btn.text = "Загрузить сохранение HOST"
	else:
		_continue_btn.text = "Загрузить"
	refresh_slot_info()


func show_network_menu() -> void:
	multiplayer_requested.emit()
	_main_actions.visible = false
	_slot_shell.visible = false
	_network_shell.visible = true
	_title_label.text = "СЕТЕВАЯ ЭКСПЕДИЦИЯ"
	_subtitle_label.text = "HOST СОЗДАЁТ СЕССИЮ · JOIN ПОДКЛЮЧАЕТСЯ"
	_notice.text = ""

func show_network_status(message: String) -> void:
	_main_actions.visible = false
	_slot_shell.visible = false
	_network_shell.visible = true
	_notice.text = message

func _show_notice(message: String) -> void:
	_main_actions.visible = true
	_slot_shell.visible = false
	_network_shell.visible = false
	_title_label.text = "MARCH 22"
	_subtitle_label.text = "ЭКСПЕДИЦИЯ НАЧИНАЕТСЯ С ТИШИНЫ"
	_notice.text = message



func _make_slot_card(slot_id: String, num: int) -> PanelContainer:
	var card := PanelContainer.new()
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.custom_minimum_size = Vector2(200, 210)
	card.mouse_filter = Control.MOUSE_FILTER_STOP
	card.gui_input.connect(func(ev: InputEvent):
		if ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_LEFT:
			_selected_slot = slot_id
			refresh_slot_info()
	)

	var vb := VBoxContainer.new()
	vb.name = "Box"
	vb.add_theme_constant_override("separation", 6)
	card.add_child(vb)

	var h := Label.new()
	h.name = "Header"
	h.text = "ЭКСПЕДИЦИЯ #%d" % num
	h.add_theme_font_size_override("font_size", 15)
	vb.add_child(h)

	var body := Label.new()
	body.name = "Body"
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_font_size_override("font_size", 12)
	vb.add_child(body)

	return card


func get_selected_slot() -> String:
	return _selected_slot


func refresh_slot_info() -> void:
	if save_manager == null or _cards.is_empty():
		return

	for i in range(1, 4):
		var slot_id: String = "slot_%d" % i
		var card: PanelContainer = _cards[slot_id]
		var is_sel: bool = (slot_id == _selected_slot)
		var exists: bool = save_manager.has_save(slot_id)

		var st := StyleBoxFlat.new()
		st.bg_color = Color(0.13, 0.16, 0.22, 0.98) if is_sel else Color(0.09, 0.11, 0.15, 0.95)
		st.border_color = Color(0.95, 0.72, 0.22, 1.0) if is_sel else Color(0.24, 0.30, 0.40, 0.75)
		st.set_border_width_all(2 if is_sel else 1)
		st.set_corner_radius_all(6)
		st.set_content_margin_all(12)
		card.add_theme_stylebox_override("panel", st)

		var body: Label = card.get_node("Box/Body") as Label
		if exists:
			var d: Dictionary = save_manager.get_slot_world(slot_id)
			var mseed: int = int(d.get("master_seed", 0))
			var clvl: int = int(d.get("current_level", 0))
			var max_l: int = int(d.get("max_unlocked_level", 1))
			var created: String = str(d.get("created_at", "")).left(16)
			body.text = "Локация: %s\nМакс. глубина: -%d\nСид: %d\nСоздано: %s" % [
				("База" if clvl == 0 else "Уровень -%d" % clvl), max_l, mseed, created
			]
			body.modulate = Color(0.84, 0.90, 0.96)
		else:
			body.text = "Пустой слот\n\nНажмите «Новая игра», чтобы создать новый подземный мир из 5 уровней."
			body.modulate = Color(0.52, 0.58, 0.66)

	var sel_exists: bool = save_manager.has_save(_selected_slot)
	_continue_btn.disabled = not sel_exists
	_delete_btn.disabled = not sel_exists
	if _mode == "network":
		_new_btn.text = "Перезаписать и начать HOST" if sel_exists else "Новая экспедиция HOST"
	else:
		_new_btn.text = "Перезаписать" if sel_exists else "Новая игра"
	_detail_lbl.text = "Выбран %s (%s)" % [_selected_slot.to_upper(), "есть сохранение" if sel_exists else "свободен"]


func _on_delete_slot() -> void:
	if save_manager == null or not save_manager.has_save(_selected_slot):
		return
	var path: String = save_manager.get_slot_path(_selected_slot)
	for suffix in [".bak", "", ".tmp"]:
		if FileAccess.file_exists(path + suffix):
			var error := DirAccess.remove_absolute(path + suffix)
			if error != OK:
				push_error("Save menu: failed to delete slot (error %d)" % error)
				break
	refresh_slot_info()
