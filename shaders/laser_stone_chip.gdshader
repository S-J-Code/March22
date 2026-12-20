shader_type spatial;
#include "res://shaders/fog.gdshaderinc"

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float visibility = fog_visibility(world_pos.xz, 13.0, 20.0);
	if (visibility < 0.05) {
		discard;
	}
	ALBEDO = vec3(0.26, 0.20, 0.15) * visibility;
	ROUGHNESS = 0.92;
}
