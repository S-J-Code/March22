extends Node
## Driven by PlayerController so the suit, light and helmet update in order.

var main: SpotLight3D
var spill: SpotLight3D
var base_energy: float
var _spill_energy: float
var _ranges: Vector2
var _angles: Vector2
var _drain: float
var _low: Dictionary
var _low_color: Color
var _main_color: Color
var _spill_color: Color
var _low_elapsed: float
var _filters: Dictionary
var _filter: Dictionary
var filter_id: String = ""


func select_filter(id: String) -> void:
	filter_id = id if _filters.has(id) else ""
	_filter = _filters.get(filter_id, {})
	fear_mult = float(_emitter.get("fear_mult", 1.0)) * float(_filter.get("fear_mult", 1.0))


var _emitters: Dictionary
var _emitter: Dictionary
var _on_time: float
var _off_time: float
var _beam_mult: float = 1.0
var emitter_id: String = ""
var fear_mult: float = 1.0
var overheated: bool = false
var _flash: Dictionary
var _flash_cooldown: float
var _flash_visual: float
var _output: Vector3
var _lit: bool


func get_light_exposure(point: Vector3, origin: Vector3, forward: Vector3, world: WorldManager) -> float:
	if not _lit or _output.y <= 0.0 or base_energy <= 0.0:
		return 0.0
	var offset := Vector2(point.x - origin.x, point.z - origin.z)
	var distance := offset.length()
	if distance >= _output.y:
		return 0.0
	# At the lamp itself the owner benefits from its own light.
	if is_zero_approx(distance):
		return clampf(_output.z / base_energy, 0.0, 1.0)
	var direction := Vector2(forward.x, forward.z).normalized()
	if direction.dot(offset / distance) < cos(deg_to_rad(_output.x)):
		return 0.0
	if world == null or not world.has_grid_los(origin, point):
		return 0.0
	return clampf((1.0 - distance / _output.y) * _output.z / base_energy, 0.0, 1.0)


# Read-only snapshot for the local HUD. No charge consumption or timer changes.
func get_hud_state(suit: SuitSurvivalComponent, enabled: bool) -> Dictionary:
	var fill := Vector2.ZERO
	if suit:
		fill = suit.inventory.get_battery_fill() if suit.inventory else Vector2(suit.battery, suit.max_battery)
	var ratio := fill.x / fill.y if fill.y > 0.0 else 0.0
	var light := "off"
	if enabled:
		if fill.x <= 0.0:
			light = "no_power"
		elif overheated:
			light = "overheated"
		elif ratio < float(_low.get("threshold_ratio", 0.0)):
			light = "low"
		else:
			light = "on"
	elif overheated:
		light = "cooling"
	var flash_state := "ready"
	var progress := 1.0
	var cost := fill.y * float(_flash.get("cost_ratio", 0.0))
	if filter_id in _flash.get("blocked_filters", []):
		flash_state = "blocked"
		progress = 0.0
	elif not enabled:
		flash_state = "off"
		progress = 0.0
	elif cost <= 0.0 or fill.x < cost:
		flash_state = "low_charge"
		progress = 0.0
	elif _flash_cooldown > 0.0:
		flash_state = "cooldown"
		progress = clampf(1.0 - _flash_cooldown / maxf(float(_flash.get("cooldown_sec", 0.0)), 0.001), 0.0, 1.0)
	return {"light": light, "flash": flash_state, "cooldown": _flash_cooldown, "flash_progress": progress}


func try_flash(suit: SuitSurvivalComponent, enabled: bool, filter_id: String) -> float:
	if not enabled or not suit or _flash_cooldown > 0.0 or filter_id in _flash.get("blocked_filters", []):
		return 0.0
	var fill := suit.inventory.get_battery_fill() if suit.inventory else Vector2(suit.battery, suit.max_battery)
	var cost := fill.y * float(_flash.get("cost_ratio", 0.0))
	if cost <= 0.0 or fill.x < cost:
		return 0.0
	var loss := suit.inventory.get_equipped_battery_loss_multiplier() if suit.inventory else 1.0
	if not suit.consume_battery(cost / loss):
		return 0.0
	_flash_cooldown = _flash.get("cooldown_sec", 0.0)
	_flash_visual = _flash.get("visual_sec", 0.0)
	return float(_flash.get("blind_sec", 0.0))
