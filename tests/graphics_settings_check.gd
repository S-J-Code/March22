extends Node

const Settings = preload("res://scripts/ui/graphics_settings.gd")
const Atmosphere = preload("res://scripts/world/atmosphere_controller.gd")
var failures: int = 0

func check(condition: bool, label: String) -> void:
	print(("OK " if condition else "FAIL ") + label)
	if not condition:
		failures += 1


func _ready() -> void:
	Settings._loaded = true
	Settings.select_preset(0)
	var env := Environment.new()
	Settings.apply_environment(env)
	Settings.apply_fog_budget(env, 34.0)
	check(not env.volumetric_fog_enabled and not env.ssr_enabled and not env.ssao_enabled, "low budget")
	Settings.select_preset(3)
	Settings.apply_environment(env)
	Settings.apply_fog_budget(env, 34.0)
	check(env.volumetric_fog_enabled and is_equal_approx(env.volumetric_fog_length, 34.0), "fog restored after low")
	check(env.ssr_enabled and env.ssil_enabled and env.ssr_max_steps == 64, "ultra effects")
	Settings.exposure_compensation = 0.5
	check(is_equal_approx(Settings.calibrated_exposure(1.0), sqrt(2.0)), "exposure in stops")
	var saved: Dictionary = Settings.snapshot()
	Settings.select_preset(1)
	Settings.exposure_compensation = -0.5
	Settings.restore(saved)
	check(Settings.preset == 3 and is_equal_approx(Settings.exposure_compensation, 0.5), "restore settings")
	Settings.custom_presets["Desk"] = Settings.snapshot()
	Settings.select_preset(0)
	Settings.select_custom("Desk")
	check(Settings.preset == 3 and Settings.selected_custom == "Desk" and is_equal_approx(Settings.exposure_compensation, 0.5), "custom preset restores calibration")
	var atmosphere := Atmosphere.new()
	atmosphere._env = env
	add_child(atmosphere)
	atmosphere.apply_surface()
	Settings.select_preset(0)
	atmosphere.refresh_graphics()
	check(not env.volumetric_fog_enabled, "surface low fog")
	Settings.select_preset(2)
	atmosphere.refresh_graphics()
	check(env.volumetric_fog_enabled and is_equal_approx(env.volumetric_fog_length, 45.0), "surface fog restored")
	check(is_equal_approx(env.tonemap_exposure, Settings.calibrated_exposure(atmosphere._grade_current.x)), "live exposure while paused")
	atmosphere.apply_weather_state(0.01, 1.0, 0, 0)
	Settings.select_preset(0)
	atmosphere.refresh_graphics()
	Settings.select_preset(3)
	atmosphere.refresh_graphics()
	check(env.volumetric_fog_enabled and is_equal_approx(env.volumetric_fog_length, 56.0), "weather fog restored")
	Settings.select_custom("Desk")
	var menu := PauseMenuUI.new()
	add_child(menu)
	menu._open_graphics()
	check(menu._preset_option.get_item_text(menu._preset_option.selected) == "Desk", "custom selection shown")
	menu._change_exposure(-0.2)
	menu.close_graphics()
	check(is_equal_approx(Settings.exposure_compensation, 0.5), "cancel restores exposure")
	var viewport_properties: Array = get_viewport().get_property_list()
	var has_shadow_atlas := false
	for property in viewport_properties:
		if property["name"] == "positional_shadow_atlas_size":
			has_shadow_atlas = true
	check(has_shadow_atlas, "viewport shadow atlas property")
	_check_mine_quality()
	get_tree().quit(failures)


func _check_mine_quality() -> void:
	const Quality = preload("res://scripts/world/mine_render_quality.gd")
	var config: Dictionary = GameDB.get_world_global().get("mine_render_quality", {})
	Settings.select_preset(0)
	var near_steam := Quality.steam_ratio(config, 4.0, 12.0, 26.0, 0.55)
	var far_steam := Quality.steam_ratio(config, 22.0, 12.0, 26.0, 0.55)
	check(near_steam < 1.0 and far_steam < near_steam, "steam scales with preset and distance")
	check(not Quality.ore_uses_low_detail(config, 9.0, false)
		and Quality.ore_uses_low_detail(config, 9.0, true), "ore LOD retains detail state near threshold")
	Settings.select_preset(3)
	check(is_equal_approx(Quality.particle_ratio(config), 1.0)
		and not Quality.ore_uses_low_detail(config, 13.0, false), "higher preset retains nearby detail")
	var chunk := ChunkNode.new()
	var instances := chunk.ore_blobs_multimesh.multimesh
	instances.instance_count = 1
	instances.set_instance_transform(0, Transform3D(Basis.IDENTITY, Vector3(2.0, 1.0, 3.0)))
	var initial_transform := instances.get_instance_transform(0)
	var high := instances.mesh
	chunk.set_ore_low_detail(true)
	var low := instances.mesh
	check(low.surface_get_arrays(0)[Mesh.ARRAY_INDEX].size() < high.surface_get_arrays(0)[Mesh.ARRAY_INDEX].size(),
		"low detail reduces ore triangles")
	check(low.surface_get_material(0) == high.surface_get_material(0)
		and instances.instance_count == 1 and instances.get_instance_transform(0) == initial_transform,
		"LOD preserves instances and material")
	if DisplayServer.get_name() != "headless":
		check(initial_transform.origin == Vector3(2.0, 1.0, 3.0), "Forward+ stores test instance transform")
	chunk.set_ore_low_detail(false)
	check(instances.mesh == high, "returning to near range restores shared mesh")
	chunk.free()
