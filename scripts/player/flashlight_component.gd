extends Node
## Driven by PlayerController so the suit, light and helmet update in order.

var main: SpotLight3D
var spill: SpotLight3D
var base_energy: float
var _spill_energy: float
var _ranges: Vector2
var _angles: Vector2
var _drain: float
var _threshold: float
var _interval: float
var _duration: float
var _dim: float
var _elapsed: float
var _lenses: Dictionary
var _limits: Array = []
var _pitch: float
var _attenuation: float
var lens_id: String = ""
var lens: Dictionary
var camera_response: float


func select_lens(id: String) -> void:
	lens_id = id if _lenses.has(id) else ""
	lens = _lenses.get(lens_id, {})
	if main:
		main.spot_attenuation = lens.get("attenuation", _attenuation)
		main.rotation.x = deg_to_rad(lens.pitch_deg) if lens.has("pitch_deg") else _pitch


func cycle_lens() -> void:
	var ids := _lenses.keys()
	var next := ids.find(lens_id) + 1
	select_lens(ids[next] if next < ids.size() else "")


func beam(width: float, reach: float, energy: float) -> Vector3:
	var angle := _angles.x * width * float(lens.get("angle", 1.0))
	if _limits.size() == 2:
		angle = clampf(angle, _limits[0], _limits[1])
	return Vector3(
		angle,
		_ranges.x * reach * float(lens.get("range", 1.0)),
		base_energy * energy * float(lens.get("energy", 1.0))
	)


func bind_lights(primary: SpotLight3D, secondary: SpotLight3D) -> void:
	main = primary
	if main:
		_pitch = main.rotation.x
		_attenuation = main.spot_attenuation
	spill = secondary
	if main and spill:
		base_energy = main.light_energy
		_spill_energy = spill.light_energy
		_ranges = Vector2(main.spot_range, spill.spot_range)
		_angles = Vector2(main.spot_angle, spill.spot_angle)


func configure(data: Dictionary, upgrades: ProgressionManager = null) -> void:
	_lenses = data.get("lenses", {})
	_limits = data.get("angle_limits_deg", _limits)
	camera_response = data.get("camera_response", 0.0)
	select_lens(lens_id)
	base_energy = data.get("main_energy", base_energy)
	_spill_energy = data.get("spill_energy", _spill_energy)
	_ranges = Vector2(data.get("spot_range", _ranges.x), data.get("spill_range", _ranges.y))
	_angles = Vector2(data.get("spot_angle_deg", _angles.x), data.get("spill_angle_deg", _angles.y))
	_drain = data.get("battery_drain_per_sec", 0.0)
	_threshold = data.get("low_battery_threshold", 0.0)
	_interval = data.get("low_battery_flicker_interval_sec", 0.0)
	_duration = data.get("low_battery_flicker_duration_sec", 0.0)
	_dim = data.get("low_battery_flicker_energy_mult", 1.0)
	if main and spill:
		_apply_geometry(upgrades)
		main.light_energy = base_energy
		spill.light_energy = _spill_energy


func _apply_geometry(upgrades: ProgressionManager) -> void:
	var reach := upgrades.get_flashlight_range_mult() if upgrades else 1.0
	var width := upgrades.get_flashlight_width_mult() if upgrades else 1.0
	var params := beam(width, reach, 1.0)
	main.spot_range = params.y
	spill.spot_range = _ranges.y * reach
	main.spot_angle = params.x
	spill.spot_angle = clampf(_angles.y * width, 1.0, 85.0)


func tick(delta: float, enabled: bool, suit: SuitSurvivalComponent,
		upgrades: ProgressionManager, cost_mult: float) -> void:
	if not enabled:
		_elapsed = 0.0
		if main:
			main.visible = false
		if spill:
			spill.visible = false
		return
	if main and spill:
		_apply_geometry(upgrades)
	if not suit:
		return
	if _drain > 0.0:
		suit.consume_battery(_drain * cost_mult * delta)
	var charge := suit.battery
	var energy := upgrades.get_flashlight_energy_mult() if upgrades else 1.0
	if charge > 0.0 and charge < _threshold:
		energy *= charge / _threshold
		if _interval > 0.0:
			_elapsed = fposmod(_elapsed + delta, _interval)
			if _elapsed >= _interval - _duration:
				energy *= _dim
	else:
		_elapsed = 0.0
	if main and spill:
		main.visible = charge > 0.0
		spill.visible = main.visible
		main.light_energy = beam(1.0, 1.0, energy).z
		spill.light_energy = _spill_energy * energy
