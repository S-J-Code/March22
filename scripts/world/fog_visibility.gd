class_name FogVisibility extends Node
# Туман войны: 2D line-of-sight по сетке плотностей -> текстура RG8 для шейдеров.
# R = видимость от игрока, G = свет от ракет.

const SIZE: int = 64
const HALF: int = 32
const UPDATE_INTERVAL: float = 0.05
const PLAYER_RADIUS: float = 28.0   # должен быть < HALF
const FLARE_RADIUS: float = 10.0    # = omni_range ракеты
const RAY_STEP: float = 0.5
const FADE_IN: float = 14.0
const FADE_OUT: float = 7.0
const NEAR_IGNORE: float = 0.9      # первые метры луча не упираются в «стену» (игрок у стены)
const ISO: int = ChunkData.ISO_LEVEL

# ─── Отсечение невидимых объектов (Occlusion + Fog culling) ───
const CULL_INTERVAL: float = 0.12      # раз в ~8 кадров, не каждый кадр
const CULL_RADIUS: float = 34.0        # дальше тумана войны — скрываем (PLAYER_RADIUS + запас)
const CULL_BURNING_EXTRA: float = 6.0  # горящие файеры гаснут только совсем далеко

var world_manager: Node  # WorldManager

var _origin: Vector2i = Vector2i.ZERO
var _solid := PackedByteArray()
var _tgt_los := PackedFloat32Array()
var _tgt_lit := PackedFloat32Array()
var _cur_los := PackedFloat32Array()
var _cur_lit := PackedFloat32Array()
var _bytes := PackedByteArray()
var _image: Image
var _tex: ImageTexture
var _last_fog_params: Vector4 = Vector4(NAN, NAN, NAN, NAN)
var _accum: float = 0.0
var _cull_accum: float = 0.0
var culled_hidden: int = 0     # сколько объектов скрыто последним проходом (для тестов)
# Временные вспышки в тумане войны (взрыв динамита): {pos: Vector3, radius: float, time_left: float}
var _temp_lights: Array[Dictionary] = []


func _ready() -> void:
	var n: int = SIZE * SIZE
	_solid.resize(n)
	_tgt_los.resize(n)
	_tgt_lit.resize(n)
	_cur_los.resize(n)
	_cur_lit.resize(n)
	_bytes.resize(n * 2)
	_image = Image.create_from_data(SIZE, SIZE, false, Image.FORMAT_RG8, _bytes)
	_tex = ImageTexture.create_from_image(_image)
	RenderingServer.global_shader_parameter_set("fog_tex", _tex)
	RenderingServer.global_shader_parameter_set("fog_params", Vector4(0, 0, SIZE, 0))


func _process(delta: float) -> void:
	_cull_accum += delta
	if _cull_accum >= CULL_INTERVAL:
		_cull_accum = 0.0
		_update_culling()

	_accum += delta
	if _accum < UPDATE_INTERVAL:
		return
	var dt: float = _accum
	_accum = 0.0

	var player := get_tree().get_first_node_in_group("player") as Node3D
	if player == null or world_manager == null:
		return
	var pp: Vector3 = player.global_position

	_shift_window(Vector2i(roundi(pp.x) - HALF, roundi(pp.z) - HALF))
	_fill_solid()

	_tgt_los.fill(0.0)
	_tgt_lit.fill(0.0)
	_cast(Vector2(pp.x, pp.z), PLAYER_RADIUS, _tgt_los, 1.0, false)

	for f in world_manager.active_flares:
		if not is_instance_valid(f):
			continue
		var k: float = 1.0
		var light := f.get_node_or_null("FlareLight") as OmniLight3D
		if light:
			k = clampf(light.light_energy / 3.5, 0.0, 1.0)
		if k < 0.05:
			continue
		var fp: Vector3 = f.global_position
		_cast(Vector2(fp.x, fp.z), FLARE_RADIUS, _tgt_lit, k, true)

	# Вспышки взрывов: короткий свет в канал G без учёта стен, но гаснущий по радиусу.
	for i in range(_temp_lights.size() - 1, -1, -1):
		var tl: Dictionary = _temp_lights[i]
		tl["time_left"] = float(tl["time_left"]) - dt
		if float(tl["time_left"]) <= 0.0:
			_temp_lights.remove_at(i)
			continue
		var tp: Vector3 = tl["pos"]
		_cast(Vector2(tp.x, tp.z), float(tl["radius"]), _tgt_lit, 1.0, true)

	_blend_and_upload(dt)


