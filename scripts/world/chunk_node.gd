class_name ChunkNode extends StaticBody3D

signal wall_geometry_rebuilt

const LightBudget = preload("res://scripts/world/mine_light_budget.gd")

const MineTrace = preload("res://scripts/world/mine_s0_trace.gd")
# 3D-нода одного чанка: меш стен + коллизия + 3 архетипа руды + 3 слоя декора пола + подсветки жил + жидкости + пол чанка.

var mesh_instance: MeshInstance3D
var collision_shape: CollisionShape3D
var ore_multimesh: MultiMeshInstance3D
var ore_metals_multimesh: MultiMeshInstance3D
var ore_blobs_multimesh: MultiMeshInstance3D
var floor_rocks_multimesh: MultiMeshInstance3D
var floor_dust_multimesh: MultiMeshInstance3D
var floor_details_multimesh: MultiMeshInstance3D
var ore_lights_root: Node3D
var ambient_fx_root: Node3D
var liquid_mesh_instance: MeshInstance3D
var floor_body: StaticBody3D
var floor_mesh_instance: MeshInstance3D
var floor_collision_shape: CollisionShape3D

var _ore_lights: Array[Dictionary] = []
var _pulse_t: float = 0.0
var _floor_built: bool = false
var _floor_has_collision: bool = false
var _wall_source: ShaderMaterial
var _wall_liquid_map: ImageTexture
var _last_liquid_hash: int = -1
var _last_liquid_fx_sig: int = -1
const LIQUID_FX_REFRESH_MS: int = 500
var _liquid_fx_next_ms: int
var _pending_liquid_fx: ChunkData
var _lava_steam: Array[GPUParticles3D] = []
var _lava_heat: Array[MeshInstance3D] = []
static var _heat_mesh: QuadMesh
static var _steam_mesh: QuadMesh
static var _steam_process: ParticleProcessMaterial
const HEAT_SHADER_CODE: String = """
shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;
#include "res://shaders/fog.gdshaderinc"
uniform sampler2D scene_color : hint_screen_texture, repeat_disable, filter_linear;
varying vec3 heat_origin;
void vertex() {
	heat_origin = MODEL_MATRIX[3].xyz;
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
}
void fragment() {
	float vis = fog_sample(heat_origin.xz).r * (1.0 - smoothstep(13.0, 20.0, distance(heat_origin.xz, player_world_pos.xz)));
	float fade = 1.0 - smoothstep(12.0, 24.0, distance(CAMERA_POSITION_WORLD, heat_origin));
	float mask = smoothstep(0.0, 0.25, UV.x) * (1.0 - smoothstep(0.75, 1.0, UV.x));
	mask *= smoothstep(0.0, 0.15, UV.y) * (1.0 - smoothstep(0.55, 1.0, UV.y));
	vec2 wave = vec2(sin(UV.y * 24.0 + TIME * 3.2 + sin(UV.x * 12.0)), cos(UV.x * 18.0 - TIME * 2.1 + UV.y * 9.0));
	vec2 offset = wave * vec2(0.003, 0.0015) * mask * fade * vis;
	ALBEDO = texture(scene_color, clamp(SCREEN_UV + offset, vec2(0.001), vec2(0.999))).rgb;
	ALPHA = mask * fade * vis * 0.65;
}
"""
var _well_drips: Array[GPUParticles3D] = []
var _ceiling_drip: Array[MeshInstance3D] = []
static var _ceiling_drip_mesh: QuadMesh
var _drip_stalactite: MeshInstance3D
static var _drip_stalactite_mesh: CylinderMesh
const DRIP_STALACTITE_HEIGHT: float = 0.52
const MAX_DRY_FORMATION_SITES: int = 2
var _dry_formations: Array[MeshInstance3D] = []
static var _formation_meshes: Array[CylinderMesh] = []

const ARCH_CRYSTALS: int = 0
const ARCH_METALS: int = 1
const ARCH_BLOBS: int = 2
const DECOR_ROCKS: int = 10
const DECOR_DUST: int = 11
const DECOR_DETAILS: int = 12
const DECOR_MUSHROOM: int = 13
const MAX_ORE_LIGHTS_PER_CHUNK: int = 5
# The mesher spaces sources at least 5 m apart, so at most one can match.
const ORE_LIGHT_REUSE_DISTANCE_SQ: float = 4.0

static var _meshes: Dictionary = {}
static var _ore_lod_meshes: Dictionary = {}
static var _materials: Dictionary = {}
var _ore_low_detail: bool = false

const ORE_SHADER_CODE: String = """
shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;
#include "res://shaders/fog.gdshaderinc"
global uniform float flashlight_uv;
global uniform vec4 wall_lamp_position_range;
global uniform vec4 wall_lamp_direction_cone;

uniform float emission_energy = 0.46;
uniform float ore_roughness = 0.25;
uniform float ore_metallic = 0.15;
uniform float crystal_optics = 0.0;
uniform float mineral_coat = 0.0;
uniform float fog_start = 11.0;
uniform float fog_end = 22.0;

varying vec3 world_pos;
varying float local_y;
varying vec3 ore_local;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	local_y = VERTEX.y;
	ore_local = VERTEX;
}

void fragment() {
	float vis = fog_visibility(world_pos.xz, fog_start, fog_end);
	float base_ao = smoothstep(-0.26, 0.20, local_y);
	float tip_glow = mix(0.35, 1.0, base_ao);
	float fresnel = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 2.2);

	float phase = dot(floor(world_pos.xz * 0.65), vec2(2.31, 3.17));
	float pulse = 0.85 + 0.12 * sin(TIME * 1.6 + phase) + 0.04 * sin(TIME * 3.9 + phase * 1.9);

	vec3 rich_col = pow(max(COLOR.rgb, vec3(0.001)), vec3(1.25));

	// Opaque crystal optics: preserve depth writes and instancing.
	float footprint = max(length(dFdx(ore_local)), length(dFdy(ore_local)));
	float detail = 1.0 - smoothstep(0.025, 0.10, footprint);
	float bands = sin(dot(ore_local, vec3(19.0, 31.0, -13.0)) + phase);
	float inclusion = smoothstep(0.80, 0.98, bands) * detail * crystal_optics;
	float core = mix(0.82, 1.12, base_ao) * (1.0 - inclusion * 0.22);
	vec3 body = COLOR.rgb * mix(0.42, 1.0, base_ao);
	ALBEDO = body * mix(1.0, core, crystal_optics) * vis;
	float glow_profile = mix(tip_glow + fresnel * 0.30, tip_glow * (0.82 + fresnel * 0.42) * (1.0 - inclusion * 0.18), crystal_optics);
	float uv_beam = 0.0;
	if (flashlight_uv > 0.0 && wall_lamp_position_range.w > 0.0) {
		vec3 ray = world_pos - wall_lamp_position_range.xyz;
		float distance_to_lamp = length(ray);
		float alignment = dot(normalize(ray), wall_lamp_direction_cone.xyz);
		uv_beam = smoothstep(wall_lamp_direction_cone.w, 1.0, alignment)
			* (1.0 - smoothstep(0.0, wall_lamp_position_range.w, distance_to_lamp));
	}
	EMISSION = rich_col * (COLOR.a * emission_energy * pulse + uv_beam) * glow_profile * vis;
	ROUGHNESS = mix(1.0, clamp(ore_roughness + inclusion * 0.19, 0.08, 0.95), vis);
	METALLIC = ore_metallic * vis;
	SPECULAR = mix(0.5, 0.65, crystal_optics) * smoothstep(0.0, 0.25, vis);
	CLEARCOAT = mineral_coat * vis * base_ao;
	CLEARCOAT_ROUGHNESS = 0.16;
}
"""

