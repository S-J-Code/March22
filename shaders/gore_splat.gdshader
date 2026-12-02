shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, diffuse_burley, specular_schlick_ggx;
#include "res://shaders/fog.gdshaderinc"

uniform vec3 splat_color : source_color = vec3(0.45, 0.06, 0.10);
uniform vec3 emit_color : source_color = vec3(0.0, 0.0, 0.0);
uniform float emit_energy = 0.0;
uniform float seed = 0.0;
uniform float fade : hint_range(0.0, 1.0) = 1.0;
uniform float fog_start = 13.0;
uniform float fog_end = 20.0;

varying vec3 world_pos;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

vec2 hash22(vec2 p) {
	float n = hash21(p);
	return vec2(n, hash21(p + n + 19.19));
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(
		mix(hash21(i), hash21(i + vec2(1.0, 0.0)), f.x),
		mix(hash21(i + vec2(0.0, 1.0)), hash21(i + vec2(1.0, 1.0)), f.x),
		f.y
	);
}

float fbm(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 3; i++) {
		v += a * vnoise(p);
		p *= 2.05;
		a *= 0.5;
	}
	return v;
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 uv = UV * 2.0 - 1.0;
	vec2 s_off = vec2(seed * 3.17, seed * 7.43);

	// 1. Основная органическая лужа (плавное искажение контура без радиальных лучей)
	vec2 warp = vec2(
		fbm(uv * 2.1 + s_off) - 0.5,
		fbm(uv * 2.1 + s_off + vec2(11.3, 5.7)) - 0.5
	);
	vec2 p = uv + warp * 0.42;
	float dist = length(p);

	// Мягкий, но чёткий край «поверхностного натяжения» жидкости
	float main_mask = 1.0 - smoothstep(0.42, 0.56, dist);

	// 2. Редкие отдельные капли-брызги вокруг лужи
	float drop_mask = 0.0;
	for (int i = 0; i < 6; i++) {
		vec2 rnd = hash22(vec2(float(i) * 13.7 + seed, seed * 2.3 + float(i)));
		float ang = rnd.x * 6.2831853;
		float rad = mix(0.46, 0.80, rnd.y);
		vec2 d_pos = vec2(cos(ang), sin(ang)) * rad;
		float d_size = mix(0.045, 0.11, hash21(rnd + 4.1));
		float d_dist = length(uv - d_pos + warp * 0.12);
		drop_mask = max(drop_mask, 1.0 - smoothstep(d_size * 0.55, d_size, d_dist));
	}

	float mask = max(main_mask, drop_mask) * fade;
	if (mask < 0.04) {
		discard;
	}

	// Туман войны (чтобы кислотная/фиолетовая жижа не светилась в неразведанной тьме)
	float fog_vis = fog_visibility(world_pos.xz, fog_start, fog_end);
	if (fog_vis < 0.005) {
		discard;
	}

	// Внутренняя глубина лужи: гуще и темнее к центру, чуть ярче на тонких краях
	float thickness = clamp(1.0 - dist * 1.4, 0.0, 1.0);
	float swirl = fbm(uv * 3.8 + s_off);
	vec3 col = mix(splat_color * 1.05, splat_color * 0.62, thickness * 0.65);
	col *= 0.88 + swirl * 0.24;

	ALBEDO = col * fog_vis;
	EMISSION = emit_color * emit_energy * (0.55 + 0.45 * thickness) * mask * fog_vis;
	ROUGHNESS = mix(0.16, 0.08, thickness);
	METALLIC = 0.04;
	SPECULAR = 0.90 * fog_vis;
	ALPHA = clamp(mask * mix(0.78, 0.94, thickness) * fog_vis, 0.0, 0.94);
}