class_name ChunkNode extends StaticBody3D
# 3D-нода одного чанка: меш стен + коллизия + 3 архетипа руды + 3 лёгких слоя декора пола + подсветки жил + жидкости.

var mesh_instance: MeshInstance3D
var collision_shape: CollisionShape3D
var ore_multimesh: MultiMeshInstance3D
var ore_metals_multimesh: MultiMeshInstance3D
var ore_blobs_multimesh: MultiMeshInstance3D
var floor_rocks_multimesh: MultiMeshInstance3D
var floor_dust_multimesh: MultiMeshInstance3D
var floor_details_multimesh: MultiMeshInstance3D
var ore_lights_root: Node3D
var liquid_mesh_instance: MeshInstance3D

var _ore_lights: Array[Dictionary] = []
var _pulse_t: float = 0.0

const ARCH_CRYSTALS: int = 0
const ARCH_METALS: int = 1
const ARCH_BLOBS: int = 2
const DECOR_ROCKS: int = 10
const DECOR_DUST: int = 11
const DECOR_DETAILS: int = 12
const MAX_ORE_LIGHTS_PER_CHUNK: int = 3

static var _meshes: Dictionary = {}
static var _materials: Dictionary = {}

const ORE_SHADER_CODE: String = """
shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;
#include "res://shaders/fog.gdshaderinc"

uniform float emission_energy = 0.46;
uniform float ore_roughness = 0.25;
uniform float ore_metallic = 0.15;
uniform float fog_start = 11.0;
uniform float fog_end = 22.0;

varying vec3 world_pos;
varying float local_y;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	local_y = VERTEX.y;
}

void fragment() {
	float vis = fog_visibility(world_pos.xz, fog_start, fog_end);
	float base_ao = smoothstep(-0.26, 0.20, local_y);
	float tip_glow = mix(0.35, 1.0, base_ao);
	float fresnel = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 2.2);

	float phase = dot(floor(world_pos.xz * 0.65), vec2(2.31, 3.17));
	float pulse = 0.85 + 0.12 * sin(TIME * 1.6 + phase) + 0.04 * sin(TIME * 3.9 + phase * 1.9);

	vec3 rich_col = pow(max(COLOR.rgb, vec3(0.001)), vec3(1.25));

	ALBEDO = COLOR.rgb * mix(0.42, 1.0, base_ao) * vis;
	EMISSION = rich_col * (COLOR.a * emission_energy * pulse) * (tip_glow + fresnel * 0.30) * vis;
	ROUGHNESS = ore_roughness;
	METALLIC = ore_metallic;
	SPECULAR = smoothstep(0.0, 0.25, vis);
}
"""

