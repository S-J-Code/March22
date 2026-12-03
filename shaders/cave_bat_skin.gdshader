shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx, cull_disabled;

// Кожа и перепонки пещерного нетопыря:
// is_membrane = 0.0 -> тёмная сырая шкура тела;
// is_membrane = 1.0 -> тонкая кожистая перепонка с прожилками и просветом на свету (BACKLIGHT).

uniform vec4 albedo_body : source_color = vec4(0.13, 0.10, 0.14, 1.0);
uniform vec4 albedo_membrane : source_color = vec4(0.20, 0.12, 0.18, 1.0);
uniform vec4 vein_tint : source_color = vec4(0.36, 0.11, 0.16, 1.0);
uniform float is_membrane : hint_range(0.0, 1.0) = 0.0;
uniform float noise_scale = 8.5;
uniform float dead_factor : hint_range(0.0, 1.0) = 0.0;

varying vec3 local_pos;

float hash31(vec3 p) {
	p = fract(p * 0.3183099 + vec3(0.1, 0.2, 0.3));
	p *= 17.0;
	return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}

float vnoise(vec3 x) {
	vec3 i = floor(x);
	vec3 f = fract(x);
	f = f * f * (3.0 - 2.0 * f);
	float n000 = hash31(i + vec3(0.0, 0.0, 0.0));
	float n100 = hash31(i + vec3(1.0, 0.0, 0.0));
	float n010 = hash31(i + vec3(0.0, 1.0, 0.0));
	float n110 = hash31(i + vec3(1.0, 1.0, 0.0));
	float n001 = hash31(i + vec3(0.0, 0.0, 1.0));
	float n101 = hash31(i + vec3(1.0, 0.0, 1.0));
	float n011 = hash31(i + vec3(0.0, 1.0, 1.0));
	float n111 = hash31(i + vec3(1.0, 1.0, 1.0));
	return mix(
		mix(mix(n000, n100, f.x), mix(n010, n110, f.x), f.y),
		mix(mix(n001, n101, f.x), mix(n011, n111, f.x), f.y),
		f.z);
}

float fbm2(vec3 p) {
	float a = vnoise(p);
	float b = vnoise(p * 2.09 + vec3(2.9, 6.1, 1.7));
	return a * 0.65 + b * 0.35;
}

void vertex() {
	local_pos = VERTEX;
}

void fragment() {
	vec3 p = local_pos * noise_scale;
	float n = fbm2(p);
	float veins = fbm2(local_pos * 14.0 + vec3(1.7, 0.0, 4.3));
	float vein_line = 1.0 - smoothstep(0.0, 0.06, abs(veins - 0.5));

	vec3 base = mix(albedo_body.rgb, albedo_membrane.rgb, is_membrane);
	base *= mix(0.78, 1.18, n);
	base = mix(base, vein_tint.rgb, vein_line * mix(0.12, 0.52, is_membrane));

	float alive = 1.0 - dead_factor;
	base = mix(base, base * 0.62, dead_factor);
	ALBEDO = base;

	// Тело матово-ворсистое, перепонки чуть более кожистые и натянутые
	ROUGHNESS = mix(mix(0.86, 0.60, is_membrane), 0.92, dead_factor);
	SPECULAR = mix(0.28, 0.42, is_membrane) * (0.5 + 0.5 * alive);
	METALLIC = 0.0;

	// Подсветка тонкой перепонки на просвет в луче фонаря или от файера
	BACKLIGHT = mix(vec3(0.0), vec3(0.32, 0.10, 0.16) * (0.7 + 0.3 * n), is_membrane * alive);
}

