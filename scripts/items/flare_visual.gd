class_name FlareVisual
extends RefCounted

const LightBudget = preload("res://scripts/world/mine_light_budget.gd")

const BODY_RADIUS: float = 0.075
const BODY_HEIGHT: float = 0.30
const RING_RADIUS: float = 0.082
const RING_HEIGHT: float = 0.06
const RING_OFFSET_Y: float = 0.05

const ACTIVE_BODY_ALBEDO := Color(0.85, 0.20, 0.12)
const ACTIVE_BODY_EMISSION := Color(1.0, 0.25, 0.1)
const ACTIVE_EMISSION_MULT: float = 4.0

const LIT_RING_ALBEDO := Color(0.95, 0.45, 0.18)
const LIT_RING_EMISSION := Color(0.85, 0.32, 0.12)
const LIT_RING_EMISSION_MULT: float = 0.55

const UNLIT_BODY_ALBEDO := Color(0.75, 0.14, 0.10)
const SPENT_BODY_ALBEDO := Color(0.18, 0.17, 0.17)
const SPENT_RING_EMISSION_MULT: float = 0.35

const LIGHT_COLOR := Color(1.0, 0.35, 0.2)
const LIGHT_RANGE: float = 10.0
const LIGHT_ATTENUATION: float = 1.5


static func build_visual(
	parent: Node3D,
	scale_mult: float = 1.0,
	with_light: bool = true,
	base_light_energy: float = 3.5,
	cast_shadows: bool = false
) -> Dictionary:
	var root := Node3D.new()
	root.name = "FlareVisualRoot"
	root.scale = Vector3.ONE * maxf(scale_mult, 0.05)
	parent.add_child(root)

	var body_mat := StandardMaterial3D.new()
	body_mat.albedo_color = ACTIVE_BODY_ALBEDO
	body_mat.roughness = 0.5
	body_mat.emission_enabled = true
	body_mat.emission = ACTIVE_BODY_EMISSION
	body_mat.emission_energy_multiplier = ACTIVE_EMISSION_MULT

	var body_mesh := MeshInstance3D.new()
	body_mesh.name = "BodyMesh"
	var cyl := CylinderMesh.new()
	cyl.top_radius = BODY_RADIUS
	cyl.bottom_radius = BODY_RADIUS
	cyl.height = BODY_HEIGHT
	body_mesh.mesh = cyl
	body_mesh.material_override = body_mat
	body_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if cast_shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(body_mesh)

	var marker_mat := StandardMaterial3D.new()
	marker_mat.albedo_color = LIT_RING_ALBEDO
	marker_mat.roughness = 0.35
	marker_mat.emission_enabled = true
	marker_mat.emission = LIT_RING_EMISSION
	marker_mat.emission_energy_multiplier = LIT_RING_EMISSION_MULT

	var marker_ring := MeshInstance3D.new()
	marker_ring.name = "MarkerRing"
	var ring_mesh := CylinderMesh.new()
	ring_mesh.top_radius = RING_RADIUS
	ring_mesh.bottom_radius = RING_RADIUS
	ring_mesh.height = RING_HEIGHT
	marker_ring.mesh = ring_mesh
	marker_ring.position = Vector3(0.0, RING_OFFSET_Y, 0.0)
	marker_ring.material_override = marker_mat
	marker_ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if cast_shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(marker_ring)

	var light: OmniLight3D = null
	if with_light:
		light = OmniLight3D.new()
		light.name = "FlareLight"
		light.position = Vector3(0.0, 0.24, 0.0)
		light.light_color = LIGHT_COLOR
		light.light_energy = base_light_energy
		light.omni_range = LIGHT_RANGE
		light.omni_attenuation = LIGHT_ATTENUATION
		light.light_volumetric_fog_energy = 1.35
		if DisplayServer.get_name() != "headless":
			light.shadow_enabled = true
			light.shadow_bias = 0.06
			light.shadow_blur = 1.6
		else:
			light.shadow_enabled = false
		root.add_child(light)
		LightBudget.register_light(light, 3.0, DisplayServer.get_name() != "headless")

	return {
		"root": root,
		"body_mesh": body_mesh,
		"body_mat": body_mat,
		"marker_ring": marker_ring,
		"marker_mat": marker_mat,
		"light": light,
		"base_energy": base_light_energy,
	}


static func apply_state(
	rig: Dictionary,
	is_lit: bool,
	spent: bool = false,
	burn_left: float = -1.0,
	fade_duration: float = 6.0
) -> void:
	if rig.is_empty():
		return
	var body_mat := rig.get("body_mat") as StandardMaterial3D
	var marker_mat := rig.get("marker_mat") as StandardMaterial3D
	var light := rig.get("light") as OmniLight3D
	var base_energy: float = float(rig.get("base_energy", 3.5))

	if is_lit and not spent:
		var fade_t: float = 1.0
		if burn_left >= 0.0 and fade_duration > 0.0 and burn_left < fade_duration:
			fade_t = clampf(burn_left / fade_duration, 0.0, 1.0)
		var ms: float = float(Time.get_ticks_msec())
		var flicker: float = 0.8 + 0.2 * sin(ms * 0.04)
		if burn_left >= 0.0 and burn_left < 8.0:
			flicker *= 0.55 + 0.45 * absf(sin(ms * 0.012))

		var mult: float = ACTIVE_EMISSION_MULT * fade_t * flicker
		if body_mat != null:
			body_mat.albedo_color = ACTIVE_BODY_ALBEDO
			body_mat.roughness = 0.5
			body_mat.emission_enabled = true
			body_mat.emission = ACTIVE_BODY_EMISSION
			body_mat.emission_energy_multiplier = mult
		if marker_mat != null:
			marker_mat.albedo_color = LIT_RING_ALBEDO
			marker_mat.roughness = 0.35
			marker_mat.emission_enabled = true
			marker_mat.emission = LIT_RING_EMISSION
			marker_mat.emission_energy_multiplier = LIT_RING_EMISSION_MULT * (0.4 + 0.6 * fade_t)
		if light != null:
			light.visible = true
			LightBudget.request_energy(light, base_energy * fade_t * flicker)
		return

	if spent:
		if body_mat != null:
			body_mat.albedo_color = SPENT_BODY_ALBEDO
			body_mat.roughness = 0.9
			body_mat.emission_enabled = false
			body_mat.emission_energy_multiplier = 0.0
		if marker_mat != null:
			marker_mat.albedo_color = LIT_RING_ALBEDO
			marker_mat.roughness = 0.35
			marker_mat.emission_enabled = true
			marker_mat.emission = LIT_RING_EMISSION
			marker_mat.emission_energy_multiplier = SPENT_RING_EMISSION_MULT
		if light != null:
			LightBudget.request_energy(light, 0.0)
			light.shadow_enabled = false
			light.visible = false
		return

	# Неактивированный файер (в руке или на полу до поджига)
	if body_mat != null:
		body_mat.albedo_color = UNLIT_BODY_ALBEDO
		body_mat.roughness = 0.65
		body_mat.emission_enabled = false
		body_mat.emission_energy_multiplier = 0.0
	if marker_mat != null:
		marker_mat.albedo_color = LIT_RING_ALBEDO
		marker_mat.roughness = 0.45
		marker_mat.emission_enabled = false
		marker_mat.emission_energy_multiplier = 0.0
	if light != null:
		LightBudget.request_energy(light, 0.0)
		light.shadow_enabled = false
		light.visible = false
