extends RefCounted
## Main-thread recorder. Rows are retained in chronological order at export.

const CAPACITY: int = 262144
static var enabled: bool = false
static var level: int = 0
static var seed_value: int = 0
static var _rows: Array = []
static var _written: int = 0
static var _path: String
static var _revision: String
static var _deadline: int
static var _previous_frame_us: int = 0
static var _previous_tick: int = 0
static var _net: Node
static var _draw_started: int


static func configure(net: Node) -> void:
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--mine-s0="):
			_path = arg.trim_prefix("--mine-s0=")
		elif arg.begins_with("--mine-s0-revision="):
			_revision = arg.trim_prefix("--mine-s0-revision=")
		elif arg.begins_with("--mine-s0-seconds="):
			_deadline = maxi(0, int(arg.trim_prefix("--mine-s0-seconds="))) * 1000000
	if _path.is_empty():
		return
	_net = net
	_rows.resize(CAPACITY)
	enabled = true
	if _deadline > 0:
		_deadline += Time.get_ticks_usec()
	net.get_tree().process_frame.connect(_sample_frame)
	net.tree_exiting.connect(finish)
	if DisplayServer.get_name() != "headless":
		RenderingServer.viewport_set_measure_render_time(net.get_tree().root.get_viewport_rid(), true)
		RenderingServer.frame_pre_draw.connect(_draw_begin)
		RenderingServer.frame_post_draw.connect(_draw_end)


static func _draw_begin() -> void:
	_draw_started = start()


static func _draw_end() -> void:
	if not enabled:
		return
	var viewport: RID = _net.get_tree().root.get_viewport_rid()
	span(&"render_frame", _draw_started, {
		"viewport_cpu_ms": RenderingServer.viewport_get_measured_render_time_cpu(viewport),
		"viewport_gpu_ms": RenderingServer.viewport_get_measured_render_time_gpu(viewport),
		"draw_pipelines": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_DRAW),
		"mesh_pipelines": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_MESH),
		"surface_pipelines": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_SURFACE),
		"specialization_pipelines": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_SPECIALIZATION),
	})


static func start() -> int:
	return Time.get_ticks_usec() if enabled else -1


static func span(event: StringName, started: int, fields: Dictionary = {}) -> void:
	if started >= 0 and enabled:
		_write(event, started, Time.get_ticks_usec(), fields)


static func mark(event: StringName, fields: Dictionary = {}) -> void:
	if enabled:
		var now: int = Time.get_ticks_usec()
		_write(event, now, now, fields)


static func _write(event: StringName, started: int, ended: int, fields: Dictionary) -> void:
	_rows[_written % CAPACITY] = [
		event, started, ended, Engine.get_process_frames(), Engine.get_physics_frames(),
		_net.get("mode"), level, seed_value, fields,
	]
	_written += 1


static func _sample_frame() -> void:
	if not enabled:
		return
	var now: int = Time.get_ticks_usec()
	var tick: int = Engine.get_physics_frames()
	if _previous_frame_us > 0:
		_write(&"frame", _previous_frame_us, now, {"physics_steps": tick - _previous_tick})
	_previous_frame_us = now
	_previous_tick = tick
	if _deadline > 0 and now >= _deadline:
		finish()


static func finish() -> void:
	if not enabled:
		return
	enabled = false
	var file := FileAccess.open(_path, FileAccess.WRITE)
	if file == null:
		push_error("Mine S0: cannot write %s (%s)" % [_path, FileAccess.get_open_error()])
		return
	var first: int = maxi(0, _written - CAPACITY)
	file.store_line(JSON.stringify({
		"schema": 1, "revision": _revision, "engine": Engine.get_version_info(),
		"capacity": CAPACITY, "overwritten": first,
		"columns": ["event", "start_us", "end_us", "frame", "physics_tick", "net_mode", "level", "seed", "fields"],
	}))
	for index: int in range(first, _written):
		file.store_line(JSON.stringify(_rows[index % CAPACITY]))
	file.close()
	_rows.clear()


static func chunk_fields(coord: Vector2i, version: int = -1) -> Dictionary:
	return {"x": coord.x, "z": coord.y, "version": version}


static func snapshot_fields(snapshot: Dictionary) -> Dictionary:
	var bytes: int = 0
	for key: String in ["density", "material_id", "liquid_type", "liquid_level"]:
		var payload: Variant = snapshot.get(key)
		if payload is PackedByteArray:
			bytes += payload.size()
	var started: int = start()
	var variant_bytes: int = var_to_bytes(snapshot).size()
	if started >= 0:
		span(&"snapshot_measure_serialize", started, {"variant_bytes": variant_bytes})
	return {
		"x": snapshot.get("coord_x"), "z": snapshot.get("coord_z"),
		"version": snapshot.get("chunk_version"), "snapshot_level": snapshot.get("level"),
		"array_bytes": bytes, "variant_bytes": variant_bytes,
	}
