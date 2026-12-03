class_name SurfaceTerrain extends RefCounted
# Чистая детерминированная функция рельефа и покрытий «Покрова».
# Не кэширует данные при чтении и безопасна для WorkerThreadPool при отдельном
# SurfaceParams на поток (FastNoiseLite не делится между воркерами).

enum SurfaceKind {
	DUST,
	ROCK,
	SCAR_CRUST,
	SPORE_MAT,
}

const CFG_PATH: String = "res://data/surface.json"


class SurfaceParams extends RefCounted:
	var terrain_seed: int = 220322
	var resonance: int = 0
	var anomaly_cfg: Dictionary = {}
	var chunk_size: float = 64.0
	var grid_res: int = 65
	var active_radius: int = 2
	var collision_radius: int = 1
	var perimeter_radius: float = 18000.0
	var base_flat_inner_r: float = 45.0
	var base_flat_outer_r: float = 110.0

	var warp_amp: float = 38.0
	var continental_amp: float = 6.5
	var hill_amp: float = 5.2
	var terrace_step: float = 1.6
	var terrace_sharp: float = 0.35
	var terrace_blend: float = 0.65
	var canyon_depth: float = 18.0
	# Порог переправы через Рубец: bridge_noise выше low..high гасит каньон.
	var bridge_low: float = 0.30
	var bridge_high: float = 0.55

	var warp_noise: FastNoiseLite
	var base_noise: FastNoiseLite
	var hill_noise: FastNoiseLite
	var canyon_noise: FastNoiseLite
	var region_noise: FastNoiseLite
	var bridge_noise: FastNoiseLite
	var patch_noise: FastNoiseLite

	static func create(p_seed: int, cfg: Dictionary = {}, p_resonance: int = 0) -> SurfaceParams:
		var p := SurfaceParams.new()
		p.terrain_seed = p_seed
		p.resonance = clampi(p_resonance, 0, 5)
		var t: Dictionary = {}
		if cfg is Dictionary:
			var raw: Variant = cfg.get("terrain", {})
			if raw is Dictionary:
				t = raw
			var raw_an: Variant = cfg.get("anomalies", {})
			p.anomaly_cfg = SurfaceAnomalies.merged_cfg(raw_an if raw_an is Dictionary else {})
		p.chunk_size = maxf(float(t.get("chunk_size", 64.0)), 8.0)
		p.grid_res = clampi(int(t.get("grid_res", 65)), 9, 129)
		p.active_radius = clampi(int(t.get("active_radius", 2)), 1, 6)
		p.collision_radius = clampi(int(t.get("collision_radius", 1)), 0, p.active_radius)
		p.perimeter_radius = float(t.get("perimeter_radius", 18000.0))
		p.base_flat_inner_r = maxf(float(t.get("base_flat_inner_r", 45.0)), 0.0)
		p.base_flat_outer_r = maxf(float(t.get("base_flat_outer_r", 110.0)), p.base_flat_inner_r + 1.0)

		p.warp_amp = float(t.get("warp_amp", 38.0))
		p.continental_amp = float(t.get("continental_amp", 6.5))
		p.hill_amp = float(t.get("hill_amp", 5.2))
		p.terrace_step = maxf(float(t.get("terrace_step", 1.6)), 0.2)
		p.terrace_sharp = clampf(float(t.get("terrace_sharp", 0.35)), 0.05, 0.49)
		p.terrace_blend = clampf(float(t.get("terrace_blend", 0.65)), 0.0, 1.0)
		p.canyon_depth = float(t.get("canyon_depth", 18.0))
		p.bridge_low = float(t.get("bridge_threshold_low", 0.30))
		p.bridge_high = maxf(float(t.get("bridge_threshold_high", 0.55)), p.bridge_low + 0.05)

		p.warp_noise = _make_noise(p_seed ^ 0x11A1, float(t.get("warp_freq", 0.0035)), FastNoiseLite.FRACTAL_FBM, 2)
		p.base_noise = _make_noise(p_seed ^ 0x22B2, float(t.get("continental_freq", 0.0014)), FastNoiseLite.FRACTAL_FBM, 2)
		p.hill_noise = _make_noise(p_seed ^ 0x33C3, float(t.get("hill_freq", 0.0075)), FastNoiseLite.FRACTAL_FBM, 3)
		p.canyon_noise = _make_noise(p_seed ^ 0x44D4, float(t.get("canyon_freq", 0.0042)), FastNoiseLite.FRACTAL_RIDGED, 2)
		p.region_noise = _make_noise(p_seed ^ 0x55E5, float(t.get("region_freq", 0.0018)), FastNoiseLite.FRACTAL_FBM, 2)
		p.bridge_noise = _make_noise(p_seed ^ 0x66F6, float(t.get("bridge_freq", 0.0065)), FastNoiseLite.FRACTAL_FBM, 2)
		p.patch_noise = _make_noise(p_seed ^ 0x7707, 0.035, FastNoiseLite.FRACTAL_FBM, 2)
		return p

	static func _make_noise(s: int, freq: float, fractal: int, octaves: int) -> FastNoiseLite:
		var n := FastNoiseLite.new()
		n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
		n.seed = s
		n.frequency = freq
		n.fractal_type = fractal
		n.fractal_octaves = octaves
		return n


