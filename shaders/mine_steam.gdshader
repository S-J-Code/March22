shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, specular_disabled;
#include "res://shaders/fog.gdshaderinc"

uniform sampler2D puff : source_color, hint_default_white;
uniform sampler2D scene_depth : hint_depth_texture, repeat_disable, filter_nearest;
uniform bool burst = false;
varying float visibility;
varying float height_cooling;

void vertex() {
	// CPU checks the vent. Also mask drifting particles by direct LOS, even near flares.
	vec2 center = MODEL_MATRIX[3].xz;
	height_cooling = smoothstep(0.15, 3.0, MODEL_MATRIX[3].y);
	visibility = fog_sample(center).r * (1.0 - smoothstep(max(0.0, fog_params.w - 8.0), fog_params.w, distance(center, player_world_pos.xz)));
	if (!burst) {
		vec3 scale = vec3(length(MODEL_MATRIX[0].xyz), length(MODEL_MATRIX[1].xyz), 1.0);
		MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
		VERTEX *= scale;
		NORMAL = vec3(0.0, 0.0, 1.0);
		MODELVIEW_NORMAL_MATRIX = mat3(MODELVIEW_MATRIX);
	}
}

void fragment() {
	float opacity = COLOR.a * visibility * (burst ? 0.34 : 0.22 * texture(puff, UV).a);
	// Forward+ uses reverse Z. Reconstruct view depth before comparing distances.
	float depth = texture(scene_depth, SCREEN_UV).r;
	vec4 view_pos = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, depth, 1.0);
	float scene_distance = -(view_pos.z / view_pos.w);
	opacity *= smoothstep(0.0, 0.45, scene_distance + VERTEX.z);
	if (opacity < 0.002) {
		discard;
	}
	ALBEDO = (burst ? vec3(0.82, 0.88, 0.94) : mix(vec3(0.55, 0.34, 0.24), vec3(0.60, 0.64, 0.68), height_cooling)) * COLOR.rgb;
	ROUGHNESS = 0.95;
	EMISSION = burst ? vec3(0.0) : vec3(0.32, 0.12, 0.045) * 0.18 * visibility * (1.0 - height_cooling);
	ALPHA = opacity;
}