const DECOR_SHADER_CODE: String = """
shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;
#include "res://shaders/fog.gdshaderinc"

uniform float decor_roughness = 0.90;
uniform bool mushroom_cap = false;
uniform float fog_start = 12.0;
uniform float fog_end = 24.0;

varying vec3 world_pos;
varying float decor_height;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	decor_height = VERTEX.y;
}

void fragment() {
	float vis = fog_visibility(world_pos.xz, fog_start, fog_end);
	float spec_fade = smoothstep(0.0, 0.25, vis);
	ALBEDO = COLOR.rgb * vis;
	EMISSION = COLOR.rgb * (COLOR.a * 0.55) * vis;
	if (mushroom_cap) {
		float cap = smoothstep(0.125, 0.18, decor_height);
		float rim = 1.0 - smoothstep(0.17, 0.24, decor_height);
		ALBEDO *= mix(0.38, 0.85, cap);
		EMISSION *= cap * mix(0.42, 1.45, rim);
	}
	ROUGHNESS = decor_roughness;
	METALLIC = 0.04;
	SPECULAR = spec_fade * 0.30;
}
"""


static func _db() -> Variant:
	var loop := Engine.get_main_loop()
	if loop is SceneTree and (loop as SceneTree).root != null:
		return (loop as SceneTree).root.get_node_or_null("GameDB")
	return null


func _init() -> void:
	collision_layer = 1
	set_process(false)

	mesh_instance = MeshInstance3D.new()
	mesh_instance.name = "Mesh"
	mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_DOUBLE_SIDED
	add_child(mesh_instance)
	mesh_instance.owner = self

	collision_shape = CollisionShape3D.new()
	collision_shape.name = "Collision"
	add_child(collision_shape)
	collision_shape.owner = self

	ore_multimesh = _make_ore_layer("OreCrystals", ARCH_CRYSTALS)
	ore_metals_multimesh = _make_ore_layer("OreMetals", ARCH_METALS)
	ore_blobs_multimesh = _make_ore_layer("OreBlobs", ARCH_BLOBS)

	floor_rocks_multimesh = _make_decor_layer("FloorRocks", DECOR_ROCKS)
	floor_dust_multimesh = _make_decor_layer("FloorDust", DECOR_DUST)
	floor_details_multimesh = _make_decor_layer("FloorDetails", DECOR_DETAILS)

	ore_lights_root = Node3D.new()
	ore_lights_root.name = "OreLights"
	add_child(ore_lights_root)
	ore_lights_root.owner = self

	ambient_fx_root = Node3D.new()
	ambient_fx_root.name = "AmbientFX"
	add_child(ambient_fx_root)
	ambient_fx_root.owner = self

	liquid_mesh_instance = MeshInstance3D.new()
	liquid_mesh_instance.name = "LiquidMesh"
	liquid_mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(liquid_mesh_instance)
	liquid_mesh_instance.owner = self

	floor_body = StaticBody3D.new()
	floor_body.name = "FloorBody"
	floor_body.collision_layer = 2
	floor_body.collision_mask = 0
	add_child(floor_body)
	floor_body.owner = self

	floor_mesh_instance = MeshInstance3D.new()
	floor_mesh_instance.name = "FloorMesh"
	floor_mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	floor_body.add_child(floor_mesh_instance)
	floor_mesh_instance.owner = self

	floor_collision_shape = CollisionShape3D.new()
	floor_collision_shape.name = "FloorCollision"
	floor_body.add_child(floor_collision_shape)
	floor_collision_shape.owner = self


func _process(delta: float) -> void:
	if _pending_liquid_fx != null and Time.get_ticks_msec() >= _liquid_fx_next_ms:
		_refresh_liquid_ambient_fx()
	_pulse_t += delta
	for item in _ore_lights:
		var light := item["node"] as OmniLight3D
		if is_instance_valid(light):
			var ph: float = float(item["phase"])
			var p: float = 0.85 + 0.12 * sin(_pulse_t * 1.6 + ph) + 0.04 * sin(_pulse_t * 3.9 + ph * 1.9)
			LightBudget.request_energy(light, float(item["base"]) * p)


func _make_ore_layer(node_name: String, archetype: int) -> MultiMeshInstance3D:
	var mmi := MultiMeshInstance3D.new()
	mmi.name = node_name
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = get_ore_mesh(archetype)
	mmi.multimesh = mm
	add_child(mmi)
	mmi.owner = self
	return mmi


func _make_decor_layer(node_name: String, decor_type: int) -> MultiMeshInstance3D:
	var mmi := MultiMeshInstance3D.new()
	mmi.name = node_name
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.visibility_range_end = 26.0
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = get_decor_mesh(decor_type)
	mmi.multimesh = mm
	add_child(mmi)
	mmi.owner = self
	return mmi


func set_ore_low_detail(enabled: bool) -> void:
	if enabled == _ore_low_detail or ore_multimesh == null:
		return
	_ore_low_detail = enabled
	ore_multimesh.multimesh.mesh = get_ore_mesh(ARCH_CRYSTALS, enabled)
	ore_blobs_multimesh.multimesh.mesh = get_ore_mesh(ARCH_BLOBS, enabled)


