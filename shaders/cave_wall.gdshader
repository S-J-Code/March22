shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

#include "res://shaders/fog.gdshaderinc"

global uniform vec4 wall_lamp_position_range;
global uniform vec4 wall_lamp_direction_cone;
global uniform sampler2D wall_phosphor_stamps;
global uniform vec2 wall_phosphor_clock;
uniform float fracture_self_shadow : hint_range(0.0, 1.0) = 0.38;

global uniform vec4 blast_0;
global uniform vec4 blast_1;

uniform float fog_start = 13.0;
uniform float fog_end = 20.0;

uniform float cutout_radius = 2.2;
uniform float base_ao_height = 0.38;
// LAYER_LIGHT уже задаёт подошве множитель 0.46. AO лишь подчёркивает контакт.
uniform float base_ao_strength : hint_range(0.0, 1.0) = 0.66;
// Контраст пластов. При нуле сохраняются базовая порода и зерно.
uniform float strata_strength : hint_range(0.0, 1.5, 0.05) = 1.0;
uniform vec2 strata_slope = vec2(0.13, -0.08);
uniform float rock_roughness_offset = 0.0;
uniform float fracture_depth : hint_range(0.0, 0.12) = 0.065;
uniform float micro_relief : hint_range(0.0, 1.0) = 0.32;
uniform float natural_dampness : hint_range(0.0, 1.0) = 0.28;
// Сила процедурного 3D-рельефа боковых стен (нормали, не цвет).
uniform float wall_bump_strength : hint_range(0.0, 1.5) = 0.75;
uniform float fracture_strength : hint_range(0.0, 1.0) = 1.0;
uniform float mineral_strength : hint_range(0.0, 1.0) = 1.0;
uniform float moss_coverage : hint_range(0.0, 1.0) = 0.0;
uniform float moss_emission = 0.0;
uniform vec4 moss_color : source_color = vec4(1.0);
uniform float moss_lift_clearance = 0.0;
uniform vec2 moss_seed_offset = vec2(0.0);
uniform float cilia_coverage = 0.0;
uniform vec4 cilia_color : source_color = vec4(1.0);
uniform float cilia_emission = 0.0;
uniform vec4 phosphor_color : source_color = vec4(1.0);
uniform float phosphor_emission = 0.0;
uniform float phosphor_radius = 0.5;
uniform sampler2D wall_liquid : hint_default_black, repeat_disable, filter_linear;
uniform vec2 water_height_range = vec2(0.07, 1.18);
uniform float caustic_strength : hint_range(0.0, 2.0) = 1.0;
uniform sampler2D chip_normal : hint_normal, repeat_enable, filter_linear_mipmap_anisotropic;

varying vec3 world_pos;
varying vec3 world_normal;
varying vec4 rock_weights;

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

vec3 safe_norm3(vec3 v, vec3 fallback) {
	float l2 = dot(v, v);
	if (l2 < 1e-6 || l2 > 1e12) {
		return fallback;
	}
	return v * inversesqrt(l2);
}

