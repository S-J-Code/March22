shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

// Высоты чанка: FORMAT_RF, (grid_res + 2)^2, рамка в 1 пиксел с каждой стороны,
// чтобы вертексный шейдер считал нормали на стыках чанков без разрывов.
uniform sampler2D height_tex : filter_nearest, repeat_disable;
uniform vec2 chunk_origin = vec2(0.0, 0.0);
uniform float chunk_size = 64.0;
uniform int grid_res = 65;

uniform sampler2D cloud_tex : repeat_enable, filter_linear;
uniform vec2 wind_dir = vec2(1.0, 0.3);
uniform float wind_speed = 2.0;
uniform float cloud_uv_scale = 0.004;

// Фаза 5: единый источник ветра (WeatherManager пишет global_shader_parameter
// "wind"), чтобы облачные тени, частицы и погода жили в одном потоке.
global uniform vec2 wind;
// «Дыхание» Сущности: кольцо эмиссии, бегущее по рельефу от точки.
uniform vec3 breath_origin = vec3(0.0, 0.0, 0.0);
uniform float breath_progress = 10.0;
uniform float breath_strength : hint_range(0.0, 2.0) = 0.0;
uniform float breath_radius = 420.0;

uniform vec3 dust_col : source_color = vec3(0.45, 0.33, 0.24);
uniform vec3 rock_col : source_color = vec3(0.22, 0.20, 0.22);
uniform vec3 scar_col : source_color = vec3(0.90, 0.20, 0.35);
uniform float scar_amount : hint_range(0.0, 1.0) = 0.0;
uniform float pool_depth_start = -2.0;
uniform float pool_depth_end = -14.0;

varying vec3 wpos;
varying vec3 wnormal;

float fetch_h(ivec2 cell_with_border) {
	return texelFetch(height_tex, cell_with_border, 0).r;
}

void vertex() {
	float cell_step = chunk_size / float(max(grid_res - 1, 1));
	int gx = clamp(int(round(VERTEX.x / max(cell_step, 0.0001))), 0, grid_res - 1);
	int gz = clamp(int(round(VERTEX.z / max(cell_step, 0.0001))), 0, grid_res - 1);

	// В height_tex координаты сдвинуты на +1 из-за 1-пиксельной рамки
	ivec2 p = ivec2(gx + 1, gz + 1);
	float h = fetch_h(p);
	float hl = fetch_h(p - ivec2(1, 0));
	float hr = fetch_h(p + ivec2(1, 0));
	float hd = fetch_h(p - ivec2(0, 1));
	float hu = fetch_h(p + ivec2(0, 1));

	VERTEX.y = h;
	NORMAL = normalize(vec3(hl - hr, 2.0 * cell_step, hd - hu));
	wnormal = normalize(MODEL_NORMAL_MATRIX * NORMAL);
	wpos = vec3(chunk_origin.x + VERTEX.x, h, chunk_origin.y + VERTEX.z);
}

void fragment() {
	vec3 n = normalize(wnormal);
	float slope = 1.0 - clamp(n.y, 0.0, 1.0);
	float rockness = smoothstep(0.12, 0.36, slope);

	// Слоистая порода: крупные пласты и тонкая штриховка по срезу.
	float strata = sin(wpos.y * 3.1 + sin(wpos.x * 0.2) * 1.5) * 0.5 + 0.5;
	float fine = sin(wpos.y * 9.7 + wpos.z * 0.11) * 0.5 + 0.5;
	vec3 wall = mix(rock_col, rock_col * vec3(1.55, 1.12, 0.85), strata * 0.6);
	wall *= mix(1.0, 0.80, rockness * fine);
	vec3 col = mix(dust_col, wall, rockness);

	// Тени облаков по ветру: направление из глобального ветра (длина > 0.05),
	// иначе — запасной wind_dir из настроек чанка.
	vec2 wdir = wind;
	vec2 wn = length(wdir) > 0.05 ? normalize(wdir) : normalize(wind_dir);
	vec2 cloud_uv = (wpos.xz + wn * TIME * wind_speed) * cloud_uv_scale;
	float c = texture(cloud_tex, cloud_uv).r;
	col *= mix(1.0, 0.58, smoothstep(0.52, 0.78, c));

	// Глубина: 0.0 на кромке Рубца, 1.0 на дне (ниже pool_depth_end).
	float depth_f = clamp((pool_depth_start - wpos.y) / max(pool_depth_start - pool_depth_end, 0.001), 0.0, 1.0);
	float deep = smoothstep(0.0, 1.0, depth_f);
	float pulse = 0.75 + 0.25 * sin(TIME * 1.4 + wpos.x * 0.15 + wpos.z * 0.15);

	// Придонный туман: холодная взвесь скрывает дальний склон обрыва.
	vec3 haze_col = mix(vec3(0.05, 0.10, 0.10), scar_col * 0.22, scar_amount);
	col = mix(col, haze_col, deep * 0.68);

	// Био/споровое свечение дна + след Сущности, растущий с Резонансом.
	float spore = deep * deep * (0.45 + 0.55 * strata);
	vec3 glow_col = mix(vec3(0.10, 0.42, 0.30), scar_col, scar_amount * 0.85);
	float glow = spore * (0.30 + 0.42 * scar_amount);

	// Трещины на отвесных стенах: тонкая кайма свечения вдоль скола.
	float crack = smoothstep(0.62, 0.92, slope) * (0.35 + 0.65 * fine) * smoothstep(0.05, 0.55, depth_f);
	glow += crack * (0.18 + 0.55 * scar_amount);

	// «Дыхание» Сущности: тонкое кольцо эмиссии (0.90, 0.20, 0.35), бегущее
	// по рельефу от breath_origin. Радиус кольца ограничен breath_radius.
	if (breath_strength > 0.001) {
		float d = distance(wpos.xz, breath_origin.xz);
		float ring = 1.0 - smoothstep(0.0, 12.0, abs(d - breath_progress));
		ring *= smoothstep(0.0, 30.0, breath_progress) * (1.0 - smoothstep(breath_radius * 0.72, breath_radius, breath_progress));
		float near_fade = 1.0 - smoothstep(breath_radius * 0.8, breath_radius, d);
		glow += ring * near_fade * breath_strength * (0.85 + 0.35 * fine);
		glow_col = mix(glow_col, scar_col, clamp(ring * near_fade * breath_strength, 0.0, 1.0));
	}

	ALBEDO = col;
	EMISSION = glow_col * glow * pulse;
	ROUGHNESS = mix(0.94, 0.72, rockness);
	SPECULAR = mix(0.18, 0.35, rockness);
	NORMAL = normalize(mat3(VIEW_MATRIX) * n);
}