static func get_ore_mesh(archetype: int, low_detail: bool = false) -> Mesh:
	var cache := _ore_lod_meshes if low_detail and archetype != ARCH_METALS else _meshes
	if cache.has(archetype):
		return cache[archetype] as Mesh
	var mesh: Mesh = null
	match archetype:
		ARCH_CRYSTALS:
			var cyl := CylinderMesh.new()
			cyl.top_radius = 0.015
			cyl.bottom_radius = 0.12
			cyl.height = 0.52
			cyl.radial_segments = 4 if low_detail else 5
			cyl.rings = 0 if low_detail else 1
			mesh = cyl
		ARCH_METALS:
			var box := BoxMesh.new()
			box.size = Vector3(0.26, 0.22, 0.20)
			mesh = box
		_:
			var sph := SphereMesh.new()
			sph.radius = 0.16
			sph.height = 0.28
			sph.radial_segments = 5 if low_detail else 7
			sph.rings = 2 if low_detail else 4
			mesh = sph
	mesh.surface_set_material(0, get_ore_material(archetype))
	cache[archetype] = mesh
	return mesh


static func get_decor_mesh(decor_type: int) -> Mesh:
	if _meshes.has(decor_type):
		return _meshes[decor_type] as Mesh
	var mesh: Mesh = null
	match decor_type:
		DECOR_ROCKS:
			var rock := SphereMesh.new()
			rock.radius = 0.10
			rock.height = 0.13
			rock.radial_segments = 4
			rock.rings = 1
			mesh = rock
		DECOR_DUST:
			var mound := CylinderMesh.new()
			mound.top_radius = 0.06
			mound.bottom_radius = 0.24
			mound.height = 0.04
			mound.radial_segments = 5
			mound.rings = 1
			mesh = mound
		DECOR_MUSHROOM:
			var stalk := CylinderMesh.new()
			stalk.top_radius = 0.026
			stalk.bottom_radius = 0.044
			stalk.height = 0.20
			stalk.radial_segments = 6
			stalk.rings = 0
			var cap := SphereMesh.new()
			cap.radius = 0.16
			cap.height = 0.15
			cap.radial_segments = 9
			cap.rings = 4
			var surface := SurfaceTool.new()
			surface.begin(Mesh.PRIMITIVE_TRIANGLES)
			surface.append_from(stalk, 0, Transform3D(Basis.IDENTITY, Vector3(0.0, 0.048, 0.0)))
			surface.append_from(cap, 0, Transform3D(Basis.IDENTITY, Vector3(0.0, 0.17, 0.0)))
			mesh = surface.commit()
		_:
			var det := CylinderMesh.new()
			det.top_radius = 0.02
			det.bottom_radius = 0.055
			det.height = 0.14
			det.radial_segments = 4
			det.rings = 1
			mesh = det
	mesh.surface_set_material(0, get_decor_material(decor_type))
	_meshes[decor_type] = mesh
	return mesh


static func get_ore_material(archetype: int) -> ShaderMaterial:
	if _materials.has(archetype):
		return _materials[archetype] as ShaderMaterial
	var sh := Shader.new()
	sh.code = ORE_SHADER_CODE
	var mat := ShaderMaterial.new()
	mat.shader = sh
	var db: Variant = _db()
	var g: Dictionary = db.get_world_global() if db != null else {}
	match archetype:
		ARCH_CRYSTALS:
			mat.set_shader_parameter("emission_energy", float(g.get("ore_emission_crystals", 0.46)))
			mat.set_shader_parameter("ore_roughness", 0.22)
			mat.set_shader_parameter("ore_metallic", 0.0)
			mat.set_shader_parameter("crystal_optics", 1.0)
			mat.set_shader_parameter("mineral_coat", 0.55)
		ARCH_METALS:
			mat.set_shader_parameter("emission_energy", float(g.get("ore_emission_metals", 0.22)))
			mat.set_shader_parameter("ore_roughness", 0.24)
			mat.set_shader_parameter("ore_metallic", 0.82)
		_:
			mat.set_shader_parameter("emission_energy", float(g.get("ore_emission_blobs", 0.34)))
			mat.set_shader_parameter("ore_roughness", 0.16)
			mat.set_shader_parameter("ore_metallic", 0.0)
			mat.set_shader_parameter("mineral_coat", 0.30)
	_materials[archetype] = mat
	return mat


static func get_decor_material(decor_type: int) -> ShaderMaterial:
	if _materials.has(decor_type):
		return _materials[decor_type] as ShaderMaterial
	var sh := Shader.new()
	sh.code = DECOR_SHADER_CODE
	var mat := ShaderMaterial.new()
	mat.shader = sh
	match decor_type:
		DECOR_DUST:
			mat.set_shader_parameter("decor_roughness", 0.96)
		DECOR_DETAILS:
			mat.set_shader_parameter("decor_roughness", 0.62)
		DECOR_MUSHROOM:
			mat.set_shader_parameter("decor_roughness", 0.91)
			mat.set_shader_parameter("mushroom_cap", true)
		_:
			mat.set_shader_parameter("decor_roughness", 0.86)
	_materials[decor_type] = mat
	return mat


static func _get_ore_mesh() -> CylinderMesh:
	return get_ore_mesh(ARCH_CRYSTALS) as CylinderMesh


func rebuild(data: ChunkData, noise: FastNoiseLite, material: ShaderMaterial, liquid_mat: ShaderMaterial = null, biome: BiomeConfig = null, floor_mat: ShaderMaterial = null) -> void:
	var s0_started: int = MineTrace.start()
	var result: Dictionary = ChunkMesher.build_chunk(data, noise, biome)
	_rebuild_from_result(data, result, material, liquid_mat, floor_mat, s0_started)


func publish_wall_build(data: ChunkData, result: Dictionary, material: ShaderMaterial, liquid_mat: ShaderMaterial, floor_mat: ShaderMaterial) -> void:
	var started: int = MineTrace.start()
	ChunkMesher.publish_mesh(data, result)
	_rebuild_from_result(data, result, material, liquid_mat, floor_mat, started)


func prepare_initial_meshes(data: ChunkData, walls: Dictionary, floor_result: Dictionary) -> void:
	ChunkMesher.publish_mesh(data, walls)
	ChunkMesher.publish_floor_mesh(data, floor_result)
	mesh_instance.mesh = walls["mesh"] as ArrayMesh
	floor_mesh_instance.mesh = floor_result["mesh"] as ArrayMesh