# Короткая подсветка тумана войны вокруг точки (взрыв динамита, вспышки).
func add_temp_light(world_pos: Vector3, radius: float, duration: float) -> void:
	if radius <= 0.0 or duration <= 0.0:
		return
	_temp_lights.append({"pos": world_pos, "radius": radius, "time_left": duration})
	# Страховка от накопления вспышек в одном тике.
	while _temp_lights.size() > 8:
		_temp_lights.pop_front()


# ─── Отсечение: прячем то, что за глухой стеной или дальше тумана ───
func force_cull_pass() -> void:
	_update_culling()


func _update_culling() -> void:
	var player := get_tree().get_first_node_in_group("player") as Node3D
	if player == null or world_manager == null:
		return
	var pp: Vector3 = player.global_position
	culled_hidden = 0
	_cull_group("enemies", pp, true)
	_cull_group("lootable_corpses", pp, true)
	_cull_group("world_pickups", pp, true)
	_cull_flares(pp)


func _cull_group(group_name: String, pp: Vector3, use_los: bool) -> void:
	var r2: float = CULL_RADIUS * CULL_RADIUS

	for n in get_tree().get_nodes_in_group(group_name):
		var n3 := n as Node3D

		if n3 == null or not is_instance_valid(n3):
			continue

		var op: Vector3 = n3.global_position

		var hidden: bool

		if Vector2(op.x, op.z).distance_squared_to(
				Vector2(pp.x, pp.z)
		) > r2:
			hidden = true
		else:
			hidden = use_los and not bool(
				world_manager.call("has_grid_los", pp, op)
			)

		culled_hidden += int(hidden)

		n3.visible = not hidden

		# Не допускаем зависания анимации после перехода IDLE -> CHASE
		# у скрытого врага.
		if n is EnemyBase:
			var e := n as EnemyBase

			# set_process отвечает за процедурную анимацию в _process(),
			# а AI продолжает работать через _physics_process().
			e.set_process(not hidden)


func _cull_flares(pp: Vector3) -> void:
	var r2: float = CULL_RADIUS * CULL_RADIUS
	for f in world_manager.get("_spent_flares"):
		var f3 := f as Node3D
		if f3 == null or not is_instance_valid(f3):
			continue
		var op: Vector3 = f3.global_position
		var hidden: bool
		if Vector2(op.x, op.z).distance_squared_to(Vector2(pp.x, pp.z)) > r2:
			hidden = true
		else:
			hidden = not bool(world_manager.call("has_grid_los", pp, op))
		f3.visible = not hidden
		if hidden:
			culled_hidden += 1
	# Горящий файер светит и сквозь поворот — прячем только далёкие
	var r_burn2: float = (CULL_RADIUS + CULL_BURNING_EXTRA) * (CULL_RADIUS + CULL_BURNING_EXTRA)
	for f in world_manager.get("active_flares"):
		var f3 := f as Node3D
		if f3 == null or not is_instance_valid(f3):
			continue
		var op: Vector3 = f3.global_position
		var hidden: bool = Vector2(op.x, op.z).distance_squared_to(Vector2(pp.x, pp.z)) > r_burn2
		f3.visible = not hidden
		if hidden:
			culled_hidden += 1


