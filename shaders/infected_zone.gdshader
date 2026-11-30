shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, unshaded;

uniform float fade : hint_range(0.0, 1.0) = 1.0;
uniform vec3 color_core : source_color = vec3(0.24, 0.62, 0.16);
uniform vec3 color_edge : source_color = vec3(0.10, 0.28, 0.12);

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453123);
}

float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(
		mix(hash(i + vec2(0.0, 0.0)), hash(i + vec2(1.0, 0.0)), u.x),
		mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), u.x),
		u.y
	);
}

float fbm(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 3; i++) {
		v += a * noise(p);
		p *= 2.03;
		a *= 0.5;
	}
	return v;
}

void fragment() {
	vec2 uv = UV * 2.0 - 1.0;
	float dist = length(uv);
	float t = TIME * 0.35;

	// Две перетекающие волны шума для органичной формы слизи/газа
	float n1 = fbm(uv * 2.8 + vec2(t, -t * 0.7));
	float n2 = fbm(uv * 4.5 - vec2(t * 0.6, t * 0.9));
	float warp = (n1 * 0.65 + n2 * 0.35);

	// Мягкая неровная граница вместо ровного круга
	float edge = 1.0 - smoothstep(0.45, 0.98, dist + (warp - 0.5) * 0.42);
	float pulse = 0.85 + 0.15 * sin(TIME * 2.2 + n1 * 6.0);
	float density = edge * (0.45 + 0.55 * warp) * pulse;

	// Пузырьки/сгустки слизи ближе к центру
	float slime_spots = smoothstep(0.62, 0.82, n2) * (1.0 - dist) * 0.45;

	ALBEDO = mix(color_edge, color_core, clamp(warp + slime_spots, 0.0, 1.0));
	ALPHA = clamp((density * 0.52 + slime_spots * 0.35) * fade, 0.0, 0.72);
}