var _lenses: Dictionary
var _limits: Array = []
var _pitch: float
var _attenuation: float
var lens_id: String = ""
var lens: Dictionary


func select_lens(id: String) -> void:
	lens_id = id if _lenses.has(id) else ""
	lens = _lenses.get(lens_id, {})
	if main:
		main.spot_attenuation = lens.get("attenuation", _attenuation)
		main.rotation.x = deg_to_rad(lens.pitch_deg) if lens.has("pitch_deg") else _pitch


func select_emitter(id: String) -> void:
	var next := id if _emitters.has(id) else ""
	if emitter_id != next:
		_on_time = 0.0
		_off_time = 0.0
		overheated = false
	emitter_id = next
	_emitter = _emitters.get(emitter_id, {})
	fear_mult = float(_emitter.get("fear_mult", 1.0)) * float(_filter.get("fear_mult", 1.0))


func cycle_lens() -> void:
	var ids := _lenses.keys()
	var next := ids.find(lens_id) + 1
	select_lens(ids[next] if next < ids.size() else "")


func beam(width: float, reach: float, energy: float) -> Vector3:
	var angle := _angles.x * width * _beam_mult * float(lens.get("angle", 1.0))
	if _limits.size() == 2:
		angle = clampf(angle, _limits[0], _limits[1])
	return Vector3(
		angle,
		_ranges.x * reach * _beam_mult * float(_filter.get("range", 1.0)) * float(lens.get("range", 1.0)),
		base_energy * energy * float(lens.get("energy", 1.0)) * float(_emitter.get("energy", 1.0))
	)


func bind_lights(primary: SpotLight3D, secondary: SpotLight3D) -> void:
	main = primary
	if main:
		_pitch = main.rotation.x
		_attenuation = main.spot_attenuation
	spill = secondary
	if main and spill:
		_main_color = main.light_color
		_spill_color = spill.light_color
		base_energy = main.light_energy
		_spill_energy = spill.light_energy
		_ranges = Vector2(main.spot_range, spill.spot_range)
		_angles = Vector2(main.spot_angle, spill.spot_angle)


func configure(data: Dictionary, upgrades: ProgressionManager = null) -> void:
	_lenses = data.get("lenses", {})
	_limits = data.get("angle_limits_deg", _limits)
	select_lens(lens_id)
	base_energy = data.get("main_energy", base_energy)
	_spill_energy = data.get("spill_energy", _spill_energy)
	_ranges = Vector2(data.get("spot_range", _ranges.x), data.get("spill_range", _ranges.y))
	_angles = Vector2(data.get("spot_angle_deg", _angles.x), data.get("spill_angle_deg", _angles.y))
	_drain = data.get("battery_drain_per_sec", 0.0)
	_filters = data.get("filters", {})
	select_filter(filter_id)
	_emitters = data.get("emitters", {})
	select_emitter(emitter_id)
	fear_mult = float(_emitter.get("fear_mult", 1.0)) * float(_filter.get("fear_mult", 1.0))
	_low = data.get("low_battery", {})
	_flash = data.get("flash", {})
	_low_color = Color.from_string(str(_low.get("color", "")), _main_color)
	_apply_light(upgrades, false, 1.0)