# Сдвигаем накопленные значения при смене начала окна, чтобы сглаживание не «ехало».
func _shift_window(new_origin: Vector2i) -> void:
	var d: Vector2i = new_origin - _origin
	if d == Vector2i.ZERO:
		return
	var n: int = SIZE * SIZE
	var nl := PackedFloat32Array()
	var nf := PackedFloat32Array()
	nl.resize(n)
	nf.resize(n)
	for z in range(SIZE):
		var oz: int = z + d.y
		if oz < 0 or oz >= SIZE:
			continue
		for x in range(SIZE):
			var ox: int = x + d.x
			if ox < 0 or ox >= SIZE:
				continue
			nl[z * SIZE + x] = _cur_los[oz * SIZE + ox]
			nf[z * SIZE + x] = _cur_lit[oz * SIZE + ox]
	_cur_los = nl
	_cur_lit = nf
	_origin = new_origin


func _fill_solid() -> void:
	# Только кэшированная плотность: чтение не должно генерировать чанки.
	# Если у world_manager нет кэша — фолбэк на глобальный (старое поведение).
	var use_cache: bool = world_manager.has_method("_get_cached_density")
	for z in range(SIZE):
		for x in range(SIZE):
			var gx: int = _origin.x + x
			var gz: int = _origin.y + z
			var d: int = world_manager.call("_get_cached_density", gx, gz) if use_cache else world_manager._get_global_density(gx, gz)
			_solid[z * SIZE + x] = 1 if d >= ISO else 0


func _cast(src: Vector2, radius: float, target: PackedFloat32Array, intensity: float, falloff: bool) -> void:
	var rays: int = int(ceil(TAU * radius * 1.4))
	var steps: int = int(ceil(radius / RAY_STEP))
	for r in range(rays):
		var a: float = TAU * float(r) / float(rays)
		var dir := Vector2(cos(a), sin(a))
		for s in range(steps + 1):
			var d: float = float(s) * RAY_STEP
			var p: Vector2 = src + dir * d
			var nx: int = roundi(p.x) - _origin.x
			var nz: int = roundi(p.y) - _origin.y
			if nx < 0 or nz < 0 or nx >= SIZE or nz >= SIZE:
				break
			var i: int = nz * SIZE + nx
			var v: float = intensity
			if falloff:
				v *= 1.0 - smoothstep(radius * 0.25, radius, d)
			if v > target[i]:
				target[i] = v
			# Клетка стены, в которую упёрся луч, тоже видна, дальше — нет.
			if _solid[i] == 1 and d > NEAR_IGNORE:
				break


func _blend_and_upload(dt: float) -> void:
	var n: int = SIZE * SIZE
	var changed: bool = false
	for i in range(n):
		var c: float = _cur_los[i]
		var t: float = _tgt_los[i]
		c = move_toward(c, t, (FADE_IN if t > c else FADE_OUT) * dt)
		_cur_los[i] = c

		var c2: float = _cur_lit[i]
		var t2: float = _tgt_lit[i]
		c2 = move_toward(c2, t2, (FADE_IN if t2 > c2 else FADE_OUT) * dt)
		_cur_lit[i] = c2

		var b0: int = int(c * 255.0)
		var b1: int = int(c2 * 255.0)
		if _bytes[i * 2] != b0 or _bytes[i * 2 + 1] != b1:
			_bytes[i * 2] = b0
			_bytes[i * 2 + 1] = b1
			changed = true
	# Текстуру грузим в GPU только если хоть один байт реально поменялся.
	if changed:
		_image.set_data(SIZE, SIZE, false, Image.FORMAT_RG8, _bytes)
		_tex.update(_image)
	var params := Vector4(_origin.x, _origin.y, SIZE, 0)
	if params != _last_fog_params:
		_last_fog_params = params
		RenderingServer.global_shader_parameter_set("fog_params", params)


# Пригодится позже для мобов: виден ли объект игроку.
func get_los_at(world_pos: Vector3) -> float:
	var x: int = roundi(world_pos.x) - _origin.x
	var z: int = roundi(world_pos.z) - _origin.y
	if x < 0 or z < 0 or x >= SIZE or z >= SIZE:
		return 0.0
	return _cur_los[z * SIZE + x]
