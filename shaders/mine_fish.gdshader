shader_type spatial;
// Opaque cutout so the water material sees the fish in its refraction buffer.
render_mode unshaded, cull_disabled, fog_disabled;

#include "res://shaders/fog.gdshaderinc"

uniform vec4 fish_color : source_color = vec4(1.0);
uniform float visibility_gain : hint_range(0.0, 1.0) = 0.0;
varying float fish_phase;
varying float water_visibility;

void vertex() {
	fish_phase = float(INSTANCE_ID) * 2.1;
	water_visibility = fog_sample(MODEL_MATRIX[3].xz).r;
	VERTEX.y += sin(TIME * 9.0 + fish_phase) * 0.035 * smoothstep(0.42, 1.0, 1.0 - UV.x);
}

void fragment() {
	vec2 p = (UV - vec2(0.5)) * 2.0;
	float body = length((p - vec2(0.16, 0.0)) / vec2(0.66, 0.60));
	float tail_width = clamp((-p.x - 0.30) * 1.05, 0.06, 0.58);
	bool tail = p.x < -0.30 && p.x > -0.95 && abs(p.y) < tail_width;
	float gain = visibility_gain * water_visibility;
	float dither = fract(dot(floor(FRAGCOORD.xy), vec2(0.7548777, 0.5698403)));
	if ((body > 1.0 && !tail) || gain <= dither) {
		discard;
	}
	float stripe = 1.0 - smoothstep(0.05, 0.21, abs(p.y + 0.08));
	float light = mix(0.75, 2.35, stripe) * (0.92 + 0.08 * sin(TIME * 3.0 + fish_phase));
	ALBEDO = fish_color.rgb * light;
}
