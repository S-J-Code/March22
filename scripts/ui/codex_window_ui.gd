class_name CodexWindowUI extends PanelContainer
# База знаний: справочник по всем 9 рудам и 5 подземным уровням.

var _tabs: TabContainer

signal closed()


func _init() -> void:
	visible = false
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP

	var backdrop := StyleBoxFlat.new()
	backdrop.bg_color = Color(0.03, 0.04, 0.06, 0.88)
	add_theme_stylebox_override("panel", backdrop)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)

	var frame := PanelContainer.new()
	frame.custom_minimum_size = Vector2(680, 500)
	var st := StyleBoxFlat.new()
	st.bg_color = Color(0.08, 0.10, 0.14, 0.98)
	st.border_color = Color(0.38, 0.62, 0.82, 0.95)
	st.set_border_width_all(2)
	st.set_corner_radius_all(8)
	st.set_content_margin_all(16)
	frame.add_theme_stylebox_override("panel", st)
	center.add_child(frame)

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 10)
	frame.add_child(root)

	var top := HBoxContainer.new()
	root.add_child(top)

	var title := Label.new()
	title.text = "БАЗА ЗНАНИЙ — СПРАВОЧНИК ШАХТЁРА"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.add_theme_font_size_override("font_size", 17)
	top.add_child(title)

	var close_btn := Button.new()
	close_btn.text = "Закрыть (Esc)"
	close_btn.focus_mode = Control.FOCUS_NONE
	close_btn.pressed.connect(close_codex)
	top.add_child(close_btn)

	_tabs = TabContainer.new()
	_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(_tabs)

	_tabs.add_child(_build_ores_tab())
	_tabs.add_child(_build_biomes_tab())
	_tabs.add_child(_build_vehicle_tab())


func _build_ores_tab() -> Control:
	var scroll := ScrollContainer.new()
	scroll.name = "Руды (9 видов)"
	var vbox := VBoxContainer.new()
	vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vbox.add_theme_constant_override("separation", 8)
	scroll.add_child(vbox)

	var entries: Array[Dictionary] = [
		{"mat": ChunkData.MaterialType.ORE_LUMIT, "where": "Все уровни (-1..-5), все кольца", "role": "Сквозная. Топливо для зарядника аккумуляторов, генератора базы, файеров и инъекторов."},
		{"mat": ChunkData.MaterialType.ORE_VYAZNIK, "where": "Все уровни (-1..-5), все кольца", "role": "Сквозная. Крафт заплаток костюма, коагулянта, файеров, фильтров O2 и динамита."},
		{"mat": ChunkData.MaterialType.ORE_AURIT, "where": "Все уровни (-1..-5), чаще в среднем и дальнем кольцах", "role": "Сквозная («руда жадности»). Дорогие апгрейды базы, снаряжения и оружия."},
		{"mat": ChunkData.MaterialType.ORE_KORIT, "where": "Уровень -1 (Сырые катакомбы)", "role": "Тир -1. Базовый металл для ремонта костюма, запасных канистр и первых апгрейдов."},
		{"mat": ChunkData.MaterialType.ORE_VALF, "where": "Уровень -2 (Грибной разлом) и дальнее кольцо -1", "role": "Тир -2. Укрепление скафандра, улучшение дезинтегратора и пробитие бур-лифта."},
		{"mat": ChunkData.MaterialType.ORE_PIROKLAST, "where": "Уровень -3 (Магматическая кора) и дальнее кольцо -2", "role": "Тир -3. Термостойкая броня, апгрейд лазера и оборудования для глубины."},
		{"mat": ChunkData.MaterialType.ORE_KRIOLIT, "where": "Уровень -4 (Кристальная бездна) и дальнее кольцо -3", "role": "Тир -4. Резонансные модули, продвинутые батареи и пробитие к Ядру."},
		{"mat": ChunkData.MaterialType.ORE_NEKRIT, "where": "Уровень -5 (Ядро Сущности) и дальнее кольцо -4", "role": "Тир -5. Топовое снаряжение для боя с Аватаром Сущности."},
		{"mat": ChunkData.MaterialType.ORE_SINGULIT, "where": "Дальние кольца -4 и -5 (64+ м от лифта)", "role": "Эндгейм. Ключи Разлома и усиление легендарных артефактов."},
	]

	for e in entries:
		var def: Dictionary = OreCatalog.ORE_DEFS.get(e["mat"], {})
		var ore_color: Color = def.get("color", Color.WHITE)
		var card := PanelContainer.new()
		var cst := StyleBoxFlat.new()
		cst.bg_color = Color(0.11, 0.13, 0.18, 0.95)
		cst.border_color = Color(ore_color.r, ore_color.g, ore_color.b, 0.7)
		cst.border_width_left = 4
		cst.set_corner_radius_all(4)
		cst.set_content_margin_all(8)
		card.add_theme_stylebox_override("panel", cst)

		var cv := VBoxContainer.new()
		cv.add_theme_constant_override("separation", 3)
		card.add_child(cv)

		var head := Label.new()
		head.text = "%s [%s]" % [str(def.get("name", "Руда")), str(def.get("short", "ORE"))]
		head.modulate = ore_color.lightened(0.25)
		head.add_theme_font_size_override("font_size", 14)
		cv.add_child(head)

		var loc := Label.new()
		loc.text = "Где искать: %s" % e["where"]
		loc.add_theme_font_size_override("font_size", 12)
		loc.modulate = Color(0.75, 0.85, 0.95)
		cv.add_child(loc)

		var use_lbl := Label.new()
		use_lbl.text = "Применение: %s" % e["role"]
		use_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		use_lbl.add_theme_font_size_override("font_size", 12)
		cv.add_child(use_lbl)

		vbox.add_child(card)
	return scroll


