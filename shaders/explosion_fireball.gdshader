shader_type spatial;
render_mode unshaded, cull_disabled;

uniform float progress : hint_range(0.0, 1.0) = 0.0;
uniform float seed = 0.0;
uniform float displace_amp = 0.38;
uniform vec3 tint_color : source_color = vec3(1.0, 0.55, 0.15);

varying float v_noise;

float hash31(vec3 p) {
	p = fract(p * vec3(127.1, 311.7, 74.7));
	p += dot(p, p.yzx + 19.19);
	return fract((p.x + p.y) * p.z);
}

float noise3(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float n000 = hash31(i + vec3(0.0, 0.0, 0.0));
	float n100 = hash31(i + vec3(1.0, 0.0, 0.0));
	float n010 = hash31(i + vec3(0.0, 1.0, 0.0));
	float n110 = hash31(i + vec3(1.0, 1.0, 0.0));
	float n001 = hash31(i + vec3(0.0, 0.0, 1.0));
	float n101 = hash31(i + vec3(1.0, 0.0, 1.0));
	float n011 = hash31(i + vec3(0.0, 1.0, 1.0));
	float n111 = hash31(i + vec3(1.0, 1.0, 1.0));
	float nx00 = mix(n000, n100, f.x);
	float nx10 = mix(n010, n110, f.x);
	float nx01 = mix(n001, n101, f.x);
	float nx11 = mix(n011, n111, f.x);
	return mix(mix(nx00, nx10, f.y), mix(nx01, nx11, f.y), f.z);
}

void vertex() {
	vec3 sample_p = NORMAL * 2.4 + vec3(seed, -progress * 2.6, seed * 0.7);
	float n = noise3(sample_p) * 0.65 + noise3(sample_p * 2.3 + 7.1) * 0.35;
	v_noise = n;
	VERTEX += NORMAL * (n - 0.35) * displace_amp * (0.45 + progress);
}

void fragment() {
	float dissolve = smoothstep(0.42, 0.98, progress);
	if (v_noise < dissolve) {
		discard;
	}
	float t = clamp(progress + (0.5 - v_noise) * 0.25, 0.0, 1.0);
	vec3 c_white = vec3(3.4, 3.0, 2.0);
	vec3 c_mid = tint_color * 2.8;
	vec3 c_red = tint_color * vec3(0.85, 0.22, 0.08);
	vec3 c_smoke = vec3(0.06, 0.055, 0.06);

	vec3 col;
	if (t < 0.20) {
		col = mix(c_white, c_mid, t / 0.20);
	} else if (t < 0.52) {
		col = mix(c_mid, c_red, (t - 0.20) / 0.32);
	} else {
		col = mix(c_red, c_smoke, (t - 0.52) / 0.48);
	}
	ALBEDO = col;
}
