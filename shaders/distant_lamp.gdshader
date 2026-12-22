shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, fog_disabled;

#include "res://shaders/fog.gdshaderinc"

uniform float progress : hint_range(0.0, 1.0) = 0.0;
varying float visibility;

void vertex() {
	vec3 center = MODEL_MATRIX[3].xyz;
	visibility = fog_sample(center.xz).r * smoothstep(3.0, 5.0, distance(center.xz, player_world_pos.xz));
	vec3 view_center = (VIEW_MATRIX * vec4(center, 1.0)).xyz;
	POSITION = PROJECTION_MATRIX * vec4(view_center + vec3(VERTEX.xy, 0.0), 1.0);
}

void fragment() {
	vec2 p = (UV - 0.5) * 2.0;
	float turn = smoothstep(0.28, 0.84, progress);
	vec2 head = vec2(-0.22 + turn * 0.44, -0.11 + turn * 0.28);
	vec2 ray = normalize(mix(vec2(1.0, 0.0), vec2(0.35, -0.94), turn));
	vec2 q = p - head;
	float along_ray = dot(q, ray);
	float width = abs(dot(q, vec2(-ray.y, ray.x)));
	float streak = smoothstep(0.0, 0.08, along_ray) * (1.0 - smoothstep(0.08, 0.66, along_ray))
		* (1.0 - smoothstep(0.04, 0.20, width));
	float core = 1.0 - smoothstep(0.03, 0.14, length(q * vec2(1.0 + turn, 1.0)));
	float envelope = smoothstep(0.0, 0.18, progress) * (1.0 - smoothstep(0.42, 1.0, progress));
	ALBEDO = mix(vec3(0.47, 0.61, 0.70), vec3(1.65, 1.46, 1.15), core);
	ALPHA = max(core * 0.94, streak * 0.47) * envelope * visibility;
}
