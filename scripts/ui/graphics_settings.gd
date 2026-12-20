extends RefCounted

const PATH: String = "user://graphics.cfg"
const PRESETS: Array[String] = ["Low", "Medium", "High", "Ultra"]
const SCALES: Array[float] = [0.70, 0.85, 1.0, 1.0]
const REFLECTION_STEPS: Array[int] = [0, 24, 48, 64]
const FOG_LENGTHS: Array[float] = [20.0, 30.0, 45.0, 65.0]
const SHADOW_QUALITY: Array[int] = [1, 2, 3, 4]
static var preset: int = 2
static var render_scale: float = 1.0
static var vsync: bool = true
static var exposure_compensation: float = 0.0
static var selected_custom: String = ""
static var custom_presets: Dictionary = {}
static var _loaded: bool = false


static func load_settings() -> void:
	if _loaded:
		return
	_loaded = true
	var config := ConfigFile.new()
	if config.load(PATH) != OK:
		return
	preset = clampi(int(config.get_value("graphics", "preset", 2)), 0, 3)
	render_scale = clampf(float(config.get_value("graphics", "scale", SCALES[preset])), 0.5, 1.0)
	vsync = bool(config.get_value("graphics", "vsync", true))
	exposure_compensation = clampf(float(config.get_value("graphics", "exposure_compensation", 0.0)), -0.5, 0.5)
	selected_custom = str(config.get_value("graphics", "selected_custom", ""))
	if config.has_section("presets"):
		for key in config.get_section_keys("presets"):
			custom_presets[key] = config.get_value("presets", key)


static func select_preset(index: int) -> void:
	preset = clampi(index, 0, 3)
	render_scale = SCALES[preset]
	selected_custom = ""


static func snapshot() -> Dictionary:
	return {"preset": preset, "scale": render_scale, "vsync": vsync,
		"exposure": exposure_compensation, "custom": selected_custom}


static func restore(values: Dictionary) -> void:
	preset = clampi(int(values.get("preset", 2)), 0, 3)
	render_scale = clampf(float(values.get("scale", 1.0)), 0.5, 1.0)
	vsync = bool(values.get("vsync", true))
	exposure_compensation = clampf(float(values.get("exposure", 0.0)), -0.5, 0.5)
	selected_custom = str(values.get("custom", ""))


static func calibrated_exposure(base: float) -> float:
	return base * pow(2.0, clampf(exposure_compensation, -0.5, 0.5))


static func save_settings() -> Error:
	var config := ConfigFile.new()
	config.set_value("graphics", "preset", preset)
	config.set_value("graphics", "scale", render_scale)
	config.set_value("graphics", "vsync", vsync)
	config.set_value("graphics", "exposure_compensation", exposure_compensation)
	config.set_value("graphics", "selected_custom", selected_custom)
	for key in custom_presets:
		config.set_value("presets", str(key), custom_presets[key])
	return config.save(PATH)


static func store_preset(preset_name: String) -> Error:
	var clean_name: String = preset_name.strip_edges()
	if clean_name.is_empty() or clean_name in PRESETS or clean_name.contains("/") or clean_name.contains("[") or clean_name.contains("]"):
		return ERR_INVALID_PARAMETER
	var previous: Variant = custom_presets.get(clean_name)
	var previous_selected := selected_custom
	custom_presets[clean_name] = snapshot()
	selected_custom = clean_name
	var result := save_settings()
	if result != OK:
		if previous == null:
			custom_presets.erase(clean_name)
		else:
			custom_presets[clean_name] = previous
		selected_custom = previous_selected
	return result


static func select_custom(preset_name: String) -> void:
	if not custom_presets.has(preset_name):
		return
	var values: Dictionary = custom_presets.get(preset_name, {})
	restore(values)
	selected_custom = preset_name


static func apply_viewport(viewport: Viewport) -> void:
	load_settings()
	if DisplayServer.get_name() == "headless":
		return
	viewport.scaling_3d_scale = render_scale
	viewport.positional_shadow_atlas_size = [1024, 2048, 4096, 8192][preset]
	viewport.use_taa = preset >= 2
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED if vsync else DisplayServer.VSYNC_DISABLED)


static func apply_environment(env: Environment) -> void:
	load_settings()
	if env == null:
		return
	env.ssao_enabled = preset >= 1
	env.ssil_enabled = preset >= 2
	env.ssr_enabled = preset >= 1
	env.ssr_max_steps = maxi(1, REFLECTION_STEPS[preset])


static func apply_fog_budget(env: Environment, requested_length: float) -> void:
	if env == null:
		return
	env.volumetric_fog_length = minf(requested_length, FOG_LENGTHS[preset])
	env.volumetric_fog_enabled = preset > 0


static func apply_live(viewport: Viewport) -> void:
	apply_viewport(viewport)
	var world_env := viewport.get_tree().root.find_child("WorldEnvironment", true, false) as WorldEnvironment
	if world_env != null and world_env.environment != null:
		var env: Environment = world_env.environment
		apply_environment(env)
		# Restore the location's fog settings before applying the selected budget.
		var atmosphere := viewport.get_tree().root.find_child("AtmosphereController", true, false)
		if atmosphere != null and atmosphere.has_method("refresh_graphics"):
			atmosphere.call("refresh_graphics")
		else:
			apply_fog_budget(env, env.volumetric_fog_length)
