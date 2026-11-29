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

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float is_lava = COLOR.r;
	float level = COLOR.g;

	float edge_mask = smoothstep(0.08, 0.42, level);
	if (edge_mask < 0.01) {
		discard;
	}

	float vis_lit  = fog_visibility(world_pos.xz, fog_start, fog_end);
	float vis_lava = fog_visibility(world_pos.xz, lava_fog_start, lava_fog_end);
	float fog_vis = mix(vis_lit, vis_lava, is_lava);
	if (fog_vis < 0.01) {
		discard;
	}

	vec2 uv = world_pos.xz;

	// ── Вода ──
	float w1 = fbm(uv * 1.4 + vec2(TIME * 0.35, TIME * 0.22));
	float w2 = fbm(uv * 2.6 - vec2(TIME * 0.25, -TIME * 0.30));
	float ripple = (w1 + w2) * 0.5;
	vec3 water_deep = vec3(0.04, 0.22, 0.36);
	vec3 water_shallow = vec3(0.14, 0.48, 0.64);
	vec3 water_col = mix(water_shallow, water_deep, clamp(level * 1.1, 0.0, 1.0));
	float foam = smoothstep(0.45, 0.12, level) * smoothstep(0.38, 0.68, ripple);
	water_col = mix(water_col, vec3(0.75, 0.92, 1.0), foam * 0.55);
	water_col += vec3(0.07, 0.12, 0.16) * smoothstep(0.58, 0.80, ripple);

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
	vec3 final_emission = mix(vec3(0.0), lava_em, is_lava);
	float water_alpha = clamp((0.48 + level * 0.38 + foam * 0.20) * edge_mask, 0.0, 0.88);
	float lava_alpha = clamp(edge_mask * 1.15, 0.0, 1.0);
	float final_alpha = mix(water_alpha, lava_alpha, is_lava) * smoothstep(0.0, 0.25, fog_vis);

	ALBEDO = final_albedo * fog_vis;
	EMISSION = final_emission;
	ALPHA = final_alpha;
	ROUGHNESS = mix(0.14, 0.65, is_lava);
	METALLIC = mix(0.12, 0.02, is_lava);
}