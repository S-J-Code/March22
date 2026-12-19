shader_type spatial;
render_mode unshaded, cull_disabled, blend_mix, depth_draw_never, shadows_disabled;

#include "res://shaders/fog.gdshaderinc"

instance uniform int effect_kind = 0;
instance uniform float fall_height = 2.0;
instance uniform float splash_age = 0.0;
instance uniform float splash_strength = 1.0;

varying flat float phase;
varying flat float impact_time;
varying flat float visibility;

void vertex() {
	vec3 source = MODEL_MATRIX[3].xyz;
	float seed = fract(sin(dot(source.xz, vec2(12.9898, 78.233))) * 43758.5453);
	phase = mod(TIME + seed * 2.9, mix(1.8, 3.0, seed));
	impact_time = sqrt(2.0 * fall_height / 9.8);
	visibility = fog_visibility(source.xz, 12.0, 20.0);
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], vec4(source, 1.0));
	if (effect_kind == 0) {
		VERTEX.xy *= vec2(0.045, 0.105);
		vec3 rise = vec3(0.0, max(0.0, fall_height - 4.9 * phase * phase), 0.0);
		MODELVIEW_MATRIX[3].xyz += (VIEW_MATRIX * vec4(rise, 0.0)).xyz;
	} else if (effect_kind == 1 || effect_kind == 3) {
		VERTEX.xy = (VERTEX.xy * vec2(0.58, 0.30) + vec2(0.0, 0.16)) * splash_strength;
	} else {
		MODELVIEW_MATRIX = VIEW_MATRIX * MODEL_MATRIX;
		VERTEX = vec3(VERTEX.x, 0.0, VERTEX.y) * 1.5;
	}
}

void fragment() {
	float age = effect_kind == 3 ? splash_age : phase - impact_time;
	float opacity = 0.0;
	vec2 p = UV * 2.0 - 1.0;
	if (effect_kind == 0 && age < 0.0) {
		opacity = (1.0 - smoothstep(0.15, 1.0, length(p))) * 0.72;
	} else if ((effect_kind == 1 || effect_kind == 3) && age >= 0.0 && age < 0.26) {
		p.y = -p.y;
		float t = age / 0.26;
		for (int i = 0; i < 3; i++) {
			float side = float(i - 1);
			vec2 drop = vec2(side * t * 0.88, -0.94 + sin(t * PI) * (1.15 - abs(side) * 0.32));
			opacity = max(opacity, 1.0 - smoothstep(0.045, 0.14, length(p - drop)));
		}
		opacity *= (1.0 - t) * 0.8;
	} else if (effect_kind == 2 && age >= 0.0 && age < 0.75) {
		float t = age / 0.75;
		float radius = mix(0.06, 0.9, t);
		float ring = abs(length(p) - radius);
		opacity = (1.0 - smoothstep(0.022, 0.058, ring)) * (1.0 - t) * 0.58;
	}
	opacity *= visibility;
	if (opacity < 0.01) {
		discard;
	}
	ALPHA = opacity;
	ALBEDO = vec3(0.31, 0.36, 0.33);
}