func _apply_light(upgrades: ProgressionManager, low: bool, flicker: float) -> void:
	_beam_mult = float(_low.get("beam_mult", 1.0)) if low else 1.0
	var reach := upgrades.get_flashlight_range_mult() if upgrades else 1.0
	var width := upgrades.get_flashlight_width_mult() if upgrades else 1.0
	var energy := upgrades.get_flashlight_energy_mult() if upgrades else 1.0
	_output = beam(width, reach, energy * flicker)
	if not main or not spill:
		return
	var params := _output
	var flash_mult := float(_flash.get("visual_energy_mult", 1.0)) if _flash_visual > 0.0 else 1.0
	main.spot_range = params.y
	main.spot_angle = params.x
	main.light_energy = params.z * flash_mult
	var tint := Color.from_string(str(_filter.get("color", "")), _main_color)
	main.light_color = _low_color if low else tint
	spill.spot_range = _ranges.y * reach * _beam_mult
	spill.spot_angle = clampf(_angles.y * width * _beam_mult, 1.0, 85.0)
	spill.light_energy = _spill_energy * energy * flicker * float(_emitter.get("energy", 1.0)) * float(_filter.get("spill_mult", 1.0))
	spill.light_color = _low_color if low else Color.from_string(str(_filter.get("color", "")), _spill_color)


static func _flicker(settings: Dictionary, elapsed: float) -> float:
	var period := float(settings.get("flicker_interval_sec", 0.0))
	if period > 0.0 and fposmod(elapsed, period) < float(settings.get("flicker_duration_sec", 0.0)):
		return float(settings.get("flicker_energy_mult", 1.0))
	return 1.0


func _tick_heat(delta: float, lit: bool) -> float:
	var limit := float(_emitter.get("overheat_sec", 0.0))
	if limit <= 0.0:
		return 1.0
	if not lit:
		_off_time += delta
		_on_time = 0.0
		if _off_time >= float(_emitter.get("cooldown_sec", 0.0)):
			overheated = false
		return 1.0
	_off_time = 0.0
	_on_time += delta
	if not overheated and _on_time >= limit:
		overheated = true
		_on_time -= limit
	return _flicker(_emitter, _on_time) if overheated else 1.0


func tick(delta: float, enabled: bool, suit: SuitSurvivalComponent,
		upgrades: ProgressionManager, cost_mult: float) -> void:
	_flash_cooldown = maxf(_flash_cooldown - delta, 0.0)
	_flash_visual = maxf(_flash_visual - delta, 0.0)
	var ratio := 0.0
	if enabled and suit:
		var cost := _drain * cost_mult * float(_emitter.get("drain", 1.0)) * delta * suit.suit_module("helmet_wide", "battery", 1.0)
		if cost > 0.0:
			suit.consume_battery(cost)
		# The suit mirrors its inventory on a separate tick. Read the actual cell after drain.
		if suit.inventory:
			var fill := suit.inventory.get_battery_fill()
			ratio = fill.x / fill.y if fill.y > 0.0 else 0.0
		elif suit.max_battery > 0.0:
			ratio = suit.battery / suit.max_battery
	var lit := ratio > 0.0
	_lit = lit
	if main:
		main.visible = lit
	if spill:
		spill.visible = lit
	var flicker := _tick_heat(delta, lit)
	if lit and ratio < float(_low.get("flicker_ratio", 0.0)):
		_low_elapsed += delta
		flicker = minf(flicker, _flicker(_low, _low_elapsed))
	else:
		_low_elapsed = 0.0
	if lit:
		_apply_light(upgrades, ratio < float(_low.get("threshold_ratio", 0.0)), flicker)
		var near_range := suit.suit_module("helmet_wide", "range", 0.0) if suit else 0.0
		if near_range > 0.0 and spill:
			spill.spot_range = near_range
			spill.spot_angle = maxf(spill.spot_angle, 78.0)


func play_flash_visual() -> void:
	_flash_visual = _flash.get("visual_sec", 0.0)


func apply_remote_light(enabled: bool, delta: float, upgrades: ProgressionManager) -> void:
	_lit = enabled
	_flash_visual = maxf(_flash_visual - delta, 0.0)
	_apply_light(upgrades, false, 1.0)
