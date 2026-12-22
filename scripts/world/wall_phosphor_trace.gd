extends RefCounted

# The two texture rows hold position/expiry and the hit surface normal.
const CAPACITY := 8

var _duration: float
var _spacing_squared: float
var _image := Image.create_empty(CAPACITY, 2, false, Image.FORMAT_RGBAF)
var _texture: ImageTexture
var _time := 0.0
var _expires_at := 0.0
var _last_position := Vector3.INF
var _last_normal := Vector3.ZERO
var _slot := 0


func _init(profile: Dictionary) -> void:
	_duration = maxf(0.1, float(profile.get("duration_sec", 2.6)))
	var spacing := maxf(0.05, float(profile.get("spacing", 0.38)))
	_spacing_squared = spacing * spacing
	_image.fill(Color(0.0, 0.0, 0.0, 0.0))
	_texture = ImageTexture.create_from_image(_image)
	RenderingServer.global_shader_parameter_set("wall_phosphor_stamps", _texture)


func add_hit(position: Vector3, normal: Vector3) -> void:
	if _time >= _expires_at or position.distance_squared_to(_last_position) >= _spacing_squared \
			or normal.dot(_last_normal) < 0.85:
		_slot = (_slot + 1) % CAPACITY
		_last_position = position
		_last_normal = normal
	_expires_at = _time + _duration
	_image.set_pixel(_slot, 0, Color(_last_position.x, _last_position.y, _last_position.z, _expires_at))
	_image.set_pixel(_slot, 1, Color(_last_normal.x, _last_normal.y, _last_normal.z, 0.0))
	_texture.update(_image)
	RenderingServer.global_shader_parameter_set("wall_phosphor_clock", Vector2(_time, _duration))


func advance(delta: float) -> void:
	if _time >= _expires_at:
		return
	_time += delta
	var window := _duration if _time < _expires_at else 0.0
	RenderingServer.global_shader_parameter_set("wall_phosphor_clock", Vector2(_time, window))


func clear() -> void:
	RenderingServer.global_shader_parameter_set("wall_phosphor_clock", Vector2.ZERO)
