shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, diffuse_burley, specular_schlick_ggx;
#include "res://shaders/fog.gdshaderinc"

uniform float heat : hint_range(0.0, 1.0) = 1.0;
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
	vec2 uv = UV * 2.0 - 1.0;
	float dist = length(uv);
	float n1 = vnoise(uv * 3.8 + vec2(seed, seed * 1.7));
	float n2 = vnoise(uv * 9.5 + vec2(seed * 2.3, -seed));
	float alpha = (1.0 - smoothstep(0.32, 0.92, dist + (n1 - 0.5) * 0.34)) * fade;
	if (alpha < 0.03) {
		discard;
	}
	float fog_vis = fog_visibility(world_pos.xz, fog_start, fog_end);
	float ember = smoothstep(0.56, 0.84, n2) * (1.0 - smoothstep(0.08, 0.72, dist)) * heat;
	ALBEDO = vec3(0.025, 0.025, 0.03) * fog_vis;
	ROUGHNESS = 0.92;
	METALLIC = 0.0;
	EMISSION = vec3(2.6, 0.58, 0.08) * ember * fog_vis;
	ALPHA = clamp(alpha * 0.88 * fog_vis, 0.0, 0.92);
}
