extends RefCounted


static func create() -> GPUParticles3D:
	var particles := GPUParticles3D.new()
	particles.name = "LeakParticles"
	particles.local_coords = false
	particles.emitting = false
	particles.amount = 20
	particles.lifetime = 0.5
	particles.one_shot = false

	var lmat := ParticleProcessMaterial.new()
	lmat.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	lmat.emission_sphere_radius = 0.08
	lmat.direction = Vector3(1, 0.3, 0)
	lmat.spread = 30.0
	lmat.initial_velocity_min = 3.0
	lmat.initial_velocity_max = 5.0
	lmat.gravity = Vector3(0, 1.5, 0)
	lmat.scale_min = 0.3
	lmat.scale_max = 0.7
	lmat.color = Color(0.9, 0.95, 1.0, 0.5)
	particles.process_material = lmat

	var sphere := SphereMesh.new()
	sphere.radius = 0.04
	sphere.height = 0.08
	var leak_mat := StandardMaterial3D.new()
	leak_mat.albedo_color = Color(0.9, 0.95, 1.0, 0.5)
	leak_mat.transparency = StandardMaterial3D.TRANSPARENCY_ALPHA
	sphere.surface_set_material(0, leak_mat)
	particles.draw_pass_1 = sphere
	return particles
