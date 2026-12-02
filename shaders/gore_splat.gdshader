shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, diffuse_burley, specular_schlick_ggx;

// Лужа жижи / крови на полу. Рваный край (value-noise + угловые брызги),
// лёгкое свечение для кислотной/лавкрафтовской жижи, мокрый блик в луче фонарика.

uniform vec3 splat_color : source_color = vec3(0.45, 0.06, 0.10);
uniform vec3 emit_color : source_color = vec3(0.0, 0.0, 0.0);
uniform float emit_energy = 0.0;
uniform float seed = 0.0;
uniform float fade : hint_range(0.0, 1.0) = 1.0;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

void fragment() {
	vec2 uv = UV * 2.0 - 1.0;
	float dist = length(uv);
	float ang = atan(uv.y, uv.x);

	// 2 октавы шума, зависящие от seed
	vec2 np = vec2(cos(seed), sin(seed)) * 3.1 + uv * 3.0;
	float n = vnoise(np) * 0.22 + vnoise(np * 2.7 + 5.0) * 0.10;

	// угловые «брызги»: лучи, по которым край рвётся
	float spikes = pow(abs(sin(ang * (5.0 + floor(seed * 3.0)) + seed * 6.0)), 6.0) * 0.14;
	float noise_offset = n + spikes;

	float alpha = (1.0 - smoothstep(0.42, 0.88, dist + noise_offset)) * fade;
	if (alpha < 0.04) {
		discard;
	}

	// центр сочнее, края темнее
	vec3 col = splat_color * mix(1.12, 0.62, smoothstep(0.0, 0.85, dist));

	ALBEDO = col;
	EMISSION = emit_color * emit_energy * alpha;
	ROUGHNESS = 0.12;
	METALLIC = 0.05;
	SPECULAR = 0.85;
	ALPHA = clamp(alpha * 0.92, 0.0, 0.95);
}
