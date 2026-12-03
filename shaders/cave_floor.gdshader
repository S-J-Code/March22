shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;
#include "res://shaders/fog.gdshaderinc"

uniform float fog_start = 13.0;
uniform float fog_end = 20.0;

uniform vec3 color_base : source_color = vec3(0.13, 0.12, 0.14);
uniform vec3 color_dark : source_color = vec3(0.06, 0.06, 0.08);
uniform vec3 color_dust : source_color = vec3(0.20, 0.17, 0.15);
uniform vec3 color_pebble : source_color = vec3(0.26, 0.24, 0.27);
uniform float noise_scale = 0.9;
uniform float pebble_scale = 4.2;
uniform float bump_strength = 0.34;

// Биомная палитра пола (задаётся WorldManager._apply_floor_biome_colors)
uniform vec3 color_primary : source_color = vec3(0.22, 0.19, 0.16);
uniform vec3 color_secondary : source_color = vec3(0.13, 0.14, 0.15);
uniform vec3 color_accent : source_color = vec3(0.10, 0.18, 0.20);
uniform float biome_mix = 0.65;
// Уровень шахты: 2 — био-споры, 3/5 — тлеющие трещины, 4 — кристальная пыль
uniform int biome_level = 1;

// ── Маска покрытия пола: та же, что слышат шаги и падение предметов ──
// Текстуру и пороги выставляет WorldManager из GroundSurface (единый источник правды).
uniform sampler2D ground_mask_tex : repeat_enable, filter_linear;
uniform float ground_mask_tile = 128.0;
uniform vec2 ground_mask_offset = vec2(0.0, 0.0);
uniform float ground_dust_threshold = 0.40;
uniform float ground_slime_threshold = 0.66;
uniform float ground_slime_on = 0.0;
uniform vec3 color_ground_dust : source_color = vec3(0.26, 0.21, 0.15);
uniform vec3 color_ground_slime : source_color = vec3(0.14, 0.30, 0.13);

varying vec3 world_pos;
varying vec3 world_normal;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

vec2 hash22(vec2 p) {
	float n = hash21(p);
	return vec2(n, hash21(p + n + 19.19));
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
	for (int i = 0; i < 3; i++) {
		v += a * value_noise(p);
		p *= 2.07;
		a *= 0.5;
	}
	return v;
}

// Дешёвая высота рельефа для градиента нормали: только value_noise.
float floor_bump_h(vec2 p) {
	return value_noise(p * 4.5) * 0.55 + value_noise(p * 11.0) * 0.45;
}

