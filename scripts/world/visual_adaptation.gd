extends RefCounted

## A bounded estimate of light reflected by the nearby surface in the flashlight beam.
static func surface_response(distance: float, incidence: float, energy: float, response_distance: float) -> float:
	var ratio := maxf(distance, 0.0) / maxf(response_distance, 0.01)
	var brightness := maxf(energy, 0.0) / 7.5 * clampf(incidence, 0.0, 1.0) / (1.0 + ratio * ratio)
	return smoothstep(0.12, 0.75, brightness)


static func advance(current: float, target: float, delta: float, attack: float, recovery: float) -> float:
	var duration := maxf(attack if target > current else recovery, 0.01)
	return lerpf(current, clampf(target, 0.0, 1.0), 1.0 - exp(-maxf(delta, 0.0) / duration))


static func exposure(base: float, adaptation: float, max_stops: float) -> float:
	return base * pow(2.0, -clampf(adaptation, 0.0, 1.0) * maxf(max_stops, 0.0))
