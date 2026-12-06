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
uniform float pebble_scale = 5.2;
// Сила рельефа: мягкий, без зерна. 0.10..0.20 — лёгкий; больше — рельефнее
uniform float bump_strength = 0.2;

// Биомная палитра пола (задаётся WorldManager._apply_floor_biome_colors)
uniform vec3 color_primary : source_color = vec3(0.22, 0.19, 0.16);
uniform vec3 color_secondary : source_color = vec3(0.13, 0.14, 0.15);
uniform vec3 color_accent : source_color = vec3(0.10, 0.18, 0.20);
uniform float biome_mix = 0.65;
uniform int biome_level = 1;

// Маска покрытия (общая со звуком шагов, см. GroundSurface)
uniform sampler2D ground_mask_tex : repeat_enable, filter_linear;
uniform float ground_mask_tile = 128.0;
uniform vec2 ground_mask_offset = vec2(0.0, 0.0);
uniform float ground_dust_threshold = 0.40;
uniform float ground_slime_threshold = 0.66;
uniform float ground_slime_on = 0.0;
uniform vec3 color_ground_dust : source_color = vec3(0.26, 0.21, 0.15);
uniform vec3 color_ground_slime : source_color = vec3(0.14, 0.30, 0.13);

varying vec3 world_pos;

// ── Градиентный шум (Perlin) с quintic-сглаживанием: никаких блоков ──
vec2 hash2(vec2 p) {
	p = vec2(dot(p, vec2(127.1, 311.7)), dot(p, vec2(269.5, 183.3)));
	return -1.0 + 2.0 * fract(sin(p) * 43758.5453123);
}

float gnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
	float a = dot(hash2(i), f);
	float b = dot(hash2(i + vec2(1.0, 0.0)), f - vec2(1.0, 0.0));
	float c = dot(hash2(i + vec2(0.0, 1.0)), f - vec2(0.0, 1.0));
	float d = dot(hash2(i + vec2(1.0, 1.0)), f - vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y) * 1.4 + 0.5;  // ~0..1
}

float fbm2(vec2 p) {
	return gnoise(p) * 0.65 + gnoise(p * 2.13 + vec2(7.3, 1.9)) * 0.35;
}

// Редкие неровные камешки: одна ячейка на пиксель, форма искажена шумом, размеры разные
float pebbles(vec2 p) {
	vec2 g = p * pebble_scale * 0.30;
	vec2 id = floor(g);
	vec2 f = fract(g) - 0.5;
	vec2 h = hash2(id);
	float present = step(0.70, fract(h.x * 91.7 + h.y * 37.1));  // ~20% ячеек
	vec2 off = h * 0.22;
	float r = 0.08 + 0.16 * fract(h.y * 13.7 + h.x * 5.3);        // разный размер
	// вытянутая и неровная форма вместо идеального круга
	vec2 q = f - off;
	float ang = h.x * 6.2831;
	q = mat2(vec2(cos(ang), -sin(ang)), vec2(sin(ang), cos(ang))) * q;
	q.x *= 0.65 + 0.5 * fract(h.y * 7.1);
	float wob = (gnoise(p * 7.0 + h * 10.0) - 0.5) * 0.10;
	float d = length(q) + wob;
	return (1.0 - smoothstep(r * 0.10, r * 1.15, d)) * present;   // очень мягкий край
}