func finish_initial_build(data: ChunkData, walls: Dictionary, floor_result: Dictionary,
		material: ShaderMaterial, liquid_mat: ShaderMaterial, floor_mat: ShaderMaterial) -> void:
	_rebuild_from_result(data, walls, material, liquid_mat, floor_mat, MineTrace.start(), floor_result)


func _rebuild_from_result(data: ChunkData, result: Dictionary, material: ShaderMaterial,
		liquid_mat: ShaderMaterial, floor_mat: ShaderMaterial, s0_started: int, prepared_floor: Dictionary = {}) -> void:
	mesh_instance.mesh = result["mesh"] as ArrayMesh
	if MineTrace.enabled:
		MineTrace.mark(&"wall_mesh", MineTrace.chunk_fields(data.chunk_coord, data.chunk_version))
	if material and material != _wall_source:
		_wall_source = material
		mesh_instance.material_override = material
		_wall_liquid_map = null
		_last_liquid_hash = -1

	var s0_shape: int = MineTrace.start()
	var faces: PackedVector3Array = result["collision_faces"] as PackedVector3Array
	if faces.size() >= 3:
		var shape := ConcavePolygonShape3D.new()
		shape.set_faces(faces)
		collision_shape.shape = shape
	else:
		collision_shape.shape = null
	wall_geometry_rebuilt.emit()

	if s0_shape >= 0:
		MineTrace.span(&"wall_shape", s0_shape, MineTrace.chunk_fields(data.chunk_coord, data.chunk_version))
	if not _floor_built:
		var f_res: Dictionary = ChunkMesher.build_floor_mesh(data) if prepared_floor.is_empty() else prepared_floor
		floor_mesh_instance.mesh = f_res["mesh"] as ArrayMesh
		var s0_floor: int = MineTrace.start()
		var f_faces: PackedVector3Array = f_res["collision_faces"] as PackedVector3Array
		_floor_has_collision = f_faces.size() >= 3
		if _floor_has_collision:
			var f_shape := ConcavePolygonShape3D.new()
			f_shape.set_faces(f_faces)
			floor_collision_shape.shape = f_shape
		else:
			floor_collision_shape.shape = null
		_floor_built = true
		if s0_floor >= 0:
			MineTrace.span(&"floor_shape", s0_floor, MineTrace.chunk_fields(data.chunk_coord, data.chunk_version))
	if floor_mat != null and floor_mesh_instance.material_override != floor_mat:
		floor_mesh_instance.material_override = floor_mat

	var s0_decor: int = MineTrace.start()
	_apply_ore_layer(ore_multimesh, result, "ore_crystals", "ore_crystal_colors")
	_apply_ore_layer(ore_metals_multimesh, result, "ore_metals", "ore_metal_colors")
	_apply_ore_layer(ore_blobs_multimesh, result, "ore_blobs", "ore_blob_colors")
	_apply_ore_layer(floor_rocks_multimesh, result, "floor_rocks", "floor_rock_colors")
	_apply_ore_layer(floor_dust_multimesh, result, "floor_dust", "floor_dust_colors")
	var detail_mesh := get_decor_mesh(DECOR_MUSHROOM if result.get("mushroom_caps", false) else DECOR_DETAILS)
	if floor_details_multimesh.multimesh.mesh != detail_mesh:
		floor_details_multimesh.multimesh.mesh = detail_mesh
	_apply_ore_layer(floor_details_multimesh, result, "floor_details", "floor_detail_colors")
	if s0_decor >= 0:
		MineTrace.span(&"multimesh", s0_decor, MineTrace.chunk_fields(data.chunk_coord, data.chunk_version))
	var s0_lights: int = MineTrace.start()
	_apply_ore_lights(result.get("ore_lights", []))

	if s0_lights >= 0:
		MineTrace.span(&"lights", s0_lights, MineTrace.chunk_fields(data.chunk_coord, data.chunk_version))
	rebuild_liquid(data, liquid_mat, true)
	if s0_started >= 0:
		MineTrace.span(&"rebuild", s0_started, MineTrace.chunk_fields(data.chunk_coord, data.chunk_version))


func set_floor_material(mat: ShaderMaterial) -> void:
	if floor_mesh_instance == null:
		return
	floor_mesh_instance.material_override = mat


func _apply_ore_layer(mmi: MultiMeshInstance3D, result: Dictionary, xf_key: String, col_key: String) -> void:
	if mmi == null:
		return
	var xforms: Array = result.get(xf_key, [])
	var cols: PackedColorArray = result.get(col_key, PackedColorArray())
	var mm: MultiMesh = mmi.multimesh
	mm.instance_count = xforms.size()
	for i in range(xforms.size()):
		mm.set_instance_transform(i, xforms[i] as Transform3D)
		if i < cols.size():
			mm.set_instance_color(i, cols[i])
	mmi.visible = xforms.size() > 0


func _apply_ore_lights(lights_data: Array) -> void:
	if ore_lights_root == null:
		return
	var remaining := _ore_lights
	_ore_lights = []

	var db: Variant = _db()
	var g: Dictionary = db.get_world_global() if db != null else {}
	var energy_mult: float = float(g.get("ore_light_energy_mult", 1.15))
	var light_range: float = float(g.get("ore_light_range", 5.0))

	var count: int = mini(lights_data.size(), MAX_ORE_LIGHTS_PER_CHUNK)
	for i in range(count):
		var d: Dictionary = lights_data[i]
		var lpos: Vector3 = d.get("pos", Vector3.ZERO) as Vector3
		var base_energy: float = float(d.get("energy", 0.42)) * energy_mult
		var ore_material: int = d["material"]
		var color: Color = d.get("color", Color.WHITE)

		var light: OmniLight3D = null
		var phase: float = 0.0
		for index in range(remaining.size()):
			var previous := remaining[index]
			var candidate := previous["node"] as OmniLight3D
			if previous["material"] == ore_material and candidate.position.distance_squared_to(lpos) <= ORE_LIGHT_REUSE_DISTANCE_SQ:
				light = candidate
				phase = float(previous["phase"])
				remaining.remove_at(index)
				break

		if light == null:
			light = OmniLight3D.new()
			light.light_energy = base_energy
			light.omni_attenuation = 2.4
			light.distance_fade_enabled = true
			light.distance_fade_begin = 30.0
			light.distance_fade_length = 8.0
			var wp: Vector3 = position + lpos
			phase = floorf(wp.x * 0.65) * 2.31 + floorf(wp.z * 0.65) * 3.17

		light.position = lpos
		light.light_color = color
		light.omni_range = light_range
		if light.get_parent() == null:
			ore_lights_root.add_child(light)
			LightBudget.register_light(light, 0.6, false)
		_ore_lights.append({
			"node": light,
			"material": ore_material,
			"base": base_energy,
			"phase": phase,
		})

	for previous in remaining:
		var light := previous["node"] as OmniLight3D
		ore_lights_root.remove_child(light)
		light.queue_free()

	set_process(not _ore_lights.is_empty() or _pending_liquid_fx != null)