func _build_biomes_tab() -> Control:
	var scroll := ScrollContainer.new()
	scroll.name = "Уровни и кольца"
	var vbox := VBoxContainer.new()
	vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vbox.add_theme_constant_override("separation", 8)
	scroll.add_child(vbox)

	var text := Label.new()
	text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	text.add_theme_font_size_override("font_size", 13)
	text.text = """5 ПОДЗЕМНЫХ УРОВНЕЙ:
• Уровень -1 (Сырые катакомбы): мягкий камень, редкие карманы воды, лавы нет. Тировая руда: Корит.
• Уровень -2 (Грибной разлом): воды больше, споры и заражение, лавы нет. Тировая руда: Вальф.
• Уровень -3 (Магматическая кора): много воды + появляется редкая лава (Вода + Лава = Базальт). Тировая руда: Пирокласт.
• Уровень -4 (Кристальная бездна): хрупкие породы, аномалии, лава и вода. Тировая руда: Криолит (+ Сингулит вдали).
• Уровень -5 (Ядро Сущности): рубцовая порода, частая лава, элитные враги. Тировая руда: Некрит (+ Сингулит).

РАДИАЛЬНЫЕ КОЛЬЦА (от площадки бур-лифта):
• Ближнее (0–28 м): адаптация, сквозные руды, меньше опасностей.
• Среднее (28–64 м): крупные жилы, подземные реки, больше Аурита.
• Дальнее (64+ м): максимальная награда, жилы СЛЕДУЮЩЕГО тира и Сингулит."""
	vbox.add_child(text)
	return scroll


func _build_vehicle_tab() -> Control:
	var scroll := ScrollContainer.new()
	scroll.name = "Вездеход предшественников"
	var vbox := VBoxContainer.new()
	vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vbox.add_theme_constant_override("separation", 8)
	scroll.add_child(vbox)

	var intro := Label.new()
	intro.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	intro.add_theme_font_size_override("font_size", 13)
	intro.text = """СБОРКА ВЕЗДЕХОДА:
Экспедиции диггеров-предшественников спускались на Покров не пешком. Капсулы легли кольцом вокруг кратера (55–165 м), и у обломков ещё можно найти всё, что нужно машине.

КОМПЛЕКТ ДЕТАЛЕЙ (ищите у обломков капсул):
• Блок шасси — основание и крепления рамы.
• Гусеницы — ходовая часть и натяжные ролики.
• Реактор — питание двигателя и бура.
• Бур-голова «Якорь» — передний бур для прохода через Рубец.

ЛОГИ: у каждой капсулы есть записи предшественников — про Дыхание спор, Рубцы и Резонанс. Прочитанные логи и поднятые детали сохраняются: они не появятся повторно.

ДОРОГА: за безопасный радиус (120 м) Покров начинается всерьёз — хрустальные шпили, Провал Сущности, споровые облака, корневища, костяные арки и магнитные поля. Ветер, O₂ и батарея — ваши главные ресурсы."""
	vbox.add_child(intro)

	vbox.add_child(_vehicle_card("Блок шасси вездехода", "У обломков ближнего кольца. 8 кг — берите с учётом рюкзака."))
	vbox.add_child(_vehicle_card("Гусеницы вездехода", "У дальней капсулы на террасе. Обгоревшая лента, звенья переклёпываются."))
	vbox.add_child(_vehicle_card("Реактор вездехода", "Гудит и притягивает Резонанс. Сущность чувствует железо издалека."))
	vbox.add_child(_vehicle_card("Бур-голова «Якорь»", "Самый тяжёлый узел. Пробивает породу лучше любого ручного бура."))
	return scroll


func _vehicle_card(title: String, body: String) -> Control:
	var card := PanelContainer.new()
	var st := StyleBoxFlat.new()
	st.bg_color = Color(0.11, 0.13, 0.18, 0.95)
	st.border_color = Color(0.62, 0.52, 0.30, 0.7)
	st.border_width_left = 4
	st.set_corner_radius_all(4)
	st.set_content_margin_all(8)
	card.add_theme_stylebox_override("panel", st)

	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 3)
	card.add_child(v)

	var head := Label.new()
	head.text = title
	head.modulate = Color(1.0, 0.82, 0.45)
	head.add_theme_font_size_override("font_size", 14)
	v.add_child(head)

	var lbl := Label.new()
	lbl.text = body
	lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	lbl.add_theme_font_size_override("font_size", 12)
	v.add_child(lbl)
	return card


func open_codex() -> void:
	visible = true
	move_to_front()


func close_codex() -> void:
	visible = false
	closed.emit()
