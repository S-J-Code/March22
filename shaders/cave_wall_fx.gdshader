shader_type spatial;
render_mode shadows_disabled;
#include "res://shaders/fog.gdshaderinc"

uniform vec4 tint : source_color = vec4(0.55, 0.72, 0.78, 0.68);
varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 ray = player_world_pos + vec3(0.0, 0.8, 0.0) - CAMERA_POSITION_WORLD;
	float dist = length(ray);
	vec3 dir = ray / max(dist, 0.001);
	vec3 offset = world_pos - CAMERA_POSITION_WORLD;
	float along = dot(offset, dir);
	if (along > 0.0 && along < dist - 0.35 && length(offset - along * dir) < 2.2) {
		discard;
	}
	float visibility = fog_visibility(world_pos.xz, 13.0, 20.0);
	if (visibility < 0.01) {
		discard;
	}
	ALBEDO = tint.rgb;
	ALPHA = tint.a * visibility;
}
