shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, fog_disabled;

#include "res://shaders/fog.gdshaderinc"

uniform float view_range = 14.0;
uniform float opacity = 0.0;
uniform float spread = 0.0;

varying float mote_alpha;

void vertex() {
	float phase = INSTANCE_CUSTOM.r * TAU;
	float variation = INSTANCE_CUSTOM.g;
	float angle = phase + TIME * mix(0.38, 0.76, variation);
	float radius = mix(0.22, 0.45, variation) + spread * mix(1.4, 3.2, variation);
	vec3 center = MODEL_MATRIX[3].xyz + vec3(cos(angle) * radius,
		sin(TIME * 2.1 + phase) * 0.12 + spread * (variation - 0.24) * 0.35,
		sin(angle) * radius);
	float visible_los = fog_sample(center.xz).r;
	float fade = 1.0 - smoothstep(view_range * 0.72, view_range, distance(center.xz, player_world_pos.xz));
	float pulse = 0.66 + 0.34 * sin(TIME * 2.8 + phase);
	mote_alpha = visible_los * fade * pulse * opacity * (1.0 - spread * 0.5);
	vec3 view_center = (VIEW_MATRIX * vec4(center, 1.0)).xyz;
	POSITION = PROJECTION_MATRIX * vec4(view_center + vec3(VERTEX.xy, 0.0), 1.0);
}

void fragment() {
	float radius = length(UV - vec2(0.5)) * 2.0;
	float core = 1.0 - smoothstep(0.08, 0.32, radius);
	float halo = 1.0 - smoothstep(0.05, 0.95, radius);
	ALBEDO = mix(vec3(0.36, 0.65, 0.22), vec3(1.22, 1.05, 0.43), core);
	ALPHA = mote_alpha * max(core, halo * 0.28);
}
