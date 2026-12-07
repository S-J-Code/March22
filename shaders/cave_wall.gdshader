shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

#include "res://shaders/fog.gdshaderinc"

global uniform vec4 blast_0;
global uniform vec4 blast_1;

uniform float fog_start = 13.0;
uniform float fog_end = 20.0;

uniform float cutout_radius = 2.2;
uniform float base_ao_height = 0.85;
uniform float base_ao_strength = 0.72;
// 0 — «гладкий» рубленый камень, 1 — полный процедурный микро-рельеф.
uniform float strata_strength = 1.0;
// Сила процедурного 3D-рельефа боковых стен (нормали, не цвет).
uniform float wall_bump_strength = 0.28;

varying vec3 world_pos;
varying vec3 world_normal;

float bayer4x4(vec2 pos) {
	int x = int(mod(pos.x, 4.0));
	int y = int(mod(pos.y, 4.0));
	int index = x + y * 4;
	const float m[16] = float[16](
		0.0/16.0,  8.0/16.0,  2.0/16.0, 10.0/16.0,
		12.0/16.0, 4.0/16.0, 14.0/16.0,  6.0/16.0,
		3.0/16.0, 11.0/16.0,  1.0/16.0,  9.0/16.0,
		15.0/16.0, 7.0/16.0, 13.0/16.0,  5.0/16.0
	);
	return m[index];
}

float _whash31(vec3 p) {
	p = fract(p * vec3(127.1, 311.7, 74.7));
	p += dot(p, p.yzx + 19.19);
	return fract((p.x + p.y) * p.z);
}

float _wnoise3(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float n000 = _whash31(i + vec3(0.0, 0.0, 0.0));
	float n100 = _whash31(i + vec3(1.0, 0.0, 0.0));
	float n010 = _whash31(i + vec3(0.0, 1.0, 0.0));
	float n110 = _whash31(i + vec3(1.0, 1.0, 0.0));
	float n001 = _whash31(i + vec3(0.0, 0.0, 1.0));
	float n101 = _whash31(i + vec3(1.0, 0.0, 1.0));
	float n011 = _whash31(i + vec3(0.0, 1.0, 1.0));
	float n111 = _whash31(i + vec3(1.0, 1.0, 1.0));
	return mix(
		mix(mix(n000, n100, f.x), mix(n010, n110, f.x), f.y),
		mix(mix(n001, n101, f.x), mix(n011, n111, f.x), f.y),
		f.z
	);
}

// Плавный 3D-рельеф камня без резких высокочастотных скачков, чтобы не давать чёрных точек.
float wall_rock_height(vec3 p) {
	float strata = sin(p.y * 6.5 + _wnoise3(p * 0.65) * 2.4) * 0.22;
	float chips = _wnoise3(p * 2.1) * 0.28 + _wnoise3(p * 4.2) * 0.10;
	return strata + chips;
}