# Один тексель на узел, включая общий ряд соседних чанков.
static func _wall_liquid_image(data: ChunkData, full_depth: float = 1.25) -> Image:
	var pixels := PackedByteArray()
	pixels.resize(data.liquid_level.size() * 3)
	# Interpolate surface heights, not levels. The mesh uses a nonlinear depth curve.
	var lift := maxf(full_depth - ChunkMesher.LIQUID_SKIN, ChunkMesher.LIQUID_BASIN_LIFT)
	for i in range(data.liquid_level.size()):
		match data.liquid_type[i]:
			ChunkData.LiquidType.WATER:
				pixels[i * 3] = data.liquid_level[i]
				var height := ChunkMesher.liquid_surface_offset(data.liquid_level[i], full_depth)
				pixels[i * 3 + 2] = roundi(255.0 * (height - ChunkMesher.LIQUID_SKIN) / lift)
			ChunkData.LiquidType.LAVA:
				pixels[i * 3 + 1] = data.liquid_level[i]
	return Image.create_from_data(ChunkData.GRID_SIZE, ChunkData.GRID_SIZE, false, Image.FORMAT_RGB8, pixels)


func _update_wall_liquid(data: ChunkData) -> void:
	var s0_started: int = MineTrace.start()
	if _wall_source == null or DisplayServer.get_name() == "headless":
		if s0_started >= 0:
			MineTrace.span(&"wall_liquid_map", s0_started, MineTrace.chunk_fields(data.chunk_coord, data.chunk_version))
		return
	if data.liquid_level.count(0) != data.liquid_level.size():
		var db: Variant = BiomeConfig._db()
		var depth := float(db.get_world_global().get("water_full_depth", 1.25)) if db != null else 1.25
		var image := _wall_liquid_image(data, depth)
		if _wall_liquid_map == null:
			_wall_liquid_map = ImageTexture.create_from_image(image)
			var local := _wall_source.duplicate() as ShaderMaterial
			local.set_shader_parameter("wall_liquid", _wall_liquid_map)
			local.set_shader_parameter("water_height_range", Vector2(ChunkMesher.LIQUID_SKIN,
				maxf(depth - ChunkMesher.LIQUID_SKIN, ChunkMesher.LIQUID_BASIN_LIFT)))
			mesh_instance.material_override = local
		else:
			_wall_liquid_map.update(image)
	elif _wall_liquid_map != null:
		mesh_instance.material_override = _wall_source
		_wall_liquid_map = null
	if s0_started >= 0:
		MineTrace.span(&"wall_liquid_map", s0_started, MineTrace.chunk_fields(data.chunk_coord, data.chunk_version))


func invalidate_liquid_snapshot() -> void:
	# The incoming arrays differed byte for byte. The compact signatures can collide.
	_last_liquid_hash = -1
	_last_liquid_fx_sig = -1


func rebuild_liquid(data: ChunkData, liquid_mat: ShaderMaterial, terrain_changed: bool = false, prepared_arrays: Variant = null) -> void:
	var s0_started: int = MineTrace.start()
	var h: int = _liquid_signature(data)
	if h == _last_liquid_hash:
		if terrain_changed:
			_queue_liquid_ambient_fx(data)
		if liquid_mat != null and liquid_mesh_instance.material_override != liquid_mat:
			liquid_mesh_instance.material_override = liquid_mat
		if s0_started >= 0:
			MineTrace.span(&"rebuild_liquid", s0_started, MineTrace.chunk_fields(data.chunk_coord, data.chunk_version))
		return
	_last_liquid_hash = h
	_update_wall_liquid(data)
	if prepared_arrays == null:
		liquid_mesh_instance.mesh = ChunkMesher.build_liquid_mesh(data)
	else:
		liquid_mesh_instance.mesh = ChunkMesher.publish_liquid_mesh(data, prepared_arrays)
	if liquid_mat:
		liquid_mesh_instance.material_override = liquid_mat
	var fx_sig: int = _liquid_fx_signature(data)
	if terrain_changed or fx_sig != _last_liquid_fx_sig:
		_last_liquid_fx_sig = fx_sig
		_queue_liquid_ambient_fx(data)
	if s0_started >= 0:
		MineTrace.span(&"rebuild_liquid", s0_started, MineTrace.chunk_fields(data.chunk_coord, data.chunk_version))


func _liquid_signature(data: ChunkData) -> int:
	var acc: int = 2166136261
	var types: PackedByteArray = data.liquid_type
	var levels: PackedByteArray = data.liquid_level
	for i in range(types.size()):
		acc = (acc ^ (int(types[i]) * 131 + int(levels[i]))) * 16777619
		acc &= 0x7FFFFFFF
	return acc


func _liquid_fx_signature(data: ChunkData) -> int:
	var acc: int = 2166136261
	var types: PackedByteArray = data.liquid_type
	var levels: PackedByteArray = data.liquid_level
	for i in range(types.size()):
		var t: int = int(types[i])
		if t == ChunkData.LiquidType.NONE:
			continue
		var band: int = 2 if int(levels[i]) >= 190 else (1 if int(levels[i]) >= 80 else 0)
		if t == ChunkData.LiquidType.WATER:
			band = (band << 4) | (int(levels[i]) >> 4)
		acc = (acc ^ (i * 97 + t * 31 + band)) * 16777619
		acc &= 0x7FFFFFFF
	return acc


func _queue_liquid_ambient_fx(data: ChunkData) -> void:
	if ambient_fx_root == null or DisplayServer.get_name() == "headless":
		return
	_pending_liquid_fx = data
	if Time.get_ticks_msec() >= _liquid_fx_next_ms:
		_refresh_liquid_ambient_fx()
	else:
		set_process(true)


func _refresh_liquid_ambient_fx() -> void:
	var started: int = MineTrace.start()
	var data: ChunkData = _pending_liquid_fx
	_pending_liquid_fx = null
	_liquid_fx_next_ms = Time.get_ticks_msec() + LIQUID_FX_REFRESH_MS
	_build_lava_steam(data)
	_build_well_drips(data)
	_update_ceiling_drip(data)
	_update_dry_formations(data)
	set_process(not _ore_lights.is_empty())
	if started >= 0:
		MineTrace.span(&"liquid_fx", started, MineTrace.chunk_fields(data.chunk_coord, data.chunk_version))


