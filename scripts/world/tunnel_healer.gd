
class_name TunnelHealer extends RefCounted
# Частично зашивает старые прокопанные тоннели между вылазками.
# Чем выше Резонанс Сущности (смерти игрока), тем больше ходов зарастает.

const SAFE_LIFT_RADIUS: float = 12.0


static func heal_level_deltas(deltas: Array, resonance: int, rng_seed: int) -> Dictionary:
	if deltas.is_empty():
		return {"deltas": deltas, "healed_count": 0}

	# Доля зашиваемых точек за вылазку: 8% базово + 5% за каждый уровень Резонанса (до 33%)
	var heal_ratio: float = clampf(0.08 + float(clampi(resonance, 0, 5)) * 0.05, 0.05, 0.35)
	var rng := RandomNumberGenerator.new()
	rng.seed = rng_seed

	var kept: Array = []
	var fills: Array = []
	var healed: int = 0

	for raw in deltas:
		if typeof(raw) != TYPE_DICTIONARY:
			continue
		var d: Dictionary = raw
		var s: float = float(d.get("s", 0.0))
		var dist: float = Vector2(float(d.get("x", 0.0)), float(d.get("z", 0.0))).length()

		# Не трогаем безопасную зону лифта и баррикады из шлака (s > 0)
		if s < 0.0 and not bool(d.get("tunnel_healed", false)) and dist > SAFE_LIFT_RADIUS and rng.randf() < heal_ratio:
			healed += 1
			# Keep excavation history so replay cannot regenerate the original ore.
			d = d.duplicate()
			d["tunnel_healed"] = true
			var fill: Dictionary = d.duplicate()
			fill.erase("tunnel_healed")
			fill.erase("op_seed")
			fill["s"] = 255.0
			fill["mat"] = ChunkData.MaterialType.ROCK
			fill["heal_rock"] = true
			fills.append(fill)
		kept.append(d)

	kept.append_array(fills)
	return {"deltas": kept, "healed_count": healed}
