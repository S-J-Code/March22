class_name BaseGfx extends RefCounted
# Хелперы процедурной графики базы: материалы, меши с shadow_proxy (тень без dither-discard), коллайдеры.


static func solid_mat(color: Color, rough: float = 0.8, metal: float = 0.2, glow: Color = Color.BLACK, glow_energy: float = 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = rough
	m.metallic = metal
	if glow_energy > 0.0:
		m.emission_enabled = true
		m.emission = glow
		m.emission_energy_multiplier = glow_energy
	return m


static func add_box(parent: Node3D, size: Vector3, pos: Vector3, mat: Material, shadow_proxy: bool = false, rot_deg: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	return _add_mesh(parent, mesh, pos, mat, shadow_proxy, rot_deg)


static func add_cyl(parent: Node3D, radius: float, height: float, pos: Vector3, mat: Material, shadow_proxy: bool = false, rot_deg: Vector3 = Vector3.ZERO, top_radius: float = -1.0) -> MeshInstance3D:
	var mesh := CylinderMesh.new()
	mesh.bottom_radius = radius
	mesh.top_radius = radius if top_radius < 0.0 else top_radius
	mesh.height = height
	mesh.radial_segments = 12
	mesh.rings = 1
	return _add_mesh(parent, mesh, pos, mat, shadow_proxy, rot_deg)


static func add_body_box(parent: Node3D, size: Vector3, pos: Vector3, layer: int) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.collision_layer = layer
	body.collision_mask = 0
	body.position = pos
	var col := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	col.shape = shape
	body.add_child(col)
	parent.add_child(body)
	return body


static func _add_mesh(parent: Node3D, mesh: Mesh, pos: Vector3, mat: Material, shadow_proxy: bool, rot_deg: Vector3) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	mi.rotation_degrees = rot_deg
	if shadow_proxy:
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var sh := MeshInstance3D.new()
		sh.mesh = mesh
		sh.position = pos
		sh.rotation_degrees = rot_deg
		sh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
		parent.add_child(sh)
	parent.add_child(mi)
	return mi
