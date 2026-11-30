shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never;

// Сетка 1x1 м для режима строительства: включается только плоскостью над полом базы.
uniform vec4 line_color : source_color = vec4(0.30, 0.85, 1.0, 0.35);
uniform float cell_size = 1.0;
uniform float line_width = 0.035;
uniform float fade_radius = 22.0;

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 g = abs(fract(world_pos.xz / cell_size - 0.5) - 0.5) * cell_size;
	float line = 1.0 - smoothstep(0.0, line_width, min(g.x, g.y));
	float rad_fade = 1.0 - smoothstep(fade_radius * 0.65, fade_radius, length(world_pos.xz));
	float alpha = line * line_color.a * rad_fade;
	if (alpha < 0.02) {
		discard;
	}
	ALBEDO = line_color.rgb;
	ALPHA = alpha;
}
