extends RefCounted

const GraphicsSettings = preload("res://scripts/ui/graphics_settings.gd")


static func _preset_value(config: Dictionary, key: String, fallback: float) -> float:
	var values: Variant = config.get(key)
	if values is Array and values.size() == GraphicsSettings.PRESETS.size():
		return float(values[clampi(GraphicsSettings.preset, 0, values.size() - 1)])
	return fallback


static func particle_ratio(config: Dictionary) -> float:
	return clampf(_preset_value(config, "particle_ratios", 1.0), 0.1, 1.0)


static func steam_ratio(config: Dictionary, distance: float, full_range: float,
		max_range: float, far_ratio: float) -> float:
	var falloff := smoothstep(full_range, maxf(max_range, full_range + 0.01), distance)
	return particle_ratio(config) * lerpf(1.0, clampf(far_ratio, 0.1, 1.0), falloff)


static func ore_uses_low_detail(config: Dictionary, distance: float, low_detail: bool) -> bool:
	var limit := maxf(_preset_value(config, "ore_lod_distances", 15.0), 1.0)
	var band := clampf(float(config.get("ore_lod_hysteresis", 2.0)), 0.0, limit * 0.5)
	return distance > limit - band if low_detail else distance > limit + band