// Высота поверхности: утоптанная земля — пологие волны + редкие камешки
float floor_height(vec2 p, float detail) {
	float h = gnoise(p * 0.55) * 0.60 + gnoise(p * 1.45 + vec2(3.1, 8.2)) * 0.30 * detail;
	h += pebbles(p) * 0.16 * detail;
	return h;
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 wp = world_pos.xz;
	float cam_dist = length(VERTEX);
	// Мелкие детали гаснут с расстоянием — нет мерцания и «каши» под углом
	float detail = 1.0 - smoothstep(9.0, 22.0, cam_dist);

	// ── Крупные пятна: геология + «утоптанные» зоны ──
	float macro = fbm2(wp * 0.12 * noise_scale);
	float patch_n = gnoise(wp * 0.30 * noise_scale + vec2(11.7, -4.3));
	float worn = smoothstep(0.42, 0.68, gnoise(wp * 0.07 + vec2(-5.0, 9.0)));  // протоптанные полосы

	vec3 stone_base = mix(color_dark, color_base, macro);
	vec3 biome_stone = mix(color_primary, color_secondary, macro);
	vec3 col = mix(stone_base, biome_stone, clamp(biome_mix, 0.0, 1.0));

	// Рыхлая пыль в пониженных местах, светлее и теплее
	float dust_zone = smoothstep(0.45, 0.72, patch_n);
	col = mix(col, color_dust, dust_zone * 0.38);
	// Утоптанные участки чуть темнее и однороднее
	col = mix(col, col * 0.80, worn * 0.45);
	// Акцентный цвет биома — очень крупными размытыми пятнами
	float accent_mask = smoothstep(0.55, 0.85, fbm2(wp * 0.09 + vec2(17.3, -9.1)));
	col = mix(col, color_accent, accent_mask * 0.45);

	// Камешки и лёгкое зерно — только вблизи
	float peb = pebbles(wp);
	col = mix(col, color_pebble * 1.15, peb * 0.35 * detail);
	float grain = gnoise(wp * 5.0) - 0.5;
	col *= 1.0 + grain * 0.10 * detail;

	// ── Биомные вкрапления ──
	vec3 emit = vec3(0.0);
	if (biome_level == 2) {
		float spores = smoothstep(0.80, 0.92, gnoise(wp * 2.2 + 4.0)) * accent_mask;
		emit = vec3(0.14, 0.55, 0.26) * spores * 0.5;
	} else if (biome_level == 3 || biome_level == 5) {
		// Тлеющие трещины: тонкие линии вдоль нулевого уровня шума
		float line = 1.0 - smoothstep(0.0, 0.05, abs(gnoise(wp * 0.35 + 2.0) - 0.5));
		float embers = line * smoothstep(0.55, 0.80, macro);
		emit = (biome_level == 3 ? vec3(0.95, 0.28, 0.04) : vec3(0.75, 0.10, 0.26)) * embers * 0.6;
	} else if (biome_level == 4) {
		float glint = smoothstep(0.86, 0.95, gnoise(wp * 3.1 + 9.0)) * accent_mask;
		emit = vec3(0.45, 0.38, 0.95) * glint * 0.5;
	}

	// ── Покрытие под ногами (та же маска, что слышат шаги) ──
	vec2 ground_uv = (wp + ground_mask_offset) / max(ground_mask_tile, 1.0);
	float ground_n = texture(ground_mask_tex, ground_uv).r;
	float band = 0.05;
	float dust_mask = 1.0 - smoothstep(ground_dust_threshold - band, ground_dust_threshold + band, ground_n);
	float slime_mask = step(0.5, ground_slime_on) * smoothstep(ground_slime_threshold - band, ground_slime_threshold + band, ground_n);
	col = mix(col, color_ground_dust, dust_mask * 0.42);
	col = mix(col, color_ground_slime, slime_mask * 0.55);
	emit += color_ground_slime * slime_mask * 0.10;

	// ── Туман войны ──
	float fog_vis = fog_visibility(world_pos.xz, fog_start, fog_end);
	float spec_fade = smoothstep(0.0, 0.25, fog_vis);

	// ── Мягкий рельеф: 3 выборки высоты, крупный шаг eps — без зерна ──
	float b_amp = bump_strength * detail * (1.0 - slime_mask * 0.8) * (1.0 - dust_mask * 0.4) * fog_vis;
	if (b_amp > 0.004) {
		float eps = 0.15;
		float h0 = floor_height(wp, detail);
		float dhx = (floor_height(wp + vec2(eps, 0.0), detail) - h0) / eps;
		float dhz = (floor_height(wp + vec2(0.0, eps), detail) - h0) / eps;
		vec3 n_w = normalize(vec3(-dhx * b_amp, 1.0, -dhz * b_amp));
		NORMAL = normalize((VIEW_MATRIX * vec4(n_w, 0.0)).xyz);
	}

	ALBEDO = col * fog_vis;
	EMISSION = emit * fog_vis;

	float wet = (biome_level <= 2) ? accent_mask * 0.25 : 0.0;
	float rough = clamp(0.90 - wet + peb * 0.03 - worn * 0.10 + dust_mask * 0.05 - slime_mask * 0.30, 0.20, 0.96);
	ROUGHNESS = mix(1.0, rough, spec_fade);
	METALLIC = (biome_level == 4) ? 0.12 : 0.03;
	SPECULAR = spec_fade * 0.7;
}
