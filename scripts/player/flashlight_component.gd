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


func bind_lights(primary: SpotLight3D, secondary: SpotLight3D) -> void:
	main = primary
	spill = secondary
	if main and spill:
		base_energy = main.light_energy
		_spill_energy = spill.light_energy
		_ranges = Vector2(main.spot_range, spill.spot_range)
		_angles = Vector2(main.spot_angle, spill.spot_angle)


func configure(data: Dictionary, upgrades: ProgressionManager = null) -> void:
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
	main.spot_range = _ranges.x * reach
	spill.spot_range = _ranges.y * reach
	main.spot_angle = clampf(_angles.x * width, 1.0, 80.0)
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
		main.light_energy = base_energy * energy
		spill.light_energy = _spill_energy * energy
