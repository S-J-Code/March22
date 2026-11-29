class_name ChunkNode extends StaticBody3D
# 3D-нода одного чанка: меш стен + коллизия + 3 архетипа руды (кристаллы/металлы/натёки) + меш жидкостей.
#
# Каждый архетип руды — свой MultiMeshInstance3D со своим мешем и материалом (максимум 3 draw call),
# сила свечения конкретной руды упакована в COLOR.a инстанса.

var mesh_instance: MeshInstance3D
var collision_shape: CollisionShape3D
var ore_multimesh: MultiMeshInstance3D          # кристаллы-шпили (историческое имя поля)
var ore_metals_multimesh: MultiMeshInstance3D   # металлические жилы-блоки
var ore_blobs_multimesh: MultiMeshInstance3D    # натёки / кластеры
var liquid_mesh_instance: MeshInstance3D

const ARCH_CRYSTALS: int = 0
const ARCH_METALS: int = 1
const ARCH_BLOBS: int = 2

static var _meshes: Dictionary = {}     # архетип -> Mesh
static var _materials: Dictionary = {}  # архетип -> ShaderMaterial

# Общий туман войны + свечение из COLOR.a. Меняется только ROUGHNESS/METALLIC/EMISSION_ENERGY.
const ORE_SHADER_CODE: String = """
shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;
#include "res://shaders/fog.gdshaderinc"

uniform float emission_energy = 3.2;
uniform float ore_roughness = 0.25;
uniform float ore_metallic = 0.15;
uniform float fog_start = 13.0;
uniform float fog_end = 20.0;

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float vis = fog_visibility(world_pos.xz, fog_start, fog_end);
	ALBEDO = COLOR.rgb * vis;
	// Руда не «висит» в пустоте за радиусом обзора: свечение гасится тем же vis.
	EMISSION = COLOR.rgb * (COLOR.a * emission_energy) * vis;
	ROUGHNESS = ore_roughness;
	METALLIC = ore_metallic;
	SPECULAR = vis;
}
"""


func _init() -> void:
	collision_layer = 1  # WorldWalls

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

	liquid_mesh_instance = MeshInstance3D.new()
	liquid_mesh_instance.name = "LiquidMesh"
	liquid_mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(liquid_mesh_instance)
	liquid_mesh_instance.owner = self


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


# ─── Меши архетипов ───────────────────────────────────────────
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


# ─── Материалы архетипов ──────────────────────────────────────
static func get_ore_material(archetype: int) -> ShaderMaterial:
	if _materials.has(archetype):
		return _materials[archetype] as ShaderMaterial
	var sh := Shader.new()
	sh.code = ORE_SHADER_CODE
	var mat := ShaderMaterial.new()
	mat.shader = sh
	match archetype:
		ARCH_CRYSTALS:
			mat.set_shader_parameter("emission_energy", 3.2)
			mat.set_shader_parameter("ore_roughness", 0.25)
			mat.set_shader_parameter("ore_metallic", 0.15)
		ARCH_METALS:
			# Металл живо блестит в луче фонарика, свечение почти нет (COLOR.a = 0.14)
			mat.set_shader_parameter("emission_energy", 3.2)
			mat.set_shader_parameter("ore_roughness", 0.26)
			mat.set_shader_parameter("ore_metallic", 0.78)
		_:
			mat.set_shader_parameter("emission_energy", 3.2)
			mat.set_shader_parameter("ore_roughness", 0.18)
			mat.set_shader_parameter("ore_metallic", 0.25)
	_materials[archetype] = mat
	return mat


# Обратная совместимость: меш кристаллов.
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


func rebuild_liquid(data: ChunkData, liquid_mat: ShaderMaterial) -> void:
	liquid_mesh_instance.mesh = ChunkMesher.build_liquid_mesh(data)
	if liquid_mat:
		liquid_mesh_instance.material_override = liquid_mat


# Суммарное число кристаллов руды во всех трёх слоях (для тестов/диагностики).
func get_total_ore_instances() -> int:
	var n: int = 0
	for mmi in [ore_multimesh, ore_metals_multimesh, ore_blobs_multimesh]:
		if mmi != null and mmi.multimesh != null:
			n += mmi.multimesh.instance_count
	return n