func _update_liquid_emitter(fx: GPUParticles3D, pos: Vector3) -> void:
	if fx.emitting and fx.position.is_equal_approx(pos):
		return
	fx.position = pos
	fx.restart()
	fx.emitting = true


func _build_lava_steam(data: ChunkData) -> void:
	var pts: Array[Vector3] = []
	var step: int = 2
	for z in range(0, ChunkData.CHUNK_SIZE, step):
		for x in range(0, ChunkData.CHUNK_SIZE, step):
			if data.get_liquid_type(x, z) != ChunkData.LiquidType.LAVA:
				continue
			if data.get_liquid_level(x, z) < 80:
				continue
			var p := Vector3(float(x) + 0.5, 0.15, float(z) + 0.5)
			var too_close: bool = false
			for q: Vector3 in pts:
				if q.distance_to(p) < 5.0:
					too_close = true
					break
			if too_close:
				continue
			pts.append(p)
			if pts.size() >= 2:
				break
		if pts.size() >= 2:
			break
	# Prefer water/lava contact and hot shore cells within the existing emitter budget.
	var contact := _find_hot_shore(data, true)
	var shore := _find_hot_shore(data, false)
	if contact != Vector3.INF:
		if pts.is_empty():
			pts.append(contact)
		else:
			pts[0] = contact
	if shore != Vector3.INF and (pts.is_empty() or pts[0].distance_to(shore) >= 3.0):
		if pts.size() < 2:
			pts.append(shore)
		else:
			pts[1] = shore
	_update_lava_heat(pts)
	for index in range(pts.size()):
		var p: Vector3 = pts[index]
		if index < _lava_steam.size():
			var existing := _lava_steam[index]
			if not existing.is_in_group("mine_steam") or not existing.position.is_equal_approx(p):
				existing.position = p
				existing.visible = false
				existing.emitting = false
				if not existing.is_in_group("mine_steam"):
					existing.add_to_group("mine_steam")
			continue
		var fx := GPUParticles3D.new()
		fx.name = "LavaSteam"
		fx.position = p
		fx.amount = 10
		fx.lifetime = 2.4
		fx.preprocess = 1.2
		fx.visible = false
		fx.add_to_group("mine_steam")
		fx.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_ensure_steam_resources()
		fx.process_material = _steam_process
		fx.draw_pass_1 = _steam_mesh
		fx.visibility_aabb = AABB(Vector3(-2, -1, -2), Vector3(4, 5, 4))
		fx.add_to_group("ambient_fx")
		ambient_fx_root.add_child(fx)
		fx.emitting = false
		_lava_steam.append(fx)
	for index in range(pts.size(), _lava_steam.size()):
		var unused := _lava_steam[index]
		unused.visible = false
		unused.emitting = false
		if unused.is_in_group("mine_steam"):
			unused.remove_from_group("mine_steam")


func _find_hot_shore(data: ChunkData, wet: bool) -> Vector3:
	const DIRS: Array[Vector2i] = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
	for z in range(1, ChunkData.CHUNK_SIZE - 1):
		for x in range(1, ChunkData.CHUNK_SIZE - 1):
			if data.get_liquid_type(x, z) != ChunkData.LiquidType.LAVA or data.get_liquid_level(x, z) < 80:
				continue
			for d in DIRS:
				var nx: int = x + d.x
				var nz: int = z + d.y
				var kind: int = data.get_liquid_type(nx, nz)
				if wet:
					if kind != ChunkData.LiquidType.WATER or data.get_liquid_level(nx, nz) < 20:
						continue
				else:
					if kind != ChunkData.LiquidType.NONE or data.get_density(nx, nz) >= ChunkData.ISO_LEVEL:
						continue
				var px: float = float(x) + float(d.x) * 0.5
				var pz: float = float(z) + float(d.y) * 0.5
				return Vector3(px, ChunkMesher._floor_y_at(data, px, pz) + 0.25, pz)
	return Vector3.INF


static func _ensure_steam_resources() -> void:
	if _steam_mesh != null:
		return
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = 0.45
	pm.direction = Vector3(0.0, 1.0, 0.0)
	pm.spread = 22.0
	pm.initial_velocity_min = 0.25
	pm.initial_velocity_max = 0.6
	pm.gravity = Vector3(0.0, 0.22, 0.0)
	pm.scale_min = 0.8
	pm.scale_max = 1.5
	pm.turbulence_enabled = true
	pm.turbulence_noise_strength = 0.4
	pm.turbulence_noise_scale = 2.5
	var growth := Curve.new()
	growth.add_point(Vector2(0.0, 0.35))
	growth.add_point(Vector2(0.4, 0.75))
	growth.add_point(Vector2(1.0, 1.0))
	var growth_texture := CurveTexture.new()
	growth_texture.curve = growth
	pm.scale_curve = growth_texture
	var fade := Gradient.new()
	fade.offsets = PackedFloat32Array([0.0, 0.18, 0.55, 1.0])
	fade.colors = PackedColorArray([Color(1, 1, 1, 0), Color.WHITE, Color(1, 1, 1, 0.65), Color(1, 1, 1, 0)])
	var fade_texture := GradientTexture1D.new()
	fade_texture.gradient = fade
	pm.color_ramp = fade_texture
	_steam_process = pm
	var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	for y in range(64):
		for x in range(64):
			var uv := Vector2(float(x), float(y)) / 63.0 * 2.0 - Vector2.ONE
			var detail := 0.83 + 0.10 * sin(uv.x * 12.0 + uv.y * 7.0) + 0.07 * cos(uv.y * 17.0 - uv.x * 9.0)
			var alpha := pow(1.0 - smoothstep(0.05, 1.0, uv.length()), 1.6) * detail
			img.set_pixel(x, y, Color(1.0, 1.0, 1.0, alpha))
	img.generate_mipmaps()
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://shaders/mine_steam.gdshader")
	mat.set_shader_parameter("puff", ImageTexture.create_from_image(img))
	_steam_mesh = QuadMesh.new()
	_steam_mesh.size = Vector2(0.85, 0.85)
	_steam_mesh.material = mat


