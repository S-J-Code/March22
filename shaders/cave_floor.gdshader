shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;
#include "res://shaders/fog.gdshaderinc"

// «Mid+»: утоптанная рельефная земля (как mid) + дефекты породы:
//  - трещины двух масштабов (настоящие канавки в нормали, не просто тёмные линии)
//  - ямки/провалы с вдавленной нормалью
//  - светлые минеральные прожилки
//  - ржавые подтёки
//  - редкие блёстки минерала
// Вокруг лифта (радиус ~5-9 м) дефекты плавно гаснут, площадка остаётся чистой.

uniform float fog_start = 13.0;
uniform float fog_end = 20.0;

uniform vec3 color_base : source_color = vec3(0.13, 0.12, 0.14);
uniform vec3 color_dark : source_color = vec3(0.06, 0.06, 0.08);
uniform vec3 color_dust : source_color = vec3(0.20, 0.17, 0.15);
uniform vec3 color_pebble : source_color = vec3(0.26, 0.24, 0.27);
uniform float noise_scale = 0.9;
uniform float pebble_scale = 4.2;
uniform float bump_strength = 0.16;
uniform float floor_parallax_depth : hint_range(0.0, 0.06) = 0.035;
uniform float micro_relief : hint_range(0.0, 1.0) = 0.35;
uniform float dampness_strength : hint_range(0.0, 1.0) = 0.55;
// Общая сила дефектов: 0 — выключить трещины/ямки/прожилки, 1 — по умолчанию, 1.5 — много
uniform float defects_amount = 1.0;

uniform vec3 color_primary : source_color = vec3(0.22, 0.19, 0.16);
uniform vec3 color_secondary : source_color = vec3(0.13, 0.14, 0.15);
uniform vec3 color_accent : source_color = vec3(0.10, 0.18, 0.20);
uniform float biome_mix = 0.65;
uniform int biome_level = 1;

uniform sampler2D ground_mask_tex : repeat_enable, filter_linear;
uniform float ground_mask_tile = 128.0;
uniform vec2 ground_mask_offset = vec2(0.0, 0.0);
uniform float ground_dust_threshold = 0.40;
uniform float ground_slime_threshold = 0.66;
uniform float ground_slime_on = 0.0;
uniform vec3 color_ground_dust : source_color = vec3(0.26, 0.21, 0.15);
uniform vec3 color_ground_slime : source_color = vec3(0.14, 0.30, 0.13);

varying vec3 world_pos;

vec2 hash2(vec2 p) {
	p = vec2(dot(p, vec2(127.1, 311.7)), dot(p, vec2(269.5, 183.3)));
	return -1.0 + 2.0 * fract(sin(p) * 43758.5453123);
}

// Градиентный шум: x = значение (~ -0.7..0.7), yz = производная по p
vec3 gnoised(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
	vec2 du = 30.0 * f * f * (f * (f - 2.0) + 1.0);
	vec2 ga = hash2(i);
	vec2 gb = hash2(i + vec2(1.0, 0.0));
	vec2 gc = hash2(i + vec2(0.0, 1.0));
	vec2 gd = hash2(i + vec2(1.0, 1.0));
	float va = dot(ga, f);
	float vb = dot(gb, f - vec2(1.0, 0.0));
	float vc = dot(gc, f - vec2(0.0, 1.0));
	float vd = dot(gd, f - vec2(1.0, 1.0));
	float k = va - vb - vc + vd;
	float v = va + u.x * (vb - va) + u.y * (vc - va) + u.x * u.y * k;
	vec2 d = ga + u.x * (gb - ga) + u.y * (gc - ga) + u.x * u.y * (ga - gb - gc + gd)
		+ du * (u.yx * k + vec2(vb, vc) - va);
	return vec3(v, d);
}

float gnoise(vec2 p) {
	return gnoised(p).x * 1.4 + 0.5;
}

float fbm2(vec2 p) {
	return gnoise(p) * 0.65 + gnoise(p * 2.13 + vec2(7.3, 1.9)) * 0.35;
}