static func load_cfg() -> Dictionary:
	if not FileAccess.file_exists(CFG_PATH):
		return {}
	var f := FileAccess.open(CFG_PATH, FileAccess.READ)
	if f == null:
		return {}
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	if parsed is Dictionary:
		return parsed
	return {}


static func make_params(p_seed: int, cfg: Dictionary = {}, p_resonance: int = 0) -> SurfaceParams:
	var use_cfg: Dictionary = cfg
	if use_cfg.is_empty():
		use_cfg = load_cfg()
	return SurfaceParams.create(p_seed, use_cfg, p_resonance)


static func height_at(x: float, z: float, p: SurfaceParams) -> float:
	if p == null:
		return 0.0

	# 1. Domain warp — убираем «шумовую» регулярность
	var wx: float = x + p.warp_noise.get_noise_2d(x, z) * p.warp_amp
	var wz: float = z + p.warp_noise.get_noise_2d(x + 91.0, z - 47.0) * p.warp_amp

	# 2. Материковые волны и холмы
	var continental: float = p.base_noise.get_noise_2d(wx, wz)
	var hills: float = p.hill_noise.get_noise_2d(wx, wz)
	var hill_mask: float = smoothstep(-0.2, 0.5, continental)
	var h: float = continental * p.continental_amp + hills * p.hill_amp * hill_mask

	# 3. Слоистые террасы
	h = lerpf(h, _terrace(h, p.terrace_step, p.terrace_sharp), p.terrace_blend)

	# 4. Расщелины («Рубцы») с естественными перемычками.
	# Высота и публичная интенсивность Рубца считаются одной и той же функцией,
	# поэтому шейдер/руды/аномалии всегда совпадают с физикой рельефа.
	h -= scar_intensity_at(x, z, p) * p.canyon_depth

	# 5. Ровная площадка вокруг базы
	var d: float = Vector2(x, z).length()
	var base_mask: float = smoothstep(p.base_flat_inner_r, p.base_flat_outer_r, d)
	h = lerpf(0.0, h, base_mask)

	# 6. Аномалии Покрова: воронка Провала Сущности режет ту же физику,
	# что видит игрок и на которой стоят коллайдеры чанков.
	h += SurfaceAnomalies.height_delta(x, z, p.terrain_seed, p.resonance, p.anomaly_cfg) * base_mask
	return h


# Интенсивность Рубца в точке: 0.0 — ровное плато/перемычка, 1.0 — дно расщелины.
static func scar_intensity_at(x: float, z: float, p: SurfaceParams) -> float:
	if p == null:
		return 0.0
	var wx: float = x + p.warp_noise.get_noise_2d(x, z) * p.warp_amp
	var wz: float = z + p.warp_noise.get_noise_2d(x + 91.0, z - 47.0) * p.warp_amp
	var ridge: float = 1.0 - absf(p.canyon_noise.get_noise_2d(wx, wz))
	var region: float = smoothstep(-0.1, 0.4, p.region_noise.get_noise_2d(x, z))
	var canyon: float = smoothstep(0.955, 0.992, ridge) * region
	# Перемычки: там, где bridge_noise высокий, каньон плавно «сшивается» камнем.
	var bridge: float = smoothstep(p.bridge_low, p.bridge_high, p.bridge_noise.get_noise_2d(x, z))
	canyon *= 1.0 - bridge
	var d: float = Vector2(x, z).length()
	var base_mask: float = smoothstep(p.base_flat_inner_r, p.base_flat_outer_r, d)
	var masked: float = pow(canyon, 1.4) * base_mask
	# Ступенчатые уступы: склон Рубца идёт террасами, а дно остаётся ровным.
	var stepped: float = _terrace(masked, 0.16, 0.10)
	return clampf(lerpf(masked, stepped, 0.6), 0.0, 1.0)


static func normal_at(x: float, z: float, p: SurfaceParams, eps: float = 0.5) -> Vector3:
	var h_l: float = height_at(x - eps, z, p)
	var h_r: float = height_at(x + eps, z, p)
	var h_d: float = height_at(x, z - eps, p)
	var h_u: float = height_at(x, z + eps, p)
	return Vector3(h_l - h_r, 2.0 * eps, h_d - h_u).normalized()


static func slope_deg_at(x: float, z: float, p: SurfaceParams) -> float:
	var n: Vector3 = normal_at(x, z, p)
	return rad_to_deg(acos(clampf(n.y, -1.0, 1.0)))


static func surface_type_at(x: float, z: float, p: SurfaceParams) -> SurfaceKind:
	if p == null:
		return SurfaceKind.DUST
	var h: float = height_at(x, z, p)
	if h < -4.5:
		return SurfaceKind.SCAR_CRUST
	if slope_deg_at(x, z, p) > 26.0:
		return SurfaceKind.ROCK
	var pv: float = p.patch_noise.get_noise_2d(x, z)
	if pv > 0.38:
		return SurfaceKind.SPORE_MAT
	return SurfaceKind.DUST


static func _terrace(h: float, step: float, sharp: float) -> float:
	var t: float = h / step
	var f: float = t - floorf(t)
	return (floorf(t) + smoothstep(0.5 - sharp, 0.5 + sharp, f)) * step