func _update_lava_heat(pts: Array[Vector3]) -> void:
	if pts.is_empty() and _lava_heat.is_empty():
		return
	if _heat_mesh == null:
		var shader := Shader.new()
		shader.code = HEAT_SHADER_CODE
		var mat := ShaderMaterial.new()
		mat.shader = shader
		mat.render_priority = -2
		_heat_mesh = QuadMesh.new()
		_heat_mesh.size = Vector2(2.4, 1.6)
		_heat_mesh.material = mat
	for index in range(pts.size()):
		if index >= _lava_heat.size():
			var heat := MeshInstance3D.new()
			heat.name = "LavaHeat"
			heat.mesh = _heat_mesh
			heat.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			heat.visibility_range_end = 25.0
			heat.extra_cull_margin = 2.0
			heat.add_to_group("ambient_fx")
			ambient_fx_root.add_child(heat)
			_lava_heat.append(heat)
		_lava_heat[index].position = pts[index] + Vector3(0.0, 0.8, 0.0)
		_lava_heat[index].visible = true
	for index in range(pts.size(), _lava_heat.size()):
		_lava_heat[index].visible = false


func _build_well_drips(data: ChunkData) -> void:
	const DIRS: Array[Vector2i] = [
		Vector2i(1, 0), Vector2i(-1, 0),
		Vector2i(0, 1), Vector2i(0, -1),
	]
	var placed: int = 0
	for z in range(1, ChunkData.CHUNK_SIZE - 1):
		for x in range(1, ChunkData.CHUNK_SIZE - 1):
			if data.get_density(x, z) >= ChunkData.ISO_LEVEL:
				continue
			var wet: bool = data.get_liquid_type(x, z) == ChunkData.LiquidType.WATER and data.get_liquid_level(x, z) >= 80
			for d: Vector2i in DIRS:
				var wx: int = x + d.x
				var wz: int = z + d.y
				if not data.is_valid(wx, wz) or data.get_density(wx, wz) < ChunkData.ISO_LEVEL:
					continue
				var bx: int = wx + d.x
				var bz: int = wz + d.y
				var well: bool = data.get_liquid_type(x, z) == ChunkData.LiquidType.NONE and data.is_valid(bx, bz) and data.get_liquid_type(bx, bz) == ChunkData.LiquidType.WATER and data.get_liquid_level(bx, bz) >= 190
				if not wet and not well:
					continue
				var t := inverse_lerp(float(data.get_density(x, z)), float(data.get_density(wx, wz)), float(ChunkData.ISO_LEVEL))
				var edge := Vector2(x, z) + Vector2(d) * t
				var floor_y := ChunkMesher._floor_y_at(data, edge.x, edge.y)
				var ledge_y := lerpf(floor_y, ChunkMesher._wall_top(floor_y), 1.25 / ChunkMesher.CAP_Y)
				var pos := Vector3(edge.x - d.x * 0.14, ledge_y - 0.06, edge.y - d.y * 0.14)
				_place_well_drip(placed, pos)
				placed += 1
				break
			if placed >= 2:
				return
	for index in range(placed, _well_drips.size()):
		_well_drips[index].emitting = false


func _place_well_drip(index: int, pos: Vector3) -> void:
	if index < _well_drips.size():
		_update_liquid_emitter(_well_drips[index], pos)
		return
	var fx := GPUParticles3D.new()
	fx.name = "WellDrip"
	fx.position = pos
	fx.amount = 1
	fx.lifetime = 1.8
	fx.preprocess = 0.6
	fx.visibility_range_end = 26.0
	fx.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = 0.12
	pm.direction = Vector3(0.0, -1.0, 0.0)
	pm.spread = 8.0
	pm.initial_velocity_min = 0.2
	pm.initial_velocity_max = 0.5
	pm.gravity = Vector3(0.0, -9.8, 0.0)
	pm.scale_min = 0.7
	pm.scale_max = 1.2
	fx.process_material = pm
	var drop := SphereMesh.new()
	drop.radius = 0.025
	drop.height = 0.075
	drop.radial_segments = 4
	drop.rings = 2
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://shaders/cave_wall_fx.gdshader")
	drop.material = mat
	fx.draw_pass_1 = drop
	fx.add_to_group("ambient_fx")
	ambient_fx_root.add_child(fx)
	fx.emitting = true
	_well_drips.append(fx)


func _update_ceiling_drip(data: ChunkData) -> void:
	# A fully wet patch keeps the impact away from the interpolated shoreline.
	for z in range(1, ChunkData.CHUNK_SIZE - 1, 2):
		for x in range(1, ChunkData.CHUNK_SIZE - 1, 2):
			if not (_can_receive_drip(data, x, z) and _can_receive_drip(data, x + 1, z)
					and _can_receive_drip(data, x - 1, z) and _can_receive_drip(data, x, z + 1)
					and _can_receive_drip(data, x, z - 1)):
				continue
			var db: Variant = BiomeConfig._db()
			var depth: float = float(db.get_world_global().get("water_full_depth", 1.25)) if db != null else 1.25
			var floor_y: float = data.get_floor_height(x, z)
			var surface: float = floor_y + ChunkMesher.liquid_surface_offset(data.get_liquid_level(x, z), depth)
			var roof: float = ChunkMesher._wall_top(floor_y)
			var origin: Vector2i = data.chunk_coord * ChunkData.CHUNK_SIZE
			var variation: float = ChunkMesher._decor_hash(origin.x + x, origin.y + z, 541)
			var drip_scale: float = lerpf(0.75, 1.3, variation)
			var source_y: float = roof - DRIP_STALACTITE_HEIGHT * drip_scale
			var impact := Vector3(x, surface + 0.025, z)
			if source_y - impact.y < 0.35:
				continue
			_place_ceiling_drip(impact, source_y - impact.y)
			_place_drip_stalactite(Vector3(x, roof, z), drip_scale)
			return
	for effect: MeshInstance3D in _ceiling_drip:
		effect.hide()
	if is_instance_valid(_drip_stalactite):
		_drip_stalactite.hide()


static func _can_receive_drip(data: ChunkData, x: int, z: int) -> bool:
	return data.get_liquid_type(x, z) == ChunkData.LiquidType.WATER \
		and data.get_liquid_level(x, z) >= 64 and data.get_density(x, z) < ChunkData.ISO_LEVEL


