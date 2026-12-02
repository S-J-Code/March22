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

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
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
	float is_top = step(0.75, world_normal.y);
	float is_upper_band = step(2.52, world_pos.y);   // «шапка» массива породы
	float is_cap = max(is_top, is_upper_band);
	float floor_ao = mix(1.0 - base_ao_strength, 1.0, smoothstep(0.0, base_ao_height, world_pos.y));
	float ao = mix(floor_ao, 1.0, is_cap);

	// 3. Туман войны — гасим всё неизведанное в абсолютную темноту
	float fog_vis = fog_visibility(world_pos.xz, fog_start, fog_end);

	// 4. Процедурная слоистость и зерно: плоские грани Marching Squares
	//    читаются как настоящий слоистый камень.
	float w_strata = sin(world_pos.y * 9.0 + sin(world_pos.x * 0.7 + world_pos.z * 0.7) * 2.2) * 0.07;
	float w_grain = fract(sin(dot(floor(world_pos.xz * 7.5 + world_pos.y * 5.0), vec2(12.9898, 78.233))) * 43758.5453);
	float rock_detail = (0.93 + w_strata + (w_grain - 0.5) * 0.12) * strata_strength;

	// Верхняя шапка остаётся гладкой (без зерна), боковые грани — рельефные
	float detail = mix(rock_detail, 1.0, is_cap);

	vec3 col = COLOR.rgb * ao * fog_vis * detail;

	// 5. Верхняя шапка породы И зона полного тумана — строго чистый чёрный.
	//    Иначе край квадрата чанков (и кромка FloorMesh) рисуется на фоне
	//    прямоугольником: альбедо + ambient/фонарь давали серо-синий блик.
	float is_deep_fog = 1.0 - step(0.001, fog_vis);
	float blackout = max(is_cap, is_deep_fog);

	col = mix(col, vec3(0.0), blackout);

	ALBEDO = col;
	EMISSION = vec3(0.0);
	// 6. Раскалённые края стен после взрыва динамита (blast_0/blast_1 из ExplosionFX).
	//    Только боковые стены: «шапка» породы остаётся чёрной (blackout).
	float blast_heat = 0.0;
	if (blast_0.w > 0.001 && blast_0.z > 0.01) {
		float bd0 = distance(world_pos.xz, blast_0.xy);
		blast_heat = max(blast_heat, (1.0 - smoothstep(blast_0.z * 0.35, blast_0.z, bd0)) * blast_0.w);
	}
	if (blast_1.w > 0.001 && blast_1.z > 0.01) {
		float bd1 = distance(world_pos.xz, blast_1.xy);
		blast_heat = max(blast_heat, (1.0 - smoothstep(blast_1.z * 0.35, blast_1.z, bd1)) * blast_1.w);
	}
	if (blast_heat > 0.001 && world_pos.y < 2.52) {
		vec3 hot_col = mix(vec3(1.0, 0.22, 0.03), vec3(1.0, 0.78, 0.25), blast_heat);
		EMISSION += hot_col * blast_heat * 2.4 * fog_vis * (1.0 - blackout);
	}
	ROUGHNESS = mix(0.88, 1.0, blackout);
	METALLIC = 0.0;
	SPECULAR = 1.0 - blackout;
}
