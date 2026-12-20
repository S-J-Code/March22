shader_type canvas_item;
// Диегетический визор шлема: постоянная рамка, иней/конденсат при низком O2,
// процедурные трещины при повреждении костюма и красная пульсация тревоги.
// Центр экрана всегда остаётся чистым — все слои живут только по краям и углам.

uniform vec4 tint_color : source_color = vec4(0.92, 0.14, 0.12, 1.0);
uniform float intensity : hint_range(0.0, 1.0) = 0.0;
uniform float helmet_vignette : hint_range(0.0, 1.0) = 0.0;
uniform float frost_amount : hint_range(0.0, 1.0) = 0.0;
uniform float crack_amount : hint_range(0.0, 1.0) = 0.0;
uniform float hit_flash : hint_range(0.0, 1.0) = 0.0;
uniform float suffocation : hint_range(0.0, 1.0) = 0.0;

float hash21(vec2 p) {
	p = fract(p * vec2(127.1, 311.7));
	p += dot(p, p + 34.53);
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

float fbm(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 3; i++) {
		v += a * vnoise(p);
		p *= 2.08;
		a *= 0.5;
	}
	return v;
}

// Процедурная «паутинка» трещин из заданного угла экрана
float corner_crack(vec2 uv, vec2 origin, float radius, float seed) {
	vec2 d = uv - origin;
	float r = length(d);
	if (r > radius) {
		return 0.0;
	}
	float ang = atan(d.y, d.x);
	float n_ang = (vnoise(vec2(r * 14.0 + seed, ang * 2.0)) - 0.5) * 0.22;
	float rays = abs(sin((ang + n_ang) * 5.0 + seed));
	float line = 1.0 - smoothstep(0.008, 0.032, rays * max(r, 0.08));
	// Кольцевая поперечная трещина
	float ring_r = abs(r - radius * 0.48 + (vnoise(vec2(ang * 4.0, seed)) - 0.5) * 0.06);
	float ring = 1.0 - smoothstep(0.003, 0.011, ring_r);
	float fade = 1.0 - smoothstep(radius * 0.45, radius, r);
	return clamp(max(line, ring * 0.7) * fade, 0.0, 1.0);
}

void fragment() {
	vec2 uv = UV * 2.0 - 1.0;
	float dist = length(uv * vec2(0.84, 1.0));

	// 1. Постоянная мягкая виньетка шлема (только края)
	float vig_edge = smoothstep(0.68, 1.42, dist);
	vec3 col = vec3(0.01, 0.015, 0.025);
	float alpha = vig_edge * helmet_vignette;

	// 2. Иней / конденсат по углам при низком O2
	if (frost_amount > 0.005) {
		float fn = fbm(UV * 12.0 + vec2(0.0, TIME * 0.02));
		float breath = 0.90 + 0.10 * sin(TIME * 2.4);
		float frost_zone = smoothstep(0.62 - frost_amount * 0.22, 1.28, dist + (fn - 0.5) * 0.28);
		float frost_a = frost_zone * frost_amount * 0.52 * breath;
		vec3 frost_col = mix(vec3(0.66, 0.84, 0.96), vec3(0.90, 0.96, 1.0), fn);
		col = mix(col, frost_col, clamp(frost_a / max(alpha + frost_a, 0.001), 0.0, 1.0));
		alpha = clamp(alpha + frost_a * (1.0 - alpha * 0.5), 0.0, 0.85);
	}

	// 3. Трещины стекла визора в верхних углах при низкой целостности / пробоинах
	if (crack_amount > 0.005) {
		float c1 = corner_crack(uv, vec2(-1.05, -1.02), 0.36 + crack_amount * 0.38, 1.7);
		float c2 = corner_crack(uv, vec2(1.06, -0.98), 0.28 + crack_amount * 0.34, 4.3);
		float c_mask = max(c1, c2 * smoothstep(0.25, 0.75, crack_amount)) * crack_amount;
		if (c_mask > 0.01) {
			vec3 glass_col = vec3(0.82, 0.90, 0.96);
			col = mix(col, glass_col, clamp(c_mask * 0.85, 0.0, 1.0));
			alpha = clamp(alpha + c_mask * 0.58, 0.0, 0.90);
		}
	}

	// 4. Красная пульсация тревоги (как раньше)
	if (intensity > 0.005) {
		float alert_edge = smoothstep(0.58, 1.30, dist);
		float a_alert = alert_edge * intensity;
		col = mix(col, tint_color.rgb, clamp(a_alert / max(alpha + a_alert, 0.001), 0.0, 1.0));
		alpha = clamp(alpha + a_alert * (1.0 - alpha * 0.4), 0.0, 0.92);
	}

	float breath = 0.91 + 0.09 * sin(TIME * mix(2.6, 4.4, suffocation));
	float tunnel = suffocation * breath * smoothstep(0.70 - suffocation * 0.18, 1.24, dist);
	col = mix(col, vec3(0.035, 0.044, 0.060), tunnel / max(alpha + tunnel, 0.001));
	alpha += tunnel * (1.0 - alpha);

	float hit = hit_flash * smoothstep(0.77, 1.23, dist);
	col = mix(col, vec3(0.94, 0.27, 0.075), hit / max(alpha + hit, 0.001));
	alpha += hit * (1.0 - alpha);
	COLOR = vec4(col, alpha);
}
