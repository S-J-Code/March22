extends PanelContainer
## Read-only local flashlight HUD, aligned with the lift receiver.

const GAP := 8.0
const DEFAULT_COLOR := Color("c4cdd5")
const GOOD := Color("70e5c5")
const WARN := Color("ffc572")
const DANGER := Color("ff8b7f")
const ROW_LABEL := Color("a8bbc9")
const REFRESH_INTERVAL := 0.1

var _beacon: Control
var _title: Label
var _status: Label
var _lens: Label
var _emitter: Label
var _filter: Label
var _filter_key: Label
var _flash: Label
var _flash_bar: ProgressBar
var _names: Array[Label] = []
var _until_refresh: float = 0.0


func _ready() -> void:
	anchor_left = 1.0
	anchor_right = 1.0
	offset_left = -280.0
	offset_right = -16.0
	offset_top = 52.0
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_theme_stylebox_override("panel", UITheme.make_box(Color("#141e26ee"), Color("#465b68"), 1, 5, 10, 7))
	var rows := VBoxContainer.new()
	rows.add_theme_constant_override("separation", 3)
	rows.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(rows)

	var header := HBoxContainer.new()
	header.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rows.add_child(header)
	_title = _label(16, Color.WHITE)
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(_title)
	var badge := PanelContainer.new()
	badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	badge.add_theme_stylebox_override("panel", UITheme.make_box(Color("101820"), Color("31434e"), 1, 3, 6, 2))
	header.add_child(badge)
	_status = _label(12, DEFAULT_COLOR)
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	badge.add_child(_status)

	_lens = _row(rows)
	_emitter = _row(rows)
	_filter = _row(rows)
	_filter_key = _names[2]
	var divider := HSeparator.new()
	divider.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rows.add_child(divider)
	_flash = _row(rows)
	_flash_bar = ProgressBar.new()
	_flash_bar.custom_minimum_size.y = 8
	_flash_bar.max_value = 1.0
	_flash_bar.show_percentage = false
	_flash_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_flash_bar.add_theme_stylebox_override("background", UITheme.make_box(Color("17232c"), Color("35434c"), 1, 3, 0, 0))
	_flash_bar.add_theme_stylebox_override("fill", UITheme.make_box(Color.WHITE, Color.WHITE, 1, 3, 0, 0))
	rows.add_child(_flash_bar)
	hide()


func _label(font_size: int, color: Color) -> Label:
	var label := Label.new()
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return label


func _row(parent: VBoxContainer) -> Label:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(row)
	var key := _label(13, ROW_LABEL)
	key.custom_minimum_size.x = 85.0
	_names.append(key)
	row.add_child(key)
	var value := _label(14, Color.WHITE)
	value.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	value.clip_text = true
	row.add_child(value)
	return value


func bind_beacon(beacon: Control) -> void:
	_beacon = beacon
	beacon.resized.connect(_sync_position)
	beacon.visibility_changed.connect(_sync_position)
	_sync_position()


func _sync_position() -> void:
	if not is_instance_valid(_beacon):
		return
	offset_left = _beacon.offset_left
	offset_right = _beacon.offset_right
	var top := _beacon.offset_top
	if _beacon.visible:
		top += _beacon.size.y + GAP
	var height := get_combined_minimum_size().y
	offset_top = top
	offset_bottom = top + height


func set_active(active: bool) -> void:
	if not active:
		hide()
		_until_refresh = 0.0
		return
	# Do not show blank/stale state before the first valid player snapshot.
	_until_refresh = 0.0


func update_hud(delta: float, actor: PlayerController, active: bool) -> void:
	if not active or not is_instance_valid(actor) or not is_instance_valid(actor.survival) or actor.is_dead:
		set_active(false)
		return
	_until_refresh -= delta
	if visible and _until_refresh > 0.0:
		return
	_until_refresh = REFRESH_INTERVAL
	_refresh(actor)
	if not visible:
		show()
	_sync_position()


func _part(slot: String, id: String) -> String:
	if id.is_empty():
		return GameDB.t("HUD_LAMP_STOCK_" + slot.to_upper())
	return GameDB.t("HUD_LAMP_PART_" + id.to_upper(), GameDB.get_item_display_name(id))


func _refresh(actor: PlayerController) -> void:
	var lamp := actor.flashlight
	var tier := actor.progression.get_upgrade_tier("flashlight") if actor.progression else 1
	var roman: String = ["I", "II", "III", "IV"][clampi(tier - 1, 0, 3)]
	_title.text = GameDB.t("HUD_LAMP_TITLE") % roman
	_names[0].text = GameDB.t("WB_LAMP_LENS")
	_names[1].text = GameDB.t("WB_LAMP_EMITTER")
	var can_switch := false
	if actor.inventory and actor.progression:
		var cfg: Dictionary = GameDB.get_weapon("flashlight")
		if tier >= int(cfg.get("module_slots", {}).get("filter", {}).get("tier", 3)):
			for id: String in cfg.get("filters", {}):
				if actor.inventory.flashlight_owned.has(id):
					can_switch = true
					break
	_filter_key.text = GameDB.t("WB_LAMP_FILTER") + (" [H]" if can_switch else "")
	_names[3].text = GameDB.t("HUD_LAMP_FLASH")
	_lens.text = _part("lens", lamp.lens_id)
	_emitter.text = _part("emitter", lamp.emitter_id)
	var switching := actor.get_filter_change_left()
	_filter.text = "→ " + _part("filter", actor.get_filter_target()) if switching > 0.0 else _part("filter", lamp.filter_id)
	_filter.modulate = WARN if switching > 0.0 else (Color("ff8f85") if lamp.filter_id == "filter_red" else Color("b6a4ff") if lamp.filter_id == "filter_uv" else Color.WHITE)

	var state: Dictionary = lamp.get_hud_state(actor.survival, actor.is_flashlight_on)
	var color := DEFAULT_COLOR
	match str(state.light):
		"on": color = GOOD
		"low", "cooling": color = WARN
		"overheated", "no_power": color = DANGER
	_status.text = GameDB.t("HUD_LAMP_" + str(state.light).to_upper())
	_status.modulate = color
	if switching > 0.0:
		_status.text = GameDB.t("HUD_LAMP_SWITCHING") % switching
		_status.modulate = WARN

	var flash_color := DEFAULT_COLOR
	match str(state.flash):
		"ready": flash_color = GOOD
		"cooldown": flash_color = WARN
		"low_charge", "blocked": flash_color = DANGER
	_flash.text = GameDB.t("HUD_LAMP_FLASH_" + str(state.flash).to_upper())
	if state.flash == "cooldown":
		_flash.text = _flash.text % float(state.cooldown)
	_flash.modulate = flash_color
	_flash_bar.value = float(state.flash_progress)
	_flash_bar.self_modulate = flash_color
