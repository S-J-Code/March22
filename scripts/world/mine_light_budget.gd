class_name MineLightBudget extends RefCounted
## Mine-only lighting allocation. The player's lamp and gameplay flashes remain reserved.

const GROUP: StringName = &"mine_budget_lights"
const GraphicsSettings = preload("res://scripts/ui/graphics_settings.gd")


static func register_light(light: Light3D, importance: float, shadows: bool) -> void:
	light.add_to_group(GROUP)
	light.set_meta("mine_importance", importance)
	light.set_meta("mine_shadows", shadows)
	light.set_meta("mine_requested", light.light_energy)
	light.set_meta("mine_gain", 0.0)
	light.light_energy = 0.0
	light.shadow_enabled = false


static func request_energy(light: Light3D, energy: float) -> void:
	light.set_meta("mine_requested", energy)
	light.light_energy = energy * float(light.get_meta("mine_gain", 1.0))


static func update(tree: SceneTree, observer: Vector3, cfg: Dictionary, dt: float) -> void:
	var profile: int = clampi(GraphicsSettings.preset, 0, 3)
	var limits: Array = cfg.get("light_limits", [32, 48, 64, 96])
	var shadows: Array = cfg.get("shadow_limits", [1, 2, 3, 4])
	var capacity: int = maxi(1, int(limits[profile]))
	var shadow_capacity: int = maxi(0, int(shadows[profile]))
	var candidates: Array[Dictionary] = []
	var lights := tree.get_nodes_in_group(GROUP)
	for node in lights:
		var light := node as Light3D
		if light == null:
			continue
		var energy: float = float(light.get_meta("mine_requested", 0.0))
		var distance := observer.distance_to(light.global_position)
		var radius: float = (light as OmniLight3D).omni_range if light is OmniLight3D else 5.0
		var score: float = 0.0
		if light.is_visible_in_tree() and energy > 0.001 and distance < radius + 32.0:
			score = float(light.get_meta("mine_importance", 1.0)) * radius / (radius + distance)
			# Retain a small advantage for already allocated lights.
			if bool(light.get_meta("mine_selected", false)):
				score *= 1.15
		candidates.append({"light": light, "score": score})
	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a.score) > float(b.score))
	var used: int = 0
	var used_shadows: int = 0
	var fade_seconds: float = maxf(0.01, float(cfg.get("light_fade_seconds", 0.25)))
	for item in candidates:
		var light := item.light as Light3D
		var selected: bool = float(item.score) > 0.0 and used < capacity
		if selected:
			used += 1
		var shadowed: bool = selected and bool(light.get_meta("mine_shadows", false)) and used_shadows < shadow_capacity
		if shadowed:
			used_shadows += 1
		if light.shadow_enabled != shadowed:
			light.shadow_enabled = shadowed
		light.set_meta("mine_selected", selected)
		var gain := move_toward(float(light.get_meta("mine_gain", 1.0)), float(selected), dt / fade_seconds)
		light.set_meta("mine_gain", gain)
		var energy := float(light.get_meta("mine_requested", 0.0)) * gain
		if not is_equal_approx(light.light_energy, energy):
			light.light_energy = energy


static func release(tree: SceneTree) -> void:
	for node in tree.get_nodes_in_group(GROUP):
		var light := node as Light3D
		if light == null:
			continue
		light.set_meta("mine_gain", 1.0)
		light.set_meta("mine_selected", false)
		light.light_energy = float(light.get_meta("mine_requested", 0.0))
		light.shadow_enabled = bool(light.get_meta("mine_shadows", false)) and light.light_energy > 0.001
