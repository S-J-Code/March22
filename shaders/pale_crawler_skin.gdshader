shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

// Кожа слепыша-ползуна: бледная, влажная, в синюшно-серых прожилках.
// В свете фонаря силуэт «подсвечивается» тёплым ободком по краю, без света —
// тело остаётся полностью тёмным (никакой эмиссии — только отклик на свет).

uniform vec4 albedo_pale : source_color = vec4(0.70, 0.67, 0.59, 1.0);
uniform vec4 albedo_bruise : source_color = vec4(0.36, 0.31, 0.34, 1.0);
uniform vec4 blood_tint : source_color = vec4(0.28, 0.05, 0.06, 1.0);
uniform float wetness : hint_range(0.0, 1.0) = 0.62;
uniform float pulse_speed = 1.8;
uniform float noise_scale = 6.5;
uniform float vein_scale = 11.0;
uniform float pulse_strength : hint_range(0.0, 1.0) = 0.35;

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
	float b = vnoise(p * 2.07 + vec3(3.7, 1.3, 9.1));
	return a * 0.65 + b * 0.35;
}

void vertex() {
	local_pos = VERTEX;
}

void fragment() {
	vec3 p = local_pos * noise_scale;

	// 1. Неравномерная пигментация: пятна бледного и синюшные вмятины.
	float n = fbm2(p);
	float n_edge = fbm2(p * 2.3 + vec3(7.0, 2.0, 1.0));
	vec3 base = mix(albedo_pale.rgb, albedo_bruise.rgb, smoothstep(0.42, 0.72, n));

	// Тонкие тёмные вены: изолинии шума, чуть загустевшие кровью.
	float veins = fbm2(local_pos * vein_scale + vec3(0.0, TIME * 0.02, 0.0));
	float vein_line = 1.0 - smoothstep(0.0, 0.055, abs(veins - 0.5));
	float pulse = 0.5 + 0.5 * sin(TIME * pulse_speed + n * 6.2831);
	base = mix(base, blood_tint.rgb, vein_line * 0.45 * (0.55 + 0.45 * pulse));

	// 2. Влажный блеск в луче фонаря: шероховатость гуляет пятнами по коже.
	ALBEDO = base;
	ROUGHNESS = mix(0.68, 0.22, clamp(wetness * (0.45 + 0.55 * n_edge), 0.0, 1.0));
	SPECULAR = 0.42;
	METALLIC = 0.0;

	// Мелкий рельеф кожи (без карт нормалей — из градиента шума).
	float e = 0.04;
	float hx = fbm2(p + vec3(e, 0.0, 0.0)) - fbm2(p - vec3(e, 0.0, 0.0));
	float hz = fbm2(p + vec3(0.0, 0.0, e)) - fbm2(p - vec3(0.0, 0.0, e));
	NORMAL_MAP = normalize(vec3(hx * 0.9, hz * 0.9, 1.0)) * 0.5 + 0.5;

	// 3. Мягкий тёплый ободок по френелю: подсвечивает силуэт только светом.
	float fres = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.0);
	EMISSION = vec3(0.45, 0.28, 0.24) * 0.12 * fres * (0.85 + 0.15 * pulse_strength * pulse);
}
