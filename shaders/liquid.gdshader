shader_type spatial;
render_mode blend_mix, cull_disabled, diffuse_burley, specular_schlick_ggx;
#include "res://shaders/fog.gdshaderinc"

uniform float fog_start = 13.0;
uniform float fog_end = 20.0;
uniform float lava_fog_start = 18.0;
uniform float lava_fog_end = 26.0;

varying vec3 world_pos;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float value_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

float fbm(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	mat2 rot = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8));
	for (int i = 0; i < 3; i++) {
		v += a * value_noise(p);
		p = rot * p * 2.05 + vec2(17.1, 31.7);
		a *= 0.5;
	}
	return v;
}

// Высота ряби воды — для процедурных нормалей, на которых «ломаются»
// SSR-отражения фонарика и светящихся жил. Стоячая пещерная вода:
// медленные, тяжёлые волны, а не бурный порог.
float water_wave_h(vec2 p) {
	float a = fbm(p * 0.95 + vec2(TIME * 0.07, TIME * 0.045));
	float b = fbm(p * 1.70 - vec2(TIME * 0.05, -TIME * 0.06));
	return (a + b) * 0.5;
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float is_lava = COLOR.r;
	float level = COLOR.g;

	float vis_lit  = fog_visibility(world_pos.xz, fog_start, fog_end);
	float vis_lava = fog_visibility(world_pos.xz, lava_fog_start, lava_fog_end);
	float fog_vis = mix(vis_lit, vis_lava, is_lava);
	if (fog_vis < 0.01) {
		discard;
	}

	vec2 uv = world_pos.xz;

	// ── Рябь: нужна и нормалям, и границе берега ──
	float w1 = fbm(uv * 0.95 + vec2(TIME * 0.07, TIME * 0.045));
	float w2 = fbm(uv * 1.70 - vec2(TIME * 0.05, -TIME * 0.06));
	float ripple = (w1 + w2) * 0.5;

	// ── Органический берег: шум съедает квадратную границу клетки 1×1 м ──
	// Колодцы под давлением (level > 0.65) остаются ровными: у них стенка из скалы.
	float shore_amp = 0.26 * (1.0 - smoothstep(0.45, 0.70, level));
	float shore_noise = (fbm(uv * 1.15 + vec2(3.7, -2.1)) - 0.5) * shore_amp;
	float eff_level = clamp(level + shore_noise, 0.0, 1.0);
	float edge_mask = mix(smoothstep(0.025, 0.17, eff_level) * smoothstep(0.015, 0.08, level),
		smoothstep(0.10, 0.34, eff_level), is_lava);
	if (edge_mask < 0.01) {
		discard;
	}

	// ── Рябь нормалей воды: SSR-отражения и блики фонаря переливаются на волнах ──
	// Амплитуда маленькая: ровная тяжёлая гладь. В колодце под давлением
	// вода всё же взволнована — там слегка поднимаем отклонение.
	float rip_amp = mix(0.045, 0.07, smoothstep(0.60, 0.95, level));
	if (is_lava < 0.5 && fog_vis > 0.02) {
		float eps = 0.06;
		float h0 = water_wave_h(uv);
		float dhx = (water_wave_h(uv + vec2(eps, 0.0)) - h0) / eps;
		float dhz = (water_wave_h(uv + vec2(0.0, eps)) - h0) / eps;
		vec3 n_base = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
		vec3 n_rip = normalize(n_base + vec3(-dhx * rip_amp, 0.0, -dhz * rip_amp));
		NORMAL = normalize((VIEW_MATRIX * vec4(n_rip, 0.0)).xyz);
	}

	// ── Вода ──
	// Уровень приходит из меша в 0..1: реки/озёра дают максимум ~0.57,
	// вода под давлением в колодце — до 1.0. Поэтому «глубина» и «напор»
	// считаются по своим порогам, а не по общему level.
	float deep_t = smoothstep(0.18, 0.85, eff_level);
	float pressure_t = smoothstep(0.62, 0.96, eff_level);
	vec3 water_shallow = vec3(0.07, 0.24, 0.34);
	vec3 water_deep = vec3(0.015, 0.08, 0.14);
	vec3 water_col = mix(water_shallow, water_deep, deep_t);
	// Тонкая тихая кромка у берега вместо бурной пены (в стоячей воде её почти нет)
	// + слабые буруны только на воде под давлением в колодце.
	float shore_foam = (1.0 - smoothstep(0.10, 0.30, eff_level)) * smoothstep(0.42, 0.72, ripple);
	float well_foam = pressure_t * smoothstep(0.60, 0.82, ripple) * 0.30;
	float foam = clamp(shore_foam + well_foam, 0.0, 1.0);
	water_col = mix(water_col, vec3(0.52, 0.68, 0.76), foam * 0.26);
	// Френель по углу взгляда: гладь ловит холодный глянцевый отблеск фонарика
	// и файеров, поэтому чётко отделяется от плит пола.
	float fres = pow(1.0 - clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0), 3.0);
	water_col += vec3(0.05, 0.09, 0.12) * fres;
	// Вода не светится сама: в темноте вне луча фонарика/файера она чёрная.
	vec3 water_em = vec3(0.0);


	// ── Лава (тёмная корка + светящиеся трещины магмы) ──
	vec2 warp = vec2(
		fbm(uv * 0.9 + vec2(TIME * 0.08, -TIME * 0.06)),
		fbm(uv * 0.9 + vec2(-TIME * 0.07, TIME * 0.09) + vec2(5.2, 1.3))
	);
	float ridge = 1.0 - abs(fbm(uv * 1.35 + warp * 1.4) * 2.0 - 1.0);
	float crack = smoothstep(0.58, 0.92, ridge);
	float hot_core = smoothstep(0.80, 0.98, ridge);

	vec3 crust_col = vec3(0.11, 0.05, 0.04);
	vec3 magma_col = vec3(0.95, 0.26, 0.02);
	vec3 core_col = vec3(1.0, 0.78, 0.20);

	vec3 lava_col = mix(crust_col, magma_col, crack);
	lava_col = mix(lava_col, core_col, hot_core);
	// Квадратичное затухание Emission, чтобы лава полностью гасла в тумане
	vec3 lava_em = lava_col * (crack * 1.35 + hot_core * 1.1) * (fog_vis * fog_vis);

	vec3 final_albedo = mix(water_col, lava_col, is_lava);
	vec3 final_emission = mix(water_em, lava_em, is_lava);
	// Берег полупрозрачный (сквозь него видно каменный пол), к центру вода
	// темнеет и плотнеет — плоский меш читается как «утопленная чаша».
	// Плотность высокая: тонкая плёнка просвечивала плитами и «пропадала».
	float water_alpha = clamp((0.68 + deep_t * 0.24 + fres * 0.12) * edge_mask, 0.0, 0.94);
	float lava_alpha = clamp(edge_mask * 1.15, 0.0, 1.0);
	float final_alpha = mix(water_alpha, lava_alpha, is_lava) * smoothstep(0.0, 0.25, fog_vis);

	ALBEDO = final_albedo * fog_vis;
	EMISSION = final_emission;
	ALPHA = final_alpha;
	ROUGHNESS = mix(0.06, 0.65, is_lava);
	METALLIC = mix(0.12, 0.02, is_lava);
	SPECULAR = mix(0.92, 0.25, is_lava);
}