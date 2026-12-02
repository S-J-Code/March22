shader_type spatial;
render_mode unshaded, cull_front, depth_draw_never;

uniform sampler2D screen_tex : hint_screen_texture, repeat_disable, filter_linear_mipmap;
uniform float strength : hint_range(0.0, 0.12) = 0.042;
uniform float fade : hint_range(0.0, 1.0) = 1.0;
uniform vec3 rim_color : source_color = vec3(1.0, 0.68, 0.28);

void fragment() {
	float fres = pow(1.0 - abs(dot(NORMAL, VIEW)), 2.2);
	vec2 uv = clamp(SCREEN_UV + NORMAL.xy * strength * fres * fade, vec2(0.002), vec2(0.998));
	vec3 bg = texture(screen_tex, uv).rgb;
	ALBEDO = bg + rim_color * fres * fade * 0.30;
	ALPHA = clamp(fres * fade * 1.45, 0.0, 1.0);
}
