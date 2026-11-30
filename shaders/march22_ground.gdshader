shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

// Грунт кратера March22. За валом кратера поверхность уходит в чистый чёрный:
// дальняя геометрия и небо не нужны, за краем — глухая чернота.

uniform vec3 ground_dark : source_color = vec3(0.07, 0.075, 0.09);
uniform vec3 ground_mid : source_color = vec3(0.13, 0.14, 0.17);
uniform vec3 vein_color : source_color = vec3(0.18, 0.06, 0.16);
uniform float crater_fog_start = 24.0;
uniform float crater_fog_end = 33.0;

varying vec3 world_pos;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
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

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 uv = world_pos.xz;
	float n1 = vnoise(uv * 0.45);
	float n2 = vnoise(uv * 1.9 + vec2(11.3, 5.7));
	vec3 col = mix(ground_dark, ground_mid, n1 * 0.65 + n2 * 0.35);

	// Тёмно-фиолетовые прожилки ближе к валу: след Сущности в коре March22.
	float r = length(uv);
	float edge_factor = smoothstep(14.0, 26.0, r);
	float vein = smoothstep(0.04, 0.008, abs(vnoise(uv * 0.8 + n2 * 0.5) - 0.5));
	col = mix(col, vein_color, vein * edge_factor * 0.55);

	// Плавный уход в чёрный туман за валом кратера.
	float vis = 1.0 - smoothstep(crater_fog_start, crater_fog_end, r);
	ALBEDO = col * vis;
	ROUGHNESS = mix(1.0, 0.88, vis);
	SPECULAR = 0.25 * vis;
}
