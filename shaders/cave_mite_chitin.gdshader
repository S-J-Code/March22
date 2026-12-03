shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

// Хитин пещерного клеща: глянцевые тёмно-бурые пластины, влажные стыки,
// слабые кислотные прожилки и багровый перегрев швов во время замаха/прыжка.

uniform vec4 albedo_chitin : source_color = vec4(0.18, 0.09, 0.06, 1.0);
uniform vec4 albedo_ridge : source_color = vec4(0.34, 0.19, 0.11, 1.0);
uniform vec4 venom_tint : source_color = vec4(0.24, 0.88, 0.18, 1.0);
uniform vec4 windup_tint : source_color = vec4(1.0, 0.18, 0.05, 1.0);

uniform float wetness : hint_range(0.0, 1.0) = 0.65;
uniform float noise_scale = 7.5;
uniform float venom_strength : hint_range(0.0, 1.0) = 0.35;
uniform float windup_glow : hint_range(0.0, 1.0) = 0.0;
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
	float b = vnoise(p * 2.13 + vec3(4.1, 1.7, 8.3));
	return a * 0.65 + b * 0.35;
}

void vertex() {
	local_pos = VERTEX;
}

void fragment() {
	vec3 p = local_pos * noise_scale;
	float n = fbm2(p);
	float micro = fbm2(p * 2.6 + vec3(5.2, 1.4, 3.1));

	// Поперечные хитиновые борозды и пятна панциря
	float bands = 0.5 + 0.5 * sin(local_pos.z * 18.0 + n * 4.5);
	vec3 base = mix(albedo_chitin.rgb, albedo_ridge.rgb, smoothstep(0.35, 0.78, n * 0.7 + bands * 0.3));

	// Тонкие швы между пластинами (изолинии шума)
	float seam = 1.0 - smoothstep(0.0, 0.075, abs(micro - 0.5));
	float alive = 1.0 - dead_factor;
	float pulse = 0.5 + 0.5 * sin(TIME * 2.6 + local_pos.z * 5.0);

	// Мёртвый хитин тускнеет и теряет влажный глянец
	base = mix(base, base * vec3(0.55, 0.52, 0.50), dead_factor * 0.7);
	ALBEDO = base;

	float wet_mask = clamp(wetness * (0.5 + 0.5 * micro) * (1.0 - dead_factor * 0.65), 0.0, 1.0);
	ROUGHNESS = mix(0.64, 0.20, wet_mask);
	SPECULAR = mix(0.30, 0.58, alive);
	METALLIC = 0.08 * alive;
	CLEARCOAT = 0.45 * alive;
	CLEARCOAT_ROUGHNESS = 0.24;

	// Рельеф хитина больше не считается: 4 лишних вызова fbm2 на пиксель
	// давали ~70% нагрузки шейдера и не читались на игровой дистанции.

	// Слабый кислотный отблеск в швах + яркое багровое свечение при замахе/прыжке
	float fres = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.0);
	vec3 venom_emit = venom_tint.rgb * seam * venom_strength * (0.45 + 0.55 * pulse) * 0.32;
	vec3 windup_emit = windup_tint.rgb * windup_glow * (0.45 + 1.35 * seam + 0.85 * fres) * 1.65;
	EMISSION = (venom_emit + windup_emit) * alive;
}