vec3 safe_norm3(vec3 v, vec3 fallback) {
	float l2 = dot(v, v);
	if (l2 < 1e-6 || l2 > 1e12) {
		return fallback;
	}
	return v * inversesqrt(l2);
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = safe_norm3((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz, vec3(0.0, 1.0, 0.0));
}

void fragment() {
	// 1. Dither-вырезание стен между камерой и игроком
	vec3 cam_pos = CAMERA_POSITION_WORLD;
	vec3 player_center = player_world_pos + vec3(0.0, 0.8, 0.0);
	vec3 cam_to_player = player_center - cam_pos;
	float player_dist = length(cam_to_player);
	vec3 ray_dir = cam_to_player / max(player_dist, 0.001);

	vec3 cam_to_frag = world_pos - cam_pos;
	float proj = dot(cam_to_frag, ray_dir);

	if (proj > 0.0 && proj < player_dist - 0.35) {
		vec3 closest = cam_pos + ray_dir * proj;
		float radial_dist = length(world_pos - closest);
		if (radial_dist < cutout_radius) {
			float fade = smoothstep(cutout_radius * 0.35, cutout_radius, radial_dist);
			if (fade < bayer4x4(FRAGCOORD.xy)) {
				discard;
			}
		}
	}

	// 2. Попиксельная тень (AO) у основания стены на стыке с полом
	// Учитываем сдвиг верхнего среза по высоте пола (_wall_top_shift ~ 2.6 + dh*0.45)
	float is_top = step(0.72, world_normal.y);
	float is_upper_band = step(2.38, world_pos.y);
	float is_cap = clamp(max(is_top, is_upper_band), 0.0, 1.0);
	float floor_ao = mix(1.0 - base_ao_strength, 1.0, smoothstep(0.0, max(base_ao_height, 0.01), world_pos.y));
	float ao = mix(floor_ao, 1.0, is_cap);

	// 3. Туман войны — гасим всё неизведанное в абсолютную темноту
	float fog_vis = clamp(fog_visibility(world_pos.xz, fog_start, fog_end), 0.0, 1.0);

	// 4. Плавная процедурная слоистость и зерно без грубых скачков по краям
	float w_strata = sin(world_pos.y * 8.0 + sin(world_pos.x * 0.7 + world_pos.z * 0.7) * 1.8) * 0.05;
	vec2 grain_cell = floor(mod(world_pos.xz * 6.0 + vec2(world_pos.y * 3.5), 256.0));
	float w_grain = fract(sin(dot(grain_cell, vec2(12.9898, 78.233))) * 43758.5453);
	float rock_detail = clamp((0.95 + w_strata + (w_grain - 0.5) * 0.08) * max(strata_strength, 0.0), 0.0, 1.5);

	// Верхняя шапка остаётся гладкой, боковые грани — с мягким рельефом
	float detail = mix(rock_detail, 1.0, is_cap);

	vec3 base_rgb = clamp(COLOR.rgb, vec3(0.0), vec3(1.0));

	// Дополнительная многомасштабная окраска породы: только локальный контраст,
	// без подъёма общей яркости и без изменения чёрного тумана.
	float mineral_macro = _wnoise3(world_pos * vec3(0.34, 0.52, 0.34));
	float mineral_mid = _wnoise3(world_pos * 1.65 + vec3(8.3, 2.1, 5.7));
	float mineral_fine = _wnoise3(world_pos * 7.4 + vec3(3.2, 9.1, 1.7));
	float mineral_mask = clamp((mineral_macro - 0.48) * 0.24
		+ (mineral_mid - 0.5) * 0.11 + (mineral_fine - 0.5) * 0.045, -0.10, 0.10);
	base_rgb *= 1.0 + mineral_mask * (1.0 - is_cap);

	vec3 col = base_rgb * ao * fog_vis * detail;

	// 5. Верхняя шапка породы И зона полного тумана — строго чистый чёрный.
	float is_deep_fog = 1.0 - step(0.001, fog_vis);
	float blackout = clamp(max(is_cap, is_deep_fog), 0.0, 1.0);

	col = mix(col, vec3(0.0), blackout);

	// 6. Мягкий процедурный 3D-рельеф боковых стен с жёстким ограничением амплитуды,
	//    чтобы нормаль никогда не «заворачивалась» в чёрные точки.
	if (is_cap < 0.5 && fog_vis > 0.02 && wall_bump_strength > 0.001) {
		float eps = 0.06;
		float h0 = wall_rock_height(world_pos);
		vec3 grad = clamp(vec3(
			(wall_rock_height(world_pos + vec3(eps, 0.0, 0.0)) - h0) / eps,
			(wall_rock_height(world_pos + vec3(0.0, eps, 0.0)) - h0) / eps,
			(wall_rock_height(world_pos + vec3(0.0, 0.0, eps)) - h0) / eps
		), vec3(-3.0), vec3(3.0));
		vec3 n_w = safe_norm3((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz, vec3(0.0, 0.0, 1.0));
		vec3 grad_t = grad - n_w * dot(grad, n_w);
		float bump_amt = clamp(wall_bump_strength * 0.08 * fog_vis, 0.0, 0.35);
		vec3 n_bumped = safe_norm3(n_w - grad_t * bump_amt, n_w);
		NORMAL = safe_norm3((VIEW_MATRIX * vec4(n_bumped, 0.0)).xyz, NORMAL);
	}

	ALBEDO = col;
	EMISSION = vec3(0.0);

	// 7. Раскалённые края стен после взрыва динамита (blast_0/blast_1 из ExplosionFX).
	float blast_heat = 0.0;
	if (blast_0.w > 0.001 && blast_0.z > 0.01) {
		float bd0 = distance(world_pos.xz, blast_0.xy);
		blast_heat = max(blast_heat, (1.0 - smoothstep(blast_0.z * 0.35, blast_0.z, bd0)) * blast_0.w);
	}
	if (blast_1.w > 0.001 && blast_1.z > 0.01) {
		float bd1 = distance(world_pos.xz, blast_1.xy);
		blast_heat = max(blast_heat, (1.0 - smoothstep(blast_1.z * 0.35, blast_1.z, bd1)) * blast_1.w);
	}
	if (blast_heat > 0.001 && is_cap < 0.5) {
		vec3 hot_col = mix(vec3(1.0, 0.22, 0.03), vec3(1.0, 0.78, 0.25), blast_heat);
		EMISSION += hot_col * blast_heat * 2.4 * fog_vis * (1.0 - blackout);
	}

	// 8. Фактуры пород: COLOR.a несёт запечённую шероховатость.
	float base_rough = clamp(COLOR.a, 0.16, 0.98);
	float dust_skirt = 1.0 - smoothstep(0.05, 0.42, world_pos.y);
	float rock_var = (_wnoise3(world_pos * 2.0) - 0.5) * 0.08;
	float wall_rough = clamp(base_rough + rock_var + dust_skirt * 0.08, 0.14, 0.98);
	float wall_metal = smoothstep(0.45, 0.20, base_rough) * 0.42;

	ROUGHNESS = mix(mix(wall_rough, 0.98, is_cap), 1.0, blackout);
	METALLIC = mix(wall_metal, 0.0, is_cap) * fog_vis * (1.0 - blackout);
	SPECULAR = mix(0.65, 0.15, is_cap) * fog_vis * (1.0 - blackout);
}