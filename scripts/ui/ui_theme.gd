class_name UITheme extends RefCounted
# Единая чёткая тема интерфейса (читаемый шрифт, контрастные панели, единые акценты).

const COL_BG_DARK: Color = Color(0.065, 0.075, 0.095, 0.96)
const COL_BG_CARD: Color = Color(0.095, 0.110, 0.140, 0.96)
const COL_BG_SLOT: Color = Color(0.130, 0.145, 0.185, 0.96)
const COL_BORDER: Color = Color(0.28, 0.34, 0.44, 0.90)
const COL_ACCENT: Color = Color(0.92, 0.70, 0.22, 1.0)
const COL_TEXT: Color = Color(0.92, 0.94, 0.97, 1.0)
const COL_TEXT_MUTED: Color = Color(0.64, 0.70, 0.79, 1.0)
const COL_GOOD: Color = Color(0.42, 0.86, 0.52, 1.0)
const COL_WARN: Color = Color(0.96, 0.72, 0.22, 1.0)
const COL_DANGER: Color = Color(0.95, 0.32, 0.26, 1.0)

static var _cached_theme: Theme = null


static func get_theme() -> Theme:
	if _cached_theme != null:
		return _cached_theme

	var t := Theme.new()

	var font := SystemFont.new()
	font.font_names = PackedStringArray([
		"Segoe UI", "Inter", "Roboto", "Noto Sans", "Ubuntu", "DejaVu Sans", "sans-serif"
	])
	font.subpixel_positioning = TextServer.SUBPIXEL_POSITIONING_AUTO
	font.hinting = TextServer.HINTING_LIGHT
	font.antialiasing = TextServer.FONT_ANTIALIASING_GRAY

	t.default_font = font
	t.default_font_size = 14

	# Кнопки
	var btn_norm := make_box(Color(0.15, 0.18, 0.24, 0.98), Color(0.34, 0.42, 0.54, 0.9), 1, 5, 10, 6)
	var btn_hover := make_box(Color(0.21, 0.26, 0.34, 0.98), COL_ACCENT, 1, 5, 10, 6)
	var btn_press := make_box(Color(0.11, 0.13, 0.18, 0.98), COL_ACCENT, 1, 5, 10, 6)
	var btn_dis := make_box(Color(0.10, 0.11, 0.14, 0.75), Color(0.22, 0.25, 0.30, 0.5), 1, 5, 10, 6)

	t.set_stylebox("normal", "Button", btn_norm)
	t.set_stylebox("hover", "Button", btn_hover)
	t.set_stylebox("pressed", "Button", btn_press)
	t.set_stylebox("disabled", "Button", btn_dis)
	t.set_color("font_color", "Button", COL_TEXT)
	t.set_color("font_hover_color", "Button", Color.WHITE)
	t.set_color("font_disabled_color", "Button", Color(0.45, 0.49, 0.56, 0.8))

	# Тултипы (стандартные tooltip_text)
	var tip_panel := make_box(Color(0.05, 0.06, 0.085, 0.98), COL_ACCENT, 1, 6, 12, 8)
	t.set_stylebox("panel", "TooltipPanel", tip_panel)
	t.set_color("font_color", "TooltipLabel", COL_TEXT)
	t.set_font_size("font_size", "TooltipLabel", 13)

	# ProgressBar
	var pb_bg := make_box(Color(0.06, 0.07, 0.09, 0.95), Color(0.24, 0.28, 0.36, 0.8), 1, 4, 0, 0)
	var pb_fill := make_box(Color(0.28, 0.68, 0.92, 1.0), Color(0.28, 0.68, 0.92, 0.0), 0, 3, 0, 0)
	t.set_stylebox("background", "ProgressBar", pb_bg)
	t.set_stylebox("fill", "ProgressBar", pb_fill)

	_cached_theme = t
	return _cached_theme


static func apply_to(node: Node) -> void:
	if node is Control:
		(node as Control).theme = get_theme()


static func make_box(
	bg: Color,
	border: Color,
	border_w: int = 1,
	radius: int = 6,
	pad_x: int = 10,
	pad_y: int = 8
) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.border_color = border
	s.set_border_width_all(border_w)
	s.set_corner_radius_all(radius)
	s.content_margin_left = pad_x
	s.content_margin_right = pad_x
	s.content_margin_top = pad_y
	s.content_margin_bottom = pad_y
	return s