const DECOR_SHADER_CODE: String = """
shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;
#include "res://shaders/fog.gdshaderinc"

uniform float decor_roughness = 0.90;
uniform float fog_start = 12.0;
uniform float fog_end = 24.0;

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float vis = fog_visibility(world_pos.xz, fog_start, fog_end);
	float spec_fade = smoothstep(0.0, 0.25, vis);
	ALBEDO = COLOR.rgb * vis;
	EMISSION = COLOR.rgb * (COLOR.a * 0.55) * vis;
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

	liquid_mesh_instance = MeshInstance3D.new()
	liquid_mesh_instance.name = "LiquidMesh"
	liquid_mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(liquid_mesh_instance)
	liquid_mesh_instance.owner = self


func _process(delta: float) -> void:
	_pulse_t += delta
	for item in _ore_lights:
		var light := item["node"] as OmniLight3D
		if is_instance_valid(light):
			var ph: float = float(item["phase"])
			var p: float = 0.85 + 0.12 * sin(_pulse_t * 1.6 + ph) + 0.04 * sin(_pulse_t * 3.9 + ph * 1.9)
			light.light_energy = float(item["base"]) * p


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


static func get_ore_mesh(archetype: int) -> Mesh:
	if _meshes.has(archetype):
		return _meshes[archetype] as Mesh
	var mesh: Mesh = null
	match archetype:
		ARCH_CRYSTALS:
			var cyl := CylinderMesh.new()
			cyl.top_radius = 0.015
			cyl.bottom_radius = 0.12
			cyl.height = 0.52
			cyl.radial_segments = 5
			cyl.rings = 1
			mesh = cyl
		ARCH_METALS:
			var box := BoxMesh.new()
			box.size = Vector3(0.26, 0.22, 0.20)
			mesh = box
		_:
			var sph := SphereMesh.new()
			sph.radius = 0.16
			sph.height = 0.28
			sph.radial_segments = 7
			sph.rings = 4
			mesh = sph
	mesh.surface_set_material(0, get_ore_material(archetype))
	_meshes[archetype] = mesh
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
			mat.set_shader_parameter("ore_metallic", 0.18)
		ARCH_METALS:
			mat.set_shader_parameter("emission_energy", float(g.get("ore_emission_metals", 0.22)))
			mat.set_shader_parameter("ore_roughness", 0.24)
			mat.set_shader_parameter("ore_metallic", 0.82)
		_:
			mat.set_shader_parameter("emission_energy", float(g.get("ore_emission_blobs", 0.34)))
			mat.set_shader_parameter("ore_roughness", 0.16)
			mat.set_shader_parameter("ore_metallic", 0.20)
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
		_:
			mat.set_shader_parameter("decor_roughness", 0.86)
	_materials[decor_type] = mat
	return mat


static func _get_ore_mesh() -> CylinderMesh:
	return get_ore_mesh(ARCH_CRYSTALS) as CylinderMesh


func rebuild(data: ChunkData, noise: FastNoiseLite, material: ShaderMaterial, liquid_mat: ShaderMaterial = null, biome: BiomeConfig = null) -> void:
	var result: Dictionary = ChunkMesher.build_chunk(data, noise, biome)

	mesh_instance.mesh = result["mesh"] as ArrayMesh
	if material:
		mesh_instance.material_override = material

	var faces: PackedVector3Array = result["collision_faces"] as PackedVector3Array
	if faces.size() >= 3:
		var shape := ConcavePolygonShape3D.new()
		shape.set_faces(faces)
		collision_shape.shape = shape
	else:
		collision_shape.shape = null

	_apply_ore_layer(ore_multimesh, result, "ore_crystals", "ore_crystal_colors")
	_apply_ore_layer(ore_metals_multimesh, result, "ore_metals", "ore_metal_colors")
	_apply_ore_layer(ore_blobs_multimesh, result, "ore_blobs", "ore_blob_colors")
	_apply_ore_layer(floor_rocks_multimesh, result, "floor_rocks", "floor_rock_colors")
	_apply_ore_layer(floor_dust_multimesh, result, "floor_dust", "floor_dust_colors")
	_apply_ore_layer(floor_details_multimesh, result, "floor_details", "floor_detail_colors")
	_apply_ore_lights(result.get("ore_lights", []))

	rebuild_liquid(data, liquid_mat)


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
	_ore_lights.clear()
	for ch in ore_lights_root.get_children():
		ch.queue_free()

	var db: Variant = _db()
	var g: Dictionary = db.get_world_global() if db != null else {}
	var energy_mult: float = float(g.get("ore_light_energy_mult", 1.15))
	var light_range: float = float(g.get("ore_light_range", 5.0))

	var count: int = mini(lights_data.size(), MAX_ORE_LIGHTS_PER_CHUNK)
	for i in range(count):
		var d: Dictionary = lights_data[i]
		var lpos: Vector3 = d.get("pos", Vector3.ZERO) as Vector3
		var base_energy: float = float(d.get("energy", 0.42)) * energy_mult

		var light := OmniLight3D.new()
		light.position = lpos
		light.light_color = d.get("color", Color.WHITE) as Color
		light.light_energy = base_energy
		light.omni_range = light_range
		light.omni_attenuation = 2.4
		light.shadow_enabled = false
		light.distance_fade_enabled = true
		light.distance_fade_begin = 30.0
		light.distance_fade_length = 8.0
		ore_lights_root.add_child(light)

		var wp: Vector3 = position + lpos
		var ph: float = floorf(wp.x * 0.65) * 2.31 + floorf(wp.z * 0.65) * 3.17
		_ore_lights.append({
			"node": light,
			"base": base_energy,
			"phase": ph,
		})

	set_process(not _ore_lights.is_empty())


func rebuild_liquid(data: ChunkData, liquid_mat: ShaderMaterial) -> void:
	liquid_mesh_instance.mesh = ChunkMesher.build_liquid_mesh(data)
	if liquid_mat:
		liquid_mesh_instance.material_override = liquid_mat


func get_total_ore_instances() -> int:
	var n: int = 0
	for mmi in [ore_multimesh, ore_metals_multimesh, ore_blobs_multimesh]:
		if mmi != null and mmi.multimesh != null:
			n += mmi.multimesh.instance_count
	return n
