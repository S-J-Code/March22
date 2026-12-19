extends Node3D

const POOL_SIZE: int = 6
var _emitters: Array[GPUParticles3D] = []
var _free: Array[GPUParticles3D] = []
var _busy_chunks: Dictionary = {}
var _motion: ParticleProcessMaterial
var _puff: QuadMesh


func warmup(camera: Camera3D) -> void:
	if DisplayServer.get_name() == "headless" or not _emitters.is_empty():
		return
	_create_resources()
	for i in range(POOL_SIZE):
		var emitter: GPUParticles3D = _create_emitter()
		emitter.process_material = _motion
		emitter.draw_pass_1 = _puff
		emitter.finished.connect(_on_finished.bind(emitter))
		add_child(emitter)
		_emitters.append(emitter)
		_free.append(emitter)
	if camera != null:
		var emitter: GPUParticles3D = _free.pop_back()
		emitter.global_position = camera.global_position - camera.global_transform.basis.z * 2.5
		emitter.scale = Vector3.ONE * 0.002
		emitter.restart()


func emit_at(coord: Vector2i, at: Vector3) -> void:
	if _free.is_empty() or _busy_chunks.has(coord):
		return
	var emitter: GPUParticles3D = _free.pop_back()
	_busy_chunks[coord] = emitter
	emitter.set_meta("dust_chunk", coord)
	emitter.amount = 9
	emitter.global_position = at
	emitter.restart()


func emit_step(at: Vector3, amount: int) -> void:
	# Leave capacity for a mining impact when footsteps overlap.
	if _free.size() <= 1:
		return
	_emit_untracked(at, clampi(amount, 2, 6))


func emit_impact(at: Vector3, amount: int) -> void:
	if _free.is_empty():
		return
	_emit_untracked(at, clampi(amount, 3, 20))


func _emit_untracked(at: Vector3, amount: int) -> void:
	var emitter: GPUParticles3D = _free.pop_back()
	emitter.amount = amount
	emitter.global_position = at
	emitter.restart()


func _on_finished(emitter: GPUParticles3D) -> void:
	if emitter.has_meta("dust_chunk"):
		_busy_chunks.erase(emitter.get_meta("dust_chunk"))
		emitter.remove_meta("dust_chunk")
	emitter.scale = Vector3.ONE
	_free.append(emitter)


func _create_emitter() -> GPUParticles3D:
	var emitter := GPUParticles3D.new()
	emitter.amount = 9
	emitter.lifetime = 0.55
	emitter.one_shot = true
	emitter.explosiveness = 0.9
	emitter.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	emitter.emitting = false
	return emitter


func _create_resources() -> void:
	var motion := ParticleProcessMaterial.new()
	motion.direction = Vector3.UP
	motion.spread = 85.0
	motion.initial_velocity_min = 0.35
	motion.initial_velocity_max = 1.1
	motion.gravity = Vector3.DOWN * 1.8
	motion.scale_min = 0.45
	var fade := CurveTexture.new()
	fade.curve = Curve.new()
	fade.curve.add_point(Vector2(0.0, 1.0))
	fade.curve.add_point(Vector2(1.0, 0.0))
	motion.scale_curve = fade
	_motion = motion
	var puff := QuadMesh.new()
	puff.size = Vector2(0.25, 0.25)
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://shaders/cave_air_particles.gdshader")
	mat.set_shader_parameter("dust_texture", AtmosphereController._build_dust_texture())
	mat.set_shader_parameter("dust_color", Color(0.65, 0.56, 0.47, 0.46))
	mat.set_shader_parameter("cluster_strength", 0.0)
	puff.material = mat
	_puff = puff