float pebbles(vec2 p) {
	vec2 g = p * pebble_scale * 0.30;
	vec2 id = floor(g);
	vec2 f = fract(g) - 0.5;
	vec2 h = hash2(id);
	float present = step(0.80, fract(h.x * 91.7 + h.y * 37.1));
	vec2 off = h * 0.22;
	float r = 0.08 + 0.16 * fract(h.y * 13.7 + h.x * 5.3);
	vec2 q = f - off;
	float ang = h.x * 6.2831;
	q = mat2(vec2(cos(ang), -sin(ang)), vec2(sin(ang), cos(ang))) * q;
	q.x *= 0.65 + 0.5 * fract(h.y * 7.1);
	float wob = (gnoise(p * 7.0 + h * 10.0) - 0.5) * 0.10;
	float d = length(q) + wob;
	return (1.0 - smoothstep(r * 0.10, r * 1.15, d)) * present;
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 ground_pos = world_pos.xz;
	vec2 wp = ground_pos;
	float cam_dist = length(VERTEX);
	float detail = 1.0 - smoothstep(10.0, 26.0, cam_dist);
	float fine = 1.0 - smoothstep(6.0, 18.0, cam_dist);
	float far_k = 1.0 - smoothstep(16.0, 32.0, cam_dist);
	// Вокруг лифта чисто, дальше дефекты набирают силу
	float away = smoothstep(5.0, 9.5, length(ground_pos)) * defects_amount;

	float fog_vis = fog_visibility(ground_pos, fog_start, fog_end);
	// ── Покрытие под ногами (маска общая со звуком шагов) ──
	vec2 ground_uv = (ground_pos + ground_mask_offset) / max(ground_mask_tile, 1.0);
	float ground_n = texture(ground_mask_tex, ground_uv).r;
	float band = 0.05;
	float dust_mask = 1.0 - smoothstep(ground_dust_threshold - band, ground_dust_threshold + band, ground_n);
	float slime_mask = step(0.5, ground_slime_on) * smoothstep(ground_slime_threshold - band, ground_slime_threshold + band, ground_n);
	float defect_k = away * (1.0 - slime_mask * 0.8);

	float depth = floor_parallax_depth * (1.0 - smoothstep(6.0, 15.0, cam_dist));
	depth *= clamp(away, 0.0, 1.0) * fog_vis * (1.0 - dust_mask * 0.78) * (1.0 - slime_mask);
	if (depth > 0.001) {
		vec3 to_view = normalize((INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz);
		vec2 travel = -to_view.xz / max(to_view.y, 0.55) * depth;
		travel *= smoothstep(0.08, 0.35, to_view.y);
		// Two height samples refine the offset without a per-pixel ray march.
		float first_depth = 1.0 - clamp(gnoise(ground_pos * 4.2 + vec2(5.7, 2.3)), 0.0, 1.0);
		vec2 probe = ground_pos + travel * first_depth;
		float second_depth = 1.0 - clamp(gnoise(probe * 4.2 + vec2(5.7, 2.3)), 0.0, 1.0);
		wp += travel * mix(first_depth, second_depth, 0.5);
	}

	// ── Базовый рельеф: 4 октавы + аналитическая производная ──
	vec3 n0 = gnoised(wp * 0.55);
	vec3 n1 = gnoised(wp * 1.45 + vec2(3.1, 8.2));
	vec3 n2 = gnoised(wp * 4.2 + vec2(5.7, 2.3));
	vec3 n3 = gnoised(wp * 9.5 + vec2(1.3, 7.7));
	float a1 = 0.28 * detail;
	float a2 = 0.15 * fine;
	float a3 = 0.08 * fine;
	vec2 dH = n0.yz * 0.50 * 0.55
		+ n1.yz * a1 * 1.45
		+ n2.yz * a2 * 4.2
		+ n3.yz * a3 * 9.5;
	float hgt = n0.x * 0.5 + n1.x * a1 + n2.x * a2 + n3.x * a3;

	// ── Крупные пятна ──
	float macro = fbm2(ground_pos * 0.12 * noise_scale);
	float patch_n = gnoise(ground_pos * 0.30 * noise_scale + vec2(11.7, -4.3));
	float worn = smoothstep(0.42, 0.68, gnoise(ground_pos * 0.07 + vec2(-5.0, 9.0)));

	vec3 stone_base = mix(color_dark, color_base, macro);
	vec3 biome_stone = mix(color_primary, color_secondary, macro);
	vec3 col = mix(stone_base, biome_stone, clamp(biome_mix, 0.0, 1.0));

	float dust_zone = smoothstep(0.45, 0.72, patch_n);
	col = mix(col, color_dust, dust_zone * 0.38);
	col = mix(col, col * 0.80, worn * 0.40);
	float accent_mask = smoothstep(0.55, 0.85, fbm2(ground_pos * 0.09 + vec2(17.3, -9.1)));
	col = mix(col, color_accent, accent_mask * 0.45);

	col *= 1.0 + hgt * 0.55 * detail;
	float peb = pebbles(wp);
	col = mix(col, color_pebble * 1.15, peb * 0.35 * detail);

	// ── Ржавые подтёки: вытянутые пятна вдоль одного направления ──
	vec2 rp = mat2(vec2(0.82, -0.57), vec2(0.57, 0.82)) * wp;
	float stain = smoothstep(0.60, 0.82, gnoise(vec2(rp.x * 0.30 + 3.0, rp.y * 0.07)));
	col = mix(col, col * vec3(1.55, 0.88, 0.55), stain * 0.55 * defect_k);

	// ── ДЕФЕКТЫ: трещины, прожилки (мало шума в отдельной ветке) ──
	float crack = 0.0;
	float vein = 0.0;
	vec2 d_crack = vec2(0.0);
	if (far_k * defect_k > 0.01) {
		vec2 wq = wp + vec2(n0.x, n1.x) * 1.8;   // лёгкий изгиб линий переиспользует уже посчитанный шум
		float zA = smoothstep(0.50, 0.70, gnoise(wp * 0.045 + vec2(31.0, 7.0)));
		float zB = smoothstep(0.42, 0.62, gnoise(wp * 0.075 + vec2(-13.0, 22.0)));
		float widen = 1.0 - far_k;

		// Крупные трещины: нулевая изолиния шума
		vec3 cA = gnoised(wq * 0.17 + vec2(4.0, 9.0));
		float wA = 0.030 + 0.04 * widen;
		float tA = clamp(abs(cA.x) / wA, 0.0, 1.0);
		float cvA = 1.0 - tA * tA * (3.0 - 2.0 * tA);
		vec2 dcA = -(6.0 * tA * (1.0 - tA) / wA) * sign(cA.x) * cA.yz * 0.17;

		// Мелкая сеть трещин
		vec3 cB = gnoised(wq * 0.52 + vec2(-6.0, 14.0));
		float wB = 0.050 + 0.05 * widen;
		float tB = clamp(abs(cB.x) / wB, 0.0, 1.0);
		float cvB = 1.0 - tB * tB * (3.0 - 2.0 * tB);
		vec2 dcB = -(6.0 * tB * (1.0 - tB) / wB) * sign(cB.x) * cB.yz * 0.52;

		float k = far_k * defect_k;
		crack = clamp(cvA * zA + 0.6 * cvB * zB, 0.0, 1.0) * k;
		d_crack = (dcA * zA + 0.6 * dcB * zB) * k;

		// Светлые минеральные прожилки
		vec3 vv = gnoised(wq * 0.26 + vec2(5.0, 17.0));
		float tv = clamp(abs(vv.x) / 0.018, 0.0, 1.0);
		float vzone = smoothstep(0.45, 0.65, gnoise(wp * 0.06 + vec2(2.0, -8.0)));
		vein = (1.0 - tv * tv * (3.0 - 2.0 * tv)) * vzone * k;
	}
	dH += -0.18 * d_crack;           // трещина — канавка

	// ── Ямки/провалы: одна ячейка на пиксель, овальные, с вдавленной нормалью ──
	float pit = 0.0;
	{
		const float CS = 5.0;
		vec2 g = wp / CS;
		vec2 id = floor(g);
		vec2 f = fract(g);
		vec2 h = hash2(id);
		float present = step(0.84, fract(h.x * 91.7 + h.y * 37.1));
		vec2 center = vec2(0.5) + h * 0.25;
		vec2 q = (f - center) * CS;
		float R = CS * (0.07 + 0.10 * fract(h.y * 13.7 + h.x * 5.3));
		float ex = 0.70 + 0.60 * fract(h.x * 7.1 + h.y * 3.3);
		float dist2 = ex * ex * q.x * q.x + q.y * q.y;
		float bowl = max(1.0 - dist2 / (R * R), 0.0);
		float pk = present * detail * defect_k;
		pit = bowl * bowl * pk;
		dH += 4.0 * 0.55 * bowl * vec2(ex * ex * q.x, q.y) / (R * R) * pk;
	}

	// ── Цвет дефектов ──
	col = mix(col, col * 0.22, clamp(crack, 0.0, 1.0) * 0.85);
	col = mix(col, col * 0.55, pit * 0.9);
	col = mix(col, col * 0.6 + vec3(0.30, 0.28, 0.25), vein * 0.65);

	// ── Блёстки минерала: мелкие точки, видны только вблизи ──
	vec2 fp = wp * 5.0;
	vec2 fid = floor(fp);
	vec2 fh = hash2(fid);
	float fpresent = step(0.93, fract(fh.x * 53.1 + fh.y * 17.3));
	float fd = length(fract(fp) - 0.5 - fh * 0.28);
	float fleck = (1.0 - smoothstep(0.04, 0.10, fd)) * fpresent * fine * away;
	col = mix(col, mix(color_accent * 3.0, vec3(0.8), 0.4), fleck * 0.7);

	// ── Биомные вкрапления и свечение трещин ──
	vec3 emit = vec3(0.0);
	float crack_hot = smoothstep(0.55, 1.0, crack);
	vec3 sparkle = mix(color_accent, vec3(1.0), 0.3);
	if (biome_level == 2) {
		float spores = smoothstep(0.80, 0.92, gnoise(wp * 2.2 + 4.0)) * accent_mask;
		emit = vec3(0.14, 0.55, 0.26) * (spores * 0.5 + crack_hot * 0.18);
		emit += sparkle * fleck * 0.5;
	} else if (biome_level == 3 || biome_level == 5) {
		vec3 lava_col = biome_level == 3 ? vec3(0.95, 0.28, 0.04) : vec3(0.75, 0.10, 0.26);
		float line = 1.0 - smoothstep(0.0, 0.05, abs(gnoise(wp * 0.35 + 2.0) - 0.5));
		float embers = line * smoothstep(0.55, 0.80, macro);
		float pulse = 0.75 + 0.25 * sin(TIME * 1.5 + wp.x * 0.3 + wp.y * 0.2);
		emit = lava_col * (embers * 0.30 + crack_hot * 0.95 * pulse);
	} else if (biome_level == 4) {
		float glint = smoothstep(0.86, 0.95, gnoise(wp * 3.1 + 9.0)) * accent_mask;
		emit = vec3(0.45, 0.38, 0.95) * (glint * 0.5 + crack_hot * 0.35);
		emit += sparkle * fleck * 0.7;
	}

	// ── Липкое покрытие, пыль, слизь ──
	col = mix(col, color_ground_dust, dust_mask * 0.42);
	col = mix(col, color_ground_slime, slime_mask * 0.55);
	emit += color_ground_slime * slime_mask * 0.10;

	// ── Туман войны ──
	float spec_fade = smoothstep(0.0, 0.25, fog_vis);

	// Damp patches are visual only; keep the gameplay ground mask unchanged.
	float damp_patch = smoothstep(0.55, 0.78, patch_n + n0.x * 0.15);
	float damp = (biome_level <= 2 || biome_level == 4) ? damp_patch * dampness_strength : 0.0;
	damp = max(damp * (1.0 - dust_mask * 0.85), slime_mask * 0.75);
	col *= mix(vec3(1.0), vec3(0.68, 0.75, 0.80), damp);
	float footprint = max(length(dFdx(ground_pos)), length(dFdy(ground_pos)));
	float micro_fade = 1.0 - smoothstep(0.025, 0.09, footprint);
	vec3 micro = gnoised(wp * 19.0 + vec2(2.8, 13.1));
	dH += micro.yz * micro_relief * micro_fade * (1.0 - damp * 0.65) * 0.45;

	// ── Нормаль из аналитической производной ──
	float b_amp = bump_strength * 2.0 * (1.0 - slime_mask * 0.8) * (1.0 - dust_mask * 0.35) * fog_vis;
	if (b_amp > 0.004) {
		vec3 n_w = normalize(vec3(-dH.x * b_amp, 1.0, -dH.y * b_amp));
		NORMAL = normalize((VIEW_MATRIX * vec4(n_w, 0.0)).xyz);
	}

	// Мелкое природное зерно и пятнистость: слегка меняют тон и roughness,
	// но не осветляют материал и не затрагивают туман войны.
	float grain_a = gnoise(wp * 12.5 + vec2(19.2, 4.7));
	float grain_b = gnoise(wp * 27.0 + vec2(-7.4, 13.6));
	float micro_grain = clamp((grain_a - 0.5) * 0.075 + (grain_b - 0.5) * 0.035, -0.045, 0.045);
	col *= 1.0 + micro_grain;
	col = mix(col, col * 0.88, smoothstep(0.72, 0.90, grain_a) * 0.10 * detail);

	ALBEDO = col * fog_vis;
	EMISSION = emit * fog_vis;

	float wet = (biome_level <= 2) ? accent_mask * 0.25 : 0.0;
	float rough = clamp(0.90 - wet + peb * 0.03 - worn * 0.10 + dust_mask * 0.05 - slime_mask * 0.30
		+ crack * 0.06 - vein * 0.25 - fleck * 0.35
		+ (grain_b - 0.5) * 0.06, 0.18, 0.96);
	rough = mix(rough, min(rough, 0.27), damp);
	ROUGHNESS = mix(1.0, rough, spec_fade);
	CLEARCOAT = damp * spec_fade * 0.48;
	CLEARCOAT_ROUGHNESS = 0.28;
	METALLIC = ((biome_level == 4) ? 0.12 : 0.03) * spec_fade;
	SPECULAR = spec_fade * 0.7;
}
