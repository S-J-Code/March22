extends Node

const Budget = preload("res://scripts/world/mine_light_budget.gd")


func _ready() -> void:
	var a := OmniLight3D.new()
	var b := OmniLight3D.new()
	add_child(a)
	add_child(b)
	a.position = Vector3.ZERO
	b.position = Vector3(12, 0, 0)
	Budget.register_light(a, 5.0, true)
	Budget.register_light(b, 1.0, true)
	var ok := a.light_energy == 0.0 and b.light_energy == 0.0 and not a.shadow_enabled and not b.shadow_enabled
	var cfg := {"light_limits": [1, 1, 1, 1], "shadow_limits": [1, 1, 1, 1], "light_fade_seconds": 0.25}
	Budget.update(get_tree(), Vector3.ZERO, cfg, 1.0)
	ok = ok and a.shadow_enabled and not b.shadow_enabled and a.light_energy > 0.0 and b.light_energy == 0.0
	Budget.request_energy(b, 3.0)
	ok = ok and b.light_energy == 0.0
	a.hide()
	Budget.update(get_tree(), b.global_position, cfg, 0.125)
	ok = ok and b.light_energy > 0.0 and b.light_energy < 3.0 and b.shadow_enabled
	Budget.update(get_tree(), b.global_position, cfg, 1.0)
	ok = ok and is_equal_approx(b.light_energy, 3.0)
	print("Mine light budget: ", "PASS" if ok else "FAIL")
	a.free()
	b.free()
	var rebuild_ok := _check_ore_light_rebuild(cfg)
	print("Ore light rebuild: ", "PASS" if rebuild_ok else "FAIL")
	get_tree().quit(0 if ok and rebuild_ok else 1)


func _check_ore_light_rebuild(cfg: Dictionary) -> bool:
	var data := ChunkData.new(Vector2i.ZERO)
	for z in range(3, 5):
		for x in range(3, 5):
			data.set_density(x, z, 255)
			data.set_material(x, z, ChunkData.MaterialType.ORE_LUMIT)
	var chunk := ChunkNode.new()
	add_child(chunk)
	chunk.rebuild(data, null, null)
	var lights := chunk.ore_lights_root
	if lights.get_child_count() != 1:
		return false
	var before := lights.get_child(0) as OmniLight3D
	Budget.update(get_tree(), before.global_position, cfg, 0.12)
	var position_before := before.position
	var energy_before := before.light_energy
	var gain_before: float = before.get_meta("mine_gain")
	var requested_before: float = before.get_meta("mine_requested")
	var phase_before: float = chunk._ore_lights[0]["phase"]

	data.set_density(3, 3, 200)
	chunk.rebuild(data, null, null)
	var kept := lights.get_child_count() == 1 and lights.get_child(0) == before
	kept = kept and not before.position.is_equal_approx(position_before)
	kept = kept and energy_before > 0.0 and is_equal_approx(before.light_energy, energy_before)
	kept = kept and bool(before.get_meta("mine_selected")) and is_equal_approx(float(before.get_meta("mine_gain")), gain_before)
	kept = kept and is_equal_approx(float(before.get_meta("mine_requested")), requested_before)
	kept = kept and is_equal_approx(float(chunk._ore_lights[0]["phase"]), phase_before)

	for z in range(3, 5):
		for x in range(3, 5):
			data.set_density(x, z, 0)
			data.set_density(x + 9, z + 9, 255)
			data.set_material(x + 9, z + 9, ChunkData.MaterialType.ORE_LUMIT)
	chunk.rebuild(data, null, null)
	if lights.get_child_count() != 1:
		return false
	var added := lights.get_child(0) as OmniLight3D
	var replaced := added != before and before.is_queued_for_deletion() and not before.is_inside_tree()
	replaced = replaced and added.light_energy == 0.0 and float(added.get_meta("mine_gain")) == 0.0
	Budget.update(get_tree(), added.global_position, cfg, 0.12)
	return kept and replaced and added.light_energy > 0.0
