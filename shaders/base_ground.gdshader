shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

uniform sampler2D noise_tex : repeat_enable, filter_linear_mipmap;
uniform vec3 crater_center = vec3(0.0, 0.0, 4.0);
uniform float crater_radius = 30.0;
uniform vec4 col_dark : source_color = vec4(0.085, 0.080, 0.085, 1.0);
uniform vec4 col_light : source_color = vec4(0.26, 0.24, 0.23, 1.0);
uniform vec4 col_tint : source_color = vec4(0.20, 0.18, 0.26, 1.0);
uniform float bump = 0.5;
uniform float seed_offset = 0.0;
uniform vec3 scar_center = vec3(0.0, 0.0, 12.0);
uniform float scar_amount : hint_range(0.0, 1.0) = 0.0;
uniform vec4 scar_color : source_color = vec4(0.9, 0.2, 0.35, 1.0);

varying vec3 w_pos;

void vertex() {
	w_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

float height_at(vec2 p) {
	float a = texture(noise_tex, p * 0.045 + seed_offset).r;
	float b = texture(noise_tex, p * 0.21 + seed_offset * 1.7).r;
	float c = texture(noise_tex, p * 0.9).r;
	return a * 0.55 + b * 0.30 + c * 0.15;
}

void fragment() {
	vec2 p = w_pos.xz;
	float h = height_at(p);
	float e = 0.08;
	float dhx = (height_at(p + vec2(e, 0.0)) - h) / e;
	float dhz = (height_at(p + vec2(0.0, e)) - h) / e;
	vec3 n_world = normalize(vec3(-dhx * bump, 1.0, -dhz * bump));
	NORMAL = normalize(mat3(VIEW_MATRIX) * n_world);

	float d = distance(p, crater_center.xz);
	float bowl = smoothstep(crater_radius, crater_radius * 0.5, d);
	float ring = exp(-pow((d - crater_radius * 0.9) / 3.5, 2.0));
	vec3 base = mix(col_dark.rgb, col_light.rgb, smoothstep(0.30, 0.70, h));
	base = mix(base, col_tint.rgb, 0.30 * texture(noise_tex, p * 0.02 + 3.1).r);
	base = mix(base, col_dark.rgb, bowl * 0.35) + ring * 0.05;
	float edge_fade = 1.0 - smoothstep(crater_radius + 4.0, crater_radius + 16.0, d);

	// Рубцы Сущности: изолинии шума, светятся и пульсируют от вышки
	float s = abs(texture(noise_tex, p * 0.11 + 7.7).r - 0.5) * 2.0;
	float crack = 1.0 - smoothstep(0.0, 0.07, s);
	float reach = max(scar_amount * 24.0, 0.001);
	float near = (1.0 - smoothstep(reach * 0.45, reach, distance(p, scar_center.xz))) * step(0.001, scar_amount);
	float pulse = 0.75 + 0.25 * sin(TIME * 1.3 + d * 0.25);
	float scar = crack * near;

	ALBEDO = mix(base, vec3(0.02), scar * 0.8) * edge_fade;
	EMISSION = scar_color.rgb * scar * pulse * 1.6 * edge_fade;
	ROUGHNESS = 0.95;
	SPECULAR = 0.12;
}