// Voronoi: каменные плиты и чёткие трещины на стыках.
// .x — расстояние до границы клетки, .y — идентификатор клетки (0..1)
vec2 voronoi_stone(vec2 x) {
	vec2 n = floor(x);
	vec2 f = fract(x);
	float md = 8.0;
	float md2 = 8.0;
	float cell_id = 0.0;
	for (int j = -1; j <= 1; j++) {
		for (int i = -1; i <= 1; i++) {
			vec2 g = vec2(float(i), float(j));
			vec2 o = hash22(n + g);
			vec2 r = g + o - f;
			float d = dot(r, r);
			if (d < md) {
				md2 = md;
				md = d;
				cell_id = o.x;
			} else if (d < md2) {
				md2 = d;
			}
		}
	}
	float edge = sqrt(md2) - sqrt(md);
	return vec2(edge, cell_id);
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec2 wp = world_pos.xz;

	// ── Крупные геологические пятна + каменные плиты + мелкая галька ──
	float macro = fbm(wp * 0.20);
	vec2 stone = voronoi_stone(wp * 0.85);
	float slab_crack = 1.0 - smoothstep(0.02, 0.11, stone.x);
	float slab_tint = 0.90 + stone.y * 0.22;

	float pebbles = value_noise(wp * 4.5);
	float micro_grit = value_noise(wp * 11.0);
	float accent_mask = smoothstep(0.58, 0.84, fbm(wp * 0.15 + vec2(17.3, -9.1)));

	// ── Сборка цвета: биомный тон + плиты ──
	vec3 stone_base = mix(color_dark, color_base, value_noise(wp * noise_scale) * 0.55
		+ value_noise(wp * noise_scale * 2.4 + vec2(13.4, 7.1)) * 0.30
		+ value_noise(wp * noise_scale * 5.8 + vec2(41.2, 19.8)) * 0.15);
	vec3 biome_stone = mix(color_primary, color_secondary, macro);
	vec3 col = mix(stone_base, biome_stone, clamp(biome_mix, 0.0, 1.0));

	col *= slab_tint;
	col = mix(col, color_accent, accent_mask * 0.55);
	col = mix(col, color_dust, smoothstep(0.58, 0.82, macro) * 0.30);
	col = mix(col, color_pebble, smoothstep(0.62, 0.90, micro_grit) * 0.22);
	col *= 0.88 + pebbles * 0.18 + micro_grit * 0.08;
	col *= 1.0 - slab_crack * 0.42;

	// ── Биомные микро-вкрапления (слабое свечение трещин/пыли) ──
	vec3 emit = vec3(0.0);
	if (biome_level == 2) {
		float spores = smoothstep(0.84, 0.94, value_noise(wp * 3.8)) * accent_mask;
		emit = vec3(0.14, 0.55, 0.26) * spores * 0.55;
	} else if (biome_level == 3 || biome_level == 5) {
		float embers = slab_crack * smoothstep(0.64, 0.85, macro);
		emit = (biome_level == 3 ? vec3(0.95, 0.28, 0.04) : vec3(0.75, 0.10, 0.26)) * embers * 0.65;
	} else if (biome_level == 4) {
		float glint = smoothstep(0.88, 0.96, micro_grit) * accent_mask;
		emit = vec3(0.45, 0.38, 0.95) * glint * 0.55;
	}

	// ── Покрытие под ногами: пятна грязи и слизи по той же маске ──
	vec2 ground_uv = (wp + ground_mask_offset) / max(ground_mask_tile, 1.0);
	float ground_n = texture(ground_mask_tex, ground_uv).r;
	float ground_band = 0.035;
	float dust_mask = 1.0 - smoothstep(ground_dust_threshold - ground_band, ground_dust_threshold + ground_band, ground_n);
	float slime_mask = step(0.5, ground_slime_on) * smoothstep(ground_slime_threshold - ground_band, ground_slime_threshold + ground_band, ground_n);
	col = mix(col, color_ground_dust, dust_mask * 0.45);
	col = mix(col, color_ground_slime, slime_mask * 0.55);
	emit += color_ground_slime * slime_mask * 0.10;

	// ── Туман войны ──
	float fog_vis = fog_visibility(world_pos.xz, fog_start, fog_end);
	float spec_fade = smoothstep(0.0, 0.25, fog_vis);

	// ── Процедурный 3D-рельеф: боковой свет фонарика ловит плиты, трещины и щебень.
	//    На слизи рельеф сглаживается (гладкое мокрое SSR-отражение), в тумане гаснет.
	float b_amp = bump_strength * (1.0 - slime_mask * 0.80) * (1.0 - dust_mask * 0.35) * fog_vis;
	if (b_amp > 0.005) {
		// Градиент берём конечными разницами по дешёвому value_noise
		// (никаких dFdx/dFdy — они давали 2x2-артефакты на трещинах).
		float eps = 0.045;
		float h0 = floor_bump_h(wp);
		float dhx = (floor_bump_h(wp + vec2(eps, 0.0)) - h0) / eps;
		float dhz = (floor_bump_h(wp + vec2(0.0, eps)) - h0) / eps;
		// Бамп ложится ПОВЕРХ реального уклона меша: на склонах пол не
		// затирается обратно в плоский (0, 1, 0).
		vec3 n_w = normalize(world_normal + vec3(-dhx * b_amp, 0.0, -dhz * b_amp));
		NORMAL = normalize((VIEW_MATRIX * vec4(n_w, 0.0)).xyz);
	}

	ALBEDO = col * fog_vis;
	EMISSION = emit * fog_vis;

	float wet = (biome_level <= 2) ? accent_mask * 0.35 : 0.0;
	ROUGHNESS = mix(1.0, clamp(0.88 - wet + slab_crack * 0.12 - micro_grit * 0.08 + dust_mask * 0.06 - slime_mask * 0.30, 0.18, 0.96), spec_fade);
	METALLIC = (biome_level == 4) ? 0.15 : 0.04;
	SPECULAR = spec_fade;
}
