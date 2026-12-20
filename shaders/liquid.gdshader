shader_type spatial;
render_mode blend_mix, cull_disabled, diffuse_burley, specular_schlick_ggx;
#include "res://shaders/fog.gdshaderinc"

uniform float fog_start = 13.0;
uniform float fog_end = 20.0;
uniform float lava_fog_start = 18.0;
uniform float lava_fog_end = 26.0;

uniform float micro_wave_strength : hint_range(0.0, 1.0) = 0.45;
uniform sampler2D scene_color : hint_screen_texture, repeat_disable, filter_linear_mipmap;
uniform sampler2D scene_depth : hint_depth_texture, repeat_disable, filter_nearest;
uniform float refraction_strength : hint_range(0.0, 0.03) = 0.009;
uniform vec4 water_impacts[8];
uniform vec4 wake_points[6]; // XZ, age, speed weight
uniform vec4 water_shallow : source_color = vec4(0.17, 0.22, 0.19, 1.0);
uniform vec4 water_deep : source_color = vec4(0.055, 0.075, 0.066, 1.0);
varying vec3 world_pos;

float view_depth_at(vec2 uv, float depth, mat4 inv_proj) {
	vec4 p = inv_proj * vec4(uv * 2.0 - 1.0, depth, 1.0);
	return -p.z / p.w;
}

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

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float is_lava = COLOR.r;
	float level = COLOR.g;

	bool lava = is_lava >= 0.5;
	float fog_vis = fog_visibility(world_pos.xz, lava ? lava_fog_start : fog_start, lava ? lava_fog_end : fog_end);
	if (fog_vis < 0.01) {
		discard;
	}

	vec2 uv = world_pos.xz;

	// ── Органический берег: шум съедает квадратную границу клетки 1×1 м ──
	// Колодцы под давлением (level > 0.65) остаются ровными: у них стенка из скалы.
	float shore_amp = 0.26 * (1.0 - smoothstep(0.45, 0.70, level));
	float variation = fbm(uv * 1.15 + vec2(3.7, -2.1)) - 0.5;
	float shore_noise = variation * shore_amp;
	float eff_level = clamp(level + shore_noise, 0.0, 1.0);
	float edge_mask = mix(smoothstep(0.025, 0.17, eff_level) * smoothstep(0.015, 0.08, level),
		smoothstep(0.14, 0.36, eff_level) * smoothstep(0.06, 0.15, level), is_lava);
	if (edge_mask < 0.01) {
		discard;
	}

	vec3 final_albedo;
	vec3 final_emission = vec3(0.0);
	float final_alpha;
	vec3 transmitted = vec3(0.0);
	float surface_roughness = 0.65;
	if (!lava) {
		vec2 flow = COLOR.ba * 2.0 - 1.0;
		vec2 drift_uv = uv - flow * mod(TIME, 4.0) * 0.4;
		vec2 drift_next = drift_uv + flow * 1.6;
		float flow_phase = smoothstep(2.0, 4.0, mod(TIME, 4.0));
		// Two travelling waves give analytic slopes for the surface normal.
		float wave_x = dot(uv, vec2(2.2, 1.1)) + TIME * 0.48;
		float wave_z = dot(uv, vec2(-0.8, 3.1)) - TIME * 0.37;
		float ripple = 0.5 + 0.19 * sin(wave_x) + 0.15 * sin(wave_z);
		float rip_amp = mix(0.045, 0.07, smoothstep(0.60, 0.95, level));
		vec2 slope = 0.19 * cos(wave_x) * vec2(2.2, 1.1) + 0.15 * cos(wave_z) * vec2(-0.8, 3.1);
		float current_wave = mix(cos(dot(drift_uv, vec2(8.0, 5.0))),
			cos(dot(drift_next, vec2(8.0, 5.0))), flow_phase);
		slope += flow * current_wave * 0.75;
		float impact_foam = 0.0;
		for (int i = 0; i < 8; i++) {
			vec4 impact = water_impacts[i]; // XZ, age in seconds, strength
			if (impact.w <= 0.0) {
				continue;
			}
			vec2 radial = uv - impact.xy;
			float radius = length(radial);
			float front = radius - impact.z * 1.35;
			float ring = (1.0 - smoothstep(0.015, 0.25, abs(front))) * impact.w
				* (1.0 - smoothstep(0.12, 0.85, impact.z));
			slope += radial / max(radius, 0.015) * sin(front * 28.0) * ring * 3.8;
			impact_foam += ring * (1.0 - smoothstep(0.04, 0.28, impact.z));
		}
		// Overlapping wave fronts follow the path taken, including turns.
		float froth = 0.0;
		for (int i = 0; i < 6; i++) {
			vec4 point = wake_points[i];
			vec2 delta = uv - point.xy;
			if (point.w <= 0.0 || dot(delta, delta) > 1.21) {
				continue;
			}
			float dist = length(delta);
			float front = dist - 0.16 - point.z * 0.86 + variation * 0.08;
			float strength = point.w * (1.0 - smoothstep(0.12, 0.84, point.z));
			float wave = strength * (1.0 - smoothstep(0.02, 0.23, abs(front)));
			slope += delta / max(dist, 0.02) * sin(front * 24.0) * wave * 2.6;
			froth += wave * (0.55 + variation * 0.7);
		}
		impact_foam += froth;
		float footprint = max(length(dFdx(uv)), length(dFdy(uv)));
		float fine = 1.0 - smoothstep(0.025, 0.12, footprint);
		vec2 k1 = vec2(11.0, 7.0);
		vec2 k2 = vec2(-8.0, 15.0);
		// Break up parallel crests with the same continuous noise used for the banks.
		float chop = value_noise(uv * vec2(4.5, 7.0) + vec2(TIME * 0.36, -TIME * 0.55));
		float phase = variation * 9.0 + ripple * 2.0 + chop * 4.0;
		vec2 capillary = vec2(cos(dot(uv, k1) + TIME * 1.4 + phase),
			cos(dot(uv, k2) - TIME * 1.1 - phase * 1.3));
		slope += (capillary.x * k1 + capillary.y * k2) * 0.065 * fine * micro_wave_strength;
		vec3 n_base = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
		vec3 n_rip = normalize(n_base + vec3(-slope.x * rip_amp, 0.0, -slope.y * rip_amp));
		NORMAL = normalize((VIEW_MATRIX * vec4(n_rip, 0.0)).xyz);
		// ── Вода ──
		// Уровень приходит из меша в 0..1: реки/озёра дают максимум ~0.57,
		// вода под давлением в колодце — до 1.0. Поэтому «глубина» и «напор»
		// считаются по своим порогам, а не по общему level.
		float water_depth = max(view_depth_at(SCREEN_UV, texture(scene_depth, SCREEN_UV).r, INV_PROJECTION_MATRIX) + VERTEX.z, 0.0);
		float deep_t = max(smoothstep(0.18, 0.85, eff_level) * 0.5, 1.0 - exp(-water_depth * 0.7));
		float pressure_t = smoothstep(0.62, 0.96, eff_level);
		vec3 water_col = mix(water_shallow.rgb, water_deep.rgb, deep_t);
		// Suspended sediment scatters incident light even when the mirror reflection
		// misses the camera. Keep this in ALBEDO so light cones and shadows apply.
		float crest = smoothstep(0.55, 1.25, capillary.y + capillary.x * 0.35) * chop * fine * micro_wave_strength;
		float scatter = smoothstep(0.015, 0.32, water_depth) * (1.0 + variation * 0.65 + crest * 2.2);
		water_col += vec3(0.028, 0.056, 0.059) * scatter;
		// Тонкая тихая кромка у берега вместо бурной пены (в стоячей воде её почти нет)
		// + слабые буруны только на воде под давлением в колодце.
		float shore_foam = (1.0 - smoothstep(0.10, 0.30, eff_level)) * smoothstep(0.42, 0.72, ripple);
		float well_foam = pressure_t * smoothstep(0.60, 0.82, ripple) * 0.30;
		float foam = clamp(shore_foam * 0.45 + well_foam + impact_foam, 0.0, 1.0);
		water_col = mix(water_col, vec3(0.23, 0.26, 0.22), foam * 0.23);
		water_col += vec3(0.24, 0.32, 0.33) * min(froth, 1.0) * (0.35 + chop);
		// Френель по углу взгляда: гладь ловит холодный глянцевый отблеск фонарика
		// и файеров, поэтому чётко отделяется от плит пола.
		float fres = pow(1.0 - clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0), 3.0);
		// Screen-space transmission: reject offsets that cross foreground geometry.
		vec2 offset = NORMAL.xy * refraction_strength * edge_mask * smoothstep(0.02, 0.35, water_depth);
		vec2 refr_uv = clamp(SCREEN_UV + offset, vec2(0.001), vec2(0.999));
		float refr_depth = view_depth_at(refr_uv, texture(scene_depth, refr_uv).r, INV_PROJECTION_MATRIX);
		if (refr_depth < -VERTEX.z + 0.015) {
			refr_uv = SCREEN_UV;
		}
		vec3 absorption = exp(-vec3(1.9, 1.55, 1.8) * min(water_depth, 8.0));
		transmitted = textureLod(scene_color, refr_uv, deep_t * 1.2).rgb * absorption * (1.0 - fres) * (1.0 - foam * 0.5) * 0.72;
		// Modulate the lit bottom sampled through the water. Darkness stays dark.
		float bottom_raw = texture(scene_depth, refr_uv).r;
		vec4 bottom_view = INV_PROJECTION_MATRIX * vec4(refr_uv * 2.0 - 1.0, bottom_raw, 1.0);
		vec3 bottom = (INV_VIEW_MATRIX * vec4(bottom_view.xyz / max(bottom_view.w, 0.00001), 1.0)).xyz;
		vec2 cp = bottom.xz * 8.0;
		float caustic = 1.0 - abs(sin(cp.x + sin(cp.y + TIME * 0.7))
			+ sin(cp.y * 1.2 - sin(cp.x - TIME * 0.52)));
		float shallow = smoothstep(0.02, 0.11, world_pos.y - bottom.y)
			* (1.0 - smoothstep(0.22, 0.65, world_pos.y - bottom.y));
		transmitted *= 1.0 + smoothstep(0.83, 1.0, caustic) * shallow * fine * 0.38;
		// Short screen-space reflection ray against the opaque depth buffer.
		if (fres > 0.035 && edge_mask > 0.2) {
			vec3 ray = reflect(-normalize(VIEW), NORMAL);
			float previous_gap = -water_depth;
			float previous_travel = 0.0;
			for (int i = 0; i < 9; i++) {
				float travel = 0.12 + float(i * (i + 1)) * 0.065;
				vec3 probe = VERTEX + ray * travel;
				if (probe.z >= -0.05) {
					break;
				}
				vec4 clip = PROJECTION_MATRIX * vec4(probe, 1.0);
				vec2 reflected_uv = clip.xy / clip.w * 0.5 + 0.5;
				if (any(lessThan(reflected_uv, vec2(0.0))) || any(greaterThan(reflected_uv, vec2(1.0)))) {
					break;
				}
				float reflected_depth = view_depth_at(reflected_uv, texture(scene_depth, reflected_uv).r, INV_PROJECTION_MATRIX);
				float behind = -probe.z - reflected_depth;
				// Interpolate a crossing between taps so distant walls don't reflect in bands.
				if (behind > 0.0 && previous_gap <= 0.0 && behind < 0.09 + travel - previous_travel) {
					travel = mix(previous_travel, travel, -previous_gap / (behind - previous_gap));
					probe = VERTEX + ray * travel;
					clip = PROJECTION_MATRIX * vec4(probe, 1.0);
					reflected_uv = clip.xy / clip.w * 0.5 + 0.5;
					vec3 reflected_world = (INV_VIEW_MATRIX * vec4(probe, 1.0)).xyz;
					vec2 border = min(reflected_uv, 1.0 - reflected_uv);
					float weight = smoothstep(0.0, 0.10, min(border.x, border.y))
						* (1.0 - smoothstep(2.0, 5.0, travel));
					weight *= fog_visibility(reflected_world.xz, fog_start, fog_end);
					transmitted += textureLod(scene_color, reflected_uv, 1.2 + foam).rgb * fres * weight * 0.42;
					break;
				}
				previous_gap = behind;
				previous_travel = travel;
			}
		}
		surface_roughness = mix(0.16 - crest * 0.08, 0.26, foam) + (1.0 - fine) * 0.07;
		final_albedo = water_col;
		final_alpha = clamp(edge_mask, 0.0, 1.0);
	} else {
		// ── Лава (тёмная корка + светящиеся трещины магмы) ──
		vec2 warp = vec2(
			fbm(uv * 0.9 + vec2(TIME * 0.08, -TIME * 0.06)),
			fbm(uv * 0.9 + vec2(-TIME * 0.07, TIME * 0.09) + vec2(5.2, 1.3))
		);
		float ridge = 1.0 - abs(fbm(uv * 1.35 + warp * 1.4) * 2.0 - 1.0);
		float crack = smoothstep(0.83, 0.98, ridge);
		float hot_core = smoothstep(0.95, 1.0, ridge);

		vec3 crust_col = vec3(0.11, 0.05, 0.04);
		vec3 magma_col = vec3(0.88, 0.16, 0.015);
		vec3 core_col = vec3(1.0, 0.37, 0.045);

		vec3 lava_col = mix(crust_col, magma_col, crack);
		lava_col = mix(lava_col, core_col, hot_core);
		// Квадратичное затухание Emission, чтобы лава полностью гасла в тумане
		float crust_height = (1.0 - crack) * 0.035;
		vec3 dx = dFdx(VERTEX);
		vec3 dy = dFdy(VERTEX);
		vec3 n = normalize(NORMAL);
		vec3 rx = cross(dy, n);
		vec3 ry = cross(n, dx);
		float det = dot(dx, rx);
		vec3 grad = (rx * dFdx(crust_height) + ry * dFdy(crust_height)) * sign(det) / max(abs(det), 0.000001);
		NORMAL = normalize(n - clamp(grad, vec3(-0.35), vec3(0.35)));
		surface_roughness = mix(0.86, 0.32, crack);
		final_albedo = lava_col;
		final_emission = (vec3(0.045, 0.009, 0.002) + magma_col * crack * 0.52 + core_col * hot_core * 0.27) * fog_vis * fog_vis;
		final_alpha = edge_mask;
	}

	ALBEDO = final_albedo * fog_vis;
	EMISSION = final_emission + transmitted * fog_vis * fog_vis;
	ALPHA = final_alpha * smoothstep(0.0, 0.25, fog_vis);
	ROUGHNESS = mix(1.0, surface_roughness, fog_vis);
	METALLIC = 0.0;
	SPECULAR = mix(0.5, 0.32, is_lava) * fog_vis;
}
