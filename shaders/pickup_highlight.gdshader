// Светоотражающий блик + контур подбираемых предметов (WorldPickup).
// Всё считается на GPU: радиус подбора и позиция игрока приходят из глобальных
// параметров шейдера (player_world_pos), видимость — из тумана войны.
// Подключается через material_overlay поверх обычной модели предмета.
shader_type spatial;
render_mode blend_add, depth_draw_never, cull_back, unshaded;
#include "res://shaders/fog.gdshaderinc"

uniform vec3 tint_color : source_color = vec3(0.75, 0.88, 1.0);
uniform vec3 hover_color : source_color = vec3(1.0, 0.82, 0.34);
uniform float hover_amount : hint_range(0.0, 1.0) = 0.0;
uniform float interact_radius = 2.85;
uniform float glint_phase = 0.0;
uniform float fog_start = 13.0;
uniform float fog_end = 20.0;

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float fog_vis = fog_visibility(world_pos.xz, fog_start, fog_end);
	if (fog_vis < 0.01) {
		discard;
	}

	float dist = distance(world_pos.xz, player_world_pos.xz);
	float fres = pow(1.0 - clamp(abs(dot(NORMAL, VIEW)), 0.0, 1.0), 2.6);

	// 1. Редкий светоотражающий блик (раз в ~3.4 с, только в пределах света игрока)
	float light_zone = 1.0 - smoothstep(4.5, 13.5, dist);
	float pulse = pow(max(0.0, sin(TIME * 1.85 + glint_phase)), 18.0);
	float glint = (fres * 0.20 + pulse * (0.28 + fres * 0.65)) * light_zone;

	// 2. Мягкий контур, когда игрок подошёл в радиус подбора
	float near_factor = 1.0 - smoothstep(interact_radius * 0.75, interact_radius * 1.15, dist);
	float near_rim = smoothstep(0.28, 0.78, fres) * 0.42 * near_factor;

	// 3. Чёткий контур при наведении мыши
	float hover_rim = smoothstep(0.18, 0.68, fres) * 1.15 * hover_amount;

	vec3 col = tint_color * (glint + near_rim) + hover_color * hover_rim;
	float a = clamp((glint + near_rim + hover_rim) * fog_vis, 0.0, 1.0);
	if (a < 0.01) {
		discard;
	}
	ALBEDO = col * fog_vis;
	ALPHA = a;
}