func _place_ceiling_drip(pos: Vector3, fall: float) -> void:
	if _ceiling_drip_mesh == null:
		_ceiling_drip_mesh = QuadMesh.new()
		var mat := ShaderMaterial.new()
		mat.shader = preload("res://shaders/ceiling_drip.gdshader")
		mat.render_priority = 1
		_ceiling_drip_mesh.material = mat
	if _ceiling_drip.is_empty():
		for kind in range(3):
			var effect := MeshInstance3D.new()
			effect.name = "CeilingDrip"
			effect.mesh = _ceiling_drip_mesh
			effect.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			effect.visibility_range_end = 20.0
			effect.extra_cull_margin = ChunkMesher.CAP_Y
			effect.add_to_group("ambient_fx")
			ambient_fx_root.add_child(effect)
			effect.set_instance_shader_parameter("effect_kind", kind)
			_ceiling_drip.append(effect)
	for effect: MeshInstance3D in _ceiling_drip:
		effect.position = pos
		effect.set_instance_shader_parameter("fall_height", fall)
		effect.show()


func _place_drip_stalactite(roof_position: Vector3, height_scale: float) -> void:
	if _drip_stalactite_mesh == null:
		_drip_stalactite_mesh = CylinderMesh.new()
		_drip_stalactite_mesh.top_radius = 0.19
		_drip_stalactite_mesh.bottom_radius = 0.018
		_drip_stalactite_mesh.height = DRIP_STALACTITE_HEIGHT
		_drip_stalactite_mesh.radial_segments = 7
		_drip_stalactite_mesh.rings = 1
		var material := ShaderMaterial.new()
		material.shader = preload("res://shaders/cave_wall_fx.gdshader")
		material.set_shader_parameter("tint", Color(0.28, 0.26, 0.24, 1.0))
		_drip_stalactite_mesh.material = material
	if not is_instance_valid(_drip_stalactite):
		_drip_stalactite = MeshInstance3D.new()
		_drip_stalactite.name = "DripStalactite"
		_drip_stalactite.mesh = _drip_stalactite_mesh
		_drip_stalactite.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_drip_stalactite.visibility_range_end = 20.0
		_drip_stalactite.add_to_group("ambient_fx")
		ambient_fx_root.add_child(_drip_stalactite)
	_drip_stalactite.scale = Vector3(lerpf(1.2, 0.8, (height_scale - 0.75) / 0.55), height_scale, 1.0)
	_drip_stalactite.position = roof_position - Vector3.UP * DRIP_STALACTITE_HEIGHT * height_scale * 0.5
	_drip_stalactite.show()


func _update_dry_formations(data: ChunkData) -> void:
	var placed: int = 0
	var origin: Vector2i = data.chunk_coord * ChunkData.CHUNK_SIZE
	for z in range(1, ChunkData.CHUNK_SIZE - 2):
		if placed >= MAX_DRY_FORMATION_SITES * 2:
			break
		for x in range(1, ChunkData.CHUNK_SIZE - 2):
			var wx: int = origin.x + x
			var wz: int = origin.y + z
			if Vector2(wx, wz).length_squared() < 100.0 or ChunkMesher._decor_hash(wx, wz, 501) > 0.045:
				continue
			if not _is_dry_formation_site(data, x, z):
				continue
			var point := Vector2(x + 0.5, z + 0.5)
			var floor_y: float = ChunkMesher._floor_y_at(data, point.x, point.y)
			var variant: int = mini(2, int(ChunkMesher._decor_hash(wx, wz, 503) * 3.0))
			var yaw: float = ChunkMesher._decor_hash(wx, wz, 509) * TAU
			var ceiling_height: float = lerpf(0.32, 0.84, ChunkMesher._decor_hash(wx, wz, 521))
			var floor_height: float = lerpf(0.22, 0.48, ChunkMesher._decor_hash(wx, wz, 523))
			var roof: float = ChunkMesher._wall_top(floor_y)
			_place_dry_formation(placed, variant, Vector3(point.x, roof - ceiling_height * 0.5, point.y),
				Vector3(0.85, ceiling_height, 0.85), yaw, false)
			_place_dry_formation(placed + 1, (variant + 1) % 3, Vector3(point.x, floor_y + floor_height * 0.5 - 0.04, point.y),
				Vector3(0.9, floor_height, 0.9), yaw + PI * 0.4, true)
			placed += 2
			if placed >= MAX_DRY_FORMATION_SITES * 2:
				break
	for index in range(placed, _dry_formations.size()):
		_dry_formations[index].hide()


static func _is_dry_formation_site(data: ChunkData, x: int, z: int) -> bool:
	for dz in range(2):
		for dx in range(2):
			if data.get_density(x + dx, z + dz) >= ChunkData.ISO_LEVEL \
					or data.get_liquid_type(x + dx, z + dz) != ChunkData.LiquidType.NONE:
				return false
	# Keep ornaments close to the wall and out of the middle of tunnels.
	return data.get_density(x - 1, z) >= ChunkData.ISO_LEVEL \
		or data.get_density(x + 2, z + 1) >= ChunkData.ISO_LEVEL \
		or data.get_density(x, z - 1) >= ChunkData.ISO_LEVEL \
		or data.get_density(x + 1, z + 2) >= ChunkData.ISO_LEVEL


func _place_dry_formation(index: int, variant: int, center: Vector3, axes: Vector3, yaw: float, floor_piece: bool) -> void:
	if _formation_meshes.is_empty():
		var material := ShaderMaterial.new()
		material.shader = preload("res://shaders/cave_wall_fx.gdshader")
		material.set_shader_parameter("tint", Color(0.34, 0.30, 0.27, 1.0))
		for i in range(3):
			var shape := CylinderMesh.new()
			shape.height = 1.0
			shape.top_radius = [0.13, 0.20, 0.28][i]
			shape.bottom_radius = [0.012, 0.05, 0.09][i]
			shape.radial_segments = 5 + i
			shape.rings = 1
			shape.material = material
			_formation_meshes.append(shape)
	if index >= _dry_formations.size():
		var piece := MeshInstance3D.new()
		piece.name = "CaveFormation"
		piece.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		piece.visibility_range_end = 20.0
		piece.add_to_group("ambient_fx")
		ambient_fx_root.add_child(piece)
		_dry_formations.append(piece)
	var piece: MeshInstance3D = _dry_formations[index]
	var basis := Basis(Vector3.UP, yaw)
	if floor_piece:
		basis *= Basis(Vector3.RIGHT, PI)
	piece.mesh = _formation_meshes[variant]
	piece.transform = Transform3D(basis.scaled_local(axes), center)
	piece.show()


func get_total_ore_instances() -> int:
	var n: int = 0
	for mmi in [ore_multimesh, ore_metals_multimesh, ore_blobs_multimesh]:
		if mmi != null and mmi.multimesh != null:
			n += mmi.multimesh.instance_count
	return n