void vertex() {
	// ChunkData.MaterialType: HARD_ROCK, BEDROCK, SLAG, BASALT.
	// Декодируем до интерполяции, чтобы на границе смешивались только соседние породы.
	rock_weights = vec4(1.0) - step(vec4(0.5), abs(vec4(UV2.y) - vec4(2.0, 4.0, 5.0, 6.0)));
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = safe_norm3((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz, vec3(0.0, 1.0, 0.0));
}

// Mirror the lamp across the local water plane. The ray to the virtual lamp
// intersects the surface at the point that would reflect light onto this rock.
float reflected_beam(vec3 pos, float above) {
	vec3 to_lamp = wall_lamp_position_range.xyz - pos;
	float lamp_height = to_lamp.y + above;
	if (lamp_height <= 0.0) {
		return 0.0;
	}
	vec3 ray = vec3(-to_lamp.x, -lamp_height - above, -to_lamp.z);
	float path = length(ray);
	float angle = dot(ray / path, wall_lamp_direction_cone.xyz);
	float beam = smoothstep(wall_lamp_direction_cone.w, 1.0, angle)
		* (1.0 - smoothstep(0.55, 1.0, path / wall_lamp_position_range.w));
	if (beam <= 0.0) {
		return 0.0;
	}
	vec2 offset = to_lamp.xz * (above / (lamp_height + above));
	// The reflection can land across a chunk border. Sample the shared LOS
	// window, not the clamped texture of the wall receiving the reflection.
	vec2 source = mine_window_sample(pos.xz + offset).ba;
	return beam * smoothstep(0.035, 0.24, source.x) * smoothstep(0.28, 0.82, source.y);
}

float caustic_lines(vec3 pos) {
	// Oblique world-space waves keep the pattern continuous around corners.
	vec3 p = vec3(dot(pos.xz, vec2(9.0, 5.0)), dot(pos.xz, vec2(-5.0, 9.0)), pos.y * 16.0);
	vec3 warp = sin(p.yzx * 0.68 + p.zxy * 0.35 + TIME * vec3(0.7, -0.52, 0.81));
	vec3 waves = sin(p + warp * 1.25 + TIME * vec3(0.43, -0.34, 0.51));
	float ridge = abs(dot(waves, vec3(0.8, 0.8, 1.0)));
	return 1.0 - smoothstep(0.015, 0.34, ridge);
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

	if (!IN_SHADOW_PASS && proj > 0.0 && proj < player_dist - 0.35) {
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
	float height_above_floor = world_pos.y - UV2.x;
	float floor_ao = mix(1.0 - base_ao_strength, 1.0, smoothstep(0.0, max(base_ao_height, 0.01), height_above_floor));
	float ao = mix(floor_ao, 1.0, is_cap);

	// 3. Туман войны — гасим всё неизведанное в абсолютную темноту
	float fog_vis = clamp(fog_visibility(world_pos.xz, fog_start, fog_end), 0.0, 1.0);

	// 4. Общая для соседних чанков поверхность напластования.
	// Длинная волна изгибает весь пласт, мелкая разбивает его кромку.
	float fold = _wnoise3(vec3(world_pos.x * 0.23, 3.7, world_pos.z * 0.23));
	float chips = _wnoise3(world_pos * 1.65 + vec3(8.3, 2.1, 5.7)) - 0.5;
	float grain = _wnoise3(world_pos * 7.4 + vec3(3.2, 9.1, 1.7)) - 0.5;
	float bed_y = world_pos.y + dot(world_pos.xz, strata_slope)
		+ (fold - 0.5) * 0.95 + chips * 0.09 + grain * 0.018;

	// Вытянутое поле обрывает прослойки без периодических колец.
	float bed = _wnoise3(vec3(world_pos.x * 0.28, bed_y * 2.4, world_pos.z * 0.28));
	float edge = clamp(fwidth(bed), 0.025, 0.15);
	float pale = smoothstep(0.57 - edge, 0.57 + edge, bed);
	float dark = 1.0 - smoothstep(0.43 - edge, 0.43 + edge, bed);
	float tone = (pale * 0.42 - dark * 0.46 + (bed - 0.5) * 0.16) * strata_strength;
	float detail = 0.95 + (fold - 0.5) * 0.16 + chips * 0.09 + grain * 0.08 + tone;
	vec3 base_rgb = clamp(COLOR.rgb, vec3(0.0), vec3(1.0));
	// Холодный сланец в тени пласта, слегка тёплая светлая кромка.
	vec3 layer_tint = vec3(1.0) + strata_strength *
		(dark * vec3(-0.16, -0.04, 0.12) + pale * vec3(0.12, 0.05, -0.06));
	vec3 col = base_rgb * layer_tint * ao * fog_vis * detail;
	// Объёмные пятна раскрываются на новом срезе без повторяющихся линий.
	float plate = smoothstep(-0.08, 0.14, chips + 0.20 * grain);
	float flecks = smoothstep(0.16, 0.32, grain) * smoothstep(-0.12, 0.18, chips);
	float pores = smoothstep(0.08, 0.29, grain + chips * 0.35);
	vec3 hard_color = base_rgb * mix(vec3(0.62, 0.65, 0.70), vec3(1.55, 1.46, 1.34), plate);
	vec3 basalt_color = base_rgb * (0.78 + 0.20 * chips)
		+ vec3(0.14, 0.15, 0.16) * flecks;
	float other = 1.0 - rock_weights.x - rock_weights.w;
	col = col * other + (hard_color * rock_weights.x + basalt_color * rock_weights.w) * ao * fog_vis;
	col *= 1.0 + rock_weights.y * (-0.42 + 0.16 * chips) + rock_weights.z * (0.15 - 0.64 * pores);

	// Косые линзы пересекают пласты и сужаются к краям пятна минерализации.
	float vein_phase = bed_y + dot(world_pos.xz, vec2(0.38, -0.29)) + chips * 0.34 - fold * 2.7;
	float vein_distance = mod(vein_phase + 1.35, 2.7) - 1.35;
	float vein_width = max(fwidth(vein_phase), 0.002);
	float pocket = smoothstep(0.36, 0.60, fold + chips * 0.28);
	float half_width = mix(0.025, 0.078, pocket);
	float vein = 1.0 - smoothstep(half_width * 0.50, half_width + vein_width, abs(vein_distance));
	vein *= pocket * mineral_strength * clamp(UV2.y, 0.0, 1.0) * (1.0 - is_cap)
		* half_width / max(vein_width, half_width);
	vein *= 1.0 - 0.80 * rock_weights.w;
	vec3 mineral_color = mix(base_rgb, vec3(0.57, 0.53, 0.45), 0.65);
	col = mix(col, mineral_color * ao * fog_vis * (0.92 + grain * 0.12), vein);

	// Узкая полоса вдоль наклонной плоскости; шум обрывает её между сколами.
	vec3 fracture_axis = vec3(0.83, -0.44, 0.60);
	float seam = fract(dot(world_pos, fracture_axis) * 0.69 + fold + chips * 0.13) - 0.5;
	float aa = max(fwidth(dot(world_pos, fracture_axis) * 0.69 + fold + chips * 0.13), 0.001);
	float coverage = fracture_strength * smoothstep(-0.12, 0.18, chips)
		* (1.0 - is_cap) * (1.0 - smoothstep(0.012, 0.06, aa));
	float groove = 1.0 - smoothstep(0.004, 0.018 + aa, abs(seam));
	// Bounded relief ray march through the same procedural fracture profile.
	// Keep the world-space fog, liquid masks and cutout geometry unchanged.
	float relief_lod = (1.0 - smoothstep(12.0, 23.0, length(cam_to_frag))) * fog_vis;
	float relief_seam = seam;
	float cavity = groove;
	if (is_cap < 0.5 && relief_lod * coverage > 0.02 && fracture_depth > 0.001) {
		vec3 nw = normalize(world_normal);
		vec3 vw = safe_norm3(-cam_to_frag, nw);
		float facing = max(dot(nw, vw), 0.22);
		vec3 tangent_ray = vw - nw * dot(nw, vw);
		float travel = clamp(dot(tangent_ray, fracture_axis) * 0.69 * fracture_depth / facing, -0.12, 0.12) * relief_lod;
		float prev_gap = 0.0;
		float prev_phase = seam;
		for (int i = 0; i <= 8; i++) {
			float t = float(i) / 8.0;
			float phase = fract(seam - travel * t + 0.5) - 0.5;
			float recess = (1.0 - smoothstep(0.004, 0.024 + aa, abs(phase))) * coverage;
			float gap = recess - t;
			if (gap <= 0.0) {
				float blend = clamp(prev_gap / max(prev_gap - gap, 0.0001), 0.0, 1.0);
				relief_seam = mix(prev_phase, phase, blend);
				cavity = mix(groove, 1.0 - smoothstep(0.004, 0.024 + aa, abs(relief_seam)), relief_lod);
				break;
			}
			prev_gap = gap;
			prev_phase = phase;
		}
	}
	col *= 1.0 - 0.38 * coverage * cavity;
	// Trace toward the lamp across the same one-dimensional recess as the view ray.
	// Keep the standard lighting model; this only dims the illuminated rock material.
	float lamp_shadow = 0.0;
	if (is_cap < 0.5 && fracture_self_shadow * relief_lod > 0.01
			&& coverage * cavity > 0.20 && fracture_depth > 0.001 && wall_lamp_position_range.w > 0.0) {
		vec3 to_lamp = wall_lamp_position_range.xyz - world_pos;
		float lamp_dist = length(to_lamp);
		vec3 light_ray = to_lamp / max(lamp_dist, 0.001);
		float cone_edge = wall_lamp_direction_cone.w;
		float cone = smoothstep(cone_edge, min(cone_edge + 0.07, 1.0),
			dot(-light_ray, wall_lamp_direction_cone.xyz));
		vec3 nw = normalize(world_normal);
		float incidence = dot(nw, light_ray);
		float grazing = smoothstep(0.025, 0.16, incidence) * (1.0 - smoothstep(0.40, 0.78, incidence));
		float range_fade = 1.0 - smoothstep(wall_lamp_position_range.w * 0.72, wall_lamp_position_range.w, lamp_dist);
		float influence = cone * grazing * range_fade * relief_lod;
		if (influence > 0.01) {
			float surface_depth = coverage * (1.0 - smoothstep(0.004, 0.024 + aa, abs(relief_seam)));
			vec3 tangent = light_ray - nw * incidence;
			float travel = clamp(dot(tangent, fracture_axis) * 0.69 * fracture_depth * surface_depth
				/ max(incidence, 0.10), -0.12, 0.12);
			float blocker = 0.0;
			for (int i = 1; i <= 3; i++) {
				float along = float(i) * 0.25;
				float phase = fract(relief_seam + travel * along + 0.5) - 0.5;
				float recess = coverage * (1.0 - smoothstep(0.004, 0.024 + aa, abs(phase)));
				float remaining_depth = surface_depth * (1.0 - along);
				blocker = max(blocker, smoothstep(0.035, 0.20, remaining_depth - recess));
			}
			lamp_shadow = blocker * influence * fracture_self_shadow;
		}
	}
	col *= 1.0 - lamp_shadow;

	// Красный канал — вода, зелёный — лава. У подошвы след шире, выше остаются узкие потёки.
	vec3 liquid = texture(wall_liquid, UV).rgb;
	float lava = smoothstep(0.04, 0.32, liquid.g);
	float water = smoothstep(0.025, 0.30, liquid.r) * (1.0 - lava);
	float wetness = 0.0;
	float runoff = 0.0;
	float waterline = 0.0;
	float caustic = 0.0;
	if (water > 0.0 && is_cap < 0.5) {
		vec2 flow = world_pos.xz + vec2(chips * 0.035, grain * 0.012);
		float streak = _wnoise3(vec3(flow * 6.5, world_pos.y * 0.52));
		float trail = smoothstep(0.48, 0.78, streak + grain * 0.12);
		float foot = 1.0 - smoothstep(0.02, 0.55 + chips * 0.25, height_above_floor);
		float reach = 1.0 - smoothstep(0.38, 1.85 + chips * 0.6, height_above_floor);
		wetness = water * max(foot * (0.56 + trail * 0.34), trail * reach);
		float above = height_above_floor - (water_height_range.x + liquid.b * water_height_range.y);
		if (wall_lamp_position_range.w > 0.0 && caustic_strength > 0.0 && fog_vis > 0.01
				&& above > 0.0 && above < 1.5) {
			float beam = reflected_beam(world_pos, above);
			if (beam > 0.0) {
				float falloff = smoothstep(0.0, 0.08, above) * (1.0 - smoothstep(0.24, 1.5, above));
				caustic = caustic_strength * water * beam * falloff * caustic_lines(world_pos);
			}
		}
		float margin = above + (streak - 0.5) * 0.09 + grain * 0.025;
		waterline = water * (1.0 - smoothstep(0.035, 0.14, abs(margin - 0.045)));
		wetness = max(wetness, water * (1.0 - smoothstep(0.10, 0.34 + trail * 0.18, margin)));
		float pulse = smoothstep(0.62, 0.98, sin(height_above_floor * 13.0 + TIME * 3.5 + streak * 9.0));
		runoff = water * smoothstep(0.68, 0.85, streak) * reach * pulse;
	}
	// Sparse damp rock independent of standing water, continuous across chunks.
	float damp_patch = smoothstep(0.57, 0.78, _wnoise3(world_pos * vec3(0.65, 0.22, 0.65)));
	wetness = max(wetness, damp_patch * natural_dampness * (1.0 - is_cap) * (1.0 - lava));
	col *= mix(vec3(1.0), vec3(0.55, 0.66, 0.73), wetness);
	col *= 1.0 - runoff * 0.12;
	// Modulate the lit rock so Godot's shadows still suppress the pattern.
	col += vec3(0.085, 0.20, 0.23) * caustic * ao * fog_vis * (1.0 - lamp_shadow);
	col = mix(col, vec3(0.85, 0.28, 0.06) * ao * fog_vis * detail, lava * 0.42);

	// 5. Верхняя шапка породы И зона полного тумана — строго чистый чёрный.
	float is_deep_fog = 1.0 - step(0.001, fog_vis);
	float blackout = clamp(max(is_cap, is_deep_fog), 0.0, 1.0);

	col = mix(col, vec3(0.0), blackout);

	// 6. Мягкий процедурный 3D-рельеф боковых стен с жёстким ограничением амплитуды,
	//    чтобы нормаль никогда не «заворачивалась» в чёрные точки.
	if (is_cap < 0.5 && fog_vis > 0.02 && wall_bump_strength > 0.001) {
		vec3 n_w = normalize(world_normal);
		vec3 weights = pow(abs(n_w), vec3(4.0));
		weights /= dot(weights, vec3(1.0));
		// Длинная ось сколов идёт вдоль пласта на обеих вертикальных проекциях.
		vec3 p = world_pos / 1.85;
		p.y += (bed_y - world_pos.y) * 0.24;
		vec2 zy = texture(chip_normal, p.zy).rg * 2.0 - 1.0;
		vec2 zx = texture(chip_normal, p.zx).rg * 2.0 - 1.0;
		vec2 xy = texture(chip_normal, p.xy).rg * 2.0 - 1.0;
		vec3 slope = vec3(0.0, zy.y, zy.x) * weights.x + vec3(zx.y, 0.0, zx.x) * weights.y
			+ vec3(xy, 0.0) * weights.z;
		slope *= mix(0.42, 1.0, smoothstep(0.22, 0.78, bed));
		// Края тонкой дочерней трещины ловят свет с противоположных сторон.
		float hairline = relief_seam - 0.034 - grain * 0.022;
		float lip = 1.0 - smoothstep(0.002, 0.010 + aa, abs(hairline));
		slope -= fracture_axis * (0.29 * coverage * lip * clamp(hairline / aa, -1.0, 1.0));
		// Derivative-filtered micro height: no extra texture or tangent mesh required.
		float footprint = max(length(dFdx(world_pos)), length(dFdy(world_pos)));
		float micro_fade = 1.0 - smoothstep(0.025, 0.10, footprint);
		float mh = _wnoise3(world_pos * 13.0) * 0.012 + grain * 0.018;
		vec3 dx = dFdx(world_pos);
		vec3 dy = dFdy(world_pos);
		vec3 rx = cross(dy, n_w);
		vec3 ry = cross(n_w, dx);
		float det = dot(dx, rx);
		vec3 grad = (rx * dFdx(mh) + ry * dFdy(mh)) * sign(det) / max(abs(det), 0.000001);
		slope -= clamp(grad, vec3(-0.65), vec3(0.65)) * micro_relief * micro_fade * (1.0 - wetness * 0.55);
		slope -= fracture_axis * clamp(relief_seam / max(0.012 + aa, 0.001), -1.0, 1.0) * cavity * coverage * 0.28 * relief_lod;
		vec3 tangent_slope = slope - n_w * dot(n_w, slope);
		vec3 n_bumped = normalize(n_w + tangent_slope * wall_bump_strength * fog_vis);
		NORMAL = safe_norm3((VIEW_MATRIX * vec4(n_bumped, 0.0)).xyz, NORMAL);
	}

	ALBEDO = col;
	EMISSION = vec3(0.0);

	float moss = 0.0;
	if (moss_coverage > 0.0 && is_cap < 0.5 && UV2.y > 0.5
			&& height_above_floor > 0.01 && height_above_floor < 0.45
			&& fog_vis > 0.0 && blackout < 1.0
			&& length(world_pos.xz) > moss_lift_clearance
			&& max(liquid.r, liquid.g) < 0.025) {
		vec2 site = (world_pos.xz + moss_seed_offset) * 0.48;
		float colonies = _wnoise3(vec3(site.x, 37.4, site.y));
		float edge = 1.0 - moss_coverage * 1.45;
		float patches = smoothstep(edge, edge + 0.16, colonies + chips * 0.15);
		float spots = smoothstep(-0.08, 0.14, grain + chips * 0.35);
		float skirt = smoothstep(0.01, 0.09, height_above_floor)
			* (1.0 - smoothstep(0.19 + chips * 0.16, 0.45, height_above_floor));
		moss = patches * spots * skirt;
		float visible_moss = moss * fog_vis * (1.0 - blackout);
		ALBEDO = mix(col, moss_color.rgb * 0.26 * fog_vis * (1.0 - blackout), moss * 0.42);
		EMISSION += moss_color.rgb * moss_emission * visible_moss;
	}

	bool glowing_after_light = phosphor_emission > 0.0 && wall_phosphor_clock.y > 0.0;
	if ((cilia_coverage > 0.0 || glowing_after_light)
			&& UV2.y > 0.5 && blackout < 1.0 && fog_vis > 0.0 && max(liquid.r, liquid.g) < 0.025) {
		if (cilia_coverage > 0.0 && height_above_floor > 0.02 && height_above_floor < 0.58) {
			vec2 site = (world_pos.xz + moss_seed_offset) * 0.82;
			float edges = 1.0 - cilia_coverage * 1.55;
			float colony = smoothstep(edges, edges + 0.15, _wnoise3(vec3(site.x, 53.0, site.y)));
			bool along_z = abs(world_normal.x) > 0.65;
			float axis = along_z ? world_pos.z : world_pos.x;
			float player_axis = along_z ? player_world_pos.z : player_world_pos.x;
			float root = 0.05 + chips * 0.12;
			float height = height_above_floor - root;
			float sway = sin(TIME * 1.2 + axis * 3.8) * 0.15;
			float lean = clamp((player_axis - axis) * 0.5, -0.65, 0.65) + sway;
			float tufts = axis * 13.0 - height * height * 14.0 * lean;
			float strand_dist = abs(fract(tufts) - 0.5);
			float aa = max(fwidth(tufts) * 0.5, 0.035);
			float strands = 1.0 - smoothstep(0.10, 0.10 + aa, strand_dist);
			float tip = 0.26 + chips * 0.21 + grain * 0.07;
			float fibers = strands * smoothstep(0.0, 0.06, height) * (1.0 - smoothstep(tip - 0.09, tip, height));
			EMISSION += cilia_color.rgb * cilia_emission * colony * fibers * fog_vis * (1.0 - blackout);
		}
		if (glowing_after_light) {
			float trace = 0.0;
			for (int i = 0; i < 8; i++) {
				vec4 stamp = texelFetch(wall_phosphor_stamps, ivec2(i, 0), 0);
				float life = clamp((stamp.w - wall_phosphor_clock.x) / wall_phosphor_clock.y, 0.0, 1.0);
				vec3 offset = world_pos - stamp.xyz;
				float footprint = 1.0 - smoothstep(phosphor_radius * 0.14, phosphor_radius, length(offset));
				if (life > 0.0 && footprint > 0.0) {
					vec3 face = texelFetch(wall_phosphor_stamps, ivec2(i, 1), 0).xyz;
					float same_face = smoothstep(0.48, 0.82, dot(normalize(world_normal), face));
					trace = max(trace, life * life * footprint * same_face);
				}
			}
			float direct_visibility = fog_sample(world_pos.xz).r;
			EMISSION += phosphor_color.rgb * phosphor_emission * trace * direct_visibility * fog_vis
				* (1.0 - blackout) * (0.76 + grain * 0.3);
		}
	}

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
	float dust_skirt = 1.0 - smoothstep(0.05, 0.42, height_above_floor);
	float rock_var = (_wnoise3(world_pos * 2.0) - 0.5) * 0.08;
	float wall_rough = clamp(base_rough + rock_roughness_offset * clamp(UV2.y, 0.0, 1.0) + rock_var + dust_skirt * 0.08, 0.14, 0.98);
	float wall_metal = (1.0 - smoothstep(0.20, 0.45, base_rough)) * 0.42;
	float mineral_facet = smoothstep(0.12, 0.34, grain);
	wall_rough = mix(wall_rough, mix(0.78, 0.34, mineral_facet), vein);
	wall_rough = mix(wall_rough, 0.92, cavity * coverage * 0.45);
	wall_rough = mix(wall_rough, min(wall_rough, 0.21), wetness);
	wall_rough = mix(wall_rough, 0.94, moss);
	wall_metal *= 1.0 - wetness;

	ROUGHNESS = mix(mix(wall_rough, 0.98, is_cap), 1.0, blackout);
	METALLIC = mix(wall_metal, 0.0, is_cap) * fog_vis * (1.0 - blackout);
	SPECULAR = mix(mix(0.48, 0.65, wetness), 0.15, is_cap) * ao * fog_vis * (1.0 - blackout) * (1.0 - lamp_shadow);
	CLEARCOAT = clamp(wetness * 0.55 + runoff * 0.32 + waterline * 0.45, 0.0, 1.0) * fog_vis * (1.0 - blackout) * (1.0 - lamp_shadow);
	CLEARCOAT_ROUGHNESS = mix(0.24, 0.10, waterline);
}
